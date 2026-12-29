//! Desktop bridges for presence commands through typed `Core` methods.
//!
//! Core owns the live `NativePresenceOwner` after the shell attaches it.
//! This adapter maps closed Core categories onto the existing Tauri error
//! shape. React command names are unchanged.

use synara_core::app::presence::{
    NativePresenceSnapshotResult, NativePresenceSubscription, NativePresenceWriteResult,
};
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use super::error::{invalid_request, no_session, stale_generation, unknown};
use crate::matrix::auth::product::MatrixAuthCommandError;

pub(crate) async fn presence_set(
    core: &Core,
    state: String,
    status_msg: Option<String>,
) -> Result<NativePresenceWriteResult, MatrixAuthCommandError> {
    core.presence_set(synara_core::core_api::MatrixPresenceSetRequest { state, status_msg })
        .await
        .map_err(map_presence_set_core_error)
}

pub(crate) async fn presence_snapshot(
    core: &Core,
    user_id: String,
) -> Result<NativePresenceSnapshotResult, MatrixAuthCommandError> {
    core.presence_snapshot(synara_core::core_api::MatrixPresenceSnapshotRequest { user_id })
        .await
        .map_err(|error| map_presence_core_error(error, "v-presence-invalid-user-id"))
}

pub(crate) async fn presence_subscribe(
    core: &Core,
    user_id: String,
) -> Result<NativePresenceSubscription, MatrixAuthCommandError> {
    core.presence_subscribe(synara_core::core_api::MatrixPresenceSubscribeRequest { user_id })
        .await
        .map_err(|error| map_presence_core_error(error, "v-presence-invalid-user-id"))
}

pub(crate) async fn presence_unsubscribe(
    core: &Core,
    subscription_id: String,
) -> Result<(), MatrixAuthCommandError> {
    core.presence_unsubscribe(synara_core::core_api::MatrixPresenceUnsubscribeRequest {
        subscription_id,
    })
    .await
    .map_err(|error| map_presence_core_error(error, "v-presence-invalid-subscription-id"))
}

fn map_presence_set_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-presence-user-owner-missing"),
        MatrixIpcErrorCategory::SdkInvariant => {
            let diagnostic_id = match error.diagnostic_id.as_deref() {
                Some("p4.7-status-msg-cap") => "p4.7-status-msg-cap",
                _ => "v-presence-state-unsupported",
            };
            invalid_request(
                "The native Matrix presence request is invalid.",
                diagnostic_id,
            )
        }
        MatrixIpcErrorCategory::StaleSessionGeneration => stale_generation(
            "The native Matrix presence session changed.",
            "v-presence-stale-session-generation",
        ),
        _ => match error.diagnostic_id.as_deref() {
            Some("v-presence-set-sdk-failed") => unknown(
                "The native Matrix presence status could not be updated.",
                "v-presence-set-sdk-failed",
            ),
            _ => unknown(
                "Native Matrix presence is unavailable.",
                "v-presence-store-read-failed",
            ),
        },
    }
}

fn map_presence_core_error(
    error: MatrixIpcError,
    invalid_diagnostic_id: &'static str,
) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-presence-user-owner-missing"),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix presence request is invalid.",
            invalid_diagnostic_id,
        ),
        MatrixIpcErrorCategory::StaleSessionGeneration => stale_generation(
            "The native Matrix presence session changed.",
            "v-presence-stale-session-generation",
        ),
        _ => unknown(
            "Native Matrix presence is unavailable.",
            "v-presence-store-read-failed",
        ),
    }
}
