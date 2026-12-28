//! Native desktop full-duplex Live Voice client supporting industry-standard
//! OpenAI Realtime (`/v1/realtime` — GA, xAI/hybrid, and beta/vLLM dialects)
//! and Google Gemini Live (`BidiGenerateContent`) WebSocket protocols.
//!
//! Keeps both audio I/O (`cpal`) and the authenticated WebSocket transport
//! (`tokio-tungstenite` over `rustls` with OS native trust roots) inside native
//! Rust so the production WebView CSP stays completely unchanged (zero `ws:`/`wss:`
//! relaxations).
//!
//! All protocol encoding/decoding, URL validation (`wss://` + loopback `ws://` only),
//! voice discovery sanitization, Voice Summary sanitization, and slash/bang
//! delegation safety guards are delegated to the shared `synara_core::app::live_voice`
//! module so Desktop and iOS stay in lockstep.

use std::collections::{HashSet, VecDeque};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, Sample, SampleFormat};
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use synara_core::app::live_voice::{
    build_live_voice_dial_request, build_voice_summary_prompt, compute_playback_mute_until_ms,
    decode_protocol_server_events, default_live_voice_input_sample_rate,
    default_live_voice_output_sample_rate, encode_gemini_activity_end,
    encode_gemini_activity_start, encode_gemini_audio_chunk, encode_gemini_audio_stream_end,
    encode_gemini_probe_setup, encode_gemini_setup_with_instructions, encode_gemini_tool_response,
    encode_gemini_user_text, encode_openai_audio_append, encode_openai_audio_commit,
    encode_openai_capabilities_get, encode_openai_function_call_output,
    encode_openai_response_cancel, encode_openai_response_create,
    encode_openai_session_update_with_instructions, encode_openai_user_text_frames,
    evaluate_delegate_tool_call, fallback_openai_dialect_for_error_param,
    format_agent_approval_spoken_prompt, format_agent_reply_spoken_prompt_with_detail,
    is_allowed_sample_rate, live_voice_endpoint_origin, normalize_live_voice_id,
    normalize_live_voice_model, normalize_live_voice_room_instructions, scrub_live_voice_error,
    should_close_summary_after_drain, should_flush_playback_on_yield,
    should_transmit_live_voice_mic, validate_live_voice_endpoint, LiveVoiceCapabilities,
    LiveVoiceDelegateDecision, LiveVoiceDelegateDeduplicator, LiveVoiceDelegateKind, LiveVoiceMode,
    LiveVoiceProtocol, LiveVoiceReplyDetail, LiveVoiceServerEvent, LiveVoiceUplinkFramer,
    OpenAiRealtimeDialect, MAX_WS_MESSAGE_BYTES, PLAYBACK_MAX_BUFFERED_SECONDS,
    PLAYBACK_PREBUFFER_MAX_WAIT_MS, PLAYBACK_PREBUFFER_MS, PLAYBACK_TAIL_GUARD_MS,
    SUMMARY_DRAIN_TIMEOUT_MS,
};
use synara_core::app::live_voice_token::{
    validate_bearer_token, LiveVoiceTokenPullOutcome, LiveVoiceTokenSyncState,
};
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};
use tokio::sync::{mpsc as tokio_mpsc, Mutex as TokioMutex};
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::protocol::WebSocketConfig;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use zeroize::Zeroizing;

#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
use keyring::{Entry, Error as KeyringError};

const LIVE_VOICE_KEYRING_SERVICE: &str = "app.synara.desktop.live-voice";
// Retain existing keyring account key so upgraded desktops seamlessly reuse their stored secret.
const LIVE_VOICE_KEYRING_ACCOUNT: &str = "amphion-bearer-token";
const LEVEL_EMIT_INTERVAL: Duration = Duration::from_millis(80);
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(15);
const PROBE_HELLO_TIMEOUT: Duration = Duration::from_secs(6);
const PROBE_CAPABILITIES_TIMEOUT: Duration = Duration::from_millis(1_200);
const TEARDOWN_TIMEOUT: Duration = Duration::from_millis(1_500);
const DOWNLINK_CHANNEL_CAPACITY: usize = 512;

pub const EVENT_LIVE_VOICE_STATE: &str = "synara://live-voice-state";
pub const EVENT_LIVE_VOICE_LEVEL: &str = "synara://live-voice-level";
pub const EVENT_LIVE_VOICE_DELEGATE: &str = "synara://live-voice-delegate";
pub const EVENT_LIVE_VOICE_TRANSCRIPT: &str = "synara://live-voice-transcript";

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceConfigureInput {
    #[serde(default)]
    pub protocol: Option<String>,
    pub endpoint_url: String,
    #[serde(default)]
    pub model: Option<String>,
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
    #[serde(default)]
    pub room_reply_detail: Option<String>,
    #[serde(default)]
    pub room_instructions: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceProbeInput {
    #[serde(default)]
    pub protocol: Option<String>,
    #[serde(default)]
    pub endpoint_url: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub bearer_token: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLiveVoiceProbeDto {
    pub ok: bool,
    pub protocol: String,
    pub capabilities: LiveVoiceCapabilities,
    pub message: String,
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
    pub protocol: String,
    pub endpoint_url: String,
    pub model: String,
    pub voice: String,
    pub mode: String,
    pub ptt_mode: bool,
    pub ptt_mode_locked: bool,
    pub auto_speak_agent_replies: bool,
    pub room_reply_detail: String,
    pub room_instructions: String,
    pub state: String,
    pub ptt_active: bool,
    pub muted: bool,
    pub playback_active: bool,
    pub active_room_id: Option<String>,
    pub active_mode: Option<String>,
    pub last_error: Option<String>,
    pub last_error_mode: Option<String>,
    pub last_error_room_id: Option<String>,
    pub discovered_capabilities: Option<LiveVoiceCapabilities>,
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
    protocol: LiveVoiceProtocol,
    endpoint_url: String,
    model: String,
    voice: String,
    ptt_mode: bool,
    auto_speak_agent_replies: bool,
    room_reply_detail: LiveVoiceReplyDetail,
    room_instructions: String,
}

impl Default for LiveVoiceConfig {
    fn default() -> Self {
        Self {
            protocol: LiveVoiceProtocol::OpenaiRealtime,
            endpoint_url: String::new(),
            model: String::new(),
            voice: String::new(),
            ptt_mode: true,
            auto_speak_agent_replies: false,
            room_reply_detail: LiveVoiceReplyDetail::Balanced,
            room_instructions: String::new(),
        }
    }
}

enum UplinkPacket {
    PttPressed,
    AudioFrame(Vec<u8>),
    PttReleased,
}

enum SessionCommand {
    RawTextFrames(Vec<String>),
    MuteChanged(bool),
    PttModeChanged(bool),
    Fail(String),
    Stop,
}

struct ActiveLiveSession {
    session_gen: u64,
    protocol: LiveVoiceProtocol,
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
    pending_mode: Option<LiveVoiceMode>,
    pending_room_id: Option<String>,
    last_error: Option<String>,
    last_error_mode: Option<String>,
    last_error_room_id: Option<String>,
    active: Option<ActiveLiveSession>,
    /// Cached token presence so `emit_status` never hits OS Keychain IPC under the Mutex.
    has_token_cached: Option<bool>,
    token_sync_state: LiveVoiceTokenSyncState,
    /// Last discovered server capabilities for the currently configured endpoint.
    discovered_capabilities: Option<LiveVoiceCapabilities>,
    discovered_for_endpoint: String,
    #[cfg(test)]
    ephemeral_token: Option<Zeroizing<String>>,
}

pub struct DesktopLiveVoiceState {
    inner: Arc<Mutex<InnerState>>,
    /// Serializes `start`, `stop`, `summarize_text`, and exit/logout teardown.
    lifecycle_lock: Arc<TokioMutex<()>>,
    /// Serializes OS keyring + Matrix E2EE token sync writes.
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
                pending_mode: None,
                pending_room_id: None,
                last_error: None,
                last_error_mode: None,
                last_error_room_id: None,
                active: None,
                has_token_cached: None,
                token_sync_state: LiveVoiceTokenSyncState::None,
                discovered_capabilities: None,
                discovered_for_endpoint: String::new(),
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

    /// Bounded teardown invoked on app quit (`RunEvent::ExitRequested`).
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
            guard.discovered_capabilities = None;
            guard.discovered_for_endpoint.clear();
            guard.pending_mode = None;
            guard.pending_room_id = None;
            guard.last_error = None;
            guard.last_error_mode = None;
            guard.last_error_room_id = None;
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

fn bounded_ws_config() -> WebSocketConfig {
    let mut cfg = WebSocketConfig::default();
    cfg.max_message_size = Some(MAX_WS_MESSAGE_BYTES);
    cfg.max_frame_size = Some(MAX_WS_MESSAGE_BYTES);
    cfg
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

/// Bound keyring secret tying an API key / token to its `(protocol, host:port)` origin
/// so switching protocol or host never leaks a secret to a different endpoint.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct BoundKeyringSecret {
    origin: String,
    token: String,
}

fn parse_keyring_secret(raw: String) -> (Option<String>, Zeroizing<String>) {
    if raw.trim_start().starts_with('{') {
        if let Ok(parsed) = serde_json::from_str::<BoundKeyringSecret>(&raw) {
            let trimmed = parsed.token.trim().to_owned();
            if !trimmed.is_empty() {
                let origin = parsed.origin.trim().to_owned();
                return (
                    (!origin.is_empty()).then_some(origin),
                    Zeroizing::new(trimmed),
                );
            }
        }
    }
    (None, Zeroizing::new(raw))
}

fn probe_keyring_has_token() -> bool {
    load_keyring_secret().is_some()
}

fn load_keyring_secret() -> Option<(Option<String>, Zeroizing<String>)> {
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        if let Ok(entry) = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT) {
            match entry.get_password() {
                Ok(secret) if !secret.trim().is_empty() => {
                    let (origin, tok) = parse_keyring_secret(secret);
                    if !tok.trim().is_empty() {
                        return Some((origin, tok));
                    }
                }
                Ok(_) | Err(KeyringError::NoEntry) | Err(_) => {}
            }
        }
    }
    None
}

/// Load the stored secret ONLY if its bound origin matches `expected_origin`
/// (or it is an unbound legacy pre-v3.16 secret on a non-Gemini endpoint).
fn load_keyring_token_for_origin(expected_origin: Option<&str>) -> Option<Zeroizing<String>> {
    let expected = expected_origin?;
    let (bound_origin, token) = load_keyring_secret()?;
    match bound_origin.as_deref() {
        Some(bound) if bound == expected => Some(token),
        Some(_) => None,
        // Legacy unbound secrets predating v3.16 must never be sent to Gemini Live.
        None if expected.starts_with("gemini_live|") => None,
        None => Some(token),
    }
}

fn save_keyring_token(token: &str, origin: Option<&str>) -> Result<(), String> {
    let trimmed = token.trim();
    if trimmed.is_empty() {
        return Ok(());
    }
    let payload = if let Some(orig) = origin.filter(|s| !s.is_empty()) {
        Zeroizing::new(
            serde_json::to_string(&BoundKeyringSecret {
                origin: orig.to_owned(),
                token: trimmed.to_owned(),
            })
            .map_err(|_| "Could not encode Live Voice token.".to_owned())?,
        )
    } else {
        Zeroizing::new(trimmed.to_owned())
    };
    #[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
    {
        let entry = Entry::new(LIVE_VOICE_KEYRING_SERVICE, LIVE_VOICE_KEYRING_ACCOUNT)
            .map_err(|_| "Could not access OS keyring for Live Voice token.".to_owned())?;
        entry
            .set_password(payload.as_str())
            .map_err(|_| "Could not save Live Voice token to OS keyring.".to_owned())?;
        Ok(())
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux", target_os = "windows")))]
    {
        let _ = payload;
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
    let (
        effective_ptt_mode,
        ptt_mode_locked,
        ptt_active,
        muted,
        playback_active,
        active_room_id,
        active_mode,
    ) = match &inner.active {
        Some(session) => (
            session.ptt_mode.load(Ordering::Relaxed),
            session.protocol == LiveVoiceProtocol::GeminiLive,
            session.ptt_active.load(Ordering::Relaxed),
            session.muted.load(Ordering::Relaxed),
            is_playback_active(session),
            (!session.room_id.is_empty()).then(|| session.room_id.clone()),
            Some(session.mode.as_str().to_owned()),
        ),
        None => (
            inner.config.ptt_mode,
            false,
            false,
            false,
            false,
            if inner.lifecycle == "connecting" {
                inner.pending_room_id.clone()
            } else {
                None
            },
            if inner.lifecycle == "connecting" {
                inner.pending_mode.map(|m| m.as_str().to_owned())
            } else {
                None
            },
        ),
    };
    let discovered_capabilities = if inner.discovered_for_endpoint == inner.config.endpoint_url {
        inner.discovered_capabilities.clone()
    } else {
        None
    };
    DesktopLiveVoiceStatusDto {
        configured: !inner.config.endpoint_url.is_empty(),
        has_token,
        token_sync_state: token_sync_state.as_str().to_owned(),
        protocol: inner.config.protocol.as_str().to_owned(),
        endpoint_url: inner.config.endpoint_url.clone(),
        model: inner.config.model.clone(),
        voice: inner.config.voice.clone(),
        mode: LiveVoiceMode::Delegation.as_str().to_owned(),
        ptt_mode: effective_ptt_mode,
        ptt_mode_locked,
        auto_speak_agent_replies: inner.config.auto_speak_agent_replies,
        room_reply_detail: inner.config.room_reply_detail.as_str().to_owned(),
        room_instructions: inner.config.room_instructions.clone(),
        state: inner.lifecycle.clone(),
        ptt_active,
        muted,
        playback_active,
        active_room_id,
        active_mode,
        last_error: inner.last_error.clone(),
        last_error_mode: inner.last_error_mode.clone(),
        last_error_room_id: inner.last_error_room_id.clone(),
        discovered_capabilities,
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
    let current_origin = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        live_voice_endpoint_origin(guard.config.protocol, &guard.config.endpoint_url)
    };
    if let Ok(outcome) = core.live_voice_token_pull().await {
        match outcome {
            LiveVoiceTokenPullOutcome::Token { token, .. } => {
                let origin_for_save = current_origin.clone();
                let save_ok = tokio::task::spawn_blocking(move || {
                    save_keyring_token(token.as_str(), origin_for_save.as_deref())
                })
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
                let origin_for_load = current_origin.clone();
                let local = tokio::task::spawn_blocking(move || {
                    load_keyring_token_for_origin(origin_for_load.as_deref())
                })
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
            LiveVoiceTokenPullOutcome::Unchanged => {}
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
        let error_mode = guard
            .active
            .as_ref()
            .map(|s| s.mode.as_str().to_owned())
            .or_else(|| guard.pending_mode.map(|m| m.as_str().to_owned()));
        let error_room_id = guard
            .active
            .as_ref()
            .and_then(|s| (!s.room_id.is_empty()).then(|| s.room_id.clone()))
            .or_else(|| guard.pending_room_id.clone());
        guard.lifecycle = "error".to_owned();
        guard.last_error = Some(message);
        guard.last_error_mode = error_mode;
        guard.last_error_room_id = error_room_id;
        guard.pending_mode = None;
        guard.pending_room_id = None;
    }
    emit_status(app, inner);
}

fn build_ws_request(
    protocol: LiveVoiceProtocol,
    endpoint_url: &str,
    model: &str,
    token: Option<&Zeroizing<String>>,
) -> Result<tokio_tungstenite::tungstenite::http::Request<()>, String> {
    let raw_token = token.map(|t| t.as_str());
    let dial = build_live_voice_dial_request(protocol, endpoint_url, Some(model), raw_token)
        .map_err(|e| e.user_message().to_owned())?;
    let mut req = dial.dial_url.into_client_request().map_err(|e| {
        scrub_live_voice_error(&format!("Invalid WebSocket request URL: {e}"), raw_token)
    })?;
    if let Some(auth) = dial.authorization_header {
        let header_val = HeaderValue::from_str(&auth)
            .map_err(|_| "Access token contains invalid HTTP header characters.".to_owned())?;
        req.headers_mut().insert("Authorization", header_val);
    }
    Ok(req)
}

// MARK: - Anti-Aliasing Low-Pass Filter & Resampler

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
        let q = std::f64::consts::FRAC_1_SQRT_2;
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

    pub(crate) fn input_rate(&self) -> u32 {
        self.input_rate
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

// MARK: - Audio Threads (Capture & Playback)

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

fn send_uplink_ordered(
    tx: &tokio_mpsc::Sender<UplinkPacket>,
    mut packet: UplinkPacket,
    stop_flag: &AtomicBool,
) -> bool {
    let deadline = Instant::now() + Duration::from_millis(500);
    while !stop_flag.load(Ordering::Relaxed) {
        match tx.try_send(packet) {
            Ok(()) => return true,
            Err(tokio_mpsc::error::TrySendError::Full(returned)) => {
                packet = returned;
                if Instant::now() >= deadline {
                    return false;
                }
                thread::sleep(Duration::from_millis(2));
            }
            Err(tokio_mpsc::error::TrySendError::Closed(_)) => return false,
        }
    }
    false
}

#[allow(clippy::too_many_arguments)]
fn spawn_capture_thread(
    app: AppHandle,
    inner: Arc<Mutex<InnerState>>,
    capture_mic: bool,
    target_input_rate: u32,
    session_start: Instant,
    stop_flag: Arc<AtomicBool>,
    ptt_mode: Arc<AtomicBool>,
    ptt_active: Arc<AtomicBool>,
    muted: Arc<AtomicBool>,
    playback_until_mono_ms: Arc<AtomicU64>,
    playback_buffered_samples: Arc<AtomicUsize>,
    uplink_tx: tokio_mpsc::Sender<UplinkPacket>,
    cmd_tx: tokio_mpsc::UnboundedSender<SessionCommand>,
) -> thread::JoinHandle<()> {
    thread::Builder::new()
        .name("synara-live-voice-capture".to_owned())
        .spawn(move || {
            if !capture_mic {
                // Mic-free QA / Voice Summary session: only track playback transitions.
                let mut last_pb_state = false;
                while !stop_flag.load(Ordering::Relaxed) {
                    let now_mono = elapsed_mono_ms(session_start);
                    let pb = now_mono < playback_until_mono_ms.load(Ordering::Relaxed)
                        || playback_buffered_samples.load(Ordering::Relaxed) > 0;
                    if pb != last_pb_state {
                        last_pb_state = pb;
                        emit_status(&app, &inner);
                    }
                    thread::sleep(Duration::from_millis(50));
                }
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

            let mut resampler = MonoPcmResampler::new(sample_rate, target_input_rate);
            let mut framer = LiveVoiceUplinkFramer::for_sample_rate(target_input_rate);
            let mut drained_in = Vec::with_capacity(4096);
            let mut resampled = Vec::with_capacity(4096);
            let mut pcm_bytes = Vec::with_capacity(8192);
            let mut last_level_emit = Instant::now();
            let mut last_pb_state = false;
            let mut prev_ptt_active = false;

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

                // Strictly ordered FIFO on one channel:
                // Rising edge -> PttPressed before any audio;
                // Falling edge -> flush tail before PttReleased.
                if ptt_mode_now && !prev_ptt_active && ptt {
                    let _ = send_uplink_ordered(&uplink_tx, UplinkPacket::PttPressed, &stop_flag);
                } else if ptt_mode_now && prev_ptt_active && !ptt {
                    if let Some(tail) = framer.flush_remaining() {
                        let _ = send_uplink_ordered(
                            &uplink_tx,
                            UplinkPacket::AudioFrame(tail),
                            &stop_flag,
                        );
                    }
                    let _ = send_uplink_ordered(&uplink_tx, UplinkPacket::PttReleased, &stop_flag);
                }
                prev_ptt_active = ptt;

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
                    resampled.clear();
                    resampler.push(&drained_in, &mut resampled);
                    if !resampled.is_empty() {
                        f32_to_pcm16_le_into(&resampled, &mut pcm_bytes);
                        let frames = framer.push_pcm16(&pcm_bytes, transmit_mic);
                        for frame in frames {
                            let _ = uplink_tx.try_send(UplinkPacket::AudioFrame(frame));
                        }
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

enum DownlinkMsg {
    Audio {
        pcm_bytes: Vec<u8>,
        sample_rate: u32,
    },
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
    /// flushed so the consumer drops stale pre-barge-in audio without affecting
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
    initial_output_rate: u32,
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
                .max(48_000 * (PLAYBACK_MAX_BUFFERED_SECONDS as usize));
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

            let mut resampler = MonoPcmResampler::new(initial_output_rate, out_rate);
            let mut mono_in = Vec::with_capacity(8192);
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
                    // Fallback flush when downlink_tx was full on barge-in: drain stale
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
                    Ok(DownlinkMsg::Audio {
                        pcm_bytes,
                        sample_rate: chunk_rate,
                    }) => {
                        if pcm_bytes.is_empty() {
                            continue;
                        }
                        if is_allowed_sample_rate(chunk_rate)
                            && chunk_rate != resampler.input_rate()
                        {
                            resampler = MonoPcmResampler::new(chunk_rate, out_rate);
                        }
                        pcm16_le_to_f32_into(&pcm_bytes, &mut mono_in);
                        scratch.clear();
                        resampler.push(&mono_in, &mut scratch);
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
                // elapses so brief replies never stall waiting for 320 ms of audio.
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
        guard.pending_mode = None;
        guard.pending_room_id = None;
        guard.last_error = None;
        guard.last_error_mode = None;
        guard.last_error_room_id = None;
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

    let (protocol, endpoint_url, model, voice, ptt_mode, room_instructions) = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        if guard.config.endpoint_url.is_empty() {
            return Err(
                "Live voice endpoint is not configured. Configure it in Settings → Voice."
                    .to_owned(),
            );
        }
        let resolved_voice = match voice_override {
            Some(v) => normalize_live_voice_id(Some(v)),
            None => guard.config.voice.clone(),
        };
        guard.lifecycle = "connecting".to_owned();
        guard.pending_mode = Some(mode);
        guard.pending_room_id = (!room_id.is_empty()).then(|| room_id.clone());
        guard.last_error = None;
        guard.last_error_mode = None;
        guard.last_error_room_id = None;
        (
            guard.config.protocol,
            guard.config.endpoint_url.clone(),
            guard.config.model.clone(),
            resolved_voice,
            guard.config.ptt_mode,
            guard.config.room_instructions.clone(),
        )
    };
    emit_status(&app, &state.inner);

    let expected_origin = live_voice_endpoint_origin(protocol, &endpoint_url);
    let token = {
        let _token_guard = state.token_sync_lock.lock().await;
        let orig = expected_origin.clone();
        tokio::task::spawn_blocking(move || load_keyring_token_for_origin(orig.as_deref()))
            .await
            .ok()
            .flatten()
    };
    let raw_token = token.as_ref().map(|t| t.as_str());

    let ws_req = match build_ws_request(protocol, &endpoint_url, &model, token.as_ref()) {
        Ok(req) => req,
        Err(err) => {
            set_error_state(&app, &state.inner, err.clone());
            return Err(err);
        }
    };

    let (mut ws_stream, _) = match tokio::time::timeout(
        HANDSHAKE_TIMEOUT,
        tokio_tungstenite::connect_async_with_config(ws_req, Some(bounded_ws_config()), false),
    )
    .await
    {
        Ok(Ok(conn)) => conn,
        Ok(Err(e)) => {
            let msg = scrub_live_voice_error(
                &format!("Could not connect to live voice endpoint: {e}"),
                raw_token,
            );
            set_error_state(&app, &state.inner, msg.clone());
            return Err(msg);
        }
        Err(_) => {
            let msg = "Timed out connecting to live voice endpoint.".to_owned();
            set_error_state(&app, &state.inner, msg.clone());
            return Err(msg);
        }
    };

    // Protocol-specific handshake & capability negotiation.
    let mut active_dialect = OpenAiRealtimeDialect::Ga;
    let mut input_sample_rate = default_live_voice_input_sample_rate(protocol);
    let mut output_sample_rate = default_live_voice_output_sample_rate(protocol);
    let handshake_deadline = Instant::now() + HANDSHAKE_TIMEOUT;

    match protocol {
        LiveVoiceProtocol::OpenaiRealtime => {
            // 1. Wait for `session.created` to detect dialect (GA / xAI / Beta) and rates.
            let mut got_created = false;
            while !got_created {
                let remaining = handshake_deadline.saturating_duration_since(Instant::now());
                if remaining.is_zero() {
                    let msg = "Timed out waiting for session.created.".to_owned();
                    set_error_state(&app, &state.inner, msg.clone());
                    return Err(msg);
                }
                match tokio::time::timeout(remaining, ws_stream.next()).await {
                    Ok(Some(Ok(WsMessage::Ping(p)))) => {
                        let _ = ws_stream.send(WsMessage::Pong(p)).await;
                    }
                    Ok(Some(Ok(WsMessage::Text(raw)))) => {
                        for ev in decode_protocol_server_events(
                            protocol,
                            &endpoint_url,
                            &raw,
                            output_sample_rate,
                        ) {
                            match ev {
                                LiveVoiceServerEvent::SessionCreated {
                                    dialect,
                                    capabilities,
                                } => {
                                    if let Some(d) = dialect {
                                        active_dialect = d;
                                    }
                                    if let Some(r) = capabilities.input_sample_rate {
                                        input_sample_rate = r;
                                    }
                                    if let Some(r) = capabilities.output_sample_rate {
                                        output_sample_rate = r;
                                    }
                                    if !capabilities.voices.is_empty()
                                        || capabilities.model.is_some()
                                    {
                                        let mut guard =
                                            state.inner.lock().unwrap_or_else(|p| p.into_inner());
                                        guard.discovered_for_endpoint = endpoint_url.clone();
                                        guard.discovered_capabilities = Some(capabilities);
                                    }
                                    got_created = true;
                                    break;
                                }
                                LiveVoiceServerEvent::Error { message, .. } => {
                                    let msg = scrub_live_voice_error(&message, raw_token);
                                    set_error_state(&app, &state.inner, msg.clone());
                                    return Err(msg);
                                }
                                _ => {}
                            }
                        }
                    }
                    Ok(Some(Ok(WsMessage::Close(frame)))) => {
                        let reason = frame
                            .as_ref()
                            .map(|f| f.reason.trim())
                            .filter(|r| !r.is_empty())
                            .map(|r| scrub_live_voice_error(r, raw_token))
                            .unwrap_or_else(|| {
                                "Live voice server closed before session.created.".to_owned()
                            });
                        set_error_state(&app, &state.inner, reason.clone());
                        return Err(reason);
                    }
                    Ok(None) => {
                        let msg = "Live voice server closed before session.created.".to_owned();
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Ok(Some(Err(e))) => {
                        let msg = scrub_live_voice_error(
                            &format!("Live voice handshake failed: {e}"),
                            raw_token,
                        );
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Err(_) => {
                        let msg = "Timed out waiting for session.created.".to_owned();
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Ok(Some(Ok(_))) => {}
                }
            }

            // 2. Send `session.update` matching the detected dialect; allow one fallback flip.
            let mut flipped_once = false;
            let update_payload = encode_openai_session_update_with_instructions(
                active_dialect,
                mode,
                &voice,
                ptt_mode,
                input_sample_rate,
                output_sample_rate,
                Some(room_instructions.as_str()),
            );
            if let Err(e) = ws_stream.send(WsMessage::Text(update_payload.into())).await {
                let msg = scrub_live_voice_error(
                    &format!("Failed sending session.update: {e}"),
                    raw_token,
                );
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }

            loop {
                let remaining = handshake_deadline.saturating_duration_since(Instant::now());
                if remaining.is_zero() {
                    let msg = "Timed out waiting for session.updated.".to_owned();
                    set_error_state(&app, &state.inner, msg.clone());
                    return Err(msg);
                }
                match tokio::time::timeout(remaining, ws_stream.next()).await {
                    Ok(Some(Ok(WsMessage::Ping(p)))) => {
                        let _ = ws_stream.send(WsMessage::Pong(p)).await;
                    }
                    Ok(Some(Ok(WsMessage::Text(raw)))) => {
                        let mut updated = false;
                        for ev in decode_protocol_server_events(
                            protocol,
                            &endpoint_url,
                            &raw,
                            output_sample_rate,
                        ) {
                            match ev {
                                LiveVoiceServerEvent::Capabilities { capabilities } => {
                                    if let Some(r) = capabilities.input_sample_rate {
                                        input_sample_rate = r;
                                    }
                                    if let Some(r) = capabilities.output_sample_rate {
                                        output_sample_rate = r;
                                    }
                                    if !capabilities.voices.is_empty()
                                        || capabilities.model.is_some()
                                    {
                                        let mut guard =
                                            state.inner.lock().unwrap_or_else(|p| p.into_inner());
                                        guard.discovered_for_endpoint = endpoint_url.clone();
                                        guard.discovered_capabilities = Some(capabilities);
                                    }
                                }
                                LiveVoiceServerEvent::SessionUpdated => {
                                    updated = true;
                                    break;
                                }
                                LiveVoiceServerEvent::Error { param, message, .. } => {
                                    if !flipped_once {
                                        if let Some(next_dialect) =
                                            fallback_openai_dialect_for_error_param(
                                                active_dialect,
                                                param.as_deref(),
                                            )
                                        {
                                            flipped_once = true;
                                            active_dialect = next_dialect;
                                            let retry =
                                                encode_openai_session_update_with_instructions(
                                                    active_dialect,
                                                    mode,
                                                    &voice,
                                                    ptt_mode,
                                                    input_sample_rate,
                                                    output_sample_rate,
                                                    Some(room_instructions.as_str()),
                                                );
                                            if let Err(e) =
                                                ws_stream.send(WsMessage::Text(retry.into())).await
                                            {
                                                let msg = scrub_live_voice_error(
                                                    &format!(
                                                        "Failed resending session.update: {e}"
                                                    ),
                                                    raw_token,
                                                );
                                                set_error_state(&app, &state.inner, msg.clone());
                                                return Err(msg);
                                            }
                                            continue;
                                        }
                                    }
                                    let msg = scrub_live_voice_error(&message, raw_token);
                                    set_error_state(&app, &state.inner, msg.clone());
                                    return Err(msg);
                                }
                                _ => {}
                            }
                        }
                        if updated {
                            break;
                        }
                    }
                    Ok(Some(Ok(WsMessage::Close(frame)))) => {
                        let reason = frame
                            .as_ref()
                            .map(|f| f.reason.trim())
                            .filter(|r| !r.is_empty())
                            .map(|r| scrub_live_voice_error(r, raw_token))
                            .unwrap_or_else(|| {
                                "Live voice server closed before session.updated.".to_owned()
                            });
                        set_error_state(&app, &state.inner, reason.clone());
                        return Err(reason);
                    }
                    Ok(None) => {
                        let msg = "Live voice server closed before session.updated.".to_owned();
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Ok(Some(Err(e))) => {
                        let msg = scrub_live_voice_error(
                            &format!("Live voice setup failed: {e}"),
                            raw_token,
                        );
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Err(_) => {
                        let msg = "Timed out waiting for session.updated.".to_owned();
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Ok(Some(Ok(_))) => {}
                }
            }
        }
        LiveVoiceProtocol::GeminiLive => {
            let setup_payload = encode_gemini_setup_with_instructions(
                mode,
                &model,
                &voice,
                ptt_mode,
                Some(room_instructions.as_str()),
            );
            if let Err(e) = ws_stream.send(WsMessage::Text(setup_payload.into())).await {
                let msg = scrub_live_voice_error(
                    &format!("Failed sending Gemini Live setup: {e}"),
                    raw_token,
                );
                set_error_state(&app, &state.inner, msg.clone());
                return Err(msg);
            }
            loop {
                let remaining = handshake_deadline.saturating_duration_since(Instant::now());
                if remaining.is_zero() {
                    let msg = "Timed out waiting for Gemini Live setupComplete.".to_owned();
                    set_error_state(&app, &state.inner, msg.clone());
                    return Err(msg);
                }
                match tokio::time::timeout(remaining, ws_stream.next()).await {
                    Ok(Some(Ok(WsMessage::Ping(p)))) => {
                        let _ = ws_stream.send(WsMessage::Pong(p)).await;
                    }
                    Ok(Some(Ok(WsMessage::Text(raw)))) => {
                        let mut ready = false;
                        for ev in decode_protocol_server_events(
                            protocol,
                            &endpoint_url,
                            &raw,
                            output_sample_rate,
                        ) {
                            match ev {
                                LiveVoiceServerEvent::SessionCreated { capabilities, .. } => {
                                    if !capabilities.voices.is_empty()
                                        || capabilities.model.is_some()
                                    {
                                        let mut guard =
                                            state.inner.lock().unwrap_or_else(|p| p.into_inner());
                                        guard.discovered_for_endpoint = endpoint_url.clone();
                                        guard.discovered_capabilities = Some(capabilities);
                                    }
                                    ready = true;
                                    break;
                                }
                                LiveVoiceServerEvent::Error { message, .. } => {
                                    let msg = scrub_live_voice_error(&message, raw_token);
                                    set_error_state(&app, &state.inner, msg.clone());
                                    return Err(msg);
                                }
                                _ => {}
                            }
                        }
                        if ready {
                            break;
                        }
                    }
                    Ok(Some(Ok(WsMessage::Close(frame)))) => {
                        let reason = frame
                            .as_ref()
                            .map(|f| f.reason.trim())
                            .filter(|r| !r.is_empty())
                            .map(|r| scrub_live_voice_error(r, raw_token))
                            .unwrap_or_else(|| {
                                "Gemini Live server closed before setupComplete.".to_owned()
                            });
                        set_error_state(&app, &state.inner, reason.clone());
                        return Err(reason);
                    }
                    Ok(None) => {
                        let msg = "Gemini Live server closed before setupComplete.".to_owned();
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Ok(Some(Err(e))) => {
                        let msg = scrub_live_voice_error(
                            &format!("Gemini Live handshake failed: {e}"),
                            raw_token,
                        );
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Err(_) => {
                        let msg = "Timed out waiting for Gemini Live setupComplete.".to_owned();
                        set_error_state(&app, &state.inner, msg.clone());
                        return Err(msg);
                    }
                    Ok(Some(Ok(_))) => {}
                }
            }
        }
    }

    if let Some(prompt_text) = initial_user_text {
        let frames: Vec<String> = match protocol {
            LiveVoiceProtocol::OpenaiRealtime => encode_openai_user_text_frames(&prompt_text, true),
            LiveVoiceProtocol::GeminiLive => {
                encode_gemini_user_text(&prompt_text).into_iter().collect()
            }
        };
        for frame in frames {
            if let Err(e) = ws_stream.send(WsMessage::Text(frame.into())).await {
                let msg = scrub_live_voice_error(
                    &format!("Failed sending summary input: {e}"),
                    raw_token,
                );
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
    let (uplink_tx, mut uplink_rx) = tokio_mpsc::channel::<UplinkPacket>(64);
    let (downlink_tx, downlink_rx) =
        std::sync::mpsc::sync_channel::<DownlinkMsg>(DOWNLINK_CHANNEL_CAPACITY);

    let capture_handle = spawn_capture_thread(
        app.clone(),
        Arc::clone(&state.inner),
        capture_mic,
        input_sample_rate,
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
        output_sample_rate,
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
    let endpoint_url_task = endpoint_url.clone();
    let voice_task = voice.clone();
    let stop_task = Arc::clone(&stop_flag);
    let flush_task = Arc::clone(&flush_flag);
    let ptt_active_task = Arc::clone(&ptt_active);
    let buffered_task = Arc::clone(&playback_buffered_samples);
    let pb_until_task = Arc::clone(&playback_until_mono_ms);
    let token_for_scrub = token.clone();

    let ws_handle = tokio::spawn(async move {
        let (mut ws_sink, mut ws_rx) = ws_stream.split();
        let mut session_err: Option<String> = None;
        let mut dedupe = LiveVoiceDelegateDeduplicator::new();
        let mut draining_summary_since_mono_ms: Option<u64> = None;
        let mut last_audio_rx_mono_ms: u64 = 0;
        let mut drain_interval = tokio::time::interval(Duration::from_millis(80));
        drain_interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

        let mut pending_commit_response = false;
        let mut pending_openai_tool_outputs: Vec<String> = Vec::new();
        let mut cancelled_gemini_call_ids: HashSet<String> = HashSet::new();
        let mut ptt_mode_live = ptt_mode;
        let mut output_sample_rate = output_sample_rate;
        // Gemini Live fixes automaticActivityDetection in the initial `setup` frame.
        let gemini_vad_disabled = ptt_mode || mode == LiveVoiceMode::Qa;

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
                        let _ = ws_sink.close().await;
                        break;
                    }
                }
                cmd = cmd_rx.recv() => {
                    match cmd {
                        Some(SessionCommand::RawTextFrames(frames)) => {
                            let mut failed = false;
                            for payload in frames {
                                if ws_sink.send(WsMessage::Text(payload.into())).await.is_err() {
                                    failed = true;
                                    break;
                                }
                            }
                            if failed {
                                break;
                            }
                        }
                        Some(SessionCommand::MuteChanged(now_muted)) => {
                            if now_muted
                                && protocol == LiveVoiceProtocol::GeminiLive
                                && !gemini_vad_disabled
                            {
                                let _ = ws_sink
                                    .send(WsMessage::Text(encode_gemini_audio_stream_end().into()))
                                    .await;
                            }
                        }
                        Some(SessionCommand::PttModeChanged(next_ptt_mode)) => {
                            ptt_mode_live = next_ptt_mode;
                            if protocol == LiveVoiceProtocol::OpenaiRealtime {
                                let update = encode_openai_session_update_with_instructions(
                                    active_dialect,
                                    mode,
                                    &voice_task,
                                    ptt_mode_live,
                                    input_sample_rate,
                                    output_sample_rate,
                                    Some(room_instructions.as_str()),
                                );
                                let _ = ws_sink.send(WsMessage::Text(update.into())).await;
                            }
                        }
                        Some(SessionCommand::Fail(msg)) => {
                            session_err = Some(msg);
                            let _ = ws_sink.close().await;
                            break;
                        }
                        Some(SessionCommand::Stop) | None => {
                            let _ = ws_sink.close().await;
                            break;
                        }
                    }
                }
                maybe_pkt = uplink_rx.recv() => {
                    match maybe_pkt {
                        Some(UplinkPacket::PttPressed) => {
                            let was_playing = buffered_task.load(Ordering::Relaxed) > 0
                                || elapsed_mono_ms(session_start) < pb_until_task.load(Ordering::Relaxed);
                            if was_playing {
                                pb_until_task.store(0, Ordering::Relaxed);
                                if downlink_tx.try_send(DownlinkMsg::Flush).is_err() {
                                    flush_task.store(true, Ordering::Release);
                                }
                                if protocol == LiveVoiceProtocol::OpenaiRealtime {
                                    let _ = ws_sink
                                        .send(WsMessage::Text(encode_openai_response_cancel().into()))
                                        .await;
                                }
                            }
                            if protocol == LiveVoiceProtocol::GeminiLive
                                && gemini_vad_disabled
                                && ws_sink
                                    .send(WsMessage::Text(encode_gemini_activity_start().into()))
                                    .await
                                    .is_err()
                            {
                                break;
                            }
                        }
                        Some(UplinkPacket::AudioFrame(frame)) => {
                            let text_frame = match protocol {
                                LiveVoiceProtocol::OpenaiRealtime => encode_openai_audio_append(&frame),
                                LiveVoiceProtocol::GeminiLive => encode_gemini_audio_chunk(&frame, input_sample_rate),
                            };
                            if ws_sink.send(WsMessage::Text(text_frame.into())).await.is_err() {
                                break;
                            }
                        }
                        Some(UplinkPacket::PttReleased) => {
                            match protocol {
                                LiveVoiceProtocol::OpenaiRealtime => {
                                    if ptt_mode_live {
                                        pending_commit_response = true;
                                        if ws_sink
                                            .send(WsMessage::Text(encode_openai_audio_commit().into()))
                                            .await
                                            .is_err()
                                        {
                                            break;
                                        }
                                    }
                                }
                                LiveVoiceProtocol::GeminiLive => {
                                    if gemini_vad_disabled
                                        && ws_sink
                                            .send(WsMessage::Text(encode_gemini_activity_end().into()))
                                            .await
                                            .is_err()
                                    {
                                        break;
                                    }
                                }
                            }
                        }
                        None => break,
                    }
                }
                incoming = ws_rx.next() => {
                    match incoming {
                        Some(Ok(WsMessage::Ping(payload))) => {
                            let _ = ws_sink.send(WsMessage::Pong(payload)).await;
                        }
                        Some(Ok(WsMessage::Text(raw))) => {
                            let events = decode_protocol_server_events(
                                protocol,
                                &endpoint_url_task,
                                &raw,
                                output_sample_rate,
                            );
                            let mut fatal_break = false;
                            for event in events {
                                match event {
                                    LiveVoiceServerEvent::InputCommitted => {
                                        if pending_commit_response {
                                            pending_commit_response = false;
                                            let _ = ws_sink
                                                .send(WsMessage::Text(
                                                    encode_openai_response_create(false).into(),
                                                ))
                                                .await;
                                        }
                                    }
                                    LiveVoiceServerEvent::SpeechStarted => {
                                        if should_flush_playback_on_yield(
                                            ptt_mode_live,
                                            ptt_active_task.load(Ordering::Relaxed),
                                        ) {
                                            pb_until_task.store(0, Ordering::Relaxed);
                                            if downlink_tx.try_send(DownlinkMsg::Flush).is_err() {
                                                flush_task.store(true, Ordering::Release);
                                            }
                                        }
                                    }
                                    LiveVoiceServerEvent::AudioDelta { pcm16_le, sample_rate } => {
                                        last_audio_rx_mono_ms = elapsed_mono_ms(session_start);
                                        let _ = downlink_tx.try_send(DownlinkMsg::Audio {
                                            pcm_bytes: pcm16_le,
                                            sample_rate,
                                        });
                                    }
                                    LiveVoiceServerEvent::TranscriptDelta { delta } => {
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
                                    LiveVoiceServerEvent::ResponseDone { cancelled, status } => {
                                        if cancelled
                                            && should_flush_playback_on_yield(
                                                ptt_mode_live,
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
                                                reason: status,
                                                final_text: None,
                                            },
                                        );
                                        // Flush any queued OpenAI function_call_outputs AFTER response.done.
                                        // Skip `response.create` when `cancelled` so we do not talk over barge-in.
                                        if protocol == LiveVoiceProtocol::OpenaiRealtime
                                            && !pending_openai_tool_outputs.is_empty()
                                        {
                                            let outputs = std::mem::take(&mut pending_openai_tool_outputs);
                                            for output_frame in outputs {
                                                let _ = ws_sink
                                                    .send(WsMessage::Text(output_frame.into()))
                                                    .await;
                                            }
                                            if !cancelled {
                                                let _ = ws_sink
                                                    .send(WsMessage::Text(
                                                        encode_openai_response_create(true).into(),
                                                    ))
                                                    .await;
                                            }
                                        }
                                        if auto_close_after_reply
                                            && draining_summary_since_mono_ms.is_none()
                                        {
                                            draining_summary_since_mono_ms =
                                                Some(elapsed_mono_ms(session_start));
                                        }
                                    }
                                    LiveVoiceServerEvent::ToolCallCancelled { ids } => {
                                        for id in ids {
                                            cancelled_gemini_call_ids.insert(id);
                                        }
                                    }
                                    LiveVoiceServerEvent::ToolCall { name, call_id, arguments_json } => {
                                        if protocol == LiveVoiceProtocol::GeminiLive
                                            && cancelled_gemini_call_ids.remove(&call_id)
                                        {
                                            continue;
                                        }
                                        let (status_str, msg_str) = if mode != LiveVoiceMode::Delegation {
                                            let msg = if mode == LiveVoiceMode::General {
                                                "Room delegation is unavailable in General Live Voice mode."
                                            } else {
                                                "Tools are disabled in Voice Summary mode."
                                            };
                                            ("rejected", msg)
                                        } else {
                                            let decision = evaluate_delegate_tool_call(
                                                &room_id_task,
                                                &name,
                                                Some(call_id.as_str()).filter(|s| !s.is_empty()),
                                                &arguments_json,
                                            );
                                            let now_ms = elapsed_mono_ms(session_start);
                                            match decision {
                                                LiveVoiceDelegateDecision::SendTask { room_id, text, call_id: cid } => {
                                                    if dedupe.accept(now_ms, &room_id, LiveVoiceDelegateKind::Task, &text) {
                                                        let _ = app_task.emit_to(
                                                            "main",
                                                            EVENT_LIVE_VOICE_DELEGATE,
                                                            LiveVoiceDelegatePayload {
                                                                room_id,
                                                                kind: "task".to_owned(),
                                                                text,
                                                                call_id: cid,
                                                            },
                                                        );
                                                        ("dispatched", "Posted to the Matrix room for the room agent. Briefly confirm what you sent and wait for their reply without answering on their behalf.")
                                                    } else {
                                                        ("duplicate", "Already sent that request to the room.")
                                                    }
                                                }
                                                LiveVoiceDelegateDecision::SteerTask { room_id, text, call_id: cid } => {
                                                    if dedupe.accept(now_ms, &room_id, LiveVoiceDelegateKind::Interrupt, &text) {
                                                        let _ = app_task.emit_to(
                                                            "main",
                                                            EVENT_LIVE_VOICE_DELEGATE,
                                                            LiveVoiceDelegatePayload {
                                                                room_id,
                                                                kind: "interrupt".to_owned(),
                                                                text,
                                                                call_id: cid,
                                                            },
                                                        );
                                                        ("dispatched", "Posted follow-up to the Matrix room for the room agent. Confirm briefly and wait for their reply.")
                                                    } else {
                                                        ("duplicate", "Already sent that follow-up to the room.")
                                                    }
                                                }
                                                LiveVoiceDelegateDecision::CancelTurn { room_id, call_id: cid } => {
                                                    if dedupe.accept(now_ms, &room_id, LiveVoiceDelegateKind::Cancel, "") {
                                                        let _ = app_task.emit_to(
                                                            "main",
                                                            EVENT_LIVE_VOICE_DELEGATE,
                                                            LiveVoiceDelegatePayload {
                                                                room_id,
                                                                kind: "cancel".to_owned(),
                                                                text: String::new(),
                                                                call_id: cid,
                                                            },
                                                        );
                                                        ("dispatched", "Posted stop request to the Matrix room for the room agent. Confirm briefly.")
                                                    } else {
                                                        ("duplicate", "Cancel request already sent.")
                                                    }
                                                }
                                                LiveVoiceDelegateDecision::BlockedCommand { .. } => {
                                                    ("rejected", "Slash and bang chat commands cannot be run by voice. Ask the user to confirm or type them on screen.")
                                                }
                                                LiveVoiceDelegateDecision::Ignored => {
                                                    ("ignored", "Unsupported tool call.")
                                                }
                                            }
                                        };

                                        if !call_id.is_empty() {
                                            match protocol {
                                                LiveVoiceProtocol::OpenaiRealtime => {
                                                    pending_openai_tool_outputs.push(
                                                        encode_openai_function_call_output(
                                                            &call_id,
                                                            status_str,
                                                            msg_str,
                                                        ),
                                                    );
                                                }
                                                LiveVoiceProtocol::GeminiLive => {
                                                    let resp = encode_gemini_tool_response(
                                                        &call_id,
                                                        &name,
                                                        status_str,
                                                        msg_str,
                                                    );
                                                    let _ = ws_sink
                                                        .send(WsMessage::Text(resp.into()))
                                                        .await;
                                                }
                                            }
                                        }
                                    }
                                    LiveVoiceServerEvent::Error {
                                        message,
                                        non_fatal,
                                        commit_empty,
                                        ..
                                    } => {
                                        if non_fatal {
                                            if commit_empty {
                                                pending_commit_response = false;
                                            }
                                        } else {
                                            session_err = Some(scrub_live_voice_error(
                                                &message,
                                                token_for_scrub.as_ref().map(|t| t.as_str()),
                                            ));
                                            fatal_break = true;
                                            break;
                                        }
                                    }
                                    LiveVoiceServerEvent::Capabilities { capabilities } => {
                                        if let Some(r) = capabilities.output_sample_rate {
                                            output_sample_rate = r;
                                        }
                                    }
                                    LiveVoiceServerEvent::SessionCreated { .. }
                                    | LiveVoiceServerEvent::SessionUpdated => {}
                                }
                            }
                            if fatal_break {
                                break;
                            }
                        }
                        Some(Ok(WsMessage::Close(frame))) => {
                            if !stop_task.load(Ordering::Relaxed) && session_err.is_none() {
                                if let Some(reason) = frame
                                    .as_ref()
                                    .map(|f| f.reason.trim())
                                    .filter(|r| !r.is_empty())
                                {
                                    session_err = Some(scrub_live_voice_error(
                                        reason,
                                        token_for_scrub.as_ref().map(|t| t.as_str()),
                                    ));
                                }
                            }
                            break;
                        }
                        None => break,
                        Some(Err(err)) => {
                            if !stop_task.load(Ordering::Relaxed) && session_err.is_none() {
                                session_err = Some(scrub_live_voice_error(
                                    &format!("Live voice connection lost: {err}"),
                                    token_for_scrub.as_ref().map(|t| t.as_str()),
                                ));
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
            if guard
                .active
                .as_ref()
                .is_some_and(|active| active.session_gen == session_gen)
            {
                let taken = guard.active.take();
                if let Some(err) = session_err {
                    guard.lifecycle = "error".to_owned();
                    guard.last_error = Some(err);
                    guard.last_error_mode = taken.as_ref().map(|s| s.mode.as_str().to_owned());
                    guard.last_error_room_id = taken
                        .as_ref()
                        .and_then(|s| (!s.room_id.is_empty()).then(|| s.room_id.clone()));
                } else {
                    guard.lifecycle = "idle".to_owned();
                    guard.last_error = None;
                    guard.last_error_mode = None;
                    guard.last_error_room_id = None;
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
        guard.pending_mode = None;
        guard.pending_room_id = None;
        guard.last_error = None;
        guard.last_error_mode = None;
        guard.last_error_room_id = None;
        guard.active = Some(ActiveLiveSession {
            session_gen,
            protocol,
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
    let _token_guard = state.token_sync_lock.lock().await;

    // Allow clearing a stored secret even if the URL field currently holds an invalid draft.
    if input.clear_token {
        tokio::task::spawn_blocking(clear_keyring_token)
            .await
            .map_err(|_| "Keyring task failed.".to_owned())??;
        let _ = core.live_voice_token_save(None).await;
        let dto = {
            let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
            guard.has_token_cached = Some(false);
            guard.token_sync_state = LiveVoiceTokenSyncState::None;
            guard.last_error = None;
            status_dto_from_inner(&guard)
        };
        emit_status(&app, &state.inner);
        return Ok(dto);
    }

    let protocol = LiveVoiceProtocol::parse(input.protocol.as_deref());
    let validated_url = validate_live_voice_endpoint(&input.endpoint_url)
        .map_err(|e| e.user_message().to_owned())?;
    let model = normalize_live_voice_model(input.model.as_deref());
    let voice = normalize_live_voice_id(input.voice.as_deref());
    let next_origin = live_voice_endpoint_origin(protocol, &validated_url);

    let prev_origin = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        live_voice_endpoint_origin(guard.config.protocol, &guard.config.endpoint_url)
    };
    let origin_changed = prev_origin != next_origin;
    let supplied_token = input
        .bearer_token
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let mut next_sync_state: Option<LiveVoiceTokenSyncState> = None;

    if let Some(tok) = supplied_token {
        let validated = validate_bearer_token(tok)
            .map_err(|_| "Access token is invalid or contains control characters.".to_owned())?;
        let owned = Zeroizing::new(validated.to_owned());
        let owned_for_keyring = owned.clone();
        let origin_for_save = next_origin.clone();
        tokio::task::spawn_blocking(move || {
            save_keyring_token(owned_for_keyring.as_str(), origin_for_save.as_deref())
        })
        .await
        .map_err(|_| "Keyring task failed.".to_owned())??;
        next_sync_state = Some(
            core.live_voice_token_save(Some(owned.as_str()))
                .await
                .unwrap_or(LiveVoiceTokenSyncState::LocalOnly),
        );
    } else if origin_changed && prev_origin.is_some() {
        // Security: never carry an API key / token across a protocol or host change.
        let _ = tokio::task::spawn_blocking(clear_keyring_token).await;
        let _ = core.live_voice_token_save(None).await;
        next_sync_state = Some(LiveVoiceTokenSyncState::None);
    }

    let token_present = if supplied_token.is_some() {
        true
    } else if origin_changed && prev_origin.is_some() {
        false
    } else {
        let orig = next_origin.clone();
        tokio::task::spawn_blocking(move || {
            load_keyring_token_for_origin(orig.as_deref()).is_some()
        })
        .await
        .unwrap_or(false)
    };

    let dto = {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        let endpoint_changed =
            guard.config.endpoint_url != validated_url || guard.config.protocol != protocol;
        let ptt_changed = guard.config.ptt_mode != input.ptt_mode;
        guard.config = LiveVoiceConfig {
            protocol,
            endpoint_url: validated_url,
            model,
            voice,
            ptt_mode: input.ptt_mode,
            auto_speak_agent_replies: input.auto_speak_agent_replies,
            room_reply_detail: input
                .room_reply_detail
                .as_deref()
                .map(|raw| LiveVoiceReplyDetail::parse(Some(raw)))
                .unwrap_or(guard.config.room_reply_detail),
            room_instructions: input
                .room_instructions
                .as_deref()
                .map(|raw| normalize_live_voice_room_instructions(Some(raw)))
                .unwrap_or_else(|| guard.config.room_instructions.clone()),
        };
        if endpoint_changed {
            guard.discovered_capabilities = None;
            guard.discovered_for_endpoint.clear();
        }
        if let Some(active) = &guard.active {
            // Gemini Live freezes `automaticActivityDetection` at initial `setup`,
            // so keep an active Gemini session locked to its negotiated PTT mode until reconnect.
            if active.protocol != LiveVoiceProtocol::GeminiLive {
                active.ptt_mode.store(input.ptt_mode, Ordering::Relaxed);
                if input.ptt_mode {
                    active.ptt_active.store(false, Ordering::Relaxed);
                    active.muted.store(false, Ordering::Relaxed);
                }
                if ptt_changed {
                    let _ = active
                        .cmd_tx
                        .send(SessionCommand::PttModeChanged(input.ptt_mode));
                }
            }
        }
        guard.has_token_cached = Some(token_present);
        if let Some(sync_state) = next_sync_state {
            guard.token_sync_state = sync_state;
        }
        guard.last_error = None;
        guard.last_error_mode = None;
        guard.last_error_room_id = None;
        status_dto_from_inner(&guard)
    };
    emit_status(&app, &state.inner);
    Ok(dto)
}

#[tauri::command]
pub async fn desktop_live_voice_probe(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, DesktopLiveVoiceState>,
    input: DesktopLiveVoiceProbeInput,
) -> Result<DesktopLiveVoiceProbeDto, String> {
    ensure_main_window(&window)?;
    ensure_rustls_provider();

    let (protocol, endpoint_url, model) = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        let proto = input
            .protocol
            .as_deref()
            .map(|p| LiveVoiceProtocol::parse(Some(p)))
            .unwrap_or(guard.config.protocol);
        let raw_url = input
            .endpoint_url
            .as_deref()
            .unwrap_or(&guard.config.endpoint_url);
        let url = validate_live_voice_endpoint(raw_url).map_err(|e| e.user_message().to_owned())?;
        let mdl = input
            .model
            .as_deref()
            .map(|m| normalize_live_voice_model(Some(m)))
            .unwrap_or_else(|| guard.config.model.clone());
        (proto, url, mdl)
    };

    if endpoint_url.is_empty() {
        return Err("Enter a WebSocket endpoint URL before testing.".to_owned());
    }

    let probe_origin = live_voice_endpoint_origin(protocol, &endpoint_url);
    let token = if let Some(tok) = input
        .bearer_token
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let validated = validate_bearer_token(tok)
            .map_err(|_| "Access token is invalid or contains control characters.".to_owned())?;
        Some(Zeroizing::new(validated.to_owned()))
    } else {
        let _token_guard = state.token_sync_lock.lock().await;
        let orig = probe_origin.clone();
        tokio::task::spawn_blocking(move || load_keyring_token_for_origin(orig.as_deref()))
            .await
            .ok()
            .flatten()
    };
    let raw_token = token.as_ref().map(|t| t.as_str());

    let ws_req = build_ws_request(protocol, &endpoint_url, &model, token.as_ref())?;
    let (mut ws_stream, _) = tokio::time::timeout(
        PROBE_HELLO_TIMEOUT,
        tokio_tungstenite::connect_async_with_config(ws_req, Some(bounded_ws_config()), false),
    )
    .await
    .map_err(|_| "Timed out connecting to voice endpoint.".to_owned())?
    .map_err(|e| {
        scrub_live_voice_error(
            &format!("Could not connect to voice endpoint: {e}"),
            raw_token,
        )
    })?;

    let default_out_rate = default_live_voice_output_sample_rate(protocol);
    let mut caps = LiveVoiceCapabilities::default();

    match protocol {
        LiveVoiceProtocol::OpenaiRealtime => {
            let hello_deadline = Instant::now() + PROBE_HELLO_TIMEOUT;
            let mut got_hello = false;
            while !got_hello {
                let rem = hello_deadline.saturating_duration_since(Instant::now());
                if rem.is_zero() {
                    let _ = ws_stream.close(None).await;
                    return Err("Timed out waiting for session.created.".to_owned());
                }
                match tokio::time::timeout(rem, ws_stream.next()).await {
                    Ok(Some(Ok(WsMessage::Ping(p)))) => {
                        let _ = ws_stream.send(WsMessage::Pong(p)).await;
                    }
                    Ok(Some(Ok(WsMessage::Text(raw)))) => {
                        for ev in decode_protocol_server_events(
                            protocol,
                            &endpoint_url,
                            &raw,
                            default_out_rate,
                        ) {
                            match ev {
                                LiveVoiceServerEvent::SessionCreated { capabilities, .. } => {
                                    caps = capabilities;
                                    got_hello = true;
                                    break;
                                }
                                LiveVoiceServerEvent::Error { message, .. } => {
                                    let _ = ws_stream.close(None).await;
                                    return Err(scrub_live_voice_error(&message, raw_token));
                                }
                                _ => {}
                            }
                        }
                    }
                    Ok(Some(Ok(WsMessage::Close(frame)))) => {
                        let reason = frame
                            .as_ref()
                            .map(|f| f.reason.trim())
                            .filter(|r| !r.is_empty())
                            .map(|r| scrub_live_voice_error(r, raw_token))
                            .unwrap_or_else(|| {
                                "Endpoint closed before session.created (check credentials or model)."
                                    .to_owned()
                            });
                        return Err(reason);
                    }
                    Ok(None) => {
                        return Err("Endpoint closed before session.created.".to_owned());
                    }
                    Ok(Some(Err(e))) => {
                        return Err(scrub_live_voice_error(
                            &format!("Connection error during probe: {e}"),
                            raw_token,
                        ));
                    }
                    Err(_) => {
                        let _ = ws_stream.close(None).await;
                        return Err("Timed out waiting for session.created.".to_owned());
                    }
                    Ok(Some(Ok(_))) => {}
                }
            }

            // If `session.created` did not already advertise voices, try optional `capabilities.get`.
            if caps.voices.is_empty()
                && ws_stream
                    .send(WsMessage::Text(encode_openai_capabilities_get().into()))
                    .await
                    .is_ok()
            {
                let cap_deadline = Instant::now() + PROBE_CAPABILITIES_TIMEOUT;
                loop {
                    let rem = cap_deadline.saturating_duration_since(Instant::now());
                    if rem.is_zero() {
                        break;
                    }
                    match tokio::time::timeout(rem, ws_stream.next()).await {
                        Ok(Some(Ok(WsMessage::Text(raw)))) => {
                            let mut done = false;
                            for ev in decode_protocol_server_events(
                                protocol,
                                &endpoint_url,
                                &raw,
                                default_out_rate,
                            ) {
                                match ev {
                                    LiveVoiceServerEvent::Capabilities { capabilities } => {
                                        if !capabilities.voices.is_empty() {
                                            caps.voices = capabilities.voices;
                                        }
                                        if caps.model.is_none() {
                                            caps.model = capabilities.model;
                                        }
                                        if caps.default_voice.is_none() {
                                            caps.default_voice = capabilities.default_voice;
                                        }
                                        if caps.input_sample_rate.is_none() {
                                            caps.input_sample_rate = capabilities.input_sample_rate;
                                        }
                                        if caps.output_sample_rate.is_none() {
                                            caps.output_sample_rate =
                                                capabilities.output_sample_rate;
                                        }
                                        done = true;
                                        break;
                                    }
                                    // Stock OpenAI/xAI/vLLM return unknown_event error; treat as no catalog.
                                    LiveVoiceServerEvent::Error { .. } => {
                                        done = true;
                                        break;
                                    }
                                    _ => {}
                                }
                            }
                            if done {
                                break;
                            }
                        }
                        _ => break,
                    }
                }
            }
            let _ = ws_stream.close(None).await;
        }
        LiveVoiceProtocol::GeminiLive => {
            let probe_setup = encode_gemini_probe_setup(&model);
            ws_stream
                .send(WsMessage::Text(probe_setup.into()))
                .await
                .map_err(|e| {
                    scrub_live_voice_error(
                        &format!("Failed sending Gemini Live setup: {e}"),
                        raw_token,
                    )
                })?;

            let hello_deadline = Instant::now() + PROBE_HELLO_TIMEOUT;
            loop {
                let rem = hello_deadline.saturating_duration_since(Instant::now());
                if rem.is_zero() {
                    let _ = ws_stream.close(None).await;
                    return Err("Timed out waiting for Gemini Live setupComplete.".to_owned());
                }
                match tokio::time::timeout(rem, ws_stream.next()).await {
                    Ok(Some(Ok(WsMessage::Ping(p)))) => {
                        let _ = ws_stream.send(WsMessage::Pong(p)).await;
                    }
                    Ok(Some(Ok(WsMessage::Text(raw)))) => {
                        let mut ready = false;
                        for ev in decode_protocol_server_events(
                            protocol,
                            &endpoint_url,
                            &raw,
                            default_out_rate,
                        ) {
                            match ev {
                                LiveVoiceServerEvent::SessionCreated { capabilities, .. } => {
                                    caps = capabilities;
                                    ready = true;
                                    break;
                                }
                                LiveVoiceServerEvent::Error { message, .. } => {
                                    let _ = ws_stream.close(None).await;
                                    return Err(scrub_live_voice_error(&message, raw_token));
                                }
                                _ => {}
                            }
                        }
                        if ready {
                            break;
                        }
                    }
                    Ok(Some(Ok(WsMessage::Close(frame)))) => {
                        let reason = frame
                            .as_ref()
                            .map(|f| f.reason.trim())
                            .filter(|r| !r.is_empty())
                            .map(|r| scrub_live_voice_error(r, raw_token))
                            .unwrap_or_else(|| {
                                "Gemini Live closed before setupComplete (check API key and model)."
                                    .to_owned()
                            });
                        return Err(reason);
                    }
                    Ok(None) => {
                        return Err("Gemini Live closed before setupComplete.".to_owned());
                    }
                    Ok(Some(Err(e))) => {
                        return Err(scrub_live_voice_error(
                            &format!("Gemini Live probe failed: {e}"),
                            raw_token,
                        ));
                    }
                    Err(_) => {
                        let _ = ws_stream.close(None).await;
                        return Err("Timed out waiting for Gemini Live setupComplete.".to_owned());
                    }
                    Ok(Some(Ok(_))) => {}
                }
            }
            let _ = ws_stream.close(None).await;
        }
    }

    {
        let mut guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        guard.discovered_for_endpoint = endpoint_url.clone();
        guard.discovered_capabilities = Some(caps.clone());
    }
    emit_status(&app, &state.inner);

    let message = if !caps.voices.is_empty() {
        format!(
            "Connected · discovered {} voice{}.",
            caps.voices.len(),
            if caps.voices.len() == 1 { "" } else { "s" }
        )
    } else {
        "Connected · endpoint did not publish a voice list (enter any voice ID or use Server default).".to_owned()
    };

    Ok(DesktopLiveVoiceProbeDto {
        ok: true,
        protocol: protocol.as_str().to_owned(),
        capabilities: caps,
        message,
    })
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
    let mode = LiveVoiceMode::parse(input.mode.as_deref()).map_err(str::to_owned)?;
    let room_id = if mode == LiveVoiceMode::General {
        String::new()
    } else {
        let trimmed = input.room_id.trim().to_owned();
        if trimmed.is_empty() {
            return Err("A room ID is required to start live voice.".to_owned());
        }
        trimmed
    };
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
            let prev = session.muted.swap(muted, Ordering::Relaxed);
            if muted {
                session.ptt_active.store(false, Ordering::Relaxed);
            }
            if prev != muted {
                let _ = session.cmd_tx.send(SessionCommand::MuteChanged(muted));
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
            if active.mode == LiveVoiceMode::Delegation {
                return Err(
                    "End the active Live Voice call before playing a Voice Summary.".to_owned(),
                );
            }
        }
    }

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
    let (protocol, tx, room_reply_detail) = {
        let guard = state.inner.lock().unwrap_or_else(|p| p.into_inner());
        let Some(active) = &guard.active else {
            return Ok(false);
        };
        if active.mode != LiveVoiceMode::Delegation || active.room_id != input.room_id.trim() {
            return Ok(false);
        }
        (
            active.protocol,
            active.cmd_tx.clone(),
            guard.config.room_reply_detail,
        )
    };

    let prompt = match input.kind.trim() {
        "reply" => {
            let Some(p) = format_agent_reply_spoken_prompt_with_detail(
                input.sender_name.as_deref(),
                &input.text,
                room_reply_detail,
            ) else {
                return Ok(false);
            };
            p
        }
        "approval" => format_agent_approval_spoken_prompt(&input.text),
        _ => {
            return Err("Unsupported tool update kind; expected 'reply' or 'approval'.".to_owned())
        }
    };

    let frames: Vec<String> = match protocol {
        LiveVoiceProtocol::OpenaiRealtime => encode_openai_user_text_frames(&prompt, true),
        LiveVoiceProtocol::GeminiLive => encode_gemini_user_text(&prompt).into_iter().collect(),
    };
    if frames.is_empty() {
        return Ok(false);
    }

    tx.send(SessionCommand::RawTextFrames(frames))
        .map_err(|_| "Active live voice session is no longer accepting updates.".to_owned())?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn biquad_lowpass_attenuates_high_frequency_energy_before_decimation() {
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
        let input = vec![0.5f32; 4_800];
        let mut out = Vec::new();
        r.push(&input, &mut out);
        assert!((out.len() as isize - 1_600).abs() <= 2);
        let mut bytes = Vec::new();
        f32_to_pcm16_le_into(&out, &mut bytes);
        let mut back = Vec::new();
        pcm16_le_to_f32_into(&bytes, &mut back);
        assert_eq!(back.len(), out.len());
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
