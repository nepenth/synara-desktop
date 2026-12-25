# Synara Live Voice (OpenAI Realtime & Gemini Live)

Synara's Live Voice & Voice Summary architecture connects Desktop (macOS, Linux, Windows) and iOS natively to any **OpenAI Realtime (`/v1/realtime`)** or **Google Gemini Live (`BidiGenerateContent`)** full-duplex omni voice endpoint, while keeping WebView CSP unchanged and credentials isolated.

## Supported Protocols

1. **OpenAI Realtime (`/v1/realtime`)** — Default protocol. Works with OpenAI (`gpt-realtime`), xAI Grok Voice Agent (`wss://api.x.ai/v1/realtime`), vLLM `/v1/realtime`, Azure OpenAI, LiteLLM, and self-hosted Realtime gateways (such as an AmphionLive `/v1/realtime` adapter).
   - Synara automatically detects the `session.update` dialect (`ga`, `xai`, or `beta`) from the server's `session.created` event, honors advertised PCM sample rates (`{8000, 16000, 22050, 24000, 32000, 44100, 48000}`) from both `session.created` and `session.updated`, and performs a single fallback flip if `error.param` indicates a dialect mismatch.
   - Mode tool policy: **Room Delegation** advertises the `delegate` client tool (`tool_choice: "auto"`), **General Live Voice** omits `instructions`, `tools`, and `tool_choice` so the endpoint keeps its native system prompt and server-side tools (such as web search or MCP tools) without exposing room delegation, and **Voice Summary / QA** sends `tools: []` and `tool_choice: "none"`.
   - Auth: `Authorization: Bearer <token>` HTTP upgrade header only (never query strings).
2. **Google Gemini Live (`BidiGenerateContent` v1beta)** — Direct WebSocket support for `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent` (and custom proxies).
   - Sends `setup` (`responseModalities: ["AUDIO"]`, `outputAudioTranscription: {}`, optional `speechConfig` omitted when voice is blank, `tools` omitted in Voice Summary mode, and `realtimeInputConfig.automaticActivityDetection` disabled in Hold-to-talk mode).
   - Streams 16 kHz PCM16 LE via `realtimeInput.audio` (`activityStart`/`activityEnd` in Hold-to-talk, `audioStreamEnd` on Open-mic mute) and decodes 24 kHz PCM16 LE from `serverContent.modelTurn.parts[].inlineData`.
   - Security pinning: `?key=<token>` is attached strictly in memory ONLY when connecting to the exact official `generativelanguage.googleapis.com` `BidiGenerateContent` path; custom Gemini proxy hosts receive `Authorization: Bearer <token>` instead and never receive `?key=`.

## Dynamic Voice Discovery

- Clicking **Test & refresh voices** (or saving valid credentials in **Settings → Voice**) opens an ephemeral native WebSocket probe:
  - **OpenAI Realtime:** reads `session.created` (sanitizing any `voices` list up to 64 IDs matching `^[A-Za-z0-9._:-]{1,64}$`), and if no voices were included, sends an optional `{"type":"capabilities.get"}` frame (1.2 s timeout; unknown-event errors on stock OpenAI/xAI/vLLM are ignored cleanly).
  - **Gemini Live:** sends a minimal `setup` frame and verifies `setupComplete`.
- If the endpoint publishes voices, Synara renders them dynamically as selectable chips alongside **Server default** (`""`); otherwise, users can select **Server default** or type any model-supported Voice ID without hardcoded allowlist clamping.

## Security & Sync Posture

- **Zero WebView network relaxations:** Audio capture/playback (`cpal` / `AVAudioEngine`) and WebSocket transport (`tokio-tungstenite` / `URLSessionWebSocketTask`) live entirely in native Rust/Swift.
- **Settings & Secret Sync:** Non-secret settings (`protocol`, `endpoint_url`, `model`, `voice`, `ptt_mode`, `auto_speak_agent_replies`) sync across devices via Matrix global account data (`in.synara.live_voice`). API keys / access tokens are sealed in a 512-byte padded XChaCha20-Poly1305 envelope (`in.synara.live_voice.token`, excluded from raw account-data/DevTools APIs) backed by Matrix Secret Storage (SSSS) + Olm verified own-device sharing, with automatic OS Keyring / app-private iOS Keychain fallback.
- **Error scrubbing & DoS bounds:** All transport errors scrub tokens and sensitive query keys before reaching logs or UI. Inbound frames are capped at 1 MiB, base64 audio deltas at 350,000 chars / 192 KiB decoded (even PCM16 length), and delegation text is guarded against Matrix slash/bang command injection across all Unicode line breaks and confusables.

## Self-Hosted `/v1/realtime` Gateway Spec (e.g., Spark `amphion-edge`)

To expose a local omni voice backend (such as AmphionLive on a 2× DGX Spark cluster) to Synara and any OpenAI Realtime client:

1. Serve `/v1/realtime` over `wss://` requiring `Authorization: Bearer <token>` on upgrade (reject query credentials; return `error` without closing the socket on unknown client events).
2. Emit `session.created` immediately on connect using the **xAI/hybrid** shape (top-level `voice`, no `type: "realtime"`, no `output_modalities`, no flat `*_audio_format`), explicitly advertising native rates and available voices:
   ```json
   {
     "type": "session.created",
     "session": {
       "model": "AmphionLive-1.0-4B-FP8",
       "voice": "serena",
       "voices": ["serena", "vivian", "sohee", "ono_anna", "ryan"],
       "audio": {
         "input": { "format": { "type": "audio/pcm", "rate": 16000 } },
         "output": { "format": { "type": "audio/pcm", "rate": 48000 } }
       }
     }
   }
   ```
3. Optionally answer `{"type":"capabilities.get"}` before claiming any `max_sessions=1` GPU slot with `{"type":"capabilities","model":"...","default_voice":"serena","voices":[...],"input_sample_rate":16000,"output_sample_rate":48000}`.
4. Accept `session.update` (`voice`, optional `instructions`/`tools`/`tool_choice`, `turn_detection`, `audio`) and reply `session.updated` (echoing authoritative `audio.output.format.rate`, e.g. `44100` or `48000`, so clients resync if the server clamps sample rate). Treat omitted `tools`/`tool_choice` as **General Live Voice** (preserving server-side tools), `tools: []` / `tool_choice: "none"` as tool-disabled **QA / Voice Summary** mode, `turn_detection.type: "server_vad"` as Open mic, and `turn_detection.type: null` as Hold-to-talk (`input_audio_buffer.commit` → `input_audio_buffer.committed` → `response.create`).
5. Decode base64 PCM16 LE mono from `input_audio_buffer.append` into the backend's internal 80 ms 16 kHz frames (generating server-side silence padding when idle so clients never need a silence clock).
6. Stream 48 kHz PCM16 LE output chunks as base64 in `response.output_audio.delta` (once per chunk) and text deltas in `response.output_audio_transcript.delta`, ending turns with `response.done`.
7. Emit `delegate` tool calls as `response.function_call_arguments.done` (`name: "delegate"`, `call_id`, JSON-string `arguments`), accept `conversation.item.create` (`type: "function_call_output"`) + `response.create`, and map server-side barge-in (`yield`) to `input_audio_buffer.speech_started` + `response.done` (`status: "cancelled"`).
8. Handle Voice Summary and Read Replies via standard `conversation.item.create` (`type: "message"`, `role: "user"`, `content: [{ "type": "input_text", "text": "..." }]`) + `response.create` (`response: { "tool_choice": "none" }`).
