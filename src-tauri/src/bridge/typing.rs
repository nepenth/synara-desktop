//! Desktop bridges for typing commands through typed `Core` methods.
//!
//! Core owns the live `NativeTypingOwner` after the shell attaches it.
//! This adapter maps closed Core categories onto the existing Tauri error
//! shape. React command names are unchanged.

use synara_core::app::typing::NativeTypingSnapshot;
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use super::error::{invalid_request, no_session, unknown};
use crate::matrix::auth::product::MatrixAuthCommandError;

pub(crate) async fn typing_set(
    core: &Core,
    room_id: String,
    typing: bool,
) -> Result<(), MatrixAuthCommandError> {
    core.typing_set(synara_core::core_api::MatrixTypingSetRequest { room_id, typing })
        .await
        .map_err(|error| map_typing_core_error(error, true))
}

pub(crate) async fn typing_snapshot(
    core: &Core,
) -> Result<NativeTypingSnapshot, MatrixAuthCommandError> {
    core.typing_snapshot()
        .await
        .map_err(|error| map_typing_core_error(error, false))
}

fn map_typing_core_error(error: MatrixIpcError, allow_not_found: bool) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-rooms.4-typing-owner-user-missing"),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix typing request is invalid.",
            "v-rooms.4-typing-invalid-room",
        ),
        _ if allow_not_found => match error.diagnostic_id.as_deref() {
            Some("v-rooms.4-typing-room-missing") => MatrixAuthCommandError::new(
                "NotFound",
                "The native Matrix typing room was not found.",
                "v-rooms.4-typing-room-missing",
            ),
            Some("v-rooms.4-typing-room-not-joined") => MatrixAuthCommandError::new(
                "NotFound",
                "The native Matrix typing room was not found.",
                "v-rooms.4-typing-room-not-joined",
            ),
            _ => unknown(
                "The native Matrix typing notice is unavailable.",
                "v-rooms.4-typing-notice-failed",
            ),
        },
        _ => unknown(
            "The native Matrix typing notice is unavailable.",
            "v-rooms.4-typing-notice-failed",
        ),
    }
}
