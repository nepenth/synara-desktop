//! Native desktop full-duplex Live Voice client for AmphionLive (`/ws/amphionlive`).
//!
//! Keeps both audio I/O (`cpal`) and the authenticated WebSocket transport
//! (`tokio-tungstenite` over `rustls` with OS native trust roots) inside native
//! Rust so the production WebView CSP stays completely unchanged (zero `ws:`/`wss:`
//! relaxations).
//!
//! All protocol encoding/decoding, URL validation (`wss://` + loopback `ws://` only),
//! voice presets, 80 ms silence-clock framing, Voice Summary sanitization, and
//! slash/bang delegation safety guards are delegated to the shared
//! `synara_core::app::live_voice` module so Desktop and iOS stay in lockstep.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, Sample, SampleFormat};
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use synara_core::app::live_voice::{
    build_voice_summary_prompt, compute_playback_mute_until_ms, decode_server_event,
    encode_input_tool_result, encode_input_user_text, encode_session_end, encode_session_start,
    evaluate_delegate_tool_call, format_agent_approval_tool_input, format_agent_reply_tool_input,
    normalize_live_voice_preset, should_close_summary_after_drain, should_emit_uplink_backstop,
    should_flush_playback_on_yield, should_transmit_live_voice_mic, validate_live_voice_endpoint,
    LiveVoiceDelegateDecision, LiveVoiceDelegateDeduplicator, LiveVoiceDelegateKind, LiveVoiceMode,
    LiveVoiceServerEvent, LiveVoiceToolInputKind, LiveVoiceUplinkFramer, AMPHION_FRAME_MS,
    AMPHION_INPUT_FRAME_BYTES, AMPHION_INPUT_FRAME_SAMPLES, AMPHION_INPUT_SAMPLE_RATE,
    AMPHION_OUTPUT_SAMPLE_RATE, DEFAULT_LIVE_VOICE_PRESET, PLAYBACK_MAX_BUFFERED_SAMPLES,
    PLAYBACK_MAX_BUFFERED_SECONDS, PLAYBACK_PREBUFFER_MAX_WAIT_MS, PLAYBACK_PREBUFFER_MS,
    PLAYBACK_TAIL_GUARD_MS, SUMMARY_DRAIN_TIMEOUT_MS,
};
use synara_core::app::live_voice_token::{
    validate_bearer_token, LiveVoiceTokenPullOutcome, LiveVoiceTokenSyncState,
};
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};
use tokio::sync::{mpsc as tokio_mpsc, Mutex as TokioMutex};
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use zeroize::Zeroizing;

#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
use keyring::{Entry, Error as KeyringError};

const LIVE_VOICE_KEYRING_SERVICE: &str = "app.synara.desktop.live-voice";
const LIVE_VOICE_KEYRING_ACCOUNT: &str = "amphion-bearer-token";
const LEVEL_EMIT_INTERVAL: Duration = Duration::from_millis(80);
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(15);
const TEARDOWN_TIMEOUT: Duration = Duration::from_millis(1_500);
const DOWNLINK_CHANNEL_CAPACITY: usize = 512;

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
    #[serde(default = "default_ptt_mode")]
    pub ptt_mode: bool,
    #[serde(default)]
    pub auto_speak_agent_replies: bool,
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

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceToolUpdateInput {
    pub room_id: String,
    /// `"reply"` or `"approval"`
    pub kind: String,
    pub text: String,
    #[serde(default)]
    pub sender_name: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceStatusDto {
    pub configured: bool,
    pub has_token: bool,
    /// `"none"` | `"local_only"` | `"synced"` — never reveals raw token material.
    pub token_sync_state: String,
    pub endpoint_url: String,
    pub voice: String,
    pub mode: String,
    pub ptt_mode: bool,
    pub auto_speak_agent_replies: bool,
    pub state: String,
    pub ptt_active: bool,
    pub muted: bool,
    pub playback_active: bool,
    pub active_room_id: Option<String>,
    pub active_mode: Option<String>,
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
    /// `"task"` | `"interrupt"` | `"cancel"`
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
    #[serde(skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    final_text: Option<String>,
}

#[derive(Debug, Clone)]
struct LiveVoiceConfig {
    endpoint_url: String,
    voice: String,
    ptt_mode: bool,
    auto_speak_agent_replies: bool,
}

impl Default for LiveVoiceConfig {
    fn default() -> Self {
        Self {
            endpoint_url: String::new(),
            voice: DEFAULT_LIVE_VOICE_PRESET.to_owned(),
            ptt_mode: true,
            auto_speak_agent_replies: false,
        }
    }
}

enum SessionCommand {
    RawText(String),
    Fail(String),
    Stop,
}

struct ActiveLiveSession {
    session_gen: u64,
    room_id: String,
    mode: LiveVoiceMode,
    session_start: Instant,
    cmd_tx: tokio_mpsc::UnboundedSender<SessionCommand>,
    stop_flag: Arc<AtomicBool>,
    ptt_mode: Arc<AtomicBool>,
    ptt_active: Arc<AtomicBool>,
    muted: Arc<AtomicBool>,
    playback_until_mono_ms: Arc<AtomicU64>,
    playback_buffered_samples: Arc<AtomicUsize>,
    ws_handle: Option<tokio::task::JoinHandle<()>>,
    audio_handles: Vec<thread::JoinHandle<()>>,
}

struct InnerState {
    config: LiveVoiceConfig,
    lifecycle: String,
    last_error: Option<String>,
    active: Option<ActiveLiveSession>,
    /// Cached token presence so `emit_status` never hits OS Keychain IPC under the Mutex.
    has_token_cached: Option<bool>,
    token_sync_state: LiveVoiceTokenSyncState,
    #[cfg(test)]
    ephemeral_token: Option<Zeroizing<String>>,
}

pub struct DesktopLiveVoiceState {
    inner: Arc<Mutex<InnerState>>,
    /// Serializes `start`, `stop`, `summarize_text`, and exit/logout teardown so
    /// concurrent calls can never race on `max_sessions=1`.
    lifecycle_lock: Arc<TokioMutex<()>>,
    /// Serializes OS keyring + Matrix E2EE token sync writes so concurrent wakeups
    /// never interleave stale reads/writes.
    token_sync_lock: Arc<TokioMutex<()>>,
    next_session_gen: Arc<AtomicU64>,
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
                has_token_cached: None,
                token_sync_state: LiveVoiceTokenSyncState::None,
                #[cfg(test)]
                ephemeral_token: None,
            })),
            lifecycle_lock: Arc::new(TokioMutex::new(())),
            token_sync_lock: Arc::new(TokioMutex::new(())),
            next_session_gen: Arc::new(AtomicU64::new(1)),
        }
    }

    /// True while a Live Voice session is connecting or live. Checked by
    /// `desktop_voice_recorder` so both modalities never open the mic at once.
    pub fn is_session_active(&self) -> bool {
        let guard = self.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.active.is_some() || guard.lifecycle == "connecting"
    }

    /// Bounded teardown invoked on app quit (`RunEvent::ExitRequested`) so
    /// `amphion-edge`'s `max_sessions=1` slot is released cleanly via `session.end`.
    pub async fn teardown_for_exit(&self) {
        let _lifecycle = self.lifecycle_lock.lock().await;
        teardown_active_session(&self.inner).await;
    }

    /// Clean teardown on Matrix sign-out. On confirmed local wipe, also clears
    /// the device-local bearer token from the OS keyring.
    pub async fn teardown_for_logout(&self, app: &AppHandle, clear_local_token: bool) {
        let _lifecycle = self.lifecycle_lock.lock().await;
        teardown_active_session(&self.inner).await;
        if clear_local_token {
            let _ = tokio::task::spawn_blocking(clear_keyring_token).await;
            let mut guard = self.inner.lock().unwrap_or_else(|p| p.into_inner());
            guard.config = LiveVoiceConfig::default();
            guard.has_token_cached = Some(false);
            guard.token_sync_state = LiveVoiceTokenSyncState::None;
            guard.last_error = None;
            #[cfg(test)]
            {
                guard.ephemeral_token = None;
            }
        }
        emit_status(app, &self.inner);
    }
}

fn ensure_main_window(window: &WebviewWindow) -> Result<(), String> {
    if window.label() != "main" {
        return Err("Live voice is only allowed in the main Synara window.".to_owned());
    }
    Ok(())
}

fn ensure_rustls_provider() {
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();
}

fn elapsed_mono_ms(start: Instant) -> u64 {
    start.elapsed().as_millis().min(u128::from(u64::MAX)) as u64
}

fn is_playback_active(session: &ActiveLiveSession) -> bool {
    let now = elapsed_mono_ms(session.session_start);
    now < session.playback_until_mono_ms.load(Ordering::Relaxed)
        || session.playback_buffered_samples.load(Ordering::Relaxed) > 0
}

// MARK: - Keyring Storage (Off-Mutex)

fn probe_keyring_has_token() -> bool {
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        if let Ok(entry) = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT) {
            return matches!(entry.get_password(), Ok(secret) if !secret.trim().is_empty());
        }
    }
    false
}

fn load_keyring_token() -> Option<Zeroizing<String>> {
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

fn save_keyring_token(token: &str) -> Result<(), String> {
    let trimmed = token.trim();
    if trimmed.is_empty() {
        return Ok(());
    }
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        let entry = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT)
            .map_err(|_| "Could not access OS keyring for Live Voice token.".to_owned())?;
        entry
            .set_password(trimmed)
            .map_err(|_| "Could not save Live Voice token to OS keyring.".to_owned())?;
        Ok(())
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux", target_os = "windows")))]
    {
        let _ = trimmed;
        Err("OS keyring is unavailable on this platform.".to_owned())
    }
}

fn clear_keyring_token() -> Result<(), String> {
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        if let Ok(entry) = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT) {
            match entry.delete_credential() {
                Ok(()) | Err(KeyringError::NoEntry) => return Ok(()),
                Err(_) => {
                    return Err("Could not clear Live Voice token from OS keyring.".to_owned());
                }
            }
        }
    }
    Ok(())
}

async fn ensure_has_token_cached(inner: &Arc<Mutex<InnerState>>) {
    let needs_probe = {
        let guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.has_token_cached.is_none()
    };
    if needs_probe {
        let present = tokio::task::spawn_blocking(probe_keyring_has_token)
            .await
            .unwrap_or(false);
        let mut guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        if guard.has_token_cached.is_none() {
            guard.has_token_cached = Some(present);
            if present && guard.token_sync_state == LiveVoiceTokenSyncState::None {
                guard.token_sync_state = LiveVoiceTokenSyncState::LocalOnly;
            }
        }
    }
}

fn status_dto_from_inner(inner: &InnerState) -> DesktopLiveVoiceStatusDto {
    let has_token = inner.has_token_cached.unwrap_or(false);
    let token_sync_state = if !has_token {
        LiveVoiceTokenSyncState::None
    } else if inner.token_sync_state == LiveVoiceTokenSyncState::None {
        LiveVoiceTokenSyncState::LocalOnly
    } else {
        inner.token_sync_state
    };
    let (ptt_active, muted, playback_active, active_room_id, active_mode) = match &inner.active {
        Some(session) => (
            session.ptt_active.load(Ordering::Relaxed),
            session.muted.load(Ordering::Relaxed),
            is_playback_active(session),
            Some(session.room_id.clone()),
            Some(session.mode.as_str().to_owned()),
        ),
        None => (false, false, false, None, None),
    };
    DesktopLiveVoiceStatusDto {
        configured: !inner.config.endpoint_url.is_empty(),
        has_token,
        token_sync_state: token_sync_state.as_str().to_owned(),
        endpoint_url: inner.config.endpoint_url.clone(),
        voice: inner.config.voice.clone(),
        mode: LiveVoiceMode::Delegation.as_str().to_owned(),
        ptt_mode: inner.config.ptt_mode,
        auto_speak_agent_replies: inner.config.auto_speak_agent_replies,
        state: inner.lifecycle.clone(),
        ptt_active,
        muted,
        playback_active,
        active_room_id,
        active_mode,
        last_error: inner.last_error.clone(),
    }
}

/// Native-only E2EE token sync between `synara-core` (`in.synara.live_voice.token`)
/// and the local OS keyring. Never returns token material to the WebView.
pub async fn sync_token_from_core(
    app: &AppHandle,
    core: &synara_core::Core,
    state: &DesktopLiveVoiceState,
) -> DesktopLiveVoiceStatusDto {
    let _token_guard = state.token_sync_lock.lock().await;
    ensure_has_token_cached(&state.inner).await;
    if let Ok(outcome) = core.live_voice_token_pull().await {
        match outcome {
            LiveVoiceTokenPullOutcome::Token { token, .. } => {
                let save_ok =
                    tokio::task::spawn_blocking(move || save_keyring_token(token.as_str()))
                        .await
                        .ok()
                        .and_then(Result::ok)
                        .is_some();
                if save_ok {
                    let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
                    guard.has_token_cached = Some(true);
                    guard.token_sync_state = LiveVoiceTokenSyncState::Synced;
                }
            }
            LiveVoiceTokenPullOutcome::Cleared { .. } => {
                let clear_ok = tokio::task::spawn_blocking(clear_keyring_token)
                    .await
                    .ok()
                    .and_then(Result::ok)
                    .is_some();
                if clear_ok {
                    let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
                    guard.has_token_cached = Some(false);
                    guard.token_sync_state = LiveVoiceTokenSyncState::None;
                }
            }
            LiveVoiceTokenPullOutcome::RemoteEmpty => {
                // If this device holds a local fallback token and now has the E2EE sync key,
                // automatically upgrade it to Synced.
                let local = tokio::task::spawn_blocking(load_keyring_token)
                    .await
                    .ok()
                    .flatten();
                if let Some(tok) = local {
                    if let Ok(sync_state) = core.live_voice_token_save(Some(tok.as_str())).await {
                        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
                        guard.has_token_cached = Some(true);
                        guard.token_sync_state = sync_state;
                    }
                } else {
                    let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
                    guard.has_token_cached = Some(false);
                    guard.token_sync_state = LiveVoiceTokenSyncState::None;
                }
            }
            LiveVoiceTokenPullOutcome::Unchanged => {
                // Remote envelope is already applied or older than our latest write; keep local state.
            }
            LiveVoiceTokenPullOutcome::NeedsKey
            | LiveVoiceTokenPullOutcome::UnknownKey
            | LiveVoiceTokenPullOutcome::Invalid => {
                let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
                let present = guard.has_token_cached.unwrap_or(false);
                guard.token_sync_state = if present {
                    LiveVoiceTokenSyncState::LocalOnly
                } else {
                    LiveVoiceTokenSyncState::None
                };
            }
        }
    }
    let dto = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        status_dto_from_inner(&guard)
    };
    emit_status(app, &state.inner);
    dto
}

/// Fire-and-forget wakeup hook invoked by Matrix account-data / SSSS key-epoch updates.
pub fn trigger_token_sync(app: &AppHandle) {
    let app_handle = app.clone();
    tauri::async_runtime::spawn(async move {
        let Some(core) = app_handle.try_state::<Arc<synara_core::Core>>() else {
            return;
        };
        let Some(live_voice) = app_handle.try_state::<DesktopLiveVoiceState>() else {
            return;
        };
        let _ = sync_token_from_core(&app_handle, core.inner().as_ref(), live_voice.inner()).await;
    });
}

fn emit_status(app: &AppHandle, inner: &Arc<Mutex<InnerState>>) {
    let dto = {
        let guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        status_dto_from_inner(&guard)
    };
    let _ = app.emit_to("main", EVENT_LIVE_VOICE_STATE, dto);
}

fn set_error_state(app: &AppHandle, inner: &Arc<Mutex<InnerState>>, message: String) {
    {
        let mut guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.lifecycle = "error".to_owned();
        guard.last_error = Some(message);
    }
    emit_status(app, inner);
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

// MARK: - Anti-Aliasing Low-Pass Filter & Resampler

/// 2nd-order Butterworth low-pass biquad used to band-limit capture audio below
/// the 16 kHz Nyquist limit (`7,200 Hz`) prior to decimation so sibilants and
/// high-frequency room noise do not alias into Nemotron-ASR.
pub(crate) struct BiquadLowPass {
    b0: f32,
    b1: f32,
    b2: f32,
    a1: f32,
    a2: f32,
    z1: f32,
    z2: f32,
}

impl BiquadLowPass {
    pub(crate) fn new(sample_rate: u32, cutoff_hz: f32) -> Self {
        let sr = (sample_rate.max(1)) as f64;
        let fc = (f64::from(cutoff_hz)).min(sr * 0.45).max(100.0);
        let k = (std::f64::consts::PI * fc / sr).tan();
        let q = std::f64::consts::FRAC_1_SQRT_2; // Butterworth Q = 0.7071
        let norm = 1.0 / (1.0 + k / q + k * k);
        let b0 = k * k * norm;
        let b1 = 2.0 * b0;
        let b2 = b0;
        let a1 = 2.0 * (k * k - 1.0) * norm;
        let a2 = (1.0 - k / q + k * k) * norm;
        Self {
            b0: b0 as f32,
            b1: b1 as f32,
            b2: b2 as f32,
            a1: a1 as f32,
            a2: a2 as f32,
            z1: 0.0,
            z2: 0.0,
        }
    }

    #[inline]
    pub(crate) fn process(&mut self, x: f32) -> f32 {
        let y = self.b0 * x + self.z1;
        self.z1 = self.b1 * x - self.a1 * y + self.z2;
        self.z2 = self.b2 * x - self.a2 * y;
        y
    }
}

/// Stateful mono PCM resampler with optional Butterworth anti-aliasing LPF
/// when downsampling.
pub(crate) struct MonoPcmResampler {
    input_rate: u32,
    output_rate: u32,
    lpf: Option<BiquadLowPass>,
    phase: f64,
    prev: f32,
    has_prev: bool,
}

impl MonoPcmResampler {
    pub(crate) fn new(input_rate: u32, output_rate: u32) -> Self {
        let input_rate = input_rate.max(1);
        let output_rate = output_rate.max(1);
        let lpf = if input_rate > output_rate {
            // Cut off at 0.45 * output_rate (7.2 kHz for 16 kHz uplink).
            Some(BiquadLowPass::new(input_rate, (output_rate as f32) * 0.45))
        } else {
            None
        };
        Self {
            input_rate,
            output_rate,
            lpf,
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
            out.extend(input.iter().map(|&s| {
                if s.is_finite() {
                    s.clamp(-1.0, 1.0)
                } else {
                    0.0
                }
            }));
            return;
        }
        let step = f64::from(self.input_rate) / f64::from(self.output_rate);
        for &raw in input {
            let finite = if raw.is_finite() {
                raw.clamp(-1.0, 1.0)
            } else {
                0.0
            };
            let curr = match &mut self.lpf {
                Some(filter) => filter.process(finite).clamp(-1.0, 1.0),
                None => finite,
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

fn f32_to_pcm16_le_into(samples: &[f32], out: &mut Vec<u8>) {
    out.clear();
    out.reserve(samples.len() * 2);
    for &s in samples {
        let clamped = s.clamp(-1.0, 1.0);
        let v = (clamped * 32_767.0).round() as i16;
        out.extend_from_slice(&v.to_le_bytes());
    }
}

fn pcm16_le_to_f32_into(bytes: &[u8], out: &mut Vec<f32>) {
    out.clear();
    out.reserve(bytes.len() / 2);
    for pair in bytes.chunks_exact(2) {
        let sample = i16::from_le_bytes([pair[0], pair[1]]);
        out.push(f32::from(sample) / 32_768.0);
    }
}

// MARK: - Audio Threads (Capture / Silence Clock / Playback)

struct CaptureRing {
    buf: VecDeque<f32>,
    cap: usize,
}

impl CaptureRing {
    fn new(cap: usize) -> Self {
        Self {
            buf: VecDeque::with_capacity(cap),
            cap,
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn spawn_capture_or_silence_thread(
    app: AppHandle,
    inner: Arc<Mutex<InnerState>>,
    capture_mic: bool,
    session_start: Instant,
    stop_flag: Arc<AtomicBool>,
    ptt_mode: Arc<AtomicBool>,
    ptt_active: Arc<AtomicBool>,
    muted: Arc<AtomicBool>,
    playback_until_mono_ms: Arc<AtomicU64>,
    playback_buffered_samples: Arc<AtomicUsize>,
    uplink_tx: tokio_mpsc::Sender<Vec<u8>>,
    cmd_tx: tokio_mpsc::UnboundedSender<SessionCommand>,
) -> thread::JoinHandle<()> {
    thread::Builder::new()
        .name("synara-live-voice-capture".to_owned())
        .spawn(move || {
            if !capture_mic {
                run_silence_clock(
                    app,
                    inner,
                    session_start,
                    stop_flag,
                    playback_until_mono_ms,
                    playback_buffered_samples,
                    uplink_tx,
                );
                return;
            }

            let host = cpal::default_host();
            let Some(device) = host.default_input_device() else {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "No microphone input device is available.".to_owned(),
                ));
                return;
            };
            let Ok(supported) = device.default_input_config() else {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "Could not read microphone input configuration.".to_owned(),
                ));
                return;
            };
            let sample_rate = supported.sample_rate();
            let channels = usize::from(supported.channels().max(1));
            let sample_format = supported.sample_format();
            let config: cpal::StreamConfig = supported.into();

            // Pre-allocated bounded capture buffer so the realtime cpal callback
            // performs zero heap allocations.
            let cap_ring = Arc::new(Mutex::new(CaptureRing::new(sample_rate as usize)));
            let cap_ring_cb = Arc::clone(&cap_ring);
            let peak_bits = Arc::new(AtomicU32::new(0));
            let peak_cb = Arc::clone(&peak_bits);
            let input_failed = Arc::new(AtomicBool::new(false));
            let input_failed_cb = Arc::clone(&input_failed);

            let stream_res = match sample_format {
                SampleFormat::F32 => device.build_input_stream(
                    config,
                    move |data: &[f32], _| {
                        push_interleaved_ring(data, channels, &cap_ring_cb, &peak_cb)
                    },
                    move |_| {
                        input_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                SampleFormat::I16 => device.build_input_stream(
                    config,
                    move |data: &[i16], _| {
                        push_interleaved_ring(data, channels, &cap_ring_cb, &peak_cb)
                    },
                    move |_| {
                        input_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                SampleFormat::U16 => device.build_input_stream(
                    config,
                    move |data: &[u16], _| {
                        push_interleaved_ring(data, channels, &cap_ring_cb, &peak_cb)
                    },
                    move |_| {
                        input_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                SampleFormat::I32 => device.build_input_stream(
                    config,
                    move |data: &[i32], _| {
                        push_interleaved_ring(data, channels, &cap_ring_cb, &peak_cb)
                    },
                    move |_| {
                        input_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                _ => {
                    let _ = cmd_tx.send(SessionCommand::Fail(
                        "Unsupported microphone input sample format.".to_owned(),
                    ));
                    return;
                }
            };

            let Ok(stream) = stream_res else {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "Could not open microphone input stream.".to_owned(),
                ));
                return;
            };
            if stream.play().is_err() {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "Could not start microphone input stream.".to_owned(),
                ));
                return;
            }

            let mut resampler = MonoPcmResampler::new(sample_rate, AMPHION_INPUT_SAMPLE_RATE);
            let mut framer = LiveVoiceUplinkFramer::new();
            let mut drained_in = Vec::with_capacity(4096);
            let mut resampled = Vec::with_capacity(AMPHION_INPUT_FRAME_SAMPLES * 2);
            let mut pcm_bytes = Vec::with_capacity(AMPHION_INPUT_FRAME_BYTES * 2);
            let mut last_level_emit = Instant::now();
            let mut last_frame_sent = Instant::now();
            let mut last_mic_rx = Instant::now();
            let mut last_pb_state = false;

            while !stop_flag.load(Ordering::Relaxed) {
                if input_failed.load(Ordering::Relaxed) {
                    drop(stream);
                    let _ = cmd_tx.send(SessionCommand::Fail(
                        "Microphone input stream failed.".to_owned(),
                    ));
                    return;
                }

                drained_in.clear();
                if let Ok(mut guard) = cap_ring.lock() {
                    while let Some(s) = guard.buf.pop_front() {
                        drained_in.push(s);
                    }
                }

                let now_mono = elapsed_mono_ms(session_start);
                let pb = now_mono < playback_until_mono_ms.load(Ordering::Relaxed)
                    || playback_buffered_samples.load(Ordering::Relaxed) > 0;
                let ptt_mode_now = ptt_mode.load(Ordering::Relaxed);
                let ptt = ptt_active.load(Ordering::Relaxed);
                let muted_now = muted.load(Ordering::Relaxed);
                let transmit_mic = should_transmit_live_voice_mic(
                    ptt_mode_now,
                    ptt,
                    muted_now,
                    pb,
                    false,
                    false,
                    false,
                );

                if !drained_in.is_empty() {
                    last_mic_rx = Instant::now();
                    resampled.clear();
                    resampler.push(&drained_in, &mut resampled);
                    if !resampled.is_empty() {
                        f32_to_pcm16_le_into(&resampled, &mut pcm_bytes);
                        let frames = framer.push_pcm16(&pcm_bytes, transmit_mic);
                        for frame in frames {
                            if uplink_tx.try_send(frame).is_ok() {
                                last_frame_sent = Instant::now();
                            }
                        }
                    }
                }
                if should_emit_uplink_backstop(
                    last_mic_rx.elapsed().as_millis() as u64,
                    last_frame_sent.elapsed().as_millis() as u64,
                ) {
                    // Genuine hardware mic stall (>= 240 ms with no captured samples):
                    // reset any stale partial frame and emit one 80 ms silence frame per
                    // 80 ms interval so AmphionLive's duplex clock stays alive without
                    // over-driving the session input backlog on normal OS callback jitter.
                    framer.reset();
                    if uplink_tx
                        .try_send(LiveVoiceUplinkFramer::silence_frame())
                        .is_ok()
                    {
                        last_frame_sent = Instant::now();
                    }
                }

                if pb != last_pb_state {
                    last_pb_state = pb;
                    emit_status(&app, &inner);
                }

                if last_level_emit.elapsed() >= LEVEL_EMIT_INTERVAL {
                    let level = f32::from_bits(peak_bits.swap(0, Ordering::Relaxed));
                    let _ = app.emit_to(
                        "main",
                        EVENT_LIVE_VOICE_LEVEL,
                        LiveVoiceLevelPayload {
                            level: if transmit_mic { level } else { 0.0 },
                            ptt_active: ptt,
                            playback_active: pb,
                        },
                    );
                    last_level_emit = Instant::now();
                }

                thread::sleep(Duration::from_millis(12));
            }
            drop(stream);
        })
        .expect("spawn live voice capture thread")
}

fn push_interleaved_ring<T: Sample>(
    data: &[T],
    channels: usize,
    ring: &Arc<Mutex<CaptureRing>>,
    peak_bits: &Arc<AtomicU32>,
) where
    f32: FromSample<T>,
{
    let ch = channels.max(1);
    let mut peak = 0.0f32;
    if let Ok(mut guard) = ring.try_lock() {
        for frame in data.chunks(ch) {
            let mut sum = 0.0f32;
            for &s in frame {
                sum += f32::from_sample_(s);
            }
            let v = (sum / frame.len().max(1) as f32).clamp(-1.0, 1.0);
            peak = peak.max(v.abs());
            if guard.buf.len() >= guard.cap {
                guard.buf.pop_front();
            }
            guard.buf.push_back(v);
        }
    }
    let prev = f32::from_bits(peak_bits.load(Ordering::Relaxed));
    if peak > prev {
        peak_bits.store(peak.to_bits(), Ordering::Relaxed);
    }
}

fn run_silence_clock(
    app: AppHandle,
    inner: Arc<Mutex<InnerState>>,
    session_start: Instant,
    stop_flag: Arc<AtomicBool>,
    playback_until_mono_ms: Arc<AtomicU64>,
    playback_buffered_samples: Arc<AtomicUsize>,
    uplink_tx: tokio_mpsc::Sender<Vec<u8>>,
) {
    let silence = LiveVoiceUplinkFramer::silence_frame();
    let mut next_tick = Instant::now();
    let mut last_pb_state = false;
    while !stop_flag.load(Ordering::Relaxed) {
        let _ = uplink_tx.try_send(silence.clone());
        let now_mono = elapsed_mono_ms(session_start);
        let pb = now_mono < playback_until_mono_ms.load(Ordering::Relaxed)
            || playback_buffered_samples.load(Ordering::Relaxed) > 0;
        if pb != last_pb_state {
            last_pb_state = pb;
            emit_status(&app, &inner);
        }
        next_tick += Duration::from_millis(AMPHION_FRAME_MS);
        let sleep_dur = next_tick.saturating_duration_since(Instant::now());
        if !sleep_dur.is_zero() {
            thread::sleep(sleep_dur.min(Duration::from_millis(AMPHION_FRAME_MS)));
        }
    }
}

enum DownlinkMsg {
    Audio(Vec<u8>),
    Flush,
}

/// Safe, zero-`unsafe`, lock-free single-producer / single-consumer audio ring
/// buffer for the realtime `cpal` playback callback.
///
/// Eliminates `Mutex::try_lock()` silence dropouts when the playback thread
/// pushes decoded TTS chunks concurrently with the OS audio callback, while
/// enforcing a jitter pre-buffer (`PLAYBACK_PREBUFFER_MS`) so bursty TTS chunks
/// play smoothly without starving the speaker callback.
struct SpscAudioRing {
    slots: Box<[AtomicU32]>,
    capacity: usize,
    mask: usize,
    prebuffer_samples: usize,
    read_idx: AtomicUsize,
    write_idx: AtomicUsize,
    flush_target: AtomicUsize,
    has_flush_target: AtomicBool,
    primed: AtomicBool,
    force_prime: AtomicBool,
}

impl SpscAudioRing {
    fn new(min_capacity: usize, prebuffer_samples: usize) -> Self {
        let capacity = min_capacity.max(16).next_power_of_two();
        let slots = (0..capacity)
            .map(|_| AtomicU32::new(0))
            .collect::<Vec<_>>()
            .into_boxed_slice();
        Self {
            slots,
            capacity,
            mask: capacity - 1,
            prebuffer_samples: prebuffer_samples.min(capacity / 2),
            read_idx: AtomicUsize::new(0),
            write_idx: AtomicUsize::new(0),
            flush_target: AtomicUsize::new(0),
            has_flush_target: AtomicBool::new(false),
            primed: AtomicBool::new(false),
            force_prime: AtomicBool::new(false),
        }
    }

    fn len(&self) -> usize {
        let write = self.write_idx.load(Ordering::Acquire);
        let read = self.read_idx.load(Ordering::Acquire);
        write.wrapping_sub(read)
    }

    fn is_primed(&self) -> bool {
        self.primed.load(Ordering::Acquire)
    }

    /// Producer-only: append up to available free capacity without ever touching
    /// `read_idx` or locking the audio callback. Returns the updated buffered count.
    fn push_slice(&self, samples: &[f32]) -> usize {
        let write = self.write_idx.load(Ordering::Relaxed);
        let read = self.read_idx.load(Ordering::Acquire);
        let used = write.wrapping_sub(read);
        let free = self.capacity.saturating_sub(used);
        let to_write = samples.len().min(free);
        for (i, &sample) in samples[..to_write].iter().enumerate() {
            self.slots[write.wrapping_add(i) & self.mask]
                .store(sample.to_bits(), Ordering::Relaxed);
        }
        let new_write = write.wrapping_add(to_write);
        self.write_idx.store(new_write, Ordering::Release);
        new_write.wrapping_sub(read)
    }

    /// Producer-only: mark everything written up to the current write cursor as
    /// flushed so the consumer drops stale pre-yield audio without affecting
    /// chunks pushed afterward.
    fn request_flush_up_to_write(&self) {
        let write = self.write_idx.load(Ordering::Relaxed);
        self.force_prime.store(false, Ordering::Relaxed);
        self.flush_target.store(write, Ordering::Release);
        self.has_flush_target.store(true, Ordering::Release);
    }

    /// Producer-only: release a short (< prebuffer) utterance so it starts
    /// playing once the prebuffer max-wait deadline elapses.
    fn signal_force_prime(&self) {
        self.force_prime.store(true, Ordering::Release);
    }

    /// Consumer-only (realtime audio callback): fill `data` without blocking or
    /// allocating.
    fn pop_into<T: Sample + FromSample<f32>>(
        &self,
        data: &mut [T],
        channels: usize,
        buffered_samples: &AtomicUsize,
    ) {
        let mut read = self.read_idx.load(Ordering::Relaxed);
        let flushed = self.has_flush_target.swap(false, Ordering::AcqRel);
        let target = if flushed {
            Some(self.flush_target.load(Ordering::Acquire))
        } else {
            None
        };
        let write = self.write_idx.load(Ordering::Acquire);
        if let Some(target) = target {
            if target.wrapping_sub(read) <= write.wrapping_sub(read) {
                read = target;
                self.read_idx.store(read, Ordering::Release);
            }
            self.primed.store(false, Ordering::Release);
        }

        let avail = write.wrapping_sub(read);
        if !self.primed.load(Ordering::Relaxed) {
            let forced = self.force_prime.load(Ordering::Acquire);
            if avail >= self.prebuffer_samples || (avail > 0 && forced) {
                self.primed.store(true, Ordering::Release);
                if forced {
                    self.force_prime.store(false, Ordering::Relaxed);
                }
            } else {
                for slot in data.iter_mut() {
                    *slot = T::from_sample_(0.0f32);
                }
                buffered_samples.store(avail, Ordering::Relaxed);
                return;
            }
        }

        let ch = channels.max(1);
        let mut popped = 0usize;
        for frame in data.chunks_mut(ch) {
            let sample = if popped < avail {
                let bits =
                    self.slots[read.wrapping_add(popped) & self.mask].load(Ordering::Relaxed);
                popped += 1;
                f32::from_bits(bits)
            } else {
                0.0f32
            };
            let converted = T::from_sample_(sample);
            for slot in frame.iter_mut() {
                *slot = converted;
            }
        }
        if popped > 0 {
            read = read.wrapping_add(popped);
            self.read_idx.store(read, Ordering::Release);
        }
        let remaining = avail.saturating_sub(popped);
        if remaining == 0 {
            self.primed.store(false, Ordering::Release);
            self.force_prime.store(false, Ordering::Relaxed);
        }
        buffered_samples.store(remaining, Ordering::Relaxed);
    }
}

#[allow(clippy::too_many_arguments)]
fn spawn_playback_thread(
    app: AppHandle,
    inner: Arc<Mutex<InnerState>>,
    session_start: Instant,
    stop_flag: Arc<AtomicBool>,
    flush_flag: Arc<AtomicBool>,
    playback_until_mono_ms: Arc<AtomicU64>,
    playback_buffered_samples: Arc<AtomicUsize>,
    downlink_rx: std::sync::mpsc::Receiver<DownlinkMsg>,
    cmd_tx: tokio_mpsc::UnboundedSender<SessionCommand>,
) -> thread::JoinHandle<()> {
    thread::Builder::new()
        .name("synara-live-voice-playback".to_owned())
        .spawn(move || {
            let host = cpal::default_host();
            let Some(device) = host.default_output_device() else {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "No audio output device is available.".to_owned(),
                ));
                return;
            };
            let Ok(supported) = device.default_output_config() else {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "Could not read audio output configuration.".to_owned(),
                ));
                return;
            };
            let out_rate = supported.sample_rate();
            let out_channels = usize::from(supported.channels().max(1));
            let out_format = supported.sample_format();
            let config: cpal::StreamConfig = supported.into();

            let min_out_samples = ((out_rate as usize) * (PLAYBACK_MAX_BUFFERED_SECONDS as usize))
                .max(PLAYBACK_MAX_BUFFERED_SAMPLES);
            let prebuffer_samples =
                ((u64::from(out_rate) * PLAYBACK_PREBUFFER_MS) / 1_000) as usize;
            let ring = Arc::new(SpscAudioRing::new(min_out_samples, prebuffer_samples));
            let ring_cb = Arc::clone(&ring);
            let buffered_cb = Arc::clone(&playback_buffered_samples);
            let output_failed = Arc::new(AtomicBool::new(false));
            let output_failed_cb = Arc::clone(&output_failed);

            let stream_res = match out_format {
                SampleFormat::F32 => device.build_output_stream(
                    config,
                    move |data: &mut [f32], _| ring_cb.pop_into(data, out_channels, &buffered_cb),
                    move |_| {
                        output_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                SampleFormat::I16 => device.build_output_stream(
                    config,
                    move |data: &mut [i16], _| ring_cb.pop_into(data, out_channels, &buffered_cb),
                    move |_| {
                        output_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                SampleFormat::I32 => device.build_output_stream(
                    config,
                    move |data: &mut [i32], _| ring_cb.pop_into(data, out_channels, &buffered_cb),
                    move |_| {
                        output_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                SampleFormat::U16 => device.build_output_stream(
                    config,
                    move |data: &mut [u16], _| ring_cb.pop_into(data, out_channels, &buffered_cb),
                    move |_| {
                        output_failed_cb.store(true, Ordering::Relaxed);
                    },
                    None,
                ),
                _ => {
                    let _ = cmd_tx.send(SessionCommand::Fail(
                        "Unsupported audio output sample format.".to_owned(),
                    ));
                    return;
                }
            };
            let Ok(stream) = stream_res else {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "Could not open audio output stream.".to_owned(),
                ));
                return;
            };
            if stream.play().is_err() {
                let _ = cmd_tx.send(SessionCommand::Fail(
                    "Could not start audio output stream.".to_owned(),
                ));
                return;
            }

            let mut resampler = MonoPcmResampler::new(AMPHION_OUTPUT_SAMPLE_RATE, out_rate);
            let mut mono_48k = Vec::with_capacity(8192);
            let mut scratch = Vec::with_capacity(8192);
            let mut unprimed_since: Option<Instant> = None;
            let prebuffer_max_wait = Duration::from_millis(PLAYBACK_PREBUFFER_MAX_WAIT_MS);

            while !stop_flag.load(Ordering::Relaxed) {
                if output_failed.load(Ordering::Relaxed) {
                    drop(stream);
                    let _ = cmd_tx.send(SessionCommand::Fail(
                        "Audio output device disconnected.".to_owned(),
                    ));
                    return;
                }
                if flush_flag.swap(false, Ordering::AcqRel) {
                    // Fallback flush when downlink_tx was full on Yield: drain stale
                    // queued chunks and discard everything written so far.
                    while downlink_rx.try_recv().is_ok() {}
                    ring.request_flush_up_to_write();
                    unprimed_since = None;
                    playback_buffered_samples.store(0, Ordering::Relaxed);
                    playback_until_mono_ms.store(0, Ordering::Relaxed);
                    emit_status(&app, &inner);
                }

                match downlink_rx.recv_timeout(Duration::from_millis(20)) {
                    Ok(DownlinkMsg::Flush) => {
                        ring.request_flush_up_to_write();
                        unprimed_since = None;
                        playback_buffered_samples.store(0, Ordering::Relaxed);
                        playback_until_mono_ms.store(0, Ordering::Relaxed);
                        emit_status(&app, &inner);
                    }
                    Ok(DownlinkMsg::Audio(pcm_bytes)) => {
                        if pcm_bytes.is_empty() {
                            continue;
                        }
                        pcm16_le_to_f32_into(&pcm_bytes, &mut mono_48k);
                        scratch.clear();
                        resampler.push(&mono_48k, &mut scratch);
                        let new_len = ring.push_slice(&scratch);
                        if new_len > 0 && !ring.is_primed() && unprimed_since.is_none() {
                            unprimed_since = Some(Instant::now());
                        }
                        playback_buffered_samples.store(new_len, Ordering::Relaxed);
                        let now_mono = elapsed_mono_ms(session_start);
                        let guard_until = compute_playback_mute_until_ms(
                            now_mono,
                            new_len,
                            out_rate,
                            PLAYBACK_TAIL_GUARD_MS,
                        );
                        playback_until_mono_ms.fetch_max(guard_until, Ordering::Relaxed);
                    }
                    Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {}
                    Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break,
                }

                // Release short (< prebuffer) utterances once the max-wait deadline
                // elapses so brief replies never stall waiting for 240 ms of audio.
                let cur_len = ring.len();
                if cur_len == 0 || ring.is_primed() {
                    unprimed_since = None;
                } else if unprimed_since
                    .is_some_and(|started| started.elapsed() >= prebuffer_max_wait)
                {
                    ring.signal_force_prime();
                }
            }
            playback_buffered_samples.store(0, Ordering::Relaxed);
            drop(stream);
        })
        .expect("spawn live voice playback thread")
}

// MARK: - Session Teardown & Startup

async fn teardown_active_session(inner: &Arc<Mutex<InnerState>>) {
    let active = {
        let mut guard = inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.lifecycle = "idle".to_owned();
        guard.last_error = None;
        guard.active.take()
    };
    if let Some(mut session) = active {
        session.stop_flag.store(true, Ordering::Relaxed);
        let _ = session.cmd_tx.send(SessionCommand::Stop);
        if let Some(ws_handle) = session.ws_handle.take() {
            let abort_handle = ws_handle.abort_handle();
            if tokio::time::timeout(TEARDOWN_TIMEOUT, ws_handle)
                .await
                .is_err()
            {
                abort_handle.abort();
            }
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

#[allow(clippy::too_many_arguments)]
async fn start_session_locked(
    app: AppHandle,
    state: &DesktopLiveVoiceState,
    room_id: String,
    mode: LiveVoiceMode,
    voice_override: Option<&str>,
    capture_mic: bool,
    initial_user_text: Option<String>,
    auto_close_after_reply: bool,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_rustls_provider();
    ensure_has_token_cached(&state.inner).await;

    if capture_mic {
        #[cfg(target_os = "macos")]
        {
            let perm =
                crate::desktop_media_permissions::request_macos_microphone_permission().await;
            if perm == "denied" {
                return Err(
                    "Microphone access is denied. Allow Synara in System Settings → Privacy & Security → Microphone."
                        .to_owned(),
                );
            }
        }
    }

    teardown_active_session(&state.inner).await;

    let (endpoint_url, voice, ptt_mode) = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        if guard.config.endpoint_url.is_empty() {
            return Err(
                "Live voice endpoint is not configured. Configure it in Settings → Voice."
                    .to_owned(),
            );
        }
        let resolved_voice = match voice_override {
            Some(v) => normalize_live_voice_preset(Some(v)),
            None => guard.config.voice.clone(),
        };
        guard.lifecycle = "connecting".to_owned();
        guard.last_error = None;
        (
            guard.config.endpoint_url.clone(),
            resolved_voice,
            guard.config.ptt_mode,
        )
    };
    emit_status(&app, &state.inner);

    let token = {
        let _token_guard = state.token_sync_lock.lock().await;
        tokio::task::spawn_blocking(load_keyring_token)
            .await
            .ok()
            .flatten()
    };

    let ws_req = match build_ws_request(&endpoint_url, token.as_ref()) {
        Ok(req) => req,
        Err(err) => {
            set_error_state(&app, &state.inner, err.clone());
            return Err(err);
        }
    };

    let (mut ws_stream, _) =
        match tokio::time::timeout(HANDSHAKE_TIMEOUT, tokio_tungstenite::connect_async(ws_req))
            .await
        {
            Ok(Ok(conn)) => conn,
            Ok(Err(e)) => {
                let msg = format!("Could not connect to live voice endpoint: {e}");
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
            Err(_) => {
                let msg = "Timed out connecting to live voice endpoint.".to_owned();
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
        };

    let start_payload = encode_session_start(mode, &voice);
    if let Err(e) = ws_stream.send(WsMessage::Text(start_payload.into())).await {
        let msg = format!("Failed sending session.start: {e}");
        set_error_state(&app, &state.inner, msg.clone());
        return Err(msg);
    }

    // Loop until explicit `session.ready`, answering pings and preserving verbatim server errors.
    let handshake_deadline = Instant::now() + HANDSHAKE_TIMEOUT;
    loop {
        let remaining = handshake_deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            let msg = "Timed out waiting for session.ready.".to_owned();
            set_error_state(&app, &state.inner, msg.clone());
            return Err(msg);
        }
        match tokio::time::timeout(remaining, ws_stream.next()).await {
            Ok(Some(Ok(WsMessage::Ping(payload)))) => {
                let _ = ws_stream.send(WsMessage::Pong(payload)).await;
            }
            Ok(Some(Ok(WsMessage::Text(raw)))) => match decode_server_event(&raw) {
                Some(LiveVoiceServerEvent::SessionReady { .. }) => break,
                Some(LiveVoiceServerEvent::Error { message }) => {
                    set_error_state(&app, &state.inner, message.clone());
                    return Err(message);
                }
                _ => {}
            },
            Ok(Some(Ok(WsMessage::Close(frame)))) => {
                let reason = frame
                    .as_ref()
                    .map(|f| f.reason.trim())
                    .filter(|r| !r.is_empty())
                    .map(ToOwned::to_owned);
                let msg = reason
                    .unwrap_or_else(|| "Live voice server closed before session.ready.".to_owned());
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
            Ok(None) => {
                let msg = "Live voice server closed before session.ready.".to_owned();
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
            Ok(Some(Err(e))) => {
                let msg = format!("Live voice handshake failed: {e}");
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
            Err(_) => {
                let msg = "Timed out waiting for session.ready.".to_owned();
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
            Ok(Some(Ok(_))) => {}
        }
    }

    if let Some(prompt_text) = initial_user_text {
        if let Some(frame) = encode_input_user_text(&prompt_text) {
            if let Err(e) = ws_stream.send(WsMessage::Text(frame.into())).await {
                let msg = format!("Failed sending summary input: {e}");
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
        }
    }

    let session_gen = state.next_session_gen.fetch_add(1, Ordering::Relaxed);
    let session_start = Instant::now();
    let stop_flag = Arc::new(AtomicBool::new(false));
    let flush_flag = Arc::new(AtomicBool::new(false));
    let ptt_mode_flag = Arc::new(AtomicBool::new(ptt_mode));
    let ptt_active = Arc::new(AtomicBool::new(false));
    let muted = Arc::new(AtomicBool::new(false));
    let playback_until_mono_ms = Arc::new(AtomicU64::new(0));
    let playback_buffered_samples = Arc::new(AtomicUsize::new(0));
    let (cmd_tx, mut cmd_rx) = tokio_mpsc::unbounded_channel::<SessionCommand>();
    let (uplink_tx, mut uplink_rx) = tokio_mpsc::channel::<Vec<u8>>(32);
    let (downlink_tx, downlink_rx) =
        std::sync::mpsc::sync_channel::<DownlinkMsg>(DOWNLINK_CHANNEL_CAPACITY);

    let capture_handle = spawn_capture_or_silence_thread(
        app.clone(),
        Arc::clone(&state.inner),
        capture_mic,
        session_start,
        Arc::clone(&stop_flag),
        Arc::clone(&ptt_mode_flag),
        Arc::clone(&ptt_active),
        Arc::clone(&muted),
        Arc::clone(&playback_until_mono_ms),
        Arc::clone(&playback_buffered_samples),
        uplink_tx,
        cmd_tx.clone(),
    );
    let playback_handle = spawn_playback_thread(
        app.clone(),
        Arc::clone(&state.inner),
        session_start,
        Arc::clone(&stop_flag),
        Arc::clone(&flush_flag),
        Arc::clone(&playback_until_mono_ms),
        Arc::clone(&playback_buffered_samples),
        downlink_rx,
        cmd_tx.clone(),
    );

    let inner_task = Arc::clone(&state.inner);
    let app_task = app.clone();
    let room_id_task = room_id.clone();
    let stop_task = Arc::clone(&stop_flag);
    let flush_task = Arc::clone(&flush_flag);
    let ptt_mode_task = Arc::clone(&ptt_mode_flag);
    let ptt_active_task = Arc::clone(&ptt_active);
    let buffered_task = Arc::clone(&playback_buffered_samples);
    let pb_until_task = Arc::clone(&playback_until_mono_ms);

    let ws_handle = tokio::spawn(async move {
        let (mut ws_sink, mut ws_rx) = ws_stream.split();
        let mut session_err: Option<String> = None;
        let mut dedupe = LiveVoiceDelegateDeduplicator::new();
        let mut draining_summary_since_mono_ms: Option<u64> = None;
        let mut last_audio_rx_mono_ms: u64 = 0;
        let mut drain_interval = tokio::time::interval(Duration::from_millis(80));
        drain_interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

        loop {
            tokio::select! {
                _ = drain_interval.tick(), if draining_summary_since_mono_ms.is_some() => {
                    let now_ms = elapsed_mono_ms(session_start);
                    let started_ms = draining_summary_since_mono_ms.unwrap();
                    let since_reply_done = now_ms.saturating_sub(started_ms);
                    let since_last_audio = if last_audio_rx_mono_ms > 0 {
                        now_ms.saturating_sub(last_audio_rx_mono_ms)
                    } else {
                        since_reply_done
                    };
                    if should_close_summary_after_drain(
                        buffered_task.load(Ordering::Relaxed),
                        now_ms,
                        pb_until_task.load(Ordering::Relaxed),
                        since_reply_done,
                        since_last_audio,
                        SUMMARY_DRAIN_TIMEOUT_MS,
                    ) {
                        let _ = ws_sink.send(WsMessage::Text(encode_session_end().into())).await;
                        let _ = ws_sink.close().await;
                        break;
                    }
                }
                cmd = cmd_rx.recv() => {
                    match cmd {
                        Some(SessionCommand::RawText(payload)) => {
                            if ws_sink.send(WsMessage::Text(payload.into())).await.is_err() {
                                break;
                            }
                        }
                        Some(SessionCommand::Fail(msg)) => {
                            session_err = Some(msg);
                            let _ = ws_sink.send(WsMessage::Text(encode_session_end().into())).await;
                            let _ = ws_sink.close().await;
                            break;
                        }
                        Some(SessionCommand::Stop) | None => {
                            let _ = ws_sink.send(WsMessage::Text(encode_session_end().into())).await;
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
                            last_audio_rx_mono_ms = elapsed_mono_ms(session_start);
                            let _ = downlink_tx.try_send(DownlinkMsg::Audio(audio.to_vec()));
                        }
                        Some(Ok(WsMessage::Ping(payload))) => {
                            let _ = ws_sink.send(WsMessage::Pong(payload)).await;
                        }
                        Some(Ok(WsMessage::Text(raw))) => {
                            if let Some(event) = decode_server_event(&raw) {
                                match event {
                                    LiveVoiceServerEvent::Yield { .. } => {
                                        if should_flush_playback_on_yield(
                                            ptt_mode_task.load(Ordering::Relaxed),
                                            ptt_active_task.load(Ordering::Relaxed),
                                        ) {
                                            pb_until_task.store(0, Ordering::Relaxed);
                                            if downlink_tx.try_send(DownlinkMsg::Flush).is_err() {
                                                flush_task.store(true, Ordering::Release);
                                            }
                                        }
                                    }
                                    LiveVoiceServerEvent::ReplyText { delta } => {
                                        if !delta.is_empty() {
                                            let _ = app_task.emit_to(
                                                "main",
                                                EVENT_LIVE_VOICE_TRANSCRIPT,
                                                LiveVoiceTranscriptPayload {
                                                    room_id: room_id_task.clone(),
                                                    delta,
                                                    done: false,
                                                    reason: None,
                                                    final_text: None,
                                                },
                                            );
                                        }
                                    }
                                    LiveVoiceServerEvent::ReplyDone { reason, text } => {
                                        if reason.as_deref() == Some("yield")
                                            && should_flush_playback_on_yield(
                                                ptt_mode_task.load(Ordering::Relaxed),
                                                ptt_active_task.load(Ordering::Relaxed),
                                            )
                                        {
                                            pb_until_task.store(0, Ordering::Relaxed);
                                            if downlink_tx.try_send(DownlinkMsg::Flush).is_err() {
                                                flush_task.store(true, Ordering::Release);
                                            }
                                        }
                                        let _ = app_task.emit_to(
                                            "main",
                                            EVENT_LIVE_VOICE_TRANSCRIPT,
                                            LiveVoiceTranscriptPayload {
                                                room_id: room_id_task.clone(),
                                                delta: String::new(),
                                                done: true,
                                                reason,
                                                final_text: text,
                                            },
                                        );
                                        if auto_close_after_reply
                                            && draining_summary_since_mono_ms.is_none()
                                        {
                                            draining_summary_since_mono_ms =
                                                Some(elapsed_mono_ms(session_start));
                                        }
                                    }
                                    LiveVoiceServerEvent::ToolCall { name, call_id, arguments_json } => {
                                        if mode == LiveVoiceMode::Delegation {
                                            let decision = evaluate_delegate_tool_call(
                                                &room_id_task,
                                                &name,
                                                call_id.as_deref(),
                                                &arguments_json,
                                            );
                                            let now_ms = elapsed_mono_ms(session_start);
                                            match decision {
                                                LiveVoiceDelegateDecision::SendTask { room_id, text, call_id } => {
                                                    if dedupe.accept(now_ms, &room_id, LiveVoiceDelegateKind::Task, &text) {
                                                        let _ = app_task.emit_to(
                                                            "main",
                                                            EVENT_LIVE_VOICE_DELEGATE,
                                                            LiveVoiceDelegatePayload {
                                                                room_id,
                                                                kind: "task".to_owned(),
                                                                text,
                                                                call_id,
                                                            },
                                                        );
                                                    }
                                                }
                                                LiveVoiceDelegateDecision::SteerTask { room_id, text, call_id } => {
                                                    if dedupe.accept(now_ms, &room_id, LiveVoiceDelegateKind::Interrupt, &text) {
                                                        let _ = app_task.emit_to(
                                                            "main",
                                                            EVENT_LIVE_VOICE_DELEGATE,
                                                            LiveVoiceDelegatePayload {
                                                                room_id,
                                                                kind: "interrupt".to_owned(),
                                                                text,
                                                                call_id,
                                                            },
                                                        );
                                                    }
                                                }
                                                LiveVoiceDelegateDecision::CancelTurn { room_id, call_id } => {
                                                    if dedupe.accept(now_ms, &room_id, LiveVoiceDelegateKind::Cancel, "") {
                                                        let _ = app_task.emit_to(
                                                            "main",
                                                            EVENT_LIVE_VOICE_DELEGATE,
                                                            LiveVoiceDelegatePayload {
                                                                room_id,
                                                                kind: "cancel".to_owned(),
                                                                text: String::new(),
                                                                call_id,
                                                            },
                                                        );
                                                    }
                                                }
                                                LiveVoiceDelegateDecision::BlockedCommand { .. } => {
                                                    let feedback = encode_input_tool_result(
                                                        LiveVoiceToolInputKind::ResultFailed,
                                                        "Slash and bang commands cannot be sent by voice delegation.",
                                                        Some("I can't run chat commands by voice. Please confirm or type that command on screen."),
                                                    );
                                                    let _ = ws_sink.send(WsMessage::Text(feedback.into())).await;
                                                }
                                                LiveVoiceDelegateDecision::Ignored => {}
                                            }
                                        }
                                    }
                                    LiveVoiceServerEvent::Error { message } => {
                                        session_err = Some(message);
                                        break;
                                    }
                                    LiveVoiceServerEvent::SessionReady { .. }
                                    | LiveVoiceServerEvent::ReplyStarted
                                    | LiveVoiceServerEvent::Stats
                                    | LiveVoiceServerEvent::Unknown { .. } => {}
                                }
                            }
                        }
                        Some(Ok(WsMessage::Close(frame))) => {
                            if !stop_task.load(Ordering::Relaxed) && session_err.is_none() {
                                if let Some(reason) = frame
                                    .as_ref()
                                    .map(|f| f.reason.trim())
                                    .filter(|r| !r.is_empty())
                                {
                                    session_err = Some(reason.to_owned());
                                }
                            }
                            break;
                        }
                        None => break,
                        Some(Err(err)) => {
                            if !stop_task.load(Ordering::Relaxed) && session_err.is_none() {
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
        let orphaned_handles = {
            let mut guard = inner_task.lock().unwrap_or_else(|p| p.into_inner());
            // Generation check: never clobber a newer session!
            if guard
                .active
                .as_ref()
                .is_some_and(|active| active.session_gen == session_gen)
            {
                let taken = guard.active.take();
                if let Some(err) = session_err {
                    guard.lifecycle = "error".to_owned();
                    guard.last_error = Some(err);
                } else {
                    guard.lifecycle = "idle".to_owned();
                }
                taken.map(|s| s.audio_handles).unwrap_or_default()
            } else {
                Vec::new()
            }
        };
        if !orphaned_handles.is_empty() {
            let _ = tokio::task::spawn_blocking(move || {
                for handle in orphaned_handles {
                    let _ = handle.join();
                }
            })
            .await;
        }
        emit_status(&app_task, &inner_task);
    });

    let dto = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.lifecycle = "live".to_owned();
        guard.last_error = None;
        guard.active = Some(ActiveLiveSession {
            session_gen,
            room_id,
            mode,
            session_start,
            cmd_tx,
            stop_flag,
            ptt_mode: ptt_mode_flag,
            ptt_active,
            muted,
            playback_until_mono_ms,
            playback_buffered_samples,
            ws_handle: Some(ws_handle),
            audio_handles: vec![capture_handle, playback_handle],
        });
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

// MARK: - Tauri Commands (Main Window Only)

#[tauri::command]
pub async fn desktop_live_voice_configure(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    core: State<'_, Arc<synara_core::Core>>,
    input: DesktopLiveVoiceConfigureInput,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    let validated_url = validate_live_voice_endpoint(&input.endpoint_url)
        .map_err(|e| e.user_message().to_owned())?;
    let voice = normalize_live_voice_preset(input.voice.as_deref());

    // Hold `token_sync_lock` across both keyring/remote mutation and InnerState
    // cache update so a concurrent sync wakeup cannot race between them.
    let _token_guard = state.token_sync_lock.lock().await;
    let mut next_sync_state: Option<LiveVoiceTokenSyncState> = None;

    if input.clear_token {
        tokio::task::spawn_blocking(clear_keyring_token)
            .await
            .map_err(|_| "Keyring task failed.".to_owned())??;
        let _ = core.live_voice_token_save(None).await;
        next_sync_state = Some(LiveVoiceTokenSyncState::None);
    } else if let Some(tok) = input
        .bearer_token
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let validated = validate_bearer_token(tok)
            .map_err(|_| "Bearer token is invalid or contains control characters.".to_owned())?;
        let owned = Zeroizing::new(validated.to_owned());
        let owned_for_keyring = owned.clone();
        tokio::task::spawn_blocking(move || save_keyring_token(owned_for_keyring.as_str()))
            .await
            .map_err(|_| "Keyring task failed.".to_owned())??;
        next_sync_state = Some(
            core.live_voice_token_save(Some(owned.as_str()))
                .await
                .unwrap_or(LiveVoiceTokenSyncState::LocalOnly),
        );
    }

    let token_present = if input.clear_token {
        false
    } else if input
        .bearer_token
        .as_deref()
        .is_some_and(|s| !s.trim().is_empty())
    {
        true
    } else {
        ensure_has_token_cached(&state.inner).await;
        state
            .inner
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .has_token_cached
            .unwrap_or(false)
    };

    let dto = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.config = LiveVoiceConfig {
            endpoint_url: validated_url,
            voice,
            ptt_mode: input.ptt_mode,
            auto_speak_agent_replies: input.auto_speak_agent_replies,
        };
        if let Some(active) = &guard.active {
            active.ptt_mode.store(input.ptt_mode, Ordering::Relaxed);
            if input.ptt_mode {
                active.ptt_active.store(false, Ordering::Relaxed);
                active.muted.store(false, Ordering::Relaxed);
            }
        }
        guard.has_token_cached = Some(token_present);
        if let Some(sync_state) = next_sync_state {
            guard.token_sync_state = sync_state;
        }
        guard.last_error = None;
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_sync_token(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    core: State<'_, Arc<synara_core::Core>>,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    Ok(sync_token_from_core(&app, core.inner().as_ref(), state.inner()).await)
}

#[tauri::command]
pub async fn desktop_live_voice_status(
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    ensure_has_token_cached(&state.inner).await;
    let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
    Ok(status_dto_from_inner(&guard))
}

#[tauri::command]
pub async fn desktop_live_voice_start(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    recorder: State<'_, crate::desktop_voice_recorder::DesktopVoiceRecorderState>,
    input: DesktopLiveVoiceStartInput,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    if recorder.is_recording() {
        return Err("Stop voice message recording before starting Live Voice.".to_owned());
    }
    let room_id = input.room_id.trim().to_owned();
    if room_id.is_empty() {
        return Err("A room ID is required to start live voice.".to_owned());
    }
    let mode = LiveVoiceMode::parse(input.mode.as_deref()).map_err(str::to_owned)?;
    let _lifecycle = state.lifecycle_lock.lock().await;
    start_session_locked(
        app,
        state.inner(),
        room_id,
        mode,
        input.voice.as_deref(),
        true,
        None,
        false,
    )
    .await
}

#[tauri::command]
pub async fn desktop_live_voice_stop(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    let _lifecycle = state.lifecycle_lock.lock().await;
    teardown_active_session(&state.inner).await;
    ensure_has_token_cached(&state.inner).await;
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
            if active {
                session.muted.store(false, Ordering::Relaxed);
            }
        }
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_set_muted(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    muted: bool,
) -> Result<DesktopLiveVoiceStatusDto, String> {
    ensure_main_window(&window)?;
    let dto = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(session) = &guard.active {
            session.muted.store(muted, Ordering::Relaxed);
            if muted {
                session.ptt_active.store(false, Ordering::Relaxed);
            }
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
    let prompt = build_voice_summary_prompt(&input.text, input.sender_name.as_deref())
        .ok_or_else(|| "Cannot summarize an empty message.".to_owned())?;
    let room_id = input.room_id.trim().to_owned();
    if room_id.is_empty() {
        return Err("A room ID is required for Voice Summary.".to_owned());
    }

    let _lifecycle = state.lifecycle_lock.lock().await;
    {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(active) = &guard.active {
            // Security invariant: never inject untrusted timeline text into an active
            // `"delegation"` session where the `delegate` tool is enabled.
            if active.mode == LiveVoiceMode::Delegation {
                return Err(
                    "End the active Live Voice call before playing a Voice Summary.".to_owned(),
                );
            }
        }
    }

    // Dedicated mic-free `"qa"` session (tools=None) that auto-closes after reply.done + drain.
    start_session_locked(
        app,
        state.inner(),
        room_id,
        LiveVoiceMode::Qa,
        None,
        false,
        Some(prompt),
        true,
    )
    .await
}

#[tauri::command]
pub async fn desktop_live_voice_send_tool_update(
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    input: DesktopLiveVoiceToolUpdateInput,
) -> Result<bool, String> {
    ensure_main_window(&window)?;
    let tx = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        let Some(active) = &guard.active else {
            return Ok(false);
        };
        if active.mode != LiveVoiceMode::Delegation || active.room_id != input.room_id.trim() {
            return Ok(false);
        }
        active.cmd_tx.clone()
    };

    let payload = match input.kind.trim() {
        "reply" => {
            let Some(formatted) =
                format_agent_reply_tool_input(input.sender_name.as_deref(), &input.text)
            else {
                return Ok(false);
            };
            encode_input_tool_result(
                formatted.kind,
                formatted
                    .text
                    .strip_prefix(&format!("{}\n", formatted.kind.prefix()))
                    .unwrap_or(&formatted.text),
                formatted.spoken.as_deref(),
            )
        }
        "approval" => {
            let formatted = format_agent_approval_tool_input(&input.text);
            encode_input_tool_result(
                formatted.kind,
                formatted
                    .text
                    .strip_prefix(&format!("{}\n", formatted.kind.prefix()))
                    .unwrap_or(&formatted.text),
                None,
            )
        }
        _ => {
            return Err("Unsupported tool update kind; expected 'reply' or 'approval'.".to_owned())
        }
    };

    tx.send(SessionCommand::RawText(payload))
        .map_err(|_| "Active live voice session is no longer accepting updates.".to_owned())?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn biquad_lowpass_attenuates_high_frequency_energy_before_decimation() {
        // 48 kHz -> 16 kHz has Nyquist = 8 kHz; a 16 kHz sine wave must be strongly attenuated.
        let mut lpf = BiquadLowPass::new(48_000, 7_200.0);
        let mut out_energy = 0.0f64;
        for i in 0..480 {
            let x = (2.0 * std::f32::consts::PI * 16_000.0 * (i as f32) / 48_000.0).sin();
            let y = lpf.process(x);
            if i >= 120 {
                out_energy += f64::from(y * y);
            }
        }
        let rms = (out_energy / 360.0).sqrt();
        assert!(rms < 0.25, "expected 16 kHz tone attenuated, got rms={rms}");
    }

    #[test]
    fn mono_resampler_preserves_ratio_and_pcm16_roundtrip() {
        let mut r = MonoPcmResampler::new(48_000, 16_000);
        let input = vec![0.5f32; 4_800]; // 100 ms @ 48 kHz
        let mut out = Vec::new();
        r.push(&input, &mut out);
        assert!((out.len() as isize - 1_600).abs() <= 2);
        let mut bytes = Vec::new();
        f32_to_pcm16_le_into(&out, &mut bytes);
        let mut back = Vec::new();
        pcm16_le_to_f32_into(&bytes, &mut back);
        assert_eq!(back.len(), out.len());
        // After LPF settling, DC level converges to ~0.5.
        assert!((back[100] - 0.5).abs() < 0.01);
    }

    #[test]
    fn spsc_audio_ring_handles_prebuffer_wraparound_force_prime_and_targeted_flush() {
        let ring = SpscAudioRing::new(16, 4);
        let buffered = AtomicUsize::new(0);
        let mut out = [0.0f32; 4];

        // Below prebuffer (3 < 4): outputs silence and retains samples.
        assert_eq!(ring.push_slice(&[0.1, 0.2, 0.3]), 3);
        ring.pop_into(&mut out, 1, &buffered);
        assert_eq!(out, [0.0, 0.0, 0.0, 0.0]);
        assert_eq!(buffered.load(Ordering::Relaxed), 3);
        assert!(!ring.is_primed());

        // Reaching prebuffer (4 >= 4): primes and plays all 4 samples.
        assert_eq!(ring.push_slice(&[0.4]), 4);
        ring.pop_into(&mut out, 1, &buffered);
        assert_eq!(out, [0.1, 0.2, 0.3, 0.4]);
        assert_eq!(buffered.load(Ordering::Relaxed), 0);
        // Draining completely re-arms the pre-buffer for the next utterance.
        assert!(!ring.is_primed());

        // Short utterance (< prebuffer) plays once force_prime is signaled.
        assert_eq!(ring.push_slice(&[0.5, 0.6]), 2);
        ring.signal_force_prime();
        let mut stereo = [0.0f32; 6]; // 3 stereo frames
        ring.pop_into(&mut stereo, 2, &buffered);
        assert_eq!(stereo, [0.5, 0.5, 0.6, 0.6, 0.0, 0.0]);
        assert_eq!(buffered.load(Ordering::Relaxed), 0);

        // Targeted flush drops stale samples written before flush while preserving
        // fresh samples written after flush (including across ring wraparound).
        let stale: Vec<f32> = (0..10).map(|i| -(i as f32) - 1.0).collect();
        ring.push_slice(&stale);
        ring.request_flush_up_to_write();
        let fresh = [0.25, 0.5, 0.75, 1.0];
        ring.push_slice(&fresh);
        ring.pop_into(&mut out, 1, &buffered);
        assert_eq!(out, fresh);
        assert_eq!(buffered.load(Ordering::Relaxed), 0);
    }
}
