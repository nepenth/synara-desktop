//! Closed IPC error categories, payload bounds, and wire-safe integer helpers.

mod error;
mod version;
mod wire_counter;

pub use error::*;
pub use version::*;
pub use wire_counter::{checked_next_wire_counter, is_valid_wire_counter, MAX_WIRE_COUNTER};
