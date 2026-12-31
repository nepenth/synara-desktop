//! Desktop bridges for verification commands through typed `Core` methods.
//!
//! Core owns the live `NativeVerificationOwner` after the shell attaches it.
//! This adapter maps closed Core categories onto the existing Tauri error
//! shape. React command names are unchanged.

use synara_core::app::verification::{NativeVerificationInbox, NativeVerificationRequest};
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use super::error::{allowlisted_or, invalid_request, no_session, unknown};
use crate::matrix::auth::product::MatrixAuthCommandError;
use crate::matrix::verification::live::map_verification_error;

struct VerificationErrorSpec {
    invalid_message: &'static str,
    invalid_allowlist: &'static [&'static str],
    invalid_fallback: &'static str,
    other_allowlist: &'static [&'static str],
    other_fallback: &'static str,
    unsupported_own_identity: bool,
}

fn map_verification_core_error(
    error: MatrixIpcError,
    spec: &VerificationErrorSpec,
) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => {
            map_verification_error("v-crypto.1-start-requires-session")
        }
        MatrixIpcErrorCategory::UnsupportedCapability if spec.unsupported_own_identity => {
            map_verification_error("v-crypto.1-own-identity-unavailable")
        }
        MatrixIpcErrorCategory::SdkInvariant => {
            if let Some(id) = error
                .diagnostic_id
                .as_deref()
                .and_then(|id| spec.invalid_allowlist.iter().copied().find(|a| *a == id))
            {
                map_verification_error(id)
            } else {
                invalid_request(spec.invalid_message, spec.invalid_fallback)
            }
        }
        _ => map_verification_error(allowlisted_or(
            error.diagnostic_id.as_deref(),
            spec.other_allowlist,
            spec.other_fallback,
        )),
    }
}

pub(crate) async fn verification_list(
    core: &Core,
) -> Result<NativeVerificationInbox, MatrixAuthCommandError> {
    core.verification_list().await.map_err(|error| {
        if error.category == MatrixIpcErrorCategory::Forbidden {
            no_session("v-crypto.1-start-requires-session")
        } else {
            unknown(
                "Device verification could not be completed.",
                "v-crypto.1-list-unavailable",
            )
        }
    })
}

pub(crate) async fn verification_start(
    core: &Core,
    device_id: Option<String>,
) -> Result<NativeVerificationRequest, MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "The native Matrix verification request is invalid.",
        invalid_allowlist: &["v-crypto.1-device-not-found"],
        invalid_fallback: "v-crypto.1-device-not-found",
        other_allowlist: &[
            "v-crypto.1-device-query-failed",
            "v-crypto.1-device-request-failed",
            "v-crypto.1-identity-query-failed",
            "v-crypto.1-own-request-failed",
        ],
        other_fallback: "v-crypto.1-own-request-failed",
        unsupported_own_identity: true,
    };
    core.verification_start(synara_core::core_api::MatrixVerificationStartRequest { device_id })
        .await
        .map_err(|error| map_verification_core_error(error, &SPEC))
}

pub(crate) async fn verification_accept(
    core: &Core,
    flow_id: String,
) -> Result<NativeVerificationRequest, MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "The native Matrix verification request is invalid.",
        invalid_allowlist: &["v-crypto.1-flow-not-found", "v-crypto.1-sas-invalid-state"],
        invalid_fallback: "v-crypto.1-flow-not-found",
        other_allowlist: &["v-crypto.1-accept-failed"],
        other_fallback: "v-crypto.1-accept-failed",
        unsupported_own_identity: false,
    };
    core.verification_accept(synara_core::core_api::MatrixVerificationAcceptRequest { flow_id })
        .await
        .map_err(|error| map_verification_core_error(error, &SPEC))
}

pub(crate) async fn verification_begin_sas(
    core: &Core,
    flow_id: String,
) -> Result<NativeVerificationRequest, MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "The native Matrix verification request is invalid.",
        invalid_allowlist: &["v-crypto.1-flow-not-found", "v-crypto.1-sas-invalid-state"],
        invalid_fallback: "v-crypto.1-sas-invalid-state",
        other_allowlist: &[
            "v-crypto.1-sas-start-failed",
            "v-crypto.1-sas-start-unavailable",
            "v-crypto.1-sas-accept-failed",
        ],
        other_fallback: "v-crypto.1-sas-start-failed",
        unsupported_own_identity: false,
    };
    core.verification_begin_sas(synara_core::core_api::MatrixVerificationBeginSasRequest {
        flow_id,
    })
    .await
    .map_err(|error| map_verification_core_error(error, &SPEC))
}

pub(crate) async fn verification_confirm(
    core: &Core,
    flow_id: String,
) -> Result<NativeVerificationRequest, MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "The verification comparison is not ready.",
        invalid_allowlist: &[
            "v-crypto.1-flow-not-found",
            "v-crypto.1-confirm-before-sas",
            "v-crypto.1-sas-unavailable",
        ],
        invalid_fallback: "v-crypto.1-confirm-before-sas",
        other_allowlist: &["v-crypto.1-confirm-failed"],
        other_fallback: "v-crypto.1-confirm-failed",
        unsupported_own_identity: false,
    };
    core.verification_confirm(synara_core::core_api::MatrixVerificationConfirmRequest { flow_id })
        .await
        .map_err(|error| map_verification_core_error(error, &SPEC))
}

pub(crate) async fn verification_mismatch(
    core: &Core,
    flow_id: String,
) -> Result<NativeVerificationRequest, MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "The verification comparison is not ready.",
        invalid_allowlist: &["v-crypto.1-flow-not-found", "v-crypto.1-sas-unavailable"],
        invalid_fallback: "v-crypto.1-sas-unavailable",
        other_allowlist: &["v-crypto.1-mismatch-failed"],
        other_fallback: "v-crypto.1-mismatch-failed",
        unsupported_own_identity: false,
    };
    core.verification_mismatch(synara_core::core_api::MatrixVerificationMismatchRequest { flow_id })
        .await
        .map_err(|error| map_verification_core_error(error, &SPEC))
}

pub(crate) async fn verification_cancel(
    core: &Core,
    flow_id: String,
) -> Result<NativeVerificationRequest, MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "The native Matrix verification request is invalid.",
        invalid_allowlist: &["v-crypto.1-flow-not-found"],
        invalid_fallback: "v-crypto.1-flow-not-found",
        other_allowlist: &[
            "v-crypto.1-sas-cancel-failed",
            "v-crypto.1-request-cancel-failed",
        ],
        other_fallback: "v-crypto.1-request-cancel-failed",
        unsupported_own_identity: false,
    };
    core.verification_cancel(synara_core::core_api::MatrixVerificationCancelRequest { flow_id })
        .await
        .map_err(|error| map_verification_core_error(error, &SPEC))
}

pub(crate) async fn verification_dismiss(
    core: &Core,
    flow_id: String,
) -> Result<(), MatrixAuthCommandError> {
    const SPEC: VerificationErrorSpec = VerificationErrorSpec {
        invalid_message: "An active verification request must be cancelled before it is dismissed.",
        invalid_allowlist: &[
            "v-crypto.1-flow-not-found",
            "v-crypto.1-dismiss-active-flow",
        ],
        invalid_fallback: "v-crypto.1-dismiss-active-flow",
        other_allowlist: &[],
        other_fallback: "v-crypto.1-dismiss-active-flow",
        unsupported_own_identity: false,
    };
    core.verification_dismiss(synara_core::core_api::MatrixVerificationDismissRequest { flow_id })
        .await
        .map_err(|error| map_verification_core_error(error, &SPEC))
}
