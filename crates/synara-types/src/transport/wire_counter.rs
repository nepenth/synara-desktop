//! Wire-safe counter bounds for Matrix IPC (R0.3 / REV-004).
//!
//! Session generations and sequence numbers are JSON numbers on the wire.
//! JavaScript `number` is IEEE-754 double and only preserves integers up to
//! `Number.MAX_SAFE_INTEGER` (2^53 − 1).

/// Maximum inclusive wire counter (`Number.MAX_SAFE_INTEGER` / 2^53 − 1).
pub const MAX_WIRE_COUNTER: u64 = 9_007_199_254_740_991;

/// True when `n` is a non-negative integer representable exactly in JS `number`.
#[inline]
pub fn is_valid_wire_counter(n: u64) -> bool {
    n <= MAX_WIRE_COUNTER
}

/// Checked successor of a wire counter, or `None` if it would leave the safe range.
#[inline]
pub fn checked_next_wire_counter(last: u64) -> Option<u64> {
    last.checked_add(1).filter(|&n| n <= MAX_WIRE_COUNTER)
}

#[cfg(test)]
mod wire_counter_unit_tests {
    use super::*;

    #[test]
    fn max_matches_js_safe_integer() {
        assert_eq!(MAX_WIRE_COUNTER, (1u64 << 53) - 1);
        assert!(is_valid_wire_counter(0));
        assert!(is_valid_wire_counter(MAX_WIRE_COUNTER));
        assert!(!is_valid_wire_counter(MAX_WIRE_COUNTER + 1));
    }

    #[test]
    fn checked_next_at_boundary() {
        assert_eq!(checked_next_wire_counter(0), Some(1));
        assert_eq!(
            checked_next_wire_counter(MAX_WIRE_COUNTER - 1),
            Some(MAX_WIRE_COUNTER)
        );
        assert_eq!(checked_next_wire_counter(MAX_WIRE_COUNTER), None);
    }
}
