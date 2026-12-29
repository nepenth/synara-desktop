# Streamlining and Rust Consolidation Plan

Accepted: 2026-12-28.

Governing decision:
[ADR 0008 — Architecture Streamlining, Typed-Only Core Boundary, Multi-Crate Topology, and Non-Matrix Shared Engines](adr/0008-architecture-streamlining-and-crate-topology.md).

This plan executes Synara's post-cutover streamlining in phased,
independently verifiable slices. It optimizes for **net deletion first**,
**compile-time isolation of `synara-nse-core`**, **zero regression to iOS
trust/background audio**, and **keeping React/TS + SwiftUI** (no C++ adoption
and no Rust desktop UI rewrite).

## Guiding constraints

- **No C++ and no UI rewrite:** Desktop remains Tauri 2 + React/TypeScript; iOS
  remains native SwiftUI.
- **NSE executable budget:** `synara-nse-core` must remain well below the
  25 MB shipping executable ceiling (`SYNARA_NSE_MAX_EXECUTABLE_BYTES=25000000`,
  recently measured at 20,537,144 bytes on unsigned device Release). Every new
  crate or dependency is treated as an NSE graph check until proven unreachable
  by `cargo tree -p synara-nse-core`.
- **API compatibility during cleanup:** Phase 1 must leave the Swift API
  snapshot, TypeScript DTOs, and desktop Tauri `matrix_*` command names
  unchanged.
- **Open live-proof gates stay visible:** Structural refactoring does not close
  the open real-world proof gates recorded in
  [ACTIONS.md](future-projects/rust-ownership-expansion/program/ACTIONS.md):
  physical APNs/NSE delivery, two-client live receipts and timeline actions,
  live own-device verification, Hermes approval expiry/identity readback, and
  real-device media memory/cancellation measurements.

## Phase order and acceptance gates

| Phase | Goal | Key deliverables | Acceptance gate | Rollback boundary |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 0** | Lock governance before code changes | Accept ADR 0008; amend ADRs 0003/0004/0005; update ADR & docs indexes; publish this plan | `npm run check:docs`, `node scripts/check-workflows.mjs` | Single docs commit |
| **Phase 1A** | Retire dead in-process IPC scaffolding | Remove `Core::command`, `CommandRegistry`, `CommandEnvelope`, `CommandResponseEnvelope`, `#[cfg(test)]` JSON adapter wrappers, and unused `Platform::emit` / `MatrixIpcEnvelope` sink; keep `MatrixIpcError`, wire counters, `MAX_ENVELOPE_PAYLOAD_JSON_BYTES`, and the 244-name desktop Tauri invoke census; port business-logic tests in `core/tests.rs` to typed `Core::*` calls | Full workspace `fmt`, `clippy -D warnings`, `cargo test` (incl. `search-index,x509-identity`), `src-tauri` tests, feature-boundary scripts, `check-matrix-boundaries`, `check-synara-core-swift-scaffold`, Swift snapshot + `ts-rs` clean | Single Rust commit (wire & Swift API unchanged) |
| **Phase 1B** | Prune completed migration-era governance scripts | Remove `feature-parity-traceability-v2`, `matrix-rust-governance`, `matrix-rust-p0.6-baseline-harness` and their tests; remove obsolete `package.json` script and CI `fetch-depth: 0` note | `node --test scripts/__tests__/*.test.mjs`, all `check:*` repository contracts, `check:docs`, `check-workflows` | Single scripts/CI commit |
| **Phase 2A** | Shared rich social embeds (`crates/synara-embeds`) | Move Facebook video/reel and X post URL parsing, host allowlists, public-IP SSRF checks, redirect caps, HTML/JSON extraction, and CDN pinning into `crates/synara-embeds`; wire desktop + iOS `SynaraCore`; verify unreachable from `synara-nse-core` | Unit + adversarial SSRF/redirect tests, `cargo tree -p synara-nse-core` proof, desktop & iOS embed tests pass | Crate addition + per-shell cutover commits |
| **Phase 2B** | Shared MSC1767 voice-message math | Move pure waveform peak extraction, normalization, and duration validation alongside `crates/synara-core/src/app/audio_container.rs`; keep capture & `AVAudioSession` in shells | Parity unit tests against existing TS/Swift fixtures | Single Core + shell adapter commit |
| **Phase 2C** | Pure Sans-IO Live Voice (`crates/synara-live-voice`) | Move protocol framing, session state machine, timers/deadlines, dialect fallback, probe flow, prebuffer/drain/barge-in, and delegation dedupe into `crates/synara-live-voice`; retain `cpal` + `tokio-tungstenite` on desktop and `AVAudioEngine` + `URLSessionWebSocketTask` on iOS | Deterministic state-machine tests, `cargo tree -p synara-nse-core` clean, desktop & iOS Live Voice tests pass | Crate + per-shell wiring commits |
| **Phase 3** | Rust `crates/xtask` governance & NSE PR gate | Build `crates/xtask` with `cargo_metadata`-driven feature-isolation, module-aware Swift/UniFFI scaffold verification (replacing `scripts/check-synara-core-swift-scaffold.mjs`), and run the NSE executable-size guard on standard iOS PRs | `cargo xtask check` matches/exceeds retired JS checks; `scripts/ios-test-inputs.mjs` updated | Keep JS wrapper until parity verified, then delete |
| **Phase 4** | Unified Core session ownership + `crates/synara-types` | Move desktop `ManagedMatrixSession` (`src-tauri/src/matrix/auth/`) into Core-owned session lifecycle matching iOS `SharedCore`; drop direct prod `matrix-sdk` from `src-tauri/Cargo.toml` (keep `[dev-dependencies]` for Synapse proofs); extract `crates/synara-types` with conditional `ts-rs`/`uniffi` derives; thin `src-tauri/src/bridge/` and `synara-ios/Synara/Services/` | Full Rust + desktop + iOS + Synapse proof suites; `src-tauri` prod dependency graph contains no direct `matrix-sdk` | Staged per-domain cutovers; reversible per commit |
| **Phase 5** | Retire `folds` onto ADR 0006 primitives | Replace 377 TS/TSX `folds` imports incrementally by primitive (`Spinner`, `Chip`, `Button`, `Text`, `Box`, `Dialog`, `Menu`); consolidate `synara/src/app/features/room/` and overlapping state layers. Can run in parallel with Phases 2–4 | Renderer lint, typecheck, modernization tests, Playwright visual/UX suites, ADR 0006 guardrails | Per-primitive PRs |

## Key technical decisions and safeguards

- **Why `crates/xtask` precedes crate splitting (Phase 3 before Phase 4):**
  `scripts/check-synara-core-swift-scaffold.mjs` hardcodes
  `crates/synara-core/src/shared_core_ffi.rs` and exact generator/CI strings,
  and `scripts/ios-test-inputs.mjs` hashes it into the iOS proof key. Building
  module-aware `xtask` checks first prevents rewriting the JS parser twice.
- **Why Phase 2 uses dedicated crates instead of growing `synara-core`:**
  `synara-embeds` and `synara-live-voice` keep new dependencies and ~10k+ lines
  out of the monolithic 197k-line crate and guarantee by Cargo graph that
  `synara-nse-core` cannot accidentally link them.
- **Why iOS keeps `URLSessionWebSocketTask` in Phase 2C:**
  It preserves Apple ATS, private/MDM CA trust stores, OS proxy policy,
  constrained-network handling, and background audio lifecycle without shipping
  a second TLS stack to iOS.
- **Why `synara-nse-core` stays distinct:**
  `crates/synara-nse-core` already exists as the narrow NSE binding crate;
  Phase 4 extracts `crates/synara-types` rather than creating a duplicate NSE
  crate.

## Open real-world proof gates (tracked separately)

These gates remain open regardless of structural refactoring and must be proven
on live infrastructure / physical hardware:

1. Physical iOS APNs / encrypted and unencrypted NSE delivery (`A9`).
2. Desktop tray notification delivery on macOS signed bundle and Linux (`A9`).
3. Two-client live Synapse receipt privacy and timeline action interoperability
   (`A4`, `A7`).
4. Current-device own-identity verification end-to-end and post-relaunch
   durability (`A3`).
5. Hermes signed bot identity and configured-expiry metadata readback (`A2`).
6. Real-device iOS media memory, network, and cancellation measurement (`A10`).
