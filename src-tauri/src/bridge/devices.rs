//! Desktop bridges for device management commands through typed `Core` methods.
//!
//! Password UIAA stays in the desktop product command so the password never
//! crosses this boundary. React command names are unchanged.

use synara_core::app::devices::{NativeDeviceDeleteResult, NativeDeviceSnapshot};
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use super::error::{allowlisted_or, invalid_request, no_session, stale_generation, unknown};
use crate::matrix::auth::product::MatrixAuthCommandError;

pub(crate) async fn device_snapshot(
    core: &Core,
) -> Result<NativeDeviceSnapshot, MatrixAuthCommandError> {
    core.device_snapshot()
        .await
        .map_err(map_device_snapshot_core_error)
}

pub(crate) async fn device_rename(
    core: &Core,
    device_id: String,
    display_name: String,
) -> Result<NativeDeviceSnapshot, MatrixAuthCommandError> {
    core.device_rename(synara_core::core_api::MatrixDeviceRenameRequest {
        device_id,
        display_name,
    })
    .await
    .map_err(map_device_rename_core_error)
}

pub(crate) async fn device_delete_start(
    core: &Core,
    device_ids: Vec<String>,
) -> Result<NativeDeviceDeleteResult, MatrixAuthCommandError> {
    core.device_delete_start(synara_core::core_api::MatrixDeviceDeleteStartRequest { device_ids })
        .await
        .map_err(map_device_delete_core_error)
}

pub(crate) async fn device_delete_cancel(
    core: &Core,
    operation_id: u64,
    session_generation: u64,
) -> Result<(), MatrixAuthCommandError> {
    core.device_delete_cancel(synara_core::core_api::MatrixDeviceDeleteCancelRequest {
        operation_id,
        session_generation,
    })
    .await
    .map_err(map_device_delete_core_error)
}

fn map_device_snapshot_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-crypto.7-device-requires-session"),
        _ => unknown(
            "Native Matrix device management is unavailable.",
            "v-crypto.7-device-snapshot-server-failed",
        ),
    }
}

fn map_device_rename_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-crypto.7-device-requires-session"),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix device request is invalid.",
            "v-crypto.7-device-rename-empty",
        ),
        _ => MatrixAuthCommandError::new(
            "Unknown",
            "Native Matrix device management is unavailable.",
            error
                .diagnostic_id
                .as_deref()
                .unwrap_or("v-crypto.7-device-rename-failed"),
        ),
    }
}

fn map_device_delete_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => match error.diagnostic_id.as_deref() {
            Some("v-crypto.7-device-delete-auth-unsupported") => MatrixAuthCommandError::new(
                "Forbidden",
                "The homeserver requires an unsupported authentication step for device logout.",
                "v-crypto.7-device-delete-auth-unsupported",
            ),
            _ => no_session("v-crypto.7-device-requires-session"),
        },
        MatrixIpcErrorCategory::StaleSessionGeneration => stale_generation(
            "The native Matrix session changed during device logout.",
            "v-crypto.7-device-delete-stale-generation",
        ),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix device request is invalid.",
            allowlisted_or(
                error.diagnostic_id.as_deref(),
                &[
                    "v-crypto.7-device-delete-selection-empty",
                    "v-crypto.7-device-delete-not-pending",
                    "v-crypto.7-device-delete-operation-mismatch",
                ],
                "v-crypto.7-device-delete-selection-invalid",
            ),
        ),
        _ => unknown(
            "Native Matrix device management is unavailable.",
            "v-crypto.7-device-delete-start-failed",
        ),
    }
}
