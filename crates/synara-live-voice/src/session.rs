//! Pure Sans-IO Live Voice session state machine.
//!
//! Zero sockets, timers, threads, or audio I/O: callers feed monotonic
//! timestamps (`now_mono_ms`), decoded or raw server events, and client input
//! transitions, then execute the returned [`LiveVoiceSessionAction`] list.

use std::collections::{HashSet, VecDeque};
use std::fmt;

use crate::{
    decode_protocol_server_events, encode_gemini_activity_end, encode_gemini_activity_start,
    encode_gemini_audio_chunk, encode_gemini_audio_stream_end, encode_gemini_tool_response,
    encode_openai_audio_append, encode_openai_audio_commit, encode_openai_function_call_output,
    encode_openai_response_cancel, encode_openai_response_create,
    encode_openai_session_update_with_instructions, evaluate_delegate_tool_call,
    fallback_openai_dialect_for_error_param, scrub_live_voice_error,
    should_close_summary_after_drain, should_flush_playback_on_yield, LiveVoiceCapabilities,
    LiveVoiceDelegateDecision, LiveVoiceDelegateDeduplicator, LiveVoiceDelegateKind, LiveVoiceMode,
    LiveVoiceProtocol, LiveVoiceServerEvent, OpenAiRealtimeDialect, SUMMARY_DRAIN_TIMEOUT_MS,
};

const MAX_CANCELLED_GEMINI_CALL_IDS: usize = 128;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LiveVoiceHandshakePhase {
    WaitingSessionCreated,
    WaitingSessionUpdated,
    Ready,
}

#[derive(Clone)]
pub struct LiveVoiceSessionConfig {
    pub protocol: LiveVoiceProtocol,
    pub endpoint_url: String,
    pub initial_dialect: OpenAiRealtimeDialect,
    pub mode: LiveVoiceMode,
    pub voice: String,
    pub room_id: String,
    pub room_instructions: String,
    pub ptt_mode: bool,
    pub gemini_vad_disabled: bool,
    pub auto_close_after_reply: bool,
    pub input_sample_rate: u32,
    pub output_sample_rate: u32,
    /// Optional secret used exclusively to scrub fatal error strings.
    /// Never serialized or included in `Debug` output.
    pub scrub_token: Option<String>,
}

impl fmt::Debug for LiveVoiceSessionConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LiveVoiceSessionConfig")
            .field("protocol", &self.protocol)
            .field("endpoint_url", &self.endpoint_url)
            .field("initial_dialect", &self.initial_dialect)
            .field("mode", &self.mode)
            .field("voice", &self.voice)
            .field("room_id", &self.room_id)
            .field("ptt_mode", &self.ptt_mode)
            .field("gemini_vad_disabled", &self.gemini_vad_disabled)
            .field("auto_close_after_reply", &self.auto_close_after_reply)
            .field("input_sample_rate", &self.input_sample_rate)
            .field("output_sample_rate", &self.output_sample_rate)
            .field("has_scrub_token", &self.scrub_token.is_some())
            .finish()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveVoiceDelegateEvent {
    pub room_id: String,
    pub kind: LiveVoiceDelegateKind,
    pub text: String,
    pub call_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveVoiceTranscriptEvent {
    pub room_id: String,
    pub delta: String,
    pub done: bool,
    pub reason: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LiveVoiceSessionAction {
    SendTextFrame(String),
    FlushPlayback,
    PlayAudio {
        pcm16_le: Vec<u8>,
        sample_rate: u32,
    },
    EmitTranscript(LiveVoiceTranscriptEvent),
    EmitDelegate(LiveVoiceDelegateEvent),
    CapabilitiesDiscovered {
        endpoint_url: String,
        capabilities: LiveVoiceCapabilities,
    },
    HandshakeReady {
        dialect: OpenAiRealtimeDialect,
        input_sample_rate: u32,
        output_sample_rate: u32,
    },
    CloseSession {
        error: Option<String>,
    },
}

pub struct LiveVoiceSessionMachine {
    protocol: LiveVoiceProtocol,
    endpoint_url: String,
    active_dialect: OpenAiRealtimeDialect,
    mode: LiveVoiceMode,
    voice: String,
    room_id: String,
    room_instructions: String,
    ptt_mode: bool,
    ptt_active: bool,
    gemini_vad_disabled: bool,
    auto_close_after_reply: bool,
    input_sample_rate: u32,
    output_sample_rate: u32,
    phase: LiveVoiceHandshakePhase,
    flipped_dialect_once: bool,
    pending_commit_response: bool,
    pending_openai_tool_outputs: Vec<String>,
    cancelled_gemini_call_ids: HashSet<String>,
    cancelled_gemini_call_order: VecDeque<String>,
    dedupe: LiveVoiceDelegateDeduplicator,
    last_audio_rx_mono_ms: u64,
    draining_summary_since_mono_ms: Option<u64>,
    scrub_token: Option<String>,
}

impl fmt::Debug for LiveVoiceSessionMachine {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LiveVoiceSessionMachine")
            .field("protocol", &self.protocol)
            .field("active_dialect", &self.active_dialect)
            .field("mode", &self.mode)
            .field("ptt_mode", &self.ptt_mode)
            .field("ptt_active", &self.ptt_active)
            .field("phase", &self.phase)
            .field("flipped_dialect_once", &self.flipped_dialect_once)
            .field("pending_commit_response", &self.pending_commit_response)
            .field(
                "pending_openai_tool_outputs",
                &self.pending_openai_tool_outputs.len(),
            )
            .field(
                "cancelled_gemini_call_ids",
                &self.cancelled_gemini_call_ids.len(),
            )
            .field("input_sample_rate", &self.input_sample_rate)
            .field("output_sample_rate", &self.output_sample_rate)
            .field("last_audio_rx_mono_ms", &self.last_audio_rx_mono_ms)
            .field(
                "draining_summary_since_mono_ms",
                &self.draining_summary_since_mono_ms,
            )
            .field("has_scrub_token", &self.scrub_token.is_some())
            .finish()
    }
}

impl LiveVoiceSessionMachine {
    pub fn new(config: LiveVoiceSessionConfig) -> Self {
        Self {
            protocol: config.protocol,
            endpoint_url: config.endpoint_url,
            active_dialect: config.initial_dialect,
            mode: config.mode,
            voice: config.voice,
            room_id: config.room_id,
            room_instructions: config.room_instructions,
            ptt_mode: config.ptt_mode,
            ptt_active: false,
            gemini_vad_disabled: config.gemini_vad_disabled,
            auto_close_after_reply: config.auto_close_after_reply,
            input_sample_rate: config.input_sample_rate,
            output_sample_rate: config.output_sample_rate,
            phase: LiveVoiceHandshakePhase::WaitingSessionCreated,
            flipped_dialect_once: false,
            pending_commit_response: false,
            pending_openai_tool_outputs: Vec::new(),
            cancelled_gemini_call_ids: HashSet::new(),
            cancelled_gemini_call_order: VecDeque::new(),
            dedupe: LiveVoiceDelegateDeduplicator::new(),
            last_audio_rx_mono_ms: 0,
            draining_summary_since_mono_ms: None,
            scrub_token: config.scrub_token,
        }
    }

    /// Construct a machine already in [`LiveVoiceHandshakePhase::Ready`] (used
    /// when a transport finishes handshake directly before entering its active loop).
    pub fn new_ready(config: LiveVoiceSessionConfig) -> Self {
        let mut machine = Self::new(config);
        machine.phase = LiveVoiceHandshakePhase::Ready;
        machine
    }

    pub fn phase(&self) -> LiveVoiceHandshakePhase {
        self.phase
    }

    pub fn active_dialect(&self) -> OpenAiRealtimeDialect {
        self.active_dialect
    }

    pub fn input_sample_rate(&self) -> u32 {
        self.input_sample_rate
    }

    pub fn output_sample_rate(&self) -> u32 {
        self.output_sample_rate
    }

    pub fn is_draining_summary(&self) -> bool {
        self.draining_summary_since_mono_ms.is_some()
    }

    /// Synchronize the live UI/mute PTT state before processing server yield
    /// events so a delayed capture-thread `PttReleased` packet cannot cut off
    /// playback. Packet transitions remain responsible for commit / activity framing.
    pub fn sync_ptt_active(&mut self, ptt_active: bool) {
        self.ptt_active = ptt_active;
    }

    pub fn scrubbing_error(&self, raw: &str) -> String {
        scrub_live_voice_error(raw, self.scrub_token.as_deref())
    }

    fn openai_session_update_frame(&self) -> String {
        encode_openai_session_update_with_instructions(
            self.active_dialect,
            self.mode,
            &self.voice,
            self.ptt_mode,
            self.input_sample_rate,
            self.output_sample_rate,
            Some(self.room_instructions.as_str()),
        )
    }

    pub fn handle_raw_server_message(
        &mut self,
        raw_json: &str,
        now_mono_ms: u64,
    ) -> Vec<LiveVoiceSessionAction> {
        let events = decode_protocol_server_events(
            self.protocol,
            &self.endpoint_url,
            raw_json,
            self.output_sample_rate,
        );
        let mut actions = Vec::new();
        for event in events {
            let mut step = self.handle_server_event(event, now_mono_ms);
            let close = step
                .iter()
                .any(|a| matches!(a, LiveVoiceSessionAction::CloseSession { .. }));
            actions.append(&mut step);
            if close {
                break;
            }
        }
        actions
    }

    pub fn handle_server_event(
        &mut self,
        event: LiveVoiceServerEvent,
        now_mono_ms: u64,
    ) -> Vec<LiveVoiceSessionAction> {
        match self.phase {
            LiveVoiceHandshakePhase::WaitingSessionCreated => {
                self.handle_waiting_session_created(event)
            }
            LiveVoiceHandshakePhase::WaitingSessionUpdated => {
                self.handle_waiting_session_updated(event)
            }
            LiveVoiceHandshakePhase::Ready => self.handle_active_event(event, now_mono_ms),
        }
    }

    fn handle_waiting_session_created(
        &mut self,
        event: LiveVoiceServerEvent,
    ) -> Vec<LiveVoiceSessionAction> {
        let mut actions = Vec::new();
        match event {
            LiveVoiceServerEvent::SessionCreated {
                dialect,
                capabilities,
            } => {
                if let Some(d) = dialect {
                    self.active_dialect = d;
                }
                if let Some(r) = capabilities.input_sample_rate {
                    self.input_sample_rate = r;
                }
                if let Some(r) = capabilities.output_sample_rate {
                    self.output_sample_rate = r;
                }
                if !capabilities.voices.is_empty() || capabilities.model.is_some() {
                    actions.push(LiveVoiceSessionAction::CapabilitiesDiscovered {
                        endpoint_url: self.endpoint_url.clone(),
                        capabilities,
                    });
                }
                match self.protocol {
                    LiveVoiceProtocol::OpenaiRealtime => {
                        self.phase = LiveVoiceHandshakePhase::WaitingSessionUpdated;
                        actions.push(LiveVoiceSessionAction::SendTextFrame(
                            self.openai_session_update_frame(),
                        ));
                    }
                    LiveVoiceProtocol::GeminiLive => {
                        self.phase = LiveVoiceHandshakePhase::Ready;
                        actions.push(LiveVoiceSessionAction::HandshakeReady {
                            dialect: self.active_dialect,
                            input_sample_rate: self.input_sample_rate,
                            output_sample_rate: self.output_sample_rate,
                        });
                    }
                }
            }
            LiveVoiceServerEvent::Error { message, .. } => {
                actions.push(LiveVoiceSessionAction::CloseSession {
                    error: Some(self.scrubbing_error(&message)),
                });
            }
            _ => {}
        }
        actions
    }

    fn handle_waiting_session_updated(
        &mut self,
        event: LiveVoiceServerEvent,
    ) -> Vec<LiveVoiceSessionAction> {
        let mut actions = Vec::new();
        match event {
            LiveVoiceServerEvent::Capabilities { capabilities } => {
                if let Some(r) = capabilities.input_sample_rate {
                    self.input_sample_rate = r;
                }
                if let Some(r) = capabilities.output_sample_rate {
                    self.output_sample_rate = r;
                }
                if !capabilities.voices.is_empty() || capabilities.model.is_some() {
                    actions.push(LiveVoiceSessionAction::CapabilitiesDiscovered {
                        endpoint_url: self.endpoint_url.clone(),
                        capabilities,
                    });
                }
            }
            LiveVoiceServerEvent::SessionUpdated => {
                self.phase = LiveVoiceHandshakePhase::Ready;
                actions.push(LiveVoiceSessionAction::HandshakeReady {
                    dialect: self.active_dialect,
                    input_sample_rate: self.input_sample_rate,
                    output_sample_rate: self.output_sample_rate,
                });
            }
            LiveVoiceServerEvent::Error { param, message, .. } => {
                if !self.flipped_dialect_once {
                    if let Some(next_dialect) = fallback_openai_dialect_for_error_param(
                        self.active_dialect,
                        param.as_deref(),
                    ) {
                        self.flipped_dialect_once = true;
                        self.active_dialect = next_dialect;
                        actions.push(LiveVoiceSessionAction::SendTextFrame(
                            self.openai_session_update_frame(),
                        ));
                        return actions;
                    }
                }
                actions.push(LiveVoiceSessionAction::CloseSession {
                    error: Some(self.scrubbing_error(&message)),
                });
            }
            _ => {}
        }
        actions
    }

    fn handle_active_event(
        &mut self,
        event: LiveVoiceServerEvent,
        now_mono_ms: u64,
    ) -> Vec<LiveVoiceSessionAction> {
        let mut actions = Vec::new();
        match event {
            LiveVoiceServerEvent::InputCommitted => {
                if self.pending_commit_response {
                    self.pending_commit_response = false;
                    actions.push(LiveVoiceSessionAction::SendTextFrame(
                        encode_openai_response_create(false),
                    ));
                }
            }
            LiveVoiceServerEvent::SpeechStarted => {
                if should_flush_playback_on_yield(self.ptt_mode, self.ptt_active) {
                    actions.push(LiveVoiceSessionAction::FlushPlayback);
                }
            }
            LiveVoiceServerEvent::AudioDelta {
                pcm16_le,
                sample_rate,
            } => {
                self.last_audio_rx_mono_ms = now_mono_ms;
                actions.push(LiveVoiceSessionAction::PlayAudio {
                    pcm16_le,
                    sample_rate,
                });
            }
            LiveVoiceServerEvent::TranscriptDelta { delta } => {
                if !delta.is_empty() {
                    actions.push(LiveVoiceSessionAction::EmitTranscript(
                        LiveVoiceTranscriptEvent {
                            room_id: self.room_id.clone(),
                            delta,
                            done: false,
                            reason: None,
                        },
                    ));
                }
            }
            LiveVoiceServerEvent::ResponseDone { cancelled, status } => {
                if cancelled && should_flush_playback_on_yield(self.ptt_mode, self.ptt_active) {
                    actions.push(LiveVoiceSessionAction::FlushPlayback);
                }
                actions.push(LiveVoiceSessionAction::EmitTranscript(
                    LiveVoiceTranscriptEvent {
                        room_id: self.room_id.clone(),
                        delta: String::new(),
                        done: true,
                        reason: status,
                    },
                ));
                // Flush queued OpenAI function_call_outputs AFTER response.done.
                // Skip `response.create` when `cancelled` so we do not talk over barge-in.
                if self.protocol == LiveVoiceProtocol::OpenaiRealtime
                    && !self.pending_openai_tool_outputs.is_empty()
                {
                    let outputs = std::mem::take(&mut self.pending_openai_tool_outputs);
                    for output_frame in outputs {
                        actions.push(LiveVoiceSessionAction::SendTextFrame(output_frame));
                    }
                    if !cancelled {
                        actions.push(LiveVoiceSessionAction::SendTextFrame(
                            encode_openai_response_create(true),
                        ));
                    }
                }
                if self.auto_close_after_reply && self.draining_summary_since_mono_ms.is_none() {
                    self.draining_summary_since_mono_ms = Some(now_mono_ms);
                }
            }
            LiveVoiceServerEvent::ToolCallCancelled { ids } => {
                for id in ids {
                    if self.cancelled_gemini_call_ids.insert(id.clone()) {
                        self.cancelled_gemini_call_order.push_back(id);
                        while self.cancelled_gemini_call_order.len() > MAX_CANCELLED_GEMINI_CALL_IDS
                        {
                            if let Some(evicted) = self.cancelled_gemini_call_order.pop_front() {
                                self.cancelled_gemini_call_ids.remove(&evicted);
                            }
                        }
                    }
                }
            }
            LiveVoiceServerEvent::ToolCall {
                name,
                call_id,
                arguments_json,
            } => {
                if self.protocol == LiveVoiceProtocol::GeminiLive
                    && self.cancelled_gemini_call_ids.remove(&call_id)
                {
                    return actions;
                }
                let (status_str, msg_str) = if self.mode != LiveVoiceMode::Delegation {
                    let msg = if self.mode == LiveVoiceMode::General {
                        "Room delegation is unavailable in General Live Voice mode."
                    } else {
                        "Tools are disabled in Voice Summary mode."
                    };
                    ("rejected", msg)
                } else {
                    let decision = evaluate_delegate_tool_call(
                        &self.room_id,
                        &name,
                        Some(call_id.as_str()).filter(|s| !s.is_empty()),
                        &arguments_json,
                    );
                    match decision {
                        LiveVoiceDelegateDecision::SendTask {
                            room_id,
                            text,
                            call_id: cid,
                        } => {
                            if self.dedupe.accept(
                                now_mono_ms,
                                &room_id,
                                LiveVoiceDelegateKind::Task,
                                &text,
                            ) {
                                actions.push(LiveVoiceSessionAction::EmitDelegate(
                                    LiveVoiceDelegateEvent {
                                        room_id,
                                        kind: LiveVoiceDelegateKind::Task,
                                        text,
                                        call_id: cid,
                                    },
                                ));
                                (
                                    "dispatched",
                                    "Posted to the Matrix room for the room agent. Briefly confirm what you sent and wait for their reply without answering on their behalf.",
                                )
                            } else {
                                ("duplicate", "Already sent that request to the room.")
                            }
                        }
                        LiveVoiceDelegateDecision::SteerTask {
                            room_id,
                            text,
                            call_id: cid,
                        } => {
                            if self.dedupe.accept(
                                now_mono_ms,
                                &room_id,
                                LiveVoiceDelegateKind::Interrupt,
                                &text,
                            ) {
                                actions.push(LiveVoiceSessionAction::EmitDelegate(
                                    LiveVoiceDelegateEvent {
                                        room_id,
                                        kind: LiveVoiceDelegateKind::Interrupt,
                                        text,
                                        call_id: cid,
                                    },
                                ));
                                (
                                    "dispatched",
                                    "Posted follow-up to the Matrix room for the room agent. Confirm briefly and wait for their reply.",
                                )
                            } else {
                                ("duplicate", "Already sent that follow-up to the room.")
                            }
                        }
                        LiveVoiceDelegateDecision::CancelTurn {
                            room_id,
                            call_id: cid,
                        } => {
                            if self.dedupe.accept(
                                now_mono_ms,
                                &room_id,
                                LiveVoiceDelegateKind::Cancel,
                                "",
                            ) {
                                actions.push(LiveVoiceSessionAction::EmitDelegate(
                                    LiveVoiceDelegateEvent {
                                        room_id,
                                        kind: LiveVoiceDelegateKind::Cancel,
                                        text: String::new(),
                                        call_id: cid,
                                    },
                                ));
                                (
                                    "dispatched",
                                    "Posted stop request to the Matrix room for the room agent. Confirm briefly.",
                                )
                            } else {
                                ("duplicate", "Cancel request already sent.")
                            }
                        }
                        LiveVoiceDelegateDecision::BlockedCommand { .. } => (
                            "rejected",
                            "Slash and bang chat commands cannot be run by voice. Ask the user to confirm or type them on screen.",
                        ),
                        LiveVoiceDelegateDecision::Ignored => ("ignored", "Unsupported tool call."),
                    }
                };

                if !call_id.is_empty() {
                    match self.protocol {
                        LiveVoiceProtocol::OpenaiRealtime => {
                            self.pending_openai_tool_outputs.push(
                                encode_openai_function_call_output(&call_id, status_str, msg_str),
                            );
                        }
                        LiveVoiceProtocol::GeminiLive => {
                            actions.push(LiveVoiceSessionAction::SendTextFrame(
                                encode_gemini_tool_response(&call_id, &name, status_str, msg_str),
                            ));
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
                        self.pending_commit_response = false;
                    }
                } else {
                    actions.push(LiveVoiceSessionAction::CloseSession {
                        error: Some(self.scrubbing_error(&message)),
                    });
                }
            }
            LiveVoiceServerEvent::Capabilities { capabilities } => {
                if let Some(r) = capabilities.output_sample_rate {
                    self.output_sample_rate = r;
                }
            }
            LiveVoiceServerEvent::SessionCreated { .. } | LiveVoiceServerEvent::SessionUpdated => {}
        }
        actions
    }

    pub fn handle_ptt_pressed(&mut self, playback_active: bool) -> Vec<LiveVoiceSessionAction> {
        self.ptt_active = true;
        let mut actions = Vec::new();
        if playback_active {
            actions.push(LiveVoiceSessionAction::FlushPlayback);
            if self.protocol == LiveVoiceProtocol::OpenaiRealtime {
                actions.push(LiveVoiceSessionAction::SendTextFrame(
                    encode_openai_response_cancel(),
                ));
            }
        }
        if self.protocol == LiveVoiceProtocol::GeminiLive && self.gemini_vad_disabled {
            actions.push(LiveVoiceSessionAction::SendTextFrame(
                encode_gemini_activity_start(),
            ));
        }
        actions
    }

    pub fn handle_ptt_released(&mut self) -> Vec<LiveVoiceSessionAction> {
        self.ptt_active = false;
        let mut actions = Vec::new();
        match self.protocol {
            LiveVoiceProtocol::OpenaiRealtime => {
                if self.ptt_mode {
                    self.pending_commit_response = true;
                    actions.push(LiveVoiceSessionAction::SendTextFrame(
                        encode_openai_audio_commit(),
                    ));
                }
            }
            LiveVoiceProtocol::GeminiLive => {
                if self.gemini_vad_disabled {
                    actions.push(LiveVoiceSessionAction::SendTextFrame(
                        encode_gemini_activity_end(),
                    ));
                }
            }
        }
        actions
    }

    pub fn handle_mute_changed(&mut self, now_muted: bool) -> Vec<LiveVoiceSessionAction> {
        if now_muted && self.protocol == LiveVoiceProtocol::GeminiLive && !self.gemini_vad_disabled
        {
            vec![LiveVoiceSessionAction::SendTextFrame(
                encode_gemini_audio_stream_end(),
            )]
        } else {
            Vec::new()
        }
    }

    pub fn handle_ptt_mode_changed(&mut self, next_ptt_mode: bool) -> Vec<LiveVoiceSessionAction> {
        self.ptt_mode = next_ptt_mode;
        if self.protocol == LiveVoiceProtocol::OpenaiRealtime {
            vec![LiveVoiceSessionAction::SendTextFrame(
                self.openai_session_update_frame(),
            )]
        } else {
            Vec::new()
        }
    }

    pub fn handle_uplink_audio_frame(&self, pcm16_le: &[u8]) -> LiveVoiceSessionAction {
        let frame = match self.protocol {
            LiveVoiceProtocol::OpenaiRealtime => encode_openai_audio_append(pcm16_le),
            LiveVoiceProtocol::GeminiLive => {
                encode_gemini_audio_chunk(pcm16_le, self.input_sample_rate)
            }
        };
        LiveVoiceSessionAction::SendTextFrame(frame)
    }

    pub fn poll_summary_drain(
        &self,
        buffered_samples: usize,
        playback_until_mono_ms: u64,
        now_mono_ms: u64,
    ) -> Option<LiveVoiceSessionAction> {
        let started_ms = self.draining_summary_since_mono_ms?;
        let since_reply_done = now_mono_ms.saturating_sub(started_ms);
        let since_last_audio = if self.last_audio_rx_mono_ms > 0 {
            now_mono_ms.saturating_sub(self.last_audio_rx_mono_ms)
        } else {
            since_reply_done
        };
        if should_close_summary_after_drain(
            buffered_samples,
            now_mono_ms,
            playback_until_mono_ms,
            since_reply_done,
            since_last_audio,
            SUMMARY_DRAIN_TIMEOUT_MS,
        ) {
            Some(LiveVoiceSessionAction::CloseSession { error: None })
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        GEMINI_LIVE_INPUT_SAMPLE_RATE, GEMINI_LIVE_OUTPUT_SAMPLE_RATE,
        OPENAI_REALTIME_DEFAULT_SAMPLE_RATE, SUMMARY_QUIET_DRAIN_MS,
    };

    fn openai_cfg(mode: LiveVoiceMode, ptt_mode: bool) -> LiveVoiceSessionConfig {
        LiveVoiceSessionConfig {
            protocol: LiveVoiceProtocol::OpenaiRealtime,
            endpoint_url: "wss://api.openai.com/v1/realtime".to_owned(),
            initial_dialect: OpenAiRealtimeDialect::Ga,
            mode,
            voice: "alloy".to_owned(),
            room_id: "!room:example.org".to_owned(),
            room_instructions: String::new(),
            ptt_mode,
            gemini_vad_disabled: false,
            auto_close_after_reply: mode == LiveVoiceMode::Qa,
            input_sample_rate: OPENAI_REALTIME_DEFAULT_SAMPLE_RATE,
            output_sample_rate: OPENAI_REALTIME_DEFAULT_SAMPLE_RATE,
            scrub_token: Some("sk-super-secret-token-12345".to_owned()),
        }
    }

    fn gemini_cfg(ptt_mode: bool) -> LiveVoiceSessionConfig {
        LiveVoiceSessionConfig {
            protocol: LiveVoiceProtocol::GeminiLive,
            endpoint_url: "wss://generativelanguage.googleapis.com/ws/test".to_owned(),
            initial_dialect: OpenAiRealtimeDialect::Ga,
            mode: LiveVoiceMode::Delegation,
            voice: "Aoede".to_owned(),
            room_id: "!room:example.org".to_owned(),
            room_instructions: String::new(),
            ptt_mode,
            gemini_vad_disabled: ptt_mode,
            auto_close_after_reply: false,
            input_sample_rate: GEMINI_LIVE_INPUT_SAMPLE_RATE,
            output_sample_rate: GEMINI_LIVE_OUTPUT_SAMPLE_RATE,
            scrub_token: Some("gem-secret-key-xyz".to_owned()),
        }
    }

    #[test]
    fn openai_handshake_detects_dialect_and_allows_only_one_fallback_flip() {
        let mut machine = LiveVoiceSessionMachine::new(openai_cfg(LiveVoiceMode::Delegation, true));
        assert_eq!(
            machine.phase(),
            LiveVoiceHandshakePhase::WaitingSessionCreated
        );

        let actions = machine.handle_server_event(
            LiveVoiceServerEvent::SessionCreated {
                dialect: Some(OpenAiRealtimeDialect::Xai),
                capabilities: LiveVoiceCapabilities::default(),
            },
            10,
        );
        assert_eq!(
            machine.phase(),
            LiveVoiceHandshakePhase::WaitingSessionUpdated
        );
        assert_eq!(machine.active_dialect(), OpenAiRealtimeDialect::Xai);
        assert!(actions
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(_))));

        // First dialect mismatch flips once (Xai -> Beta) and retries session.update.
        let retry = machine.handle_server_event(
            LiveVoiceServerEvent::Error {
                code: Some("invalid_value".to_owned()),
                param: Some("session.audio".to_owned()),
                message: "bad param".to_owned(),
                non_fatal: false,
                commit_empty: false,
            },
            20,
        );
        assert_eq!(
            machine.phase(),
            LiveVoiceHandshakePhase::WaitingSessionUpdated
        );
        assert_eq!(machine.active_dialect(), OpenAiRealtimeDialect::Beta);
        assert_eq!(retry.len(), 1);
        assert!(matches!(retry[0], LiveVoiceSessionAction::SendTextFrame(_)));

        // Second mismatch (which would normally map Beta -> Ga) refuses another
        // flip and closes with a scrubbed error.
        let fatal = machine.handle_server_event(
            LiveVoiceServerEvent::Error {
                code: Some("invalid_value".to_owned()),
                param: Some("session.modalities".to_owned()),
                message: "still bad sk-super-secret-token-12345".to_owned(),
                non_fatal: false,
                commit_empty: false,
            },
            30,
        );
        match fatal.as_slice() {
            [LiveVoiceSessionAction::CloseSession { error: Some(msg) }] => {
                assert!(!msg.contains("sk-super-secret-token-12345"));
            }
            other => panic!("expected scrubbed CloseSession, got {other:?}"),
        }
    }

    #[test]
    fn openai_ptt_commit_and_empty_commit_error_and_barge_in_yield() {
        let mut machine =
            LiveVoiceSessionMachine::new_ready(openai_cfg(LiveVoiceMode::Delegation, true));

        // Stray SpeechStarted while PTT released does not flush playback.
        assert!(machine
            .handle_server_event(LiveVoiceServerEvent::SpeechStarted, 100)
            .is_empty());

        // Pressing PTT during playback flushes and sends response.cancel.
        let pressed = machine.handle_ptt_pressed(true);
        assert!(pressed
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::FlushPlayback)));
        assert!(pressed
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(f) if f.contains("response.cancel"))));

        // Releasing PTT in OpenAI PTT mode commits audio and arms pending_commit_response.
        let released = machine.handle_ptt_released();
        assert!(released
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(f) if f.contains("input_audio_buffer.commit"))));

        // Non-fatal empty commit clears pending flag so a later InputCommitted won't trigger response.create.
        let err = machine.handle_server_event(
            LiveVoiceServerEvent::Error {
                code: None,
                param: None,
                message: "buffer too small".to_owned(),
                non_fatal: true,
                commit_empty: true,
            },
            150,
        );
        assert!(err.is_empty());
        assert!(machine
            .handle_server_event(LiveVoiceServerEvent::InputCommitted, 160)
            .is_empty());

        // Normal commit -> InputCommitted emits response.create.
        let _ = machine.handle_ptt_released();
        let committed = machine.handle_server_event(LiveVoiceServerEvent::InputCommitted, 200);
        assert!(committed
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(f) if f.contains("response.create"))));
    }

    #[test]
    fn openai_tool_outputs_queue_until_response_done_and_skip_create_on_cancel() {
        let mut machine =
            LiveVoiceSessionMachine::new_ready(openai_cfg(LiveVoiceMode::Delegation, false));

        let call = machine.handle_server_event(
            LiveVoiceServerEvent::ToolCall {
                name: "delegate".to_owned(),
                call_id: "call_1".to_owned(),
                arguments_json: r#"{"kind":"task","text":"Check CI status"}"#.to_owned(),
            },
            1_000,
        );
        // Emits delegate immediately, queues OpenAI function_call_output until response.done.
        assert!(call
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::EmitDelegate(ev) if ev.kind == LiveVoiceDelegateKind::Task && ev.text == "Check CI status")));
        assert!(!call
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(_))));

        // Duplicate call within window is rejected without emitting another delegate.
        let dup = machine.handle_server_event(
            LiveVoiceServerEvent::ToolCall {
                name: "delegate".to_owned(),
                call_id: "call_2".to_owned(),
                arguments_json: r#"{"kind":"task","text":"Check CI status"}"#.to_owned(),
            },
            2_000,
        );
        assert!(!dup
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::EmitDelegate(_))));

        // Cancelled response.done flushes outputs AND playback, but omits response.create.
        let done_cancelled = machine.handle_server_event(
            LiveVoiceServerEvent::ResponseDone {
                cancelled: true,
                status: Some("cancelled".to_owned()),
            },
            2_500,
        );
        assert!(done_cancelled
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::FlushPlayback)));
        let sent: Vec<&str> = done_cancelled
            .iter()
            .filter_map(|a| match a {
                LiveVoiceSessionAction::SendTextFrame(s) => Some(s.as_str()),
                _ => None,
            })
            .collect();
        assert_eq!(sent.len(), 2);
        assert!(sent.iter().all(|s| !s.contains("response.create")));

        // Non-cancelled response.done emits both function_call_output and response.create.
        let _ = machine.handle_server_event(
            LiveVoiceServerEvent::ToolCall {
                name: "delegate".to_owned(),
                call_id: "call_3".to_owned(),
                arguments_json: r#"{"kind":"task","text":"Run tests"}"#.to_owned(),
            },
            3_000,
        );
        let done_ok = machine.handle_server_event(
            LiveVoiceServerEvent::ResponseDone {
                cancelled: false,
                status: Some("completed".to_owned()),
            },
            3_500,
        );
        assert!(done_ok
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(s) if s.contains("response.create"))));
    }

    #[test]
    fn gemini_ptt_open_mic_mute_and_cancelled_tool_calls() {
        let mut ptt = LiveVoiceSessionMachine::new_ready(gemini_cfg(true));
        let start = ptt.handle_ptt_pressed(false);
        assert!(start.iter().any(
            |a| matches!(a, LiveVoiceSessionAction::SendTextFrame(s) if s.contains("activityStart"))
        ));
        let end = ptt.handle_ptt_released();
        assert!(end.iter().any(
            |a| matches!(a, LiveVoiceSessionAction::SendTextFrame(s) if s.contains("activityEnd"))
        ));

        // Cancelled Gemini tool call is skipped completely.
        let _ = ptt.handle_server_event(
            LiveVoiceServerEvent::ToolCallCancelled {
                ids: vec!["gcall_1".to_owned()],
            },
            500,
        );
        let skipped = ptt.handle_server_event(
            LiveVoiceServerEvent::ToolCall {
                name: "delegate".to_owned(),
                call_id: "gcall_1".to_owned(),
                arguments_json: r#"{"kind":"task","text":"Ignore me"}"#.to_owned(),
            },
            600,
        );
        assert!(skipped.is_empty());

        // Slash command is blocked with rejection toolResponse.
        let blocked = ptt.handle_server_event(
            LiveVoiceServerEvent::ToolCall {
                name: "delegate".to_owned(),
                call_id: "gcall_2".to_owned(),
                arguments_json: r#"{"kind":"task","text":"/approve always"}"#.to_owned(),
            },
            700,
        );
        assert!(!blocked
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::EmitDelegate(_))));
        assert!(blocked.iter().any(
            |a| matches!(a, LiveVoiceSessionAction::SendTextFrame(s) if s.contains("rejected"))
        ));

        // Open-mic mute sends Gemini audioStreamEnd.
        let mut open_mic = LiveVoiceSessionMachine::new_ready(gemini_cfg(false));
        let mute = open_mic.handle_mute_changed(true);
        assert!(mute
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::SendTextFrame(s) if s.contains("audioStreamEnd"))));
        assert!(open_mic.handle_mute_changed(false).is_empty());
    }

    #[test]
    fn summary_drain_waits_for_quiet_window_and_respects_hard_timeout() {
        let mut machine = LiveVoiceSessionMachine::new_ready(openai_cfg(LiveVoiceMode::Qa, true));
        let _ = machine.handle_server_event(
            LiveVoiceServerEvent::AudioDelta {
                pcm16_le: vec![0, 0],
                sample_rate: 24_000,
            },
            1_000,
        );
        let _ = machine.handle_server_event(
            LiveVoiceServerEvent::ResponseDone {
                cancelled: false,
                status: Some("completed".to_owned()),
            },
            1_200,
        );
        assert!(machine.is_draining_summary());
        assert_eq!(
            machine.poll_summary_drain(0, 1_200, 1_200 + SUMMARY_QUIET_DRAIN_MS - 1),
            None
        );
        assert_eq!(
            machine.poll_summary_drain(0, 1_200, 1_200 + SUMMARY_QUIET_DRAIN_MS),
            Some(LiveVoiceSessionAction::CloseSession { error: None })
        );
        assert_eq!(
            machine.poll_summary_drain(4_800, 50_000, 1_200 + SUMMARY_DRAIN_TIMEOUT_MS),
            Some(LiveVoiceSessionAction::CloseSession { error: None })
        );
    }

    #[test]
    fn debug_impl_redacts_scrub_token() {
        let cfg = openai_cfg(LiveVoiceMode::Delegation, true);
        let cfg_dbg = format!("{cfg:?}");
        assert!(!cfg_dbg.contains("sk-super-secret-token-12345"));
        let machine = LiveVoiceSessionMachine::new(cfg);
        let m_dbg = format!("{machine:?}");
        assert!(!m_dbg.contains("sk-super-secret-token-12345"));

        let dial = crate::LiveVoiceDialRequest {
            dial_url: "wss://generativelanguage.googleapis.com/ws/test?key=secret-key".to_owned(),
            authorization_header: Some("Bearer super-secret-bearer".to_owned()),
            uses_query_key: true,
        };
        let dial_dbg = format!("{dial:?}");
        assert!(!dial_dbg.contains("secret-key"));
        assert!(!dial_dbg.contains("super-secret-bearer"));
    }

    #[test]
    fn sync_ptt_active_prevents_yield_flush_race_and_caps_cancelled_gemini_ids() {
        let mut machine =
            LiveVoiceSessionMachine::new_ready(openai_cfg(LiveVoiceMode::Delegation, true));
        let _ = machine.handle_ptt_pressed(false);
        // Simulate UI/mute clearing the atomic before capture thread polls PttReleased.
        machine.sync_ptt_active(false);
        assert!(machine
            .handle_server_event(LiveVoiceServerEvent::SpeechStarted, 10)
            .is_empty());
        let done = machine.handle_server_event(
            LiveVoiceServerEvent::ResponseDone {
                cancelled: true,
                status: Some("cancelled".to_owned()),
            },
            20,
        );
        assert!(!done
            .iter()
            .any(|a| matches!(a, LiveVoiceSessionAction::FlushPlayback)));

        let mut gemini = LiveVoiceSessionMachine::new_ready(gemini_cfg(true));
        let ids: Vec<String> = (0..(MAX_CANCELLED_GEMINI_CALL_IDS + 10))
            .map(|i| format!("c_{i}"))
            .collect();
        let _ = gemini.handle_server_event(LiveVoiceServerEvent::ToolCallCancelled { ids }, 10);
        assert_eq!(
            gemini.cancelled_gemini_call_ids.len(),
            MAX_CANCELLED_GEMINI_CALL_IDS
        );
        assert!(!gemini.cancelled_gemini_call_ids.contains("c_0"));
        assert!(gemini
            .cancelled_gemini_call_ids
            .contains(&format!("c_{}", MAX_CANCELLED_GEMINI_CALL_IDS + 9)));
    }
}
