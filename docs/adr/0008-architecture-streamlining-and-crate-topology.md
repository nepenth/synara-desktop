# ADR 0008: Architecture Streamlining, Typed-Only Core Boundary, Multi-Crate Topology, and Non-Matrix Shared Engines

Originally accepted: 2026-12-28.

Last reviewed: 2026-12-28.

Status: Accepted.

This ADR amends specific portions of [ADR 0003](0003-shared-native-rust-core.md),
[ADR 0004](0004-rust-language-boundaries.md), and
[ADR 0005](0005-native-media-handle-channel.md). It preserves all durable
correctness, privacy, native-UI, and opaque-media invariants established by
ADRs 0001–0007.

## Context

Synara's post-cutover architecture already achieved its primary strategic goal:
one shared Rust Matrix engine (`crates/synara-core`), a React/TypeScript
desktop presenter (`synara/`) inside Tauri 2 (`src-tauri/`), and a native
SwiftUI iOS presenter (`synara-ios/`). There is zero first-party C/C++ in the
repository.

An architecture and codebase audit completed on 2026-12-28 identified concrete
structural friction left over from the migration era:

1. **Dead generic command/envelope plumbing:** Production desktop callers now
   invoke typed Rust methods on `Core`, and iOS invokes typed UniFFI methods on
   `SharedCore`. `Core::command`, `CommandRegistry`, `CommandEnvelope`, the
   `#[cfg(test)]` JSON adapter layer, and the unused `Platform::emit` /
   `MatrixIpcEnvelope` sink remain only as historical scaffolding while adding
   compilation weight and confusing boundary documentation.
2. **Monolithic shared crate and feature-flag NSE isolation:** Keeping roughly
   197k lines of shared Rust inside one `crates/synara-core` crate slows
   incremental rebuilds and relies on Cargo feature flags plus custom Node/shell
   audits to guard the iOS notification service extension's (`synara-nse-core`)
   25 MB executable size budget (currently ~20.5 MB on unsigned device Release).
3. **Duplicated non-Matrix engines across shells:** Rich social embed fetchers
   (Facebook video/reel and X post cards), MSC1767 voice-message waveform/duration
   math, and Live Voice session state-machine/timer/delegation logic are
   duplicated across desktop Rust, desktop TypeScript, and iOS Swift.
4. **Residual desktop Matrix session ownership:** Desktop still holds a
   `ManagedMatrixSession` client owner inside `src-tauri/src/matrix/auth/` and
   retains a direct production `matrix-sdk` dependency in `src-tauri/Cargo.toml`,
   unlike iOS where `SharedCore` owns the live SDK client directly.
5. **Migration-era JS governance and legacy UI primitives:** Completed
   `matrix-rust-sdk` migration governance scripts remain in `scripts/`,
   `scripts/check-synara-core-swift-scaffold.mjs` statically parses Rust and
   Swift source with ~2.7k lines of JavaScript, and Cinny's `folds` UI package
   is still imported across 377 renderer files despite ADR 0006's unified design
   system.

## Decisions

### 1. Typed-only Core boundary (amends ADR 0004 and ADR 0005)

- Retire `Core::command`, `CommandRegistry`, `CommandEnvelope`,
  `CommandResponseEnvelope`, the test-only JSON adapter wrappers under
  `crates/synara-core/src/core/`, and the unused `Platform::emit` /
  `MatrixIpcEnvelope` event sink.
- Desktop calls typed Rust methods on `Core` directly; iOS calls typed UniFFI
  methods on `SharedCore`; live events flow through typed owner emit callbacks.
- Retain `MatrixIpcError` / `MatrixIpcErrorCategory`, wire-counter guards, the
  1 MiB bounded-payload constant (`MAX_ENVELOPE_PAYLOAD_JSON_BYTES`) where
  typed APIs enforce request size limits, and the desktop Tauri `matrix_*`
  invoke census contract test (which protects the React-facing Tauri command
  surface, distinct from the retired in-process JSON envelope).
- Hard invariant unchanged: passwords, recovery secrets, OAuth client secrets,
  local filesystem paths, and media/attachment bytes must never cross generic
  JSON or untyped command boundaries or appear in logs. They require dedicated
  narrow typed APIs (with zeroization for secrets) or ADR 0005 dedicated byte
  channels.

### 2. Multi-crate Rust workspace topology (amends ADR 0003)

ADR 0003's single-crate phrasing ("one workspace crate, `crates/synara-core`")
is amended to authorize a small, purpose-scoped multi-crate workspace while
retaining `crates/synara-core`, `crates/synara-nse-core`, and
`crates/synara-core-bindgen`:

- **`crates/synara-types`:** Pure shared boundary DTOs, closed error types,
  and protocol bounds with conditional `ts-rs` derives. Zero `matrix-sdk`,
  network, async runtime, or `uniffi` dependencies (single-crate
  `uniffi-bindgen --crate synara_core` keeps UniFFI mirror enums such as
  `RoomEncryptionStatus` inside `crates/synara-core/src/shared_core_ffi/`).
- **`crates/synara-embeds`:** SSRF-guarded Facebook video/reel and X post embed
  fetchers and metadata parsers. Linked only by full desktop and iOS app graphs;
  never reachable from `synara-nse-core`.
- **`crates/synara-live-voice`:** Pure Sans-IO Live Voice protocol codec,
  session state machine, dialect fallback, probe flow, prebuffer/drain/barge-in
  policy, and delegation deduplication. Zero socket, TLS, or audio-device
  dependencies.
- **`crates/xtask`:** Rust-native workspace governance (Cargo metadata feature
  isolation checks, Swift/UniFFI scaffold verification, and API boundary
  audits) replacing fragile JS-parses-Rust static scripts.

Cargo's dependency graph becomes the primary compile-time enforcement boundary
keeping `synara-nse-core` minimal, complemented by executable-size regression
checks in CI.

### 3. Non-Matrix shared engines and Sans-IO Live Voice boundary (clarifies ADR 0004)

- **Rich social embeds:** URL parsing, host allowlists, public-IP SSRF checks,
  bounded redirect policies, HTML/JSON extraction, and CDN allowlist pinning
  belong in `crates/synara-embeds` so desktop and iOS enforce identical
  security and parsing rules.
- **Voice-message math:** MSC1767 waveform peak extraction, normalization, and
  duration bounds belong in shared Rust alongside `app/audio_container.rs`.
  Microphone capture and audio-session lifecycle (`MediaRecorder`,
  `AVAudioRecorder`, `AVAudioSession`, `cpal`) remain platform-owned.
- **Live Voice (Sans-IO split):** Protocol framing, session state transitions,
  timers/deadlines (as explicit inputs/outputs), dialect fallback, prebuffer,
  quiet-drain, barge-in, and delegation deduplication belong in
  `crates/synara-live-voice`. Platform shells retain **both**:
  - PCM audio I/O and audio-session lifecycle (`cpal` on desktop;
    `AVAudioEngine` / `AVAudioSession` on iOS), and
  - native WebSocket transport (`tokio-tungstenite` on desktop;
    `URLSessionWebSocketTask` on iOS). Keeping `URLSession` on iOS preserves
    Apple ATS, private/MDM CA trust stores, system proxy policy, constrained
    network handling, and background audio lifecycle without shipping a second
    TLS stack to Apple devices.

### 4. Unified Core-owned session lifecycle across desktop and iOS

Desktop `ManagedMatrixSession` in `src-tauri/src/matrix/auth/` is scheduled to
converge onto the same Core-owned live `Client` and owner-lifecycle shape that
iOS `SharedCore` already uses. Completing this unification allows
`src-tauri/Cargo.toml` to drop its direct production `matrix-sdk` dependency
(retaining `[dev-dependencies]` only where live Synapse proof tests construct
independent peer clients) and removes the remaining dual-owner seam in desktop
shell adapters.

### 5. Rust `xtask` governance, completed-script pruning, and `folds` retirement

- Completed `matrix-rust-sdk` migration governance scripts (traceability v2,
  migration task-packet validator, and the p0.6 baseline harness) are retired
  from `scripts/` and `package.json`. Historical dossiers under
  `docs/matrix-rust-sdk/` remain preserved as provenance.
- Before splitting `crates/synara-core` into multiple crates, replace the
  hardcoded path/regex checks in `scripts/check-synara-core-swift-scaffold.mjs`
  with module-aware `cargo_metadata`-driven checks in `crates/xtask`, and move
  the iOS NSE executable-size regression guard onto standard iOS PR checks.
- Incrementally retire Cinny's `folds` UI package in `synara/` onto Synara's
  accepted [ADR 0006](0006-interactive-control-design-language.md) primitives,
  starting by primitive rather than deferring until Rust refactoring completes.

## Rejected alternatives

1. **Introduce C++ into the monorepo:** Rejected. The repository currently has
   zero first-party C/C++ (only transitive `-sys` bindings). Introducing C++
   would weaken memory-safety guarantees in an E2EE and agent-approval client,
   add a second FFI toolchain alongside UniFFI and `ts-rs`, complicate
   cross-compilation across macOS, Linux, Windows, and four Apple slices, and
   pressure the iOS NSE 25 MB executable budget without offering capabilities
   unavailable in Rust.
2. **Rewrite desktop UI in Rust (GPUI, Iced, Slint, Dioxus, egui) or C++ (Qt):**
   Rejected. ADR 0006 and ADR 0007 were just jointly accepted across React and
   SwiftUI; a UI rewrite would discard mature Slate editor, selection, IME,
   accessibility, `pdfjs-dist`, and Prism integrations for multi-quarter churn.
3. **Move iOS Live Voice WebSocket transport from `URLSession` into
   `tokio-tungstenite`:** Rejected for now. Replacing `URLSessionWebSocketTask`
   alters certificate trust (private/MDM CAs), system proxy behavior,
   constrained-network handling, and iOS background socket lifecycle while
   adding `tokio-tungstenite`/TLS weight. A Sans-IO Rust engine delivers the
   shared-logic benefit without those regressions.
4. **Add new engines directly to the monolithic `synara-core` without
   NSE-isolation boundaries:** Rejected because it increases compile time and
   risks regressing the `synara-nse-core` binary budget.
5. **Delete the desktop Tauri `matrix_*` invoke census when retiring
   `Core::command`:** Rejected. React still invokes Tauri `matrix_*` commands;
   the census guards that live shell surface independently of the retired
   in-process JSON envelope.

## Consequences

- **Positive:** Deletes dead test-only IPC scaffolding and migration scripts
  immediately (Phase 1); targets removing duplicated embed/voice/Live-Voice
  logic across three languages (Phase 2), enforcing NSE isolation via Cargo's
  dependency graph (Phases 2–4), aligning desktop and iOS session ownership
  (Phase 4), speeding incremental Rust builds, and retiring legacy `folds` UI
  primitives cleanly (Phase 5).
- **Trade-off:** Multi-crate workspaces require explicit crate boundaries,
  updated `ci-scopes.sh` and scaffold-check paths, and disciplined
  cross-platform verification per phase.
- **Migration order:** Governed by the
  [streamlining and Rust consolidation plan](../streamlining-and-rust-consolidation-plan.md).
  Phases execute strictly with rollback boundaries and do not claim closure of
  existing open live-device proof gates (APNs/NSE, two-client receipts/actions,
  own-device verification, real-device media measurement).

## Related decisions

- [ADR 0001 — iOS repository layout](0001-ios-repository-layout.md)
- [ADR 0002 — native iOS architecture](0002-ios-architecture.md)
- [ADR 0003 — shared native Rust core](0003-shared-native-rust-core.md)
- [ADR 0004 — Rust and platform ownership boundaries](0004-rust-language-boundaries.md)
- [ADR 0005 — native media handle and byte channels](0005-native-media-handle-channel.md)
- [ADR 0006 — unified interface design system & interactive controls](0006-interactive-control-design-language.md)
- [ADR 0007 — holistic UX philosophy & interaction architecture](0007-holistic-ux-interaction-architecture.md)
- [Streamlining and Rust consolidation plan](../streamlining-and-rust-consolidation-plan.md)
