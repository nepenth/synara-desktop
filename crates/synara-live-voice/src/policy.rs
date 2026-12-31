//! Pure playback timing, jitter pre-buffer, mic-gate, and summary-drain
//! policies shared across Synara Desktop (`cpal`) and Synara iOS (`AVAudioEngine`).

pub const OPENAI_REALTIME_DEFAULT_SAMPLE_RATE: u32 = 24_000;
pub const GEMINI_LIVE_INPUT_SAMPLE_RATE: u32 = 16_000;
pub const GEMINI_LIVE_OUTPUT_SAMPLE_RATE: u32 = 24_000;
pub const LIVE_VOICE_FRAME_MS: u64 = 80;

pub const ALLOWED_LIVE_VOICE_SAMPLE_RATES: [u32; 7] =
    [8_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000];

pub const PLAYBACK_TAIL_GUARD_MS: u64 = 250;
pub const PLAYBACK_MAX_BUFFERED_SECONDS: u32 = 30;
/// Initial playback jitter pre-buffer (320 ms) accumulated when transitioning
/// from idle/underrun/flush before draining samples to the output device,
/// absorbing bursty TTS arrival and proxy/network jitter.
pub const PLAYBACK_PREBUFFER_MS: u64 = 320;
/// Maximum wall-clock wait before releasing a short utterance (< 320 ms) from
/// the playback pre-buffer so brief replies ("Yes.", "Done.") never stall.
pub const PLAYBACK_PREBUFFER_MAX_WAIT_MS: u64 = 360;
/// Quiet drain window after BOTH `response.done` and the most recent downlink
/// audio chunk before auto-closing a Voice Summary session.
pub const SUMMARY_QUIET_DRAIN_MS: u64 = 1_200;
/// Hard safety cap for Voice Summary drain completion.
pub const SUMMARY_DRAIN_TIMEOUT_MS: u64 = 20_000;

pub fn is_allowed_sample_rate(rate: u32) -> bool {
    ALLOWED_LIVE_VOICE_SAMPLE_RATES.contains(&rate)
}

/// Anti-howl microphone uplink gate predicate shared by Desktop and iOS.
#[allow(clippy::too_many_arguments)]
pub fn should_transmit_live_voice_mic(
    ptt_mode: bool,
    ptt_pressed: bool,
    muted: bool,
    playback_active: bool,
    hardware_aec_active: bool,
    allow_barge_in: bool,
    interrupted: bool,
) -> bool {
    if interrupted || muted {
        return false;
    }
    if playback_active {
        // Full-duplex barge-in requires hands-free mode + active hardware AEC + explicit opt-in.
        return !ptt_mode && hardware_aec_active && allow_barge_in;
    }
    if ptt_mode {
        return ptt_pressed;
    }
    true
}

/// Compute monotonic deadline (ms) until which speaker playback + acoustic tail
/// guard remain active, accounting for ALL samples currently queued in the playback ring.
pub fn compute_playback_mute_until_ms(
    now_mono_ms: u64,
    buffered_output_samples: usize,
    output_sample_rate: u32,
    tail_guard_ms: u64,
) -> u64 {
    let rate = u64::from(if output_sample_rate == 0 {
        OPENAI_REALTIME_DEFAULT_SAMPLE_RATE
    } else {
        output_sample_rate
    });
    let remaining_ms =
        ((buffered_output_samples as u64).saturating_mul(1_000)).saturating_add(rate - 1) / rate;
    now_mono_ms
        .saturating_add(remaining_ms)
        .saturating_add(tail_guard_ms)
}

/// Returns `true` when a server barge-in / speech-started / cancelled event
/// should flush local playback.
///
/// In Push-to-Talk mode while PTT is released, the client is not transmitting
/// microphone audio, so a stray server speech-started / yield event cannot be a
/// user barge-in and must not cut off the active spoken reply.
pub const fn should_flush_playback_on_yield(ptt_mode: bool, ptt_active: bool) -> bool {
    !ptt_mode || ptt_active
}

/// Target playback jitter pre-buffer depth in mono output samples for a given
/// sample rate (320 ms, floored at 1,920 samples to match Desktop and iOS).
pub const fn prebuffer_samples_for_rate(sample_rate: u32) -> usize {
    let samples = ((sample_rate as u64) * PLAYBACK_PREBUFFER_MS) / 1_000;
    if samples < 1_920 {
        1_920
    } else {
        samples as usize
    }
}

/// Returns `true` when buffered downlink audio should begin draining to the
/// output device.
///
/// Once primed (or while output samples are already scheduled), any pending
/// sample is released immediately. While unprimed, playback waits until
/// `prebuffer_samples_for_rate(sample_rate)` samples accumulate or
/// `PLAYBACK_PREBUFFER_MAX_WAIT_MS` elapses so short utterances never stall.
pub const fn should_start_prebuffered_playback(
    pending_samples: usize,
    scheduled_samples: usize,
    primed: bool,
    unprimed_wait_ms: u64,
    sample_rate: u32,
) -> bool {
    if primed || scheduled_samples > 0 {
        return pending_samples > 0;
    }
    if pending_samples == 0 {
        return false;
    }
    pending_samples >= prebuffer_samples_for_rate(sample_rate)
        || unprimed_wait_ms >= PLAYBACK_PREBUFFER_MAX_WAIT_MS
}

/// Returns `true` when an auto-closing Voice Summary session has safely
/// finished playing all trailing TTS audio chunks after `response.done`.
///
/// Because `response.done` can arrive while trailing audio chunks are still
/// draining, closing requires both an empty playback buffer and
/// `SUMMARY_QUIET_DRAIN_MS` of quiet since BOTH `response.done` and the most
/// recent downlink audio chunk (capped by `max_drain_timeout_ms`).
pub const fn should_close_summary_after_drain(
    buffered_samples: usize,
    now_mono_ms: u64,
    playback_until_mono_ms: u64,
    since_reply_done_ms: u64,
    since_last_audio_ms: u64,
    max_drain_timeout_ms: u64,
) -> bool {
    if since_reply_done_ms >= max_drain_timeout_ms {
        return true;
    }
    buffered_samples == 0
        && now_mono_ms >= playback_until_mono_ms
        && since_reply_done_ms >= SUMMARY_QUIET_DRAIN_MS
        && since_last_audio_ms >= SUMMARY_QUIET_DRAIN_MS
}

/// Compute byte size of one `LIVE_VOICE_FRAME_MS` (80 ms) mono PCM16 LE frame
/// for a given sample rate (e.g. `3_840` @ 24 kHz, `2_560` @ 16 kHz).
pub fn live_voice_frame_bytes_for_rate(sample_rate: u32) -> usize {
    let safe_rate = if is_allowed_sample_rate(sample_rate) {
        sample_rate
    } else {
        OPENAI_REALTIME_DEFAULT_SAMPLE_RATE
    };
    let samples = ((u64::from(safe_rate) * LIVE_VOICE_FRAME_MS) / 1_000) as usize;
    samples.max(160) * 2
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prebuffer_samples_matches_desktop_and_ios_floor() {
        assert_eq!(prebuffer_samples_for_rate(0), 1_920);
        assert_eq!(prebuffer_samples_for_rate(4_000), 1_920);
        assert_eq!(prebuffer_samples_for_rate(8_000), 2_560);
        assert_eq!(prebuffer_samples_for_rate(16_000), 5_120);
        assert_eq!(prebuffer_samples_for_rate(24_000), 7_680);
        assert_eq!(prebuffer_samples_for_rate(48_000), 15_360);
    }

    #[test]
    fn prebuffer_start_policy_handles_primed_threshold_and_wait_bounds() {
        let prebuf = prebuffer_samples_for_rate(24_000);
        assert_eq!(prebuf, 7_680);
        assert!(!should_start_prebuffered_playback(
            0, 0, true, 1_000, 24_000
        ));
        assert!(should_start_prebuffered_playback(1, 0, true, 0, 24_000));
        assert!(should_start_prebuffered_playback(1, 10, false, 0, 24_000));
        assert!(!should_start_prebuffered_playback(
            prebuf - 1,
            0,
            false,
            PLAYBACK_PREBUFFER_MAX_WAIT_MS - 1,
            24_000
        ));
        assert!(should_start_prebuffered_playback(
            prebuf, 0, false, 0, 24_000
        ));
        assert!(should_start_prebuffered_playback(
            1,
            0,
            false,
            PLAYBACK_PREBUFFER_MAX_WAIT_MS,
            24_000
        ));
    }

    #[test]
    fn yield_and_summary_drain_boundary_checks() {
        assert!(!should_flush_playback_on_yield(true, false));
        assert!(should_flush_playback_on_yield(true, true));
        assert!(should_flush_playback_on_yield(false, false));

        assert!(!should_close_summary_after_drain(
            4_800,
            5_000,
            5_000,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_DRAIN_TIMEOUT_MS
        ));
        assert!(!should_close_summary_after_drain(
            0,
            4_999,
            5_000,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_DRAIN_TIMEOUT_MS
        ));
        assert!(!should_close_summary_after_drain(
            0,
            5_000,
            5_000,
            SUMMARY_QUIET_DRAIN_MS - 1,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_DRAIN_TIMEOUT_MS
        ));
        assert!(!should_close_summary_after_drain(
            0,
            5_000,
            5_000,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_QUIET_DRAIN_MS - 1,
            SUMMARY_DRAIN_TIMEOUT_MS
        ));
        assert!(should_close_summary_after_drain(
            0,
            5_000,
            5_000,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_QUIET_DRAIN_MS,
            SUMMARY_DRAIN_TIMEOUT_MS
        ));
        assert!(should_close_summary_after_drain(
            9_600,
            5_000,
            10_000,
            SUMMARY_DRAIN_TIMEOUT_MS,
            0,
            SUMMARY_DRAIN_TIMEOUT_MS
        ));
    }

    #[test]
    fn playback_mute_until_rounds_up_partial_ms_and_handles_zero_rate() {
        assert_eq!(compute_playback_mute_until_ms(100, 1, 24_000, 250), 351);
        assert_eq!(compute_playback_mute_until_ms(100, 0, 0, 250), 350);
        assert_eq!(compute_playback_mute_until_ms(0, 24_000, 0, 250), 1_250);
    }
}
