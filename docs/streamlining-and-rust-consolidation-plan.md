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

## Execution status (`evaluate_rust_cpp_migration`)

| Slice | Status | Commit | Highlights |
| :--- | :--- | :--- | :--- |
| **Phase 0** | Done | `c79012df` | Accepted ADR 0008; amended ADRs 0003/0004/0005; published this plan |
| **Phase 1A** | Done | `9426da8b` | Retired `Core::command` JSON envelope and dead `Platform::emit` (`-7,345` net LOC) |
| **Phase 1B** | Done | `21a6ba7a` | Pruned retired `matrix-rust-sdk` migration governance scripts (`-9,643` net LOC) |
| **Phase 0+1 Review** | Done | `a7dac8fa` | Grok 4.7 xhigh review fixes (error-category/approval tests + ADR wording) |
| **Phase 2A** | Done | `fb4464d4` | Extracted SSRF-guarded `crates/synara-embeds` (Facebook + X); wired desktop + iOS |
| **Phase 2B** | Done | `b9019c87` | Shared MSC1767 waveform peak and display normalization in `synara-core` |
| **Phase 2C** | Done | `82baf98a` | Extracted pure Sans-IO `crates/synara-live-voice`; wired desktop + iOS policy |
| **Phase 2 Review** | Done | `2462e16e` | Grok 4.7 xhigh fixes (live PTT atomic sync on yield, dial `Debug` redaction, NSE forbidden-crate list) |
| **Phase 3** | Done | `1f180f5c` | Added `crates/xtask`; retired 2,698-line JS scaffold monolith; added fast simulator Release NSE size PR gate (`-1,548` net LOC) |
| **Phase 3 Review** | Done | `50b658d5` | Grok 4.7 xhigh fixes (full `xtask` scaffold parity, lexer/cfg(test) hardening, `nse_size` dir guard) |
| **Phase 4A** | Done | `774efd6c` | Extracted pure `crates/synara-types` (zero `uniffi`/SDK deps; 166 TS DTOs, 0 diff; NSE Release simulator appex unchanged at `14,370,120` bytes) |
| **Phase 4B** | Done | `9d0f03fd` | Decoupled `src-tauri/src/lib.rs` `synara-media` protocol from direct `matrix_sdk`/`ruma` types |
| **Phase 4A+4B Review** | Done | `01ad082f` | Grok 4.7 xhigh P3 CI follow-ups (`check-quick`, Synapse scope, Windows spike) |
| **Phase 4C** | Done | `98d56bd0` | Dropped direct prod `matrix-sdk` from `src-tauri/Cargo.toml` (kept `[dev-dependencies]`); added `SessionClient`, `SessionAuthKind`, `restore_oauth_session`, and progress media helpers in `synara-core`; enforced in `crates/xtask` (`669/669` `src-tauri` tests, 0 `Cargo.lock` diff) |
| **Phase 4C Review** | Done | `cfedf1ce` | Grok 4.7 xhigh fixes: updated `p4_s36_desktop_media_cutover` guard, tightened `xtask` normal+build checks for all 5 SDK crates + moved desktop SDK features, restored device-delete session mutex serialization, removed duplicate `#[cfg(test)]` |
| **Phase 5A** | Done | `b4ad2ba1` | Replaced `folds` `Spinner`, `Badge`, `Switch`, and `Line` across 126 files with ADR 0006 primitives under `synara/src/app/components/ui/` + `foldsRetirementGuard.test.ts` (`1,870/1,870` modernization tests, build green) |
| **Phase 5A Review** | Done | `203f3ae8` | Grok 4.7 xhigh fixes: matched `folds` `Spinner` timing + `DefaultReset`, re-enabled unnamed-switch scan in `nativeTimelineAccessibility.test.ts`, fixed disabled+high-contrast `Switch` opacity, added `Badge` disabled rule, broadened retirement guard |
| **Phase 5B** | Done | `060f8a43` | Replaced `folds` `Header`, `Avatar` (`AvatarImage`, `AvatarFallback`), and `Chip` across 91 files with ADR 0006 primitives (`1,870/1,870` modernization tests, build green) |
| **Phase 5B Review** | Done | `d1d86b16` | Grok 4.7 xhigh fixes: added disabled `Avatar` state + `DefaultReset` on `AvatarImage`/`AvatarFallback`, fixed static `span`/`div` `Chip` hover specificity and `prefers-contrast` inset outline, extended retirement guard |
| **Phase 5C** | Done | `34e001d4` | Replaced `folds` `Button`, `IconButton`, `Checkbox`, and `ProgressBar` across 165 files with ADR 0006 primitives + `continuousMotion` (`1,870/1,870` modernization tests, build green) |
| **Phase 5D** | Done | `c6e0fdd9` | Replaced `folds` `Input`, `TextArea`, and `Scroll` across 92 files with ADR 0006 primitives (`1,870/1,870` modernization tests, build green) |
| **Phase 5E** | Done | `18b0bb8c` | Replaced `folds` `Overlay`, `OverlayBackdrop`, `OverlayCenter`, `OverlayContainerProvider`, `Dialog`, `Modal`, `Menu`, `MenuItem`, `PopOut`, `PopOutContainerProvider`, `Tooltip`, `TooltipProvider`, `TooltipContainerProvider`, `RectCords`, `Position`, and `percent` across 100 files (`data-pop-out` hook for `popOutMotion.ts`, updated `dialogFocusSemantics.test.ts`, `1,870/1,870` tests, build green) |
| **Phase 5F** | Done | `3b783d38` | Replaced `folds` `Box` and `Text` across 248 files + `SlidingChipRow.tsx` (`1,870/1,870` modernization tests, build green; **34 total `folds` symbols retired**) |
| **Phase 5G** | Done | `c43cce76d` | Owned pure CSS-safe theme layer (`synara/src/app/theme/*`), `as`, `Icon`, and verbatim `Icons.tsx` (Apache-2.0 headers preserved); migrated 396 files off `folds`, removed 10 `folds/dist/style.css` imports, deleted `motion.css.ts` and `FOLDS_*_CLASS` constants, uninstalled `folds` from `synara/package.json` (`1,871/1,871` modernization tests, build green) |
| **Prior-work + Phase 5G Review** | Done | `1327cd08a` | `spark-llm` (`max`) 3-way review: added `validate_embed_request_url` IP-literal/scheme guard in `synara-embeds`, `--prefix none` + all-normal/build `synara-core` dep checks in `xtask/features.rs`, `24_000` Hz fallback for zero-rate mute deadline in `synara-live-voice`, tightened `motionSourceGuard` & `foldsRetirementGuard` tests, cleaned stale comments in `FocusRing.css.ts` (`synara-embeds` 12/12, `synara-live-voice` 27/27, `xtask` 12/12, `cargo xtask check`, `1,871/1,871` frontend tests, build green) |
| **Phase 4D-1** | Done | `4173e66c7` | Moved pure store-lifecycle & sign-out policy (`LogoutIntent`, `SessionEnding`, `wipe_after_sign_out_with`, `finish_orphan_sign_out`, `refuse_restore_after_sign_out_with`, `record_server_ended_session`, `SignInVaults`, `authenticated_login_identity`, `clear_stale_session_material`, `replace_leftover_store`, `settle_sign_in_store`, `archive_and_rebuild_store_with_vault`, `ensure_crypto_ready`, `prepare_account_store_client`, `map_store_*_fault`) into `synara-core::app::lifecycle::session::{sign_out,store_lifecycle}` (`full-app` gated; `lifecycle::session` 71/71, `src-tauri` 669/669, `cargo xtask check` & Swift snapshot PASS) |
| **Phase 4D-2** | Done | `71c61e2bb` | Added Core `secret_storage_status_projection` (+ 4x16 bit/error tests) and `media_config_projection`; extracted `CoreSessionRuntime` (`InstalledSession`, `owner_set`, `retire_common_owners`, `stop_sync`); embedded in desktop `ManagedMatrixSession` via `Deref` and delegated all 4 desktop session projections to Core preserving lock-order invariants (`lifecycle::session` 71/71, `secret_storage` 17/17, `cross_signing` 40/40, `src-tauri` 669/669, `cargo xtask check` & Swift snapshot PASS) |
| **Phase 4D Review** | Done | `433b46a8e` | `spark-llm` (`max`) 2-way review (desktop diff clean; Core P1/P2 fail-closed hardenings): retained pending-wipe marker if credential clear fails in `refuse_restore_after_sign_out_with` (+ test), validated `authenticated_login_identity` for `Some(detached)` in `settle_sign_in_store`, failed closed on `WipeTarget::resolve` and offloaded sync marker/key/migration I/O in `prepare_account_store_client` (`lifecycle::session` 72/72, `src-tauri` 669/669, `cargo xtask check` & Swift snapshot PASS) |
| **Wave 2A** | Done | `d53f11cf1` | Consolidated desktop `src-tauri/src/bridge/` into shared `error.rs` + 7 cohesive domain modules (28 single-command files merged), cleaned 38 stale `Core::command` doc comments, removed dead `secret_storage/live.rs::status` (`84 files, -528` net LOC; `src-tauri` 669/669, `cargo xtask check`, `check:matrix-boundaries` PASS; `spark-llm` `max` parity review: 0 findings) |
| **Wave 2B** | Done | `7ef358951` | Consolidated `liveVoiceBridge.ts` invoke/listen helpers, extracted `persistedSetAtom.ts` for 3 persisted-set atoms, derived `allRoomsAtom` and `roomToUnreadAtom` via `selectAtom`, deleted `voiceRoomState.ts` and dead native timeline/reaction/attachment/poll helpers (`30 files, -433` net LOC; all 5 frontend gates PASS, `test:modernization` 1,866/1,866) |
| **Wave 2B Review** | Done | `240f9b12f` | `spark-llm` (`max`) review found `liveVoiceBridge.test.ts` missing from `run-modernization-tests.mjs` allowlist; also fixed in-place `.sort()` mutation on `allRoomsAtom` in `RoomMentionAutocomplete.tsx` and moved pure `selectLiveVoiceAutoSpeakUpdates` into `liveVoiceBridge.ts` (`test:modernization` 1,872/1,872, build 1.61s PASS) |
| **Wave 2C-1** | Done | `f11938a53` | Removed dead iOS `encodeAgentApprovalMatrixEvent` encoder + `RoomUnreadPresentation` adapter, moved `InviteAvatarHandles` re-export under `#[cfg(test)]`, and extracted Core `agent_approval_matrix_event_content` fixing `"source_event_id": null` schema violation with fixture test (`6 files, -64` net LOC; `agent_approval_event_tests` 1/1, `matrix::room_list::tests` 25/25, `xcodebuild` 13/13, `cargo xtask check` & Swift snapshot PASS) |
| **Wave 2C-1 Review** | Done | `23f6d159a` | `spark-llm` (`max`) review caught missing schema `maxLength` bounds (`action_id` 200, `action_title` 80, `source_event_id` 512) and untrimmed `source_event_id` emission in `send_agent_approval`; extracted `build_agent_approval_matrix_event_content` with boundary tests (`agent_approval_event_tests` 2/2, `clippy` 0 warnings, `cargo xtask check` PASS) |
| **Wave 2C-2** | Done | `82995c900` | Moved 4 iOS service policies to Rust + UniFFI (`prompt_extract` under `full-app`, `parse_room_power_levels_presentation`, `LiveVoicePcmUplinkFramer` reusing `synara_live_voice::LiveVoiceUplinkFramer` + `configure`, `reaction_key_fold`/`same`); regenerated `simulator-arm64` XCFramework & golden (zero `synara_nse_core` API diff; `synara-live-voice` 27/27, targeted `synara-core` 29/29, `xcodebuild` 178/178, `cargo xtask check` & Swift snapshot PASS) |
| **Waves 2A-2C Review** | Done | `82995c900` | `grok-4.7` (`xhigh`) review across `d53f11cf1..82995c900`: 0 P0–P2 findings. `spark-llm` (`max`) review of `82995c900`: 0 P0–P1 findings; 4 P2 Swift-vs-Rust semantic deltas triaged as deliberate Core/Desktop unifications (allowlisted audio rate fallback, byte+FE0E/FE0F reaction equality, scalar truncation matching existing `agent_approvals.rs`, non-stripping of U+200B in approval labels) |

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
