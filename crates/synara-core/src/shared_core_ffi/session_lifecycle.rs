//! Typed SharedCore operations and projections for session lifecycle.
//!
//! Both shells keep their session in one
//! `app::lifecycle::session::SessionLifecycleOwner`: desktop's
//! `MatrixAuthState` holds a `ManagedMatrixSession`, SharedCore an
//! [`IosSession`]. The slot, transition gate, recover gate, generation
//! counter and save-retry backoff are the owner's; every policy step
//! (persistence lease and rotation callbacks, owner wiring, the logout order,
//! remote-logout gating) is shared through `session_policy`. iOS uses the
//! owner in three shapes of its own:
//! - Restore and sign-in take only the transition gate
//!   (`try_begin_detached_install`), so a concurrent attempt is answered at
//!   once with "in flight" (`p4-s3b-restore-failed`) or, while a session is
//!   installed, "already restored" or "identity mismatch". Swift's bootstrap
//!   relies on those answers, and commands keep failing closed on the empty
//!   slot instead of waiting out a network sign-in.
//! - Logout keeps the session installed until the local teardown succeeded
//!   (`logout_in_place`, iOS `TeardownOrder::RetireAfterClose`).
//! - Owners attach in a separate export, so the attach claim lives in the
//!   installed session rather than in the install itself.
//!
//! iOS-only adapters stay here: suspension (`stop_sync` closes the stores,
//! `start_sync` reopens them and store calls wait for it, under
//! `sync_lifecycle`), timelines' `resumed()` after a suspension, the
//! unclaimed timeline stream TTL, and store reset
//! (`reset_local_account_store`; desktop archives and rebuilds instead).
//!
//! Process-wide state: the decrypted hot media cache and the room-list
//! encryption-probe throttle are keyed by account, and closing a `Core`
//! clears only its own account's media. Still process-wide on purpose: the
//! encrypted-state account setting (one signed-in account per desktop
//! process), the directory-search request authority (keyed by session
//! generation) and the per-process timeline media handle secret.

use super::*;
use crate::app::lifecycle::session as session_policy;

/// iOS Sign Out revokes the server session with a 5 s bound inside a 15 s
/// Swift bound, so its backup wait is shorter than desktop's.
const IOS_LOGOUT_BACKUP_STEADY_STATE_TIMEOUT: std::time::Duration =
    std::time::Duration::from_secs(3);
use crate::app::client_builder::{product_user_agent, ClientProduct, StoreFootprint};
use crate::app::lifecycle::session::{
    RotationDiagnostics, RotationHooks, SessionFault, SessionPersistenceLease,
    SessionPersistenceOwner,
};
use crate::app::sync::{CommandGate, SYNC_AUTHENTICATION_FAILURE_DIAGNOSTIC_ID};
use crate::ffi_runtime::{block_in_place_if_worker, run_blocking};
use crate::MatrixSessionSnapshot;

/// Static fail-closed vault error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum IosSecretVaultError {
    Unavailable { code: String, description: String },
}

/// Swift-owned key/value secret store described by the existing UDL callback.
///
/// UniFFI UDL mode generates glue only; the trait itself must live in Rust.
#[uniffi::export(callback_interface)]
pub trait IosSecretVault: Send + Sync {
    fn get(&self, key: String) -> Result<Option<Vec<u8>>, IosSecretVaultError>;
    fn put(&self, key: String, value: Vec<u8>) -> Result<(), IosSecretVaultError>;
    fn delete(&self, key: String) -> Result<(), IosSecretVaultError>;
}

impl std::fmt::Display for IosSecretVaultError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unavailable { description, .. } => formatter.write_str(description),
        }
    }
}

impl std::error::Error for IosSecretVaultError {}

/// Privacy-safe restore outcome. Tokens never appear here.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SessionRestoreDto {
    pub user_id: String,
    pub device_id: String,
    pub homeserver_url: String,
}

/// Static fail-closed restore error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SessionRestoreError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

pub(super) fn restore_failed(code: &'static str, description: &'static str) -> SessionRestoreError {
    SessionRestoreError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

/// Authorization URL and callback scheme for starting an iOS OAuth 2.0 sign-in
/// via `ASWebAuthenticationSession`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OAuthLoginStartDto {
    pub authorize_url: String,
    pub callback_scheme: String,
}

/// Privacy-safe login outcome. Tokens and password never appear here.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SessionLoginDto {
    pub user_id: String,
    pub device_id: String,
    pub homeserver_url: String,
    /// This sign-in removed local data an earlier session left on the
    /// device (not a confirmed log out's pending wipe, not a fresh device,
    /// not a soft-logout reuse). The app tells the user once.
    pub replaced_leftover_store: bool,
}

/// Static fail-closed login error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SessionLoginError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

/// Read-only Keychain probe before a detached sign-in; never written.
const LOGIN_VAULT_PROBE_KEY: &str = "synara-login-vault-probe";

fn login_sliding_sync_error(error: AuthError) -> SessionLoginError {
    if error.diagnostic_id() == LOGIN_SLIDING_SYNC_UNSUPPORTED_DIAGNOSTIC_ID {
        login_failed(
            LOGIN_SLIDING_SYNC_UNSUPPORTED_CODE,
            LOGIN_SLIDING_SYNC_UNSUPPORTED_DESCRIPTION,
        )
    } else {
        // The `/versions` probe is the first request: an unreachable or
        // failing server shows up here.
        login_auth_error(&error)
    }
}

pub(super) fn login_failed(code: &'static str, description: &'static str) -> SessionLoginError {
    SessionLoginError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

/// Sign-in view of a `store_key_for` failure. A store that needs a reset
/// keeps its own code so Swift can offer the reset instead of reporting
/// wrong credentials.
pub(super) fn login_store_key_error(error: SessionRestoreError) -> SessionLoginError {
    match error {
        SessionRestoreError::Failed { code, .. } if code == VAULT_UNAVAILABLE_CODE => login_failed(
            LOGIN_VAULT_UNAVAILABLE_CODE,
            LOGIN_VAULT_UNAVAILABLE_DESCRIPTION,
        ),
        SessionRestoreError::Failed { code, .. } if code == STORE_RESET_REQUIRED_CODE => {
            login_failed(
                LOGIN_STORE_RESET_REQUIRED_CODE,
                STORE_RESET_REQUIRED_DESCRIPTION,
            )
        }
        _ => login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION),
    }
}

/// Sign-in view of a Core [`AuthError`] (the `/versions` probe, the crypto
/// store peek, and the login request). Only a rejection by the homeserver is
/// reported as wrong credentials; connectivity, outages, rate limits,
/// deactivation, unsupported steps and local store states keep codes of
/// their own. Unclassified failures stay `p4-s3c-login-failed`.
pub(super) fn login_auth_error(error: &AuthError) -> SessionLoginError {
    match error {
        AuthError::AuthenticationRejected { .. } => login_failed(
            LOGIN_CREDENTIALS_REJECTED_CODE,
            LOGIN_CREDENTIALS_REJECTED_DESCRIPTION,
        ),
        AuthError::Connectivity { .. } => login_failed(
            LOGIN_NETWORK_UNAVAILABLE_CODE,
            LOGIN_NETWORK_UNAVAILABLE_DESCRIPTION,
        ),
        AuthError::HomeserverUnavailable { .. } => login_failed(
            LOGIN_SERVER_UNAVAILABLE_CODE,
            LOGIN_SERVER_UNAVAILABLE_DESCRIPTION,
        ),
        AuthError::RateLimited { .. } => {
            login_failed(LOGIN_RATE_LIMITED_CODE, LOGIN_RATE_LIMITED_DESCRIPTION)
        }
        AuthError::UserDeactivated { .. } => login_failed(
            LOGIN_USER_DEACTIVATED_CODE,
            LOGIN_USER_DEACTIVATED_DESCRIPTION,
        ),
        AuthError::UnsupportedCapability { .. }
        | AuthError::WellKnownNotFound { .. }
        | AuthError::InteractiveAuthRequired { .. } => {
            login_failed(LOGIN_UNSUPPORTED_CODE, LOGIN_UNSUPPORTED_DESCRIPTION)
        }
        AuthError::SdkInvariant { diagnostic_id }
            if *diagnostic_id == "p3.2-login-store-reset-required" =>
        {
            login_failed(
                LOGIN_STORE_RESET_REQUIRED_CODE,
                STORE_RESET_REQUIRED_DESCRIPTION,
            )
        }
        AuthError::SdkInvariant { diagnostic_id }
            if *diagnostic_id == "p3.2-login-store-locked"
                || *diagnostic_id == LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID =>
        {
            // A leftover store that cannot be removed yet is still open
            // somewhere (the notification extension); a retry finishes it.
            login_failed(LOGIN_STORE_LOCKED_CODE, LOGIN_STORE_LOCKED_DESCRIPTION)
        }
        AuthError::InvalidInput { .. }
        | AuthError::SdkInvariant { .. }
        | AuthError::Unknown { .. } => login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION),
    }
}

/// Sign-in view of a client build failure: a store that needs a reset or is
/// locked keeps its own code.
pub(super) fn login_client_build_error(
    error: &crate::app::client_builder::ClientBuilderError,
) -> SessionLoginError {
    if store_build_needs_reset(error) {
        return login_failed(
            LOGIN_STORE_RESET_REQUIRED_CODE,
            STORE_RESET_REQUIRED_DESCRIPTION,
        );
    }
    if error.to_factory_error().category == MatrixIpcErrorCategory::StoreLocked {
        return login_failed(LOGIN_STORE_LOCKED_CODE, LOGIN_STORE_LOCKED_DESCRIPTION);
    }
    login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION)
}

/// Privacy-safe attach outcome. Owner names only; no tokens or password.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SessionAttachDto {
    pub owners: Vec<String>,
}

/// Static fail-closed attach error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SessionAttachError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

pub(super) fn attach_failed(code: &'static str, description: &'static str) -> SessionAttachError {
    SessionAttachError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

super::wire_enum::wire_enum! {
    /// Sync readiness as Swift sees it. Mirrors Core's `SyncReadiness`.
    pub enum SyncReadinessDto {
        Unconfigured => "unconfigured",
        Idle => "idle",
        Running => "running",
        Offline => "offline",
        Terminated => "terminated",
        Failed => "failed",
    }
}

impl From<SyncReadiness> for SyncReadinessDto {
    fn from(readiness: SyncReadiness) -> Self {
        match readiness {
            SyncReadiness::Unconfigured => Self::Unconfigured,
            SyncReadiness::Idle => Self::Idle,
            SyncReadiness::Running => Self::Running,
            SyncReadiness::Offline => Self::Offline,
            SyncReadiness::Terminated => Self::Terminated,
            SyncReadiness::Failed => Self::Failed,
        }
    }
}

super::wire_enum::wire_enum! {
    /// Whether the installed session can serve user commands.
    pub enum CommandGateDto {
        Open => "open",
        Closed => "closed",
    }
}

impl From<CommandGate> for CommandGateDto {
    fn from(gate: CommandGate) -> Self {
        match gate {
            CommandGate::Open => Self::Open,
            CommandGate::Closed => Self::Closed,
        }
    }
}

super::wire_enum::wire_enum! {
    /// Signed-in state of the live session snapshot.
    pub enum SessionStatusDto {
        LoggedOut => "logged_out",
        LoggedIn => "logged_in",
    }
}

super::wire_enum::wire_enum! {
    /// Outcome of a local session-leftover operation.
    pub enum LeftoverAckStatusDto {
        Wiped => "wiped",
        Forgotten => "forgotten",
        Retired => "retired",
        LoggedOut => "logged_out",
    }
}

/// Privacy-safe start outcome. No tokens, URLs, or SDK error text.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SyncStartDto {
    pub readiness: SyncReadinessDto,
    pub session_generation: u64,
    pub started: bool,
    pub offline_mode_enabled: bool,
}

/// Privacy-safe stop outcome. No tokens, URLs, paths, or SDK error text.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SyncStopDto {
    pub readiness: SyncReadinessDto,
    pub session_generation: u64,
    pub stopped: bool,
    pub offline_mode_enabled: bool,
}

/// Static fail-closed stop error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SyncStopError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

pub(super) fn sync_stop_failed(code: &'static str, description: &'static str) -> SyncStopError {
    SyncStopError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

/// Static fail-closed start error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SyncStartError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

pub(super) fn sync_start_failed(code: &'static str, description: &'static str) -> SyncStartError {
    SyncStartError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

/// Privacy-safe live session snapshot from the registered Core command.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SessionSnapshotDto {
    pub status: SessionStatusDto,
    pub user_id: Option<String>,
    pub device_id: Option<String>,
    pub homeserver_url: Option<String>,
    pub session_generation: Option<u64>,
}

/// Privacy-safe sync readiness from the registered Core command.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SyncStatusDto {
    pub readiness: SyncReadinessDto,
    pub session_generation: u64,
    pub offline_mode_enabled: bool,
    pub failure_diagnostic_id: Option<String>,
    pub sliding_sync_capable: Option<bool>,
    pub command_gate: CommandGateDto,
    /// `stop_sync` closed the stores and no `start_sync` reopened them yet.
    /// Readiness alone reads `idle` both here and before the first start.
    pub suspended: bool,
}

/// Static fail-closed session/status error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SessionStatusError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

/// Privacy-safe leftover write ack. Status only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LeftoverAckDto {
    pub status: LeftoverAckStatusDto,
}

/// Privacy-safe leftover bytes readback. Callers must not log the payload.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LeftoverBytesDto {
    pub payload: Vec<u8>,
}

/// Static fail-closed leftover error. Fields are source constants only.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum LeftoverCommandError {
    Failed {
        kind: CoreErrorKind,
        code: String,
        description: String,
    },
}

pub(super) fn leftover_failed(code: &str, description: &'static str) -> LeftoverCommandError {
    LeftoverCommandError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

/// Privacy-safe MSC4426 in-call field.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct UserInCallDto {
    pub call_joined_ts: Option<u64>,
}

/// The installed iOS session: retained for S3d attach after restore or
/// login, with the persistence owner that fences this client's
/// token-rotation saves. Dropping it (logout) or revoking the lease stops
/// late SDK refreshes from writing the vault.
pub(super) struct IosSession {
    pub(super) client: Client,
    pub(super) persistence: SessionPersistenceOwner,
    generation: u64,
    exclude_unverified_devices: bool,
    /// Whether this session's owners are attached. Attach is its own export
    /// and runs without the slot lock, so the claim is shared with it.
    owners: Arc<Mutex<OwnerAttachSlot>>,
}

impl IosSession {
    fn new(
        client: Client,
        persistence: SessionPersistenceOwner,
        generation: u64,
        exclude_unverified_devices: bool,
    ) -> Self {
        Self {
            client,
            persistence,
            generation,
            exclude_unverified_devices,
            owners: Arc::new(Mutex::new(OwnerAttachSlot::Empty)),
        }
    }

    pub(super) fn exclude_unverified_devices(&self) -> bool {
        self.exclude_unverified_devices
    }

    fn owners_attached(&self) -> bool {
        self.owners
            .lock()
            .map(|guard| matches!(*guard, OwnerAttachSlot::Ready))
            .unwrap_or(false)
    }
}

impl session_policy::InstalledSession for IosSession {
    fn session_generation(&self) -> u64 {
        self.generation
    }
}

pub(super) enum OwnerAttachSlot {
    Empty,
    InFlight,
    Ready,
}

/// How long a store-touching export waits for `start_sync` to reopen the
/// stores before it fails with the retryable `SESSION_SUSPENDED_CODE`. A
/// foreground resume reopens them in well under a second.
const SUSPENDED_WAIT_BOUND: std::time::Duration = std::time::Duration::from_secs(10);

/// Whether `stop_sync` has closed the retained Client's stores for iOS
/// suspension.
///
/// `Client::pause()` keeps the Client and every owner but fails each store
/// read or write with `StoreClosed`, which used to surface as a generic open
/// or send failure. Exports that touch the stores wait here, bounded, for the
/// next `start_sync`, and fail with the specific retryable code if it does
/// not come. It is the same "stores open" boundary the send-queue recovery
/// checks before re-enabling queues.
pub(super) struct SessionSuspension {
    stores_open: tokio::sync::watch::Sender<bool>,
    wait_bound: std::sync::Mutex<std::time::Duration>,
}

impl SessionSuspension {
    pub(super) fn new() -> Self {
        Self {
            stores_open: tokio::sync::watch::Sender::new(true),
            wait_bound: std::sync::Mutex::new(SUSPENDED_WAIT_BOUND),
        }
    }

    pub(super) fn suspend(&self) {
        self.stores_open.send_replace(false);
    }

    pub(super) fn resume(&self) {
        self.stores_open.send_replace(true);
    }

    pub(super) fn is_suspended(&self) -> bool {
        !*self.stores_open.borrow()
    }

    /// `true` once the stores are open, at once when they never closed.
    async fn wait_until_open(&self) -> bool {
        let bound = self
            .wait_bound
            .lock()
            .map(|bound| *bound)
            .unwrap_or(SUSPENDED_WAIT_BOUND);
        let mut open = self.stores_open.subscribe();
        let reopened = tokio::time::timeout(bound, open.wait_for(|open| *open))
            .await
            .is_ok_and(|changed| changed.is_ok());
        reopened
    }

    #[cfg(test)]
    pub(super) fn set_wait_bound_for_test(&self, bound: std::time::Duration) {
        if let Ok(mut guard) = self.wait_bound.lock() {
            *guard = bound;
        }
    }
}

pub(super) fn closed_creators_event_type(value: &str) -> Option<&'static str> {
    match value {
        "m.room.create" => Some("m.room.create"),
        _ => None,
    }
}

pub(super) fn snapshot_content_json(
    content: &serde_json::Value,
) -> Result<String, RoomMembersSnapshotError> {
    let content_json = serde_json::to_string(content).map_err(|_| {
        room_members_snapshot_failed(
            ROOM_MEMBERS_SNAPSHOT_FAILED_CODE,
            ROOM_MEMBERS_SNAPSHOT_FAILED_DESCRIPTION,
        )
    })?;
    if content_json.len() > MAX_ENVELOPE_PAYLOAD_JSON_BYTES {
        return Err(room_members_snapshot_failed(
            ROOM_MEMBERS_SNAPSHOT_FAILED_CODE,
            ROOM_MEMBERS_SNAPSHOT_FAILED_DESCRIPTION,
        ));
    }
    Ok(content_json)
}

pub(super) fn session_status_failed(code: &str, description: &'static str) -> SessionStatusError {
    SessionStatusError::Failed {
        kind: CoreErrorKind::for_code(code),
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

pub(super) fn map_session_status_core_error(error: MatrixIpcError) -> SessionStatusError {
    let kind = CoreErrorKind::from_category(error.category);
    let error = match error.diagnostic_id.as_deref() {
        Some(code)
            if code.starts_with("p2-session-snapshot-")
                || code.starts_with("p2-sync-status-")
                || code.starts_with("p2-media-config-")
                || code.starts_with("p2-secret-storage-status-")
                || code.starts_with("p2-cross-signing-setup-")
                || code.starts_with("v-crypto.2-")
                || code.starts_with("v-crypto.4-") =>
        {
            session_status_failed(code, SESSION_STATUS_OWNER_DESCRIPTION)
        }
        _ => session_status_failed(
            SESSION_STATUS_FAILED_CODE,
            SESSION_STATUS_FAILED_DESCRIPTION,
        ),
    };
    error.with_kind(kind)
}

fn session_status_failure() -> SessionStatusError {
    session_status_failed(
        SESSION_STATUS_FAILED_CODE,
        SESSION_STATUS_FAILED_DESCRIPTION,
    )
}

/// Project Core's typed public session snapshot onto the Swift record. A
/// logged-in snapshot must carry every identity field.
pub(super) fn session_snapshot_dto_from_public(
    snapshot: MatrixSessionSnapshot,
) -> Result<SessionSnapshotDto, SessionStatusError> {
    match snapshot {
        MatrixSessionSnapshot::LoggedOut => Ok(SessionSnapshotDto {
            status: SessionStatusDto::LoggedOut,
            user_id: None,
            device_id: None,
            homeserver_url: None,
            session_generation: None,
        }),
        MatrixSessionSnapshot::LoggedIn {
            user_id,
            device_id,
            homeserver_url,
            session_generation,
        } => {
            if user_id.is_empty() || device_id.is_empty() || homeserver_url.is_empty() {
                return Err(session_status_failure());
            }
            Ok(SessionSnapshotDto {
                status: SessionStatusDto::LoggedIn,
                user_id: Some(user_id),
                device_id: Some(device_id),
                homeserver_url: Some(homeserver_url),
                session_generation: Some(session_generation),
            })
        }
    }
}

pub(super) fn product_live_readiness(readiness: SyncReadiness) -> bool {
    matches!(readiness, SyncReadiness::Running | SyncReadiness::Offline)
}

pub(super) fn sync_start_dto_from_snapshot(snapshot: SyncReadinessSnapshot) -> SyncStartDto {
    SyncStartDto {
        readiness: snapshot.readiness.into(),
        session_generation: snapshot.session_generation,
        started: product_live_readiness(snapshot.readiness),
        offline_mode_enabled: snapshot.offline_mode_enabled,
    }
}

pub(super) fn sync_stop_dto_from_snapshot(snapshot: SyncReadinessSnapshot) -> SyncStopDto {
    SyncStopDto {
        readiness: snapshot.readiness.into(),
        session_generation: snapshot.session_generation,
        stopped: matches!(
            snapshot.readiness,
            SyncReadiness::Idle | SyncReadiness::Terminated
        ),
        offline_mode_enabled: snapshot.offline_mode_enabled,
    }
}

pub(super) async fn wait_for_started_readiness(
    owner: &SyncServiceOwner,
    mut snapshot: SyncReadinessSnapshot,
) -> SyncReadinessSnapshot {
    let deadline = tokio::time::Instant::now() + START_OBSERVE_TIMEOUT;
    while snapshot.readiness == SyncReadiness::Idle && tokio::time::Instant::now() < deadline {
        tokio::time::sleep(START_OBSERVE_POLL).await;
        snapshot = owner.observe();
    }
    snapshot
}

pub(super) fn sync_status_from_owner_snapshot(
    snapshot: SyncReadinessSnapshot,
    timeline_owner_attached: bool,
) -> Result<SyncStatusDto, SessionStatusError> {
    if !snapshot.is_valid_public_sync_status() {
        return Err(session_status_failed(
            SESSION_STATUS_FAILED_CODE,
            SESSION_STATUS_FAILED_DESCRIPTION,
        ));
    }
    let command_gate =
        CommandGate::for_installed_session(timeline_owner_attached, snapshot.failure_diagnostic_id);
    Ok(SyncStatusDto {
        readiness: snapshot.readiness.into(),
        session_generation: snapshot.session_generation,
        offline_mode_enabled: snapshot.offline_mode_enabled,
        failure_diagnostic_id: snapshot.failure_diagnostic_id.map(str::to_owned),
        sliding_sync_capable: snapshot.sliding_sync_capable,
        command_gate: command_gate.into(),
        suspended: false,
    })
}

/// Project Core's typed public sync status (gate already applied) onto the
/// Swift record.
pub(super) fn sync_status_dto_from_public(
    snapshot: SyncReadinessSnapshot,
) -> Result<SyncStatusDto, SessionStatusError> {
    if !snapshot.is_valid_public_sync_status() {
        return Err(session_status_failure());
    }
    Ok(SyncStatusDto {
        readiness: snapshot.readiness.into(),
        session_generation: snapshot.session_generation,
        offline_mode_enabled: snapshot.offline_mode_enabled,
        failure_diagnostic_id: snapshot.failure_diagnostic_id.map(str::to_owned),
        sliding_sync_capable: snapshot.sliding_sync_capable,
        command_gate: snapshot.command_gate.into(),
        suspended: false,
    })
}

/// Whether the retained Client is signed in as `identity` on its homeserver.
/// Product clients are built with `identity`'s homeserver URL and never
/// follow a login well-known, so both compare exactly after URL parsing.
fn client_matches_identity(client: &Client, identity: &AccountIdentity) -> bool {
    let same_user = client
        .user_id()
        .is_some_and(|user_id| user_id.as_str() == identity.user_id());
    let same_homeserver = url::Url::parse(identity.homeserver_url())
        .is_ok_and(|homeserver| homeserver == client.homeserver());
    same_user && same_homeserver
}

/// Take the lifecycle owner's transition gate for one restore or sign-in.
///
/// The shells treat "already restored" as success, so it is only returned
/// when the installed session belongs to `identity`. Any other account gets a
/// mismatch error instead of silently driving the wrong session. With no
/// session installed, an attempt that finds the gate held (another install,
/// or a logout) is answered "restore failed" at once instead of queued.
pub(super) async fn begin_session_install<'a>(
    lifecycle: &'a session_policy::SessionLifecycleOwner<IosSession>,
    identity: &AccountIdentity,
) -> Result<session_policy::DetachedInstallGuard<'a, IosSession>, SessionRestoreError> {
    let matches = |active: Option<&IosSession>| {
        active.map(|active| client_matches_identity(&active.client, identity))
    };
    let install = lifecycle.try_begin_detached_install();
    let installed = match &install {
        Some(install) => install.current(matches).await,
        None => matches(lifecycle.session.lock().await.as_ref()),
    };
    match (install, installed) {
        (_, Some(true)) => Err(restore_failed(
            ALREADY_RESTORED_CODE,
            ALREADY_RESTORED_DESCRIPTION,
        )),
        (_, Some(false)) => Err(restore_failed(
            RESTORED_IDENTITY_MISMATCH_CODE,
            RESTORED_IDENTITY_MISMATCH_DESCRIPTION,
        )),
        (Some(install), None) => Ok(install),
        (None, None) => Err(restore_failed(
            RESTORE_FAILED_CODE,
            RESTORE_FAILED_DESCRIPTION,
        )),
    }
}

/// Claims the installed session's owner attach for one in-flight attempt.
/// Drop releases it unless [`AttachClaim::commit`] marks the owners attached.
pub(super) struct AttachClaim {
    owners: Arc<Mutex<OwnerAttachSlot>>,
    committed: bool,
}

impl AttachClaim {
    /// Claim `session`'s attach and return its retained Client.
    pub(super) fn acquire(
        session: Option<&IosSession>,
    ) -> Result<(Self, Client), SessionAttachError> {
        let Some(session) = session else {
            return Err(attach_failed(
                ATTACH_SESSION_MISSING_CODE,
                ATTACH_SESSION_MISSING_DESCRIPTION,
            ));
        };
        let mut guard = session
            .owners
            .lock()
            .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?;
        match *guard {
            OwnerAttachSlot::Empty => {
                *guard = OwnerAttachSlot::InFlight;
                Ok((
                    Self {
                        owners: Arc::clone(&session.owners),
                        committed: false,
                    },
                    session.client.clone(),
                ))
            }
            OwnerAttachSlot::Ready => Err(attach_failed(
                ATTACH_ALREADY_CODE,
                ATTACH_ALREADY_DESCRIPTION,
            )),
            OwnerAttachSlot::InFlight => {
                Err(attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))
            }
        }
    }

    /// Fails when a logout took the claimed session out of the slot first.
    fn commit(mut self, installed: Option<&IosSession>) -> Result<(), SessionAttachError> {
        if !installed.is_some_and(|session| Arc::ptr_eq(&session.owners, &self.owners)) {
            return Err(attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION));
        }
        let mut guard = self
            .owners
            .lock()
            .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?;
        if !matches!(*guard, OwnerAttachSlot::InFlight) {
            return Err(attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION));
        }
        *guard = OwnerAttachSlot::Ready;
        drop(guard);
        self.committed = true;
        Ok(())
    }
}

impl Drop for AttachClaim {
    fn drop(&mut self) {
        if self.committed {
            return;
        }
        if let Ok(mut guard) = self.owners.lock() {
            if matches!(*guard, OwnerAttachSlot::InFlight) {
                *guard = OwnerAttachSlot::Empty;
            }
        }
    }
}

pub(super) fn leftover_reject_oversize(size: usize) -> Result<(), LeftoverCommandError> {
    if size > MAX_ENVELOPE_PAYLOAD_JSON_BYTES {
        return Err(leftover_failed(
            LEFTOVER_OVERSIZE_CODE,
            LEFTOVER_OVERSIZE_DESCRIPTION,
        ));
    }
    Ok(())
}

pub(super) fn map_leftover_status_core_error(error: MatrixIpcError) -> LeftoverCommandError {
    match error.diagnostic_id.as_deref() {
        Some(code)
            if code.ends_with("-no-session")
                || code.contains("requires-session")
                || code.contains("-session-missing") =>
        {
            leftover_failed(code, LEFTOVER_NO_SESSION_DESCRIPTION)
                .with_kind(CoreErrorKind::NotReady)
        }
        Some(code)
            if code.starts_with("p2-backup-status-")
                || code.starts_with("p2-crypto-status-")
                || code.starts_with("p2-cross-signing-status-")
                || code.starts_with("p2-room-key-transfer-status-")
                || code.starts_with("v-crypto.2-")
                || code.starts_with("v-crypto.3-") =>
        {
            leftover_failed(code, LEFTOVER_UNAVAILABLE_DESCRIPTION)
                .with_kind(CoreErrorKind::from_category(error.category))
        }
        _ => leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION)
            .with_kind(CoreErrorKind::from_category(error.category)),
    }
}

pub(super) struct CallbackSecretVault {
    pub(super) inner: Box<dyn IosSecretVault>,
}

/// Each call is a synchronous Keychain round trip in Swift. Exports move
/// their vault work to the blocking pool; a call that still lands on a
/// runtime worker (an owner task) hands the worker's other tasks over first.
impl SecretVault for CallbackSecretVault {
    fn get(&self, key: &str) -> Result<Option<Vec<u8>>, MatrixIpcError> {
        block_in_place_if_worker(|| self.inner.get(key.to_owned())).map_err(|_| vault_unavailable())
    }

    fn put(&self, key: &str, value: &[u8]) -> Result<(), MatrixIpcError> {
        block_in_place_if_worker(|| self.inner.put(key.to_owned(), value.to_vec()))
            .map_err(|_| vault_unavailable())
    }

    fn delete(&self, key: &str) -> Result<(), MatrixIpcError> {
        block_in_place_if_worker(|| self.inner.delete(key.to_owned()))
            .map_err(|_| vault_unavailable())
    }
}

#[derive(Clone)]
pub(super) struct SecretStoreSessionVault {
    pub(super) store: Arc<dyn SecretVault + Send + Sync>,
}

/// Keep the host vault in lockstep with SDK access/refresh-token rotation,
/// fenced by this client's persistence lease (shared Core implementation).
pub(super) fn install_session_rotation_callbacks(
    client: &matrix_sdk::Client,
    identity: AccountIdentity,
    store: Arc<dyn SecretVault + Send + Sync>,
    lease: Arc<SessionPersistenceLease>,
) -> Result<(), SessionFault> {
    session_policy::install_session_rotation_callbacks(
        client,
        identity,
        Arc::new(SecretStoreSessionVault { store }),
        lease,
        RotationDiagnostics::IOS,
        RotationHooks::<SessionFault>::plain(|_| {
            SessionFault::unavailable(RotationDiagnostics::IOS.persist_failed)
        }),
    )
}

impl SessionMaterialVault for SecretStoreSessionVault {
    fn get(
        &self,
        id: &SessionMaterialId,
    ) -> Result<Option<SessionMaterial>, crate::app::lifecycle::LifecycleError> {
        match self.store.get(id.account()) {
            Ok(Some(bytes)) => Ok(Some(SessionMaterial::from_sealed_blob(bytes))),
            Ok(None) => Ok(None),
            Err(_) => Err(crate::app::lifecycle::LifecycleError::Vault {
                diagnostic_id: "p4-s3b-secret-vault-unavailable",
                category: MatrixIpcErrorCategory::StoreUnavailable,
            }),
        }
    }

    fn set(
        &self,
        id: &SessionMaterialId,
        material: &SessionMaterial,
    ) -> Result<(), crate::app::lifecycle::LifecycleError> {
        self.store
            .put(id.account(), material.as_bytes())
            .map_err(|_| crate::app::lifecycle::LifecycleError::Vault {
                diagnostic_id: "p4-s3b-secret-vault-unavailable",
                category: MatrixIpcErrorCategory::StoreUnavailable,
            })
    }

    fn clear(&self, id: &SessionMaterialId) -> Result<bool, crate::app::lifecycle::LifecycleError> {
        let existed = self.store.get(id.account()).ok().flatten().is_some();
        self.store.delete(id.account()).map_err(|_| {
            crate::app::lifecycle::LifecycleError::Vault {
                diagnostic_id: "p4-s3b-secret-vault-unavailable",
                category: MatrixIpcErrorCategory::StoreUnavailable,
            }
        })?;
        Ok(existed)
    }
}

/// Bring the account store to the current layout revision before the SDK opens
/// it, exactly as desktop does. A legacy store without a manifest gets the
/// baseline revision record and keeps all of its data; a store written by a
/// newer layout or another account fails closed instead of being opened.
pub(super) fn prepare_session_store(
    root: &std::path::Path,
    identity: &AccountIdentity,
) -> Result<(), ()> {
    let paths = crate::app::store::StorePaths::derive(root, identity).map_err(|_| ())?;
    crate::app::store::migrate_store_to_current(&paths)
        .map(|_| ())
        .map_err(|_| ())
}

pub(super) fn vault_unavailable() -> MatrixIpcError {
    MatrixIpcError::new(MatrixIpcErrorCategory::StoreUnavailable)
        .with_diagnostic("p4-s3-secret-vault-unavailable")
}

impl SharedCore {
    /// Next session generation for this instance. Restore and login each
    /// install a new generation, so a shell fence keyed on a retired
    /// generation (for example rejected-auth retirement) cannot match the
    /// session that replaced it.
    pub(super) fn allocate_session_generation(&self) -> u64 {
        self.lifecycle.next_generation()
    }

    fn with_platform(
        platform: IosFailClosedPlatform,
        user_agent: String,
        app_version: &str,
    ) -> Self {
        crate::ffi_runtime::install_app_ffi_runtime();
        let secret_store = Platform::secret_store(&platform);
        Self {
            core: Core::new(Arc::new(platform)),
            secret_store,
            user_agent,
            link_previews: LinkPreviews::new(app_version),
            lifecycle: Arc::new(session_policy::SessionLifecycleOwner::new()),
            sync_lifecycle: tokio::sync::Mutex::new(()),
            suspension: SessionSuspension::new(),
            timeline_view_updates: Arc::new(Mutex::new(Default::default())),
            owner_updates: Arc::new(Mutex::new(Vec::new())),
            room_list_updates: Arc::new(Mutex::new(Vec::new())),
            room_list_live: Arc::new(Mutex::new(None)),
            own_profile_live: Arc::new(Mutex::new(None)),
            media_retention_live: Arc::new(Mutex::new(None)),
            rejected_session: Mutex::new(None),
            session_store_root: Mutex::new(None),
            exclude_unverified_devices: std::sync::atomic::AtomicBool::new(false),
            pending_oauth_login: tokio::sync::Mutex::new(None),
        }
    }

    /// The product client config for this app: its User-Agent and the
    /// low-memory SQLite profile iOS needs to survive in the background.
    pub(super) fn client_config(
        &self,
        root: &Path,
        identity: &AccountIdentity,
        store_key: StoreKeyMaterial,
    ) -> Result<ClientBuildConfig, crate::app::client_builder::ClientBuilderError> {
        Ok(
            ClientBuildConfig::product_default(root, identity.clone(), Some(store_key))?
                .with_user_agent(self.user_agent.clone())?
                .with_exclude_unverified_devices(
                    self.exclude_unverified_devices
                        .load(std::sync::atomic::Ordering::Acquire),
                )
                .with_store_footprint(StoreFootprint::LowMemory),
        )
    }

    /// Sign-in's leftover-store decision ([`inspect_sign_in_store`]), off
    /// the async threads: it may finish a pending wipe (a store tree and a
    /// Keychain key).
    async fn inspect_sign_in_account_store(
        &self,
        root: &Path,
        identity: &AccountIdentity,
    ) -> Result<SignInStore, SessionLoginError> {
        let vault = SecretStoreKeyVault {
            store: Arc::clone(&self.secret_store),
        };
        let root = root.to_path_buf();
        let identity = identity.clone();
        run_blocking(move || {
            let handle = tokio::runtime::Handle::try_current().ok()?;
            Some(handle.block_on(inspect_sign_in_store(&root, &identity, &vault)))
        })
        .await
        .flatten()
        .unwrap_or(Err(AuthError::SdkInvariant {
            diagnostic_id: LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID,
        }))
        .map_err(|error| login_auth_error(&error))
    }

    /// Remove a leftover store, its key and its session material once the
    /// homeserver accepted the sign-in ([`wipe_leftover_store`]).
    async fn wipe_leftover_account_store(
        &self,
        root: &Path,
        identity: &AccountIdentity,
    ) -> Result<(), SessionLoginError> {
        // The material names the leftover's device: restoring it onto the
        // new store would re-create that device ID.
        self.delete_session_material(identity)
            .await
            .map_err(|()| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let vault = SecretStoreKeyVault {
            store: Arc::clone(&self.secret_store),
        };
        let root = root.to_path_buf();
        let identity = identity.clone();
        run_blocking(move || wipe_leftover_store(&root, &identity, &vault))
            .await
            .unwrap_or(Err(AuthError::SdkInvariant {
                diagnostic_id: LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID,
            }))
            .map_err(|error| login_auth_error(&error))
    }

    /// Sign-in's store key and layout migration, off the async threads
    /// (Keychain reads and writes, directory creation, manifest files).
    async fn prepare_login_store(
        &self,
        root: &Path,
        identity: &AccountIdentity,
    ) -> Result<StoreKeyMaterial, SessionLoginError> {
        let secret_store = Arc::clone(&self.secret_store);
        let root = root.to_path_buf();
        let identity = identity.clone();
        run_blocking(move || {
            let store_key =
                store_key_for(&secret_store, &root, &identity).map_err(login_store_key_error)?;
            prepare_session_store(&root, &identity)
                .map_err(|()| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
            Ok(store_key)
        })
        .await
        .unwrap_or_else(|| Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION)))
    }

    pub(super) async fn restore_persisted_session_with_policy(
        &self,
        user_id: String,
        homeserver_url: String,
        store_root: String,
        room_load_settings: Option<RoomLoadSettings>,
    ) -> Result<SessionRestoreDto, SessionRestoreError> {
        let identity = AccountIdentity::new(&user_id, &homeserver_url)
            .map_err(|_| restore_failed(IDENTITY_INVALID_CODE, IDENTITY_INVALID_DESCRIPTION))?;
        let root = validate_store_root(&store_root)?.to_path_buf();
        let install = begin_session_install(&self.lifecycle, &identity).await?;
        // Keychain reads, the store-key policy and the layout migration are
        // blocking I/O; none of it runs on the thread polling this export.
        let (material, store_key) = {
            let secret_store = Arc::clone(&self.secret_store);
            let root = root.clone();
            let identity = identity.clone();
            run_blocking(move || {
                let vault = SecretStoreSessionVault {
                    store: Arc::clone(&secret_store),
                };
                // The user signed out of this account and its wipe has not
                // finished: nothing of it may come back. Forget what is left
                // and finish the wipe instead of restoring.
                if let Ok(target) =
                    crate::app::lifecycle::WipeTarget::resolve(&root, identity.clone())
                {
                    let pending = crate::app::lifecycle::has_pending_wipe(&target)
                        // An unreadable marker: fail this restore, destroy nothing.
                        .map_err(|_| {
                            restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION)
                        })?;
                    if pending {
                        let _ = vault.clear(&SessionMaterialId::from_identity(&identity));
                        let _ = crate::app::lifecycle::complete_pending_wipe(
                            &target,
                            &SecretStoreKeyVault {
                                store: Arc::clone(&secret_store),
                            },
                        );
                        return Err(restore_failed(
                            MATERIAL_MISSING_CODE,
                            MATERIAL_MISSING_DESCRIPTION,
                        ));
                    }
                }
                let material = vault
                    .get(&SessionMaterialId::from_identity(&identity))
                    .map_err(|_| {
                        restore_failed(VAULT_UNAVAILABLE_CODE, VAULT_UNAVAILABLE_DESCRIPTION)
                    })?
                    .ok_or_else(|| {
                        restore_failed(MATERIAL_MISSING_CODE, MATERIAL_MISSING_DESCRIPTION)
                    })?;
                let store_key = store_key_for(&secret_store, &root, &identity)?;
                prepare_session_store(&root, &identity).map_err(|()| {
                    restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION)
                })?;
                Ok((material, store_key))
            })
            .await
            .unwrap_or_else(|| {
                Err(restore_failed(
                    RESTORE_FAILED_CODE,
                    RESTORE_FAILED_DESCRIPTION,
                ))
            })?
        };
        let config = self
            .client_config(&root, &identity, store_key)
            .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        let exclude_unverified_devices = config.exclude_unverified_devices();
        let client = build_unauthenticated_client(&config)
            .await
            .map_err(|error| {
                if store_build_needs_reset(&error) {
                    store_reset_required()
                } else {
                    restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION)
                }
            })?;
        let persistence = SessionPersistenceOwner::new();
        install_session_rotation_callbacks(
            &client,
            identity.clone(),
            Arc::clone(&self.secret_store),
            persistence.callback_lease(),
        )
        .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        if material.public_meta().is_ok_and(|meta| meta.is_oauth()) {
            client
                .oauth()
                .enable_cross_process_refresh_lock(
                    config.cross_process_store_lock_holder().to_owned(),
                )
                .await
                .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        }
        let outcome = restore_session_onto_client_with_room_load_settings(
            &client,
            &identity,
            &material,
            room_load_settings.unwrap_or_default(),
        )
        .await
        .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;

        let generation = self.allocate_session_generation();
        let snapshot = SessionSnapshot {
            session_generation: generation,
            user_id: outcome.meta.user_id.clone(),
            device_id: outcome.meta.device_id.clone(),
            homeserver_url: outcome.meta.homeserver_url.clone(),
            display_name: None,
            avatar_url: None,
            lifecycle: SessionLifecycle::Ready,
            crypto_ready: false,
        };
        self.core
            .open(snapshot)
            .await
            .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        // The transition gate kept every other install and logout out, so
        // publishing cannot fail.
        install
            .publish(IosSession::new(
                client,
                persistence,
                generation,
                exclude_unverified_devices,
            ))
            .await;
        self.remember_session_store_root(&root);

        Ok(SessionRestoreDto {
            user_id: outcome.meta.user_id,
            device_id: outcome.meta.device_id,
            homeserver_url: outcome.meta.homeserver_url,
        })
    }

    pub(super) async fn login_with_password_inner(
        &self,
        user: &str,
        homeserver_url: &str,
        store_root: &str,
        password: &str,
        server_name: Option<&str>,
    ) -> Result<SessionLoginDto, SessionLoginError> {
        let login_user = LoginUser::parse(user).map_err(|_| {
            login_failed(
                LOGIN_IDENTITY_INVALID_CODE,
                LOGIN_IDENTITY_INVALID_DESCRIPTION,
            )
        })?;
        let root = parse_store_root(store_root).map_err(|_| {
            login_failed(
                LOGIN_STORE_ROOT_INVALID_CODE,
                LOGIN_STORE_ROOT_INVALID_DESCRIPTION,
            )
        })?;
        if password.is_empty() {
            return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
        }
        // The account's store can be picked before signing in only when an
        // earlier sign-in left one: the account this username signed in to
        // last time, or the guess from the chosen server. Otherwise the
        // server names the account; a localpart is never completed with a
        // guessed domain, which breaks behind a proxy whose host is not the
        // server name.
        let lookup_identity = login_store_identity(root, homeserver_url, &login_user, server_name);
        let (identity, mut detached) = match lookup_identity {
            Some(identity) => (identity, None),
            None => {
                // Refuse before a sign-in creates a device nobody installs:
                // with a session open or being installed, or with no usable
                // Keychain to keep the new one.
                if self.has_retained_client().await
                    || self.lifecycle.try_begin_detached_install().is_none()
                {
                    return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
                }
                if self.secret_store.get(LOGIN_VAULT_PROBE_KEY).is_err() {
                    return Err(login_failed(
                        LOGIN_VAULT_UNAVAILABLE_CODE,
                        LOGIN_VAULT_UNAVAILABLE_DESCRIPTION,
                    ));
                }
                // A cancelled caller drops this future; the dropped sign-in
                // then logs its session out on its own.
                let detached = DetachedSignIn::sign_in(
                    self.detached_config(homeserver_url)?,
                    &login_user,
                    password,
                    &Self::ios_login_options(None),
                    root,
                )
                .await
                .map_err(login_sliding_sync_error)?;
                // Known from here on, so "reset local data" after a store
                // failure below targets this account's store.
                remember_login_account(root, &login_user, detached.identity());
                (detached.identity().clone(), Some(detached))
            }
        };
        // On an error the remaining sign-in, if any, is dropped and revoked.
        let login = self
            .login_into_identity(&identity, &login_user, root, password, &mut detached)
            .await?;
        remember_login_account(root, &login_user, &identity);
        Ok(login)
    }

    /// Sign in to the known `identity`, or install the session `detached`
    /// already holds for it. Takes `detached` once it is consumed or revoked;
    /// on an early error it is left for the caller to revoke.
    async fn login_into_identity(
        &self,
        identity: &AccountIdentity,
        login_user: &LoginUser,
        root: &Path,
        password: &str,
        detached: &mut Option<DetachedSignIn>,
    ) -> Result<SessionLoginDto, SessionLoginError> {
        let install = begin_session_install(&self.lifecycle, identity)
            .await
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let vault = SecretStoreSessionVault {
            store: Arc::clone(&self.secret_store),
        };
        // Before anything opens or creates the store: finish a pending
        // sign-out wipe, keep a soft-logged-out store, and replace any other
        // leftover so the homeserver assigns a new device.
        let sign_in_store = self.inspect_sign_in_account_store(root, identity).await?;
        match &sign_in_store {
            SignInStore::ReuseSoftLogout { .. } => {
                // The homeserver still holds the soft-logged-out device: drop
                // the new one and sign in again reusing it.
                if let Some(detached) = detached.take() {
                    detached.revoke();
                }
            }
            SignInStore::Leftover => {
                // Only credentials the homeserver accepted may cost the
                // leftover store: sign in on a memory-only client first.
                if detached.is_none() {
                    let signed_in = DetachedSignIn::sign_in(
                        self.detached_config(identity.homeserver_url())?,
                        login_user,
                        password,
                        &Self::ios_login_options(None),
                        root,
                    )
                    .await
                    .map_err(login_sliding_sync_error)?;
                    if signed_in.identity() != identity {
                        // The store looked up for this username belongs to
                        // another account; look it up afresh next time.
                        forget_login_account(root, identity.homeserver_url(), login_user);
                        signed_in.revoke();
                        return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
                    }
                    *detached = Some(signed_in);
                }
                self.wipe_leftover_account_store(root, identity).await?;
            }
            SignInStore::Fresh {
                finished_pending_wipe: true,
            } => {
                // Session material left by the interrupted sign-out names the
                // removed device.
                self.delete_session_material(identity)
                    .await
                    .map_err(|()| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
            }
            SignInStore::Fresh { .. } => {}
        }
        let existing_device_id = sign_in_store.login_device_id();
        let store_key = self.prepare_login_store(root, identity).await?;
        let config = self
            .client_config(root, identity, store_key)
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let client = build_unauthenticated_client(&config)
            .await
            .map_err(|error| login_client_build_error(&error))?;
        let persistence = SessionPersistenceOwner::new();
        install_session_rotation_callbacks(
            &client,
            identity.clone(),
            Arc::clone(&self.secret_store),
            persistence.callback_lease(),
        )
        .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let outcome = match detached.take() {
            // Checked for sliding sync before that sign-in.
            Some(detached) => {
                detached
                    .restore_onto(&client, DevicePlatform::Ios.device_display_name())
                    .await
            }
            None => {
                require_native_sliding_sync(&client)
                    .await
                    .map_err(login_sliding_sync_error)?;
                core_login_with_password(
                    &client,
                    login_user.identifier(),
                    password,
                    &Self::ios_login_options(existing_device_id),
                )
                .await
            }
        }
        .map_err(|error| login_auth_error(&error))?;
        if matches!(sign_in_store, SignInStore::ReuseSoftLogout { .. }) {
            // The soft-logged-out device is now this attempt's session: an
            // error below drops (and logs out) the client, so the record must
            // not offer the deleted device ID to the next sign-in.
            crate::app::auth::consume_soft_logout_record(root, identity);
        }
        let live_identity = AccountIdentity::new(&outcome.user_id, &outcome.homeserver_url)
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        if live_identity != *identity {
            // The store looked up for this username belongs to another
            // account; look it up afresh next time.
            forget_login_account(root, identity.homeserver_url(), login_user);
            return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
        }
        // An account's first device gets a cross-signing identity now (same
        // guarded Core step as desktop). Sign-in never fails because of it;
        // Security settings still offers setup when it was skipped.
        let sign_in = crate::app::cross_signing::bootstrap_after_login(&client, password).await;
        let login = self
            .persist_open_and_retain(
                client,
                persistence,
                &live_identity,
                &vault,
                install,
                outcome.device_id,
            )
            .await?;
        // This session supersedes how the last one ended.
        if let Ok(paths) = crate::app::store::StorePaths::derive(root, identity) {
            let _ = crate::app::lifecycle::clear_session_end_record(&paths);
        }
        self.remember_session_store_root(root);
        // "Verify this device" is offered once, after a password sign-in.
        let _ = self.core.arm_device_verification_prompt(sign_in);
        Ok(SessionLoginDto {
            replaced_leftover_store: sign_in_store.replaces_leftover_store(),
            ..login
        })
    }

    fn ios_login_options(device_id: Option<String>) -> LoginOptions {
        LoginOptions {
            // The notification extension restores this session read-only
            // and cannot refresh it, so an expiring access token leaves
            // pushes without previews once the app has been suspended past
            // the token lifetime. Sessions saved with a refresh token by
            // older builds keep refreshing in the app.
            request_refresh_token: false,
            device_display_name: Some(DevicePlatform::Ios.device_display_name().to_owned()),
            device_id,
        }
    }

    fn detached_config(
        &self,
        homeserver_url: &str,
    ) -> Result<ClientBuildConfig, SessionLoginError> {
        let failed = |_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION);
        let synthetic = AccountIdentity::new(
            &login_ephemeral_user_id(homeserver_url).map_err(|_| {
                login_failed(
                    LOGIN_IDENTITY_INVALID_CODE,
                    LOGIN_IDENTITY_INVALID_DESCRIPTION,
                )
            })?,
            homeserver_url,
        )
        .map_err(|_| {
            login_failed(
                LOGIN_IDENTITY_INVALID_CODE,
                LOGIN_IDENTITY_INVALID_DESCRIPTION,
            )
        })?;
        // Path metadata is unused in memory mode; nothing is created there.
        let unused_root = std::env::temp_dir().join("synara-detached-login-metadata");
        ClientBuildConfig::product_default(&unused_root, synthetic, None)
            .map_err(failed)?
            .with_user_agent(self.user_agent.clone())
            .map_err(failed)
    }

    /// Test-only persist+open+retain through the production login path.
    ///
    /// Plants a Matrix session on an unauthenticated Client (no homeserver),
    /// then calls the same `store_key_for` + `persist_session_after_login` +
    /// `Core::open` + retain sequence `login_with_password` uses. Not on UDL.
    #[doc(hidden)]
    pub async fn persist_planted_session_for_test(
        &self,
        user_id: String,
        homeserver_url: String,
        store_root: String,
        device_id: String,
        access_token: String,
        refresh_token: Option<String>,
    ) -> Result<SessionLoginDto, SessionLoginError> {
        let identity = AccountIdentity::new(&user_id, &homeserver_url).map_err(|_| {
            login_failed(
                LOGIN_IDENTITY_INVALID_CODE,
                LOGIN_IDENTITY_INVALID_DESCRIPTION,
            )
        })?;
        let root = parse_store_root(&store_root).map_err(|_| {
            login_failed(
                LOGIN_STORE_ROOT_INVALID_CODE,
                LOGIN_STORE_ROOT_INVALID_DESCRIPTION,
            )
        })?;
        let install = begin_session_install(&self.lifecycle, &identity)
            .await
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let vault = SecretStoreSessionVault {
            store: Arc::clone(&self.secret_store),
        };
        let store_key = self.prepare_login_store(root, &identity).await?;
        let config = self
            .client_config(root, &identity, store_key)
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let client = build_unauthenticated_client(&config)
            .await
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let persistence = SessionPersistenceOwner::new();
        install_session_rotation_callbacks(
            &client,
            identity.clone(),
            Arc::clone(&self.secret_store),
            persistence.callback_lease(),
        )
        .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let material = SessionMaterial::from_matrix_tokens(
            &identity,
            &device_id,
            &access_token,
            refresh_token.as_deref(),
        )
        .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        restore_session_onto_client(&client, &identity, &material)
            .await
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        let login = self
            .persist_open_and_retain(client, persistence, &identity, &vault, install, device_id)
            .await?;
        self.remember_session_store_root(root);
        Ok(login)
    }

    pub(super) async fn persist_open_and_retain(
        &self,
        client: Client,
        persistence: SessionPersistenceOwner,
        identity: &AccountIdentity,
        vault: &SecretStoreSessionVault,
        install: session_policy::DetachedInstallGuard<'_, IosSession>,
        device_id: String,
    ) -> Result<SessionLoginDto, SessionLoginError> {
        // The login save shares the rotation callbacks' fence. It is a
        // Keychain write, so it runs on the blocking pool.
        {
            let lease = persistence.callback_lease();
            let client = client.clone();
            let identity = identity.clone();
            let vault = vault.clone();
            run_blocking(move || {
                lease.save(|| {
                    persist_session_after_login(&client, &identity, &vault)
                        .map(|_| ())
                        .map_err(|_| {
                            SessionFault::unavailable(RotationDiagnostics::IOS.persist_failed)
                        })
                })
            })
            .await
            .unwrap_or_else(|| {
                Err(SessionFault::unavailable(
                    RotationDiagnostics::IOS.persist_failed,
                ))
            })
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        }

        let generation = self.allocate_session_generation();
        let snapshot = SessionSnapshot {
            session_generation: generation,
            user_id: identity.user_id().to_owned(),
            device_id: device_id.clone(),
            homeserver_url: identity.homeserver_url().to_owned(),
            display_name: None,
            avatar_url: None,
            lifecycle: SessionLifecycle::Ready,
            crypto_ready: false,
        };
        self.core
            .open(snapshot)
            .await
            .map_err(|_| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;
        install
            .publish(IosSession::new(
                client,
                persistence,
                generation,
                self.exclude_unverified_devices
                    .load(std::sync::atomic::Ordering::Acquire),
            ))
            .await;

        Ok(SessionLoginDto {
            user_id: identity.user_id().to_owned(),
            device_id,
            homeserver_url: identity.homeserver_url().to_owned(),
            replaced_leftover_store: false,
        })
    }

    /// Drop every per-session shell slot and queue once the lifecycle owner
    /// has retired the session.
    fn retire_session_slots(&self) {
        if let Ok(mut live) = self.room_list_live.lock() {
            *live = None;
        }
        if let Ok(mut live) = self.own_profile_live.lock() {
            *live = None;
        }
        if let Ok(mut live) = self.media_retention_live.lock() {
            *live = None;
        }
        if let Ok(mut updates) = self.timeline_view_updates.lock() {
            updates.clear();
        }
        if let Ok(mut updates) = self.room_list_updates.lock() {
            updates.clear();
        }
        if let Ok(mut updates) = self.owner_updates.lock() {
            updates.clear();
        }
        // No retained Client means no closed stores; the next session starts open.
        self.suspension.resume();
    }

    /// Waits, bounded, while `stop_sync` holds the retained stores closed.
    /// `Err(())` means the session is still suspended; each export maps it
    /// to its own error with `SESSION_SUSPENDED_CODE`.
    pub(super) async fn await_open_stores(&self) -> Result<(), ()> {
        if self.suspension.wait_until_open().await {
            Ok(())
        } else {
            Err(())
        }
    }

    /// Re-save the retained client's current in-memory tokens after a failed
    /// rotation save, at most once per backoff window. It never replays an old
    /// refresh token, and a revoked lease (logout, forget) makes it a no-op.
    /// Returns whether a retry ran and succeeded.
    ///
    /// The Keychain write runs on the blocking pool, so the once-a-second
    /// status poll that drives it never blocks on the Keychain.
    pub(super) async fn retry_failed_session_save(&self, now: std::time::Instant) -> Option<bool> {
        let (client, lease) = self
            .lifecycle
            .session
            .lock()
            .await
            .as_ref()
            .filter(|active| {
                active.persistence.lease().save_failed() && !active.persistence.lease().is_revoked()
            })
            .map(|active| (active.client.clone(), active.persistence.callback_lease()))?;
        if !self.lifecycle.save_retry_due(now) {
            return None;
        }
        let snapshot = self.core.session_snapshot().ok().flatten()?;
        let identity = AccountIdentity::new(&snapshot.user_id, &snapshot.homeserver_url).ok()?;
        let vault = SecretStoreSessionVault {
            store: Arc::clone(&self.secret_store),
        };
        let lifecycle = Arc::clone(&self.lifecycle);
        run_blocking(move || {
            // Checked again under the backoff lock: two overlapping polls save once.
            lifecycle.retry_save_if_due(now, || {
                lease
                    .save(|| {
                        persist_session_after_login(&client, &identity, &vault)
                            .map(|_| ())
                            .map_err(|_| {
                                SessionFault::unavailable(RotationDiagnostics::IOS.persist_failed)
                            })
                    })
                    .is_ok()
            })
        })
        .await
        .flatten()
    }

    /// Forget the account's session material (a Keychain delete) off the
    /// async threads. The store key and encrypted history stay.
    async fn delete_session_material(&self, identity: &AccountIdentity) -> Result<(), ()> {
        let store = Arc::clone(&self.secret_store);
        let id = SessionMaterialId::from_identity(identity);
        run_blocking(move || store.delete(id.account()).is_ok())
            .await
            .filter(|deleted| *deleted)
            .map(|_| ())
            .ok_or(())
    }

    /// Remember the current generation when its sync reported a rejected
    /// refresh. A later generation simply never matches the latch.
    ///
    /// `soft_logout` is what the sync owner says about the rejection
    /// ([`SyncServiceOwner::rejection_is_soft_logout`]); only `true` lets
    /// retirement keep the store for a later sign-in with the same device.
    pub(crate) fn note_authentication_rejection(
        &self,
        failure_diagnostic_id: Option<&str>,
        soft_logout: bool,
    ) {
        if failure_diagnostic_id != Some(SYNC_AUTHENTICATION_FAILURE_DIAGNOSTIC_ID) {
            return;
        }
        let Ok(Some(snapshot)) = self.core.session_snapshot() else {
            return;
        };
        let Ok(identity) = AccountIdentity::new(&snapshot.user_id, &snapshot.homeserver_url) else {
            return;
        };
        if let Ok(mut latch) = self.rejected_session.lock() {
            *latch = Some(RejectedSession {
                generation: snapshot.session_generation,
                identity,
                soft_logout_device_id: soft_logout.then_some(snapshot.device_id),
                store_root: self
                    .session_store_root
                    .lock()
                    .ok()
                    .and_then(|root| root.clone()),
            });
        }
    }

    fn remember_session_store_root(&self, root: &Path) {
        if let Ok(mut current) = self.session_store_root.lock() {
            *current = Some(root.to_path_buf());
        }
    }

    /// Latch what the attached sync owner reports now, if anything.
    pub(crate) fn note_attached_rejection(&self) {
        if let Some(owner) = self.core.attached_sync_owner() {
            let observed = owner.observe();
            self.note_authentication_rejection(
                observed.failure_diagnostic_id,
                owner.rejection_is_soft_logout(),
            );
        }
    }

    pub(super) async fn leftover_status_command<T>(
        &self,
        request: impl std::future::Future<Output = Result<T, MatrixIpcError>>,
    ) -> Result<T, LeftoverCommandError> {
        let response = request.await.map_err(map_leftover_status_core_error)?;
        Ok(response)
    }

    /// Read the installed session under a brief slot lock. Never held across
    /// an await: an install or logout in flight leaves the slot free.
    pub(super) async fn with_installed_session<T>(
        &self,
        read: impl FnOnce(Option<&IosSession>) -> T,
    ) -> T {
        read(self.lifecycle.session.lock().await.as_ref())
    }

    pub(super) async fn has_retained_client(&self) -> bool {
        self.with_installed_session(|active| active.is_some()).await
    }

    pub(super) async fn owners_attached(&self) -> bool {
        self.with_installed_session(|active| active.is_some_and(IosSession::owners_attached))
            .await
    }

    /// The retained SDK client, if a restore or login installed one.
    pub(super) async fn retained_client(&self) -> Result<Client, ()> {
        self.with_installed_session(|active| active.map(|active| active.client.clone()))
            .await
            .ok_or(())
    }

    pub(super) async fn session_status_command<T>(
        &self,
        request: impl std::future::Future<Output = Result<T, MatrixIpcError>>,
    ) -> Result<T, SessionStatusError> {
        let response = request.await.map_err(map_session_status_core_error)?;
        Ok(response)
    }
}

#[uniffi::export(async_runtime = "tokio")]
impl SharedCore {
    /// Construct a real Core with the fail-closed iOS Platform.
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self::with_platform(
            IosFailClosedPlatform::new(),
            crate::app::client_builder::default_user_agent(),
            "",
        )
    }

    /// Construct a real Core whose `Platform::secret_store` is the Swift vault.
    #[uniffi::constructor]
    pub fn new_with_secret_store(store: Box<dyn IosSecretVault>) -> Self {
        Self::with_platform(
            IosFailClosedPlatform::with_secret_store(Arc::new(CallbackSecretVault {
                inner: store,
            })),
            crate::app::client_builder::default_user_agent(),
            "",
        )
    }

    /// The app's Core: the Swift vault, plus `app_version` (the bundle's
    /// short version) in the User-Agent of every request, so the
    /// homeserver's device list reads `Synara-iOS/<version>`.
    #[uniffi::constructor]
    pub fn new_for_app(store: Box<dyn IosSecretVault>, app_version: String) -> Self {
        let user_agent = product_user_agent(ClientProduct::Ios, &app_version);
        Self::with_platform(
            IosFailClosedPlatform::with_secret_store(Arc::new(CallbackSecretVault {
                inner: store,
            }))
            .with_user_agent(user_agent.clone()),
            user_agent,
            &app_version,
        )
    }

    /// Restore an already-persisted session from the S3a vault. No password.
    ///
    /// `store_root` is the shell-owned SDK store directory. It is never echoed.
    /// This is not `matrix_restore_session` and does not attach owners or
    /// expose `Core.command`.
    pub async fn restore_persisted_session(
        &self,
        user_id: String,
        homeserver_url: String,
        store_root: String,
    ) -> Result<SessionRestoreDto, SessionRestoreError> {
        self.restore_persisted_session_with_policy(user_id, homeserver_url, store_root, None)
            .await
    }

    /// Password login through Core, persisted into the S3a vault for S3b restore.
    ///
    /// `password` is a dedicated FFI argument. It is never stored, never copied
    /// into the DTO, never echoed, and is zeroized when this frame returns.
    /// This is not `matrix_login_password` and does not attach owners.
    ///
    /// `user` is what was typed: a full Matrix ID or a bare localpart, sent
    /// to `/login` unchanged. `server_name` is the server chosen at sign-in;
    /// it only locates this account's store from an earlier sign-in. The
    /// account is the `user_id` the server returns.
    pub async fn login_with_password(
        &self,
        user: String,
        homeserver_url: String,
        store_root: String,
        password: String,
        server_name: Option<String>,
    ) -> Result<SessionLoginDto, SessionLoginError> {
        let password = Zeroizing::new(password);
        self.login_with_password_inner(
            &user,
            &homeserver_url,
            &store_root,
            password.as_str(),
            server_name.as_deref(),
        )
        .await
    }

    /// Begin an OAuth 2.0 / MAS Authorization Code + PKCE sign-in for iOS
    /// (`ASWebAuthenticationSession` with `com.whylandcreative.synara:/oauth/callback`).
    pub async fn oauth_login_start(
        &self,
        homeserver_url: String,
        store_root: String,
    ) -> Result<OAuthLoginStartDto, SessionLoginError> {
        let root = parse_store_root(&store_root).map_err(|_| {
            login_failed(
                LOGIN_STORE_ROOT_INVALID_CODE,
                LOGIN_STORE_ROOT_INVALID_DESCRIPTION,
            )
        })?;
        let redirect_uri =
            url::Url::parse(crate::app::auth::SYNARA_IOS_OAUTH_REDIRECT_URI).map_err(|_| {
                login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION)
            })?;
        let pending = crate::app::auth::start_oauth_login(
            &homeserver_url,
            redirect_uri,
            crate::app::auth::OAuthClientPlatform::IosCustomScheme,
            &self.user_agent,
            Some(root),
            None,
        )
        .await
        .map_err(|error| login_auth_error(&error))?;

        let authorize_url = pending.authorize_url.to_string();
        let callback_scheme = pending.redirect_uri.scheme().to_owned();

        let previous = {
            let mut slot = self.pending_oauth_login.lock().await;
            slot.replace(pending)
        };
        if let Some(old) = previous {
            crate::app::auth::abort_oauth_login(old).await;
        }

        Ok(OAuthLoginStartDto {
            authorize_url,
            callback_scheme,
        })
    }

    /// Finish the pending iOS OAuth 2.0 sign-in with the callback URL returned
    /// by `ASWebAuthenticationSession`, open the encrypted SQLite store, seal
    /// the OAuth session into Keychain, and install the session.
    pub async fn oauth_login_finish(
        &self,
        callback_url: String,
        store_root: String,
    ) -> Result<SessionLoginDto, SessionLoginError> {
        let root = parse_store_root(&store_root).map_err(|_| {
            login_failed(
                LOGIN_STORE_ROOT_INVALID_CODE,
                LOGIN_STORE_ROOT_INVALID_DESCRIPTION,
            )
        })?;
        let pending = {
            let mut slot = self.pending_oauth_login.lock().await;
            slot.take()
        }
        .ok_or_else(|| login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION))?;

        let completed = crate::app::auth::finish_oauth_login(pending, &callback_url)
            .await
            .map_err(|error| login_auth_error(&error))?;

        let user_id = completed.oauth_session.user.meta.user_id.to_string();
        let device_id = completed.oauth_session.user.meta.device_id.to_string();
        let identity = match AccountIdentity::new(&user_id, &completed.homeserver_url) {
            Ok(id) => id,
            Err(_) => {
                completed.cleanup_orphan_session().await;
                return Err(login_failed(
                    LOGIN_IDENTITY_INVALID_CODE,
                    LOGIN_IDENTITY_INVALID_DESCRIPTION,
                ));
            }
        };

        let install = match begin_session_install(&self.lifecycle, &identity).await {
            Ok(guard) => guard,
            Err(_) => {
                completed.cleanup_orphan_session().await;
                return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
            }
        };

        let sign_in_store = match self.inspect_sign_in_account_store(root, &identity).await {
            Ok(state) => state,
            Err(err) => {
                completed.cleanup_orphan_session().await;
                return Err(err);
            }
        };
        match &sign_in_store {
            SignInStore::Leftover | SignInStore::ReuseSoftLogout { .. } => {
                // New OAuth authorization mints a fresh device ID; wipe any
                // leftover store so the new device starts with clean crypto state.
                if let Err(err) = self.wipe_leftover_account_store(root, &identity).await {
                    completed.cleanup_orphan_session().await;
                    return Err(err);
                }
            }
            SignInStore::Fresh {
                finished_pending_wipe: true,
            } => {
                if self.delete_session_material(&identity).await.is_err() {
                    completed.cleanup_orphan_session().await;
                    return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
                }
            }
            SignInStore::Fresh { .. } => {}
        }

        let store_key = match self.prepare_login_store(root, &identity).await {
            Ok(key) => key,
            Err(err) => {
                completed.cleanup_orphan_session().await;
                return Err(err);
            }
        };
        let config = match self.client_config(root, &identity, store_key) {
            Ok(cfg) => cfg,
            Err(_) => {
                completed.cleanup_orphan_session().await;
                return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
            }
        };
        let client = match build_unauthenticated_client(&config).await {
            Ok(client) => client,
            Err(error) => {
                completed.cleanup_orphan_session().await;
                return Err(login_client_build_error(&error));
            }
        };
        let persistence = SessionPersistenceOwner::new();
        if install_session_rotation_callbacks(
            &client,
            identity.clone(),
            Arc::clone(&self.secret_store),
            persistence.callback_lease(),
        )
        .is_err()
        {
            completed.cleanup_orphan_session().await;
            return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
        }
        if client
            .oauth()
            .enable_cross_process_refresh_lock(config.cross_process_store_lock_holder().to_owned())
            .await
            .is_err()
        {
            completed.cleanup_orphan_session().await;
            return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
        }
        if client
            .oauth()
            .restore_session(
                completed.oauth_session.clone(),
                RoomLoadSettings::default(),
            )
            .await
            .is_err()
        {
            completed.cleanup_orphan_session().await;
            return Err(login_failed(LOGIN_FAILED_CODE, LOGIN_FAILED_DESCRIPTION));
        }
        if let Err(err) = require_native_sliding_sync(&client)
            .await
            .map_err(login_sliding_sync_error)
        {
            completed.cleanup_orphan_session().await;
            return Err(err);
        }

        let vault = SecretStoreSessionVault {
            store: Arc::clone(&self.secret_store),
        };
        let login = match self
            .persist_open_and_retain(
                client,
                persistence,
                &identity,
                &vault,
                install,
                device_id,
            )
            .await
        {
            Ok(login) => login,
            Err(err) => {
                completed.cleanup_orphan_session().await;
                return Err(err);
            }
        };
        completed.finish_handoff();

        if let Ok(paths) = crate::app::store::StorePaths::derive(root, &identity) {
            let _ = crate::app::lifecycle::clear_session_end_record(&paths);
        }
        self.remember_session_store_root(root);

        Ok(SessionLoginDto {
            replaced_leftover_store: sign_in_store.replaces_leftover_store(),
            ..login
        })
    }

    /// Cancel any in-flight iOS OAuth 2.0 sign-in attempt.
    pub async fn oauth_login_cancel(&self) {
        let pending = {
            let mut slot = self.pending_oauth_login.lock().await;
            slot.take()
        };
        if let Some(pending) = pending {
            crate::app::auth::abort_oauth_login(pending).await;
        }
    }

    /// Whether the active retained session authenticated via OAuth 2.0 / MAS.
    pub async fn session_is_oauth(&self) -> bool {
        let Ok(client) = self.retained_client().await else {
            return false;
        };
        matches!(
            client.session(),
            Some(matrix_sdk::authentication::AuthSession::OAuth(_))
        )
    }

    /// Resolve a validated HTTPS account-management portal URL for an active
    /// OAuth 2.0 / MAS session (`action`: `"profile"`, `"devices"`,
    /// `"device_view"`, `"device_delete"`, `"deactivate"`, or `None`).
    pub async fn account_management_url(
        &self,
        action: Option<String>,
        device_id: Option<String>,
    ) -> Option<String> {
        let client = self.retained_client().await.ok()?;
        let parsed_action = match action.as_deref() {
            None => None,
            Some("profile") => Some(crate::app::auth::OAuthAccountManagementAction::Profile),
            Some("devices") => Some(crate::app::auth::OAuthAccountManagementAction::DevicesList),
            Some("device_view") => device_id
                .filter(|id| !id.trim().is_empty())
                .map(crate::app::auth::OAuthAccountManagementAction::DeviceView),
            Some("device_delete") => device_id
                .filter(|id| !id.trim().is_empty())
                .map(crate::app::auth::OAuthAccountManagementAction::DeviceDelete),
            Some("deactivate") => {
                Some(crate::app::auth::OAuthAccountManagementAction::AccountDeactivate)
            }
            Some(_) => None,
        };
        crate::app::auth::account_management_url_for_client(&client, parsed_action).await
    }

    /// Attach the desktop owner set on the retained Client. No Core.command.
    ///
    /// Builds owners with a queued timeline view-delta sink (P4-S14).
    /// Other product emits stay no-op. Platform::emit is still not used
    /// for product events. SyncService is attached but not started;
    /// P4-S12 `start_sync` starts it. Fail-closed if no Client is
    /// retained or owners are already attached.
    pub async fn attach_session_owners(&self) -> Result<SessionAttachDto, SessionAttachError> {
        let (claim, client) = self.with_installed_session(AttachClaim::acquire).await?;
        let generation = self
            .core
            .session_snapshot()
            .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?
            .ok_or_else(|| {
                attach_failed(
                    ATTACH_SESSION_MISSING_CODE,
                    ATTACH_SESSION_MISSING_DESCRIPTION,
                )
            })?
            .session_generation;
        if generation == 0 {
            return Err(attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION));
        }

        let owner_updates = Arc::clone(&self.owner_updates);
        let typing_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativeTypingUpdateSignal| {
                push_owner_update(
                    &queue,
                    "typing",
                    update.session_generation,
                    Some(update.room_id),
                );
            })
        };
        let typing = Arc::new(
            NativeTypingOwner::with_emit(&client, typing_emit, generation)
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );
        let presence_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativePresenceUpdate| {
                let _ = update;
                push_owner_update(&queue, "presence", generation, None);
            })
        };
        let presence = Arc::new(
            NativePresenceOwner::start(&client, presence_emit, generation)
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );
        let rtc_transports = Arc::new(NativeRtcTransportsOwner::start(&client, generation));
        let user_status = Arc::new(NativeUserStatusOwner::start(&client, generation));
        let verification_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativeVerificationUpdateSignal| {
                push_owner_update(&queue, "verification", update.session_generation, None);
            })
        };
        // SharedCore is the iOS host. It cannot render the show-QR SVG, so
        // advertise SAS only and never generate a code the sheet cannot show.
        let verification = Arc::new(NativeVerificationOwner::with_show_qr(
            &client,
            verification_emit,
            generation,
            false,
        ));
        let devices_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativeDeviceUpdateSignal| {
                push_owner_update(&queue, "devices", update.session_generation, None);
            })
        };
        let devices = Arc::new(
            NativeDeviceOwner::start(&client, devices_emit, generation)
                .await
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );
        let dehydrated_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativeDeviceUpdateSignal| {
                push_owner_update(&queue, "devices", update.session_generation, None);
            })
        };
        let dehydrated_devices = Arc::new(
            NativeDehydratedDevicesOwner::start(&client, dehydrated_emit, generation).await,
        );
        let join_rules_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativeRoomJoinRuleUpdate| {
                let (session_generation, room_id) = match update {
                    NativeRoomJoinRuleUpdate::Ready {
                        room_id,
                        session_generation,
                        ..
                    }
                    | NativeRoomJoinRuleUpdate::Unavailable {
                        room_id,
                        session_generation,
                    } => (session_generation, Some(room_id)),
                };
                push_owner_update(&queue, "join_rules", session_generation, room_id);
            })
        };
        let join_rules = Arc::new(
            NativeRoomJoinRuleOwner::start(&client, join_rules_emit, generation)
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );
        let image_packs_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: NativeImagePackUpdateSignal| {
                if let Some(family) = account_data_owner_update_family(update.kind) {
                    push_owner_update(&queue, family, update.session_generation, None);
                }
            })
        };
        let drafts_emit = {
            let queue = Arc::clone(&owner_updates);
            Arc::new(move |update: crate::app::drafts::NativeDraftUpdateSignal| {
                push_owner_update(&queue, "drafts", update.session_generation, update.room_id);
            })
        };
        let image_packs = Arc::new(
            NativeImagePackOwner::start(&client, image_packs_emit, drafts_emit, generation)
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );
        let http_pusher = Arc::new(
            NativeHttpPusherOwner::new(&client)
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );
        let timeline_updates = Arc::clone(&self.timeline_view_updates);
        let timeline_emit: TimelineViewUpdateEmit = Arc::new(move |batch| {
            if let Ok(mut guard) = timeline_updates.lock() {
                guard.mark(batch);
            }
        });
        // iOS closes a room's stream when its view stops listening; the TTL
        // also retires any stream whose batches nobody reads anymore.
        let timelines = Arc::new(
            NativeTimelineOwner::new(&client, timeline_emit, generation)
                .with_unclaimed_stream_ttl(crate::app::timeline::UNCLAIMED_VIEW_STREAM_TTL),
        );
        let sync = Arc::new(
            build_sync_service(&client, generation, SyncServiceConfig::default())
                .await
                .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?,
        );

        session_policy::attach_owner_set(
            &self.core,
            session_policy::SessionOwnerSet {
                typing,
                presence,
                rtc_transports,
                user_status,
                widgets: None,
                verification,
                devices,
                dehydrated_devices,
                join_rules,
                image_packs,
                http_pusher: Some(http_pusher),
                timelines,
                notification_decisions: None,
                sync,
            },
        )
        .map_err(|_| attach_failed(ATTACH_FAILED_CODE, ATTACH_FAILED_DESCRIPTION))?;

        self.with_installed_session(|installed| claim.commit(installed))
            .await?;
        Ok(SessionAttachDto {
            owners: ATTACHED_OWNER_NAMES
                .iter()
                .map(|name| (*name).to_owned())
                .collect(),
        })
    }

    /// Start the already-attached SyncService. Not `Core.command`.
    ///
    /// NSE forbids this. Missing attach fail-closes. Start failures stay
    /// static and never echo user id, homeserver, device id, or tokens.
    /// Reopens every retained Client store before starting sync. `resume()` is
    /// idempotent, so the first start and repeated foreground activation share
    /// one lifecycle route. A second start is a restart of the same owner.
    /// This is not iOS-on-engine and not P4 acceptance.
    pub async fn start_sync(&self) -> Result<SyncStartDto, SyncStartError> {
        let _lifecycle = self.sync_lifecycle.lock().await;
        if !self.owners_attached().await {
            return Err(sync_start_failed(
                SYNC_NOT_ATTACHED_CODE,
                SYNC_NOT_ATTACHED_DESCRIPTION,
            ));
        }
        let client = self.retained_client().await.map_err(|_| {
            sync_start_failed(CLIENT_RESUME_FAILED_CODE, CLIENT_RESUME_FAILED_DESCRIPTION)
        })?;
        let was_suspended = self.suspension.is_suspended();
        client.resume().await.map_err(|_| {
            sync_start_failed(CLIENT_RESUME_FAILED_CODE, CLIENT_RESUME_FAILED_DESCRIPTION)
        })?;
        if was_suspended {
            // Before any waiting export runs: timelines cached across the
            // suspension are rebuilt on their next open, and streams do not
            // expire over batches nobody could read while suspended.
            if let Some(timelines) = self.core.attached_timeline_owner() {
                timelines.resumed().await;
            }
        }
        // Stores are open again: release exports waiting out the suspension,
        // even if SyncService itself fails to start below.
        self.suspension.resume();
        let snapshot = self.core.start_attached_sync().await.map_err(|code| {
            if code == SYNC_NOT_ATTACHED_CODE {
                sync_start_failed(SYNC_NOT_ATTACHED_CODE, SYNC_NOT_ATTACHED_DESCRIPTION)
            } else {
                sync_start_failed(SYNC_START_FAILED_CODE, SYNC_START_FAILED_DESCRIPTION)
            }
        })?;
        self.spawn_room_list_live();
        self.spawn_room_surface_owners(&client);
        let snapshot = match self.core.attached_sync_owner() {
            Some(owner) => wait_for_started_readiness(owner.as_ref(), snapshot).await,
            None => snapshot,
        };
        Ok(sync_start_dto_from_snapshot(snapshot))
    }

    /// Quiesce the retained Client for iOS suspension without logging out or
    /// replacing the session owner set.
    ///
    /// Matrix SDK lifecycle order is authoritative: stop SyncService first,
    /// then `Client::pause()` to disable send queues, await every in-flight
    /// store operation, and release all SQLite connections and file locks.
    /// Returning `stopped = true` therefore means the complete persistence
    /// boundary is safe for OS suspension, not merely that network sync ended.
    /// From here until the next `start_sync`, store-touching exports wait for
    /// the stores to reopen instead of failing on them.
    pub async fn stop_sync(&self) -> Result<SyncStopDto, SyncStopError> {
        let _lifecycle = self.sync_lifecycle.lock().await;
        if !self.owners_attached().await {
            return Err(sync_stop_failed(
                SYNC_NOT_ATTACHED_CODE,
                SYNC_NOT_ATTACHED_DESCRIPTION,
            ));
        }
        // Before any teardown, so no new store work starts while the stores close.
        self.suspension.suspend();
        if let Ok(mut live) = self.room_list_live.lock() {
            *live = None;
        }
        if let Ok(mut live) = self.own_profile_live.lock() {
            *live = None;
        }
        if let Ok(mut live) = self.media_retention_live.lock() {
            *live = None;
        }
        let snapshot = self.core.stop_attached_sync().await.map_err(|code| {
            // The stores were never closed; do not hold callers on them.
            self.suspension.resume();
            if code == SYNC_NOT_ATTACHED_CODE {
                sync_stop_failed(SYNC_NOT_ATTACHED_CODE, SYNC_NOT_ATTACHED_DESCRIPTION)
            } else {
                sync_stop_failed(SYNC_STOP_FAILED_CODE, SYNC_STOP_FAILED_DESCRIPTION)
            }
        })?;
        let client = self.retained_client().await.map_err(|_| {
            sync_stop_failed(CLIENT_PAUSE_FAILED_CODE, CLIENT_PAUSE_FAILED_DESCRIPTION)
        })?;
        client.pause().await.map_err(|_| {
            sync_stop_failed(CLIENT_PAUSE_FAILED_CODE, CLIENT_PAUSE_FAILED_DESCRIPTION)
        })?;
        // A suspended app that holds decrypted media in memory is first in
        // line for termination; the media store refills it after resume.
        crate::app::media::clear_hot_media_cache_for_client(&client);
        Ok(sync_stop_dto_from_snapshot(snapshot))
    }

    /// Give back memory Core can rebuild: the decrypted hot media cache, for
    /// every account. iOS calls this on a memory warning. The encrypted media
    /// store and the session are untouched.
    pub fn release_cached_memory(&self) {
        crate::app::media::clear_hot_media_cache();
    }

    /// Synchronously seed the opt-in MSC4153 strict E2EE room-key sharing
    /// preference before session restore or login.
    pub fn configure_exclude_unverified_devices(&self, enabled: bool) {
        self.exclude_unverified_devices
            .store(enabled, std::sync::atomic::Ordering::Release);
    }

    /// Opt into or out of MSC4153 strict E2EE room-key sharing
    /// (`CollectStrategy::IdentityBasedStrategy`).
    ///
    /// When called before session restore/login, records the preference for the
    /// next client build and returns `Ok(false)`. When called on an active
    /// session whose client uses a different strategy, seamlessly reloads the
    /// SDK client in place (preserving the Keychain session, SQLite store, and
    /// session generation) and returns `Ok(true)`.
    pub async fn set_exclude_unverified_devices(
        &self,
        enabled: bool,
    ) -> Result<bool, SessionRestoreError> {
        self.exclude_unverified_devices
            .store(enabled, std::sync::atomic::Ordering::Release);
        let _lifecycle = self.sync_lifecycle.lock().await;
        let current_state = self
            .with_installed_session(|active| {
                active.map(|session| {
                    (
                        session.exclude_unverified_devices(),
                        session.owners_attached(),
                        session.generation,
                    )
                })
            })
            .await;
        let Some((current_enabled, owners_attached, generation)) = current_state else {
            return Ok(false);
        };
        if current_enabled == enabled {
            return Ok(false);
        }
        let snapshot = match self.core.session_snapshot() {
            Ok(Some(snapshot)) => snapshot,
            _ => return Ok(false),
        };
        let store_root = self
            .session_store_root
            .lock()
            .ok()
            .and_then(|guard| guard.clone());
        let Some(root) = store_root else {
            return Ok(false);
        };
        let identity = AccountIdentity::new(&snapshot.user_id, &snapshot.homeserver_url)
            .map_err(|_| restore_failed(IDENTITY_INVALID_CODE, IDENTITY_INVALID_DESCRIPTION))?;
        let was_suspended = self.suspension.is_suspended();
        let was_syncing = owners_attached
            && !was_suspended
            && self.core.attached_sync_owner().is_some_and(|owner| {
                !matches!(
                    owner.observe().readiness,
                    crate::app::sync::SyncReadiness::Idle
                )
            });

        // Stop live streams and sync, detach Core owners, and pause+drop the
        // old SDK Client so SQLite connections and locks close before reopen.
        let mut install = self.lifecycle.begin_install().await;
        if install
            .current()
            .is_none_or(|active| active.exclude_unverified_devices() == enabled)
        {
            return Ok(false);
        }
        self.retire_session_slots();
        let _ = self.core.stop_attached_sync().await;
        let _ = self.core.close().await;
        if let Some(old_session) = install.slot_mut().take() {
            old_session.persistence.lease().revoke();
            let _ = old_session.client.pause().await;
            drop(old_session);
        }

        // Reload the SDK Client from the existing Keychain vault & store with
        // the updated room_key_recipient_strategy.
        let (material, store_key) = {
            let secret_store = Arc::clone(&self.secret_store);
            let root = root.clone();
            let identity = identity.clone();
            run_blocking(move || {
                let vault = SecretStoreSessionVault {
                    store: Arc::clone(&secret_store),
                };
                let material = vault
                    .get(&SessionMaterialId::from_identity(&identity))
                    .map_err(|_| {
                        restore_failed(VAULT_UNAVAILABLE_CODE, VAULT_UNAVAILABLE_DESCRIPTION)
                    })?
                    .ok_or_else(|| {
                        restore_failed(MATERIAL_MISSING_CODE, MATERIAL_MISSING_DESCRIPTION)
                    })?;
                let store_key = store_key_for(&secret_store, &root, &identity)?;
                Ok((material, store_key))
            })
            .await
            .unwrap_or_else(|| {
                Err(restore_failed(
                    RESTORE_FAILED_CODE,
                    RESTORE_FAILED_DESCRIPTION,
                ))
            })?
        };
        let config = self
            .client_config(&root, &identity, store_key)
            .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        let client = build_unauthenticated_client(&config)
            .await
            .map_err(|error| {
                if store_build_needs_reset(&error) {
                    store_reset_required()
                } else {
                    restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION)
                }
            })?;
        let persistence = SessionPersistenceOwner::new();
        install_session_rotation_callbacks(
            &client,
            identity.clone(),
            Arc::clone(&self.secret_store),
            persistence.callback_lease(),
        )
        .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        if material.public_meta().is_ok_and(|meta| meta.is_oauth()) {
            client
                .oauth()
                .enable_cross_process_refresh_lock(
                    config.cross_process_store_lock_holder().to_owned(),
                )
                .await
                .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        }
        let outcome = restore_session_onto_client(&client, &identity, &material)
            .await
            .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        let reopened_snapshot = SessionSnapshot {
            session_generation: generation,
            user_id: outcome.meta.user_id,
            device_id: outcome.meta.device_id,
            homeserver_url: outcome.meta.homeserver_url,
            display_name: None,
            avatar_url: None,
            lifecycle: SessionLifecycle::Ready,
            crypto_ready: false,
        };
        self.core
            .open(reopened_snapshot)
            .await
            .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
        let client_for_sync = client.clone();
        install
            .publish(IosSession::new(
                client,
                persistence,
                generation,
                config.exclude_unverified_devices(),
            ))
            .await;
        drop(install);

        if owners_attached {
            self.attach_session_owners()
                .await
                .map_err(|_| restore_failed(RESTORE_FAILED_CODE, RESTORE_FAILED_DESCRIPTION))?;
            if was_suspended {
                let _ = client_for_sync.pause().await;
                self.suspension.suspend();
            } else if was_syncing {
                let _ = self.core.start_attached_sync().await;
                self.spawn_room_list_live();
                self.spawn_room_surface_owners(&client_for_sync);
            }
        }

        Ok(true)
    }

    /// Replace the live sync connection after an OS network change.
    ///
    /// iOS calls this when the network path comes back on another interface
    /// or its cost changes. A long-poll opened on the old path can look live
    /// until the SDK's poll and network timeouts expire; this replaces it at
    /// once. It never starts sync while suspended or before `start_sync`,
    /// and leaves a rejected session alone. Not `Core.command`.
    ///
    /// The restart runs through the lifecycle owner's recover gate, the one
    /// desktop's wake recovery uses: the installed session stays in the slot
    /// until it finishes, so it cannot interleave with a replacement. iOS
    /// never applies desktop's renderer cooldown.
    pub async fn restart_sync(&self) -> Result<SyncStartDto, SyncStartError> {
        let _lifecycle = self.sync_lifecycle.lock().await;
        let owner = if self.owners_attached().await {
            self.core.attached_sync_owner()
        } else {
            None
        }
        .ok_or_else(|| sync_start_failed(SYNC_NOT_ATTACHED_CODE, SYNC_NOT_ATTACHED_DESCRIPTION))?;
        if self.suspension.is_suspended() {
            return Ok(sync_start_dto_from_snapshot(owner.observe()));
        }
        self.lifecycle
            .recover_live(
                true,
                |_| Arc::clone(&owner),
                |_| sync_start_dto_from_snapshot(owner.observe()),
                |owner| async move {
                    owner
                        .restart_live()
                        .await
                        .map(sync_start_dto_from_snapshot)
                        .map_err(|_| {
                            sync_start_failed(SYNC_START_FAILED_CODE, SYNC_START_FAILED_DESCRIPTION)
                        })
                },
            )
            .await
    }

    pub async fn wipe_persisted_stores(
        &self,
        store_root: String,
    ) -> Result<LeftoverAckDto, LeftoverCommandError> {
        leftover_reject_oversize(store_root.len())?;
        let root = parse_store_root(&store_root).map_err(|_| {
            leftover_failed(
                LEFTOVER_STORE_ROOT_INVALID_CODE,
                LEFTOVER_STORE_ROOT_INVALID_DESCRIPTION,
            )
        })?;
        let root = root.to_path_buf();
        run_blocking(move || {
            if root.exists() {
                std::fs::remove_dir_all(&root)?;
            }
            Ok::<_, std::io::Error>(())
        })
        .await
        .and_then(Result::ok)
        .ok_or_else(|| leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION))?;
        Ok(LeftoverAckDto {
            status: LeftoverAckStatusDto::Wiped,
        })
    }

    /// The account whose local store a sign-in with `user` on
    /// `homeserver_url` opens: the one this username signed in to last time,
    /// else the guess from `server_name`, if that store exists. "Reset local
    /// data" after a failed sign-in targets this account, which behind a
    /// proxy host is not the guessed `@user:<chosen server>`.
    pub fn login_account_user_id(
        &self,
        user: String,
        homeserver_url: String,
        store_root: String,
        server_name: Option<String>,
    ) -> Option<String> {
        let user = LoginUser::parse(&user).ok()?;
        let root = parse_store_root(&store_root).ok()?;
        login_store_identity(root, &homeserver_url, &user, server_name.as_deref())
            .map(|identity| identity.user_id().to_owned())
    }

    /// Delete one account's local store and its store key: the second half
    /// of the user's sign-out (after [`Self::forget_session`]), or after the
    /// user confirmed the reset that a `store-reset-required` sign-in or
    /// restore asked for. The account's session material is deleted first:
    /// it names the wiped store's device, and restoring it onto an empty
    /// store would re-create that device ID. Other accounts' stores,
    /// root-level files and the homeserver account are untouched. Refused
    /// while any session is retained, so a live store is never removed
    /// underneath its client.
    ///
    /// The wipe is durable: if a file is still held open (the notification
    /// extension) or the Keychain refuses the delete, a "wipe pending"
    /// marker makes the next restore, sign-in or extension run finish it
    /// before anything opens the store.
    pub async fn reset_local_account_store(
        &self,
        user_id: String,
        homeserver_url: String,
        store_root: String,
    ) -> Result<LeftoverAckDto, LeftoverCommandError> {
        leftover_reject_oversize(store_root.len() + user_id.len() + homeserver_url.len())?;
        let failed = || leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION);
        let identity = AccountIdentity::new(&user_id, &homeserver_url).map_err(|_| failed())?;
        let root = parse_store_root(&store_root).map_err(|_| {
            leftover_failed(
                LEFTOVER_STORE_ROOT_INVALID_CODE,
                LEFTOVER_STORE_ROOT_INVALID_DESCRIPTION,
            )
        })?;
        // Like desktop's store recovery, keep the transition gate through the
        // wipe so a concurrent restore or sign-in cannot open this store.
        let _transition = self.lifecycle.lock_transition().await;
        if self.has_retained_client().await {
            return Err(failed());
        }
        let material = SessionMaterialId::from_identity(&identity);
        let target =
            crate::app::lifecycle::WipeTarget::resolve(root, identity).map_err(|_| failed())?;
        let secret_store = Arc::clone(&self.secret_store);
        let vault = SecretStoreKeyVault {
            store: Arc::clone(&self.secret_store),
        };
        run_blocking(move || {
            secret_store.delete(material.account()).is_ok()
                && crate::app::lifecycle::wipe_account_store_durably(&target, &vault).is_ok()
        })
        .await
        .filter(|wiped| *wiped)
        .ok_or_else(failed)?;
        Ok(LeftoverAckDto {
            status: LeftoverAckStatusDto::Wiped,
        })
    }

    /// Best-effort remote revocation on the already-loaded, exact device.
    /// No store restore or new client is permitted on the logout route.
    pub async fn revoke_server_session(
        &self,
        user_id: String,
        device_id: String,
        homeserver_url: String,
    ) -> Result<bool, LeftoverCommandError> {
        let identity = AccountIdentity::new(&user_id, &homeserver_url)
            .map_err(|_| leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION))?;
        let Ok(client) = self.retained_client().await else {
            return Ok(false);
        };
        let matches = client.user_id().map(|id| id.as_str()) == Some(identity.user_id())
            && client.device_id().map(|id| id.as_str()) == Some(device_id.as_str())
            && AccountIdentity::new(&user_id, client.homeserver().as_str())
                .ok()
                .as_ref()
                == Some(&identity);
        if !matches {
            return Err(leftover_failed(
                LEFTOVER_FAILED_CODE,
                LEFTOVER_FAILED_DESCRIPTION,
            ));
        }
        // A generation whose refresh was rejected never POSTs `/logout` with
        // its credentials (same policy as desktop `remote_logout_allowed`).
        let failure = self
            .core
            .attached_sync_owner()
            .and_then(|owner| owner.observe().failure_diagnostic_id);
        if !session_policy::remote_logout_allowed(None, failure) {
            return Ok(false);
        }
        // Voluntary Sign Out: a short bounded chance for pending room keys to
        // reach the server backup before this device's session is revoked.
        let _ = session_policy::wait_for_backup_steady_state(
            &client,
            IOS_LOGOUT_BACKUP_STEADY_STATE_TIMEOUT,
        )
        .await;
        Ok(matches!(
            tokio::time::timeout(
                std::time::Duration::from_secs(5),
                crate::app::auth::logout_sdk_client(&client)
            )
            .await,
            Ok(Ok(()))
        ))
    }

    /// The user's sign-out, local half: remove the account's authentication
    /// even when its SDK store cannot restore.
    ///
    /// Revokes the persistence lease, stops sync, deletes the session
    /// material from the vault (before Core closes, so the notification
    /// extension, which checks the material first, cannot open the store
    /// again), closes Core and drops the client. The Swift host then wipes
    /// the store and its key with [`Self::reset_local_account_store`]; a
    /// store left behind is wiped by the next sign-in.
    pub async fn forget_session(
        &self,
        user_id: String,
        homeserver_url: String,
    ) -> Result<LeftoverAckDto, LeftoverCommandError> {
        let identity = AccountIdentity::new(&user_id, &homeserver_url)
            .map_err(|_| leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION))?;
        if let Some(snapshot) = self
            .core
            .session_snapshot()
            .map_err(|_| leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION))?
        {
            if AccountIdentity::new(&snapshot.user_id, &snapshot.homeserver_url)
                .ok()
                .as_ref()
                != Some(&identity)
            {
                return Err(leftover_failed(
                    LEFTOVER_FAILED_CODE,
                    LEFTOVER_FAILED_DESCRIPTION,
                ));
            }
        }
        let store = Arc::clone(&self.secret_store);
        let material = SessionMaterialId::from_identity(&identity);
        self.local_logout(session_policy::CredentialCleanup::InLogout, move || {
            // A Keychain delete; deleting an absent entry succeeds.
            block_in_place_if_worker(|| store.delete(material.account()))
                .map_err(|_| leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION))
        })
        .await?;
        Ok(LeftoverAckDto {
            status: LeftoverAckStatusDto::Forgotten,
        })
    }

    /// Retire a generation whose refresh token the homeserver rejected.
    ///
    /// Generation-fenced: it acts only while that generation is installed and
    /// its sync owner still reports the authentication rejection. It stops
    /// sync, revokes the persistence lease, closes Core and forgets the vault
    /// session material. It never contacts the homeserver and never wipes:
    /// the user did not ask to leave. The store stays for the next password
    /// sign-in, which reuses it only when this records a soft logout and
    /// otherwise wipes it for a new device. Calling it again after retirement
    /// is a no-op.
    pub async fn retire_rejected_session(
        &self,
        session_generation: u64,
    ) -> Result<LeftoverAckDto, LeftoverCommandError> {
        let failed = || leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION);
        let retired = || LeftoverAckDto {
            status: LeftoverAckStatusDto::Retired,
        };
        // Latch a rejection the live owner reports now, before any teardown.
        self.note_attached_rejection();
        let latched = self
            .rejected_session
            .lock()
            .map_err(|_| failed())?
            .clone()
            .filter(|latched| latched.generation == session_generation);
        let snapshot = self.core.session_snapshot().map_err(|_| failed())?;
        let latched = match (&snapshot, latched) {
            // A different live generation, or one that never reported the
            // rejection, is refused and left alone.
            (Some(snapshot), _) if snapshot.session_generation != session_generation => {
                return Err(failed());
            }
            (Some(_), None) => return Err(failed()),
            (_, Some(latched)) => latched,
            // No live session and nothing latched for it: already retired.
            (None, None) => return Ok(retired()),
        };
        if snapshot.is_some() {
            // Local teardown only: logout() never contacts the homeserver.
            self.logout().await?;
        }
        // Forgetting is idempotent, so a repeat call after a partial failure
        // finishes the job.
        self.delete_session_material(&latched.identity)
            .await
            .map_err(|()| failed())?;
        // How the session ended decides the next sign-in. Best effort: a
        // missing soft-logout record only costs a new device.
        if let Some(paths) = latched
            .store_root
            .as_deref()
            .and_then(|root| crate::app::store::StorePaths::derive(root, &latched.identity).ok())
        {
            let _ = match latched.soft_logout_device_id.as_deref() {
                Some(device_id) => crate::app::lifecycle::record_soft_logout(&paths, device_id),
                None => crate::app::lifecycle::clear_session_end_record(&paths),
            };
        }
        Ok(retired())
    }

    pub async fn logout(&self) -> Result<LeftoverAckDto, LeftoverCommandError> {
        self.local_logout(session_policy::CredentialCleanup::HostOwned, || Ok(()))
            .await?;
        Ok(LeftoverAckDto {
            status: LeftoverAckStatusDto::LoggedOut,
        })
    }
}

impl SharedCore {
    /// Local teardown shared by [`Self::logout`] and [`Self::forget_session`].
    /// `cleanup` (vault material) runs after sync stopped and before Core
    /// closes, only for [`session_policy::CredentialCleanup::InLogout`].
    async fn local_logout(
        &self,
        credential_cleanup: session_policy::CredentialCleanup,
        cleanup: impl FnOnce() -> Result<(), LeftoverCommandError>,
    ) -> Result<(), LeftoverCommandError> {
        // Serialize teardown with foreground resume and release every store
        // before dropping ownership. This operation performs no remote logout.
        let _lifecycle = self.sync_lifecycle.lock().await;
        let failed = || leftover_failed(LEFTOVER_FAILED_CODE, LEFTOVER_FAILED_DESCRIPTION);
        // iOS policy: revoke the persistence fence first (a refresh landing
        // while sync stops must not write credentials back), stop sync and
        // pause the client, delete credentials when asked, close Core, then
        // retire the session and the shell slots. The first failure stops
        // teardown and leaves the session installed for a retry.
        let policy = session_policy::LogoutPolicy {
            credential_cleanup,
            ..session_policy::LogoutPolicy::IOS
        };
        self.lifecycle
            .logout_in_place(
                |active| {
                    (
                        active.client.clone(),
                        active.persistence.callback_lease(),
                        active.owners_attached(),
                    )
                },
                |installed| async move {
                    let attached = installed.as_ref().is_some_and(|(_, _, attached)| *attached);
                    session_policy::run_local_logout(
                        policy,
                        || {
                            if let Some((_, lease, _)) = &installed {
                                lease.revoke();
                            }
                        },
                        || async {
                            if attached {
                                self.core.stop_attached_sync().await.map_err(|_| failed())?;
                            }
                            if let Some((client, _, _)) = &installed {
                                client.pause().await.map_err(|_| failed())?;
                            }
                            Ok(())
                        },
                        cleanup,
                        // The lifecycle owner retires the session after Core closed.
                        || {},
                        || async { self.core.close().await.map(|_| ()).map_err(|_| failed()) },
                    )
                    .await
                },
                |_retired| self.retire_session_slots(),
            )
            .await?;
        Ok(())
    }
}

#[uniffi::export(async_runtime = "tokio")]
impl SharedCore {
    pub async fn recover(
        &self,
        recovery_key: String,
    ) -> Result<LeftoverAckDto, LeftoverCommandError> {
        let recovery_key = Zeroizing::new(recovery_key);
        leftover_reject_oversize(recovery_key.len())?;
        if recovery_key.is_empty() {
            return Err(leftover_failed(
                LEFTOVER_FAILED_CODE,
                LEFTOVER_FAILED_DESCRIPTION,
            ));
        }
        // Recovery requires live secret-storage I/O. Planted tests stay
        // fail-closed and never echo the recovery key.
        Err(leftover_failed(
            LEFTOVER_UNAVAILABLE_CODE,
            LEFTOVER_UNAVAILABLE_DESCRIPTION,
        ))
    }
}

// Proc-macro exports (UniFFI library mode). Their Swift signatures are pinned
// by synara-ios/SynaraCore/api/synara_core.swift-api.txt.
#[uniffi::export(async_runtime = "tokio")]
impl SharedCore {
    pub async fn session_snapshot(&self) -> Result<SessionSnapshotDto, SessionStatusError> {
        let snapshot = self
            .core
            .session_status_snapshot()
            .map_err(map_session_status_core_error)?;
        session_snapshot_dto_from_public(snapshot)
    }

    pub async fn sync_status(&self) -> Result<SyncStatusDto, SessionStatusError> {
        // Swift polls this while the session is live; it is the iOS watchdog.
        self.retry_failed_session_save(std::time::Instant::now())
            .await;
        if let Some(owner) = self.core.attached_sync_owner() {
            let observed = owner.observe();
            // Record the rejected generation before any teardown can drop the owner.
            self.note_authentication_rejection(
                observed.failure_diagnostic_id,
                observed.failure_diagnostic_id == Some(SYNC_AUTHENTICATION_FAILURE_DIAGNOSTIC_ID)
                    && owner.rejection_is_soft_logout(),
            );
            return sync_status_from_owner_snapshot(
                observed,
                self.core.attached_timeline_owner().is_some(),
            )
            .map(|status| SyncStatusDto {
                suspended: self.suspension.is_suspended(),
                ..status
            });
        }
        let snapshot = self
            .core
            .sync_status()
            .await
            .map_err(map_session_status_core_error)?;
        sync_status_dto_from_public(snapshot)
    }
}
