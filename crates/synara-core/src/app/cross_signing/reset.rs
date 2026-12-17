//! S5 identity reset for an account that has lost its recovery key and every
//! other device, over the SDK's `Recovery::reset_identity`.
//!
//! Since matrix-sdk 0.21, the SDK resets cross-signing first and only deletes
//! key backup and disables secret storage once authentication succeeds (or
//! immediately if the homeserver requires no authentication). Cancelling a
//! pending reset leaves the existing identity, key backup, and recovery intact.
//! The pending `IdentityResetHandle` lives in the session's device owner, so
//! sign-out drops (and cancels) it. No password, UIA session or key leaves
//! Core; the approval URL is the only homeserver value returned.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use matrix_sdk::{
    encryption::{
        recovery::{IdentityResetHandle, RecoveryError},
        CrossSigningResetAuthType,
    },
    ruma::api::client::uiaa::{AuthData, Dummy},
    Client, HttpError,
};
use serde::{Deserialize, Serialize};

use super::live::{password_auth, supported_authentication, SupportedBootstrapAuthentication};

pub const IDENTITY_RESET_NOT_PENDING: &str = "v-crypto.2-identity-reset-not-pending";
pub const IDENTITY_RESET_PASSWORD_EMPTY: &str = "v-crypto.2-identity-reset-password-empty";
pub const IDENTITY_RESET_PASSWORD_REJECTED: &str = "v-crypto.2-identity-reset-password-rejected";
pub const IDENTITY_RESET_APPROVAL_PENDING: &str = "v-crypto.2-identity-reset-approval-pending";
pub const IDENTITY_RESET_NETWORK: &str = "v-crypto.2-identity-reset-network";
pub const IDENTITY_RESET_AUTH_UNSUPPORTED: &str = "v-crypto.2-identity-reset-auth-unsupported";
pub const IDENTITY_RESET_CANCELLED: &str = "v-crypto.2-identity-reset-cancelled";
pub const IDENTITY_RESET_FAILED: &str = "v-crypto.2-identity-reset-failed";
const IDENTITY_RESET_STATE_POISONED: &str = "v-crypto.2-identity-reset-state-poisoned";
const IDENTITY_RESET_USER_MISSING: &str = "v-crypto.2-cross-signing-user-missing";

/// How long an OAuth approval poll waits for the homeserver to accept the
/// upload. The SDK keeps polling for two minutes while the server answers
/// 401; the user approves before pressing Continue, so a short wait answers
/// quickly when they have not, and Continue can be pressed again.
pub const IDENTITY_RESET_AUTH_WAIT: Duration = Duration::from_secs(10);

/// Generous bound for non-polling commit steps (password UIA, dummy UIA) where
/// a wrong password returns immediately and the remaining work is signature
/// upload, device-key upload, and `reset_backup_and_recovery`.
const IDENTITY_RESET_COMMIT_WAIT: Duration = Duration::from_secs(60);

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeIdentityResetStep {
    /// The new identity is published. Recovery setup comes next.
    Complete,
    /// The homeserver wants the account password.
    PasswordRequired,
    /// Approve the reset on the account page (`approval_url`), then continue.
    ApprovalRequired,
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeIdentityResetState {
    pub session_generation: u64,
    pub step: NativeIdentityResetStep,
    /// Only for `ApprovalRequired`: the homeserver's account-page URL.
    pub approval_url: Option<String>,
}

type InFlightResetTask =
    Arc<tokio::sync::Mutex<Option<tokio::task::JoinHandle<Result<(), RecoveryError>>>>>;

enum PendingAuth {
    Password {
        auth_session: Option<String>,
    },
    Approval {
        approval_url: String,
        auth_data: AuthData,
        /// Single in-flight `handle.reset(auth_data)` task so a short UI wait
        /// never drops the SDK future mid-commit or invokes `reset()` twice
        /// (which would return `Ok(false) -> Ok(())` without deleting backup).
        in_flight: InFlightResetTask,
    },
}

struct PendingReset {
    handle: Arc<IdentityResetHandle>,
    auth: PendingAuth,
    /// Master signing key published before this reset began (read fallibly so
    /// a store error fails closed rather than disabling the change check).
    prior_master_key: Option<String>,
}

/// The session's one pending identity reset, between Start and the password
/// or approval step.
pub struct IdentityResetFlow {
    session_generation: u64,
    wait: Duration,
    pending: Mutex<Option<PendingReset>>,
}

impl IdentityResetFlow {
    pub fn new(session_generation: u64) -> Self {
        Self::with_wait(session_generation, IDENTITY_RESET_AUTH_WAIT)
    }

    pub(crate) fn with_wait(session_generation: u64, wait: Duration) -> Self {
        Self {
            session_generation,
            wait,
            pending: Mutex::new(None),
        }
    }

    pub fn is_pending(&self) -> bool {
        self.pending
            .lock()
            .map(|pending| pending.is_some())
            .unwrap_or(false)
    }

    /// Start a reset: the SDK attempts to upload a new cross-signing identity
    /// and returns the authentication step required (if any). Key backup and
    /// secret storage are only removed once authentication succeeds (or
    /// immediately if no authentication is required). A reset left pending
    /// earlier is cancelled first.
    pub async fn start(&self, client: &Client) -> Result<NativeIdentityResetState, &'static str> {
        self.cancel(client).await;
        let result = self.begin(client).await;
        if result.is_err() {
            resync_published_identity(client).await;
        }
        result
    }

    async fn begin(&self, client: &Client) -> Result<NativeIdentityResetState, &'static str> {
        // Fail closed if the crypto store cannot be read (e.g. iOS NSE lock),
        // so we never disable the master-key change guard on an existing key.
        let prior_master_key = published_master_key(client).await?;
        let handle = match client.encryption().recovery().reset_identity().await {
            Ok(Some(handle)) => handle,
            Ok(None) => return self.complete(client, prior_master_key.as_deref()).await,
            Err(error) => return Err(map_reset_error(&error)),
        };
        let auth = match handle.auth_type() {
            CrossSigningResetAuthType::OAuth(info) => PendingAuth::Approval {
                approval_url: info.approval_url.to_string(),
                auth_data: info.as_auth_data(),
                in_flight: Arc::new(tokio::sync::Mutex::new(None)),
            },
            CrossSigningResetAuthType::Uiaa(info) => {
                match supported_authentication(info.auth_info()) {
                    Some(SupportedBootstrapAuthentication::Dummy) => {
                        let mut dummy = Dummy::new();
                        dummy.session = Some(info.session().to_owned());
                        let commit_wait = self.wait.max(IDENTITY_RESET_COMMIT_WAIT);
                        return match tokio::time::timeout(
                            commit_wait,
                            handle.reset(AuthData::Dummy(dummy)),
                        )
                        .await
                        {
                            Ok(Ok(())) => self.complete(client, prior_master_key.as_deref()).await,
                            Ok(Err(error)) => Err(map_reset_error(&error)),
                            Err(_) => {
                                if identity_changed_since(client, prior_master_key.as_deref()).await
                                {
                                    wipe_identity_bound_secrets(client).await;
                                }
                                Err(IDENTITY_RESET_FAILED)
                            }
                        };
                    }
                    Some(SupportedBootstrapAuthentication::Password) => PendingAuth::Password {
                        auth_session: Some(info.session().to_owned()),
                    },
                    None => return Err(IDENTITY_RESET_AUTH_UNSUPPORTED),
                }
            }
        };
        let state = self.state_for(&auth);
        *self
            .pending
            .lock()
            .map_err(|_| IDENTITY_RESET_STATE_POISONED)? = Some(PendingReset {
            handle: Arc::new(handle),
            auth,
            prior_master_key,
        });
        Ok(state)
    }

    /// Answer the password stage. A rejected password keeps the reset
    /// pending, so the user can try again.
    pub async fn authenticate_password(
        &self,
        client: &Client,
        password: &str,
    ) -> Result<NativeIdentityResetState, &'static str> {
        if password.is_empty() {
            return Err(IDENTITY_RESET_PASSWORD_EMPTY);
        }
        let (handle, auth_session, prior_master_key) = {
            let pending = self
                .pending
                .lock()
                .map_err(|_| IDENTITY_RESET_STATE_POISONED)?;
            match pending.as_ref() {
                Some(PendingReset {
                    handle,
                    auth: PendingAuth::Password { auth_session },
                    prior_master_key,
                }) => (
                    Arc::clone(handle),
                    auth_session.clone(),
                    prior_master_key.clone(),
                ),
                _ => return Err(IDENTITY_RESET_NOT_PENDING),
            }
        };
        let user_id = client.user_id().ok_or(IDENTITY_RESET_USER_MISSING)?;
        let mut auth = password_auth(user_id, password);
        auth.session = auth_session;
        // Password UIA returns immediately on `M_FORBIDDEN` (`auth_error`);
        // give the post-auth signature upload and `reset_backup_and_recovery`
        // tail enough room to finish without being cancelled mid-commit.
        let commit_wait = self.wait.max(IDENTITY_RESET_COMMIT_WAIT);
        match tokio::time::timeout(commit_wait, handle.reset(AuthData::Password(auth))).await {
            Ok(Ok(())) => {
                self.finish(client, &handle, prior_master_key.as_deref())
                    .await
            }
            Ok(Err(error)) => match uiaa_session(&error) {
                Some(next_session) => {
                    self.rearm_password_session(&handle, next_session)?;
                    Err(IDENTITY_RESET_PASSWORD_REJECTED)
                }
                None => Err(map_reset_error(&error)),
            },
            // If the timeout fired after signing keys already committed, never
            // leave the consumed handle retryable (which would return Ok(false)
            // -> Ok(()) without deleting backup).
            Err(_) => {
                if identity_changed_since(client, prior_master_key.as_deref()).await {
                    self.clear_if_same(&handle);
                    wipe_identity_bound_secrets(client).await;
                    Err(IDENTITY_RESET_FAILED)
                } else {
                    Err(IDENTITY_RESET_PASSWORD_REJECTED)
                }
            }
        }
    }

    /// Continue after the user approved the reset on the account page. Not
    /// approved yet keeps the reset pending without dropping the in-flight SDK
    /// reset future mid-commit.
    pub async fn continue_after_approval(
        &self,
        client: &Client,
    ) -> Result<NativeIdentityResetState, &'static str> {
        let (handle, auth_data, in_flight, prior_master_key) = {
            let pending = self
                .pending
                .lock()
                .map_err(|_| IDENTITY_RESET_STATE_POISONED)?;
            match pending.as_ref() {
                Some(PendingReset {
                    handle,
                    auth:
                        PendingAuth::Approval {
                            auth_data,
                            in_flight,
                            ..
                        },
                    prior_master_key,
                }) => (
                    Arc::clone(handle),
                    auth_data.clone(),
                    Arc::clone(in_flight),
                    prior_master_key.clone(),
                ),
                _ => return Err(IDENTITY_RESET_NOT_PENDING),
            }
        };

        let mut task_guard = in_flight.lock().await;
        if task_guard.is_none() {
            let reset_handle = Arc::clone(&handle);
            *task_guard = Some(tokio::spawn(
                async move { reset_handle.reset(auth_data).await },
            ));
        }
        let task = task_guard.as_mut().expect("in-flight reset task");
        match tokio::time::timeout(self.wait, task).await {
            Ok(Ok(Ok(()))) => {
                *task_guard = None;
                drop(task_guard);
                self.finish(client, &handle, prior_master_key.as_deref())
                    .await
            }
            Ok(Ok(Err(RecoveryError::Sdk(matrix_sdk::Error::Timeout)))) => {
                *task_guard = None;
                drop(task_guard);
                Err(IDENTITY_RESET_APPROVAL_PENDING)
            }
            Ok(Ok(Err(error))) => {
                *task_guard = None;
                drop(task_guard);
                Err(map_reset_error(&error))
            }
            Ok(Err(_join_error)) => {
                *task_guard = None;
                drop(task_guard);
                self.clear_if_same(&handle);
                Err(IDENTITY_RESET_FAILED)
            }
            // Still polling 401 (or finishing post-auth commit): keep the
            // single JoinHandle running so we never drop `handle.reset()` or
            // invoke it a second time.
            Err(_elapsed) => Err(IDENTITY_RESET_APPROVAL_PENDING),
        }
    }

    /// Drop the pending reset. A Continue that is still polling stops, and
    /// any pending handle is cancelled without altering the published identity.
    pub async fn cancel(&self, client: &Client) {
        if let Some(prior_master_key) = self.abandon_returning_prior_key().await {
            resync_published_identity(client).await;
            // If cancel raced right after signing-key upload already committed,
            // do not leave old identity-bound secrets behind.
            if identity_changed_since(client, prior_master_key.as_deref()).await {
                wipe_identity_bound_secrets(client).await;
            }
        }
    }

    /// Drop the pending reset without touching the homeserver (sign-out).
    /// Returns whether one was pending.
    pub async fn abandon(&self) -> bool {
        self.abandon_returning_prior_key().await.is_some()
    }

    async fn abandon_returning_prior_key(&self) -> Option<Option<String>> {
        let pending = self
            .pending
            .lock()
            .ok()
            .and_then(|mut pending| pending.take());
        match pending {
            Some(pending) => {
                pending.handle.cancel().await;
                Some(pending.prior_master_key)
            }
            None => None,
        }
    }

    #[cfg(test)]
    pub(crate) fn pending_handle(&self) -> Option<std::sync::Weak<IdentityResetHandle>> {
        self.pending
            .lock()
            .ok()?
            .as_ref()
            .map(|pending| Arc::downgrade(&pending.handle))
    }

    fn rearm_password_session(
        &self,
        handle: &Arc<IdentityResetHandle>,
        next_session: Option<String>,
    ) -> Result<(), &'static str> {
        let mut pending = self
            .pending
            .lock()
            .map_err(|_| IDENTITY_RESET_STATE_POISONED)?;
        if let Some(PendingReset {
            handle: current,
            auth: PendingAuth::Password { auth_session },
            prior_master_key: _,
        }) = pending.as_mut()
        {
            if Arc::ptr_eq(current, handle) && next_session.is_some() {
                *auth_session = next_session;
            }
        }
        Ok(())
    }

    fn clear_if_same(&self, handle: &Arc<IdentityResetHandle>) {
        if let Ok(mut pending) = self.pending.lock() {
            if pending
                .as_ref()
                .is_some_and(|current| Arc::ptr_eq(&current.handle, handle))
            {
                *pending = None;
            }
        }
    }

    /// The upload went through, unless a cancel stopped it: the SDK then
    /// returns success without uploading.
    async fn finish(
        &self,
        client: &Client,
        handle: &Arc<IdentityResetHandle>,
        prior_master_key: Option<&str>,
    ) -> Result<NativeIdentityResetState, &'static str> {
        let was_pending = {
            let mut pending = self
                .pending
                .lock()
                .map_err(|_| IDENTITY_RESET_STATE_POISONED)?;
            match pending.as_ref() {
                Some(current) if Arc::ptr_eq(&current.handle, handle) => {
                    *pending = None;
                    true
                }
                _ => false,
            }
        };
        if !was_pending {
            if identity_changed_since(client, prior_master_key).await {
                wipe_identity_bound_secrets(client).await;
            }
            return Err(IDENTITY_RESET_CANCELLED);
        }
        self.complete(client, prior_master_key).await
    }

    async fn complete(
        &self,
        client: &Client,
        prior_master_key: Option<&str>,
    ) -> Result<NativeIdentityResetState, &'static str> {
        let published = client
            .encryption()
            .cross_signing_status()
            .await
            .is_some_and(|status| status.is_complete());
        if !published {
            return Err(IDENTITY_RESET_FAILED);
        }
        // If an existing master key was known before the reset started, prove
        // the published identity actually changed before wiping local secrets.
        if prior_master_key.is_some() && !identity_changed_since(client, prior_master_key).await {
            return Err(IDENTITY_RESET_FAILED);
        }
        wipe_identity_bound_secrets(client).await;
        Ok(NativeIdentityResetState {
            session_generation: self.session_generation,
            step: NativeIdentityResetStep::Complete,
            approval_url: None,
        })
    }

    fn state_for(&self, auth: &PendingAuth) -> NativeIdentityResetState {
        let (step, approval_url) = match auth {
            PendingAuth::Password { .. } => (NativeIdentityResetStep::PasswordRequired, None),
            PendingAuth::Approval { approval_url, .. } => (
                NativeIdentityResetStep::ApprovalRequired,
                Some(approval_url.clone()),
            ),
        };
        NativeIdentityResetState {
            session_generation: self.session_generation,
            step,
            approval_url,
        }
    }
}

impl Drop for IdentityResetFlow {
    /// Sign-out drops the device owner: stop a Continue still polling.
    fn drop(&mut self) {
        let pending = self
            .pending
            .get_mut()
            .ok()
            .and_then(|pending| pending.take());
        if let (Some(pending), Ok(runtime)) = (pending, tokio::runtime::Handle::try_current()) {
            runtime.spawn(async move { pending.handle.cancel().await });
        }
    }
}

/// Drafts and Live Voice token secrets sealed under the old identity's key must not follow it.
async fn wipe_identity_bound_secrets(client: &Client) {
    crate::app::drafts::on_identity_reset(client).await;
    crate::app::live_voice_token::on_identity_reset(client).await;
}

async fn published_master_key(client: &Client) -> Result<Option<String>, &'static str> {
    let user_id = client.user_id().ok_or(IDENTITY_RESET_USER_MISSING)?;
    let identity = client
        .encryption()
        .get_user_identity(user_id)
        .await
        .map_err(|_| IDENTITY_RESET_FAILED)?;
    Ok(identity.and_then(|id| id.master_key().get_first_key().map(|k| k.to_base64())))
}

async fn identity_changed_since(client: &Client, prior_master_key: Option<&str>) -> bool {
    let Some(prior) = prior_master_key else {
        return false;
    };
    published_master_key(client)
        .await
        .ok()
        .flatten()
        .is_some_and(|current| current != prior)
}

/// Refresh the own-user identity from the homeserver after a cancel or failed
/// start. SDK 0.21+ no longer persists unpublished private cross-signing keys
/// before authentication succeeds, so this acts as a defensive state resync.
async fn resync_published_identity(client: &Client) {
    if let Some(user_id) = client.user_id() {
        let _ = tokio::time::timeout(
            Duration::from_secs(8),
            client.encryption().request_user_identity(user_id),
        )
        .await;
    }
}

/// The UIA challenge a refused password brought back, with its session.
fn uiaa_session(error: &RecoveryError) -> Option<Option<String>> {
    match error {
        RecoveryError::Sdk(error) => error.as_uiaa_response().map(|info| info.session.clone()),
        _ => None,
    }
}

fn map_reset_error(error: &RecoveryError) -> &'static str {
    match error {
        RecoveryError::Sdk(matrix_sdk::Error::Http(http))
            if matches!(**http, HttpError::Reqwest(_)) =>
        {
            IDENTITY_RESET_NETWORK
        }
        _ => IDENTITY_RESET_FAILED,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reset_state_carries_no_secret_or_uia_session() {
        let state = NativeIdentityResetState {
            session_generation: 3,
            step: NativeIdentityResetStep::ApprovalRequired,
            approval_url: Some("https://account.example.org/reset".to_owned()),
        };
        let json = serde_json::to_string(&state).unwrap();
        assert_eq!(
            json,
            r#"{"sessionGeneration":3,"step":"approval_required","approvalUrl":"https://account.example.org/reset"}"#
        );
        for forbidden in ["password", "session\"", "auth", "key"] {
            assert!(!json.to_ascii_lowercase().contains(forbidden));
        }
    }
}
