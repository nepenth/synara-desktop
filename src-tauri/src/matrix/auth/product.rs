//! D0.1–D0.3 product password-login, native session, sync, and timeline ownership.
//!
//! This is the only desktop product boundary for password login. The live
//! `matrix_sdk::Client` and all access/refresh tokens remain in the Rust host.

use std::path::{Path, PathBuf};

use std::sync::Arc;

use std::time::{Duration, Instant, SystemTime};

#[cfg(test)]
use matrix_sdk::ruma::{
    api::client::room::{create_room, Visibility},
    Int, OwnedRoomOrAliasId, OwnedServerName, OwnedUserId,
};

use matrix_sdk::{
    media::{MediaFormat, MediaRequestParameters},
    ruma::{
        api::client::uiaa, events::room::MediaSource, OwnedEventId, OwnedMxcUri, OwnedRoomId,
        OwnedTransactionId,
    },
    Client,
};

#[cfg(test)]
use super::LoginFlow;

use mime::Mime;

use serde::Serialize;

use synara_core::platform::{
    PlatformCrossSigningOwnIdentity, PlatformCrossSigningPrivateState, PlatformCrossSigningStatus,
    PlatformCryptoCrossSigningState, PlatformCryptoStatus, PlatformMediaConfig,
    PlatformMediaConfigError, PlatformSecretStorageAction, PlatformSecretStorageMissingSecrets,
    PlatformSecretStorageState, PlatformSecretStorageStatus, PlatformSecretStorageStatusError,
};

use tauri::{AppHandle, Emitter, Manager, State};

use tokio::sync::Mutex;

use zeroize::Zeroize;

use super::{
    complete_password_reset, consume_soft_logout_record, forget_login_account,
    inspect_sign_in_store, login_ephemeral_user_id, login_store_identity, login_with_password,
    normalize_homeserver_url, password_reset_ephemeral_user_id, register_ephemeral_user_id,
    register_submit, remember_login_account, request_password_email_token,
    request_register_email_token, wipe_leftover_store, AuthError, DetachedSignIn, LoginOptions,
    LoginUser, PasswordEmailTokenResult, PasswordResetOutcome, RegisterAuthStage,
    RegisterFlowsProbe, RegisterSubmitOutcome, RegisterUiaFlow, SignInStore,
};

use crate::matrix::account_data::{
    NativeAgentApprovalHistorySnapshot, NativeGlobalImagePacksSnapshot, NativeImagePackOwner,
    NativeLaterSnapshot, NativeMDirectMutationResult, NativeMDirectSnapshot,
    NativeRoomImagePacksSnapshot, NativeRoomNotesSnapshot, NativeUserImagePackSnapshot,
    RoomNoteMoveDirection, SynaraLaterItem, SynaraRoomNoteItem,
};

use crate::matrix::backup::live::{
    self as live_backup, NativeBackupOperationResult, NativeBackupStatus,
};

use crate::matrix::client_builder::{
    build_unauthenticated_client, desktop_client_config, ClientBuilderError,
};

use crate::matrix::cross_signing::live::{NativeCrossSigningSetupResult, NativeCrossSigningStatus};

use crate::matrix::dehydrated_devices::NativeDehydratedDevicesOwner;

use crate::matrix::devices::{NativeDeviceDeleteResult, NativeDeviceOwner, NativeDeviceSnapshot};

#[cfg(test)]
use crate::matrix::lifecycle::load_session_material;
use crate::matrix::lifecycle::{
    persist_session_after_login, restore_session_from_vault, restore_session_onto_client,
    KeyringSessionMaterialVault, SessionMaterial,
};

use crate::matrix::notifications::NativeNotificationObservationOwner;

use crate::matrix::presence::NativePresenceOwner;

use crate::matrix::room_keys::{
    live::{
        self as live_room_keys, NativeRoomKeyFileSelection, NativeRoomKeyTransferResult,
        NativeRoomKeyTransferStatus, SelectedRoomKeyImport,
    },
    RoomKeyTransferFlow,
};

use crate::matrix::room_list::{InviteAvatarHandles, NativeInviteSnapshot, NativeRoomListSnapshot};

use crate::matrix::room_profile::NativeRoomJoinRuleOwner;

use crate::matrix::rtc_transports::NativeRtcTransportsOwner;

use crate::matrix::secret_storage::live::{
    self as live_secret_storage, NativeMissingSecret, NativeSecretStorageAction,
    NativeSecretStorageOperationResult, NativeSecretStorageState, NativeSecretStorageStatus,
};

use crate::matrix::send::{AttachmentEnqueue, AttachmentKind, AttachmentSendQueue};

use crate::matrix::spaces::{
    NativeRestrictedJoinReparentResult, NativeSpaceChildMutationResult,
    NativeSpaceChildrenSnapshot, NativeSpaceHierarchySnapshot, NativeSpaceParentsSnapshot,
};

use crate::matrix::store::{
    get_or_migrate_store_key, migrate_store_to_current, reset_store_for_recovery,
    store_key_after_confirmed_reset, AccountIdentity, KeyringStoreKeyVault, StoreKeyMaterial,
    StoreKeyVault, StoreKeyVaultError, StoreMigrationError, StorePaths,
};

use crate::matrix::sync::{
    build_sync_service, suspend_detected, unconfigured_snapshot, SyncError, SyncIntent,
    SyncReadinessSnapshot, SyncServiceConfig, SyncServiceOwner, SUSPEND_WALL_SKEW,
};

use crate::matrix::timeline::{
    NativeComposerClearReplyDraftRequest, NativeComposerReplyDraftReadback,
    NativeComposerReplyDraftRoomRequest, NativeComposerSetReplyDraftRequest,
    NativePinnedEventsRequest, NativeReactionMutationResult, NativeTimelineActionReadback,
    NativeTimelineCallDeclineRequest, NativeTimelineCloseRequest, NativeTimelineEditTextRequest,
    NativeTimelineEventReadback, NativeTimelineForwardMediaRequest,
    NativeTimelineForwardTextRequest, NativeTimelineJumpLatestRequest, NativeTimelineOpenReadback,
    NativeTimelineOpenRequest, NativeTimelineOwner, NativeTimelinePinRequest,
    NativeTimelinePollVoteRequest, NativeTimelineReadAction, NativeTimelineReadStateRequest,
    NativeTimelineRedactRequest, NativeTimelineReportRequest, NativeTimelineViewPaginationRequest,
    PinnedEventsSnapshot, TimelineMediaSource,
};

use crate::matrix::typing::{NativeTypingOwner, NativeTypingSnapshot};

use crate::matrix::user_profile::NativeOwnProfileOwner;

use crate::matrix::user_status::NativeUserStatusOwner;

use crate::matrix::verification::live::{
    NativeVerificationInbox, NativeVerificationOwner, NativeVerificationRequest,
};

use crate::matrix::widgets::NativeWidgetOwner;

use synara_core::app::media_cache::NativeMediaRetentionOwner;

/// Non-secret account locator; the wire shape is owned by Core.
pub use synara_core::app::lifecycle::session::SessionLocator as MatrixLoginIdentity;
use synara_core::app::lifecycle::session::{InstalledSession, SessionLifecycleOwner};

// Core owns the public session, crypto and cross-signing status types; the
// desktop returns them from Tauri commands unchanged.
pub use synara_core::{MatrixCryptoStatus, MatrixSessionSnapshot};

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixAuthCommandError {
    pub code: &'static str,
    pub message: &'static str,
    pub diagnostic_id: String,
    /// Send-queue transaction id of a wedged send; absent otherwise.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub transaction_id: Option<String>,
    /// The server's retry hint for a rate-limited request; absent otherwise.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub retry_after_ms: Option<u64>,
}

pub use synara_core::app::media::{
    MatrixMediaConfigResult, MatrixMediaPreviewSnapshot, MatrixUploadMediaResult,
};

#[cfg(test)]
pub use synara_core::app::media::{MatrixMediaDownloadRequest, MatrixMediaDownloadResult};

pub use synara_core::app::members::NativeRoomMembersSnapshot;

pub use synara_core::app::send::{
    MatrixPollRespondResult, MatrixSendAttachmentResult, MatrixSendPollResult, MatrixSendTextResult,
};

pub use synara_core::app::user_profile::MatrixProfileWriteResult;

pub use synara_core::app::members::NativePowerLevelWriteResult;

pub use synara_core::app::room_ops::MatrixRoomCreateRequest;

#[cfg(test)]
pub use synara_core::app::room_ops::{
    MatrixRoomCreateContent, MatrixRoomCreatePowerLevels, MatrixRoomCreatePreset,
    MatrixRoomCreateVisibility,
};

/// Soft IPC/body cap for one-shot composer attachment transfer (bytes).
const MAX_ATTACHMENT_IPC_BYTES: usize = 32 * 1024 * 1024;

/// Soft IPC/body cap for one-shot user-avatar media transfer (bytes).
/// Avatars are small images; 8 MiB is generous and keeps the webview buffer
/// bounded (well under the 32 MiB attachment cap).
const MAX_AVATAR_IPC_BYTES: usize = 8 * 1024 * 1024;

impl MatrixAuthCommandError {
    pub(crate) fn new(
        code: &'static str,
        message: &'static str,
        diagnostic_id: impl Into<String>,
    ) -> Self {
        Self {
            code,
            message,
            diagnostic_id: diagnostic_id.into(),
            transaction_id: None,
            retry_after_ms: None,
        }
    }

    /// Carries the homeserver's `retry_after_ms` so the renderer can say how
    /// long to wait.
    pub(crate) fn with_retry_after_ms(mut self, retry_after_ms: Option<u64>) -> Self {
        self.retry_after_ms = retry_after_ms;
        self
    }

    /// Names the send-queue request a rejection belongs to, so the shell can
    /// find its failed timeline row (Retry / Discard).
    pub(crate) fn with_transaction_id(mut self, transaction_id: impl Into<String>) -> Self {
        self.transaction_id = Some(transaction_id.into());
        self
    }

    fn invalid_input(diagnostic_id: &'static str) -> Self {
        Self::new(
            "InvalidRequest",
            "The native Matrix login request is invalid.",
            diagnostic_id,
        )
    }

    fn unavailable(diagnostic_id: &'static str) -> Self {
        Self::new(
            "Unknown",
            "Native Matrix session storage is unavailable.",
            diagnostic_id,
        )
    }
}

/// One installed desktop session: the SDK client and every live owner. Fields
/// stay private to the auth module; only `MatrixAuthState` exposes the slot.
pub struct ManagedMatrixSession {
    client: Client,
    session_persistence: SessionPersistenceOwner,
    identity: MatrixLoginIdentity,
    sync: Arc<SyncServiceOwner>,
    invite_avatars: Arc<tokio::sync::Mutex<InviteAvatarHandles>>,
    timelines: Arc<NativeTimelineOwner>,
    attachments: AttachmentSendQueue,
    verification: Arc<NativeVerificationOwner>,
    devices: Arc<NativeDeviceOwner>,
    dehydrated_devices: Arc<NativeDehydratedDevicesOwner>,
    _image_packs: Arc<NativeImagePackOwner>,
    typing: Arc<NativeTypingOwner>,
    presence: Arc<NativePresenceOwner>,
    rtc_transports: Arc<NativeRtcTransportsOwner>,
    user_status: Arc<NativeUserStatusOwner>,
    widgets: Arc<NativeWidgetOwner>,
    join_rules: Arc<NativeRoomJoinRuleOwner>,
    _own_profile: NativeOwnProfileOwner,
    _media_retention: NativeMediaRetentionOwner,
    /// Emits `matrix-room-list-updated`; dropping the session aborts it.
    _room_list_live: synara_core::app::room_list::NativeRoomListOwner,
    /// Core→renderer observation stream; retired on logout, dropped with
    /// the session.
    notification_observations: Arc<NativeNotificationObservationOwner>,
    room_key_transfer: Arc<Mutex<RoomKeyTransferFlow>>,
    selected_room_key_import: Option<SelectedRoomKeyImport>,
    next_room_key_import_selection_id: u64,
    exclude_unverified_devices: bool,
}

/// Desktop session state. The slot, transition gate, generation counter,
/// pending credential cleanup, store-recovery capability, recover gate and
/// maintenance state all live in the shared Core owner; this shell adds only
/// its Tauri/keyring adapters on top.
#[derive(Default)]
pub struct MatrixAuthState {
    lifecycle: SessionLifecycleOwner<ManagedMatrixSession>,
    /// The account whose session the rejection watcher retired last, until a
    /// new session installs. A confirmed Log Out that arrives after that
    /// retirement (the locator is already gone) still wipes this account.
    server_ended_account: std::sync::Mutex<Option<AccountIdentity>>,
    /// Cancel signal for an in-flight desktop OAuth 2.0 loopback sign-in.
    oauth_cancel_tx: std::sync::Mutex<Option<tokio::sync::oneshot::Sender<()>>>,
}

impl std::ops::Deref for MatrixAuthState {
    type Target = SessionLifecycleOwner<ManagedMatrixSession>;

    fn deref(&self) -> &Self::Target {
        &self.lifecycle
    }
}

impl InstalledSession for ManagedMatrixSession {
    fn session_generation(&self) -> u64 {
        self.sync.session_generation()
    }
}

impl MatrixAuthState {
    /// Stop the installed session's sync before the process exits, within
    /// `bound`. Quit must never hang on a slow homeserver or a held session
    /// lock, so both the lock wait and the stop share the bound. Returns
    /// whether a sync owner was stopped in time.
    #[cfg(test)]
    pub(crate) async fn hold_session_lock_for_test(&self) -> impl Sized + '_ {
        self.session.lock().await
    }

    pub async fn stop_sync_for_exit(&self, bound: Duration) -> bool {
        tokio::time::timeout(bound, async {
            let sync = self
                .session
                .lock()
                .await
                .as_ref()
                .map(|active| Arc::clone(&active.sync));
            match sync {
                Some(sync) => sync.stop().await.is_ok(),
                None => false,
            }
        })
        .await
        .unwrap_or(false)
    }

    pub fn new() -> Self {
        Self::default()
    }

    pub(crate) fn note_server_ended_account(&self, account: AccountIdentity) {
        if let Ok(mut slot) = self.server_ended_account.lock() {
            *slot = Some(account);
        }
    }

    pub(crate) fn server_ended_account(&self) -> Option<AccountIdentity> {
        self.server_ended_account
            .lock()
            .ok()
            .and_then(|slot| slot.clone())
    }

    /// A new session installs: an older retirement no longer names the
    /// account a Log Out would wipe.
    pub(crate) fn forget_server_ended_account(&self) {
        if let Ok(mut slot) = self.server_ended_account.lock() {
            *slot = None;
        }
    }

    pub(crate) fn replace_oauth_cancel_tx(&self, tx: tokio::sync::oneshot::Sender<()>) {
        if let Ok(mut slot) = self.oauth_cancel_tx.lock() {
            if let Some(previous) = slot.replace(tx) {
                let _ = previous.send(());
            }
        }
    }

    pub(crate) fn clear_oauth_cancel_tx(&self) {
        if let Ok(mut slot) = self.oauth_cancel_tx.lock() {
            *slot = None;
        }
    }

    pub(crate) fn cancel_oauth_login(&self) -> bool {
        if let Ok(mut slot) = self.oauth_cancel_tx.lock() {
            if let Some(tx) = slot.take() {
                let _ = tx.send(());
                return true;
            }
        }
        false
    }

    /// The installed session's generation and account. The session lock is
    /// held only to copy them, never across a caller's await.
    pub async fn active_session_binding(&self) -> Option<(u64, String)> {
        self.session.lock().await.as_ref().map(|active| {
            (
                active.sync.session_generation(),
                active.identity.user_id.clone(),
            )
        })
    }

    /// Retry a failed save of the current in-memory tokens.
    ///
    /// Returns `None` when nothing needs saving, otherwise whether the write
    /// succeeded. The keyring write is synchronous D-Bus/Keychain work, so it
    /// runs on a blocking thread with a timeout and without the session mutex.
    /// The persistence lease still fences it: logout revokes the lease first.
    async fn retry_failed_session_save(&self, app: &AppHandle) -> Option<bool> {
        let (lease, client, identity, generation) = {
            let session = self.session.lock().await;
            let active = session.as_ref()?;
            let lease = active.session_persistence.callback_lease();
            if !lease.save_failed() {
                return None;
            }
            (
                lease,
                active.client.clone(),
                active.identity.clone(),
                active.sync.session_generation(),
            )
        };
        let root = app_data_root(app);
        let write = tauri::async_runtime::spawn_blocking(move || {
            root.and_then(|root| {
                let account = account_identity(&identity)?;
                let saved = lease.save_credentials(
                    || ensure_logout_retry_locator(&root, &identity),
                    || {
                        persist_session_after_login(
                            &client,
                            &account,
                            &KeyringSessionMaterialVault::new(),
                        )
                        .map(|_| ())
                        .map_err(map_session_rotation_persist_error)
                    },
                );
                record_session_rotation_outcome(&root, &saved);
                saved
            })
        });
        let saved = matches!(
            tokio::time::timeout(KEYRING_RETRY_TIMEOUT, write).await,
            Ok(Ok(Ok(())))
        );
        let _ = app.emit(
            "matrix-session-persistence",
            serde_json::json!({ "sessionGeneration": generation, "saved": saved }),
        );
        Some(saved)
    }

    /// Read the current SDK sync owner as the existing safe readiness DTO.
    ///
    /// This remains desktop-owned: no client, credential, store handle, or raw
    /// SDK diagnostic leaves `MatrixAuthState`. The desktop `Platform` adapter
    /// normalizes this legacy DTO into its string-free Core projection locally.
    pub(crate) async fn sync_status_snapshot(&self) -> SyncReadinessSnapshot {
        let session = self.session.lock().await;
        match session.as_ref() {
            Some(active) => active.sync.observe(),
            None => unconfigured_snapshot(self.current_generation()),
        }
    }

    /// Restart the live SyncService after OS suspend while retaining the
    /// session transition gate through stop/start. Release the recovery gate
    /// during SDK work, and release the session gate before recovery bookkeeping.
    /// Concurrent renderer and watchdog calls share an in-flight flag so we
    /// do not stop/start twice on the same wake. Renderer IPC keeps a
    /// wall-clock cooldown; the native watchdog skips that cooldown after a
    /// proven suspend because monotonic time does not advance during sleep.
    pub(crate) async fn recover_sync_after_wake(&self) -> Result<SyncReadinessSnapshot, SyncError> {
        self.recover_live_sync(false).await
    }

    pub(crate) async fn recover_sync_after_detected_suspend(
        &self,
    ) -> Result<SyncReadinessSnapshot, SyncError> {
        self.recover_live_sync(true).await
    }

    async fn recover_live_sync(
        &self,
        ignore_cooldown: bool,
    ) -> Result<SyncReadinessSnapshot, SyncError> {
        self.recover_live(
            ignore_cooldown,
            |active| active.sync.clone(),
            |active| match active {
                Some(active) => active.sync.observe(),
                None => unconfigured_snapshot(self.current_generation()),
            },
            |owner| async move { owner.apply_intent(SyncIntent::Resume).await },
        )
        .await
    }

    /// Read the existing crypto-status observation as a closed Core projection.
    ///
    /// This intentionally keeps the auth mutex held while the live SDK crypto
    /// owner is sampled, matching the pre-Core command behavior. The desktop
    /// remains the sole Client/crypto/store owner: only a generation, boolean,
    /// and fixed coarse state leave this method.
    pub(crate) async fn crypto_status_projection(&self) -> PlatformCryptoStatus {
        let session = self.session.lock().await;
        let Some(active) = session.as_ref() else {
            return PlatformCryptoStatus::new(
                self.current_generation(),
                false,
                PlatformCryptoCrossSigningState::Unavailable,
            )
            .expect("unavailable is a valid closed crypto projection");
        };

        let cross_signing = active.client.encryption().cross_signing_status().await;
        let (encryption_enabled, cross_signing_state) = match cross_signing.as_ref() {
            None => (false, PlatformCryptoCrossSigningState::Unavailable),
            Some(status) => (
                true,
                crypto_cross_signing_state(
                    status.is_complete(),
                    status.has_master,
                    status.has_self_signing,
                    status.has_user_signing,
                ),
            ),
        };
        PlatformCryptoStatus::new(
            active.sync.session_generation(),
            encryption_enabled,
            cross_signing_state,
        )
        .expect("desktop crypto observation must map to a valid closed projection")
    }

    /// Read the exact legacy cross-signing observation as a closed Core projection.
    ///
    /// Clone the live SDK client under the auth mutex, then release that mutex
    /// before identity lookup. Holding the mutex across `request_user_identity`
    /// (`/keys/query`) stalled Settings → Devices on a spinner because sync
    /// could not progress. Prefer the local crypto-store identity so the page
    /// can render without a network round trip; bound the homeserver fetch.
    /// That fetch shares the device owner's once-per-generation own-user
    /// query gate: its answer re-sets the SDK verification state, and this
    /// projection runs on every device/security wakeup.
    pub(crate) async fn cross_signing_status_projection(
        &self,
    ) -> Result<PlatformCrossSigningStatus, synara_core::platform::PlatformCrossSigningStatusError>
    {
        let (client, devices, session_generation) = {
            let session = self.session.lock().await;
            let active = session
                .as_ref()
                .ok_or(synara_core::platform::PlatformCrossSigningStatusError::NoSession)?;
            (
                active.client.clone(),
                Arc::clone(&active.devices),
                active.sync.session_generation(),
            )
        };

        let encryption = client.encryption();
        let private_status = encryption.cross_signing_status().await;
        let Some(user_id) = client.user_id() else {
            return Err(synara_core::platform::PlatformCrossSigningStatusError::UserMissing);
        };
        let local_identity = encryption.get_user_identity(user_id).await.map_err(|_| {
            synara_core::platform::PlatformCrossSigningStatusError::IdentityQueryFailed
        })?;
        let own_identity = match local_identity {
            Some(identity) => Some(identity),
            // Once the own-user query has run this generation, the SDK keeps
            // the local identity current from sync; a missing one is missing.
            None if !devices.own_keys_query().try_begin() => None,
            None => {
                let fetched = tokio::time::timeout(
                    Duration::from_secs(8),
                    encryption.request_user_identity(user_id),
                )
                .await;
                devices
                    .own_keys_query()
                    .finish(matches!(fetched, Ok(Ok(_))));
                match fetched {
                    Ok(Ok(identity)) => identity,
                    Ok(Err(_)) => {
                        return Err(
                            synara_core::platform::PlatformCrossSigningStatusError::IdentityQueryFailed,
                        );
                    }
                    Err(_) => None,
                }
            }
        };

        let private_state = match private_status.as_ref() {
            None => PlatformCrossSigningPrivateState::Unavailable,
            Some(status) => cross_signing_private_state(
                status.is_complete(),
                status.has_master,
                status.has_self_signing,
                status.has_user_signing,
            ),
        };
        let own_identity = match own_identity.as_ref() {
            Some(identity) if identity.is_verified() => PlatformCrossSigningOwnIdentity::Verified,
            Some(_) => PlatformCrossSigningOwnIdentity::Unverified,
            None if matches!(private_state, PlatformCrossSigningPrivateState::Complete) => {
                // Local private keys exist but the identity query did not
                // return. Offer verification instead of hanging the Devices
                // page on a spinner.
                PlatformCrossSigningOwnIdentity::Unverified
            }
            None => PlatformCrossSigningOwnIdentity::Missing,
        };
        PlatformCrossSigningStatus::new(session_generation, private_state, own_identity)
    }

    /// Read secret-storage status through the desktop-owned Matrix session.
    ///
    /// This retains the pre-Core status command's auth mutex across every
    /// existing SDK observation and reduces its legacy DTO locally to fixed
    /// booleans/enums. No recovery material, key id, account-data value, SDK
    /// object, or raw diagnostic reaches the Platform/Core seam.
    pub(crate) async fn secret_storage_status_projection(
        &self,
    ) -> Result<PlatformSecretStorageStatus, PlatformSecretStorageStatusError> {
        let session = self.session.lock().await;
        let active = session
            .as_ref()
            .ok_or(PlatformSecretStorageStatusError::NoSession)?;
        let status = live_secret_storage::status(&active.client, active.sync.session_generation())
            .await
            .map_err(map_secret_storage_status_error)?;
        platform_secret_storage_status(status)
    }

    /// Read the upload-size config through the desktop-owned SDK client.
    ///
    /// This preserves the pre-Core `matrix_media_config` concurrency contract
    /// exactly: clone the SDK Client while holding the auth mutex, release that
    /// mutex, then allow `load_or_fetch_max_upload_size` to use its cache or
    /// network. `Client` is reference-counted and the old command already did
    /// this, so logout/session replacement may proceed without invalidating the
    /// in-flight client/cache load. Core receives only the closed scalar result.
    pub(crate) async fn media_config_projection(
        &self,
    ) -> Result<PlatformMediaConfig, PlatformMediaConfigError> {
        let client = {
            let session = self.session.lock().await;
            let active = session
                .as_ref()
                .ok_or(PlatformMediaConfigError::NoSession)?;
            active.client.clone()
        };
        let upload_size = client
            .load_or_fetch_max_upload_size()
            .await
            .map_err(|_| PlatformMediaConfigError::LoadFailed)?;
        let upload_size = u64::try_from(i64::from(upload_size))
            .map_err(|_| PlatformMediaConfigError::UnsafeSize)?;
        PlatformMediaConfig::new(upload_size)
    }

    /// Resolve an opaque V-ROOMS invite-avatar capability for the native URI
    /// protocol. The handle is valid only for the live session generation and
    /// never reveals its MXC source to the webview or command IPC.
    pub async fn resolve_invite_avatar(
        &self,
        handle: &str,
    ) -> Option<(Client, crate::matrix::room_list::InviteAvatarSource)> {
        let session = self.session.lock().await;
        let active = session.as_ref()?;
        let source = active
            .invite_avatars
            .lock()
            .await
            .resolve(active.sync.session_generation(), handle)?;
        Some((active.client.clone(), source))
    }

    /// Resolve a stream/session-bound V-TIMELINE media capability. Neither the
    /// SDK media source nor downloaded bytes cross command IPC.
    pub async fn resolve_timeline_media(
        &self,
        handle: &str,
    ) -> Option<(Client, TimelineMediaSource)> {
        // Clone the owners and release the session mutex before resolving.
        // Handles resolve without the timeline registry lock, so a room that
        // is opening or paging on a slow network does not stall media.
        let (client, timelines) = {
            let session = self.session.lock().await;
            let active = session.as_ref()?;
            (active.client.clone(), Arc::clone(&active.timelines))
        };
        let source = timelines.resolve_media(handle).await?;
        Some((client, source))
    }

    /// Live session client for plain `mxc://` display through the media protocol.
    pub(crate) async fn media_client(&self) -> Option<Client> {
        let session = self.session.lock().await;
        session.as_ref().map(|active| active.client.clone())
    }
}

/// Upper bound for one watchdog keyring write before the tick moves on.
const KEYRING_RETRY_TIMEOUT: Duration = Duration::from_secs(10);

use synara_core::app::lifecycle::session::RejectedGeneration;

impl From<synara_core::app::lifecycle::session::SessionFault> for MatrixAuthCommandError {
    fn from(fault: synara_core::app::lifecycle::session::SessionFault) -> Self {
        use synara_core::app::lifecycle::session::SessionFaultKind;
        let code = match fault.kind {
            SessionFaultKind::InvalidRequest => "InvalidRequest",
            SessionFaultKind::Forbidden => "Forbidden",
            SessionFaultKind::Unavailable => "Unknown",
        };
        Self::new(code, fault.message, fault.diagnostic_id)
    }
}

impl synara_core::app::lifecycle::session::HasDiagnosticId for MatrixAuthCommandError {
    fn diagnostic_id(&self) -> &str {
        &self.diagnostic_id
    }
}

/// Restart SyncService when wall time jumps ahead of monotonic time (OS sleep).
/// Linux sleep often leaves the webview visible, so renderer hooks never run.
pub fn spawn_suspend_resume_watch(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(5));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut previous_wall = SystemTime::now();
        let mut previous_mono = Instant::now();
        loop {
            interval.tick().await;
            let now_wall = SystemTime::now();
            let now_mono = Instant::now();
            let slept = suspend_detected(
                previous_wall,
                previous_mono,
                now_wall,
                now_mono,
                SUSPEND_WALL_SKEW,
            );
            previous_wall = now_wall;
            previous_mono = now_mono;
            let Some(state) = app.try_state::<MatrixAuthState>() else {
                continue;
            };
            let snapshot = state.sync_status_snapshot().await;
            let rejected = snapshot.failure_diagnostic_id
                == Some(synara_core::app::sync::SYNC_AUTHENTICATION_FAILURE_DIAGNOSTIC_ID);
            let core = app.try_state::<Arc<synara_core::Core>>();
            let log_app = app.clone();
            let retire_app = app.clone();
            let retire_state = state.clone();
            let cleanup_app = app.clone();
            // Shared maintenance: retry a failed save of the current in-memory
            // tokens (never the old refresh token), finish a pending credential
            // cleanup under the transition gate, and retire a rejected
            // generation through the fenced local logout. None of these erase
            // the crypto store, POST /logout, or send the rejected token.
            state
                .maintenance_tick(
                    now_mono,
                    || state.retry_failed_session_save(&app),
                    |identity| {
                        // Keyring deletes are synchronous D-Bus/Keychain work.
                        tokio::task::block_in_place(|| {
                            app_data_root(&cleanup_app).and_then(|root| {
                                clear_native_logout_material(
                                    &KeyringSessionMaterialVault::new(),
                                    identity,
                                    &root,
                                )
                            })
                        })
                    },
                    rejected.then_some(RejectedGeneration {
                        generation: snapshot.session_generation,
                        core_present: core.is_some(),
                    }),
                    |line| {
                        crate::desktop_logging::desktop_append_log(
                            log_app.clone(),
                            "native".into(),
                            line.to_owned(),
                        )
                    },
                    |generation| async move {
                        let core = core.expect("retire runs only when Core is present");
                        matrix_logout(retire_app, retire_state, core, Some(generation), None)
                            .await
                            .map(|_| ())
                    },
                )
                .await;
            if rejected || !slept {
                continue;
            }
            if let Err(error) = state.recover_sync_after_detected_suspend().await {
                eprintln!(
                    "[synara] sync resume after suspend failed: {}",
                    error.diagnostic_id()
                );
            }
        }
    });
}

/// Reduce the existing desktop-only secret-storage DTO before it reaches Core.
///
/// `NativeSecretStorageStatus` can contain a dynamic public list locally; this
/// conversion collapses its four known labels into fixed bits before returning.
fn platform_secret_storage_status(
    status: NativeSecretStorageStatus,
) -> Result<PlatformSecretStorageStatus, PlatformSecretStorageStatusError> {
    let state = match status.state {
        NativeSecretStorageState::Unavailable => PlatformSecretStorageState::Unavailable,
        NativeSecretStorageState::NotSetUp => PlatformSecretStorageState::NotSetUp,
        NativeSecretStorageState::Locked => PlatformSecretStorageState::Locked,
        NativeSecretStorageState::Ready => PlatformSecretStorageState::Ready,
    };
    let action = match status.action {
        NativeSecretStorageAction::BootstrapRequired => {
            PlatformSecretStorageAction::BootstrapRequired
        }
        NativeSecretStorageAction::UnlockRequired => PlatformSecretStorageAction::UnlockRequired,
        NativeSecretStorageAction::None => PlatformSecretStorageAction::None,
    };
    let missing_secrets = PlatformSecretStorageMissingSecrets::new(
        status
            .missing_secrets
            .contains(&NativeMissingSecret::CrossSigningMaster),
        status
            .missing_secrets
            .contains(&NativeMissingSecret::CrossSigningSelfSigning),
        status
            .missing_secrets
            .contains(&NativeMissingSecret::CrossSigningUserSigning),
        status
            .missing_secrets
            .contains(&NativeMissingSecret::EncryptionBackup),
    );
    PlatformSecretStorageStatus::new(
        status.session_generation,
        state,
        status.exists,
        status.unlocked,
        status.default_key_set,
        status.passphrase_configured,
        status.bootstrap_ready,
        missing_secrets,
        action,
    )
}

/// Map only the three exact legacy status failures to closed Platform errors.
/// Any unexpected local result fails closed without moving a diagnostic string.
fn map_secret_storage_status_error(
    error: MatrixAuthCommandError,
) -> PlatformSecretStorageStatusError {
    match error.diagnostic_id.as_str() {
        "v-crypto.4-status-default-key-failed" => {
            PlatformSecretStorageStatusError::DefaultKeyLoadFailed
        }
        "v-crypto.4-status-key-info-failed" => PlatformSecretStorageStatusError::KeyInfoLoadFailed,
        "v-crypto.4-status-secret-check-failed" => {
            PlatformSecretStorageStatusError::SecretCheckFailed
        }
        _ => PlatformSecretStorageStatusError::InvalidSnapshot,
    }
}

/// Reduce the current desktop SDK observation to only the existing coarse
/// cross-signing vocabulary. The inputs are booleans so no SDK type can cross
/// the Platform/Core seam.
fn crypto_cross_signing_state(
    is_complete: bool,
    has_master: bool,
    has_self_signing: bool,
    has_user_signing: bool,
) -> PlatformCryptoCrossSigningState {
    if is_complete {
        PlatformCryptoCrossSigningState::Ready
    } else if has_master || has_self_signing || has_user_signing {
        PlatformCryptoCrossSigningState::Partial
    } else {
        PlatformCryptoCrossSigningState::NotSetUp
    }
}

/// Reduce the desktop SDK's private cross-signing result locally, before the
/// closed projection enters the Platform/Core seam. This keeps all SDK status
/// types and key details in the desktop process.
fn cross_signing_private_state(
    is_complete: bool,
    has_master: bool,
    has_self_signing: bool,
    has_user_signing: bool,
) -> PlatformCrossSigningPrivateState {
    if is_complete {
        PlatformCrossSigningPrivateState::Complete
    } else if has_master || has_self_signing || has_user_signing {
        PlatformCrossSigningPrivateState::Partial
    } else {
        PlatformCrossSigningPrivateState::Missing
    }
}

#[cfg(test)]
pub(super) use synara_core::app::lifecycle::session::STORE_RECOVERY_TYPED_CONFIRMATION_TEXT;

// Shared fail-closed session guards used by the domain command modules.
fn require_session(
    session: Option<&ManagedMatrixSession>,
) -> Result<&ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "d0.3-timeline-requires-session",
        )
    })
}

fn require_device_session_mut(
    session: Option<&mut ManagedMatrixSession>,
) -> Result<&mut ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "v-crypto.7-device-requires-session",
        )
    })
}

fn require_cross_signing_session_mut(
    session: Option<&mut ManagedMatrixSession>,
) -> Result<&mut ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "v-crypto.2-cross-signing-requires-session",
        )
    })
}

fn require_backup_session(
    session: Option<&ManagedMatrixSession>,
) -> Result<&ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "v-crypto.3-backup-requires-session",
        )
    })
}

fn require_secret_storage_session(
    session: Option<&ManagedMatrixSession>,
) -> Result<&ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "v-crypto.4-secret-storage-requires-session",
        )
    })
}

fn require_room_key_session(
    session: Option<&ManagedMatrixSession>,
) -> Result<&ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "v-crypto.5-room-keys-requires-session",
        )
    })
}

fn require_room_key_session_mut(
    session: Option<&mut ManagedMatrixSession>,
) -> Result<&mut ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "v-crypto.5-room-keys-requires-session",
        )
    })
}

async fn require_current_room_key_generation(
    state: &State<'_, MatrixAuthState>,
    generation: u64,
) -> Result<(), MatrixAuthCommandError> {
    let session = state.session.lock().await;
    if require_room_key_session(session.as_ref())?
        .sync
        .session_generation()
        != generation
    {
        return Err(stale_room_key_generation_error());
    }
    Ok(())
}

fn stale_room_key_generation_error() -> MatrixAuthCommandError {
    MatrixAuthCommandError::new(
        "StaleSessionGeneration",
        "The native Matrix session changed during room-key transfer.",
        "v-crypto.5-stale-session-generation",
    )
}

#[path = "../account_data/product_commands.rs"]
mod account_data;
#[path = "product_commands.rs"]
mod auth_commands;
#[path = "../backup/product_commands.rs"]
mod backup;
#[path = "../cross_signing/product_commands.rs"]
mod cross_signing;
#[path = "../devices/product_commands.rs"]
mod devices;
#[path = "../media/product_commands.rs"]
mod media;
#[path = "../members/product_commands.rs"]
mod members;
#[path = "../presence/product_commands.rs"]
mod presence;
#[path = "../room_directory/product_commands.rs"]
mod room_directory;
#[path = "../room_keys/product_commands.rs"]
mod room_keys;
#[path = "../room_list/product_commands.rs"]
mod room_list;
#[path = "../room_ops/product_commands.rs"]
mod room_ops;
#[path = "../room_profile/product_commands.rs"]
mod room_profile;
#[path = "../rtc_transports/product_commands.rs"]
mod rtc_transports;
#[path = "../search/product_commands.rs"]
mod search;
#[path = "../secret_storage/product_commands.rs"]
mod secret_storage;
#[path = "../send/product_commands.rs"]
mod send;
#[path = "../spaces/product_commands.rs"]
mod spaces;
#[path = "../timeline/product_commands.rs"]
mod timeline;
#[path = "../typing/product_commands.rs"]
mod typing;
#[path = "../user_profile/product_commands.rs"]
mod user_profile;
#[path = "../user_status/product_commands.rs"]
mod user_status;
#[path = "../verification/product_commands.rs"]
mod verification;
#[path = "../widgets/product_commands.rs"]
mod widgets;
#[path = "../x509/product_commands.rs"]
mod x509_identity;
pub use account_data::*;

pub use auth_commands::*;

pub use backup::*;

pub use cross_signing::*;

pub use devices::*;

pub use media::*;

pub use members::*;

pub use presence::*;

pub use room_directory::*;

pub use room_keys::*;

pub use room_list::*;

pub use room_ops::*;

pub use room_profile::*;

pub use rtc_transports::*;

pub use search::*;

pub use secret_storage::*;

pub use send::*;

pub use spaces::*;

pub use timeline::*;

pub use typing::*;

pub use user_profile::*;

pub use user_status::*;

pub use verification::*;

pub use widgets::*;

pub use x509_identity::*;

#[cfg(test)]
#[path = "product_tests.rs"]
mod tests;

#[cfg(test)]
pub(crate) use send::message_content;

#[cfg(test)]
use send::{edit_message_content, parse_edit_event_id};

#[cfg(test)]
use user_profile::{parse_avatar_mxc, parse_display_name};

#[cfg(test)]
use media::validate_media_download_size;
