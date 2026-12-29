//! Shared error-construction helpers for desktop bridge adapters.

use crate::matrix::auth::product::MatrixAuthCommandError;

pub(crate) fn no_session(diagnostic_id: &'static str) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new(
        "Forbidden",
        "No native Matrix session is active.",
        diagnostic_id,
    )
}

pub(crate) fn invalid_request(
    message: &'static str,
    diagnostic_id: &'static str,
) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new("InvalidRequest", message, diagnostic_id)
}

pub(crate) fn stale_generation(
    message: &'static str,
    diagnostic_id: &'static str,
) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new("StaleSessionGeneration", message, diagnostic_id)
}

pub(crate) fn unknown(
    message: &'static str,
    diagnostic_id: &'static str,
) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new("Unknown", message, diagnostic_id)
}

pub(crate) fn allowlisted_or(
    diagnostic_id: Option<&str>,
    allowlist: &[&'static str],
    fallback: &'static str,
) -> &'static str {
    diagnostic_id
        .and_then(|id| allowlist.iter().copied().find(|allowed| *allowed == id))
        .unwrap_or(fallback)
}
