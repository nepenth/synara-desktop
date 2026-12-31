//! Thin adapter over [`synara_live_voice`] exposing Synara's UniFFI types,
//! `agent_approval_notification_summary` bridge, and playback-policy exports
//! for Synara iOS while Desktop and Core share one pure Sans-IO implementation.

use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;

use crate::app::agent_approvals::agent_approval_notification_summary;

// Re-export pure constants, framing, dedupe, policy, and Sans-IO session machine.
pub use synara_live_voice::{
    build_delegation_system_instructions, build_voice_summary_prompt,
    compute_playback_mute_until_ms, decode_base64_bounded, encode_base64_standard,
    encode_gemini_activity_end, encode_gemini_activity_start, encode_gemini_audio_chunk,
    encode_gemini_audio_stream_end, encode_gemini_probe_setup, encode_gemini_tool_response,
    encode_gemini_user_text, encode_openai_audio_append, encode_openai_audio_commit,
    encode_openai_capabilities_get, encode_openai_function_call_output,
    encode_openai_response_cancel, encode_openai_response_create, encode_openai_user_text_frames,
    format_agent_approval_spoken_prompt_from_summary, format_agent_reply_spoken_prompt,
    is_allowed_sample_rate, is_blocked_delegation_command, live_voice_frame_bytes_for_rate,
    normalize_live_voice_id, normalize_live_voice_model, normalize_live_voice_room_instructions,
    pcm16_le_rms_level,
    policy::{
        prebuffer_samples_for_rate, should_close_summary_after_drain,
        should_flush_playback_on_yield, should_start_prebuffered_playback,
        should_transmit_live_voice_mic, ALLOWED_LIVE_VOICE_SAMPLE_RATES,
        GEMINI_LIVE_INPUT_SAMPLE_RATE, GEMINI_LIVE_OUTPUT_SAMPLE_RATE, LIVE_VOICE_FRAME_MS,
        OPENAI_REALTIME_DEFAULT_SAMPLE_RATE, PLAYBACK_MAX_BUFFERED_SECONDS,
        PLAYBACK_PREBUFFER_MAX_WAIT_MS, PLAYBACK_PREBUFFER_MS, PLAYBACK_TAIL_GUARD_MS,
        SUMMARY_DRAIN_TIMEOUT_MS, SUMMARY_QUIET_DRAIN_MS,
    },
    sanitize_text_for_voice, scrub_live_voice_error,
    session::{
        LiveVoiceDelegateEvent, LiveVoiceHandshakePhase, LiveVoiceSessionAction,
        LiveVoiceSessionConfig, LiveVoiceSessionMachine, LiveVoiceTranscriptEvent,
    },
    LiveVoiceUplinkFramer, DEFAULT_LIVE_VOICE_MODE, GEMINI_LIVE_DEFAULT_ENDPOINT,
    GEMINI_LIVE_DEFAULT_MODEL, GEMINI_LIVE_GOOGLE_HOST, GEMINI_LIVE_GOOGLE_PATH,
    LIVE_VOICE_ACCOUNT_DATA_TYPE, LIVE_VOICE_DELEGATE_DEDUPE_WINDOW_MS,
    LIVE_VOICE_ROOM_INSTRUCTIONS_MAX_CHARS, LIVE_VOICE_SENDER_MAX_CHARS,
    LIVE_VOICE_SPOKEN_MAX_CHARS, LIVE_VOICE_SPOKEN_MAX_CHARS_BRIEF,
    LIVE_VOICE_SPOKEN_MAX_CHARS_DETAILED, LIVE_VOICE_SUMMARY_MAX_CHARS,
    LIVE_VOICE_SYNCED_SETTINGS_VERSION, MAX_AUDIO_BASE64_CHARS, MAX_AUDIO_DECODED_BYTES,
    MAX_DISCOVERED_VOICES, MAX_FUNCTION_ARGS_BYTES, MAX_FUNCTION_CALLS_PER_FRAME,
    MAX_MODEL_ID_BYTES, MAX_TRANSCRIPT_DELTA_CHARS, MAX_VOICE_ID_BYTES, MAX_WS_MESSAGE_BYTES,
};

// MARK: - UniFFI-Mirrored Value Types (preserving existing Swift API surface)

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LiveVoiceProtocol {
    #[default]
    OpenaiRealtime,
    GeminiLive,
}

impl LiveVoiceProtocol {
    const fn to_inner(self) -> synara_live_voice::LiveVoiceProtocol {
        match self {
            LiveVoiceProtocol::OpenaiRealtime => {
                synara_live_voice::LiveVoiceProtocol::OpenaiRealtime
            }
            LiveVoiceProtocol::GeminiLive => synara_live_voice::LiveVoiceProtocol::GeminiLive,
        }
    }

    pub const fn as_str(self) -> &'static str {
        self.to_inner().as_str()
    }

    pub fn parse(raw: Option<&str>) -> Self {
        synara_live_voice::LiveVoiceProtocol::parse(raw).into()
    }
}

impl From<LiveVoiceProtocol> for synara_live_voice::LiveVoiceProtocol {
    fn from(v: LiveVoiceProtocol) -> Self {
        v.to_inner()
    }
}

impl From<synara_live_voice::LiveVoiceProtocol> for LiveVoiceProtocol {
    fn from(v: synara_live_voice::LiveVoiceProtocol) -> Self {
        match v {
            synara_live_voice::LiveVoiceProtocol::OpenaiRealtime => Self::OpenaiRealtime,
            synara_live_voice::LiveVoiceProtocol::GeminiLive => Self::GeminiLive,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum OpenAiRealtimeDialect {
    #[default]
    Ga,
    Xai,
    Beta,
}

impl OpenAiRealtimeDialect {
    const fn to_inner(self) -> synara_live_voice::OpenAiRealtimeDialect {
        match self {
            OpenAiRealtimeDialect::Ga => synara_live_voice::OpenAiRealtimeDialect::Ga,
            OpenAiRealtimeDialect::Xai => synara_live_voice::OpenAiRealtimeDialect::Xai,
            OpenAiRealtimeDialect::Beta => synara_live_voice::OpenAiRealtimeDialect::Beta,
        }
    }

    pub const fn as_str(self) -> &'static str {
        self.to_inner().as_str()
    }
}

impl From<OpenAiRealtimeDialect> for synara_live_voice::OpenAiRealtimeDialect {
    fn from(v: OpenAiRealtimeDialect) -> Self {
        v.to_inner()
    }
}

impl From<synara_live_voice::OpenAiRealtimeDialect> for OpenAiRealtimeDialect {
    fn from(v: synara_live_voice::OpenAiRealtimeDialect) -> Self {
        match v {
            synara_live_voice::OpenAiRealtimeDialect::Ga => Self::Ga,
            synara_live_voice::OpenAiRealtimeDialect::Xai => Self::Xai,
            synara_live_voice::OpenAiRealtimeDialect::Beta => Self::Beta,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LiveVoiceUrlError {
    InvalidUrl,
    UnsupportedScheme,
    MissingHost,
    EmbeddedCredentialsNotAllowed,
    QuerySecretNotAllowed,
    InsecureRemoteWsNotAllowed,
}

impl LiveVoiceUrlError {
    const fn to_inner(self) -> synara_live_voice::LiveVoiceUrlError {
        match self {
            LiveVoiceUrlError::InvalidUrl => synara_live_voice::LiveVoiceUrlError::InvalidUrl,
            LiveVoiceUrlError::UnsupportedScheme => {
                synara_live_voice::LiveVoiceUrlError::UnsupportedScheme
            }
            LiveVoiceUrlError::MissingHost => synara_live_voice::LiveVoiceUrlError::MissingHost,
            LiveVoiceUrlError::EmbeddedCredentialsNotAllowed => {
                synara_live_voice::LiveVoiceUrlError::EmbeddedCredentialsNotAllowed
            }
            LiveVoiceUrlError::QuerySecretNotAllowed => {
                synara_live_voice::LiveVoiceUrlError::QuerySecretNotAllowed
            }
            LiveVoiceUrlError::InsecureRemoteWsNotAllowed => {
                synara_live_voice::LiveVoiceUrlError::InsecureRemoteWsNotAllowed
            }
        }
    }

    pub const fn user_message(self) -> &'static str {
        self.to_inner().user_message()
    }
}

impl From<LiveVoiceUrlError> for synara_live_voice::LiveVoiceUrlError {
    fn from(v: LiveVoiceUrlError) -> Self {
        v.to_inner()
    }
}

impl From<synara_live_voice::LiveVoiceUrlError> for LiveVoiceUrlError {
    fn from(v: synara_live_voice::LiveVoiceUrlError) -> Self {
        match v {
            synara_live_voice::LiveVoiceUrlError::InvalidUrl => Self::InvalidUrl,
            synara_live_voice::LiveVoiceUrlError::UnsupportedScheme => Self::UnsupportedScheme,
            synara_live_voice::LiveVoiceUrlError::MissingHost => Self::MissingHost,
            synara_live_voice::LiveVoiceUrlError::EmbeddedCredentialsNotAllowed => {
                Self::EmbeddedCredentialsNotAllowed
            }
            synara_live_voice::LiveVoiceUrlError::QuerySecretNotAllowed => {
                Self::QuerySecretNotAllowed
            }
            synara_live_voice::LiveVoiceUrlError::InsecureRemoteWsNotAllowed => {
                Self::InsecureRemoteWsNotAllowed
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
#[serde(rename_all = "camelCase")]
pub struct LiveVoiceUrlValidationDto {
    pub valid: bool,
    pub normalized_url: String,
    pub error: Option<LiveVoiceUrlError>,
    pub error_message: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LiveVoiceMode {
    Delegation,
    General,
    Qa,
}

impl LiveVoiceMode {
    const fn to_inner(self) -> synara_live_voice::LiveVoiceMode {
        match self {
            LiveVoiceMode::Delegation => synara_live_voice::LiveVoiceMode::Delegation,
            LiveVoiceMode::General => synara_live_voice::LiveVoiceMode::General,
            LiveVoiceMode::Qa => synara_live_voice::LiveVoiceMode::Qa,
        }
    }

    pub const fn as_str(self) -> &'static str {
        self.to_inner().as_str()
    }

    pub fn parse(raw: Option<&str>) -> Result<Self, &'static str> {
        synara_live_voice::LiveVoiceMode::parse(raw).map(Into::into)
    }
}

impl From<LiveVoiceMode> for synara_live_voice::LiveVoiceMode {
    fn from(v: LiveVoiceMode) -> Self {
        v.to_inner()
    }
}

impl From<synara_live_voice::LiveVoiceMode> for LiveVoiceMode {
    fn from(v: synara_live_voice::LiveVoiceMode) -> Self {
        match v {
            synara_live_voice::LiveVoiceMode::Delegation => Self::Delegation,
            synara_live_voice::LiveVoiceMode::General => Self::General,
            synara_live_voice::LiveVoiceMode::Qa => Self::Qa,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
#[serde(rename_all = "camelCase")]
pub struct LiveVoiceOption {
    pub id: String,
    pub label: String,
    pub description: Option<String>,
}

impl From<synara_live_voice::LiveVoiceOption> for LiveVoiceOption {
    fn from(v: synara_live_voice::LiveVoiceOption) -> Self {
        Self {
            id: v.id,
            label: v.label,
            description: v.description,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
#[serde(rename_all = "camelCase")]
pub struct LiveVoiceCapabilities {
    pub dialect: Option<OpenAiRealtimeDialect>,
    pub model: Option<String>,
    pub default_voice: Option<String>,
    pub voices: Vec<LiveVoiceOption>,
    pub input_sample_rate: Option<u32>,
    pub output_sample_rate: Option<u32>,
}

impl From<synara_live_voice::LiveVoiceCapabilities> for LiveVoiceCapabilities {
    fn from(v: synara_live_voice::LiveVoiceCapabilities) -> Self {
        Self {
            dialect: v.dialect.map(Into::into),
            model: v.model,
            default_voice: v.default_voice,
            voices: v.voices.into_iter().map(Into::into).collect(),
            input_sample_rate: v.input_sample_rate,
            output_sample_rate: v.output_sample_rate,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LiveVoiceReplyDetail {
    Brief,
    #[default]
    Balanced,
    Detailed,
}

impl LiveVoiceReplyDetail {
    const fn to_inner(self) -> synara_live_voice::LiveVoiceReplyDetail {
        match self {
            LiveVoiceReplyDetail::Brief => synara_live_voice::LiveVoiceReplyDetail::Brief,
            LiveVoiceReplyDetail::Balanced => synara_live_voice::LiveVoiceReplyDetail::Balanced,
            LiveVoiceReplyDetail::Detailed => synara_live_voice::LiveVoiceReplyDetail::Detailed,
        }
    }

    pub const fn as_str(self) -> &'static str {
        self.to_inner().as_str()
    }

    pub fn parse(raw: Option<&str>) -> Self {
        synara_live_voice::LiveVoiceReplyDetail::parse(raw).into()
    }

    pub const fn max_spoken_chars(self) -> usize {
        self.to_inner().max_spoken_chars()
    }
}

impl From<LiveVoiceReplyDetail> for synara_live_voice::LiveVoiceReplyDetail {
    fn from(v: LiveVoiceReplyDetail) -> Self {
        v.to_inner()
    }
}

impl From<synara_live_voice::LiveVoiceReplyDetail> for LiveVoiceReplyDetail {
    fn from(v: synara_live_voice::LiveVoiceReplyDetail) -> Self {
        match v {
            synara_live_voice::LiveVoiceReplyDetail::Brief => Self::Brief,
            synara_live_voice::LiveVoiceReplyDetail::Balanced => Self::Balanced,
            synara_live_voice::LiveVoiceReplyDetail::Detailed => Self::Detailed,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
#[serde(rename_all = "camelCase")]
pub struct LiveVoiceSyncedSettings {
    pub version: u32,
    pub protocol: LiveVoiceProtocol,
    pub endpoint_url: String,
    pub model: String,
    pub voice: String,
    pub ptt_mode: bool,
    pub auto_speak_agent_replies: bool,
    #[serde(default)]
    pub room_reply_detail: LiveVoiceReplyDetail,
    #[serde(default)]
    pub room_instructions: String,
}

impl Default for LiveVoiceSyncedSettings {
    fn default() -> Self {
        synara_live_voice::LiveVoiceSyncedSettings::default().into()
    }
}

impl From<LiveVoiceSyncedSettings> for synara_live_voice::LiveVoiceSyncedSettings {
    fn from(v: LiveVoiceSyncedSettings) -> Self {
        Self {
            version: v.version,
            protocol: v.protocol.into(),
            endpoint_url: v.endpoint_url,
            model: v.model,
            voice: v.voice,
            ptt_mode: v.ptt_mode,
            auto_speak_agent_replies: v.auto_speak_agent_replies,
            room_reply_detail: v.room_reply_detail.into(),
            room_instructions: v.room_instructions,
        }
    }
}

impl From<synara_live_voice::LiveVoiceSyncedSettings> for LiveVoiceSyncedSettings {
    fn from(v: synara_live_voice::LiveVoiceSyncedSettings) -> Self {
        Self {
            version: v.version,
            protocol: v.protocol.into(),
            endpoint_url: v.endpoint_url,
            model: v.model,
            voice: v.voice,
            ptt_mode: v.ptt_mode,
            auto_speak_agent_replies: v.auto_speak_agent_replies,
            room_reply_detail: v.room_reply_detail.into(),
            room_instructions: v.room_instructions,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
pub struct LiveVoiceDialRequest {
    pub dial_url: String,
    pub authorization_header: Option<String>,
    pub uses_query_key: bool,
}

impl std::fmt::Debug for LiveVoiceDialRequest {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LiveVoiceDialRequest")
            .field("dial_url", &"[redacted]")
            .field(
                "authorization_header",
                &self.authorization_header.as_ref().map(|_| "[redacted]"),
            )
            .field("uses_query_key", &self.uses_query_key)
            .finish()
    }
}

impl From<synara_live_voice::LiveVoiceDialRequest> for LiveVoiceDialRequest {
    fn from(v: synara_live_voice::LiveVoiceDialRequest) -> Self {
        Self {
            dial_url: v.dial_url,
            authorization_header: v.authorization_header,
            uses_query_key: v.uses_query_key,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
pub enum LiveVoiceServerEvent {
    SessionCreated {
        dialect: Option<OpenAiRealtimeDialect>,
        capabilities: LiveVoiceCapabilities,
    },
    SessionUpdated,
    Capabilities {
        capabilities: LiveVoiceCapabilities,
    },
    InputCommitted,
    SpeechStarted,
    AudioDelta {
        pcm16_le: Vec<u8>,
        sample_rate: u32,
    },
    TranscriptDelta {
        delta: String,
    },
    ResponseDone {
        cancelled: bool,
        status: Option<String>,
    },
    ToolCall {
        name: String,
        call_id: String,
        arguments_json: String,
    },
    ToolCallCancelled {
        ids: Vec<String>,
    },
    Error {
        code: Option<String>,
        param: Option<String>,
        message: String,
        non_fatal: bool,
        commit_empty: bool,
    },
}

impl From<synara_live_voice::LiveVoiceServerEvent> for LiveVoiceServerEvent {
    fn from(v: synara_live_voice::LiveVoiceServerEvent) -> Self {
        match v {
            synara_live_voice::LiveVoiceServerEvent::SessionCreated {
                dialect,
                capabilities,
            } => Self::SessionCreated {
                dialect: dialect.map(Into::into),
                capabilities: capabilities.into(),
            },
            synara_live_voice::LiveVoiceServerEvent::SessionUpdated => Self::SessionUpdated,
            synara_live_voice::LiveVoiceServerEvent::Capabilities { capabilities } => {
                Self::Capabilities {
                    capabilities: capabilities.into(),
                }
            }
            synara_live_voice::LiveVoiceServerEvent::InputCommitted => Self::InputCommitted,
            synara_live_voice::LiveVoiceServerEvent::SpeechStarted => Self::SpeechStarted,
            synara_live_voice::LiveVoiceServerEvent::AudioDelta {
                pcm16_le,
                sample_rate,
            } => Self::AudioDelta {
                pcm16_le,
                sample_rate,
            },
            synara_live_voice::LiveVoiceServerEvent::TranscriptDelta { delta } => {
                Self::TranscriptDelta { delta }
            }
            synara_live_voice::LiveVoiceServerEvent::ResponseDone { cancelled, status } => {
                Self::ResponseDone { cancelled, status }
            }
            synara_live_voice::LiveVoiceServerEvent::ToolCall {
                name,
                call_id,
                arguments_json,
            } => Self::ToolCall {
                name,
                call_id,
                arguments_json,
            },
            synara_live_voice::LiveVoiceServerEvent::ToolCallCancelled { ids } => {
                Self::ToolCallCancelled { ids }
            }
            synara_live_voice::LiveVoiceServerEvent::Error {
                code,
                param,
                message,
                non_fatal,
                commit_empty,
            } => Self::Error {
                code,
                param,
                message,
                non_fatal,
                commit_empty,
            },
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LiveVoiceDelegateKind {
    Task,
    Interrupt,
    Cancel,
}

impl LiveVoiceDelegateKind {
    const fn to_inner(self) -> synara_live_voice::LiveVoiceDelegateKind {
        match self {
            LiveVoiceDelegateKind::Task => synara_live_voice::LiveVoiceDelegateKind::Task,
            LiveVoiceDelegateKind::Interrupt => synara_live_voice::LiveVoiceDelegateKind::Interrupt,
            LiveVoiceDelegateKind::Cancel => synara_live_voice::LiveVoiceDelegateKind::Cancel,
        }
    }

    pub const fn as_str(self) -> &'static str {
        self.to_inner().as_str()
    }
}

impl From<LiveVoiceDelegateKind> for synara_live_voice::LiveVoiceDelegateKind {
    fn from(v: LiveVoiceDelegateKind) -> Self {
        v.to_inner()
    }
}

impl From<synara_live_voice::LiveVoiceDelegateKind> for LiveVoiceDelegateKind {
    fn from(v: synara_live_voice::LiveVoiceDelegateKind) -> Self {
        match v {
            synara_live_voice::LiveVoiceDelegateKind::Task => Self::Task,
            synara_live_voice::LiveVoiceDelegateKind::Interrupt => Self::Interrupt,
            synara_live_voice::LiveVoiceDelegateKind::Cancel => Self::Cancel,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
pub enum LiveVoiceDelegateDecision {
    SendTask {
        room_id: String,
        text: String,
        call_id: Option<String>,
    },
    SteerTask {
        room_id: String,
        text: String,
        call_id: Option<String>,
    },
    CancelTurn {
        room_id: String,
        call_id: Option<String>,
    },
    BlockedCommand {
        room_id: String,
        call_id: Option<String>,
    },
    Ignored,
}

impl From<synara_live_voice::LiveVoiceDelegateDecision> for LiveVoiceDelegateDecision {
    fn from(v: synara_live_voice::LiveVoiceDelegateDecision) -> Self {
        match v {
            synara_live_voice::LiveVoiceDelegateDecision::SendTask {
                room_id,
                text,
                call_id,
            } => Self::SendTask {
                room_id,
                text,
                call_id,
            },
            synara_live_voice::LiveVoiceDelegateDecision::SteerTask {
                room_id,
                text,
                call_id,
            } => Self::SteerTask {
                room_id,
                text,
                call_id,
            },
            synara_live_voice::LiveVoiceDelegateDecision::CancelTurn { room_id, call_id } => {
                Self::CancelTurn { room_id, call_id }
            }
            synara_live_voice::LiveVoiceDelegateDecision::BlockedCommand { room_id, call_id } => {
                Self::BlockedCommand { room_id, call_id }
            }
            synara_live_voice::LiveVoiceDelegateDecision::Ignored => Self::Ignored,
        }
    }
}

pub struct LiveVoiceDelegateDeduplicator(synara_live_voice::LiveVoiceDelegateDeduplicator);

impl Default for LiveVoiceDelegateDeduplicator {
    fn default() -> Self {
        Self::new()
    }
}

impl LiveVoiceDelegateDeduplicator {
    pub fn new() -> Self {
        Self(synara_live_voice::LiveVoiceDelegateDeduplicator::new())
    }

    pub fn accept(
        &mut self,
        now_mono_ms: u64,
        room_id: &str,
        kind: LiveVoiceDelegateKind,
        text: &str,
    ) -> bool {
        self.0.accept(now_mono_ms, room_id, kind.into(), text)
    }

    pub fn clear(&mut self) {
        self.0.clear();
    }
}

// MARK: - Thin Core Wrappers

pub fn validate_live_voice_endpoint(raw: &str) -> Result<String, LiveVoiceUrlError> {
    synara_live_voice::validate_live_voice_endpoint(raw).map_err(Into::into)
}

pub fn default_live_voice_endpoint(protocol: LiveVoiceProtocol) -> &'static str {
    synara_live_voice::default_live_voice_endpoint(protocol.into())
}

pub fn default_live_voice_input_sample_rate(protocol: LiveVoiceProtocol) -> u32 {
    synara_live_voice::default_live_voice_input_sample_rate(protocol.into())
}

pub fn default_live_voice_output_sample_rate(protocol: LiveVoiceProtocol) -> u32 {
    synara_live_voice::default_live_voice_output_sample_rate(protocol.into())
}

pub fn live_voice_endpoint_origin(
    protocol: LiveVoiceProtocol,
    endpoint_url: &str,
) -> Option<String> {
    synara_live_voice::live_voice_endpoint_origin(protocol.into(), endpoint_url)
}

pub fn build_live_voice_dial_request(
    protocol: LiveVoiceProtocol,
    endpoint_url: &str,
    model: Option<&str>,
    token: Option<&str>,
) -> Result<LiveVoiceDialRequest, LiveVoiceUrlError> {
    synara_live_voice::build_live_voice_dial_request(protocol.into(), endpoint_url, model, token)
        .map(Into::into)
        .map_err(Into::into)
}

pub fn parse_live_voice_synced_settings(value: &JsonValue) -> LiveVoiceSyncedSettings {
    synara_live_voice::parse_live_voice_synced_settings(value).into()
}

pub fn encode_live_voice_synced_settings(
    settings: &LiveVoiceSyncedSettings,
) -> Result<JsonValue, LiveVoiceUrlError> {
    synara_live_voice::encode_live_voice_synced_settings(&settings.clone().into())
        .map_err(Into::into)
}

pub fn format_agent_reply_spoken_prompt_with_detail(
    sender_name: Option<&str>,
    raw_reply: &str,
    detail: LiveVoiceReplyDetail,
) -> Option<String> {
    synara_live_voice::format_agent_reply_spoken_prompt_with_detail(
        sender_name,
        raw_reply,
        detail.into(),
    )
}

/// Format a pending agent approval prompt for spoken hands-free notification.
/// Approval itself remains strictly on Synara's native card / OS notification.
pub fn format_agent_approval_spoken_prompt(raw_approval_body: &str) -> String {
    let summary = agent_approval_notification_summary(raw_approval_body);
    format_agent_approval_spoken_prompt_from_summary(
        summary.reason.as_deref(),
        summary.command.as_deref(),
    )
}

pub fn detect_openai_realtime_dialect(
    session_obj: Option<&serde_json::Map<String, JsonValue>>,
    endpoint_url: &str,
) -> OpenAiRealtimeDialect {
    synara_live_voice::detect_openai_realtime_dialect(session_obj, endpoint_url).into()
}

pub fn fallback_openai_dialect_for_error_param(
    current: OpenAiRealtimeDialect,
    param: Option<&str>,
) -> Option<OpenAiRealtimeDialect> {
    synara_live_voice::fallback_openai_dialect_for_error_param(current.into(), param)
        .map(Into::into)
}

pub fn encode_openai_session_update(
    dialect: OpenAiRealtimeDialect,
    mode: LiveVoiceMode,
    voice: &str,
    ptt_mode: bool,
    input_sample_rate: u32,
    output_sample_rate: u32,
) -> String {
    synara_live_voice::encode_openai_session_update(
        dialect.into(),
        mode.into(),
        voice,
        ptt_mode,
        input_sample_rate,
        output_sample_rate,
    )
}

pub fn encode_openai_session_update_with_instructions(
    dialect: OpenAiRealtimeDialect,
    mode: LiveVoiceMode,
    voice: &str,
    ptt_mode: bool,
    input_sample_rate: u32,
    output_sample_rate: u32,
    custom_room_instructions: Option<&str>,
) -> String {
    synara_live_voice::encode_openai_session_update_with_instructions(
        dialect.into(),
        mode.into(),
        voice,
        ptt_mode,
        input_sample_rate,
        output_sample_rate,
        custom_room_instructions,
    )
}

pub fn encode_gemini_setup(
    mode: LiveVoiceMode,
    model: &str,
    voice: &str,
    ptt_mode: bool,
) -> String {
    synara_live_voice::encode_gemini_setup(mode.into(), model, voice, ptt_mode)
}

pub fn encode_gemini_setup_with_instructions(
    mode: LiveVoiceMode,
    model: &str,
    voice: &str,
    ptt_mode: bool,
    custom_room_instructions: Option<&str>,
) -> String {
    synara_live_voice::encode_gemini_setup_with_instructions(
        mode.into(),
        model,
        voice,
        ptt_mode,
        custom_room_instructions,
    )
}

pub fn decode_protocol_server_events(
    protocol: LiveVoiceProtocol,
    endpoint_url: &str,
    raw_json: &str,
    default_output_rate: u32,
) -> Vec<LiveVoiceServerEvent> {
    synara_live_voice::decode_protocol_server_events(
        protocol.into(),
        endpoint_url,
        raw_json,
        default_output_rate,
    )
    .into_iter()
    .map(Into::into)
    .collect()
}

pub fn evaluate_delegate_tool_call(
    room_id: &str,
    name: &str,
    call_id: Option<&str>,
    arguments_json: &str,
) -> LiveVoiceDelegateDecision {
    synara_live_voice::evaluate_delegate_tool_call(room_id, name, call_id, arguments_json).into()
}

// MARK: - UniFFI Pure Policy Exports for Synara iOS

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_default_endpoint(protocol: LiveVoiceProtocol) -> String {
    default_live_voice_endpoint(protocol).to_owned()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_default_input_sample_rate(protocol: LiveVoiceProtocol) -> u32 {
    default_live_voice_input_sample_rate(protocol)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_default_output_sample_rate(protocol: LiveVoiceProtocol) -> u32 {
    default_live_voice_output_sample_rate(protocol)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_validate_endpoint(raw: String) -> LiveVoiceUrlValidationDto {
    match validate_live_voice_endpoint(&raw) {
        Ok(normalized_url) => LiveVoiceUrlValidationDto {
            valid: true,
            normalized_url,
            error: None,
            error_message: None,
        },
        Err(err) => LiveVoiceUrlValidationDto {
            valid: false,
            normalized_url: String::new(),
            error: Some(err),
            error_message: Some(err.user_message().to_owned()),
        },
    }
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_normalize_voice_id(raw: Option<String>) -> String {
    normalize_live_voice_id(raw.as_deref())
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_normalize_model(raw: Option<String>) -> String {
    normalize_live_voice_model(raw.as_deref())
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_endpoint_origin_key(
    protocol: LiveVoiceProtocol,
    endpoint_url: String,
) -> Option<String> {
    live_voice_endpoint_origin(protocol, &endpoint_url)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_build_dial_request(
    protocol: LiveVoiceProtocol,
    endpoint_url: String,
    model: Option<String>,
    token: Option<String>,
) -> Option<LiveVoiceDialRequest> {
    build_live_voice_dial_request(protocol, &endpoint_url, model.as_deref(), token.as_deref()).ok()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_scrub_error(raw: String, token: Option<String>) -> String {
    scrub_live_voice_error(&raw, token.as_deref())
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
#[allow(clippy::too_many_arguments)]
pub fn live_voice_should_transmit_mic(
    ptt_mode: bool,
    ptt_pressed: bool,
    muted: bool,
    playback_active: bool,
    hardware_aec_active: bool,
    allow_barge_in: bool,
    interrupted: bool,
) -> bool {
    should_transmit_live_voice_mic(
        ptt_mode,
        ptt_pressed,
        muted,
        playback_active,
        hardware_aec_active,
        allow_barge_in,
        interrupted,
    )
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_prebuffer_samples(sample_rate: u32) -> u32 {
    u32::try_from(prebuffer_samples_for_rate(sample_rate)).unwrap_or(u32::MAX)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_should_flush_playback_on_yield(ptt_mode: bool, ptt_pressed: bool) -> bool {
    should_flush_playback_on_yield(ptt_mode, ptt_pressed)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_should_close_summary_after_drain(
    queued_samples: u32,
    now_mono_ms: u64,
    playback_until_mono_ms: u64,
    since_reply_done_ms: u64,
    since_last_audio_ms: u64,
    max_drain_timeout_ms: u64,
) -> bool {
    should_close_summary_after_drain(
        queued_samples as usize,
        now_mono_ms,
        playback_until_mono_ms,
        since_reply_done_ms,
        since_last_audio_ms,
        max_drain_timeout_ms,
    )
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_should_start_prebuffered_playback(
    pending_samples: u32,
    scheduled_samples: u32,
    primed: bool,
    unprimed_wait_ms: u64,
    sample_rate: u32,
) -> bool {
    should_start_prebuffered_playback(
        pending_samples as usize,
        scheduled_samples as usize,
        primed,
        unprimed_wait_ms,
        sample_rate,
    )
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_sanitize_for_summary(raw: String, sender_name: Option<String>) -> Option<String> {
    build_voice_summary_prompt(&raw, sender_name.as_deref())
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_format_agent_reply_prompt(
    sender_name: Option<String>,
    raw_reply: String,
) -> Option<String> {
    format_agent_reply_spoken_prompt(sender_name.as_deref(), &raw_reply)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_format_agent_reply_prompt_with_detail(
    sender_name: Option<String>,
    raw_reply: String,
    detail: LiveVoiceReplyDetail,
) -> Option<String> {
    format_agent_reply_spoken_prompt_with_detail(sender_name.as_deref(), &raw_reply, detail)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_normalize_room_instructions(raw: Option<String>) -> String {
    normalize_live_voice_room_instructions(raw.as_deref())
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_format_agent_approval_prompt(raw_approval_body: String) -> String {
    format_agent_approval_spoken_prompt(&raw_approval_body)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_session_update(
    dialect: OpenAiRealtimeDialect,
    mode: LiveVoiceMode,
    voice: String,
    ptt_mode: bool,
    input_sample_rate: u32,
    output_sample_rate: u32,
) -> String {
    encode_openai_session_update(
        dialect,
        mode,
        &voice,
        ptt_mode,
        input_sample_rate,
        output_sample_rate,
    )
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_session_update_with_instructions(
    dialect: OpenAiRealtimeDialect,
    mode: LiveVoiceMode,
    voice: String,
    ptt_mode: bool,
    input_sample_rate: u32,
    output_sample_rate: u32,
    custom_room_instructions: Option<String>,
) -> String {
    encode_openai_session_update_with_instructions(
        dialect,
        mode,
        &voice,
        ptt_mode,
        input_sample_rate,
        output_sample_rate,
        custom_room_instructions.as_deref(),
    )
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_fallback_openai_dialect(
    current: OpenAiRealtimeDialect,
    param: Option<String>,
) -> Option<OpenAiRealtimeDialect> {
    fallback_openai_dialect_for_error_param(current, param.as_deref())
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_capabilities_get() -> String {
    encode_openai_capabilities_get()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_audio_append(pcm16_le: Vec<u8>) -> String {
    encode_openai_audio_append(&pcm16_le)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_audio_commit() -> String {
    encode_openai_audio_commit()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_response_create(tool_choice_none: bool) -> String {
    encode_openai_response_create(tool_choice_none)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_response_cancel() -> String {
    encode_openai_response_cancel()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_user_text_frames(
    text: String,
    tool_choice_none: bool,
) -> Vec<String> {
    encode_openai_user_text_frames(&text, tool_choice_none)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_openai_function_call_output(
    call_id: String,
    status: String,
    message: String,
) -> String {
    encode_openai_function_call_output(&call_id, &status, &message)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_setup(
    mode: LiveVoiceMode,
    model: String,
    voice: String,
    ptt_mode: bool,
) -> String {
    encode_gemini_setup(mode, &model, &voice, ptt_mode)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_setup_with_instructions(
    mode: LiveVoiceMode,
    model: String,
    voice: String,
    ptt_mode: bool,
    custom_room_instructions: Option<String>,
) -> String {
    encode_gemini_setup_with_instructions(
        mode,
        &model,
        &voice,
        ptt_mode,
        custom_room_instructions.as_deref(),
    )
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_probe_setup(model: String) -> String {
    encode_gemini_probe_setup(&model)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_audio_chunk(pcm16_le: Vec<u8>, input_sample_rate: u32) -> String {
    encode_gemini_audio_chunk(&pcm16_le, input_sample_rate)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_audio_stream_end() -> String {
    encode_gemini_audio_stream_end()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_activity_start() -> String {
    encode_gemini_activity_start()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_activity_end() -> String {
    encode_gemini_activity_end()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_user_text(text: String) -> Option<String> {
    encode_gemini_user_text(&text)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_encode_gemini_tool_response(
    call_id: String,
    name: String,
    status: String,
    message: String,
) -> String {
    encode_gemini_tool_response(&call_id, &name, &status, &message)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_decode_protocol_events(
    protocol: LiveVoiceProtocol,
    endpoint_url: String,
    raw_json: String,
    default_output_rate: u32,
) -> Vec<LiveVoiceServerEvent> {
    decode_protocol_server_events(protocol, &endpoint_url, &raw_json, default_output_rate)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_evaluate_delegate_call(
    room_id: String,
    name: String,
    call_id: Option<String>,
    arguments_json: String,
) -> LiveVoiceDelegateDecision {
    evaluate_delegate_tool_call(&room_id, &name, call_id.as_deref(), &arguments_json)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn live_voice_pcm16_rms(pcm16_le: Vec<u8>) -> f32 {
    pcm16_le_rms_level(&pcm16_le)
}

#[cfg(feature = "full-uniffi")]
#[derive(uniffi::Object)]
pub struct LiveVoicePcmUplinkFramer(std::sync::Mutex<synara_live_voice::LiveVoiceUplinkFramer>);

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
impl LiveVoicePcmUplinkFramer {
    #[uniffi::constructor]
    pub fn new(sample_rate: u32) -> std::sync::Arc<Self> {
        std::sync::Arc::new(Self(std::sync::Mutex::new(
            synara_live_voice::LiveVoiceUplinkFramer::for_sample_rate(sample_rate),
        )))
    }

    pub fn chunk_bytes(&self) -> u32 {
        let guard = self.0.lock().unwrap_or_else(|e| e.into_inner());
        u32::try_from(guard.frame_bytes()).unwrap_or(u32::MAX)
    }

    pub fn buffered_bytes(&self) -> u32 {
        let guard = self.0.lock().unwrap_or_else(|e| e.into_inner());
        u32::try_from(guard.buffered_bytes()).unwrap_or(u32::MAX)
    }

    pub fn configure(&self, sample_rate: u32) {
        let mut guard = self.0.lock().unwrap_or_else(|e| e.into_inner());
        guard.configure(sample_rate);
    }

    pub fn reset(&self) {
        let mut guard = self.0.lock().unwrap_or_else(|e| e.into_inner());
        guard.reset();
    }

    pub fn push(&self, pcm16_le: Vec<u8>, transmit_mic: bool) -> Vec<Vec<u8>> {
        let mut guard = self.0.lock().unwrap_or_else(|e| e.into_inner());
        guard.push_pcm16(&pcm16_le, transmit_mic)
    }

    pub fn flush_remaining(&self) -> Option<Vec<u8>> {
        let mut guard = self.0.lock().unwrap_or_else(|e| e.into_inner());
        guard.flush_remaining()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn approval_prompt_bridge_sanitizes_summary_fields() {
        let prompt = format_agent_approval_spoken_prompt(
            "Approval Required: Dangerous Command\nCode\nrm -rf /tmp/x\nReason: destructive",
        );
        assert!(prompt.contains("destructive"));
        assert!(prompt.contains("rm -rf /tmp/x"));
        assert!(prompt.contains("<spoken>"));
    }
}
