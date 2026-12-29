//! Shared transport contracts: closed error categories, payload bounds,
//! wire-safe integer helpers, and the desktop `matrix_*` invoke census.
//!
//! Pure error/bounds/counter primitives live in `synara_types::transport`.
//! The original in-process `Core::command` JSON envelope, `CommandRegistry`,
//! and `MatrixIpcEnvelope` stream sink were retired by ADR 0008 in favor of
//! typed `Core` / UniFFI methods and owner emit callbacks.

#[cfg(feature = "full-app")]
mod census;

#[cfg(feature = "full-app")]
pub use census::*;
#[cfg(feature = "full-app")]
pub use synara_types::transport::{
    checked_next_wire_counter, is_valid_wire_counter, payload_within_bounds,
    FORBID_MEDIA_BYTES_OVER_JSON_IPC, MAX_ENVELOPE_PAYLOAD_JSON_BYTES, MAX_WIRE_COUNTER,
};
pub use synara_types::transport::{MatrixIpcError, MatrixIpcErrorCategory};
