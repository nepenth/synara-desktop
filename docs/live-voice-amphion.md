# AmphionLive Full-Duplex Voice & Spoken Summary (`/ws/amphionlive`)

Synara Desktop and Synara iOS include an opt-in **Beta Live Voice** integration that connects natively to a user-configured [AmphionLive](https://github.com/amphion-ai) `/ws/amphionlive` WebSocket endpoint for:

1. **Full-duplex voice conversation + Matrix-native agent delegation:** Speak directly to an Omni voice model (16 kHz PCM16 uplink → 48 kHz PCM16 downlink). When the model emits `tool_call(name="delegate")`, Synara posts a normal E2EE Matrix message into the active room so Hermes Agent handles tool calls, web lookups, and Synara approval cards natively.
2. **One-click spoken Voice Summary:** Summarize any long timeline message in 1–2 spoken sentences over a mic-free `"qa"` session (`tools=None`) that automatically closes with `session.end` once playback finishes, freeing single-session (`max_sessions=1`) backends.
3. **Optional closed-loop spoken agent updates:** While a `"delegation"` call is active and **Read agent replies aloud** (`Read replies`) is enabled, new replies and approval prompts from configured agents in that room are sanitized and injected as `input.text` (`role: "tool"`, trained `result done\n...` prefix with optional `spoken` ≤ 600 chars).
4. **Zero idle clutter & dedicated Settings → Voice:** Configured rooms show only a compact waveform trigger in the room header (plus a 1-click **Voice Summary** icon on Desktop's hover action rail for messages > 200 chars). The floating Live Voice HUD appears only when a session or summary is active, with unified **Hold to talk** / **Open mic**, contextual **Mute**, and **Read replies** controls across Desktop and iOS.

---

## Architecture & Security Boundaries

### 1. Shared Policy & Protocol Core (`crates/synara-core/src/app/live_voice.rs`)
Both Desktop (`src-tauri`) and iOS (`SynaraCore` via UniFFI) share a single source of truth for:
- **Endpoint policy:** Enforces `wss://` everywhere; restricts cleartext `ws://` strictly to literal loopback (`localhost`, `127.0.0.1`, `[::1]`). Rejects embedded credentials and secret query parameters (`token`, `access_token`, `auth`, `bearer`, `api_key`, etc.).
- **Voice presets:** Exact five packaged AmphionLive voices: `serena` (default), `vivian`, `sohee`, `ono_anna`, `ryan`.
- **Matrix account-data sync (`in.synara.live_voice`):** Syncs non-secret preferences (`endpoint_url`, `voice`, `ptt_mode`, `auto_speak_agent_replies`) across Desktop and iOS.
- **E2EE Bearer Token Sync (`crates/synara-core/src/app/live_voice_token.rs`):** Encrypts the bearer token in a padded XChaCha20-Poly1305 envelope (`in.synara.live_voice.token`, blocked from raw account-data/Developer Tools APIs) sealed under a 256-bit account key (`in.synara.live_voice.key.v1`) backed by Matrix Secret Storage (SSSS) and Olm-encrypted verified own-device sharing. Falls back gracefully to device-local OS Keyring / app-private iOS Keychain if the session is unverified and Recovery is not unlocked yet, auto-syncing once unlocked. Raw tokens are never exposed to the Desktop WebView.
- **Continuous 80 ms duplex frame clock (`LiveVoiceUplinkFramer`):** Always emits exact 2,560-byte (1,280 samples @ 16 kHz mono PCM16 LE) frames — transmitting zero-PCM silence when muted, Push-to-Talk released, playback-active, or running a mic-free `"qa"` Voice Summary — so the server's duplex frame clock never stalls.
- **Voice Summary sanitizer:** Strips closed and unclosed fenced code blocks, inline code, PEM blocks, JWTs, Matrix tokens (`syt_...`), API keys (`sk-`, `ghp_`, `AKIA`, 40+ hex), and URLs; strips control/bidi characters; wraps untrusted text in `<message_data>...</message_data>` delimiters; and caps excerpts to 2,000 characters.
- **Hands-free delegation safety rails:**
  - Hard-blocks leading `/` and `!` commands (even after invisible/control/bidi prefixes) so prompt-injected speech cannot emit `!approve always`, `!yolo`, or `/model`.
  - Maps `kind: "cancel"` strictly to `/stop` (no model-controlled suffix) and `kind: "interrupt"` to `/steer <safe text>`.
  - Deduplicates identical delegated requests within a 30-second window.
  - Attaches configured room agent `@mention`s (handling 3-member rooms with silent alert bots where Hermes enforces `MATRIX_REQUIRE_MENTION`) and pins to the active thread root when in a thread.

### 2. Native Transport & Credential Isolation
- **Desktop (`src-tauri/src/desktop_live_voice.rs`):** All WebSocket (`tokio-tungstenite` + `rustls`) and audio (`cpal` + Butterworth anti-aliasing decimation) live in Rust. `src-tauri/tauri.conf.json` CSP stays unchanged (`connect-src` allows zero `ws:`/`wss:`/`http:`/`https:` from the WebView). The Bearer token is stored write-only in the OS keyring (`app.synara.desktop.live-voice` / `amphion-bearer-token`), wrapped in `zeroize::Zeroizing<String>`, never returned to the WebView, and torn down cleanly on app exit and logout.
- **iOS (`synara-ios/Synara/Services/LiveVoiceService.swift`):** Uses native `URLSessionWebSocketTask` (with `Authorization: Bearer <token>` upgrade header only) + `AVAudioEngine` with hardware Voice Processing I/O (`.voiceChat`, `.allowBluetoothHFP`) and `UIBackgroundModes: audio` for hands-free in-car / screen-locked continuity. The Bearer token is stored in an **app-private** Keychain access group (`$(AppIdentifierPrefix)com.whylandcreative.synara`, NOT shared with the Notification Service Extension) and cleared on logout/local wipe.

### 3. `/ws/amphionlive` Wire Contract
- **Upgrade auth:** `Authorization: Bearer <token>` HTTP header only (never query strings).
- **Handshake:** Client sends `{"type":"session.start","mode":"delegation"|"qa","voice":"serena","input_sample_rate":16000,"output_sample_rate":48000}` and waits for `{"type":"session.ready",...}` before capturing microphone audio or injecting text.
- **Uplink binary frames:** Continuous 80 ms frames of 16 kHz mono PCM16 LE (2,560 bytes).
- **Downlink binary frames:** 48 kHz mono PCM16 LE chunks (bounded jitter buffer ≤ 2.0 s).
- **Barge-in (`yield`):** On `{"type":"yield",...}` or `{"type":"reply.done","reason":"yield"}`, clients immediately flush queued downlink audio and clear the playback mute guard.
- **Text injection:** `{"type":"input.text","role":"user"|"tool","text":"...","spoken":"..."}` (`spoken` ≤ 600 chars included only when `role == "tool"` and `text` starts with `"result "`).
- **Close:** Sends `{"type":"session.end"}` cleanly before closing the socket.
