//! One-shot, bounded Matrix notification resolution for Apple's NSE process.
//!
//! The caller can only read existing secrets. This module opens one account
//! store, restores one room, resolves one event, and drops every SDK owner
//! before its async future completes (including error and timeout paths).

use std::path::{Component, Path};
use std::sync::Arc;
use std::time::Duration;

use matrix_sdk::ruma::{
    events::{room::message::MessageType, AnySyncMessageLikeEvent, AnySyncTimelineEvent},
    OwnedEventId, OwnedRoomId,
};
use matrix_sdk::store::RoomLoadSettings;
use matrix_sdk_ui::notification_client::{
    NotificationClient, NotificationEvent, NotificationProcessSetup, NotificationStatus,
};

use crate::app::client_builder::{
    build_unauthenticated_client, product_user_agent, ClientBuildConfig, ClientBuilderError,
    ClientProduct, StoreFootprint, TimeoutPolicy,
};
use crate::app::lifecycle::{
    restore_session_onto_client_with_room_load_settings, session_material_from_auth_session,
    session_tokens_from_material, SessionMaterial, SessionMaterialId,
};
use crate::app::store::{AccountIdentity, StoreKeyId, StoreKeyMaterial, STORE_KEY_LEN};

const MAX_ARGUMENT_CHARACTERS: usize = 64 * 1024;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(5);
const RESOLUTION_TIMEOUT: Duration = Duration::from_secs(20);
const STORE_LOCK_HOLDER: &str = "synara-nse-parent";

pub trait NseSecretReader: Send + Sync {
    fn get(&self, key: &str) -> Result<Option<Vec<u8>>, NsePreviewError>;

    /// Persist a rotated OAuth 2.0 session envelope back to the shared Keychain
    /// under `matrix-session:*` while holding the cross-process refresh lock.
    ///
    /// Legacy password sessions keep `handle_refresh_tokens = false` and never
    /// call this method.
    fn save_rotated_session(&self, _key: &str, _value: &[u8]) -> Result<(), NsePreviewError> {
        Err(NsePreviewError::failed(
            "p4-s3b-restore-failed",
            "The notification secret store is read-only.",
        ))
    }
}

#[derive(Debug)]
struct NseSessionCallbackError(&'static str);

impl std::fmt::Display for NseSessionCallbackError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(self.0)
    }
}

impl std::error::Error for NseSessionCallbackError {}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NseEventPreview {
    pub event_type: String,
    pub sender_id: Option<String>,
    pub body: Option<String>,
    pub message_type: Option<String>,
    pub is_agent_approval: bool,
    /// Bounded display text, present only for approval prompts.
    pub approval_reason: Option<String>,
    pub approval_command: Option<String>,
    pub origin_server_ts: u64,
    /// Whether the current user has permission to send messages in this room
    /// (SDK 0.21 `NotificationItem::can_send_message`), for future quick-reply
    /// notification actions.
    pub can_send_message: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NsePreviewError {
    code: String,
    description: String,
}

impl NsePreviewError {
    pub fn failed(code: &str, description: &str) -> Self {
        Self {
            code: code.to_owned(),
            description: description.to_owned(),
        }
    }

    pub fn code(&self) -> &str {
        &self.code
    }

    pub fn description(&self) -> &str {
        &self.description
    }
}

impl std::fmt::Display for NsePreviewError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(&self.description)
    }
}

impl std::error::Error for NsePreviewError {}

fn failed(code: &'static str, description: &'static str) -> NsePreviewError {
    NsePreviewError::failed(code, description)
}

pub async fn resolve_event_preview(
    secrets: &dyn NseSecretReader,
    user_id: &str,
    homeserver_url: &str,
    store_root: &str,
    room_id: &str,
    event_id: &str,
    app_version: &str,
) -> Result<NseEventPreview, NsePreviewError> {
    tokio::time::timeout(RESOLUTION_TIMEOUT, async {
        resolve_event_preview_unbounded(
            secrets,
            None,
            user_id,
            homeserver_url,
            store_root,
            room_id,
            event_id,
            app_version,
        )
        .await
    })
    .await
    .map_err(|_| {
        failed(
            "p4-s11-nse-resolution-timeout",
            "The notification resolution timed out.",
        )
    })?
}

/// Resolve a notification preview with an `Arc`-backed secret store so OAuth
/// 2.0 sessions can coordinate cross-process refresh token rotation safely.
pub async fn resolve_event_preview_shared(
    secrets: Arc<dyn NseSecretReader>,
    user_id: &str,
    homeserver_url: &str,
    store_root: &str,
    room_id: &str,
    event_id: &str,
    app_version: &str,
) -> Result<NseEventPreview, NsePreviewError> {
    tokio::time::timeout(RESOLUTION_TIMEOUT, async {
        resolve_event_preview_unbounded(
            secrets.as_ref(),
            Some(Arc::clone(&secrets)),
            user_id,
            homeserver_url,
            store_root,
            room_id,
            event_id,
            app_version,
        )
        .await
    })
    .await
    .map_err(|_| {
        failed(
            "p4-s11-nse-resolution-timeout",
            "The notification resolution timed out.",
        )
    })?
}

/// The extension's client: short timeouts, its own store-lock holder, no
/// search index, the smallest SQLite pools and caches, and
/// `Synara-iOS-NSE/<app version>` as its User-Agent.
///
/// Legacy password sessions keep `handle_refresh_tokens = false`; OAuth 2.0
/// sessions enable refresh under `enable_cross_process_refresh_lock` when the
/// shared vault supports persisting rotated session envelopes.
fn extension_client_config(
    root: &Path,
    identity: &AccountIdentity,
    store_key: StoreKeyMaterial,
    app_version: &str,
    handle_refresh_tokens: bool,
) -> Result<ClientBuildConfig, ClientBuilderError> {
    let mut config = ClientBuildConfig::product_default(root, identity.clone(), Some(store_key))?
        .with_timeouts(TimeoutPolicy {
            request_timeout: REQUEST_TIMEOUT,
            retry_limit: 0,
        })?
        .with_cross_process_store_lock_holder(STORE_LOCK_HOLDER)?
        .with_user_agent(product_user_agent(
            ClientProduct::IosNotificationExtension,
            app_version,
        ))?
        .with_indexed_message_search(false)
        .with_store_footprint(StoreFootprint::Extension);
    config.handle_refresh_tokens = handle_refresh_tokens;
    Ok(config)
}

#[allow(clippy::too_many_arguments)]
async fn resolve_event_preview_unbounded(
    secrets: &dyn NseSecretReader,
    shared_secrets: Option<Arc<dyn NseSecretReader>>,
    user_id: &str,
    homeserver_url: &str,
    store_root: &str,
    room_id: &str,
    event_id: &str,
    app_version: &str,
) -> Result<NseEventPreview, NsePreviewError> {
    if [user_id, homeserver_url, store_root, room_id, event_id]
        .iter()
        .any(|value| value.len() > MAX_ARGUMENT_CHARACTERS)
    {
        return Err(failed(
            "p4-s11-nse-payload-oversize",
            "The notification request is too large.",
        ));
    }

    let identity = AccountIdentity::new(user_id, homeserver_url).map_err(|_| {
        failed(
            "p4-s3b-identity-invalid",
            "The notification account is invalid.",
        )
    })?;
    let root = valid_store_root(store_root)?;
    let parsed_room = OwnedRoomId::try_from(room_id.trim()).map_err(|_| event_unavailable())?;
    let parsed_event = OwnedEventId::try_from(event_id.trim()).map_err(|_| event_unavailable())?;

    let session_id = SessionMaterialId::from_identity(&identity);
    let session_blob = secrets.get(session_id.account())?.ok_or_else(|| {
        failed(
            "p4-s3b-material-missing",
            "The notification session is unavailable.",
        )
    })?;
    let session = SessionMaterial::from_sealed_blob(session_blob);

    let store_key_id = StoreKeyId::from_identity(&identity);
    let mut store_key_bytes = secrets.get(store_key_id.account())?.ok_or_else(|| {
        failed(
            "p4-s3b-restore-failed",
            "The notification store is unavailable.",
        )
    })?;
    if store_key_bytes.len() != STORE_KEY_LEN {
        store_key_bytes.fill(0);
        return Err(failed(
            "p4-s3b-restore-failed",
            "The notification store is unavailable.",
        ));
    }
    let mut key_array = [0_u8; STORE_KEY_LEN];
    key_array.copy_from_slice(&store_key_bytes);
    store_key_bytes.fill(0);
    let store_key = StoreKeyMaterial::from_bytes(key_array);

    let is_oauth_refresh_enabled =
        session.public_meta().is_ok_and(|meta| meta.is_oauth()) && shared_secrets.is_some();
    let config = extension_client_config(
        root,
        &identity,
        store_key,
        app_version,
        is_oauth_refresh_enabled,
    )
    .map_err(|_| {
        failed(
            "p4-s3b-restore-failed",
            "The notification store is unavailable.",
        )
    })?;

    // The extension only reads an existing store. Opening one builds its
    // directory tree, so after a sign-out wipe (or while one is pending) it
    // would re-create the store the user removed. Check right before the
    // build creates the store's folders, after the secrets were read, so a
    // sign-out that landed during the read is seen and a cancelled request
    // still reports the cancellation. A sign-out landing
    // in the remaining window can still leave a re-created folder: its key
    // is deleted by then, so the next sign-in sees "store exists, key gone",
    // which is a leftover it wipes, and restore has no session material.
    if !account_store_is_open_for_extension(root, &identity) {
        return Err(failed(
            "p4-s3b-material-missing",
            "The notification session is unavailable.",
        ));
    }
    let client = build_unauthenticated_client(&config).await.map_err(|_| {
        failed(
            "p4-s3b-restore-failed",
            "The notification store is unavailable.",
        )
    })?;
    if is_oauth_refresh_enabled {
        if let Some(vault) = shared_secrets {
            install_nse_oauth_refresh_callbacks(&client, root, &identity, &session_id, vault)?;
            client
                .oauth()
                .enable_cross_process_refresh_lock(STORE_LOCK_HOLDER.to_owned())
                .await
                .map_err(|_| {
                    failed(
                        "p4-s3b-restore-failed",
                        "The notification session lock could not be enabled.",
                    )
                })?;
        }
    }
    restore_session_onto_client_with_room_load_settings(
        &client,
        &identity,
        &session,
        RoomLoadSettings::One(parsed_room.clone()),
    )
    .await
    .map_err(|_| {
        failed(
            "p4-s3b-restore-failed",
            "The notification session could not be restored.",
        )
    })?;

    let notification_client =
        NotificationClient::new(client.clone(), NotificationProcessSetup::MultipleProcesses)
            .await
            .map_err(|error| {
                failed(
                    crate::app::notifications::nse_notification_initialization_error_code(&error),
                    "The notification client could not be opened.",
                )
            })?;
    let status = notification_client
        .get_notification(&parsed_room, &parsed_event)
        .await
        .map_err(|error| {
            failed(
                crate::app::notifications::nse_notification_error_code(&error),
                "The notification event could not be resolved.",
            )
        })?;

    // Approval prompts need the agent list too: once it is configured, only a
    // listed sender may raise the urgent approval presentation.
    let preferences = match tokio::time::timeout(
        Duration::from_secs(2),
        crate::app::notifications::fetch_agent_notification_preferences(&client),
    )
    .await
    {
        Ok(Ok(value)) => value,
        Ok(Err("agent-notification-preferences-invalid")) => Default::default(),
        _ => crate::app::notifications::cached_agent_notification_preferences(&client)
            .await
            .unwrap_or_default(),
    };
    let preview = preview_from_status_with_preferences(status, &preferences)?;
    drop(notification_client);
    drop(client);
    Ok(preview)
}

fn install_nse_oauth_refresh_callbacks(
    client: &matrix_sdk::Client,
    root: &Path,
    identity: &AccountIdentity,
    session_id: &SessionMaterialId,
    vault: Arc<dyn NseSecretReader>,
) -> Result<(), NsePreviewError> {
    let reload_vault = Arc::clone(&vault);
    let reload_account = session_id.account().to_owned();
    let reload_identity = identity.clone();

    let save_root = root.to_path_buf();
    let save_account = session_id.account().to_owned();
    let save_identity = identity.clone();

    client
        .set_session_callbacks(
            Box::new(move |_| {
                let blob = reload_vault
                    .get(&reload_account)
                    .map_err(|_| NseSessionCallbackError("oauth-reload-read-failed"))?
                    .ok_or(NseSessionCallbackError("oauth-reload-material-missing"))?;
                let material = SessionMaterial::from_sealed_blob(blob);
                let tokens = session_tokens_from_material(&reload_identity, &material)
                    .map_err(|_| NseSessionCallbackError("oauth-reload-decode-failed"))?;
                Ok(tokens)
            }),
            Box::new(move |client| {
                // Never write credentials back after a sign-out wipe has begun.
                if !account_store_is_open_for_extension(&save_root, &save_identity) {
                    return Err(Box::new(NseSessionCallbackError("oauth-save-store-closed")));
                }
                let session = client
                    .session()
                    .ok_or(NseSessionCallbackError("oauth-save-no-session"))?;
                let material = session_material_from_auth_session(&save_identity, &session)
                    .map_err(|_| NseSessionCallbackError("oauth-save-encode-failed"))?;
                vault
                    .save_rotated_session(&save_account, material.as_bytes())
                    .map_err(|_| NseSessionCallbackError("oauth-save-write-failed"))?;
                Ok(())
            }),
        )
        .map_err(|_| {
            failed(
                "p4-s3b-restore-failed",
                "The notification session callbacks could not be installed.",
            )
        })
}

/// The account's store exists and no sign-out wipe of it is pending.
fn account_store_is_open_for_extension(root: &Path, identity: &AccountIdentity) -> bool {
    let Ok(target) = crate::app::lifecycle::WipeTarget::resolve(root, identity.clone()) else {
        return false;
    };
    matches!(crate::app::lifecycle::has_pending_wipe(&target), Ok(false))
        && std::fs::symlink_metadata(target.account_root()).is_ok_and(|meta| meta.is_dir())
}

fn valid_store_root(value: &str) -> Result<&Path, NsePreviewError> {
    let trimmed = value.trim();
    let path = Path::new(trimmed);
    if trimmed.is_empty()
        || !path.is_absolute()
        || path
            .components()
            .any(|part| matches!(part, Component::ParentDir | Component::CurDir))
    {
        return Err(failed(
            "p4-s3b-store-root-invalid",
            "The notification store path is invalid.",
        ));
    }
    Ok(path)
}

#[cfg(test)]
fn preview_from_status(status: NotificationStatus) -> Result<NseEventPreview, NsePreviewError> {
    preview_from_status_with_preferences(status, &Default::default())
}
fn preview_from_status_with_preferences(
    status: NotificationStatus,
    preferences: &crate::app::notifications::AgentNotificationPreferences,
) -> Result<NseEventPreview, NsePreviewError> {
    let item = match status {
        NotificationStatus::Event(item) => item,
        NotificationStatus::EventFilteredOut => {
            return Err(failed(
                "p4-s11-nse-event-filtered",
                "The notification event was filtered by notification policy.",
            ))
        }
        NotificationStatus::EventRedacted => {
            return Err(failed(
                "p4-s11-nse-event-redacted",
                "The notification event was redacted.",
            ))
        }
        NotificationStatus::EventNotFound => return Err(event_unavailable()),
    };
    let NotificationEvent::Timeline(event) = &item.event else {
        return Err(event_unavailable());
    };
    if matches!(
        event.as_ref(),
        AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomEncrypted(_))
    ) {
        return Err(failed(
            "p4-s11-nse-decryption-unavailable",
            "The notification event could not be decrypted.",
        ));
    }
    let AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(message)) =
        event.as_ref()
    else {
        return Err(event_unavailable());
    };
    let Some(original) = message.as_original() else {
        return Err(event_unavailable());
    };

    if preferences.suppresses(original.sender.as_str(), original.content.body()) {
        return Err(failed(
            "p4-s11-nse-agent-policy-filtered",
            "The notification was excluded by agent notification settings.",
        ));
    }
    // Same eligibility as the desktop decision owner: a prompt from an account
    // off a configured agent list is an ordinary message. The server's push
    // rules already decided whether this push was sent at all.
    let is_agent_approval =
        crate::app::agent_approvals::is_agent_approval_prompt(original.content.body())
            && preferences.approval_alert_trust(original.sender.as_str())
                != crate::app::notifications::ApprovalAlertTrust::NotAnAgent;
    let approval_summary = if is_agent_approval {
        crate::app::agent_approvals::agent_approval_notification_summary(original.content.body())
    } else {
        Default::default()
    };
    Ok(NseEventPreview {
        event_type: "m.room.message".to_owned(),
        sender_id: Some(bounded(
            item.sender_display_name
                .as_deref()
                .unwrap_or_else(|| item.event.sender().as_str()),
            255,
        )),
        body: Some(bounded(original.content.body(), 240)),
        message_type: message_type(&original.content.msgtype).map(|value| bounded(value, 64)),
        is_agent_approval,
        approval_reason: approval_summary.reason,
        approval_command: approval_summary.command,
        origin_server_ts: original.origin_server_ts.get().into(),
        can_send_message: item.can_send_message,
    })
}

fn event_unavailable() -> NsePreviewError {
    failed(
        "p4-s11-nse-event-not-in-store",
        "The notification event is unavailable.",
    )
}

fn bounded(value: &str, maximum_characters: usize) -> String {
    value.chars().take(maximum_characters).collect()
}

fn message_type(message: &MessageType) -> Option<&'static str> {
    match message {
        MessageType::Audio(_) => Some("m.audio"),
        MessageType::Emote(_) => Some("m.emote"),
        MessageType::File(_) => Some("m.file"),
        MessageType::Image(_) => Some("m.image"),
        MessageType::Location(_) => Some("m.location"),
        MessageType::Notice(_) => Some("m.notice"),
        MessageType::ServerNotice(_) => Some("m.server_notice"),
        MessageType::Text(_) => Some("m.text"),
        MessageType::Video(_) => Some("m.video"),
        MessageType::VerificationRequest(_) => Some("m.key.verification.request"),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Mutex;

    use super::*;

    #[derive(Default)]
    struct RecordingReader {
        keys: Mutex<Vec<String>>,
    }

    impl NseSecretReader for RecordingReader {
        fn get(&self, key: &str) -> Result<Option<Vec<u8>>, NsePreviewError> {
            self.keys.lock().expect("keys").push(key.to_owned());
            Ok(None)
        }
    }

    fn policy_status_with_send(
        sender: &str,
        body: &str,
        can_send_message: bool,
    ) -> NotificationStatus {
        use matrix_sdk::ruma::serde::Raw;
        use matrix_sdk_ui::notification_client::{NotificationItem, RawNotificationEvent};
        let raw: Raw<AnySyncTimelineEvent> = Raw::from_json(serde_json::value::to_raw_value(&serde_json::json!({"type":"m.room.message","event_id":"$event","sender":sender,"origin_server_ts":1000,"content":{"msgtype":"m.text","body":body}})).unwrap());
        NotificationStatus::Event(Box::new(NotificationItem {
            event: NotificationEvent::Timeline(Box::new(raw.deserialize().unwrap())),
            raw_event: RawNotificationEvent::Timeline(raw),
            sender_display_name: Some("Forge".into()),
            sender_avatar_url: None,
            is_sender_name_ambiguous: false,
            room_computed_display_name: "Room".into(),
            room_avatar_url: None,
            room_canonical_alias: None,
            room_topic: None,
            room_join_rule: None,
            is_room_encrypted: Some(true),
            is_direct_message_room: false,
            joined_members_count: 3,
            service_members: vec![],
            active_service_members_count: 0,
            is_space: false,
            is_noisy: Some(true),
            has_mention: Some(false),
            thread_id: None,
            actions: None,
            room_is_dm: false,
            can_send_message,
        }))
    }

    fn policy_status(sender: &str, body: &str) -> NotificationStatus {
        policy_status_with_send(sender, body, true)
    }

    #[test]
    fn nse_preview_preserves_can_send_message_flag() {
        let allowed =
            preview_from_status(policy_status_with_send("@alice:example.org", "hello", true))
                .expect("allowed preview");
        assert!(allowed.can_send_message);
        let readonly = preview_from_status(policy_status_with_send(
            "@alice:example.org",
            "hello",
            false,
        ))
        .expect("readonly preview");
        assert!(!readonly.can_send_message);
    }
    #[test]
    fn nse_policy_filters_actual_sender_before_truncation_but_never_approval() {
        let p = crate::app::notifications::AgentNotificationPreferences {
            agent_user_ids: vec!["@agent:example.org".into()],
            notify_tool_activity: false,
            notify_commentary: false,
            notify_final_responses: false,
            ..Default::default()
        };
        let tools = "**🛠 Tool activity (7 updates)**\n1. terminal";
        assert_eq!(
            preview_from_status_with_preferences(policy_status("@agent:example.org", tools), &p)
                .unwrap_err()
                .code(),
            "p4-s11-nse-agent-policy-filtered"
        );
        // Same display name never grants identity to a different sender.
        assert!(preview_from_status_with_preferences(
            policy_status("@human:example.org", tools),
            &p
        )
        .is_ok());
        let approval = preview_from_status_with_preferences(
            policy_status(
                "@agent:example.org",
                "Approval Required: Dangerous Command\nReason: cleanup\n```\nrm file\n```",
            ),
            &p,
        )
        .unwrap();
        assert!(approval.is_agent_approval);
        assert_eq!(approval.approval_reason.as_deref(), Some("cleanup"));
        assert_eq!(approval.approval_command.as_deref(), Some("rm file"));
        let ordinary = preview_from_status_with_preferences(
            policy_status("@human:example.org", "Reason: not a prompt\n```\nls\n```"),
            &p,
        )
        .unwrap();
        assert_eq!(ordinary.approval_reason, None);
        assert_eq!(ordinary.approval_command, None);
    }

    #[test]
    fn nse_approval_requires_a_listed_agent_once_the_list_is_configured() {
        let prompt = "Approval Required: Dangerous Command\nReason: cleanup\n```\nrm file\n```";
        let unconfigured = preview_from_status(policy_status("@anyone:example.org", prompt))
            .expect("an unconfigured account keeps approvals");
        assert!(unconfigured.is_agent_approval);
        let p = crate::app::notifications::AgentNotificationPreferences {
            agent_user_ids: vec!["@agent:example.org".into()],
            ..Default::default()
        };
        let listed =
            preview_from_status_with_preferences(policy_status("@agent:example.org", prompt), &p)
                .unwrap();
        assert!(listed.is_agent_approval);
        let impostor =
            preview_from_status_with_preferences(policy_status("@mallory:example.org", prompt), &p)
                .unwrap();
        assert!(!impostor.is_agent_approval);
        assert_eq!(impostor.approval_reason, None);
        assert_eq!(impostor.approval_command, None);
    }

    #[test]
    fn filtered_redacted_and_missing_events_have_distinct_static_reasons() {
        for (status, code) in [
            (
                NotificationStatus::EventFilteredOut,
                "p4-s11-nse-event-filtered",
            ),
            (
                NotificationStatus::EventRedacted,
                "p4-s11-nse-event-redacted",
            ),
            (
                NotificationStatus::EventNotFound,
                "p4-s11-nse-event-not-in-store",
            ),
        ] {
            assert_eq!(preview_from_status(status).unwrap_err().code(), code);
        }
    }

    fn extension_store_root(tag: &str) -> std::path::PathBuf {
        std::env::temp_dir().join(format!(
            "synara-nse-{tag}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ))
    }

    fn alice() -> AccountIdentity {
        AccountIdentity::new("@alice:example.org", "https://matrix.example.org").unwrap()
    }

    async fn resolve_in(root: &Path, reader: &RecordingReader) -> NsePreviewError {
        resolve_event_preview(
            reader,
            "@alice:example.org",
            "https://matrix.example.org",
            root.to_str().unwrap(),
            "!room:example.org",
            "$event:example.org",
            "2.2.6",
        )
        .await
        .expect_err("must fail closed")
    }

    #[tokio::test]
    async fn missing_session_reads_only_the_derived_session_key_and_fails_closed() {
        let root = extension_store_root("missing-session");
        crate::app::store::StorePaths::derive(&root, &alice())
            .unwrap()
            .ensure_dirs()
            .unwrap();
        let reader = RecordingReader::default();
        let error = resolve_in(&root, &reader).await;

        assert_eq!(error.code(), "p4-s3b-material-missing");
        let keys = reader.keys.lock().expect("keys").clone();
        assert_eq!(keys.len(), 1);
        assert!(keys[0].starts_with("matrix-session:"));
        assert!(!error.to_string().contains("@alice"));
        assert!(!error.to_string().contains("matrix.example.org"));
        let _ = std::fs::remove_dir_all(root);
    }

    /// After a sign-out wipe, or while one is pending, the extension must
    /// not open (and so re-create) the account's store, even with secrets
    /// it read before the wipe.
    #[tokio::test]
    async fn a_wiped_or_pending_wipe_store_is_never_opened_or_recreated() {
        struct PreWipeReader {
            session_key: String,
            session_blob: Vec<u8>,
            store_key: String,
            store_key_bytes: Vec<u8>,
        }

        impl NseSecretReader for PreWipeReader {
            fn get(&self, key: &str) -> Result<Option<Vec<u8>>, NsePreviewError> {
                if key == self.session_key {
                    Ok(Some(self.session_blob.clone()))
                } else if key == self.store_key {
                    Ok(Some(self.store_key_bytes.clone()))
                } else {
                    Ok(None)
                }
            }
        }

        let root = extension_store_root("wiped");
        let identity = alice();
        let session =
            SessionMaterial::from_matrix_tokens(&identity, "DEV1", "syt_token", None).unwrap();
        let reader = PreWipeReader {
            session_key: SessionMaterialId::from_identity(&identity)
                .account()
                .to_owned(),
            session_blob: session.as_bytes().to_vec(),
            store_key: StoreKeyId::from_identity(&identity).account().to_owned(),
            store_key_bytes: vec![7_u8; STORE_KEY_LEN],
        };
        let paths = crate::app::store::StorePaths::derive(&root, &identity).unwrap();
        let wiped_error = resolve_event_preview(
            &reader,
            "@alice:example.org",
            "https://matrix.example.org",
            root.to_str().unwrap(),
            "!room:example.org",
            "$event:example.org",
            "2.2.6",
        )
        .await
        .expect_err("must fail closed after wipe");
        assert_eq!(wiped_error.code(), "p4-s3b-material-missing");
        assert!(!paths.account_root().exists(), "no store was created");

        paths.ensure_dirs().unwrap();
        let target = crate::app::lifecycle::WipeTarget::resolve(&root, identity).unwrap();
        crate::app::lifecycle::mark_wipe_pending(&target).unwrap();
        let pending_error = resolve_event_preview(
            &reader,
            "@alice:example.org",
            "https://matrix.example.org",
            root.to_str().unwrap(),
            "!room:example.org",
            "$event:example.org",
            "2.2.6",
        )
        .await
        .expect_err("must fail closed while wipe is pending");
        assert_eq!(pending_error.code(), "p4-s3b-material-missing");
        assert!(
            !paths.state_dir().join("matrix-sdk-state.sqlite3").exists(),
            "store database was not opened"
        );
        let _ = std::fs::remove_dir_all(root);
    }

    #[test]
    fn extension_client_is_small_and_names_itself() {
        let identity =
            AccountIdentity::new("@alice:example.org", "https://matrix.example.org").unwrap();
        let config = extension_client_config(
            Path::new("/tmp/synara-nse-config-test"),
            &identity,
            StoreKeyMaterial::from_bytes([7; STORE_KEY_LEN]),
            "2.2.6",
            false,
        )
        .expect("extension config");
        assert_eq!(config.store_footprint(), StoreFootprint::Extension);
        assert!(config
            .plan()
            .user_agent
            .starts_with("Synara-iOS-NSE/2.2.6 (matrix-sdk/"));
        assert!(!config.handle_refresh_tokens);
        assert!(!config.indexed_message_search());
        assert_eq!(config.cross_process_store_lock_holder(), STORE_LOCK_HOLDER);

        let oauth_config = extension_client_config(
            Path::new("/tmp/synara-nse-config-test"),
            &identity,
            StoreKeyMaterial::from_bytes([7; STORE_KEY_LEN]),
            "2.2.6",
            true,
        )
        .expect("oauth extension config");
        assert!(oauth_config.handle_refresh_tokens);
        assert_eq!(
            oauth_config.cross_process_store_lock_holder(),
            STORE_LOCK_HOLDER
        );
    }

    #[tokio::test]
    async fn invalid_identifiers_never_touch_the_secret_store() {
        let reader = RecordingReader::default();
        let error = resolve_event_preview(
            &reader,
            "@alice:example.org",
            "https://matrix.example.org",
            "/tmp/synara-nse-test-store",
            "not-a-room",
            "$event:example.org",
            "2.2.6",
        )
        .await
        .expect_err("invalid room must fail closed");

        assert_eq!(error.code(), "p4-s11-nse-event-not-in-store");
        assert!(reader.keys.lock().expect("keys").is_empty());
    }
}
