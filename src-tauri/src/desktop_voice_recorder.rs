//! Native desktop microphone capture and pure-Rust RFC 7845 Ogg/Opus voice
//! message encoding.
//!
//! Captures directly from the OS default microphone via `cpal` (CoreAudio on
//! macOS, ALSA/PipeWire-ALSA on Linux, WASAPI on Windows), streams mono PCM
//! through a dedicated non-blocking worker thread into a pure-Rust `mousiki`
//! 48 kHz Opus encoder (48 kbps VoIP), and packages the resulting packets via
//! `synara_core::app::audio_container::encode_opus_packets_to_ogg`.
//!
//! This bypasses WebView `MediaRecorder` / GStreamer / WebM fragmentation
//! differences across desktop platforms so every desktop OS produces identical
//! Matrix MSC3245 `audio/ogg` (`voice-message.ogg`) clips.

use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine as _;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, Sample, SampleFormat};
use mousiki::c_style_api::opus_encoder::{opus_encoder_ctl, OpusEncoderCtlRequest};
use mousiki::{Application, Bitrate, Channels, Encoder, Signal};
use serde::Serialize;
use tauri::{AppHandle, Emitter, State, WebviewWindow};

const OPUS_SAMPLE_RATE: u32 = 48_000;
const OPUS_FRAME_SAMPLES: usize = 960; // 20 ms @ 48 kHz
const OPUS_BITRATE_BPS: i32 = 48_000;
const OPUS_DEFAULT_PRE_SKIP: u16 = 312;
const OPUS_MAX_PACKET_BYTES: usize = 4_000;
const VOICE_MIN_DURATION_MS: u64 = 250;
const VOICE_MAX_DURATION_MS: u64 = 10 * 60 * 1000; // 10 minutes (~3.6 MB @ 48 kbps)
const VOICE_WAVEFORM_BARS: usize = 64;
const LEVEL_EMIT_INTERVAL: Duration = Duration::from_millis(60);
const PCM_CHANNEL_CAPACITY: usize = 256;

const EVENT_VOICE_RECORD_LEVEL: &str = "synara://voice-record-level";
const EVENT_VOICE_RECORD_MAX_DURATION: &str = "synara://voice-record-max-duration";

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct VoiceRecordLevelPayload {
    level: f32,
    elapsed_ms: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopVoiceRecordStartDto {
    pub sample_rate: u32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopVoiceClipDto {
    pub audio_base64: String,
    pub mime_type: String,
    pub filename: String,
    pub duration_ms: u64,
    pub waveform: Vec<f32>,
}

enum ControlCmd {
    Stop(mpsc::Sender<Result<DesktopVoiceClipDto, String>>),
    Cancel,
}

struct ActiveRecordingSession {
    control_tx: mpsc::Sender<ControlCmd>,
    join_handle: Option<thread::JoinHandle<()>>,
}

impl ActiveRecordingSession {
    fn cancel(mut self) {
        let _ = self.control_tx.send(ControlCmd::Cancel);
        if let Some(handle) = self.join_handle.take() {
            let _ = handle.join();
        }
    }
}

pub struct DesktopVoiceRecorderState {
    active: Mutex<Option<ActiveRecordingSession>>,
}

impl Default for DesktopVoiceRecorderState {
    fn default() -> Self {
        Self::new()
    }
}

impl DesktopVoiceRecorderState {
    pub fn new() -> Self {
        Self {
            active: Mutex::new(None),
        }
    }

    pub fn is_recording(&self) -> bool {
        self.active
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .is_some()
    }
}

fn ensure_main_window(window: &WebviewWindow) -> Result<(), String> {
    if window.label() != "main" {
        return Err("Voice recording is only allowed in the main Synara window.".to_owned());
    }
    Ok(())
}

/// Stateful mono PCM resampler (arbitrary input rate -> 48 kHz) + streaming
/// pure-Rust `mousiki` Opus encoder + RFC 7845 Ogg/Opus packager.
pub(crate) struct OpusStreamEncoder {
    input_sample_rate: u32,
    encoder: Encoder,
    pre_skip: u16,
    resample_phase: f64,
    prev_sample: f32,
    has_prev: bool,
    frame_buf: Vec<f32>,
    packet_buf: [u8; OPUS_MAX_PACKET_BYTES],
    packets: Vec<Vec<u8>>,
    frame_peaks: Vec<f32>,
    total_samples_48k: u64,
    max_samples_48k: u64,
}

impl OpusStreamEncoder {
    pub(crate) fn new(input_sample_rate: u32) -> Result<Self, String> {
        if input_sample_rate == 0 {
            return Err("Microphone reported an invalid sample rate.".to_owned());
        }
        let mut encoder = Encoder::builder(OPUS_SAMPLE_RATE, Channels::Mono, Application::Voip)
            .bitrate(Bitrate::Bits(OPUS_BITRATE_BPS))
            .signal(Signal::Voice)
            .vbr(true)
            .build()
            .map_err(|e| format!("Could not initialize Opus voice encoder: {e:?}"))?;

        let mut lookahead: i32 = 0;
        let pre_skip = match opus_encoder_ctl(
            encoder.as_raw_mut(),
            OpusEncoderCtlRequest::GetLookahead(&mut lookahead),
        ) {
            Ok(()) if lookahead > 0 => u16::try_from(lookahead).unwrap_or(OPUS_DEFAULT_PRE_SKIP),
            _ => OPUS_DEFAULT_PRE_SKIP,
        };

        Ok(Self {
            input_sample_rate,
            encoder,
            pre_skip,
            resample_phase: 0.0,
            prev_sample: 0.0,
            has_prev: false,
            frame_buf: Vec::with_capacity(OPUS_FRAME_SAMPLES),
            packet_buf: [0u8; OPUS_MAX_PACKET_BYTES],
            packets: Vec::new(),
            frame_peaks: Vec::new(),
            total_samples_48k: 0,
            max_samples_48k: (VOICE_MAX_DURATION_MS / 1000) * u64::from(OPUS_SAMPLE_RATE),
        })
    }

    pub(crate) fn push_mono_f32(&mut self, samples: &[f32]) -> Result<(), String> {
        if samples.is_empty() || self.total_samples_48k >= self.max_samples_48k {
            return Ok(());
        }

        if self.input_sample_rate == OPUS_SAMPLE_RATE {
            for &raw in samples {
                if self.total_samples_48k >= self.max_samples_48k {
                    break;
                }
                let s = if raw.is_finite() {
                    raw.clamp(-1.0, 1.0)
                } else {
                    0.0
                };
                self.push_48k_sample(s)?;
            }
            return Ok(());
        }

        // Continuous stateful linear interpolation across arbitrary chunk
        // boundaries (e.g. 44.1 kHz, 16 kHz, 96 kHz -> 48 kHz).
        let step = f64::from(self.input_sample_rate) / f64::from(OPUS_SAMPLE_RATE);
        for &raw in samples {
            if self.total_samples_48k >= self.max_samples_48k {
                break;
            }
            let curr = if raw.is_finite() {
                raw.clamp(-1.0, 1.0)
            } else {
                0.0
            };
            if !self.has_prev {
                self.prev_sample = curr;
                self.has_prev = true;
                continue;
            }
            while self.resample_phase < 1.0 && self.total_samples_48k < self.max_samples_48k {
                let t = self.resample_phase as f32;
                let interpolated = self.prev_sample + (curr - self.prev_sample) * t;
                self.push_48k_sample(interpolated)?;
                self.resample_phase += step;
            }
            self.resample_phase -= 1.0;
            self.prev_sample = curr;
        }
        Ok(())
    }

    fn push_48k_sample(&mut self, sample: f32) -> Result<(), String> {
        self.frame_buf.push(sample);
        self.total_samples_48k += 1;
        if self.frame_buf.len() == OPUS_FRAME_SAMPLES {
            self.encode_current_frame(true)?;
        }
        Ok(())
    }

    fn encode_current_frame(&mut self, record_peak: bool) -> Result<(), String> {
        if record_peak {
            let peak = self
                .frame_buf
                .iter()
                .fold(0.0f32, |acc, &s| acc.max(s.abs()));
            self.frame_peaks.push(peak);
        }
        let encoded_len = self
            .encoder
            .encode_float(&self.frame_buf, &mut self.packet_buf)
            .map_err(|e| format!("Opus voice encoding failed: {e:?}"))?;
        self.packets.push(self.packet_buf[..encoded_len].to_vec());
        self.frame_buf.clear();
        Ok(())
    }

    pub(crate) fn reached_max_duration(&self) -> bool {
        self.total_samples_48k >= self.max_samples_48k
    }

    pub(crate) fn finish(mut self) -> Result<(Vec<u8>, u64, Vec<f32>), String> {
        if self.total_samples_48k == 0 {
            return Err("No microphone audio was captured. Check your input device.".to_owned());
        }
        let duration_ms = (self.total_samples_48k * 1_000) / u64::from(OPUS_SAMPLE_RATE);
        if duration_ms < VOICE_MIN_DURATION_MS {
            return Err("Voice message is too short.".to_owned());
        }

        // Pad any trailing partial 20 ms frame with zeros and encode it.
        if !self.frame_buf.is_empty() {
            let peak = self
                .frame_buf
                .iter()
                .fold(0.0f32, |acc, &s| acc.max(s.abs()));
            self.frame_peaks.push(peak);
            self.frame_buf.resize(OPUS_FRAME_SAMPLES, 0.0);
            self.encode_current_frame(false)?;
        }

        // Flush one extra zero frame so the encoder's internal `pre_skip`
        // lookahead delay doesn't clip the final syllables; RFC 7845
        // `final_granule` trims the exact trailing padding cleanly.
        self.frame_buf.clear();
        self.frame_buf.resize(OPUS_FRAME_SAMPLES, 0.0);
        self.encode_current_frame(false)?;

        let final_granule = self
            .total_samples_48k
            .saturating_add(u64::from(self.pre_skip));
        let packet_refs: Vec<(&[u8], u32)> = self
            .packets
            .iter()
            .map(|p| (p.as_slice(), OPUS_FRAME_SAMPLES as u32))
            .collect();
        let ogg_bytes = synara_core::app::audio_container::encode_opus_packets_to_ogg(
            1,
            self.pre_skip,
            &packet_refs,
            Some(final_granule),
        )
        .map_err(|code| format!("Could not package Ogg/Opus voice message ({code})."))?;

        let waveform = extract_waveform_peaks(&self.frame_peaks, VOICE_WAVEFORM_BARS);
        Ok((ogg_bytes, duration_ms, waveform))
    }
}

/// Downsample frame peaks into `bars` normalized MSC1767 peaks in `0.0..=1.0`.
pub(crate) fn extract_waveform_peaks(samples: &[f32], bars: usize) -> Vec<f32> {
    let count = bars.clamp(1, 256);
    if samples.is_empty() {
        return vec![0.15; count];
    }
    let mut raw_peaks = vec![0.0f32; count];
    let block_size = samples.len() as f64 / count as f64;
    let mut max_peak = 0.0f32;

    for (i, slot) in raw_peaks.iter_mut().enumerate() {
        let start = (i as f64 * block_size).floor() as usize;
        let end = (((i + 1) as f64 * block_size).floor() as usize)
            .max(start + 1)
            .min(samples.len());
        let mut peak = 0.0f32;
        for &value in &samples[start..end] {
            if value.is_finite() {
                peak = peak.max(value.abs());
            }
        }
        *slot = peak;
        max_peak = max_peak.max(peak);
    }

    if max_peak <= 0.0 {
        return raw_peaks;
    }
    let scale = if max_peak < 0.85 {
        0.85 / max_peak
    } else {
        1.0 / max_peak
    };
    raw_peaks
        .into_iter()
        .map(|peak| ((peak * scale).clamp(0.0, 1.0) * 1000.0).round() / 1000.0)
        .collect()
}

fn downmix_to_mono_f32<T>(data: &[T], channels: usize) -> (Vec<f32>, f32)
where
    T: Copy,
    f32: FromSample<T>,
{
    let ch = channels.max(1);
    let frames = data.len() / ch;
    let mut mono = Vec::with_capacity(frames);
    let mut sum_sq = 0.0f64;

    if ch == 1 {
        for &sample in data {
            let v = f32::from_sample(sample);
            let s = if v.is_finite() { v } else { 0.0 };
            mono.push(s);
            sum_sq += f64::from(s) * f64::from(s);
        }
    } else {
        let inv_ch = 1.0f32 / ch as f32;
        for frame in data.chunks_exact(ch) {
            let mut acc = 0.0f32;
            for &sample in frame {
                let v = f32::from_sample(sample);
                if v.is_finite() {
                    acc += v;
                }
            }
            let s = acc * inv_ch;
            mono.push(s);
            sum_sq += f64::from(s) * f64::from(s);
        }
    }

    let rms = if mono.is_empty() {
        0.0
    } else {
        (sum_sq / mono.len() as f64).sqrt() as f32
    };
    let level = (rms * 3.5).clamp(0.0, 1.0);
    (mono, level)
}

fn build_cpal_input_stream(
    device: &cpal::Device,
    supported: &cpal::SupportedStreamConfig,
    pcm_tx: mpsc::SyncSender<Vec<f32>>,
    latest_level: Arc<AtomicU32>,
) -> Result<cpal::Stream, String> {
    let channels = usize::from(supported.channels());
    let stream_config: cpal::StreamConfig = (*supported).into();
    let err_fn = |err| {
        eprintln!("[synara-voice] audio input stream error: {err}");
    };

    macro_rules! build_typed {
        ($sample_ty:ty) => {{
            let tx = pcm_tx;
            let level_atom = latest_level;
            device
                .build_input_stream(
                    stream_config,
                    move |data: &[$sample_ty], _| {
                        let (mono, level) = downmix_to_mono_f32(data, channels);
                        level_atom.store(level.to_bits(), Ordering::Relaxed);
                        if !mono.is_empty() {
                            // Never block the real-time OS audio callback.
                            let _ = tx.try_send(mono);
                        }
                    },
                    err_fn,
                    None,
                )
                .map_err(|e| format!("Could not open microphone stream: {e}"))
        }};
    }

    match supported.sample_format() {
        SampleFormat::F32 => build_typed!(f32),
        SampleFormat::I16 => build_typed!(i16),
        SampleFormat::U16 => build_typed!(u16),
        SampleFormat::I32 => build_typed!(i32),
        SampleFormat::I8 => build_typed!(i8),
        SampleFormat::U8 => build_typed!(u8),
        other => Err(format!("Unsupported microphone sample format: {other:?}")),
    }
}

fn run_recorder_worker(
    app: AppHandle,
    control_rx: mpsc::Receiver<ControlCmd>,
    ready_tx: mpsc::Sender<Result<u32, String>>,
) {
    let host = cpal::default_host();
    let Some(device) = host.default_input_device() else {
        let _ = ready_tx.send(Err("No microphone input device was found.".to_owned()));
        return;
    };
    let supported = match device.default_input_config() {
        Ok(cfg) => cfg,
        Err(e) => {
            let _ = ready_tx.send(Err(format!(
                "Could not read microphone audio configuration: {e}"
            )));
            return;
        }
    };
    let sample_rate = supported.sample_rate();
    let mut encoder = match OpusStreamEncoder::new(sample_rate) {
        Ok(enc) => enc,
        Err(e) => {
            let _ = ready_tx.send(Err(e));
            return;
        }
    };

    let (pcm_tx, pcm_rx) = mpsc::sync_channel::<Vec<f32>>(PCM_CHANNEL_CAPACITY);
    let latest_level = Arc::new(AtomicU32::new(0.0f32.to_bits()));
    let stream =
        match build_cpal_input_stream(&device, &supported, pcm_tx, Arc::clone(&latest_level)) {
            Ok(stream) => stream,
            Err(e) => {
                let _ = ready_tx.send(Err(e));
                return;
            }
        };
    if let Err(e) = stream.play() {
        let _ = ready_tx.send(Err(format!("Could not start microphone capture: {e}")));
        return;
    }

    let _ = ready_tx.send(Ok(sample_rate));

    let started_at = Instant::now();
    let mut last_emit = Instant::now() - LEVEL_EMIT_INTERVAL;
    let mut max_duration_emitted = false;
    let mut encode_error: Option<String> = None;

    loop {
        // Drain any buffered PCM chunks into the streaming Opus encoder.
        while let Ok(chunk) = pcm_rx.try_recv() {
            if encode_error.is_none() {
                if let Err(err) = encoder.push_mono_f32(&chunk) {
                    encode_error = Some(err);
                }
            }
        }

        let elapsed_ms = started_at.elapsed().as_millis() as u64;
        if last_emit.elapsed() >= LEVEL_EMIT_INTERVAL {
            let level = f32::from_bits(latest_level.load(Ordering::Relaxed));
            let _ = app.emit_to(
                "main",
                EVENT_VOICE_RECORD_LEVEL,
                VoiceRecordLevelPayload { level, elapsed_ms },
            );
            last_emit = Instant::now();
        }

        if !max_duration_emitted
            && (elapsed_ms >= VOICE_MAX_DURATION_MS || encoder.reached_max_duration())
        {
            max_duration_emitted = true;
            let _ = app.emit_to("main", EVENT_VOICE_RECORD_MAX_DURATION, ());
        }

        match control_rx.recv_timeout(Duration::from_millis(20)) {
            Ok(ControlCmd::Cancel) | Err(mpsc::RecvTimeoutError::Disconnected) => {
                drop(stream);
                return;
            }
            Ok(ControlCmd::Stop(reply_tx)) => {
                // Stop hardware capture first so `pcm_rx` sees the final buffer.
                drop(stream);
                while let Ok(chunk) = pcm_rx.try_recv() {
                    if encode_error.is_none() {
                        if let Err(err) = encoder.push_mono_f32(&chunk) {
                            encode_error = Some(err);
                        }
                    }
                }
                let result = if let Some(err) = encode_error {
                    Err(err)
                } else {
                    encoder
                        .finish()
                        .map(|(ogg_bytes, duration_ms, waveform)| DesktopVoiceClipDto {
                            audio_base64: BASE64_STANDARD.encode(&ogg_bytes),
                            mime_type: "audio/ogg".to_owned(),
                            filename: "voice-message.ogg".to_owned(),
                            duration_ms,
                            waveform,
                        })
                };
                let _ = reply_tx.send(result);
                return;
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
        }
    }
}

#[tauri::command]
pub async fn desktop_voice_record_start(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopVoiceRecorderState>,
    live_voice: State<'_, crate::desktop_live_voice::DesktopLiveVoiceState>,
) -> Result<DesktopVoiceRecordStartDto, String> {
    ensure_main_window(&window)?;
    if live_voice.is_session_active() {
        return Err("End Live Voice before recording a voice message.".to_owned());
    }

    #[cfg(target_os = "macos")]
    {
        let status = crate::desktop_media_permissions::request_macos_microphone_permission().await;
        if status == "denied" {
            return Err(
                "Microphone access is denied. Allow Synara in System Settings → Privacy & Security → Microphone."
                    .to_owned(),
            );
        }
    }

    // Cancel any previous recording cleanly before opening a new stream.
    let previous = {
        let mut guard = state.active.lock().unwrap_or_else(|p| p.into_inner());
        guard.take()
    };
    if let Some(prev) = previous {
        let _ = tokio::task::spawn_blocking(move || prev.cancel()).await;
    }

    let (control_tx, control_rx) = mpsc::channel::<ControlCmd>();
    let (ready_tx, ready_rx) = mpsc::channel::<Result<u32, String>>();

    let join_handle = thread::Builder::new()
        .name("synara-voice-recorder".to_owned())
        .spawn(move || run_recorder_worker(app, control_rx, ready_tx))
        .map_err(|e| format!("Could not start microphone recorder thread: {e}"))?;

    let ready = tokio::task::spawn_blocking(move || {
        ready_rx
            .recv_timeout(Duration::from_secs(5))
            .map_err(|_| "Timed out starting microphone capture.".to_owned())?
    })
    .await
    .map_err(|e| format!("Microphone startup task failed: {e}"))?;

    match ready {
        Ok(sample_rate) => {
            let mut guard = state.active.lock().unwrap_or_else(|p| p.into_inner());
            *guard = Some(ActiveRecordingSession {
                control_tx,
                join_handle: Some(join_handle),
            });
            Ok(DesktopVoiceRecordStartDto { sample_rate })
        }
        Err(err) => {
            let _ = tokio::task::spawn_blocking(move || {
                let _ = join_handle.join();
            })
            .await;
            Err(err)
        }
    }
}

#[tauri::command]
pub async fn desktop_voice_record_stop(
    window: WebviewWindow,
    state: State<'_, DesktopVoiceRecorderState>,
) -> Result<DesktopVoiceClipDto, String> {
    ensure_main_window(&window)?;

    let session = {
        let mut guard = state.active.lock().unwrap_or_else(|p| p.into_inner());
        guard.take()
    }
    .ok_or_else(|| "No active voice recording.".to_owned())?;

    tokio::task::spawn_blocking(move || {
        let (reply_tx, reply_rx) = mpsc::channel();
        let _ = session.control_tx.send(ControlCmd::Stop(reply_tx));
        let clip = reply_rx
            .recv_timeout(Duration::from_secs(10))
            .map_err(|_| "Timed out finalizing voice message.".to_owned())?;
        if let Some(handle) = session.join_handle {
            let _ = handle.join();
        }
        clip
    })
    .await
    .map_err(|e| format!("Voice recording finalization failed: {e}"))?
}

#[tauri::command]
pub async fn desktop_voice_record_cancel(
    window: WebviewWindow,
    state: State<'_, DesktopVoiceRecorderState>,
) -> Result<(), String> {
    ensure_main_window(&window)?;

    let session = {
        let mut guard = state.active.lock().unwrap_or_else(|p| p.into_inner());
        guard.take()
    };
    if let Some(session) = session {
        let _ = tokio::task::spawn_blocking(move || session.cancel()).await;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::f32::consts::PI;

    use super::{downmix_to_mono_f32, extract_waveform_peaks, OpusStreamEncoder};

    fn sine_wave(sample_rate: u32, freq_hz: f32, seconds: f32) -> Vec<f32> {
        let count = (sample_rate as f32 * seconds) as usize;
        (0..count)
            .map(|i| 0.5 * (2.0 * PI * freq_hz * (i as f32 / sample_rate as f32)).sin())
            .collect()
    }

    #[test]
    fn encodes_48khz_44100hz_and_16khz_pcm_to_canonical_ogg_opus() {
        for rate in [48_000u32, 44_100u32, 16_000u32] {
            let pcm = sine_wave(rate, 440.0, 1.0);
            let mut encoder = OpusStreamEncoder::new(rate).expect("encoder init");
            for chunk in pcm.chunks(257) {
                encoder.push_mono_f32(chunk).expect("push pcm");
            }
            let (ogg, duration_ms, waveform) = encoder.finish().expect("finish ogg/opus");
            assert!(
                synara_core::app::audio_container::is_ogg_container(&ogg),
                "expected OggS header for rate {rate}"
            );
            assert!(
                (950..=1050).contains(&duration_ms),
                "unexpected duration {duration_ms}ms for rate {rate}"
            );
            assert_eq!(waveform.len(), 64);
            assert!(waveform.iter().all(|&v| (0.0..=1.0).contains(&v)));
            assert!(waveform.iter().any(|&v| v > 0.5));

            // Round-trip through synara-core's Ogg -> CAF parser to prove valid
            // RFC 7845 pages, OpusHead, OpusTags, and RFC 6716 Opus packets.
            let caf = synara_core::app::audio_container::ogg_opus_to_caf(&ogg)
                .expect("generated Ogg/Opus must remux cleanly to CAF");
            assert!(synara_core::app::audio_container::is_caf_container(&caf));
        }
    }

    #[test]
    fn rejects_clips_shorter_than_minimum_duration() {
        let mut encoder = OpusStreamEncoder::new(48_000).expect("encoder init");
        encoder.push_mono_f32(&vec![0.1; 4_800]).expect("100ms");
        assert!(encoder.finish().is_err());
    }

    #[test]
    fn downmix_averages_stereo_and_computes_nonzero_level() {
        let stereo_i16: Vec<i16> = vec![16_384, -16_384, 16_384, 16_384];
        let (mono, level) = downmix_to_mono_f32(&stereo_i16, 2);
        assert_eq!(mono.len(), 2);
        assert!(mono[0].abs() < 1e-4);
        assert!((mono[1] - 0.5).abs() < 1e-3);
        assert!(level > 0.5);
    }

    #[test]
    fn extract_waveform_peaks_normalizes_and_bounds() {
        let peaks = extract_waveform_peaks(&[0.0, 0.2, 0.4, f32::NAN], 4);
        assert_eq!(peaks.len(), 4);
        assert!(peaks.iter().all(|&v| (0.0..=1.0).contains(&v)));
        assert!((peaks[2] - 0.85).abs() < 1e-3);
    }
}
