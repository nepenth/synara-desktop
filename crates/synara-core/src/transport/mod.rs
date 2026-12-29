//! Shared transport contracts: closed error categories, payload bounds,
//! wire-safe integer helpers, and the desktop `matrix_*` invoke census.
//!
//! The original in-process `Core::command` JSON envelope, `CommandRegistry`,
//! and `MatrixIpcEnvelope` stream sink were retired by ADR 0008 in favor of
//! typed `Core` / UniFFI methods and owner emit callbacks.

#[cfg(feature = "full-app")]
mod census;
mod error;
#[cfg(feature = "full-app")]
mod version;
#[cfg(feature = "full-app")]
mod wire_counter;

#[cfg(feature = "full-app")]
pub use census::*;
pub use error::*;
#[cfg(feature = "full-app")]
pub use version::*;
#[cfg(feature = "full-app")]
pub use wire_counter::{checked_next_wire_counter, is_valid_wire_counter, MAX_WIRE_COUNTER};
