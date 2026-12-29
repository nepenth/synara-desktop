//! Desktop AppHandle adapter for the Core image-pack owner.
//!
//! `NativeImagePackOwner` lives in synara-core. This file only maps the
//! existing `matrix-image-packs-updated` Tauri event onto the Core emit sink.

use std::sync::Arc;

use synara_core::app::SessionClient as Client;

use tauri::{AppHandle, Emitter};

pub use synara_core::app::account_data::{
    NativeAccountDataWakeupKind, NativeImagePackOwner, NativeImagePackUpdateSignal,
    AGENT_APPROVAL_HISTORY_UPDATED_EVENT, IMAGE_PACKS_UPDATED_EVENT,
};
use synara_core::app::drafts::{NativeDraftUpdateSignal, DRAFTS_UPDATED_EVENT};

pub(crate) fn event_name_for_account_data_wakeup(
    kind: NativeAccountDataWakeupKind,
) -> &'static str {
    match kind {
        NativeAccountDataWakeupKind::AgentNotificationPreferences => {
            "matrix-agent-notification-preferences-updated"
        }
        NativeAccountDataWakeupKind::ImagePacks => IMAGE_PACKS_UPDATED_EVENT,
        NativeAccountDataWakeupKind::AgentApprovalHistory => AGENT_APPROVAL_HISTORY_UPDATED_EVENT,
        NativeAccountDataWakeupKind::LiveVoiceSettings => "matrix-live-voice-settings-updated",
        NativeAccountDataWakeupKind::LiveVoiceToken => "matrix-live-voice-token-updated",
    }
}

/// Start the Core owner and emit pack wakeups on the existing Tauri event.
pub fn start(
    client: &Client,
    app: AppHandle,
    session_generation: u64,
) -> Result<NativeImagePackOwner, &'static str> {
    let drafts_app = app.clone();
    NativeImagePackOwner::start(
        client,
        Arc::new(move |signal: NativeImagePackUpdateSignal| {
            if signal.kind == NativeAccountDataWakeupKind::LiveVoiceToken {
                crate::desktop_live_voice::trigger_token_sync(&app);
            }
            let _ = app.emit(event_name_for_account_data_wakeup(signal.kind), signal);
        }),
        Arc::new(move |signal: NativeDraftUpdateSignal| {
            let _ = drafts_app.emit(DRAFTS_UPDATED_EVENT, signal);
        }),
        session_generation,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wakeup_kinds_emit_distinct_tauri_events() {
        assert_eq!(
            event_name_for_account_data_wakeup(NativeAccountDataWakeupKind::ImagePacks),
            IMAGE_PACKS_UPDATED_EVENT
        );
        assert_eq!(
            event_name_for_account_data_wakeup(NativeAccountDataWakeupKind::AgentApprovalHistory),
            AGENT_APPROVAL_HISTORY_UPDATED_EVENT
        );
        assert_ne!(
            IMAGE_PACKS_UPDATED_EVENT,
            AGENT_APPROVAL_HISTORY_UPDATED_EVENT
        );
    }
}
