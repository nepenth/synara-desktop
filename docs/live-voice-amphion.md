# Native Live Voice (AmphionLive) Integration

This feature adds an opt-in, native Rust full-duplex voice client and one-click spoken **Voice Summary** action for Synara Desktop, targeting any [AmphionLive](https://github.com/AmphionTeam/AmphionLive) `/ws/amphionlive` endpoint.

## Architecture & Security Invariants

1. **Zero CSP Weakening (`src-tauri/tauri.conf.json` unchanged):**
   - Both `cpal` audio I/O and the `tokio-tungstenite` (`rustls`) WebSocket transport run exclusively in native Rust (`src-tauri/src/desktop_live_voice.rs`).
   - Production WebView `connect-src` continues to forbid `ws:`, `wss:`, `http:`, and `https:` blanket rules (`csp_tests` remains unchanged and green).
2. **Write-Only OS Keyring Credential Isolation:**
   - The voice-only bearer token is stored under a dedicated keyring service (`app.synara.desktop.live-voice` / `amphion-bearer-token`), completely separate from Matrix session credentials.
   - `desktop_live_voice_status` returns only `hasToken: boolean` — raw bearer tokens are never returned to the WebView and are wrapped in `zeroize::Zeroizing<String>` in memory.
   - Plaintext `ws://` is restricted to loopback hosts (`127.0.0.1`, `localhost`, `[::1]`) unless explicitly opted in for private LAN deployments (`allowInsecureLanWs`).
3. **v1 Anti-Howl Audio Contract:**
   - Capture opens the OS default input device at its native sample rate and resamples off the realtime audio callback to 16 kHz mono PCM16 in exact 80 ms frames (`2,560` bytes).
   - Playback receives 48 kHz mono PCM16 frames, resamples to the OS default output device rate, and caps buffering at 2.0 s.
   - Defaults to **Push-to-Talk (`pttMode: true`)** plus a **strict hard mic-mute while assistant playback is active** (with a 250 ms acoustic tail guard) so laptop speakers cannot create acoustic feedback loops.
   - Zero PCM audio is ever written to disk, and zero tool or summary contents are logged.
4. **Matrix-Native Agent Delegation (Zero Agent Sidecar Required):**
   - When the Omni model emits a `tool_call` with `name: "delegate"`, Rust emits `synara://live-voice-delegate` to the main window.
   - `LiveVoiceBar` dispatches the delegated prompt as a normal E2EE Matrix message in the active room via Synara's existing `sendPlainTextWithNativeOwner` path. Any Matrix-connected agent in the room executes heavy tool work and posts replies and native approval cards directly in-room.
5. **One-Click Spoken Voice Summary:**
   - Each text message in the timeline offers a **Voice Summary** menu action on desktop.
   - Before invoking `input.text`, native Rust (`sanitize_for_voice_summary`) strips fenced code blocks, bare URLs, and common API tokens/keys, and caps the excerpt to ~500 tokens (`2,000` chars) for a 1–2 sentence spoken recap.

## Configuration

Open **Settings -> Advanced -> Experimental -> Live voice**:
- Set the WebSocket URL (for example, `wss://voice.example.com/ws/amphionlive` or `ws://127.0.0.1:8765/ws/amphionlive`).
- Optionally paste the voice endpoint bearer token (saved write-only into the OS keyring).
- Choose the voice preset (default `serena`) and Push-to-Talk mode.

## iOS / CarPlay Follow-Up Notes

This PR scopes the reference implementation to Desktop (`src-tauri` + React). A future iOS follow-up should pair the shared WebSocket protocol contract with:
- `AVAudioSession` configured with `.playAndRecord`, `.voiceChat`, `.allowBluetoothHFP` (hardware VPIO AEC + CarPlay / hands-free mic routing), and
- Push-to-Talk / CarPlay audio session interruption handling.
