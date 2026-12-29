//! Desktop bridges for the ignored-user list through typed `Core` methods.

use synara_core::app::user_profile::{
    MatrixIgnoredUsersSnapshot, MatrixIgnoredUsersWriteResult, MatrixReportUserWriteResult,
};
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use crate::matrix::auth::product::MatrixAuthCommandError;

pub(crate) async fn ignored_users_snapshot(
    core: &Core,
) -> Result<MatrixIgnoredUsersSnapshot, MatrixAuthCommandError> {
    let payload = core
        .ignored_users_snapshot()
        .await
        .map_err(map_ignored_core_error)?;
    Ok(payload)
}

pub(crate) async fn ignored_users_ignore(
    core: &Core,
    user_id: String,
) -> Result<MatrixIgnoredUsersWriteResult, MatrixAuthCommandError> {
    let payload = core
        .ignored_users_ignore(synara_core::core_api::MatrixIgnoredUsersUserRequest { user_id })
        .await
        .map_err(map_ignored_core_error)?;
    Ok(payload)
}

pub(crate) async fn ignored_users_unignore(
    core: &Core,
    user_id: String,
) -> Result<MatrixIgnoredUsersWriteResult, MatrixAuthCommandError> {
    let payload = core
        .ignored_users_unignore(synara_core::core_api::MatrixIgnoredUsersUserRequest { user_id })
        .await
        .map_err(map_ignored_core_error)?;
    Ok(payload)
}

pub(crate) async fn report_user(
    core: &Core,
    user_id: String,
    reason: Option<String>,
) -> Result<MatrixReportUserWriteResult, MatrixAuthCommandError> {
    core.report_user(synara_core::core_api::MatrixReportUserRequest { user_id, reason })
        .await
        .map_err(map_report_user_core_error)
}

fn map_report_user_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    let diagnostic = error
        .diagnostic_id
        .as_deref()
        .unwrap_or("v-profile.report-sdk-failed");
    match error.category {
        MatrixIpcErrorCategory::Forbidden => MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            if diagnostic == "v-profile.report-no-session" {
                diagnostic
            } else {
                "p2-report-user-no-session"
            },
        ),
        MatrixIpcErrorCategory::SdkInvariant => MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native user report request is invalid.",
            diagnostic,
        ),
        _ => match diagnostic {
            "v-profile.report-rate-limited" => MatrixAuthCommandError::new(
                "RateLimited",
                "Your homeserver is limiting how fast you can submit reports. Try again later.",
                diagnostic,
            ),
            "v-profile.report-not-found" => MatrixAuthCommandError::new(
                "NotFound",
                "That user could not be found on your homeserver.",
                diagnostic,
            ),
            _ => MatrixAuthCommandError::new(
                "Unknown",
                "The native user report could not be submitted.",
                diagnostic,
            ),
        },
    }
}

fn map_ignored_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    let diagnostic = error
        .diagnostic_id
        .as_deref()
        .unwrap_or("v-profile.ignore-sdk-failed");
    match error.category {
        MatrixIpcErrorCategory::Forbidden => MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "d0.4-send-requires-session",
        ),
        MatrixIpcErrorCategory::SdkInvariant => MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native ignored-user request is invalid.",
            diagnostic,
        ),
        _ => MatrixAuthCommandError::new(
            "Unknown",
            "The native ignored-user list is unavailable.",
            diagnostic,
        ),
    }
}
