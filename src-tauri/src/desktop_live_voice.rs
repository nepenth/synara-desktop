//! Native desktop full-duplex Live Voice client for AmphionLive (`/ws/amphionlive`).
//!
//! Keeps both audio I/O (`cpal`) and the authenticated WebSocket transport
//! (`tokio-tungstenite` over `rustls`) inside native Rust so the production
//! WebView CSP stays completely unchanged (zero `ws:`/`wss:` relaxations).
//!
//! Security and audio invariants:
//! - Bearer tokens live write-only in the OS keyring under a dedicated service
//!   (`app.synara.desktop.live-voice`) and are never returned to the renderer.
//! - Zero PCM audio is written to disk and zero tool/summary payloads are logged.
//! - Default v1 audio mode uses Push-to-Talk plus a strict hard mic-mute while
//!   assistant audio is playing (plus a 250 ms acoustic tail guard) to prevent
//!   speakerphone echo / self-answer loops without external AEC dependencies.
//! - Matrix delegation is Matrix-native: `tool_call(name="delegate")` events are
//!   forwarded to the main window (`synara://live-voice-delegate`) so Synara
//!   dispatches them as regular E2EE Matrix messages in the active room.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, Sample, SampleFormat};
use futures_util::{SinkExt, StreamExt};
use regex::Regex;
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, State, WebviewWindow};
use tokio::sync::mpsc as tokio_mpsc;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use url::Url;
use zeroize::Zeroizing;

#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
use keyring::{Entry, Error as KeyringError};

const LIVE_VOICE_KEYRING_SERVICE: &str = "app.synara.desktop.live-voice";
const LIVE_VOICE_KEYRING_ACCOUNT: &str = "amphion-bearer-token";

const AMPHION_INPUT_SAMPLE_RATE: u32 = 16_000;
const AMPHION_OUTPUT_SAMPLE_RATE: u32 = 48_000;
const AMPHION_FRAME_MS: u64 = 80;
const AMPHION_INPUT_FRAME_SAMPLES: usize = 1_280; // 80 ms @ 16 kHz
const AMPHION_INPUT_FRAME_BYTES: usize = AMPHION_INPUT_FRAME_SAMPLES * 2;
const PLAYBACK_TAIL_GUARD_MS: u64 = 250;
const PLAYBACK_MAX_BUFFERED_SAMPLES: usize = 48_000 * 2; // 2.0 s @ 48 kHz
const SUMMARY_MAX_CHARS: usize = 2_000; // ~500 tokens
const LEVEL_EMIT_INTERVAL: Duration = Duration::from_millis(80);
const DEFAULT_VOICE_PRESET: &str = "serena";
const DEFAULT_SESSION_MODE: &str = "delegation";

pub const EVENT_LIVE_VOICE_STATE: &str = "synara://live-voice-state";
pub const EVENT_LIVE_VOICE_LEVEL: &str = "synara://live-voice-level";
pub const EVENT_LIVE_VOICE_DELEGATE: &str = "synara://live-voice-delegate";
pub const EVENT_LIVE_VOICE_TRANSCRIPT: &str = "synara://live-voice-transcript";

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceConfigureInput {
    pub endpoint_url: String,
    #[serde(default)]
    pub bearer_token: Option<String>,
    #[serde(default)]
    pub clear_token: bool,
    #[serde(default)]
    pub voice: Option<String>,
    #[serde(default)]
    pub mode: Option<String>,
    #[serde(default = "default_ptt_mode")]
    pub ptt_mode: bool,
    #[serde(default)]
    pub allow_insecure_lan_ws: bool,
}

fn default_ptt_mode() -> bool {
    true
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceStartInput {
    pub room_id: String,
    #[serde(default)]
    pub mode: Option<String>,
    #[serde(default)]
    pub voice: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceSummarizeInput {
    pub room_id: String,
    pub text: String,
    #[serde(default)]
    pub sender_name: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceStatusDto {
    pub configured: bool,
    pub has_token: bool,
    pub endpoint_url: String,
    pub voice: String,
    pub mode: String,
    pub ptt_mode: bool,
    pub allow_insecure_lan_ws: bool,
    pub state: String,
    pub ptt_active: bool,
    pub playback_active: bool,
    pub active_room_id: Option<String>,
    pub last_error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct LiveVoiceLevelPayload {
    level: f32,
    ptt_active: bool,
    playback_active: bool,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct LiveVoiceDelegatePayload {
    pub room_id: String,
    pub kind: String,
    pub text: String,
    pub call_id: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct LiveVoiceTranscriptPayload {
    room_id: String,
    delta: String,
    done: bool,
}

#[derive(Debug, Clone)]
struct LiveVoiceConfig {
    endpoint_url: String,
    voice: String,
    mode: String,
    ptt_mode: bool,
    allow_insecure_lan_ws: bool,
}

impl Default for LiveVoiceConfig {
    fn default() -> Self {
        Self {
            endpoint_url: String::new(),
            voice: DEFAULT_VOICE_PRESET.to_owned(),
            mode: DEFAULT_SESSION_MODE.to_owned(),
            ptt_mode: true,
            allow_insecure_lan_ws: false,
        }
    }
}

enum SessionCommand {
    InputText {
        role: String,
        text: String,
    },
    Stop,
}

struct ActiveLiveSession {
    room_id: String,
    cmd_tx: tokio_mpsc::UnboundedSender<SessionCommand>,
    stop_flag: Arc<AtomicBool>,
    ptt_active: Arc<AtomicBool>,
    playback_until_ms: Arc<AtomicU64>,
    ws_handle: Option<tauri::async_runtime::JoinHandle<()>>,
    audio_handles: Vec<thread::JoinHandle<()>>,
}

struct InnerState {
    config: LiveVoiceConfig,
    lifecycle: String,
    last_error: Option<String>,
    active: Option<ActiveLiveSession>,
    /// In-memory fallback when OS keyring is unavailable in headless tests.
    ephemeral_token: Option<Zeroizing<String>>,
}

pub struct DesktopLiveVoiceState {
    inner: Arc<Mutex<InnerState>>,
}

impl Default for DesktopLiveVoiceState {
    fn default() -> Self {
        Self::new()
    }
}

impl DesktopLiveVoiceState {
    pub fn new() -> Self {
        Self {
            inner: Arc::new(Mutex::new(InnerState {
                config: LiveVoiceConfig::default(),
                lifecycle: "idle".to_owned(),
                last_error: None,
                active: None,
                ephemeral_token: None,
            })),
        }
    }
}

fn ensure_main_window(window: &WebviewWindow) -> Result<(), String> {
    if window.label() != "main" {
        return Err("Live voice is only allowed in the main Synara window.".to_owned());
    }
    Ok(())
}

fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}

/// Validate the AmphionLive WebSocket endpoint URL.
///
/// Always accepts `wss://`. Accepts plaintext `ws://` only for loopback hosts
/// (`127.0.0.1`, `localhost`, `[::1]`) unless `allow_insecure_lan_ws` is
/// explicitly enabled for private LAN deployments.
pub(crate) fn validate_live_voice_endpoint(
    raw: &str,
    allow_insecure_lan_ws: bool,
) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    let parsed = Url::parse(trimmed).map_err(|_| "Enter a valid WebSocket URL.".to_owned())?;
    let scheme = parsed.scheme();
    if scheme != "wss" && scheme != "ws" {
        return Err("Live voice endpoint must use wss:// (or ws:// on loopback).".to_owned());
    }
    let host = parsed
        .host_str()
        .ok_or_else(|| "Live voice endpoint must include a host.".to_owned())?;
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(
            "Do not embed credentials in the WebSocket URL; use the bearer token field.".to_owned(),
        );
    }
    if scheme == "ws" && !is_loopback_host(host) && !allow_insecure_lan_ws {
        return Err(
            "Plaintext ws:// is restricted to localhost unless insecure LAN mode is enabled."
                .to_owned(),
        );
    }
    Ok(parsed.to_string())
}

fn is_loopback_host(host: &str) -> bool {
    matches!(host, "localhost" | "127.0.0.1" | "::1" | "[::1]")
}

pub(crate) fn normalize_session_mode(raw: Option<&str>) -> Result<String, String> {
    match raw.map(str::trim).filter(|s| !s.is_empty()) {
        None => Ok(DEFAULT_SESSION_MODE.to_owned()),
        Some("qa") => Ok("qa".to_owned()),
        Some("delegation") => Ok("delegation".to_owned()),
        Some(_) => Err("Unsupported live voice mode; expected 'delegation' or 'qa'.".to_owned()),
    }
}

pub(crate) fn normalize_voice_preset(raw: Option<&str>) -> String {
    match raw.map(str::trim).filter(|s| !s.is_empty()) {
        Some(v) if v.len() <= 64 && v.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-') => {
            v.to_owned()
        }
        _ => DEFAULT_VOICE_PRESET.to_owned(),
    }
}

/// Sanitize and cap a Matrix message body before sending it to the voice model
/// for a 1-2 sentence spoken summary.
///
/// Strips fenced code blocks, bare URLs, and common API tokens/secrets so
/// sensitive artifacts are never read aloud or sent unnecessarily, then caps
/// the excerpt to ~500 tokens (`SUMMARY_MAX_CHARS`).
pub(crate) fn sanitize_for_voice_summary(raw: &str, sender_name: Option<&str>) -> String {
    static CODE_FENCE_RE: OnceLock<Regex> = OnceLock::new();
    static URL_RE: OnceLock<Regex> = OnceLock::new();
    static SECRET_RE: OnceLock<Regex> = OnceLock::new();
    static WHITESPACE_RE: OnceLock<Regex> = OnceLock::new();

    let code_fence_re =
        CODE_FENCE_RE.get_or_init(|| Regex::new(r"(?s)```.*?```").expect("valid code fence regex"));
    let url_re = URL_RE.get_or_init(|| Regex::new(r"https?://\S+").expect("valid url regex"));
    let secret_re = SECRET_RE.get_or_init(|| {
        Regex::new(
            r"(?i)(?:bearer\s+[A-Za-z0-9._\-+/=]{12,}|(?:sk|pk|ghp|gho|ghu|xox[baprs]|glpat)-[A-Za-z0-9_\-]{12,}|AKIA[0-9A-Z]{16}|[A-Fa-f0-9]{40,})",
        )
        .expect("valid secret regex")
    });
    let whitespace_re =
        WHITESPACE_RE.get_or_init(|| Regex::new(r"\s+").expect("valid whitespace regex"));

    let no_code = code_fence_re.replace_all(raw, " [code block omitted] ");
    let no_urls = url_re.replace_all(&no_code, " [link] ");
    let no_secrets = secret_re.replace_all(&no_urls, "[redacted]");
    let cleaned = whitespace_re.replace_all(no_secrets.trim(), " ");

    let mut excerpt: String = cleaned.chars().take(SUMMARY_MAX_CHARS).collect();
    if cleaned.chars().count() > SUMMARY_MAX_CHARS {
        excerpt.push_str("...");
    }

    match sender_name.map(str::trim).filter(|s| !s.is_empty()) {
        Some(sender) => format!(
            "Summarize this message from {sender} for spoken playback in one or two short, clear sentences without reading code or raw punctuation: {excerpt}"
        ),
        None => format!(
            "Summarize this message for spoken playback in one or two short, clear sentences without reading code or raw punctuation: {excerpt}"
        ),
    }
}

/// Extract a Matrix-native delegation event from an AmphionLive server JSON frame.
pub(crate) fn parse_delegate_tool_call(
    room_id: &str,
    value: &serde_json::Value,
) -> Option<LiveVoiceDelegatePayload> {
    if value.get("type")?.as_str()? != "tool_call" {
        return None;
    }
    if value.get("name")?.as_str()? != "delegate" {
        return None;
    }
    let args = value.get("arguments")?.as_object()?;
    let text = args
        .get("text")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())?
        .to_owned();
    let kind = args
        .get("kind")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| matches!(*s, "task" | "interrupt" | "cancel"))
        .unwrap_or("task")
        .to_owned();
    let call_id = value
        .get("call_id")
        .or_else(|| value.get("id"))
        .and_then(|v| v.as_str())
        .map(ToOwned::to_owned);
    Some(LiveVoiceDelegatePayload {
        room_id: room_id.to_owned(),
        kind,
        text,
        call_id,
    })
}

/// Compute whether microphone uplink audio should be gated to silence under the
/// v1 anti-howl contract (Push-to-Talk + strict hard mic-mute during playback).
pub(crate) fn should_mute_mic_uplink(
    ptt_mode: bool,
    ptt_active: bool,
    now_ms: u64,
    playback_until_ms: u64,
) -> bool {
    if now_ms < playback_until_ms {
        return true;
    }
    ptt_mode && !ptt_active
}

/// Stateful linear mono PCM resampler (arbitrary rate -> target rate) producing
/// exact fixed-length PCM16 little-endian frames without allocations on hot paths.
pub(crate) struct MonoPcmResampler {
    input_rate: u32,
    output_rate: u32,
    phase: f64,
    prev: f32,
    has_prev: bool,
}

impl MonoPcmResampler {
    pub(crate) fn new(input_rate: u32, output_rate: u32) -> Self {
        Self {
            input_rate: input_rate.max(1),
            output_rate: output_rate.max(1),
            phase: 0.0,
            prev: 0.0,
            has_prev: false,
        }
    }

    pub(crate) fn push(&mut self, input: &[f32], out: &mut Vec<f32>) {
        if input.is_empty() {
            return;
        }
        if self.input_rate == self.output_rate {
            out.extend(input.iter().map(|&s| if s.is_finite() { s.clamp(-1.0, 1.0) } else { 0.0 }));
            return;
        }
        let step = f64::from(self.input_rate) / f64::from(self.output_rate);
        for &raw in input {
            let curr = if raw.is_finite() {
                raw.clamp(-1.0, 1.0)
            } else {
                0.0
            };
            if !self.has_prev {
                self.prev = curr;
                self.has_prev = true;
                continue;
            }
            while self.phase < 1.0 {
                let t = self.phase as f32;
                out.push(self.prev + (curr - self.prev) * t);
                self.phase += step;
            }
            self.phase -= 1.0;
            self.prev = curr;
        }
    }
}

fn f32_to_pcm16_le(samples: &[f32]) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(samples.len() * 2);
    for &s in samples {
        let clamped = s.clamp(-1.0, 1.0);
        let v = (clamped * 32767.0).round() as i16;
        bytes.extend_from_slice(&v.to_le_bytes());
    }
    bytes
}

fn pcm16_le_to_f32(bytes: &[u8]) -> Vec<f32> {
    let mut out = Vec::with_capacity(bytes.len() / 2);
    for pair in bytes.chunks_exact(2) {
        let sample = i16::from_le_bytes([pair[0], pair[1]]);
        out.push(f32::from(sample) / 32768.0);
    }
    out
}

fn store_bearer_token(inner: &mut InnerState, token: &str) -> Result<(), String> {
    let trimmed = token.trim();
    if trimmed.is_empty() {
        return Ok(());
    }
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        if let Ok(entry) = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT) {
            if entry.set_password(trimmed).is_ok() {
                inner.ephemeral_token = None;
                return Ok(());
            }
        }
    }
    // Fallback to process-scoped zeroizing memory when no OS secret daemon exists.
    inner.ephemeral_token = Some(Zeroizing::new(trimmed.to_owned()));
    Ok(())
}

fn clear_bearer_token(inner: &mut InnerState) {
    inner.ephemeral_token = None;
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        if let Ok(entry) = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT) {
            let _ = entry.delete_credential();
        }
    }
}

fn load_bearer_token(inner: &InnerState) -> Option<Zeroizing<String>> {
    if let Some(tok) = &inner.ephemeral_token {
        return Some(tok.clone());
    }
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        if let Ok(entry) = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT) {
            match entry.get_password() {
                Ok(secret) if !secret.trim().is_empty() => return Some(Zeroizing::new(secret)),
                Ok(_) | Err(KeyringError::NoEntry) | Err(_) => {}
            }
        }
    }
    None
}

fn status_dto_from_inner(inner: &InnerState) -> DesktopLiveVoiceStatusDto {
    let has_token = load_bearer_token(inner).is_some();
    let (ptt_active, playback_active, active_room_id) = match &inner.active {
        Some(session) => (
            session.ptt_active.load(Ordering::Relaxed),
            now_epoch_ms() < session.playback_until_ms.load(Ordering::Relaxed),
            Some(session.room_id.clone()),
        ),
        None => (false, false, None),
    };
    DesktopLiveVoiceStatusDto {
        configured: !inner.config.endpoint_url.is_empty(),
        has_token,
        endpoint_url: inner.config.endpoint_url.clone(),
        voice: inner.config.voice.clone(),
        mode: inner.config.mode.clone(),
        ptt_mode: inner.config.ptt_mode,
        allow_insecure_lan_ws: inner.config.allow_insecure_lan_ws,
        state: inner.lifecycle.clone(),
        ptt_active,
        playback_active,
        active_room_id,
        last_error: inner.last_error.clone(),
    }
}

fn emit_status(app: &AppHandle, inner: &Arc<Mutex<InnerState>>) {
    let dto = {
        let guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        status_dto_from_inner(&guard)
    };
    let _ = app.emit_to("main", EVENT_LIVE_VOICE_STATE, dto);
}

fn build_ws_request(
    endpoint_url: &str,
    token: Option<&Zeroizing<String>>,
) -> Result<tokio_tungstenite::tungstenite::http::Request<()>, String> {
    let mut req = endpoint_url
        .into_client_request()
        .map_err(|e| format!("Invalid WebSocket request URL: {e}"))?;
    if let Some(tok) = token {
        let header_str = format!("Bearer {}", tok.as_str());
        let header_val = HeaderValue::from_str(&header_str)
            .map_err(|_| "Bearer token contains invalid HTTP header characters.".to_owned())?;
        req.headers_mut().insert("Authorization", header_val);
    }
    Ok(req)
}

fn spawn_capture_thread(
    app: AppHandle,
    stop_flag: Arc<AtomicBool>,
    ptt_mode: bool,
    ptt_active: Arc<AtomicBool>,
    playback_until_ms: Arc<AtomicU64>,
    uplink_tx: tokio_mpsc::Sender<Vec<u8>>,
) -> thread::JoinHandle<()> {
    thread::Builder::new()
        .name("synara-live-voice-capture".to_owned())
        .spawn(move || {
            let host = cpal::default_host();
            let Some(device) = host.default_input_device() else {
                // Fall back to silence clock so summary/text sessions still work without a mic.
                run_silence_clock(stop_flag, uplink_tx);
                return;
            };
            let Ok(supported) = device.default_input_config() else {
                run_silence_clock(stop_flag, uplink_tx);
                return;
            };
            let sample_rate = supported.sample_rate();
            let channels = usize::from(supported.channels().max(1));
            let sample_format = supported.sample_format();
            let config: cpal::StreamConfig = supported.into();

            let (pcm_tx, pcm_rx) = std::sync::mpsc::sync_channel::<Vec<f32>>(128);
            let peak_bits = Arc::new(AtomicU32::new(0));
            let peak_cb = Arc::clone(&peak_bits);

            let stream_res = match sample_format {
                SampleFormat::F32 => device.build_input_stream(
                    config,
                    move |data: &[f32], _| push_interleaved(data, channels, &pcm_tx, &peak_cb),
                    |_| {},
                    None,
                ),
                SampleFormat::I16 => device.build_input_stream(
                    config,
                    move |data: &[i16], _| push_interleaved(data, channels, &pcm_tx, &peak_cb),
                    |_| {},
                    None,
                ),
                SampleFormat::U16 => device.build_input_stream(
                    config,
                    move |data: &[u16], _| push_interleaved(data, channels, &pcm_tx, &peak_cb),
                    |_| {},
                    None,
                ),
                SampleFormat::I32 => device.build_input_stream(
                    config,
                    move |data: &[i32], _| push_interleaved(data, channels, &pcm_tx, &peak_cb),
                    |_| {},
                    None,
                ),
                _ => device.build_input_stream(
                    config,
                    move |data: &[f32], _| push_interleaved(data, channels, &pcm_tx, &peak_cb),
                    |_| {},
                    None,
                ),
            };

            let Ok(stream) = stream_res else {
                run_silence_clock(stop_flag, uplink_tx);
                return;
            };
            if stream.play().is_err() {
                run_silence_clock(stop_flag, uplink_tx);
                return;
            }

            let mut resampler = MonoPcmResampler::new(sample_rate, AMPHION_INPUT_SAMPLE_RATE);
            let mut accum: Vec<f32> = Vec::with_capacity(AMPHION_INPUT_FRAME_SAMPLES * 2);
            let mut last_level_emit = Instant::now();
            let silence_frame = vec![0u8; AMPHION_INPUT_FRAME_BYTES];

            while !stop_flag.load(Ordering::Relaxed) {
                match pcm_rx.recv_timeout(Duration::from_millis(25)) {
                    Ok(chunk) => {
                        resampler.push(&chunk, &mut accum);
                        while accum.len() >= AMPHION_INPUT_FRAME_SAMPLES {
                            let frame_samples: Vec<f32> =
                                accum.drain(..AMPHION_INPUT_FRAME_SAMPLES).collect();
                            let now_ms = now_epoch_ms();
                            let pb_until = playback_until_ms.load(Ordering::Relaxed);
                            let ptt = ptt_active.load(Ordering::Relaxed);
                            let bytes = if should_mute_mic_uplink(ptt_mode, ptt, now_ms, pb_until) {
                                silence_frame.clone()
                            } else {
                                f32_to_pcm16_le(&frame_samples)
                            };
                            let _ = uplink_tx.try_send(bytes);
                        }
                    }
                    Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {}
                    Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break,
                }

                if last_level_emit.elapsed() >= LEVEL_EMIT_INTERVAL {
                    let level = f32::from_bits(peak_bits.swap(0, Ordering::Relaxed));
                    let ptt = ptt_active.load(Ordering::Relaxed);
                    let pb = now_epoch_ms() < playback_until_ms.load(Ordering::Relaxed);
                    let _ = app.emit_to(
                        "main",
                        EVENT_LIVE_VOICE_LEVEL,
                        LiveVoiceLevelPayload {
                            level: if pb || (ptt_mode && !ptt) { 0.0 } else { level },
                            ptt_active: ptt,
                            playback_active: pb,
                        },
                    );
                    last_level_emit = Instant::now();
                }
            }
            drop(stream);
        })
        .expect("spawn live voice capture thread")
}

fn push_interleaved<T: Sample>(
    data: &[T],
    channels: usize,
    tx: &std::sync::mpsc::SyncSender<Vec<f32>>,
    peak_bits: &Arc<AtomicU32>,
) where
    f32: FromSample<T>,
{
    let mut mono = Vec::with_capacity(data.len() / channels.max(1));
    let mut peak = 0.0f32;
    for frame in data.chunks(channels.max(1)) {
        let mut sum = 0.0f32;
        for &s in frame {
            sum += f32::from_sample_(s);
        }
        let v = (sum / frame.len().max(1) as f32).clamp(-1.0, 1.0);
        peak = peak.max(v.abs());
        mono.push(v);
    }
    let prev = f32::from_bits(peak_bits.load(Ordering::Relaxed));
    if peak > prev {
        peak_bits.store(peak.to_bits(), Ordering::Relaxed);
    }
    let _ = tx.try_send(mono);
}

fn run_silence_clock(stop_flag: Arc<AtomicBool>, uplink_tx: tokio_mpsc::Sender<Vec<u8>>) {
    let silence = vec![0u8; AMPHION_INPUT_FRAME_BYTES];
    while !stop_flag.load(Ordering::Relaxed) {
        let _ = uplink_tx.try_send(silence.clone());
        thread::sleep(Duration::from_millis(AMPHION_FRAME_MS));
    }
}

fn spawn_playback_thread(
    stop_flag: Arc<AtomicBool>,
    playback_until_ms: Arc<AtomicU64>,
    downlink_rx: std::sync::mpsc::Receiver<Vec<u8>>,
) -> thread::JoinHandle<()> {
    thread::Builder::new()
        .name("synara-live-voice-playback".to_owned())
        .spawn(move || {
            let host = cpal::default_host();
            let Some(device) = host.default_output_device() else {
                while !stop_flag.load(Ordering::Relaxed) {
                    if downlink_rx.recv_timeout(Duration::from_millis(50)).is_err() {
                        continue;
                    }
                }
                return;
            };
            let Ok(supported) = device.default_output_config() else {
                return;
            };
            let out_rate = supported.sample_rate();
            let out_channels = usize::from(supported.channels().max(1));
            let out_format = supported.sample_format();
            let config: cpal::StreamConfig = supported.into();

            let ring = Arc::new(Mutex::new(VecDeque::<f32>::with_capacity(
                PLAYBACK_MAX_BUFFERED_SAMPLES,
            )));
            let ring_cb = Arc::clone(&ring);

            let stream_res = match out_format {
                SampleFormat::F32 => device.build_output_stream(
                    config,
                    move |data: &mut [f32], _| pop_output_samples(data, out_channels, &ring_cb),
                    |_| {},
                    None,
                ),
                SampleFormat::I16 => device.build_output_stream(
                    config,
                    move |data: &mut [i16], _| pop_output_samples(data, out_channels, &ring_cb),
                    |_| {},
                    None,
                ),
                _ => device.build_output_stream(
                    config,
                    move |data: &mut [f32], _| pop_output_samples(data, out_channels, &ring_cb),
                    |_| {},
                    None,
                ),
            };
            let Ok(stream) = stream_res else {
                return;
            };
            if stream.play().is_err() {
                return;
            }

            let mut resampler = MonoPcmResampler::new(AMPHION_OUTPUT_SAMPLE_RATE, out_rate);
            let mut scratch = Vec::with_capacity(8192);
            while !stop_flag.load(Ordering::Relaxed) {
                match downlink_rx.recv_timeout(Duration::from_millis(40)) {
                    Ok(pcm_bytes) => {
                        if pcm_bytes.is_empty() {
                            continue;
                        }
                        let mono_48k = pcm16_le_to_f32(&pcm_bytes);
                        let duration_ms =
                            ((mono_48k.len() as u64) * 1_000) / u64::from(AMPHION_OUTPUT_SAMPLE_RATE);
                        let guard_until = now_epoch_ms()
                            .saturating_add(duration_ms)
                            .saturating_add(PLAYBACK_TAIL_GUARD_MS);
                        playback_until_ms.fetch_max(guard_until, Ordering::Relaxed);

                        scratch.clear();
                        resampler.push(&mono_48k, &mut scratch);
                        let mut guard = ring.lock().unwrap_or_else(|p| p.into_inner());
                        for &s in &scratch {
                            if guard.len() >= PLAYBACK_MAX_BUFFERED_SAMPLES {
                                guard.pop_front();
                            }
                            guard.push_back(s);
                        }
                    }
                    Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {}
                    Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break,
                }
            }
            drop(stream);
        })
        .expect("spawn live voice playback thread")
}

fn pop_output_samples<T: Sample + FromSample<f32>>(
    data: &mut [T],
    channels: usize,
    ring: &Arc<Mutex<VecDeque<f32>>>,
) {
    let Ok(mut guard) = ring.try_lock() else {
        for slot in data.iter_mut() {
            *slot = T::from_sample_(0.0f32);
        }
        return;
    };
    for frame in data.chunks_mut(channels.max(1)) {
        let sample = guard.pop_front().unwrap_or(0.0f32);
        let converted = T::from_sample_(sample);
        for slot in frame.iter_mut() {
            *slot = converted;
        }
    }
}

async fn teardown_active_session(inner: &Arc<Mutex<InnerState>>) {
    let active = {
        let mut guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.lifecycle = "idle".to_owned();
        guard.active.take()
    };
    if let Some(mut session) = active {
        session.stop_flag.store(true, Ordering::Relaxed);
        let _ = session.cmd_tx.send(SessionCommand::Stop);
        if let Some(ws_handle) = session.ws_handle.take() {
            let _ = tokio::time::timeout(Duration::from_secs(2), ws_handle).await;
        }
        let handles = session.audio_handles;
        let _ = tokio::task::spawn_blocking(move || {
            for handle in handles {
                let _ = handle.join();
            }
        })
        .await;
    }
}

#[tauri::command]
pub async fn desktop_live_voice_configure(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    input: DesktopLiveVoiceConfigureInput,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    let validated_url =
        validate_live_voice_endpoint(&input.endpoint_url, input.allow_insecure_lan_ws)?;
    let mode = normalize_session_mode(input.mode.as_deref())?;
    let voice = normalize_voice_preset(input.voice.as_deref());

    let dto = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.config = LiveVoiceConfig {
            endpoint_url: validated_url,
            voice,
            mode,
            ptt_mode: input.ptt_mode,
            allow_insecure_lan_ws: input.allow_insecure_lan_ws,
        };
        if input.clear_token {
            clear_bearer_token(&mut guard);
        } else if let Some(tok) = input.bearer_token.as_deref() {
            store_bearer_token(&mut guard, tok)?;
        }
        guard.last_error = None;
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_status(
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
    Ok(status_dto_from_inner(&guard))
}

#[tauri::command]
pub async fn desktop_live_voice_start(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    input: DesktopLiveVoiceStartInput,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;

    #[cfg(target_os = "macos")]
    {
        let perm = crate::desktop_media_permissions::request_macos_microphone_permission().await;
        if perm == "denied" {
            return Err(
                "Microphone access is denied. Allow Synara in System Settings -> Privacy & Security -> Microphone."
                    .to_owned(),
            );
        }
    }

    let room_id = input.room_id.trim().to_owned();
    if room_id.is_empty() {
        return Err("A room ID is required to start live voice.".to_owned());
    }

    teardown_active_session(&state.inner).await;

    let (endpoint_url, voice, mode, ptt_mode, token) = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        if guard.config.endpoint_url.is_empty() {
            return Err(
                "Live voice endpoint is not configured. Configure it in Settings -> Advanced."
                    .to_owned(),
            );
        }
        let resolved_mode = match input.mode.as_deref() {
            Some(m) => normalize_session_mode(Some(m))?,
            None => guard.config.mode.clone(),
        };
        let resolved_voice = match input.voice.as_deref() {
            Some(v) => normalize_voice_preset(Some(v)),
            None => guard.config.voice.clone(),
        };
        guard.lifecycle = "connecting".to_owned();
        guard.last_error = None;
        (
            guard.config.endpoint_url.clone(),
            resolved_voice,
            resolved_mode,
            guard.config.ptt_mode,
            load_bearer_token(&guard),
        )
    };
    emit_status(&app, &state.inner);

    let ws_req = build_ws_request(&endpoint_url, token.as_ref())?;
    let (mut ws_stream, _) = tokio::time::timeout(
        Duration::from_secs(15),
        tokio_tungstenite::connect_async(ws_req),
    )
    .await
    .map_err(|_| "Timed out connecting to live voice endpoint.".to_owned())?
    .map_err(|e| format!("Could not connect to live voice endpoint: {e}"))?;

    let start_frame = serde_json::json!({
        "type": "session.start",
        "mode": mode,
        "voice": voice,
        "input_sample_rate": AMPHION_INPUT_SAMPLE_RATE,
        "output_sample_rate": AMPHION_OUTPUT_SAMPLE_RATE,
    });
    ws_stream
        .send(WsMessage::Text(start_frame.to_string().into()))
        .await
        .map_err(|e| format!("Failed sending session.start: {e}"))?;

    // Wait for `session.ready` before opening hardware audio streams.
    let ready_msg = tokio::time::timeout(Duration::from_secs(15), ws_stream.next())
        .await
        .map_err(|_| "Timed out waiting for session.ready.".to_owned())?
        .ok_or_else(|| "Live voice server closed before session.ready.".to_owned())?
        .map_err(|e| format!("Live voice handshake failed: {e}"))?;

    if let WsMessage::Text(raw_ready) = ready_msg {
        if let Ok(parsed) = serde_json::from_str::<serde_json::Value>(&raw_ready) {
            if parsed.get("type").and_then(|v| v.as_str()) == Some("error") {
                let msg = parsed
                    .get("message")
                    .and_then(|v| v.as_str())
                    .unwrap_or("Live voice server rejected session.");
                let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
                guard.lifecycle = "error".to_owned();
                guard.last_error = Some(msg.to_owned());
                drop(guard);
                emit_status(&app, &state.inner);
                return Err(msg.to_owned());
            }
        }
    }

    let stop_flag = Arc::new(AtomicBool::new(false));
    let ptt_active = Arc::new(AtomicBool::new(false));
    let playback_until_ms = Arc::new(AtomicU64::new(0));
    let (cmd_tx, mut cmd_rx) = tokio_mpsc::unbounded_channel::<SessionCommand>();
    let (uplink_tx, mut uplink_rx) = tokio_mpsc::channel::<Vec<u8>>(32);
    let (downlink_tx, downlink_rx) = std::sync::mpsc::sync_channel::<Vec<u8>>(64);

    let capture_handle = spawn_capture_thread(
        app.clone(),
        Arc::clone(&stop_flag),
        ptt_mode,
        Arc::clone(&ptt_active),
        Arc::clone(&playback_until_ms),
        uplink_tx,
    );
    let playback_handle = spawn_playback_thread(
        Arc::clone(&stop_flag),
        Arc::clone(&playback_until_ms),
        downlink_rx,
    );

    let inner_task = Arc::clone(&state.inner);
    let app_task = app.clone();
    let room_id_task = room_id.clone();
    let stop_task = Arc::clone(&stop_flag);

    let ws_handle = tauri::async_runtime::spawn(async move {
        let (mut ws_sink, mut ws_rx) = ws_stream.split();
        let mut session_err: Option<String> = None;

        loop {
            tokio::select! {
                cmd = cmd_rx.recv() => {
                    match cmd {
                        Some(SessionCommand::InputText { role, text }) => {
                            let payload = serde_json::json!({
                                "type": "input.text",
                                "role": role,
                                "text": text,
                            });
                            if ws_sink.send(WsMessage::Text(payload.to_string().into())).await.is_err() {
                                break;
                            }
                        }
                        Some(SessionCommand::Stop) | None => {
                            let _ = ws_sink
                                .send(WsMessage::Text(r#"{"type":"session.end"}"#.into()))
                                .await;
                            let _ = ws_sink.close().await;
                            break;
                        }
                    }
                }
                maybe_pcm = uplink_rx.recv() => {
                    match maybe_pcm {
                        Some(frame) => {
                            if ws_sink.send(WsMessage::Binary(frame.into())).await.is_err() {
                                break;
                            }
                        }
                        None => break,
                    }
                }
                incoming = ws_rx.next() => {
                    match incoming {
                        Some(Ok(WsMessage::Binary(audio))) => {
                            let _ = downlink_tx.try_send(audio.to_vec());
                        }
                        Some(Ok(WsMessage::Text(raw))) => {
                            if let Ok(parsed) = serde_json::from_str::<serde_json::Value>(&raw) {
                                if let Some(delegate) = parse_delegate_tool_call(&room_id_task, &parsed) {
                                    let _ = app_task.emit_to("main", EVENT_LIVE_VOICE_DELEGATE, delegate);
                                } else {
                                    match parsed.get("type").and_then(|v| v.as_str()) {
                                        Some("reply.text") => {
                                            let delta = parsed
                                                .get("delta")
                                                .or_else(|| parsed.get("text"))
                                                .and_then(|v| v.as_str())
                                                .unwrap_or_default()
                                                .to_owned();
                                            if !delta.is_empty() {
                                                let _ = app_task.emit_to(
                                                    "main",
                                                    EVENT_LIVE_VOICE_TRANSCRIPT,
                                                    LiveVoiceTranscriptPayload {
                                                        room_id: room_id_task.clone(),
                                                        delta,
                                                        done: false,
                                                    },
                                                );
                                            }
                                        }
                                        Some("reply.done") => {
                                            let _ = app_task.emit_to(
                                                "main",
                                                EVENT_LIVE_VOICE_TRANSCRIPT,
                                                LiveVoiceTranscriptPayload {
                                                    room_id: room_id_task.clone(),
                                                    delta: String::new(),
                                                    done: true,
                                                },
                                            );
                                        }
                                        Some("error") => {
                                            session_err = Some(
                                                parsed
                                                    .get("message")
                                                    .and_then(|v| v.as_str())
                                                    .unwrap_or("Live voice session error.")
                                                    .to_owned(),
                                            );
                                            break;
                                        }
                                        _ => {}
                                    }
                                }
                            }
                        }
                        Some(Ok(WsMessage::Close(_))) | None => break,
                        Some(Err(err)) => {
                            if !stop_task.load(Ordering::Relaxed) {
                                session_err = Some(format!("Live voice connection lost: {err}"));
                            }
                            break;
                        }
                        _ => {}
                    }
                }
            }
        }

        stop_task.store(true, Ordering::Relaxed);
        {
            let mut guard = inner_task.lock().unwrap_or_else(|p| p.into_inner());
            guard.active = None;
            if let Some(err) = session_err {
                guard.lifecycle = "error".to_owned();
                guard.last_error = Some(err);
            } else {
                guard.lifecycle = "idle".to_owned();
            }
        }
        emit_status(&app_task, &inner_task);
    });

    let dto = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.lifecycle = "live".to_owned();
        guard.last_error = None;
        guard.active = Some(ActiveLiveSession {
            room_id,
            cmd_tx,
            stop_flag,
            ptt_active,
            playback_until_ms,
            ws_handle: Some(ws_handle),
            audio_handles: vec![capture_handle, playback_handle],
        });
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_stop(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    teardown_active_session(&state.inner).await;
    let dto = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_set_ptt(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    active: bool,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    let dto = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(session) = &guard.active {
            session.ptt_active.store(active, Ordering::Relaxed);
        }
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_summarize_text(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    input: DesktopLiveVoiceSummarizeInput,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    if input.text.trim().is_empty() {
        return Err("Cannot summarize an empty message.".to_owned());
    }
    let sanitized = sanitize_for_voice_summary(&input.text, input.sender_name.as_deref());

    let existing_tx = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.active.as_ref().map(|s| s.cmd_tx.clone())
    };
    if let Some(tx) = existing_tx {
        tx.send(SessionCommand::InputText {
            role: "user".to_owned(),
            text: sanitized,
        })
        .map_err(|_| "Active live voice session is no longer accepting input.".to_owned())?;
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        return Ok(status_dto_from_inner(&guard));
    }

    // No live call active: open a clean session in the current room and inject the summary prompt.
    let dto = desktop_live_voice_start(
        app,
        window,
        state.clone(),
        DesktopLiveVoiceStartInput {
            room_id: input.room_id,
            mode: Some("qa".to_owned()),
            voice: None,
        },
    )
    .await?;

    let tx = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.active.as_ref().map(|s| s.cmd_tx.clone())
    };
    if let Some(tx) = tx {
        let _ = tx.send(SessionCommand::InputText {
            role: "user".to_owned(),
            text: sanitized,
        });
    }
    Ok(dto)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn endpoint_validation_enforces_wss_and_loopback_policy() {
        assert_eq!(
            validate_live_voice_endpoint("wss://voice.example.com/ws/amphionlive", false).unwrap(),
            "wss://voice.example.com/ws/amphionlive"
        );
        assert_eq!(
            validate_live_voice_endpoint("ws://127.0.0.1:8765/ws/amphionlive", false).unwrap(),
            "ws://127.0.0.1:8765/ws/amphionlive"
        );
        assert!(validate_live_voice_endpoint("ws://voice.example.com:8765/ws/amphionlive", false)
            .is_err());
        assert!(validate_live_voice_endpoint("ws://192.0.2.10:8765/ws/amphionlive", true).is_ok());
        assert!(
            validate_live_voice_endpoint("wss://user:pass@voice.example.com/ws/amphionlive", false)
                .is_err()
        );
        assert!(validate_live_voice_endpoint("https://voice.example.com/ws", false).is_err());
    }

    #[test]
    fn voice_summary_sanitizer_strips_code_urls_secrets_and_caps_length() {
        let raw = "Deploy succeeded! Check https://internal.example.com/run/42\n\
                   ```bash\nexport TOKEN=sk-1234567890abcdef1234\n```\n\
                   Auth header Bearer abcdef1234567890xyz and key AKIAIOSFODNN7EXAMPLE.";
        let out = sanitize_for_voice_summary(raw, Some("Agent"));
        assert!(out.contains("from Agent"));
        assert!(out.contains("[code block omitted]"));
        assert!(out.contains("[link]"));
        assert!(out.contains("[redacted]"));
        assert!(!out.contains("sk-1234567890"));
        assert!(!out.contains("AKIAIOSFODNN7EXAMPLE"));
        assert!(!out.contains("https://internal.example.com"));

        let huge = "word ".repeat(1_200);
        let capped = sanitize_for_voice_summary(&huge, None);
        assert!(capped.len() < SUMMARY_MAX_CHARS + 220);
        assert!(capped.ends_with("..."));
    }

    #[test]
    fn anti_howl_gate_mutes_during_playback_and_when_ptt_released() {
        // Hard mic-mute whenever playback + tail guard is active, even if PTT is held.
        assert!(should_mute_mic_uplink(true, true, 1_000, 1_250));
        assert!(should_mute_mic_uplink(false, true, 1_000, 1_250));
        // PTT mode mutes when button is not held.
        assert!(should_mute_mic_uplink(true, false, 2_000, 1_250));
        assert!(!should_mute_mic_uplink(true, true, 2_000, 1_250));
        // Open-mic mode unmutes once playback guard expires.
        assert!(!should_mute_mic_uplink(false, false, 2_000, 1_250));
    }

    #[test]
    fn parses_amphionlive_delegate_tool_call_events() {
        let frame = serde_json::json!({
            "type": "tool_call",
            "id": "call_01",
            "name": "delegate",
            "arguments": {
                "kind": "task",
                "text": "Check disk usage across the cluster"
            }
        });
        let parsed = parse_delegate_tool_call("!room:example.org", &frame).unwrap();
        assert_eq!(
            parsed,
            LiveVoiceDelegatePayload {
                room_id: "!room:example.org".to_owned(),
                kind: "task".to_owned(),
                text: "Check disk usage across the cluster".to_owned(),
                call_id: Some("call_01".to_owned()),
            }
        );

        let non_delegate = serde_json::json!({
            "type": "tool_call",
            "name": "memory",
            "arguments": { "op": "add", "text": "Likes concise answers" }
        });
        assert!(parse_delegate_tool_call("!room:example.org", &non_delegate).is_none());
    }

    #[test]
    fn mono_resampler_preserves_expected_ratio_and_pcm16_roundtrip() {
        let mut r = MonoPcmResampler::new(48_000, 16_000);
        let input = vec![0.5f32; 4_800]; // 100 ms @ 48 kHz
        let mut out = Vec::new();
        r.push(&input, &mut out);
        assert!((out.len() as isize - 1_600).abs() <= 2);
        let bytes = f32_to_pcm16_le(&out);
        let back = pcm16_le_to_f32(&bytes);
        assert_eq!(back.len(), out.len());
        assert!((back[10] - 0.5).abs() < 0.002);
    }
}
