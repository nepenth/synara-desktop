//! Hard policy constants for typed Core and FFI boundaries.

/// Soft upper bound for a single JSON-encoded control payload (bytes).
/// Larger domain bodies must use chunking or dedicated native byte channels.
pub const MAX_ENVELOPE_PAYLOAD_JSON_BYTES: usize = 1_048_576; // 1 MiB

/// Large media bytes must never be serialized through JSON IPC.
/// Use binary handles / chunked native transfer APIs instead (ADR 0005).
pub const FORBID_MEDIA_BYTES_OVER_JSON_IPC: bool = true;

/// Return true when a JSON-encoded payload length is within policy bounds.
#[inline]
pub fn payload_within_bounds(json_byte_len: usize) -> bool {
    json_byte_len <= MAX_ENVELOPE_PAYLOAD_JSON_BYTES
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::transport::{MatrixIpcErrorCategory, MAX_WIRE_COUNTER};

    #[test]
    fn transport_policy_constants_remain_closed() {
        assert_eq!(MAX_ENVELOPE_PAYLOAD_JSON_BYTES, 1_048_576);
        assert_eq!(MAX_WIRE_COUNTER, 9_007_199_254_740_991);
        assert!(!MatrixIpcErrorCategory::ALL.is_empty());
        const { assert!(FORBID_MEDIA_BYTES_OVER_JSON_IPC) };
        assert!(payload_within_bounds(MAX_ENVELOPE_PAYLOAD_JSON_BYTES));
        assert!(!payload_within_bounds(MAX_ENVELOPE_PAYLOAD_JSON_BYTES + 1));
    }
}
