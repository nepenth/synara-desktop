# Changelog

## Unreleased

## [3.22.1] - 2026-12-31

- Unread badge & notification cleanup (iOS): deferred `SynaraAppIconBadgeStore` commits in the Notification Service Extension until non-suppressed delivery or deadline expiry (so suppressed `.agentPolicyFiltered` events do not inflate the badge count while explicit `aps.badge == 0` clears are preserved); cleared delivered room notifications (preserving local failed-approval notices) on background `aps.badge == 0` pushes including cold background launches before SwiftUI binding; and reset badge state and delivered room notifications on sign-out (`#1395`).
- Push gateway contract docs: updated `docs/agent-approval-notification-proxy-spec.md` for `apns-priority: 10` (`apns-push-type: alert`) and `"content-available": 1` on `badge: 0`, scrubbed a pre-existing private path/hostname reference, and updated `synara-ios/docs/ios-push-preview-nse-handoff.md` (`#1395`).
- Profile avatars & clearer Account settings (iOS): displayed the signed-in user's Matrix avatar via `SynaraPersonGlyph` in root Settings, Account settings (64 pt hero preview with immediate post-upload preview), and the Account menu sheet with live `.synaraOwnProfileDidUpdate` refresh; reorganized Account settings into **Profile**, **Account details**, **Availability**, **Custom status**, and **Email addresses** with labeled fields, inline feedback, and clear footers distinguishing editable settings from read-only session details (`#1396`).

## [3.22.0] - 2026-12-30

- Settings reorganization into **AI & Agents** and **Voice assistant** (desktop & iOS): unified Settings into five matching groups (`App`, `Chat`, `Account`, `AI & Agents`, `Advanced`); added a dedicated **Agents** page consolidating agent accounts, approval alerts, and progressive message notification filters (disabled until an agent account is added); renamed **Voice** to **Voice assistant** with four matching sections (`Provider & connection`, `Direct conversation`, `Voice & microphone`, `Room assistant`), a 3-way `OpenAI` / `Gemini Live` / `Custom` provider preset, instant-apply voice/microphone/room toggles on desktop, and a direct link to manage agent accounts (`#1391`).
- Broad-audience Settings polish (desktop & iOS): removed personal/internal terminology and protocol jargon across Voice assistant, Agents, Notifications, Appearance, General, Advanced custom widgets, and X.509 identity descriptions; renamed **Legacy username color** to **Per-user name colors**; aligned iOS push rule mode labels to `All messages` / `Mentions and keywords` / `Off`; added a **Privacy policy** link on desktop About and a **Voice assistant & media** row in the iOS Privacy Policy data inventory; and preserved all existing stored keys, route slugs, and accessibility identifiers (`#1391`).
- GIF picker focus fix (desktop): ensured `/gif <query>` keeps the **Search GIFs** input focused after Slate resets the composer selection (`#1391`).
- Security: upgraded active Linux `zbus` (`5.19.0` → `5.19.2`, with `zbus_macros 5.19.2`) and `zvariant` (`5.15.0` → `5.15.2`, with `zvariant_utils 4.2.1`) to resolve `RUSTSEC-2026-0740` and `RUSTSEC-2026-0741` on compiled targets, and scoped `.cargo/audit.toml` exceptions for those advisories solely to `keyring 3.6.3`'s uncompiled optional `secret-service 4.0.0` lockfile entries (`zbus 4.4.0` / `zvariant 4.2.0`); see `docs/rust-dependency-security.md`.

## [3.21.0] - 2026-12-29

- Upstream Hermes Agent Matrix protocol alignment (core, desktop & iOS): added session-scoped approvals (`🌀` / `approve_session`) end-to-end across Core, Desktop, and iOS while keeping native OS notifications restricted to `approve-once`, `deny`, and `review`; added scheduled-job and paid-video approval cards, `Why it was flagged:` / `Reason:` extraction, and fenced-code-safe prompt-derived expiry countdowns (clamped `5s`–`24h`, default `5m`); enforced offered-choice / Deny-only / Smart DENY rules (blocking unoffered actions and terminal approval reaction toggles in Core and hiding generic reactions on approval rows on iOS); and added plain-text `❓` multi-select clarify cards with space/comma reply settling (`#1387`).
- Core & crate topology streamlining — ADR 0008 (core, desktop & iOS): extracted pure `synara-types` (UniFFI-free), `synara-embeds`, and Sans-IO `synara-live-voice` crates; removed the direct production `matrix-sdk` dependency from `src-tauri` (routing `synara-media` and session lifecycle through `synara-core`); replaced the legacy `folds` UI library completely with native ADR 0006 Synara primitives, theme tokens, and icons; introduced Rust `xtask` governance checks; and consolidated desktop bridge, room state, and iOS parser/framer logic into shared Rust (`#1387`).
- iOS X post & video embed layout (iOS): fixed `XPostEmbed` viewport scaling to room width, dynamic height shrinking as embedded content loads, and reliable inline video playback inside timeline cells (`#1388`).

## [3.20.1] - 2026-12-29

- X post & video embeds (desktop & iOS): switched from X's blocked `cdn.syndication.twimg.com/tweet-result` endpoint (`HTTP 403`) to X's official first-party `platform.twitter.com/embed/Tweet.html` embed (`dnt=true`, no third-party proxies) with light/dark theme matching, dynamic resizing up to `2400px`, 15s load timeout, and removal of the obsolete `desktop_x_post` command (`#1385`).
- Embed security & parity hardening (desktop & iOS): added desktop `frame-src https://platform.twitter.com` CSP pinning, platform-scoped `on_navigation` (strictly app-origin on Windows) with a main-frame `on_page_load` backstop, `desktop_bridge.js` top-frame/origin guard, origin-scoped Linux media permissions, `sandbox="allow-scripts allow-same-origin allow-popups"`, `isSynaraDesktop()` gating, and generation-scoped `embedId` resets; on iOS, added a non-persistent `WKWebView` (`UIViewRepresentable`) with JS + native `WKScriptMessage.frameInfo` origin checks, `decidePolicyFor navigationResponse` (HTTP 2xx) and `didCommit` URL validation, `linkActivated` popup gating, `WebKitErrorDomain` 102 ignoring, and retained `ResizeObserver` sizing.
- IPv6 filtering & privacy copy (desktop & iOS): expanded IPv6 link-local filtering to full `fe80::/10` (`fe8`/`fe9`/`fea`/`feb`) across `desktop_url.rs`, `remoteContent.ts`, and `RemoteContent.swift`; updated **Show X posts** Settings descriptions (temporary storage on iOS, potential cookies/site data on desktop) and `docs/desktop-matrix-sdk-boundaries.md`.

## [3.20.0] - 2026-12-27

- Live Voice UI/UX overhaul (desktop & iOS): standardized terminology on **Live Voice**, redesigned the in-room Live Voice dock and standalone Direct Live Voice modal/sheet with non-clipping controls, room-context clarity when switching rooms during an active call, explicit Gemini Live mic-mode lock indicators, scoped error dismissal, and direct navigation to **Settings → Voice**.
- Interactive Control Design Language — ADR 0006 (desktop & iOS): rolled out unified surface elevation, semantic button tiers (`Primary`, `Secondary`, `Quiet`, `Destructive`), recessed input wells, `SynaraSecretField` reveal toggles, `SynaraInlineMessage` status banners, consistent 4px/8px spacing rhythm, `Reduce Transparency` fallbacks, `Differentiate Without Color` status shapes, and Dynamic Type compliance across all Desktop and iOS surfaces, backed by automated CI guardrails (`designLanguageGuard.test.ts` and `SettingsAccessibilityTests`).
- Holistic UX & Desktop/iOS parity — ADR 0007 (desktop & iOS): added searchable Settings and clearer Settings grouping across Desktop and iOS; added iOS parity toggles for hiding timeline membership/profile changes (**Settings → Messages**) and automatic media loading (**Settings → Media & links**); added two-step confirmation for **Approve always** agent approvals, duplicate-save guards in Agent Notification settings, readable-width sign-in screens, explicit **Clear filters** room-list recovery, safe interactive pop navigation on iOS, and improved keyboard/focus handling across dialogs and composers.
- Architecture documentation: promoted **ADR 0006** and **ADR 0007** to **Accepted** and reconciled the full ADR corpus (`0001`–`0007`) and companion design docs for consistency.
- Security: recorded a scoped `.cargo/audit.toml` exception for `RUSTSEC-2026-0724` (Linux-only `zbus < 6.9.0` D-Bus unknown-header disconnect) until upstream Tauri plugins, `notify-rust`, and `secret-service` migrate from `zbus` 4.x/5.x to `zbus >= 6.9.0`; see `docs/rust-dependency-security.md`.

## [3.19.0] - 2026-12-25

- Matrix room voice facilitator & synced Voice settings (core, desktop & iOS): upgraded in-room Live Voice (`LiveVoiceMode::Delegation`) into an intelligent room facilitator that relays spoken requests directly to the backend Matrix room agent without requiring explicit "tell the agent" phrasing, added configurable `LiveVoiceReplyDetail` (`Brief` 1,200 chars, `Balanced` 4,000 chars, `Detailed` 8,000 chars) and optional custom `room_instructions` (up to 1,500 chars) to synced `in.synara.live_voice` preferences across `synara-core`, Desktop, and iOS, and updated the `SynaraCore` Swift API snapshot.
- General Omni Voice & UI/UX redesign (desktop & iOS): added standalone General Live Voice (`mode: "general"`) on macOS and Linux Desktop (`GeneralLiveVoiceModal`, sidebar and **Settings → Voice** entry points, reactive Omni Orb, Spacebar PTT, floating active pill); redesigned iOS `GeneralLiveVoiceSheet`, `ActiveGeneralLiveVoicePill`, and in-room `LiveVoiceBarView` / Desktop `LiveVoiceBar` with non-clipping pinned bottom controls, scroll/wrap-safe bars, and `Facilitator` / reply-depth indicators.
- General mode server tools & 44.1 kHz sample-rate sync (core, desktop & iOS): omitted `instructions`, `tools`, and `tool_choice` from `session.update` in `LiveVoiceMode::General` so endpoints retain server-side tools while excluding the room-only `delegate` tool, and dynamically synced downlink audio playback rates from `session.updated` / `session.created` (supporting 44.1 kHz speech endpoints cleanly).
- Security: resolved high-severity `domutils` production advisory in `synara/package-lock.json`.

## [3.18.0] - 2026-12-20

- Standalone General Live Voice (core & iOS): added `LiveVoiceMode::General` (`"general"`) to `synara-core` (general conversational instructions, no Matrix tools, honoring Push-to-Talk vs. open-mic VAD across OpenAI Realtime and Gemini Live) with updated `SynaraCore` Swift API snapshot; added `LiveVoiceService.connectGeneral(settings:)`, `GeneralLiveVoiceSheet`, `ActiveGeneralLiveVoicePill`, root-level Live Voice settings hydration, and entry points from the Rooms header, empty/failed states, **Settings → Voice**, and the signed-out screen so users can talk directly with their configured voice endpoint outside any Matrix room.
- Vehicle Bluetooth HFP audio teardown (iOS): added generation-guarded `SynaraAudioSessionLifecycle` (resetting category to `.ambient` / `.default` / `[]` to drop Bluetooth HFP SCO and deactivating with `.notifyOthersOnDeactivation` + busy-retry) in `VoiceMessageRecorder` and `RoomVoiceCoordinator`, updated `LiveVoiceAudioPipeline` to tear down `AVAudioEngine`, `AVAudioPlayerNode`, and `VoiceProcessingIO` before releasing `AVAudioSession`, and switched playback-only Voice Summary (`.qa`) to `.playback`.
- Timeline gestures & preview-free context menu (iOS): removed both swipe-left (timestamp reveal) and swipe-right (reply) gestures from `StableTimelineViewport` and `RoomTimelineView` so vertical and wide-table horizontal scrolling never misfire; replaced SwiftUI `.contextMenu` preview with a native UIKit `UIContextMenuInteraction` bridge (`previewProvider: nil`) keeping the 6-emoji reaction bar and all message actions without a stretched message preview.
- Xcode 27.2 / iOS 27.2 SDK CI migration: migrated Apple iOS CI and TestFlight workflows (`ci.yml`, `release.yml`, `setup-xcode-cache`) to GitHub's GA `xcode-27` runner with Xcode 27.2 (`27B52`), pinned `ci-build.sh` to `OS=latest`, updated `TimelinePolishTests` for iOS 27 `NSDataDetector`, and added `.github/actionlint.yaml`.

## [3.17.0] - 2026-12-17

- Matrix Rust SDK 0.21.0 & workspace dependency updates (core, desktop & iOS): upgraded `matrix-sdk` (`0.19.1` → `0.21.0`), `ruma` (`0.18.0`), `rusqlite` (`0.43.0`), `tantivy` (`0.27.0`), `vodozemac` (`0.12.0`), and incorporated unblocked Rust updates (`uniffi 0.33.0`, `base64 0.23.1`, `tokio-tungstenite 0.30.0`, `rustls 0.23.49`, `tokio 1.54.2`, and Tauri plugin updates); removed `.cargo/audit.toml` with zero remaining RustSec vulnerability exceptions; kept `unstable-msc3814` gated under `full-app` to preserve `synara-nse-core` isolation.
- Identity reset, sync, presence & timeline alignments (core, desktop & iOS): aligned identity-reset state machine and Desktop/iOS copy with SDK `0.21` recovery preservation (fail-closed crypto-store checks on `begin()`, single in-flight approval reset task, scoped `recoveryMayBeOff` warnings, and clean cancellation on rejected approval URLs); adopted `SlidingSyncVersionBuilder::Discover` prior to `SyncService::builder`, `Client::fetch_presence()`, `eligible_local_authority` own-device exclusion, `UtdCause::Malformed` handling, `Timeline::subscribe_fully_read_event_id()` with room-level raw `m.fully_read` caching, zero-reply `ThreadSummary` hiding, `SendHandle::transaction_id()`, `Client::retention_configuration()`, and one-time zero-network local desktop search reindexing (`synara.search_index.reindexed.v021`).
- New SDK 0.21.0 capabilities (core, desktop & iOS): wired `Client::report_user()` end-to-end across `synara-core`, `SharedCore` UniFFI (`report_user`), and Tauri (`matrix_report_user`); wired `RoomSendQueue::edit_with_attachment()` (`matrix_edit_attachment`); and exposed `NotificationItem::can_send_message` on `NseEventPreview` / `NsePreviewDto` with updated Swift API snapshots.

## [3.16.1] - 2026-12-16

- Composer command confirmations (desktop): styled command confirmation banners (such as `Invited @username`) with Synara's theme tokens (`ComposerNotice`) instead of the red error style, with an accent check badge, `role="status"`, and a 5-second auto-dismiss that pauses on hover or focus.
- Narrow-window room list auto-hide (desktop): kept the collapsible room list active below `750px` so shrinking the window horizontally auto-hides the room list with the **Show room list** button and slide-over drawer overlay (dismissible via backdrop, Escape, or room selection) instead of showing a top-left Back arrow.
- Linux approval notification dismissal (desktop): updated `close_linux_notification_handle` to abort the concurrent `wait_for_action_async` waiter first and send `org.freedesktop.Notifications.CloseNotification(id)` directly over async `zbus` (falling back to `handle.close_async()`), eliminated the Linux waiter vs `approval_alerts::track_posted` race, dismissed immediately on settled/expired decision errors and direct terminal approval reaction toggles (`✅`, `♾️`, `❌`), and reconciled `desktop_approval_alerts.rs` against Core's live `agent_approvals_list` every 3 seconds so chat-resolved/Hermes-edited and remote approvals dismiss reliably even when the room isn't open.
- Maintenance & legal: aligned AGPL provenance, `NOTICE`, and About credits, removed dead legacy Cinny modules/assets/dependency, and fixed pre-squash traceability test handling.

## [3.16.0] - 2026-12-15

- Standards-based Live Voice & dynamic voice discovery (core, desktop & iOS): replaced the AmphionLive-only wire protocol and hardcoded 5-voice preset allowlist with industry-standard **OpenAI Realtime (`/v1/realtime` — GA, xAI/hybrid, and beta/vLLM dialect auto-detection)** and **Google Gemini Live (`BidiGenerateContent` v1beta)** across `synara-core`, Desktop, and iOS; added a **Protocol** picker, optional **Model** ID, freeform validated **Voice ID** (`""` = Server default), and **Test & refresh voices** in-band WebSocket discovery in **Settings → Voice** (`in.synara.live_voice` v2); enforced origin-bound `(protocol, host:port)` keyring/Keychain secret isolation, host-pinned in-memory Gemini `?key=` auth, strict FIFO PTT/commit ordering, and zero WebView CSP relaxations (`docs/live-voice.md`).
- Live Voice playback & drain stability (core, desktop & iOS): replaced Desktop's `Mutex<VecDeque<f32>>` playback ring with a safe lock-free `SpscAudioRing`, added a `320 ms` playback jitter pre-buffer (`360 ms` max-wait release), expanded max downlink buffering from `2 s` to `30 s` (`512`-slot Desktop downlink queue, `500 ms` iOS schedule-ahead), waited `1.2 s` quiet after both `response.done` and the final audio delta before closing Voice Summary, and gated server barge-in flushes while Push-to-Talk is released.
- iOS collapsible `<details>` persistence: keyed `.details` HTML segments in `RoomTimelineView.swift` by type and occurrence index instead of summary/body text so expanded sections (such as streaming Tool Activity) stay open across live `m.replace` edits.
- Fixture hygiene & support contact: sanitized test/doc/harness placeholder hostnames and Matrix handles and updated the support email to `support@whylandcreative.com`.

## [3.15.0] - 2026-12-15

- Live Voice & Voice Summary (core, desktop & iOS): added unified AmphionLive (`/ws/amphionlive`) full-duplex voice conversation and one-click spoken Voice Summaries across `synara-core`, Desktop (`src-tauri` + React), and iOS (`LiveVoiceService` + SwiftUI), with a dedicated **Settings → Voice** page, cross-device settings sync (`in.synara.live_voice`), end-to-end encrypted bearer token sync (`in.synara.live_voice.token` backed by Matrix Secret Storage + verified own-device Olm sharing with OS Keyring/iOS Keychain fallback), a zero-clutter room header waveform entry point, an active-only frosted-glass HUD (`Hold to talk` / `Open mic`, contextual `Mute`, `Read replies`, Desktop hover-rail Voice Summary), and iOS VPIO AEC + Bluetooth/CarPlay + `UIBackgroundModes: audio` support.
- Legacy voice controls cleanup (desktop & iOS): removed the superseded Hermes `/voice off|on|tts|status` mode switcher UI (`VoiceControlsPopoverContent`, `VoiceControlsSheet`) and hands-free `.ogg` auto-play queues while keeping standard async `.ogg` voice-note recording and inline timeline playback intact.

## [3.14.1] - 2026-12-14

- GIF picker dismissal (desktop): forwarded `GifPicker`'s container `ref` and `tabIndex` into a stable `FocusTrap` wrapper in `RoomInput.tsx` and allowed Escape to dismiss even while focus is in the auto-focused search input (respecting active IME composition), so `/gif` popouts now cancel cleanly with Escape (returning focus to the composer) or clicking outside, and clear stale `/gif` queries when opened from the `+` menu.
- Project sponsor links: added Ko-fi (`https://ko-fi.com/nepenth`) and Buy Me a Coffee (`https://buymeacoffee.com/nepenth`) alongside GitHub Sponsors in `.github/FUNDING.yml`, `README.md`, Settings › About, and the Welcome page.

## [3.14.0] - 2026-12-12

- Room list & low-priority support (core, desktop & iOS): replaced the destructive Favorites partition with a non-destructive **Pinned** / **Recent & Pinned** top lens (`m.favourite` wire tag preserved) so pinned and recently active rooms remain in their home folder/section (at most two appearances, deduplicated), added **Settings → General → Room list** controls for the **Recent & Pinned** toggle and 1–14 day window (default 7 days, excluding unpinned `m.lowpriority` and older unread rooms, with live clock expiry and settings reactivity), and added end-to-end `m.lowpriority` support (`matrix_room_set_low_priority`, UniFFI `roomSetLowPriority`, and Desktop/iOS context-menu actions).

## [3.13.1] - 2026-12-12

- Inline social video playback (iOS): replaced `AVKit.VideoPlayer` (`UIViewControllerRepresentable`, unsupported inside `UIHostingConfiguration` timeline cells where UIKit rendered a yellow/red error placeholder) in both `FacebookVideoPlayerView` and `XPostMediaView` with a shared `AVPlayerLayer`-backed `UIViewRepresentable` (`InlineVideoPlayerView`), complete with `InlineVideoPlayerController`, `InlineVideoPlaybackCoordinator` (single-active-video coordination), `.playback` / `.moviePlayback` audio session activation, play/pause/replay, timeline scrubbing, mute/unmute, native fullscreen `AVPlayerViewController` handoff, and unit/regression tests.

## [3.13.0] - 2026-12-11

- Facebook video & reel embeds (desktop & iOS): added inline playable cards for public Facebook video, reel, and short share links (`facebook.com/share/v/…`, `facebook.com/share/r/…`, `fb.watch/…`, `facebook.com/reel/…`, `facebook.com/watch/?v=…`, `facebook.com/<owner>/videos/…`) using native `<video>` on desktop (`src-tauri/src/desktop_facebook_embed.rs`, `facebookEmbed.ts`) and cookie-free `AVPlayer` on iOS (`FacebookVideoEmbed.swift`, `RichLinkEmbeds.swift`), with allowlisted manual share redirects, `plugins/video.php` MP4 extraction (`PREVIEW_USER_AGENT`, no cookies/Referer), strict `https://*.fbcdn.net` pinning and CSP updates, bounded 200-entry TTL caches with one-shot expired-URL recovery, canonical click targets, unified HTML-first link selection on iOS, and a dedicated **Show Facebook videos** toggle under **Settings › Media & links › Links**.
- Security & dependencies: patched `rustix` (`1.1.4` → `1.1.6`, `RUSTSEC-2026-0486`) and `zstd`/`zstd-safe`/`zstd-sys` (`RUSTSEC-2026-0391` and `zstd-safe` advisories) in `Cargo.lock`, applied non-breaking `npm` advisory updates in `synara/` (`cross-spawn`, `zod`, `solid-js`, `minimatch`, `@vanilla-extract/integration`, `seroval`), sanitized test fixture domains to RFC 2606 `example.org`, and added scoped `.gitleaks.toml` / `gitleaks:allow` annotations.

## [3.12.4] - 2026-12-10

- Voice messages (desktop, iOS & core): replaced desktop WebView `MediaRecorder` capture with a native Rust microphone capture and pure-Rust Opus encoder (`cpal` + `mousiki` in `src-tauri/src/desktop_voice_recorder.rs`) producing canonical Matrix MSC3245 RFC 7845 `audio/ogg` (`voice-message.ogg`) across macOS, Linux, and Windows (avoiding WebKitGTK `MediaRecorder` errors and WKWebView fragmented WebM issues); added pure-Rust WebM/Opus → Ogg/Opus & CAF/Opus remuxing in `synara-core` (enabling inbound WebM voice playback on iOS and failing closed on corrupt voice remuxes); moved desktop audio playback and hands-free queueing out of virtualized timeline rows into a room-level `nativeAudioController` with proper pause-in-place semantics and clock-skew-safe homeserver timestamp baselines on both desktop and iOS; fixed iOS multi-clip hands-free concurrency and failed-CAF upload mislabeling; narrowed group-room agent auto-mentions to joined agents (awaiting in-flight member loads); and added inline download progress / "Saved to Downloads" / "Show in folder" feedback on `NativeAudioPlayer`.
- Agent approval notifications (Linux, macOS & iOS): fixed Linux critical approval notifications remaining on screen after clicking the banner (e.g. in `mako`) by keeping notification handles and dismiss keys registered after `ActionInvoked` until `NotificationClosed`, switched Linux posting to `show_async()` with a bounded `CloseNotification` timeout, dismissed delivered desktop notifications immediately from `matrix_agent_approval_decide` in Rust (and shortened background approval-alert polling to 5 s), and added event-ID-based `removeDeliveredNotifications(forEventIDs:)` on iOS across room decisions, notification actions, and the Approvals view.

## [3.12.3] - 2026-12-09

- Voice composer (desktop): fixed `isEmptyEditor` returning `false` on a freshly mounted Slate editor (`children: []`) and synced `draftHasText` on room switch/draft restore in `RoomInput`, so empty rooms show the Microphone record button immediately instead of the Send button.

## [3.12.2] - 2026-12-09

- Agent notifications (desktop & iOS): updated `classify_agent_message` in `synara-core` so single-line collapsed `<details>` activity/commentary headings, heartbeat footers (` · ...`), and combined interleaved summaries (`🛠 Activity (X tools · Y notes)`) are recognized and suppressed according to your Agent Notifications preferences.
- Voice messages (macOS, desktop, iOS): added the `com.apple.security.device.audio-input` Hardened Runtime entitlement to macOS signing plists, added a host `desktop_request_microphone_permission` command (prompting `AVCaptureDevice` on macOS so Synara registers in System Settings → Privacy & Security → Microphone), wired Tauri's main-window `on_permission_request` for audio-only microphone access, aligned Voice Controls room mode buttons with Hermes's `/voice off`, `/voice on`, `/voice tts`, and `/voice status` commands in a 2×2 grid, and decluttered the desktop and iOS composer bars (moving Emoji on desktop and Voice controls on both platforms into the `+` menu while surfacing the headphones indicator only when hands-free is active, and sharing the right-side primary slot between voice recording when empty and Send when typing or attaching).
- Release pipeline (iOS): regenerated `synara-ios/Synara.xcodeproj/project.pbxproj` to register the native voice message Swift sources and wired XcodeGen into `.github/workflows/release.yml` before TestFlight archiving so iOS archives never drift from `synara-ios/project.yml`.

## [3.12.1] - 2026-12-08

- Voice messages & hands-free playback (iOS): brought full feature parity to iPhone and iPad — UniFFI voice attachment/timeline bindings, pure-Rust lossless Ogg/Opus ↔ CAF/Opus container remuxing (`app::audio_container`) for native AVFoundation playback and recording, composer voice recorder bar with live level meter and automatic group-room agent `m.mentions`, room Voice Controls sheet (per-room hands-free auto-play toggle and `/voice off | voice_only | all` quick commands), and inline timeline audio player with interactive waveform scrubbing, `1× / 1.25× / 1.5×` speed control, and sequential hands-free playback.

## [3.12.0] - 2026-12-08

- Voice messages & hands-free playback (desktop): added Matrix-native MSC3245 / MSC1767 voice recording in the room composer (Ogg/Opus with WebM/MP4 fallback, live level meter, waveform peak extraction, Linux WebKitGTK audio-only mic permission handling, and automatic `m.mentions` targeting for configured agents in group rooms), a room Voice Controls popover (per-room hands-free auto-play toggle and `/voice off | voice_only | all` quick commands), and a native timeline audio player with interactive waveform scrubbing, `1× / 1.25× / 1.5×` speed control, download button, and sequential hands-free playback.

## [3.11.2] - 2026-12-08

- Rich text (desktop): removed the border and padding box around Matrix v1.19 `<details>` / `<summary>` disclosures in `nativeTimelineHtml.css.ts` so collapsible panes render flush and borderless.

## [3.11.1] - 2026-12-08

- Rich text (desktop): styled Matrix v1.19 `<details>` / `<summary>` disclosures in formatted timeline messages (`nativeTimelineHtml.css.ts`) so collapsible agent tool-activity and commentary panes render cleanly collapsed by default and keep their open state across `m.replace` edits.
- Security: bumped `serde_json` from `1.0.154` to `1.0.157` in `Cargo.lock` to resolve `RUSTSEC-2026-0649`, `RUSTSEC-2026-0650`, and `RUSTSEC-2026-0659`.

## [3.11.0] - 2026-12-06

- Transient motion (desktop): a chosen segment or chip slides to the next one (`useSlidingSelection`, in `SynaraSegmentedControl` and the Links & Files chip rows via `SlidingChipRow`); every folds `PopOut` (menus, popovers) grows out of the control that opened it (`popOutMotion.ts`, a child-list observer on `#portalContainer` and the last press recorded by `interactionOrigin.ts`); a new toast (`showToast`, `ToastHost`) rises from where it was caused, used for Copy link, Copy Message and the Matrix ID copy. Each is one finite CSS transition or Web Animations call, off under reduced motion and in safe rendering mode (`transientMotionAllowed`, `transientTransition` in `utils/motion.ts`); nothing runs at rest.

## [3.10.0] - 2026-12-05

- Links & Files (desktop): a Links & Files tool in every room's header (More options, pinnable) opens a side panel listing the web links and attachments (images, videos, audio, files) posted in the room over the last 7 days, 30 days, 3 months, year, or all time, newest first, each with sender, time, the message or caption around it, and Jump to message; All / Links / Media / Files tabs and a filter (site, file name, text, person) narrow it. Core walks `/messages` backward in bounded batches (`list_room_shared`, `matrix_message_search` with `listingKind: "shared"` and `nextToken`), so encrypted rooms are read after local decryption; edits stand for the message they replace, and reply quotes and `matrix.to` links are left out. Image and video thumbnails are opaque media handles held by the timeline owner (`shared_media`), never an `mxc://` address.
- Links & Files (iOS): Room Details gains Links & Files (`RoomSharedView`): the same list on the same periods (a menu in the navigation bar, 30 days by default), All / Links / Media / Files chips with counts, search by site, file name, text or person, and rows that jump to the message; a link opens in the browser, and long-press copies it. It reads Core through the new `SharedCore.room_shared_listing(room_id, from_ts, next_token)` (`RoomSharedListingDto`), which also carries the sender's display name from the local member store. A picture is drawn from the sender's thumbnail, or from the image itself only when it is 4 MB or smaller.
- Composer (iOS): the character and line count under the message box in agent rooms (`composerPromptMetrics`) is removed.

## [3.9.1] - 2026-12-04

- Bottom bar (desktop): the 44px items are centred in the 64px bar (`padding: 9px S200 10px`) instead of on the composer's text line (3px above, 16px beneath in 3.9.0).

## [3.9.0] - 2026-12-04

- Account menu (desktop): the bottom-bar avatar opens a popover (`AccountMenu`, `role="dialog"`) with identity, MSC4426 status, presence (Online / Away / Appear offline) and Settings, and carries a presence dot; Settings > Account shares the same `ownPresence` store. With a session to verify the avatar still opens Settings there, and the popover is on right-click and Shift+F10.
- Presence (desktop and iOS): Away and Appear offline are remembered per account (`synara.ownPresence.<userId>` in localStorage / UserDefaults) and re-applied at session start; `NativePresenceOwner::set` publishes the written state to the presence index so the next snapshot does not return the cached pre-write read; DM rows show `unavailable` as Away in the warning colour; labels are Online / Away / Offline.
- Room header tools (desktop): tools are pinned to the header with a star in More options (`pinnedRoomHeaderToolsAtom`, `synara.roomHeaderTools`); the rest collapse into More options by priority with a width/opacity transition, replacing the single compact breakpoint.
- Bottom bar (desktop): items centred on the composer line (`padding: 3px S200 16px`), 24px icons, 28px avatar.
- macOS traffic lights (desktop): `traffic_light_position` y is computed from the close button's measured origin and height (`desktop_traffic_lights.rs`) instead of the fixed `25`, which was about 4pt low in binaries linked against the macOS 15 SDK.
- Settings reopen guard (desktop): `appSettingsJustClosed` only holds back the press that closed Settings from outside the dialog, not a click after Escape.

## [3.8.1] - 2026-12-02

- macOS overlay titlebar (desktop): vertically centered the native traffic lights (`x = 14, y = 25`) inside the `46px` unified header, kept the top `46px` sidebar band for the traffic lights, window drag region, and Hide-sidebar toggle, and placed the workspace switcher (`Home ▾` / space name) and ghost `+` / `⋮` buttons on a full-width row beneath it so titles never truncate.
- Sidebar surface and dark theme ramp (desktop): applied `ContainerColor({ variant: 'Surface' })` to `PageNav` (and `PageNavHeader`) so the room list no longer falls through to the outer `Background` stop, and softened the dark OKLCH `surface` stop (`#101319`) for a cohesive tonal step next to the `#14161c` message canvas.
- Bottom navigation bar (desktop): updated `NavBottomBar` to `minHeight: 64px` (`44px` buttons) to match the height of the single-line message composer band when the formatting toolbar is hidden.

## [3.8.0] - 2026-12-02

- OAuth 2.0 / OIDC / MAS authentication (desktop and iOS): homeserver discovery now detects MSC2965 / MAS authorization metadata alongside legacy `/login` flows, enabling sign-in on MAS-only homeservers such as `matrix.org` and hybrid servers.
- OAuth sign-in flows (desktop and iOS): added RFC 7591 Dynamic Client Registration (`https://synara.whylandcreative.com`) with `0600` per-issuer registration caching, a bounded desktop loopback callback server (`http://127.0.0.1/oauth/callback`), iOS `ASWebAuthenticationSession` (`com.whylandcreative.synara:/oauth/callback`), backward-compatible encrypted session envelopes, token rotation, RFC 7009 logout revocation, account management portal links in Settings, and iOS NSE cross-process refresh locking with scoped rotated-session persistence.
- Strict E2EE device sharing (desktop and iOS): added an opt-in **Exclude unverified devices** (`CollectStrategy::IdentityBasedStrategy` / MSC4153) toggle in Security / Devices settings with seamless in-place `Client` reload, keeping the default `AllDevices` behavior unchanged.
- Curated themes and desktop chrome (desktop): added curated OKLCH theme palettes, ambient atmosphere wash, macOS `TitleBarStyle::Overlay` integration, and shared UI primitives (`SynaraButton`, `SynaraSegmentedControl`, `HorizonWash`).

## [3.7.0] - 2026-12-01

- Log out (desktop and iOS): a confirmed log out wipes the account's store tree and store key and deletes its session material; an interrupted wipe is recorded in a `.wipe-pending` marker and finished before any later store open. Only explicit intent from the confirmation wipes; the rejection watcher, automatic clean-up, failed opens and refused sign-ins never do.
- Sign in (desktop and iOS): `/login` no longer sends the previous device ID. A leftover store is reused only when `session-end.json` records a soft logout for the same device; otherwise it is replaced after the homeserver accepts the credentials, and the sign-in result reports `replacedLeftoverStore` for a one-time notice. Unreadable or busy stores fail the sign-in with `store-locked` or `store-open-failed`.
- Removed: the own-device key republish (`verification/publication.rs`) and the device ID peek as the default sign-in path.
- Verification status (desktop and iOS): only cross-signed sessions read "Verified"; `verified_locally_only` reads "Not verified" with a detail line and offers Verify; the current session's row follows the own-verification state; desktop shows "Signed by your identity".
- Stale signature (desktop and iOS): the device snapshot reports `own_verification_detail` (`stale_signature`, `repair_failed`) and a per-device `stale_signature`, claimed only when the current self-signing key ID is known; the own-device signature repair settles after detecting it.
- Notification extension: refuses to open or create a store whose account root is missing or has a pending wipe.
- Docs: D-LOGOUT-WIPE and the destructive lifecycle notes record the new behaviour and its reason.

## [3.6.0] - 2026-11-30

- Device verification (desktop and iOS): a device that holds the complete private cross-signing identity and a verified own identity but was never signed by the self-signing key now signs itself, as the SDK's recovery path does. It fixes a device stuck on "Unverified" with "Cross-signing: Ready" after a completed emoji comparison, which also blocked draft sync. The repair is skipped during a cross-signing setup or identity reset.
- Saved attachments (desktop): files saved from a message get `com.apple.quarantine` on macOS and a `Zone.Identifier` stream on Windows; long names are cut by bytes and keep their extension.
- Mentions (desktop and iOS): a pill's label is the linked user's display name or Matrix ID, never the sender's link text; desktop resolves names from the room's members on every surface. A link whose text is its own `matrix.to` address stays as written.
- Links: desktop checks a bare address among words against the real target; iOS shows the real host beside mismatched link text and opens only http, https and mailto links.
- Attachment names (iOS): bidi and invisible characters are replaced and names are cut by bytes.
- Image packs (desktop): only plain `mxc://` URLs are accepted from packs and written into sent custom emoji; a null image entry no longer breaks pack consumers.
- Link previews: generic User-Agent with no app name or version, no cookies or referrer; per-site queues with a five-minute skip after a timeout; browser-refused ports are refused.
- Reactions: desktop matches reaction keys across U+FE0F and U+FE0E spellings in the toggle, in-flight tracking and viewer; one click removes every spelling this account sent; iOS folds U+FE0E; ZWJ sequences are covered by tests.
- Emoji: emojibase 18; emoji are looked up by their own characters, which restores the names of 261 ZWJ and keycap emoji.
- Room list (desktop): Home's room ids and sections keep identity on unrelated changes; sections render only when changed; far-off lists mount no rows; the space list and selected-room lookups keep unchanged results; room account data is re-read only while shown.
- Spaces (desktop): `matrix_space_parents_snapshot` answers from the room list's cached graph; a room leaving the list marks the graph dirty.
- Timeline (desktop): `@tanstack/react-virtual` 3.14.26; the live tail's rows stay mounted while the timeline follows it.
- Tests: the dropped-file allowlist uses its production expiry in tests with an injected clock; the macOS secret-store status tests no longer share an injected probe; the iOS mock timeline service guards its call records.

## [3.5.3] - 2026-11-29

- Reactions (desktop and iOS): reaction keys that differ only by the variation selector U+FE0F are one pill, toggling removes the spelling this account sent, and recent emoji match folded. iOS quick reactions and VoiceOver actions follow the same rule.
- Links (desktop): the real-host hint now also appears when the link text shows another address with a port, query, fragment, trailing dot, hidden or bidi characters, a non-ASCII host, ideographic full stops, an address inside a sentence, or an address that does not parse.
- Saved attachments (desktop): bidi controls, zero-width characters and line separators in a file name are replaced, Windows device names are prefixed, and the length cut no longer ends on a dot or space.
- Notifications (Linux): the message body is escaped for notification servers that render markup.
- Link previews: IPv4-translated IPv6 addresses of private hosts are refused.
- Room list (desktop): published snapshots keep unchanged room summaries, orders and presentation parts; the unread map, badge and tray update only when a count changes; the rank map is built once per order.

## [3.5.2] - 2026-11-24

- Link previews (desktop and iOS): a message that mentions someone could show a preview card for that person's homeserver ("Synapse is running"). The mention's plain body spells the user ID out, and link detection took the server name of `@alex:example.org` as a web address when the formatted body had no link to preview. A server name that directly follows a Matrix ID's sigil and localpart (`@name:`, `#room:`, `!id:`, `$event:`, `+group:`) is no longer a link, so it is not previewed and not tappable in plain text either.

## [3.5.1] - 2026-11-24

- Timeline (desktop and iOS): consecutive messages from one person are grouped under one name, avatar and time only when each was sent less than 5 minutes after the previous one. The limit was two hours, so someone writing now and then through a morning appeared under the time of their first message. The gap is measured from when the previous message was first sent; edits do not change it.
- Dependencies: `cookie` 0.18.3, which fixes private cookie nonces that could repeat in a process that forks (RUSTSEC-2026-0594). It comes in through Tauri.

## [3.5.0] - 2026-11-22

- Desktop: click a message's sender, the name or the avatar, to open that person's profile, with Message, Mention, Copy user ID, Ignore and the moderation actions. It is the popover the member list and mentions already open. Message opens your direct message with them and creates it (encrypted) when there is none; it no longer sends you to the new-chat form to press Create. A second click while the chat is being created does not make a second one.
- iOS: tap a message's sender, the name or the avatar, to open the member sheet that mentions and the member list open. Send message there now opens your existing direct message with that person and takes you to it; it used to create a new direct message every time and stay on the sheet.
- Dependencies: `url` 2.5.9, which fixes a stack overflow in `Url::origin()` on nested `blob:` URLs (RUSTSEC-2026-0592).

## [3.4.1] - 2026-11-21

- Desktop (macOS): with "Use smart quotes and dashes" on, typing two hyphens and then a letter or a space left the hyphens in the message box with an extra dash after them ("--—"), and typing stopped until you clicked in the message box. WebKit applies the replacement while it inserts the next typed character, when the page was one character ahead of the editor's own text, and the editor inserted the dash at the page's caret instead of over the hyphens. The message box now applies the replacement itself and keeps the caret. This also covers smart quotes, macOS text replacements, autocorrect and a picked spelling suggestion, in the thread pane and when editing a message in place.
- Room list (iOS and desktop): a room could keep an old last message, time and place in the list while it was active, until you opened it. It happened when the app caught up after being suspended or offline and the newest events of a room were all edits, reactions or deletions; an agent that streams its reply by editing one message does this on every catch-up. Nothing among those events can be a preview, and the Matrix SDK's background loading of older events, which exists for this case, had been off since 2.3.0 to save requests at sign-in. It is on again. It also fixes rooms that showed no last message at all, and unread counts made on the device (encrypted rooms), which stopped at the 5 newest events of a room that was not among the 20 most recent.
- Sign-in and a start with an empty cache now load some history in the background, three rooms at a time: about one request per room, more for a room where you are many messages behind, and up to 21 for a room with no read position. A pending invite costs one request the server refuses. The room list does not wait for this.
- iOS: a draft written on another device could stay hidden until you left the room and opened it again. The room now also checks for a newer draft when you return to a room that was kept open, when the app comes back to the foreground, and when you finish editing a message. A synced draft that could not be shown because you were typing at that moment is offered again; before, it was counted as taken.
- Dependencies: TanStack Query 5.108, html-react-parser 6.1.10, i18next 27.1.5, i18next-browser-languagedetector 8.3.1 and typescript-eslint 8.73. `emojibase` stays at 17 and `@tanstack/react-virtual` at 3.14.14.

## [3.4.0] - 2026-11-20

- Desktop (Linux): the Hardware acceleration setting has a Restart now button once you change the mode. Closing the window leaves Synara running in the tray, so the new mode did not apply until you quit from the tray icon; the note under the setting now says so.
- Desktop: quick edit from the keyboard, as in Slack. With the message box empty, press Up to select your last message in that room; press E to edit it in place. Saving or cancelling the edit puts you back in the message box. While a message is selected, Up and Down move between messages, and Escape (or Down from the newest message) returns to the message box. E edits only your own text messages. A thread pane's message box selects your last reply in that thread. With a draft in the box, Up moves the caret as before. If your newest message is still being sent, Up waits for it rather than selecting an older one. A message that has focus is now announced to screen readers by its sender and text instead of "Message actions". Both keys are in the keyboard shortcut list (Cmd/Ctrl+/).
- Sync drafts across devices now works on every verified device, without the recovery key. Before, the key that encrypts synced drafts was created only when a device set up recovery or entered the recovery key, so an account whose devices were all verified by emoji or QR code never synced drafts. A verified device now asks your other verified devices for the key and creates it after a few seconds if none has it; devices that each created one settle on the same key. Every device needs this version. The hint under the setting (Settings › Messages) says when a device is not verified, and updates by itself once sync starts.

## [3.3.0] - 2026-11-19

- Desktop: room folders. Group rooms into your own sections in the room list, such as "Work" or "Side projects". A room's menu has Move to folder, with New folder… and Remove from folder; Home options has New folder. Folders show on Home between Favorites and Rooms, in a space when they hold rooms of that space, and sync to your other devices. A folder's menu (its ⋮, or right-click its title) has Rename, Move up, Move down and Delete folder; deleting a folder puts its rooms back in Rooms. A folder collapses like other sections and then shows its unread on its title. Favorites stay in Favorites and keep their folder. Direct messages and spaces cannot go in a folder. Rooms in a folder follow the Rooms sort.
- iOS: room folders. Group rooms into your own folders in the Rooms list; they sync with your other devices and with desktop. Each folder is a section after Favorites, in your order, and collapses like the others, showing its mention count (or an unread dot) while collapsed. Long-press a room and choose Move to folder to pick a folder, make a New folder… with the room in it, or Remove from folder; New folder is also in the menu behind the list's title. A folder's ellipsis menu (or a long press on its header) has Rename, Move up, Move down and Delete folder, which asks first; its rooms go back to Rooms. A favorite stays in Favorites and returns to its folder when you unfavorite it. Direct messages and spaces can't go in a folder. In a space, a folder shows only that space's rooms; the Unread, Mentions and Agents filters hide folders with nothing to show. If a newer version of Synara changed your folders, they still show but can't be changed here until you update. iPhone and iPad.
- Desktop: the selected row in the room list is no longer bold. Bold now means only that a room has something unread; the room you are in is marked by its fill, and is bold only if it also has unread messages.
- Desktop: keyboard shortcuts work from the moment the window shows. A shortcut pressed as the room list first appeared, such as Cmd/Ctrl+/ for the shortcut list or Cmd/Ctrl+K for search, could do nothing, because the app started listening for it a moment after drawing the window. Escape closing a thread just after it opened had the same gap, and View menu items on macOS could be missed for a moment after some settings changed.
- iOS: reading a cached room while offline no longer makes the timeline jump. The "Messages are temporarily unavailable" row stays out while the connection bar already explains the problem, and a sync restart no longer drops and re-shows the Connection Lost bar.
- Dependencies: Slate 0.147 (composer), i18next 27 and react-i18next 18, pdf.js 6.5, Tauri updater 2.14.1 and notification 2.8.0 plugins, tokio, ruma and build tooling. `emojibase` stays at 17 and `@tanstack/react-virtual` at 3.14.14.

## [3.2.1] - 2026-11-19

- Linux: MP4 videos (video attachments and the video in an X post) could play with no sound, because nothing on the system decoded their AAC audio. The pacman package now depends on `gst-libav` and the .deb on `gstreamer1.0-libav` and `gstreamer1.0-plugins-good`, which provide the decoders WebKitGTK uses. If you build from source, install `gst-libav`.
- iOS Settings are grouped like desktop's: your account at the top, then App (General, Appearance, Notifications), Chat (Messages, Media & links, Privacy), Account (Security & recovery, Sessions) and Advanced (Advanced, Diagnostics, About), with Log out last. 24-hour time is on General; Sync drafts across devices is on Messages; GIF search, Play GIF links inline, Link previews, Show X posts and Shorten long links are on Media & links (was "GIFs & Link Previews"); Hide typing & read receipts and Blocked users are on Privacy; the session list is on Sessions; the call service status and the session storage and message security readouts are on Advanced; the push delivery log is on Diagnostics, still linked from Notifications; Licenses, Privacy policy and Support are rows of About. Section and row names use sentence case and match desktop's, such as "Direct messages" and "Mentions of your user ID". No setting was removed or changed, and every setting keeps its stored value.
- Desktop: if the message box runs into an error, it no longer replaces the whole screen with "Something went wrong". The message box reloads in place with your draft, reply and attachments, and gets focus back if it had it. If it fails again right away, a one-line notice takes its place ("The message box ran into a problem. Your draft is saved.") with Try again, Start fresh and Copy draft. The same applies to the thread pane composer and to editing a message in place. Each contained error is written to the desktop log, without the draft's text.

## [3.2.0] - 2026-11-18

- Desktop: hovering a message no longer shows a date-and-time tooltip over the text you are reading. To see a message's full date and time, point at the time beside the sender's name; it appears beside that time.
- Desktop: the follow-on messages in a group no longer show a time in the left margin when you hover them (it was cut off in 12-hour mode on macOS, showing "8:22P"). The only time shown is the one beside the sender's name, and screen readers still read each message's full date and time. The left margin now grows with page zoom, so at 200% zoom avatars no longer overlap the sender's name.
- Desktop: the time beside a sender's name is now only the time, such as "2:03 PM", for every message; it no longer adds "Yesterday" or the date for older ones. The date is in the day heading above the first message of each day, which is now short: "Today", "Yesterday", then "Nov 14th" (with the year for another year). Twelve-hour times no longer have a leading zero ("2:03 PM", not "02:03 PM").
- Desktop Settings are grouped by what you are doing: App (General, Appearance, Notifications), Chat (Messages, Media & links, Privacy), Account (Account, Security & recovery, Sessions) and Advanced (Advanced, Diagnostics, About). General keeps Updates, Date & time and Keyboard shortcuts. The composer, timeline and draft switches are on Messages; Load media automatically, GIF search, Play GIF links inline, Link previews, Show X posts and Shorten long links are on Media & links; Hide typing & read receipts and Blocked users are on Privacy; Thread display is under Appearance › Message display; Show approval details is under Notifications › Agent notifications. Indexed message search, Show hidden events, Experimental widgets, Encrypted state events, the call status and call transport (was "MatrixRTC" on the profile card), Enable developer tools and Reload application are on the new Advanced page, which replaces Developer tools. No setting was removed or changed.
- Desktop: settings search understands questions such as "enable gif", "turn on gifs", "read receipts off", "dark mode" or "block someone": words like enable, turn, on and off are ignored, plurals match, and the best match is listed first instead of every word being required.
- Desktop: Settings reopens on the page you last viewed (General the first time), and links can open a page and a setting (`/settings/<page>/`, `synara://settings/<page>/`).
- Desktop: the account avatar in the bottom bar now opens Settings directly and closes it when pressed again, as Cmd/Ctrl+, does; its menu is gone and Log out is at the foot of the Settings list. When this session is not verified the avatar keeps its warning and opens Security & recovery at Verify this session; when other sessions need review it opens Sessions.
- Desktop: the bottom bar no longer reloads when you switch between Home, Activity, Approvals, Explore and spaces. It is now part of the window rather than of each list, so the avatar keeps its picture instead of flashing your initial, and the unverified-session warning no longer blinks.
- Desktop: the composer's GIF item stays in the "+" menu when GIF search is off (also after "Not now") and opens the Enable GIFs? prompt, which now also offers Open settings. `/gif` with GIF search off says where to turn it on and has an Open settings button. Without a GIF provider the item stays hidden.
- Desktop: after an update, a small "What's new in X.Y.Z" card in the top-right corner of the window lists the release's headline and up to four changes, with a link to the full release notes. It shows once per version (dismiss it, or it is recorded when you quit after seeing it), not on a fresh install, and not over Settings or the verification prompt; Settings › About shows the same notes any time. On macOS and Windows the update prompt lists the same notes before you install. The notes come from one short file per release, `release-notes/vX.Y.Z.json`, checked in CI and by `npm run bump:version` (see `docs/whats-new-notes.md`).
- iOS: after an update, a small "What's New in X.Y.Z" card at the top of the Rooms list shows the release's headline and up to four iPhone and iPad changes, with a Full Release Notes link. It shows once per version (close it, or it is recorded when you leave the app after seeing it), not on a fresh install, and not over a sheet or the verification prompt; Settings › About › What's New shows the same notes any time. The app bundles the same `release-notes/vX.Y.Z.json` files as desktop.
- iOS: the rows on the iPhone Settings screen open their pages again. Since 2.8.0, tapping Notifications, Appearance, Security & Recovery or any other row on iPhone did nothing; iPad was unaffected.
- Desktop: the timeline no longer shows a frame at the wrong scroll position when a message grows while it is being read in WebKit (macOS and Linux).

## [3.1.1] - 2026-11-18

- Desktop: downloading a file attachment now shows what is happening on the file itself. A download that takes more than a moment shows its percentage and a progress bar, then "Finishing…" while Synara decrypts and writes it. When it is done, a line under the file says "Saved to Downloads as …" with the name it got there and a Show in folder button (on Linux without a file manager service, Show in folder opens the Downloads folder). A failed download says why on the file, with Retry, instead of in the banner above the timeline. The media viewer's Save and the Markdown preview's Download show the same download and its result.
- Desktop: two downloads of the same file name at once no longer fail; the second is saved as "name (1)". A download is written to a hidden temporary file and only takes its name once complete, so quitting mid-download no longer leaves a partial file in Downloads.
- Desktop: picking an emoji from the composer's emoji picker no longer replaces the screen with "Something went wrong … Cannot resolve a DOM node from Slate node". The picker refocused the message field before the new emoji was drawn; it now waits until it is. An emoji or mention inserted right at the end of a link now goes after the link instead of becoming part of it.
- iOS: the app icon counts conversations that need attention instead of unread messages. A room adds 1 when it has a mention, is marked unread, or has unread messages that notify you (DMs and rooms set to notify for all messages); muted rooms, spaces and mentions-only rooms without a mention add nothing. Later adds 1 per reminder that is due, not per saved item. The app sets the icon itself while it runs instead of applying the push server's per-message count, notifications that arrive in the background add 1 per new conversation, and reading a room removes its delivered notifications.

## [3.1.0] - 2026-11-17

- Desktop (Linux): a new Balanced drawing mode is the default for the Arch package. Settings → Appearance → Window → Hardware acceleration is now Off / Balanced / Full. Off drew every frame on the CPU and copied it on the thread that also handles typing, so an animated "is typing…" indicator alone kept about a third of a core busy and typing stuttered. Balanced keeps GPU compositing and turns off only the DMABUF display path behind most NVIDIA blank-window reports.
- Desktop (Linux): if the web view crashes in Balanced or Full, or a start in those modes ends before the window has drawn (such as NVIDIA's "Error 71"), Synara switches to Off on its own, restarts, and says so in Settings; choosing a mode tries again. A web view that ends for any other reason is reloaded instead of leaving a blank window.
- Desktop: continuous animations (typing dots, spinners, progress and connection bars) pause while the window is unfocused, and in Off mode move in a few steps a second instead of every frame. The message highlight pulses three times instead of forever.
- Desktop: the composer no longer saves the draft, converts it to Markdown and sends it to the core on every keystroke and cursor move. Drafts are written after a short pause in typing (at least every 2 seconds), and at once on send, room or thread switch, window blur and quit.
- Desktop: an edit to one message (such as an agent updating a long progress message) re-renders only that message instead of every visible one.
- Desktop: while the side pane shows a thread, its expanded inline copy in the room no longer keeps a second live stream.
- Read receipts sent while a thread pane closes no longer fail, and read-receipt errors now name their actual cause.
- Desktop diagnostics: Performance capture records typing latency (key press to next frame), and `scripts/linux-thread-load.sh` samples Synara's main-thread load on Linux.

## [3.0.1] - 2026-11-11

- Desktop (Linux): in a short tile under a tiling window manager the message composer was cut off below the window. Synara asked for a window at least 480px tall; the compositor ignored that, but the window was still drawn at 480px and its bottom fell outside the tile. Under a tiling window manager the floor is now 240×160, and the composer stays in view down to that height.
- Desktop: the empty 28px strip under the composer is now a 12px gap.
- Synara mark (desktop and iOS): the centre ring is now joined to the rest of the mark, with two spokes to the nodes on the arc and the ring set against the wing. Updated in the app, the app icons on every platform, the tray icon and the Windows installer.

## [3.0.0] - 2026-11-10

- Desktop navigation: the left rail is gone. A bar at the bottom of the room list holds Home, Activity, Approvals and your account menu, and spaces moved into a switcher on the list's title (Ctrl/Cmd+Shift+S), with search, folders, drag to reorder and a Manage spaces dialog. The list header says Home, as the switcher and the bar do.
- Desktop (Linux): tiling mode. Under Hyprland, Sway, Niri, i3 and similar window managers Synara drops its own title strip and no longer restores window size and position, which the compositor decides. Settings → Appearance → Window has Auto, On and Off, applied at once.
- Desktop: windows can be as small as 360×480. Layouts were checked and fixed from 380 to 1100px, side panels open as overlays below desktop width, and the width breakpoints follow page zoom.
- Desktop keyboard: one shortcut list with a help sheet (Ctrl/Cmd+/). Alt+1–4 (⌃1–4 on macOS) open Home, Activity, Approvals and Settings; next/previous room and next/previous unread reach rooms that are scrolled out of view; F6 moves focus between panes; optional Vim-style list keys (j/k, g g, G), on by default in tiling mode.
- Desktop: `synara status` prints unread, mention, invite and approval counts as text, JSON or a Waybar module (`--follow` keeps printing), and exits with 3 when Synara is not running.
- Desktop: `synara://` links open a room, an event or a place in the running app. Registered on macOS, in the Arch, deb and rpm desktop entries and by the Windows installers.
- Desktop (Linux, macOS): message notifications have Mark as read and Reply. Mark as read works with the window closed. On macOS Reply takes your text in the notification; on Linux it opens the room with the composer focused. A reply from a thread notification goes to the room's main timeline.
- Desktop appearance: Follow system theme colors. On Omarchy, Synara takes the background, text and accent of the current theme and follows theme switches; on macOS it follows the system accent color. New interface and monospace font settings.
- Desktop (Linux): Hardware acceleration switch in Settings → Appearance → Window, applied on the next start. Each package keeps its current default (the Arch package draws on the CPU; deb builds are unchanged). Choosing it on NVIDIA also turns explicit sync off for Synara, which otherwise ends the app at startup with a Wayland protocol error. `SYNARA_RENDERING=safe` or `gpu` overrides the setting for one start.
- New Synara mark (desktop and iOS): a simplified mark that stays readable at small sizes replaces the detailed one in the app, the app icons on macOS, Windows, Linux and iOS, the tray icon and the Windows installer.
- Desktop: rooms created at room version 12, whose IDs have no server part, open again. They failed with "Native Matrix room power levels are unavailable".
- Desktop sign-in: a homeserver on this machine typed as `http://localhost:8008` now connects. The scheme was dropped and the address tried over HTTPS.

## [2.9.3] - 2026-11-09

- Links (desktop and iOS): a file path or file name in a message is no longer turned into a web link. `submission/README_SUBMISSION.md` linked to submission.md, because `.md` is a real top-level domain and the underscore ends a domain name. An address now links only when it starts a word, and a bare name ending in .md, .py, .rs, .sh, .zip or .mov links only with a scheme or www. Link previews follow the same rule.
- Question cards (desktop and iOS): the 1️⃣–🔟 and ⏭️ reactions Hermes seeds on a structured question card, and answers sent as those reactions, no longer repeat as reaction pills under the card, which already shows the choices and the answer. Other reactions stay; plain-text fallback cards are unchanged.
- Desktop: the room list can be hidden to give the room the window's width. The new button at the top of the rail, Cmd+Shift+D (Ctrl+Shift+D on Linux and Windows, also from the composer) or View → Show/Hide Room List on macOS slides the pane into the rail and back. The list keeps its scroll position, search and collapsed sections, and the choice is remembered on this device. While the list is hidden on a space, the button shows that space's unread like the rail does (a red count for mentions and DMs, a dot for other unread); on Home, Home's own badge is the one count. With reduced motion the pane hides without sliding. Settings → General → Keyboard shortcuts lists the shortcut.

## [2.9.2] - 2026-11-09

- Security: RUSTSEC-2026-0459 (bundled SQLite and crafted -wal files) is recorded as a scoped audit exception until the Matrix SDK release that moves to rusqlite 0.41; see docs/rust-dependency-security.md.
- iOS: tapping a mention opens that person's member sheet in Synara (the one the room's member list shows), or a short note when they are not in the room, instead of opening matrix.to in Safari. Room and thread timelines both handle it.
- Slash commands (desktop and iOS): Core now parses, checks and runs every slash command, so both apps offer the same ones. New: `/topic`, `/roomname`, `/nick`, `/myavatar`, `/op`, `/deop`, `/msg`, `/query`, `/whois` (opens the profile), `/upgraderoom`, `/jumptodate`, `/spoiler`, `/plain`, `/html`, `/lenny` and `/help`, with `/j` and `/goto` for `/join` and `/part` for `/leave`. The suggestion list shows each command's usage and only the commands your power level allows here (no `/ban` for someone who can't ban; `/converttodm` only outside direct messages). `/ban`, `/delete` and `/upgraderoom` ask before they run. `/acl` on a room without a server ACL starts from "allow every server" instead of an empty allow list that would shut everyone out. iOS gets slash commands for the first time: a suggestion list in the composer, a confirmation alert, and the profile sheet, room jump or help sheet a command asks for.
- Mentions (desktop and iOS): typing "@Alex" without picking from the list now sends a real mention (pill and `m.mentions`) when exactly one member of the room is called that; a name two members share, or nobody's, stays text. Full Matrix IDs and their localparts (`@alex`) work too.
- Desktop (Linux, macOS): an agent-approval notification now closes itself once the approval is decided on any device (for example on your iPhone), settled by Hermes editing the card, removed, or expired, even with the window closed to the tray. Before, it stayed on screen (on Linux, until dismissed by hand) because the approval inbox drops a card Hermes edited to its outcome instead of reporting it decided, and only the window's own timers could close it. The desktop app now checks each approval alert it showed with Core every 10 seconds until it is settled.

## [2.9.1] - 2026-11-06

- Security: vodozemac 0.11.2 (Matrix end-to-end encryption) fixes degraded zeroization of secrets in memory (RUSTSEC-2026-0445, RUSTSEC-2026-0451, published 2026-11-06).
- iOS: a long message no longer spills over the top and bottom of the composer. When the keyboard leaves too little room for the composer's full height, the text field now takes the height it is given and scrolls, keeping the cursor in view. A UI test types a long draft and checks the field stays inside the composer.
- Question cards (desktop, iOS): when Hermes asks a clarifying question, Synara shows it as a card with one button per choice (the recommended one marked), toggles and Send for multiple-choice questions, an "Other…" field for your own answer and Skip when allowed. A single choice or Skip sends the keycap or ⏭️ reaction; several choices or your own text go as a reply to the card. Only the person asked can answer; others see the card read-only. Once Hermes settles the question (by editing the card), the card shows "Answered: …", "Skipped", "No answer (expired)" or "Cancelled". Today's plain-text prompts (starting with ❓) also become cards, answered by reply.
- Drafts (desktop and iOS): draft sync now starts after restoring encryption backup with your recovery key. In 2.9.0 only secret-storage unlock and setup created the drafts key, so devices that recovered through backup restore never synced and said nothing. Settings now says when this device isn't syncing drafts yet and where to enter the recovery key.
- Desktop: picking someone from the @mention list no longer crashes the screen ("Cannot resolve a DOM node from Slate node"). Closing the list refocused the composer in the middle of React's update, before the inserted mention had any DOM. It hit Linux because WebKitGTK moves focus to the clicked row. The room composer and the message editor now refocus after the update draws. A browser spec drives the real autocomplete menu in Chromium and WebKit.
- Desktop: slash commands typed out in full (`/kick @name:server`) now run, instead of being sent to the room as text unless picked from the command list. An unknown `/command` is refused with an error instead of being sent. `/remove` works as Element's name for `/kick`.
- Desktop: a device without the drafts key no longer asks Core to save a draft on every keystroke. Each attempt was rejected and logged, which filled the log with thousands of `matrix_drafts_save` lines.
- Desktop and iOS: mentions and other matrix.to links no longer get a web link preview. The preview card for a mention opened matrix.to in the browser instead of the profile. A real link in the same message still gets its preview.
- iOS approvals: approving or denying an agent action no longer shows a "decision sent" alert; the card shows the decision, and errors still alert.

## [2.9.0] - 2026-11-05

- Drafts (desktop and iOS): an unsent message follows you to your other Synara devices, so you can start typing in a room on one device and finish on another. Drafts are end-to-end encrypted in your room account data: the homeserver sees only that a room has a draft, when it changed and a rough size. The key is kept in secret storage, so a device that has entered your recovery key can read drafts. A device you verified with another device asks your verified devices for the key itself. Opening a room shows the newer draft. If you are typing when a newer draft arrives, Synara asks "Draft updated on another device" (Use it / Keep mine) instead of overwriting your text. Sending clears the draft everywhere. A draft over about 46 KB is cut for syncing, and the other device says so. Desktop keeps rich formatting between desktop devices; iOS receives it as Markdown (bold, lists, quotes, code, links, and mentions that still send as mentions), and a draft from iOS shows its formatting on desktop with Markdown off. iOS syncs the room composer, not yet thread composers. Turn it off per device in Settings → General (desktop) or Settings → Security & Recovery (iOS); on by default. Attachments in drafts come later.
- Composer formatting (desktop): rebuilt on one documented model (docs/composer-formatting-model.md), shared by the room composer and the message editor.
  - Shift+Enter (and Enter when it does not send) starts the next list item, including on an item with sub-items; on an empty item it steps out a level, then leaves the list. In a quote or code block it adds a line, and on an empty last line it leaves the block. A heading never continues into an empty heading.
  - Backspace at the start of a line removes that line's formatting first (list marker, quote, code, heading), then joins lines. It no longer deletes text below a list.
  - Toolbar and shortcut formats apply to every selected line: several lines become one list, quote or code block. Turning numbering on under a numbered list extends it; after a note in between it carries on from the last number (1, 2, 3, note, 4), and the composer shows the numbers that are sent.
  - Outdenting a list item keeps reading order. Tab and Shift+Tab move every selected item.
  - Escape removes inline formatting, then block formatting, after closing suggestions or a reply. Toolbar buttons keep the editor focused.
  - Markdown mode: a line starting with `- ` or `3. ` continues with `- ` or `4. ` on the next line; an empty item ends the list.
  - An empty list, quote or code block no longer stays behind as a room's draft (it showed as a stray dot beside the placeholder); deleting everything leaves a plain line.
  - Editing and pasting keep line breaks inside paragraphs and list items, and lists inside quotes. Quotes fall back to `> ` lines in the plain-text body.
- Composer formatting (iOS): Return continues a `- `, `1. ` or `> ` line, and on an empty item it leaves the list. The numbered-list button carries on from the list above, and switching between list, quote and heading replaces the marker instead of stacking it. Headings send as level 1–3 like desktop. Code blocks no longer add blank lines.
- Timeline (desktop): Jump to Last Read shows a spinner while it opens and ignores repeat clicks, which used to cancel the request in flight. When it fails, the notice says why. If the message was deleted or you can no longer see it, the button goes away. If the server was too slow, it suggests trying again. The vague "not available in this context" error is gone. If the read marker sits among hidden events (joins, bridge state, reactions), Core pages back to the nearest visible message instead of failing. A first load that takes more than 8 seconds says the server may be slow and offers Try again.
- Timeline (desktop): loading older messages keeps fetching until at least 12 new messages show, up to five pages per request. In rooms full of joins, bridge activity or hidden events, one page could add almost nothing, so you had to keep clicking.
- Connection status (desktop, iOS): a thin beam under the titlebar (desktop) or navigation bar (iOS) shows the connection coming back. A red pulse runs across it once the connection has been down for a few seconds, or at once if it failed. It fills green when you're connected again and fades out about 1.5 seconds later. A healthy connection and short sync blips show nothing. On desktop it replaces the "Connection Lost! Reconnecting..." and "Connected" text banners; a failed connection still says so in words.
- Connection banner (iOS): "Connection Lost!" with Retry now sits under the room list, room and thread headers instead of being drawn underneath them, where the header covered it.

## [2.8.1] - 2026-11-02

- Room list (desktop, iOS, iPad): read rooms recede to a quieter grey, unread rooms are bold with a short bar at the left edge, muted rooms are dimmer still, and the selected room sits on a filled row (the accent colour on iPad). Section headers are small captions with a visible chevron and more air above each group. Long room names keep their ending ("Project - Hom…agement"). Direct messages show a presence dot, green when the person is online and grey when offline.
- Rail (desktop): Home, spaces, Activity, Approvals and your account. The Direct messages, Explore, "+" and Search buttons are gone; create, join, new message, explore and create space live in the "+" menu at the top of the list, and the search field opens the global switcher (⌘K).
- Composer (desktop): typing after a pasted link, with or without a space first, writes plain text instead of extending the link.
- Updates (macOS): after an in-app update the app quits and reopens through the system once the old process has gone, so the Dock keeps your pinned icon instead of adding a second one.

## [2.8.0] - 2026-11-02

- Room list (desktop): rooms and direct messages are one list. "Direct messages" is a collapsible, activity-sorted section under Rooms, and the Direct messages rail button jumps to it instead of swapping the whole list. Rows are 15 px like the timeline; an unread room is bold, a mention or an unread direct message gets a red count badge, and a plain unread shows a dot. Muted rooms are dimmed with a slashed bell; private, invite-only or restricted rooms show a lock. A search field replaces the three utility rows, with create and join behind a "+" menu. Space lists gain sort, favourites and empty states. The app opens on the room you were last in.
- Messages (desktop): hovering a message shows React, Reply, Reply in thread, Edit (your own), Forward, Save for later and More, in that order, with arrow-key focus. Times appear in the avatar column on hover; edited messages say "(edited)" inline; "New messages" sits on a red rule. Replies quote the original with a thin bar, in the timeline and in the composer preview. System events are quiet italic rows and every room starts with a short intro. The send button is filled when there is something to send, and "jump to latest" shows how many new messages wait.
- Settings and dialogs (desktop): log out, leave, remove avatar, room upgrade, diagnostics and updater prompts share one confirmation dialog; errors show inline under the field; every field has a visible label. Appearance has a segmented theme row, Devices is split into "Security & recovery" and "Sessions", Notifications uses switches that save as you change them, and Approvals has one heading and a consistent Deny/Approve order. Copy is sentence case throughout.
- Activity: the desktop rail button and pane formerly called "Inbox", and the iOS tab formerly called "Notifications", are now "Activity". Old links and the quick switcher still accept the old names. Settings > Notifications keeps its name.
- People: a person's fallback avatar colour is the same on desktop and iOS, and avatars follow one size ladder in member lists, the reaction viewer and profiles on both platforms.
- Rooms (iOS): one 44 pt header with a title menu for spaces and sort replaces the stacked chip rows, so a 6.1" phone shows eleven rooms at once. Sections collapse and remember their state, spaces show their unread counts in the title menu, muted rooms are dimmed, and the lock means encrypted. The first section is "Rooms", not "Channels". Red badges appear only for mentions and direct messages.
- Messages (iOS): swipe a message to reply. Reactions wrap as pills at the desktop size, yours tinted in the accent colour. The long-press menu lists React, Reply, Reply in thread, Edit, Forward, Save to Later and More in the desktop order, with "Delete" last. Reply quotes are tappable thin-bar quotes, thread chips show who replied and when, edited messages say "(edited)" inline, mentions of you are gold, and the composer uses body type with an animated send button.
- Later (iOS): save a message to Later from the long-press menu, into the same list desktop uses. Later rows show an excerpt.
- iPad: Settings is a sidebar and a detail pane, the room sidebar collapses, and the connection banner shows only when you can act on it. The iOS accent colour matches desktop's blue in light and dark.

## [2.7.6] - 2026-10-31

- Room timeline (desktop): the conversation view follows the iOS restyle, sized for a desktop window. Each day starts with a bold heading ("Today", "Yesterday", or the weekday and date) over a full-width rule, instead of a small centered date. Sender names are bold and message text is a touch smaller and tighter (15 px on 22 px lines). Reactions are roomier pills, yours outlined in the accent colour, followed by an add-reaction pill that opens the emoji picker (the hover toolbar keeps its button too). A mention is a pill in the text, gold when it is you and blue for anyone else, with no underline; the tinted band across a whole message that mentions you is gone. The room title is bold, and the composer reads "Message #room" in a channel or "Message Name" in a DM.
- Room header (iPad): the title capsule fits the room name instead of stretching across the pane.

## [2.7.5] - 2026-10-31

- Room timeline (iOS): the conversation view takes after Slack's. Avatars are larger rounded squares, sender names are bold with a smaller time beside them, and each day starts with a bold left-aligned heading over a rule. Your own messages carry your name instead of "You". Reactions are roomier pills, followed by an add-reaction pill that offers your recent emoji. A mention is a pill in the text, gold when it is you and blue for anyone else, instead of a highlight across the whole message. The room header is a back button, a title capsule and a search and details capsule (Liquid Glass on iOS 26 and later), and the composer is one rounded field with the attach button inside, reading "Message #room" or "Message Name".
- Mentions (iOS): typing "@" in the composer lists the room's members who match what follows it; picking one inserts "@Name". The message goes out with the same matrix.to pill desktop sends, and the people it mentions are listed in `m.mentions`, so they are notified. Editing a message keeps its mentions. iOS could not mention anyone before.

## [2.7.4] - 2026-10-31

- Room timeline (iOS): messages are flat rows instead of outlined pills. The text sits directly under the sender's name, on the same edge, and messages from one sender stack closely while a new sender starts a clear gap. The "…" button on every message is gone: long-press a message for its actions (it is still there with VoiceOver or Switch Control on). Your own messages no longer carry a blue fill and outline. A reply shows its quote on one quiet line instead of a block larger than the reply. Messages that mention you get a soft accent highlight with a bar on the leading edge, as on desktop. Deleted and unsupported messages are flat too.

## [2.7.3] - 2026-10-30

- Short links (desktop and iOS): a long web address written out in a message shows as its site and path, such as `yahoo.com/…/patrick-stewart-star-of-x-men-and-…`, instead of filling the chat. The query and fragment (mostly tracking) are left out and marked with `…`, and the path is cut at a word break. The site is never cut, so you always see where a link goes. The link still opens the whole address, hovering it on desktop shows the whole address, and the message itself is sent unchanged, so other clients see what was written. Links with their own text, short addresses, search results and anything but plain web addresses keep their text. Turn it off in Settings → General → Shorten long links on desktop, or Settings → GIFs & Link Previews → Shorten Long Links on iOS (on by default).

## [2.7.2] - 2026-10-30

- Link previews (iOS): the first link in a message shows the same card as on desktop: the site, the page's title and description, and its image, in encrypted rooms too. The iPhone fetches the page with the same code as desktop, which lives in Synara's shared core now, so it has the same limits: public addresses only, checked again after each redirect, the same time and size caps, and no requests into your local network (local names such as `.local`, `.lan` or a bare `intranet` are never looked up, so iOS never asks for Local Network access). iOS does not use Apple's LinkPresentation for this, because it resolves names, follows redirects and loads extra resources on its own. For a formatted message the card is for its first link's target, as on desktop. The card names the link's host first, followed by the page's own site name, so a page can't pass itself off as another site. Messages with an X post, an inline GIF, an approval, an agent card or media get no card. The site can see the IP address of everyone who views the message; turn previews off in Settings → GIFs & Link Previews → Link previews (on by default).
- Link previews (desktop): the card names the link's host first, followed by the page's own site name ("evil.example · Apple"), so a page can't pass itself off as another site. Local network names (`localhost`, `.local`, `.lan`, `.internal`, `.home.arpa` or a single label such as `intranet`) are refused before any lookup, for the first link, every redirect and the image.

## [2.7.1] - 2026-10-29

- Link previews (desktop): the first link in a message shows a card with the page's title, description and image, in encrypted rooms too. Each reader's device now fetches the linked page itself instead of asking the homeserver, whose URL previews Synapse turns off by default, so previews used to fail on most servers and never showed in encrypted rooms. The site can see the IP address of everyone who views the message; turn previews off in Settings → General → Link previews. Existing installs get previews on once. The fetch only reaches public addresses (never your local network, loopback or cloud metadata addresses, checked again after each of at most 3 redirects), takes at most 8 seconds per request and 10 seconds per preview, runs at most four previews at once, reads at most 1 MiB of HTML and a 5 MB image, and sends `Synara/<version> (link preview)` as its user agent. Images are shown through Synara's own media protocol rather than loaded by the page. As before, messages with an X post, an inline GIF, an approval, an agent card or media get no preview card. The message composer's preview of your own link also uses the device fetch now. iOS shows no link previews in this release.
- X posts (desktop): x.com and twitter.com links show the post card again. X's embed service started rejecting requests that carry no User-Agent, so every post failed to load and no card appeared.

## [2.7.0] - 2026-10-29

- Links (desktop): web addresses in formatted messages are clickable again, including every reply and any message with bold, italics or other formatting, from Synara or other Matrix apps. Since 2.3.0 only plain-text messages linked them.
- Look and feel (iOS): a calmer pass that keeps Synara's style. Messages, room rows and avatars sit flat on the page, and soft elevation is kept for floating bars and approval requests that still need an answer. Approval requests are one card with the command shown once, Approve once as the main button, and full-size text-and-symbol buttons instead of emoji that wrap at large text sizes (VoiceOver reads "Approve once", "Approve always", "Deny"; the reactions sent to the agent are unchanged). Agent cards drop filler and placeholder rows, and agent teal marks real agent state. Fallback avatars use flat, muted colours that stay the same for each person. Reaction and send animations respect Reduce Motion, loading rows no longer shimmer, and Settings, Approvals and agent alerts no longer show internal or developer notes; Calls says whether calls are available on the server. Attachment, link-embed and search cards sit flat like messages, and file attachments use a plain symbol instead of a coloured tile. The Synara mark is a larger, centred mark above the name on the server and sign-in screens, About, and the iPad "Select a Room" pane; the room list header keeps its small inline mark.
- Reactions (desktop and iOS): you can now see who reacted. On desktop, hovering a reaction shows "Alice, Bob and 3 others reacted with 👍", and right-clicking it lists everyone by display name and Matrix ID. On iOS, long-press a reaction, or choose "View Reactions" in the message menu, for a list of who reacted with each emoji. Screen readers name the people on each reaction.
- Windows (desktop): signing out and removing local data no longer fails on Windows when the store's database files are still closing. The wipe waits up to five seconds for Windows to release them.
- Windows (desktop): the release workflow installs the Windows setup, launches Synara and requires the sign-in screen to render before anything is published. The Windows workflow can run the same check on any published release (`release_tag`) in a few minutes.
- Sign-in page: lists Windows among the native platforms.
- Look (desktop): a calmer look that keeps Synara's style. The dark theme's accent is blue, like the light theme and the Synara mark, instead of lavender. The sign-in screen keeps its brand panel, with a larger, still mark centred above the name, but drops the animated glow, grid floor, spinning ring and frosted card. The Synara mark is a centred hero on the empty room frame, Settings → About and the loading screen. Agent approval buttons read Approve once, Approve always and Deny with plain icons instead of emoji, and the command shows as one block; the reactions sent to the agent are unchanged. Room, DM and space rows are 32px, so about 18 fit in an 800px window instead of 13. Hovered and selected rows no longer shift up a pixel, fallback avatar colours are less saturated in the dark theme, reply quotes lose their drop shadow, and settings pages drop subtitles that only listed their sections.
- Fonts (desktop): text uses the platform's own UI font, such as San Francisco on macOS and Segoe UI Variable on Windows 11. On Linux, where the system font is often DejaVu Sans, Synara now ships Inter (Latin and Latin Extended only, SIL OFL 1.1) for Latin text and leaves other scripts to the desktop's fonts. Code blocks, inline code, Matrix IDs and developer tools share one monospace font list.
- Timeline (desktop): a message sent right after the same person's join, leave or other room event now shows their name and avatar. The message used to appear with no header, as if it continued an earlier message, most visibly for people with no display name or avatar set. Only messages and stickers, which show who sent them, now group the next message from that sender.
- Updates (macOS): an in-app update now keeps the same Synara.app, so a Synara icon pinned to the Dock stays pinned and matches the running app. Since 2.3.0 each update replaced the whole app folder, which the Dock treated as a different app and showed as a second icon. Synara now swaps only the app's contents, after the same signature check, and falls back to the previous install method (including the administrator prompt) when it can't. The installed version does the install, so the fix applies from the update after the one that ships it.

## [2.6.0] - 2026-10-28

- Sign-in (desktop and iOS): signing in with a plain username now works when the server address is a proxy whose name differs from the homeserver's own name, for example an IPv4 proxy `matrix-v4.example.org` in front of `matrix.example.org`. Synara used to turn `pete` into `@pete:matrix-v4.example.org`, which the server rejects. It now sends the username as typed, as Element does, and uses the Matrix ID the server returns. On desktop, a full Matrix ID whose server can't be reached (for example an IPv6-only server reached from an IPv4 network) now signs in through the server chosen on the sign-in screen instead of failing with "Failed to find your Matrix ID server."
- Windows (desktop): each release now includes x64 Windows installers, an `.msi` and an NSIS `-setup.exe`. The app stores secrets in Windows Credential Manager, shows an unread dot on the taskbar button, and serves its pages and media from Windows' `http://tauri.localhost` origin. Its Rust and renderer tests run on Windows weekly and on demand. The installers aren't code-signed yet, so SmartScreen warns on first run; updates install from inside the app as on macOS, and notifications have no action buttons yet (`docs/windows-support-spike.md`).
- README: lists the Windows installers and what Windows doesn't do yet.
- Privacy manifests (iOS): the app's privacy manifest now declares the required-reason APIs Synara uses (UserDefaults, system boot time and file timestamps), and the notification service has its own manifest. Nothing is tracked or collected; this only states why those APIs are read.
- Dependencies: update pulldown-cmark to 0.13.5 for RUSTSEC-2026-0414.
- Tests: a Rust runtime test no longer fails at random when Tokio reuses a freed worker thread for blocking work.
- Repository: stale branches, stashes and worktrees whose work was merged, superseded or abandoned have been removed.

## [2.5.0] - 2026-10-27

- GIFs (iOS): GIF links from Klipy and GIPHY play in the conversation, and GIF attachments animate (Reduce Motion shows their first frame). The Attach sheet has a GIF option, and typing `/gif` or `/gif high five` opens a Klipy picker with trending GIFs, search and more GIFs as you scroll. As on desktop, a GIF is sent as its link, never re-hosted. Settings → GIFs & Link Previews has "GIF Search", "Play GIF Links Inline" and "Show X Posts". TestFlight builds take the Klipy key from `SYNARA_KLIPY_API_KEY`; builds without it don't offer GIF search.
- X posts (iOS): an x.com or twitter.com post link shows the post's author, text and photos, and its video plays when you tap it.
- Defaults (desktop and iOS): GIF search, inline GIF links and X posts are now on by default. Desktop turns GIF search and X posts on once for settings saved by an earlier version; turn them off again in Settings → General. Klipy, GIPHY and X can see the IP address of a device that loads their content.
- GIFs (desktop): typing `/gif` or `/gif <search>` and pressing Enter opens the GIF picker; before, the text was sent as a message or only became a command chip. The picker's search field no longer shrinks to a few pixels.
- Connection status (desktop and iOS): while the homeserver keeps failing, "Connection Lost! Reconnecting..." now shows and stays until sync gets a response again. Before, each automatic reconnect counted as connected for a few seconds, so the banner never appeared and only a failed send revealed the outage.
- README: brought up to date with the current release, install options, capabilities and release process.

## [2.4.0] - 2026-10-27

- GIFs (desktop): GIF search now uses Klipy, because Tenor's API shut down on 2026-06-30. The picker shows trending GIFs as soon as it opens, loads more as you scroll, and reads "Search KLIPY" and "Powered by KLIPY" as Klipy requires. Typing `/gif` or `/gif high five` opens the picker with that search. Klipy and GIPHY forbid re-hosting their GIFs, so a GIF is sent as its link and Synara plays it inline, loaded straight from the provider; other Matrix apps show the link. Settings → General → "Play GIF Links Inline" (on by default) turns the inline GIFs off. GIF search stays off in builds made without a Klipy key (`SYNARA_KLIPY_API_KEY`).
- X posts (desktop): with Settings → General → "Show X Posts" turned on (off by default), an x.com or twitter.com post link shows the post's author, text and photos, and its video plays in the conversation. Synara fetches the post from X's public embed endpoint, so X can see your IP address.
- Password (desktop): Settings → Account has a Password section to change your password, confirmed with your current one, and optionally sign out your other devices. On homeservers that manage accounts on their own site, such as matrix.org, it opens that account page instead.
- Room list (desktop): a room you create or join no longer stays "Empty Room" in the list after its name arrives or changes.
- Dependencies: update ctutils to 0.4.6 for RUSTSEC-2026-0385 and zstd-sys to 2.1.2 for RUSTSEC-2026-0410. RUSTSEC-2026-0391, RUSTSEC-2026-0398 and RUSTSEC-2026-0403 in zstd 0.13.3 and zstd-safe 7.3.0 have no compatible fix while Matrix SDK search pins Tantivy to zstd 0.13. Tantivy never calls the affected functions, so the audit ignores them as a one-time exception until that changes (`docs/rust-dependency-security.md`).

## [2.3.0] - 2026-10-21

- Redact (desktop): choosing Redact on a message, in the room or in a thread, now asks "Remove this message? This can't be undone." first. Cancel is the default; Escape and clicking outside also cancel, and focus returns to the message's menu button. Only Remove deletes the message for everyone.
- Redact (iOS): choosing Redact on a message, from its long-press menu, the VoiceOver action or in a thread, now asks "Remove this message? This can't be undone." first, with the same words as desktop. Cancel is the default; only Remove deletes the message for everyone.
- iOS: "Sign Out" now says "Log Out", as on desktop. This covers the connection banner's button, logging out another session in Settings → Devices, its prompts and messages, and their VoiceOver labels.
- Desktop: "Logout" and "Sign Out" now say "Log Out", matching iOS. This covers the Settings footer button, the log-out dialog's title and button, the "Log Out" buttons in Settings → Devices, and the options menu and sync-recovery screen; sentences say "log out", such as "Log out of selected devices." and "Failed to log out devices." The encryption safety screen's button now reads "Log Out and Delete Local Encryption Data", the sync-recovery screen says "or log out", and a failed cleanup says "Local log out did not complete." "Sign in" is unchanged. Searching settings for "log out" now finds Devices.
- iOS: interface text now comes from a String Catalog, ready for translation; the English is unchanged. Counts use plural forms, so a single item reads "1 char" or "1 item changed" instead of "1 chars" or "1 items changed". Dates and times use the system's localized formats. The 24-Hour Time setting now also applies to approval times and personal note dates.
- Desktop timeline performance: message updates now reach each open timeline over its own IPC channel instead of an app-wide event. A conversation and each expanded inline thread get only their own updates (the event handed every update to all of them), updates nobody shows are no longer serialized, and large updates such as a reloaded history page are fetched as data rather than run as a script. Reloading the window closes the old page's channels.
- Direct messages (desktop): the room list and the conversation header show the other person's avatar, or their initial when they have none, instead of `#`, as on iOS. Groups and channels keep `#`, and so does a DM whose other person Synara does not know.
- Reset Identity (desktop and iOS): an account that has lost its recovery key and every other device can start over with a new cross-signing identity from Settings (Devices on desktop, Security on iOS) or from the new "Verify This Device" prompt. Synara first says what changes: people you talk to see that your identity changed, you verify your other devices and contacts again, and messages only your old keys can read may be lost unless another device still has them. The homeserver then asks for your account password or, on servers that use an account page, for approval in the browser (Synara opens the page; select Continue afterwards). Recovery setup follows straight away, with a new recovery key. The warning also says that starting the reset removes key backup and the recovery key right away. Leaving the password or approval step, or signing out, cancels the reset; the account keeps its identity, but backup and recovery are already off and this device must be verified again before recovery can be set up, which Synara then says.
- Verify This Device (desktop and iOS): after you sign in on a new device of an account that already has an identity, Synara asks once to verify it from another device, with your recovery key, or by resetting your identity. "Later" closes it for the session and Settings keeps every entry; a brand-new account whose identity the device just created never sees it, and a restored session never does.
- Secret storage status no longer fails when recovery was turned off or reset; the empty default-key event both leave behind now reads as "not set up", so recovery setup works afterwards.
- Read receipts (desktop and iOS): other people now see how far you have read. Synara sends a public read receipt unless "Hide Typing & Read Receipts" is on; with it on, reading still marks rooms read privately, as before. Previously every receipt was private.
- Threads: a room whose newest activity is a thread reply now clears when you read it at the bottom and the reply's thread is in view, instead of staying unread until Mark as Read. Thread replies still make a room unread, and a thread's own unread count still clears only when you open it.
- Failed messages: a message the server refuses for good (too large, not allowed, sent to a room you have left) offers only Discard, on desktop as on iOS, instead of a Retry that fails again. Messages held back for an unverified contact or a changed identity keep Retry.
- Editing: an edit that adds a mention now notifies the newly mentioned person once; added mentions used to notify no one. Edits use the Matrix SDK's edit path, which can also change a message that is still waiting to send (desktop and iOS still offer Edit only on sent messages).
- iOS notifications: if the server will not keep Synara's rule that silences edited messages, push notifications are still set up instead of failing; Settings shows "edited messages may notify" and the notification diagnostics record it.
- Direct messages: marking or unmarking a room as a direct message goes through the Matrix SDK, so it no longer overwrites a direct-message change the SDK is making at the same time.
- Sign-in: the server checks before signing in (login methods, registration) go through the Matrix SDK, and on iOS they name the app and its version (`Synara-iOS/<version>`) instead of "Synara-Core".
- Desktop approvals: approval requests now alert even with Desktop Notifications off or the tray's Do Not Disturb on (the tray item says so), and an approval action's result notice still shows. They are still withdrawn when they expire, and a room raises at most 3 approval alerts a minute; any more arrive as ordinary messages, which Do Not Disturb holds back.
- Desktop: while you type a long message, others now see "typing" without interruption. It used to drop out for a moment every few seconds; it now stops only after 5 seconds without typing, when you send or clear the message, or when you leave the room.
- iOS: others now see "typing" for as long as you type, as on desktop, instead of losing it 4 seconds after your first keystroke. It stops after 5 seconds without typing, when you send or clear the message, or when you leave the room.
- iOS composer: the keyboard stays up after you send, as in Messages, so you can keep typing. Text you type while an attachment uploads or an edit saves stays in the composer; only what you sent is cleared.
- iOS reactions: tap a reaction under a message to add or remove yours. VoiceOver reads each one as the emoji, its count and whether you reacted, and offers the same toggle as an action on the message. The smiley pill that did nothing is gone.
- iOS quick reactions: a message's long-press menu has a row of six emoji (a React submenu on iOS 16): your most-used emoji, shared with desktop through the `io.element.recent_emoji` list, then 👍 ❤️ 😂 😮 😢 🙏. Picking one adds or removes your reaction, and adding one counts as a use on both apps. VoiceOver reads each one as what it does ("React with 👍", "Remove 👍 reaction"), not the emoji's name. React used to always send 👍.
- iOS timeline: the sending spinner, clock and check sit beside the message text instead of over its last line, and Retry and Discard get their own row under a failed message. Web addresses and email addresses in plain messages are now links. VoiceOver reads the timeline oldest to newest, top to bottom, instead of newest first.
- iOS direct messages: the room list and the conversation header show the person's avatar or initial instead of the "#" channel sign.
- iOS performance: message and room-list times reuse their formatters (rebuilt when the 24-hour clock setting changes), timeline rows are built from values worked out once per update, and the room list asks whether direct-message contacts are in a call once per change of contacts or pull to refresh, instead of on every row that scrolls into view.
- Desktop approvals: Approve once, Deny or Review on a notification now always shows a result, even with Synara closed to the tray. Review brings Synara forward at the request. If a decision can't be sent, Synara opens the request and posts "Approval not sent"; after a timeout it says the decision may still be sent; and if the request was already decided on another device, it says which decision was recorded instead of showing your click.
- Desktop notifications: clicking a notification or its buttons right after launching Synara, before it finishes signing in, or after signing out and back in as the same account now opens the conversation or sends the decision once Synara is ready. A notification from a different account only brings the window forward.
- macOS: Synara no longer asks for notification permission when the first message arrives (which could stall images and sync status until you answered). It asks once after sign-in, and Settings shows "Enable" instead of "blocked" before you have been asked. Desktop Integration reports the same permission.
- Desktop notification sounds: message, invite and reminder notifications carry the sound themselves, so macOS Focus and the desktop's Do Not Disturb decide whether it plays; Synara no longer plays its own sound for them. On Linux the notification server plays the standard message sound.
- Desktop sign-out (including a forced or expired one) removes all of Synara's notifications, also ones from an earlier launch, and clears the Dock badge and tray counts. After a restart, reading a room or deciding an approval still removes its older notifications on macOS. Invite notifications go away when you accept or decline the invite.
- macOS: the menu bar icon has a Do Not Disturb item, as on Linux. Hermes action buttons say "Copied" or "Done" depending on what actually happened. Notification and tray failures are written to the app log.
- Room list (desktop and iOS): signing in or starting with an empty cache no longer fetches history for every room. The first sync used to send about two `/messages` requests per room (49 on a 41-room test account, and a refused one for a pending invite); it now sends none. Each room arrives with its last 5 events for its preview and unread count, and only the 20 most recent rooms plus the open one are fully synced. Rooms with nothing to preview in that window sort by the server's activity order instead of alphabetically.
- Room list: your own membership previews as "You joined" instead of your name, or as "Encrypted message" when newer messages can't be decrypted yet. Badges in encrypted rooms are counted on the device only, so encrypted reactions and edits no longer show as unread on servers that count them; unencrypted rooms still use the server's counts when it sends any.
- Room list: rooms that name a space as their parent are grouped under it when the space's admins put them there, as in Element, even if the space does not list them. Removing a room from a space also removes the room's link back to the space when you are allowed to.
- iOS room list: spaces no longer appear as channels, low-priority rooms get their own "Low priority" section at the bottom (on desktop they move to the bottom of the list), and a list that has not synced yet shows the loading placeholder instead of "No Rooms".
- Room list: mention badges stay accurate after signing in or resuming, also for mentions older than the messages synced for each room. Synara reads your unread highlight notifications from the server once after the first sync (and again after a resume or a gap, at most every 30 seconds), and a room you read clears its mention badge at once.
- iOS: the Agents filter and agent-room styling work in the app, not only in previews. A room is an agent room when an account listed in Agent Notifications is a member, or when its newest message is an approval request or an agent workflow; desktop and iOS use the same rule.
- Presence: other people's online status now shows on desktop and iOS. Sliding sync never delivers it, so Synara reads it from the server for the people you are looking at, at most once a minute each.
- Background work: if the room-list owner or a sync watchdog stops on an error, it restarts instead of leaving the room list without updates for the rest of the session. Bursts of updates no longer push other pending updates out of the iOS update queue, and invites cost fewer database reads per refresh.
- iOS: a message you send is never lost if Synara is closed or killed before it goes out. Every send goes straight into the persistent send queue, also while Synara is still connecting or offline, and is sent when the connection is back; a message sent before Synara had a session is kept on the device and handed over on the next launch. Text you typed but did not send stays in the composer across relaunches, and is removed when you sign out.
- iOS: sending the same text twice ("ok", "ok") shows and sends both, each exactly once, and a retry or reconnect never sends a message a second time. A message that is still sending shows a spinner on its bubble; one the server refused shows Retry and Discard on the bubble (Discard only when retrying cannot help, such as a message too large for the server), and Discard is also in the message's actions while it is sending. Retry resends the same message instead of adding a copy.
- Desktop: sending a message returns as soon as it is queued, so the composer is ready again at once. When the server refuses an attachment or edit, the error says why (too large, not allowed, encryption) instead of a generic refusal.
- Sending (desktop and iOS): after a failed send because of a network or server error, Synara waits 5 to 60 seconds before trying again (or until the connection is back) instead of retrying at once, and it no longer wakes the send queue while the app is suspending.
- Timeline: a room that is slow to open, jump to a message or load older messages no longer holds up images, reactions, snapshots or opening other rooms, on desktop and iOS. Opening a room no longer waits up to 10 seconds for background history loading, loading older messages gives up after 20 seconds instead of retrying for minutes, and after a laptop sleep or a long background a busy room offers its earlier messages again instead of claiming it has reached the beginning.
- iOS: Synara's core runs on several threads instead of one, so a large sync, a decryption burst or a slow Keychain call no longer stalls message updates, sends and the notification extension's shared key-store lock.
- iOS: opening a room from a notification loads its earlier messages and keeps receiving new ones, the same as opening it from the room list. You no longer need to leave the room or relaunch Synara to see its history.
- Desktop: click an image to view it full size, or use the corner button on a video; the viewer can save the original. An image or video that can't be shown falls back to its file. Inline thread replies show formatting, and a thread that fails to load or page offers Retry. Search results, pinned messages, the notifications inbox and room topics now render text the same way as the timeline, including mentions and links that open in Synara.
- Desktop: less work in the background. Room-list updates no longer get lost while a refresh is running, a change to one room no longer re-renders every room, polling slows down while the window is hidden, and sending a message no longer reloads the timeline. Starting a direct message reuses an existing one, the sign-out warning about encrypted rooms works again, and about 10,000 lines of unused code are gone. Error messages across the app explain what went wrong instead of showing raw error text.
- Desktop timeline: "Hide Profile Change" hides only membership changes, so room name, topic, permission and encryption changes always show. Editing a message happens in place with the normal composer and keeps its formatting and mentions. Custom emoji, matrix.to links (which open in Synara) and messages that mention you render properly, and links show where they go. Load errors and gaps say what happened and offer Try again or Go to latest instead of bare text. Media auto-load, user name colours and Show Hidden Events settings now take effect, and hiding read receipts no longer stops Synara from marking rooms read. Screen readers get landmarks, a room heading, announcements of new messages and proper menus; animations respect Reduce Motion.
- Desktop notifications: clicking a notification for a direct message or a room in a space opens the conversation instead of a "View" card. Messages are no longer dropped while the Notifications list was the last page you opened. Notification sounds play only when a banner is shown, delivered notifications and the badge clear when you read a room elsewhere or sign out, invite notifications open your invites, and Hermes action buttons work every time.
- Desktop composer: the message box clears as soon as you send, so you can keep typing while a slow send finishes, and messages always go out in the order you sent them. If a send fails, its text comes back into the box (with anything queued after it) and the error says what went wrong instead of "Could not send message". Sending in the room no longer closes an open thread pane. Enter picks the highlighted mention, command or emoji suggestion; Ctrl/Cmd+Enter always sends. Slash commands report failures and usage mistakes. The homeserver's upload size limit is applied, staged files no longer show a false "uploaded" check, and typing with an input method (Japanese, Chinese, Korean) no longer triggers Escape, Backspace or Tab actions mid-composition.
- Desktop accessibility: dialogs are announced as dialogs, take focus when they open, close on Escape and return focus to what opened them, and the app behind them can't be reached by keyboard or screen reader. Menus return focus when they close. Keyboard focus is clearly visible in the room list, text fields and the Following bar. About 100 icon-only buttons and settings switches now have names. The room list supports arrow keys, Home and End, and the quick switcher (Cmd+K) works as a screen-reader combobox. Timestamps, read room names, muted text, the composer placeholder, links and light-theme user name colours now meet WCAG AA contrast, so several of them are a little darker. Links in messages are underlined. Page zoom goes up to 200%.
- iOS: notification previews and approval Approve/Deny keep working when Synara has been in the background for a while. Signing in on iPhone no longer requests a refresh token, so the access token the notification extension uses does not expire after a few minutes (Synapse's default is 5). Sessions signed in with an earlier version keep refreshing in the app; if previews still show generic text after an update, sign out and sign in again. The notification diagnostic report counts previews that failed because the server rejected the session. Desktop is unchanged.
- Media: photos, videos and files you send to an encrypted room load on the device that sent them, on desktop and iOS. Ones that stayed broken after an earlier send load again too.
- Media: large images, videos and file downloads no longer fail after 30 seconds on a slow connection. A download now fails only when the server stops sending for 30 seconds.
- Opening a room or the security settings no longer starts a loop of encryption-status requests, on desktop and iOS. Accounts without cross-signing saw about 60 requests a second and 20-27% CPU while a room was open; status is now read again only when it changes.
- iOS: sending a photo or file while the connection is slow or the server is failing no longer crashes the room. The attachment shows as sending, with your own preview, until the server has it, instead of a broken image.
- Threads: a notification or link to a reply in a thread opens that thread at the reply, with the room behind it, and new replies keep arriving. Previously the room showed only that thread's replies, out of order, as if they were the room's messages.
- Desktop: opening a notification or link for a recent message keeps the room live, so newer messages appear without Jump to latest.
- A notification or link to a message that was deleted, or that you can no longer see, now says so and opens the room at its latest messages instead of showing "Messages are temporarily unavailable".
- iOS: rooms stay live while you read history. Scrolling up to load earlier messages no longer stops new messages, edits, reactions and read receipts; back at the bottom they are there without Jump to latest, and the messages you were reading stay in place. Opening a room whose unread messages fit on screen marks them read without a scroll. Rooms whose recent events are mostly hidden ones load earlier messages on their own, and history after a reconnect can be loaded again. Jump to Last Read hides while the last-read message is on screen, scrolls to it when it is already loaded, and otherwise opens it without closing the live room, or says it couldn't be loaded. A message opened from further back loads newer messages as you scroll down and becomes the live room again at the bottom.
- iOS: room and direct-message invites now appear in Rooms, first in their section, and in Notifications, where you can accept or decline them. One invite whose details can't be read no longer hides the others, on desktop and iOS; desktop shows it as "Sender unknown".
- Desktop: actions that fail now say so where you acted, keep what you typed, and never report success they didn't achieve. This covers moving rooms between spaces, adding existing rooms, blocking and unblocking users, bulk invite actions (which now continue past a failure and list what didn't work), notification settings, space reordering, marking rooms read or unread, room notes, Later items, and cancelling verification. The identity-change banner says when it couldn't check a room instead of showing nothing.
- Desktop: logging out clears unsent drafts and per-account sidebar layout. The login and registration fields work with password managers, and a session that signs in but can't open offers Retry instead of an endless spinner.
- Sign-in: iOS finds your homeserver through `.well-known/matrix/client`, so typing a server name such as example.org signs in at the server it delegates to (for example matrix.example.org). The sign-in screen still shows the address you typed, and a bare username uses that server name. Both apps refuse to sign in to a server without simplified sliding sync (MSC4186) and say so, instead of creating a device that never syncs. An existing session on such a server stops retrying sync every 5 seconds, and iOS shows the same message in its connection banner instead of "Connecting…". iOS explains that servers offering only single sign-on are not supported yet. A login response that names a different homeserver URL no longer fails sign-in with an identity mismatch.
- Approvals (iOS): Approve once on a notification asks you to unlock your iPhone first. To approve from the Lock Screen and Apple Watch without unlocking, turn on Settings → Notifications → Approve once without unlocking (off by default). Deny still works without unlocking. The settings text now describes what each setting actually does.
- Approvals: urgent approval alerts are harder to abuse. Once you list your agents in Agent Notifications, only those accounts can raise them; a prompt from anyone else arrives as an ordinary message. Without a list, approval alerts follow the room's notification settings, so a muted room stays silent. A room can raise at most three urgent approval alerts per minute; more arrive as ordinary messages. Desktop approval alerts name the room.
- Approvals: after you approve or deny in the timeline, the approval card shows your decision and when you made it instead of the buttons, on iOS and desktop and on every device. On iOS your own ✅ stays visible in the reactions below the card; a reaction whose count changed no longer disappears.
- iOS: the Approvals inbox refreshes every few seconds while open, so a new request appears without pulling to refresh. In Notifications, approval requests are labeled Approval instead of Mention.
- iOS: opening a room, tapping a notification or sending while Synara is coming back from the background waits for the connection to reopen instead of failing with "Messages are temporarily unavailable" or "Sign in again". A failed room-list refresh keeps your rooms and unread badges instead of showing "No Rooms".
- iOS: pulling down Control Center or Notification Center, a system alert, a permission prompt or a glance at the app switcher no longer disconnects Synara; it disconnects only when it goes to the background.
- iOS: after switching between Wi-Fi and cellular, or turning on Low Data Mode, Synara reconnects at once instead of receiving messages up to a minute late while showing "Connected". Network changes are handled one at a time and restart only the sync connection.
- iOS: restoring a session never reports another account's live session as already restored.
- Timeline: busy rooms cost less to keep open, on desktop and iOS. Read receipts moving between other people no longer re-send unchanged messages, reaction details are looked up once instead of on every update, and iOS refreshes a room by copying the rows it already has instead of rebuilding every message (about 40 times less work for a 300-message window), and only when that room's own timeline changed. iOS closes a room's timeline when you leave it, and stops updating one nobody has read for 10 minutes.
- Desktop: a timeline refresh that lands while new messages are arriving no longer shows a message twice or puts an edit or deletion on the wrong message, and the same holds right after a room's permissions change.
- iOS threads: a reply you send in a thread shows once instead of twice, and goes through the same send queue as room messages, with the same sending state, Retry and Discard. Threads open at their newest reply and follow your own replies, show messages the way the room does, and offer the same message actions as the room (Reply, Edit, React, Redact). A reply in a thread stays in that thread.
- iOS: coming back to a room (from a full-screen thread, another tab or Settings) keeps your place instead of reloading the room. The "Unread messages" divider stays where it was until you leave the room, even after the room is marked read, and never sits above a message you sent. A room that failed to load tries again by itself when the connection is back or when the room appears in your room list, and a room opened while Synara is reconnecting says it is waiting to reconnect instead of "temporarily unavailable".
- iOS timeline: messages from different days are separated by day headers (Today, Yesterday, the weekday, or the date). Joins, leaves and room changes such as a new name or topic show as small centered lines instead of chat bubbles from the person who made them. A message Synara can't display says so instead of naming its event type, and the approval card no longer shows developer wording.
- iOS: agent rooms are dark only inside the conversation; the rest of the app, the status bar and the tab bar keep following the system appearance.
- iOS: a notification that carries only a message id (no room) opens the right room at that message, or its thread, once the message has synced, instead of the Notifications tab.
- Timeline: scrolling to the bottom of a thread no longer shows a loading error, and a message opened from further back says when it has reached the newest messages, from the server's answer rather than by guessing (iOS stops asking sooner). Jump to latest that fails to load keeps the room you were reading instead of losing it. After following a room back to its latest messages, the unread marker no longer points at where you opened it. In encrypted rooms with many undecryptable messages, rooms, reactions and Mark as Read no longer start failing after a long session.
- Desktop shortcuts: the global shortcuts now default to Ctrl+Alt+Shift+M / L / N (Cmd+Option+Shift on macOS), so Synara no longer takes Ctrl+Shift+C (Copy in Linux terminals), Cmd+Shift+N (New Folder, private windows) or Cmd/Ctrl+Shift+L from other apps. Settings that still had the old defaults move to the new ones. Clear a shortcut's field to turn it off; the macOS help no longer points at Input Monitoring.
- Desktop: photos and videos from iPhones (HEIC and QuickTime) and voice messages whose type carries parameters (`audio/ogg; codecs=opus`) or a common alias (`audio/x-m4a`, `audio/x-wav`, AAC) now load instead of showing as broken. Audio and video can be seeked: the media protocol answers byte-range requests.
- Linux: on desktops without a tray (stock GNOME), closing the window quits Synara instead of hiding it where it can't be reached, Desktop Integration says the tray is unavailable, and Ctrl+Q quits on every screen.
- Desktop: Cmd/Ctrl + = / − / 0 zoom in, zoom out and reset the page zoom, Cmd/Ctrl + , opens Settings and Alt+↑ / Alt+↓ go to the previous or next room. On macOS the View menu lists the zoom items and the Synara menu has Settings.
- Registration: servers that ask for a CAPTCHA (such as matrix.org) work again. Synara opens the server's CAPTCHA page in your browser and continues when you come back; Google's widget is no longer embedded in the app.
- Desktop security: the content security policy no longer lets the app load images or media from arbitrary websites, open WebSockets or reach other services on this computer; loopback addresses are allowed only for discovering a homeserver running locally. GIF search previews still load from Tenor and Giphy.
- Desktop: downloads go to your Downloads folder as your desktop names it (for example `~/Téléchargements`), not a new English `~/Downloads`.
- Desktop: a file dropped on the thread pane attaches to the thread's composer and one dropped on the room attaches to the room's, once, and only that composer shows the drop overlay. A dropped file over the upload limit says so at once instead of being read into memory first. Attachments and dropped files move between the app and its core as raw bytes, which is much faster and lighter for large files.
- Desktop: a message that can't be opened (for example from a reply preview) reports why instead of "The native Matrix timeline request is invalid", and creating a room while the server is rate-limiting or refusing says so instead of a generic failure.
- Encryption: signing in to an account that has no cross-signing identity yet now creates one on that device, on desktop and iOS, so the device is cross-signed as Element's clients will soon require. Synara uses the password you just signed in with when the server asks for it, and never replaces an identity another device already published.
- iOS: Settings → Security can set up recovery on an account's first device. Set Up Recovery creates the cross-signing identity (asking for your account password when the server wants it), then turns on secret storage and key backup with a recovery passphrase and shows the recovery key once, with a Copy button; the copy stays on this iPhone and expires after two minutes. Security now shows Cross-Signing, and both apps refuse to enrol again over a partial or existing setup. A cancelled or refused password step can be finished later from the same screen.
- iOS: after restoring an iPhone backup to a new device, signing in no longer fails with "The username or password is incorrect". Synara says it can't open this account's saved data and offers Reset Local Data, which removes only that account's local data and signs in again.
- Verification: closing a session no longer leaves its verification listeners behind, so a re-opened session no longer handles each verification event twice.
- iOS: the connection banner no longer offers Sign Out during a connection drop, only Retry; sign-out stays in Settings. Where signing out is the only fix (a session that can't be restored, a server without sliding sync), the banner's Sign Out asks first with the same confirmation as Settings → Log Out, including the warning when this is your last signed-in device. The account menu's Log Out shows that warning too.
- iOS sign-in: a failed sign-in says why. Wrong credentials, no connection, a homeserver outage, too many attempts, a deactivated account, an unsupported sign-in step and saved data in use each have their own message instead of "The username or password is incorrect". Return in the username field moves to the password, Return in the password signs in, Log In stays above the keyboard, and the screen says "Sign In" instead of "Welcome Back". Return on the server screen continues too.
- iOS Settings: Agent Notifications save as you change them, like the other settings, instead of being lost when you leave without tapping Save. Notification push-rule toggles and pickers change at once instead of snapping back, and go back with a message when the server refuses. Register Push shows its progress.
- iOS accessibility: VoiceOver reads each message as one item with the sender's name instead of their Matrix ID, its reactions ("thumbs up 3, you reacted") and reply count, and offers Reply, React and the other message actions in the actions rotor. The "Unread messages" divider and day headers are headings. Status text (the connection banner, errors, warnings, Retry, reply and thread links) meets WCAG AA contrast in light mode; the icons keep their colours. The banner's buttons, theme colour presets, thread links, the conversation header's buttons and Edit on an unsent message have 44-point touch areas.
- iOS: at the largest text sizes, room names and previews wrap instead of truncating, room rows put their time and badges on a separate line, filter chips grow with the text, the "Unread messages" divider and day headers wrap, and Jump to Last Read becomes a round button so it no longer covers messages.
- iOS memory: the notification extension opens its databases with two connections each and a small page cache, and the app uses the SDK's low-memory database settings, so a busy notification is less likely to hit the extension's memory limit. The app keeps at most 24 MB of decrypted images in memory (desktop 64 MB), drops them when it goes to the background or gets a memory warning, and reloads them from the encrypted media store.
- The homeserver's device list names the app and its version: `Synara-iOS/2.3.0`, `Synara-iOS-NSE/2.3.0` for notification previews and `Synara-Desktop/2.3.0`. iOS used to send `Synara-Desktop/0.1.0` and desktop its core library's version.
- iOS: Keychain reads and writes, store setup and local-data wipes no longer run on the threads that drive sync and the UI, including the token save after a refresh, which used to block one of them.
- Desktop: after "Reset local data" for an account whose store key was lost, signing in works again instead of asking for the same reset every time. An existing key is kept, so the archived data stays readable with it.
- iOS: Synara's core tells the app whether a failure is worth retrying, needs the user, or is final. A message sent during a brief network failure stays queued and goes out when the connection is back instead of showing as failed.
- iOS: fixed data races in the connection state (read by the UI while background work updated it), the app delegate's notification handling and the outgoing message queue, which also no longer blocks a background thread on the main thread.
- Signing out of one account, or closing the session mirror, no longer clears another account's cached images.
- Dependencies: update rustls to 0.23.46, rustls-webpki to 0.103.16 and webpki-root-certs to 1.0.10 for RUSTSEC-2026-0346 through RUSTSEC-2026-0349, RUSTSEC-2026-0382 and RUSTSEC-2026-0383. The desktop updater is built without its Windows-only zip extraction, which removes zip 4.6.1 (RUSTSEC-2026-0367 through RUSTSEC-2026-0369).
- Timeline: a reply to an older message shows the message it answers instead of "Jump to original", on desktop and iOS; Synara fetches the original once (a few at a time per room).
- Timeline: after approving from a notification or reacting to an older message, opening that message from a link or notification shows the messages around it instead of the message alone. Reacting to or reading back a message that is already loaded no longer asks the server for its context at all, and a link's message window is released when you leave it.
- Pinned messages: images in the pinned-messages panel load, and refreshing the panel no longer asks the server for each pinned message's reactions.
- Opening a room you just joined on another device, or one a notification names before it has synced, waits up to 10 seconds for it to arrive instead of failing at once as "not available"; if it still hasn't arrived, the error says to try again.
- Desktop: a message opened from further back becomes the live room once you have scrolled down to its newest message, as on iOS, instead of keeping Jump to latest on screen. Jump to latest in a room that is already live no longer reloads it, loading older messages and marking a room read no longer send the whole timeline back to the window, and the background safety check sends only a revision number while nothing changed.
- iOS: after Synara has been in the background, rooms it had cached but not shown are rebuilt on their next open, a room left open is not dropped because of updates that arrived while it was suspended, and messages keep their Redact and Pin actions while the app is suspending. Many updates in one room can no longer push out another room's pending refresh.
- Threads list: unread counts are read for the 32 newest threads only, and only the 4 most recently listed rooms keep a thread list open, so large thread lists no longer build a cache for every thread.

## [2.2.6] - 2026-10-12

- Approvals: Approve once and Deny on agent approval notifications work from the iPhone lock screen and from Apple Watch. They run in the background without unlocking or opening Synara; Synara opens its stores for one bounded decision and closes them before suspension, and shows "Approval not sent" if the decision could not be sent. Approve always remains in-app only.
- macOS: the first approval after launch no longer arrives without Approve and Deny buttons; Synara waits for the notification category to register before posting.
- Desktop: approval alerts are no longer withdrawn when the agent room is selected and the window gains focus.
- Linux: approval alerts say to open Synara when the notification server cannot show action buttons.
- Dependencies: update quinn-proto to 0.11.19 for RUSTSEC-2026-0338 through RUSTSEC-2026-0342.

## [2.2.5] - 2026-10-11

- iOS: threads work. Opening a thread loads its replies from the thread itself instead of showing only the first message, earlier replies load on request, and sent replies stay visible. Messages have Reply in Thread. Settings → Appearance → Thread Display matches desktop: Inline (the default) expands the latest replies beneath the first message, Sheet opens the thread over the room, and Full Screen opens it on its own screen. Opening a thread no longer resets the room's timeline.

## [2.2.4] - 2026-10-09

- Sign-in: the Synara mark is centered over the name, the "y" in Synara is no longer clipped, and the background grid no longer moves.

## [2.2.3] - 2026-10-09

- Sign-in: redesigned login, registration and password reset with an animated Synara mark, a brand panel and a glass card that follow your light or dark system theme and stack on narrow windows. Changing the homeserver no longer makes the username and password fields blink or clears what you typed: the form stays in place, a status line under the server field shows Connecting, Connected or a short error with Retry, and Sign in stays disabled until the new server is ready.
- Approvals: agent approval notifications on macOS, Linux and iOS show what is being approved, for example "forge: find -delete" with the requested command below it, alongside Approve once and Deny. Secret-like values are redacted. Turn off Show Approval Details in notification settings to show only the room or agent name. This setting is separate from message previews.

## [2.2.2] - 2026-10-09

- Settings: search finds individual settings, not just page names. Results show the setting and its description grouped by page; choosing one opens the page and scrolls to that row. Room and Space settings search their own rows too.
- Threads: Inline is now the default thread display. A choice made in Settings → Appearance is kept; until you choose, the default applies.

## [2.2.1] - 2026-10-08

- Linux: the title strip with Minimize, Maximize and Close renders and drags again, and the three controls share one size.
- iOS: going back to the room list after opening a room from a notification shows the rooms instead of loading placeholders forever.
- Timeline: a normal, always-visible scrollbar replaces the 7-day date rail, which covered the scrollbar and placed its dots by time rather than scroll position; hovering a message shows a steady tint with no border, lift, shadow or fade.
- Threads: Settings → Appearance → Thread Display opens threads in full view (as before), in a resizable side panel beside the live room, or inline beneath their first message.
- Settings: App, Room and Space settings share one redesigned layout: a larger dialog, grouped navigation with settings search, a centered column with one card per section, aligned controls and a Danger Zone for room upgrades.
- Menus: room and space context menus use one flat item style, so Invite matches the other items.
- Fix the error screen when opening the room Call menu while calls are unavailable, and the crash when opening a space.

## [2.2.0] - 2026-10-08

- Sessions: desktop and iOS share one Core session lifecycle; a rejected session retires locally without contacting the homeserver, logout is bounded and race-free, waits briefly for the key backup and warns on the last device, and a closed command gate shows as Connection Lost with static diagnostic ids in the log.
- Mark as Read: targets the newest event including thread replies, always writes the fully-read marker and private receipt, and reports failures.
- Messages: unsent messages show sending or failed with Discard and Retry; still-queued sends stay visibly queued and recoverable failures resend once sync recovers; reactions work in thread and permalink views and redactions go through the send queue.
- Sync: shows Reconnecting until a sync response arrives, restarts immediately after an expired sliding-sync session, re-applies open-room subscriptions, recovers a stopped sync service, and no longer restarts a healthy sync when the window is shown again.
- Encryption: authenticity shields on messages and identity-change warnings above the composer on desktop and iOS; QR verification asks for confirmation; room-key forwarding is off and history comes from the encrypted key backup, which now downloads on decryption failure; backup setup always shows the recovery key; late-arriving keys still produce notifications.
- Linux: closing the window hides Synara to the tray; the borderless window drags from the title strip on Wayland and stays undecorated across relaunch.
- Room list and badges: Core owns ordering, favorites, unread attention and badge totals for desktop and iOS (the desktop badge no longer double-counts rooms inside spaces), pushes room-list updates as events instead of polling, and evaluates room permissions with the room version's rules.
- Composer and rendering: desktop markdown renders through Core like iOS; Core sanitizes incoming message HTML before either app renders it.
- Desktop: the renderer runs on typed native modules instead of a js-sdk-shaped client; space order and pins, recent emoji and Developer Tools account data persist again, mutual rooms, local addresses and alias checks load natively, room upgrade opens the replacement room, `/delete` uses bounded bulk redaction, and `/ignore`, `/unignore` and jump-to-date work again.
- Performance: media is cached in memory and the encrypted store with thumbnails for avatars and token-refresh-safe downloads; polling slows while the window is hidden; unchanged timeline snapshots are skipped; idle timelines are evicted; startup probes no longer block the first paint; quit stops sync within 2 seconds.
- Internals: every command is a typed Core method called directly by desktop and iOS, the UniFFI boundary is proc-macro only with a pinned Swift API surface, closed status fields reach Swift as enums, and the renderer's wire types are generated from Rust.
- CI and release: a fast pull-request gate with parallel Rust test shards, a nightly heavy suite, warm release caches, release reuse of the proven CI gate and notarization retries.

## [2.1.46] - 2026-10-06

- Sessions: stop rejected refresh-token recovery loops, present expired-session guidance, and keep homeserver capability checks anonymous.
- Persistence: track failed credential saves, retry local writes under the active session lease, and retain bounded diagnostics while preserving encrypted history when retiring rejected credentials.
- iOS: distinguish device verification from decryption failures, connect Retry Decryption to the Core-owned live timeline, and avoid unmeasured session-wide decryption counts.
- iOS: update the Support address to support@whylandcreative.com, reduce space above Favorites, and join the composer background to the keyboard.
- Dependencies: integrate the reviewed renderer updates and patch Seroval and source-map-js advisories.

## [2.1.45] - 2026-10-05

- Desktop: let restored sessions start syncing without a successful homeserver metadata probe; improve native sync startup and connection Retry progress and failure handling.
- Dependencies: integrate the Rust and JavaScript dependency updates, including ESLint 10 and Prettier 3, and retire the frontend asset-copy dependency.
- Builds: adopt pinned Kache 1.0 compiler caching for local and CI Rust builds, narrow compilation inputs, preserve unchanged Apple bindings/frameworks and reuse bounded native Xcode compilation caches.
- CI: designate trusted cache writers and compatible cache families, add unsigned release-cache seeds and an isolated benchmark, and verify the Kache daemon lifecycle before compilation.

## [2.1.44] - 2026-10-04

- Notifications: add account-synced agent preferences for Tool activity, Commentary, and final/other responses while preserving verified approval prompts; expose controls on desktop and iOS.
- Apple: strengthen authenticated preview resolution and safe fallback presentation, add privacy-safe diagnostics Copy/Share, and use Time Sensitive delivery for eligible approvals with refreshed signing profiles. Critical alerts and complete background filtering remain conditional on Apple's restricted entitlements.
- Desktop: make Direct Messages unread badges consistent with native room classification, room lists, Mark as Read, and navigation; remeasure live edited Hermes Markdown to correct stale timeline row offsets.
- Release: validate and embed the macOS Developer ID notification profile, verify packaged signatures and capabilities, and extend Chromium/WebKit, Swift, Core, and signing regressions.

## [2.1.43] - 2026-10-02

- Matrix: consolidate shared session, encryption recovery, notifications, and timeline behavior in the Rust core used by desktop and iOS; strengthen cancellation and account-generation ownership.
- Security: keep recovery keys and passphrases out of generic command payloads and diagnostics, and make session wipe and restoration authoritative in the native store.
- Desktop: retire legacy Matrix JavaScript, IndexedDB deletion, unused call/PWA scaffolding, and obsolete runtime polyfills while retaining the React interface.
- Dependencies: consolidate the four Rust packages into one workspace and lockfile, update supported Rust and frontend dependencies, and record the disposition of all four dependency-update PRs.
- iOS: harden notification approval, deduplication, receipt handling, and extension isolation; preserve composer text and timeline position during updates.
- Validation: expand SDK-backed recovery/session fixtures, cross-device Synapse coverage, async bridge checks, browser runtime checks, and Apple archive validation.

## [2.1.42] - 2026-09-26

- Prepare the public project README with desktop, iPhone, and iPad interface images captured from disposable sample accounts, plus contribution and security guidance.
- iOS: bring composer formatting closer to desktop, preserving every line of pasted quotes and exposing Markdown controls in the native input.
- iOS: keep the compact composer immediately above the home indicator and dismiss the Connected recovery banner after 12 seconds even with repeated sync updates.
- Desktop: load the packaged React interface inside Tauri and tighten Matrix media, local file, and secret-storage handling.

## [2.1.41] - 2026-09-23

- iOS: keep typed and pasted composer text legible in dark appearance, and return to the live tail after sending from unread history. Keep Later navigation reliable on iPhone and in the iPad split canvas.
- iOS: use a compact stacked conversation canvas on iPhone and in narrow iPad windows, and a regular-width list-plus-conversation split on iPad. Resizing keeps the same room selected; the split canvas keeps the tab bar visible and drops the back-to-list chevron because the room list stays visible.
- Linux: show a red unread dot in the small panel icon, and include message spacing in each measured timeline row to prevent adjacent messages from overlapping. Numeric dock badges still depend on the desktop's launcher support.
- Widgets: include a self-hostable sample agent priority and status widget with a token-protected update endpoint.
- Notifications: verify the iOS notification service extension's production feature isolation and archive exports.
- Matrix: preserve restricted space hierarchy eligibility rooms and explain invite or membership requirements in the desktop space browser.
- Profile settings: show clear retry guidance when the homeserver rate-limits display-name or avatar changes on desktop and iOS.
- Integration: update the disposable Synapse baseline to 1.161.0 and add a version-12 smoke script for a future disposable 1.162 server.

## [2.1.40] - 2026-09-18

- Center date-rail ticks on the 2px spine and keep live bottom on the latest
  mark.
- Keep grouped messages still when the hover timestamp appears. The time fades
  in over the right gutter instead of translating the row.
- Linux: closing the window keeps the dash running indicator and restores the
  existing session instead of opening a second copy. The notification-area
  icon paints a Slack-style unread count, and Ubuntu Dock / Dash to Dock / KDE
  receive the Unity launcher badge.
- macOS: notification pings play through NSSound so they no longer appear as
  Now Playing media on the menu bar and Touch Bar.
- Pin Matrix Rust SDK 0.19.1 (`matrix-sdk`, `matrix-sdk-ui`,
  `matrix-sdk-crypto`, `matrix-sdk-sqlite`). The patch only ships the rustdoc
  Mermaid script that docs.rs needs; client behavior is unchanged.

## [2.1.39] - 2026-09-17

- Render markdown attachments with lists, GFM tables, task prefixes, strikethrough,
  and a Copy control. The native date rail shows a 7-day calendar of bubbles,
  hover date+time chips that sit above the messages, and older-tick jumps through
  `timestamp_to_event`.
- Keep historical loading chrome at the top of the timeline. Wheel past the
  newest message no longer starts forward pagination or strobes
  “Loading newer messages”. First paint measures history edges without waiting
  for a scroll event.
- Keep reaction-picker search results when pack lists are replaced, and hide the
  emoji catalog while a query is active. Inbox Notification Messages reload
  without wiping groups on joined-room identity ticks; room-list polls reuse
  the previous snapshot when ids and unreads are unchanged.
- Put Widgets under Settings → General on this device only. The room header
  Search works in encrypted rooms. Call chrome reports MatrixRTC status and
  does not pretend Start/Join is available.
- Browse in-room Media and Files over the last 7 days without a search keyword,
  walking the event cache and `/messages` instead of homeserver `/search`.
- Keep desktop dock/tray and iOS app-icon badges on the unread summary. Linux
  shows the count in the tray title when Unity dock badges are a no-op. iOS no
  longer zeros the icon on foreground or notification tap. The iOS Rooms tab
  badge omits invited rooms the same way the icon does; invites stay on Inbox.
- Quiet settings, room, and space left nav. Invite matches other menu rows
  instead of reading as selected. Composer plus and GIF/poll menus dismiss on
  outside click. Native Appearance no longer shows a Message Layout card or
  other-client names.
- Stop exporting `MACOSX_DEPLOYMENT_TARGET` from the SynaraCore generator so
  Xcode 27 host proc-macros can dlopen.

## [2.1.38] - 2026-09-17

- Adopt Matrix Rust SDK 0.19.0 (`matrix-sdk`, `matrix-sdk-ui`,
  `matrix-sdk-crypto`, `matrix-sdk-sqlite`) and Ruma 0.17. Pin the desktop
  toolchain to Rust 1.96 (upstream MSRV). Enable `rustls-aws-lc-rs` because
  0.19.0 no longer installs a rustls provider when default features are off.
  Map room-list subscriptions onto `set_room_subscriptions`, and write
  presence through `Client::set_presence` so sliding sync keeps the chosen
  state. Apply Dependabot rust-updates in `src-tauri`: tauri 2.11.5,
  getrandom 0.4.3, reqwest 0.13.5.
- Recover remote reaction annotation ids from the room event cache and a lazy
  `/relations` fetch so the native viewer can redact other senders. Self
  unreact still uses `Timeline::toggle_reaction` and does not wait on a missing
  id. After a recoverable RoomSendQueue failure, re-enable the queue so later
  sends are not stuck behind a silent disable. Pin panel, last-message
  pagination, and event-cache subscribe use the 0.19 cache APIs.
- Jump the native room date rail across the whole room with
  `timestamp_to_event` / `get_event_by_timestamp` Forward. Skip the center
  date chip while the rail is shown. Generic file chips download through
  `matrix_media_download`; markdown attachments open an in-client preview
  with Download still available.
- Open native thread timelines from the chip and Reply in thread. Live
  timelines use `TimelineFocus::Live` with `hide_threaded_events`. A room
  Threads panel lists threads; mark-read on a thread stream sends a threaded
  private receipt and overlays unread counts without clearing the room unread
  flag from an empty thread.
- Fill joined DM avatars from the peer MXC, subscribe to own-profile updates,
  show honest MSC1763 retention copy, and apply a global MediaRetentionPolicy.
  Link unfurls use `get_media_preview` for a single safe http(s) URL and skip
  encrypted or unknown rooms.
- Discover MatrixRTC transports after login and show live-call chrome without
  Join/Leave or widgets. MSC4426 user status and in-call fields are
  display-only; writes fail closed and `set_call` / automatic call status stay
  unused.
- Attach an MSC3814 dehydrated-device backup Olm catcher after session
  install; stop it on logout without deleting backup rows.
- Offer show-QR device verification with SAS fallback on hosts that can render
  the QR SVG. iOS stays SAS-only. QR login / MSC4388 is not in this release.
- Host experimental widgets in an isolated default-off webview with a
  deny-by-default capability filter. Compile-in of `experimental-widgets` is
  not user enablement.
- Replace native `/search` with the 0.19 EncryptedDirectory local index on
  desktop (`search-index` feature). Off disables product search with no
  Client-Server fallback. NSE and iOS keep typed `/search` and must not pull
  Tantivy.
- Enable experimental MSC4362 encrypted state events. The account setting
  gates create/opt-in only; already flagged rooms still decrypt. Call rooms
  never opt in.
- Offer experimental X.509 identity verification beside SAS, default off.
  CA-trusted peers get a distinct `verified_by_certificate` chip.
- Enable automatic room-key forwarding on desktop and iOS full-app. NSE stays
  off.

## [2.1.37] - 2026-09-15

- Persist decided agent approvals in `in.synara.agent_approval_history` account
  data so the Approvals Recent tab survives restarts and syncs across devices.
  Recent prefers an inbox `decision` over account data; a decided inbox row
  without a named decision does not inherit a homeserver-injected label.
  History summaries redact path-like args and secret-like assignments. History
  writes fetch-confirm and retry because Matrix global account data has no
  `If-Match`. AlreadyDecided taps persist history only when an existing own
  terminal reaction matches the requested action.
- Remove the redundant empty "Full approval prompt" details block from approval
  cards; the Command block and the no-command fallback remain.
- Expose decided agent-approval history to iOS through UniFFI
  `agent_approval_history_snapshot` and show a Recent list that unions Core
  inbox decided/expired items with synced account data using the same
  inbox-proof conflict rules as desktop. Remove the redundant iOS "Full
  approval prompt" block; the Command block and no-command fallback remain.
- Dismiss Linux OS notifications when a room is focused or an agent-approval
  decision is submitted (`desktop_dismiss_notifications`). macOS remains a no-op
  for this command.
- Make native room-timeline scrolling smoother: cache measured row heights,
  reserve media space, coalesce view deltas, and stick to the live tail in the
  same layout pass. Follow-live releases on a focus/`scrollIntoView` move away
  from the tail, prepend anchoring is never overwritten by an in-flight
  programmatic scroll, a parked history row is held steady when rows above it
  re-measure or when a date separator or reaction lands on the parked row
  itself, a scripted move off the live tail is not yanked back, same-frame
  deltas apply in revision order (keeping a successful prefix on a true gap),
  and the measured-size cache is keyed by row content so edits do not reuse
  stale heights. Home drops follow-live so a keyboard move into history is
  not yanked back toward the live tail.
- Bump rustls to 0.23.45 in the desktop and workspace lockfiles
  (RUSTSEC-2026-0285).
- Promote the composer action recipe to a shared `quietActionButton` export in
  `Depth.css.ts` (`RoomComposer.css.ts` re-exports it as `ComposerAction`, no
  visual change) and restyle the message formatting toolbar and message-editor
  Aa/emoji buttons to match the composer exactly: transparent at rest,
  tint + edge light on hover, stronger tint when pressed.
- Restyle Explore Community controls to the quiet style: transparent filter,
  protocol, and page-limit chips (selection reads as a quiet raised/pressed
  state, no green fill), quiet Add Server dialog buttons, floating menus, and
  flat info/error cards with a Critical border instead of a saturated red block.
- Fix the Personal Notes tab strip being covered by the textarea: folds `Box`
  resets `min-height: 0`, so the composer form and tab strip shrank inside the
  height-constrained panel. Set `flexShrink: 0` on the composer card, kind
  switch, and textarea so they keep their intrinsic height; only the notes
  list scrolls. Remove the gradient fold from resting notes cards and
  quiet the Note/ToDo segmented control and Add action.
- Sweep desktop Settings controls to the quiet style via a shared
  `SettingsQuietControl` helper: transparent rests, `aria-pressed` selection
  states, Soft fill only for each page's primary action, Critical color kept
  for danger actions at a quiet rest.
- Add a "Support this project" button (Sponsors page) to the Welcome page and
  Settings › About, with `.github/FUNDING.yml` for GitHub's Sponsor button.
- Restore Explore Community browsing of other homeservers: classified
  federation/network/server errors replace the generic "unavailable"
  message, unknown public-room types no longer fail the whole page, and
  keyword search, All/Spaces/Rooms filters, and page limit still pass
  through to the remote directory.
- Show richer Settings > Devices session details: per-tile trust chips,
  a This device marker, and expanded identity-key fingerprint / first-seen
  fields from the native device snapshot. The trust vocabulary now separates
  cross-signed (`verified`) from direct-SAS (`verified_locally_only`)
  sessions; both desktop and iOS render either as Verified. Dehydrated
  sessions read as Backup device rather than Not encrypted. iOS session rows
  now show the same identity-key / first-seen / cross-signed details (still
  without last-seen IP). Oversized homeserver display names and last-seen IPs
  are dropped in Core before they reach the snapshot wire.

## [2.1.36] - 2026-09-13

- Add an Approvals center (rail and `/approvals/` page) backed by Core
  `matrix_agent_approvals_list`. Decisions stay on
  `matrix_agent_approval_decide`.
- Replace the JavaScript inbox-notification stub with native
  `matrix_inbox_notifications` on desktop and iOS.
- Idle room-list approval badges use the latest event only, without farming a
  timeline per room. Opening Approvals runs bounded discovery (32 observers, 30s
  lease, spaces skipped). Rail `!` alarms only when a room is incomplete or
  errored, and leaving Approvals drops leftover discovery gaps.
- Opening a room waits briefly for inbox pagination, then fail-opens so a stuck
  inbox page cannot fail the user's room. Encrypted last messages appear on the
  idle approval list only after a local decrypt succeeds.
- Polish the desktop room list and composer: virtualizer scroll-margin, avatar
  object-URL cache, and composer/menu CSS.
- Keep a missing room as NotFound for both timeline-open diagnostics.

## [2.1.35] - 2026-09-11

- Show Element-like room member options on desktop and iOS using native
  membership snapshots instead of `room.getMember()`. Kick, ban, unban,
  invite, knock accept/deny, and power-level writes stay hidden until the native
  member list is ready, and a failed snapshot shows an error instead of offering
  moderation.
- Add timeline Copy All (sanitized HTML), partial text selection on iOS, code
  block copy, and desktop Copy Message. The composer pastes HTML as attributed
  text and projects markdown for send, so markup characters are not shown in
  the compose box.
- Restart Matrix sync after Linux sleep via `SyncIntent::Resume` when the SDK
  still reports Running on a dead long-poll. A short hide no longer leaves a
  stale `hiddenAtMs` that could recover on a later focus.
- Fix unread badges and agent-approval alerts: subscribe every joined room for
  client-side unread math, pulse the iOS room list after decrypt/receipts,
  retry encrypted observations so approvals can fire as Time Sensitive alerts
  (now on by default), and bump pending-approval unread only while SDK counts
  are still non-zero.
- Count desktop tray approvals from Core's raw last-message classifier
  instead of the collapsed preview, and keep Cancel Invite on the invite alert.
- Let native timeline message bodies use the available row width instead of a
  672px cap.
- Compare iOS composer bold wrapping to the composer base font so Accessibility
  Bold Text does not wrap every typed run as `**text**`.

## [2.1.34] - 2026-09-10

- Stop Room Settings > Developer Tools from crashing on native rooms. The page
  assumed a js-sdk `currentState.events` map that native room projections do
  not provide, so opening the panel threw `undefined is not an object
(evaluating 'i.events.forEach')` before Room ID could be copied. Room ID is
  now always visible on that page. Settings panels and routes also render a
  closeable error screen instead of React Router's default "Unexpected
  Application Error" page.

- Make iOS device verification sheets fit their content, with a compact emoji
  comparison and consistent full-width buttons throughout the flow. Large text
  layouts remain scrollable.
- Acknowledge a completed iOS verification flow once so buffered completion
  updates cannot reopen it after Done or swipe dismissal. Report dismissal
  failures for retry and keep newer verification requests separate.
- Show "Device verified" only when the SDK confirms this device's trust;
  finishing the code comparison alone shows "Verification complete."

## [2.1.33] - 2026-09-10

- Repair verification after signing out and back in with a retained encryption
  store. Publish the device's original signed public keys when missing on the
  homeserver, verify the readback, and refresh the account identity before
  requesting verification from another session. Failed or conflicting key
  checks stop before a verification request is sent.
- Refresh device trust, recovery, and backup status when Matrix SDK secret
  sharing completes, so desktop Settings reflects verification completion
  without reopening the page or restarting. The native repair is shared with iOS.

## [2.1.32] - 2026-09-09

- Make desktop "Jump to Last Read" work. Core now resolves a last-read marker
  that is not itself a renderable row (reaction, edit, hidden event) to the
  nearest rendered predecessor when opening a focused timeline, and the
  renderer adopts that anchor instead of failing with "The last-read message
  is not available in this context". The control moves to the bottom-right
  cluster beside Jump to latest as a matching pill, and is shown only while
  Core reported an unread frontier the presenter has not yet placed; it is
  cleared on placement, on an explicit Jump to latest, or on room change.
- Bind the desktop timeline's scroll and input listeners once per mounted
  viewport instead of re-subscribing on every render. The per-render swap
  raced the virtualizer's synchronous re-render at the start of a gesture and
  dropped the first scroll event, so a single wheel step away from the live
  tail was snapped back by the next snapshot. A scroll that ends at the bottom
  (the virtualizer re-measuring rows above the viewport) no longer releases
  follow-live for a non-live position; only leaving the bottom does. The e2e
  harness now applies the folds theme so overlay geometry matches the shipped
  app.
- Load the desktop Settings > Devices snapshot whenever a session is present.
  The query was gated on a session-generation marker the desktop session store
  never populates, so verification stayed spinning, Retry was a no-op,
  Encryption Backup read Disconnected, and the Current device list was empty.
  Load failures now render a retryable error instead of a false "could not
  check eligible verified sessions" prompt.
- Restyle desktop Settings: remove the gradient fold and inner edge from every
  settings card so resting surfaces match the rest of the app, move theme,
  color, text, zoom, and message layout controls to a dedicated Appearance
  page, add a Storage group in General for the native session store and
  Clear Cache, drop the duplicate maintenance actions from About, and phrase
  media loading positively.
- Inject the live app environment into iOS sheets. The Account sheet resolved
  the signed-out default environment, so it read "Not signed in" and its
  Settings and Log Out actions targeted a router nobody observed.
- Move the iOS "Jump to Last Read" control to the bottom-right cluster above
  Jump to Latest as a pill, capture the pending marker once at open (only when
  the room had unread and the marker was outside the opening window), and let
  that marker alone own visibility.
- Reset the iOS signed-in startup gate on sign-out. Re-login reuses the crypto
  device, so the same `user|device` identity was still considered prepared,
  `matrix.start` was skipped, and the room list stayed empty until the app was
  force-quit.

## [2.1.30] - 2026-09-08

- Decide desktop message notifications from the SDK-evaluated push actions of
  the exact observed event inside Core. Room mode, account defaults, mentions,
  keywords, room-mention power levels, the suppress-edits override, and rule
  ordering now have one owner; the renderer submits only room and event
  identity with privacy-filtered strings and can no longer supply a mode,
  highlight, sender, or encryption verdict.
- Report the desktop OS delivery result back to Core. The renderer waits for
  the notification call and acknowledges with `delivered` or `failed` instead
  of swallowing errors; Core counts receipts per session and releases a failed
  candidate without retrying it. The notification sound now follows the
  account's push rules (one-to-one rooms, mentions, keywords, and rules with a
  sound tweak) and stays silent when the OS refuses the notification. The
  desktop `matrix_notification_pending_snapshot` command now returns the
  delivery ledger alongside the pending candidates instead of dropping it at
  the shell boundary.
- Push desktop notification observations from Core to the renderer. Core now
  emits one `matrix-notification-observed` event per live message-like event
  the SDK sync delivers (other senders only, no edits, no replayed history),
  and the message and agent-approval notifiers subscribe to it. The renderer's
  timeline scans, `Room.timeline` listener, and `SYNCING` gate are removed;
  on the native client they never fired, so no live message reached Core's
  decision owner before this change.
- Use one modern macOS UserNotifications client for bundled-app permission,
  submission receipts, presentation, and action responses. A denied setting
  produces one failed receipt without posting or retrying; click handling is
  independent of OS acceptance. Unbundled development retains its legacy path.
- Check both IPv4 and IPv6 before selecting the packaged asset port, preventing
  a second running app from loading the first app's frontend.
- Keep late delivery acknowledgements and event-fetch results within their
  original login session. Approval prompts now use Core decision and receipt
  accounting while preserving native actions and avoiding duplicate sounds.
- Add an iOS compile gate to CI for Swift/FFI changes on feature pull requests
  that skip the simulator lane; labels and release branches keep the full lane.

## [2.1.29] - 2026-09-06

- Restore last-read on room entry, keep Jump to Last Read when the marker is
  missing, and follow new messages only at the real live tail. Sending a
  message returns to latest; later pagination must not jump the viewport.
- Pair the visible timeline tail with the receipt frontier so focused rooms
  clear unread automatically when newest messages are actually painted.
- Suppress iOS alerts for replacement edits, keep notification taps on the
  real room and event, and classify NSE vault failures separately from
  preview or verification problems.
- Restore native macOS titlebar drag, keep Linux maximize chrome in sync, and
  quiet iOS room-list plus desktop Settings depth.
- Fail closed on NSE production-feature and archive checks so a dev fixture
  cannot look like a full-Core leak.

## [2.1.28] - 2026-09-05

- Resume iOS automatic read acknowledgement when returning to a visible room.
  Track the delivered scene activity state so an older SwiftUI environment
  snapshot cannot suppress the write. Background and offscreen events remain
  unread until viewed.
- Add a live, two-account simulator probe with server read-marker, private
  receipt, notification-count, and room-list readback.

## [2.1.27] - 2026-09-05

- Fix desktop automatic read acknowledgement when Core changes placement at
  the same message revision or an unread room fits without scrolling.
- Avoid redundant iOS timeline snapshots and unnecessary anchor repositioning.
- Preserve iOS room invalidations across temporary read-marker streams.
- Allow local iOS sign-out after failed restore or remote push cleanup; revoke
  the current server session when reachable and remove persisted authentication.

## 2.1.26 - 2026-09-04

- Added integrated Linux window controls, a macOS overlay titlebar, and more
  consistent room, member, and message-search surfaces.
- Limited automatic follow-live to the actual Core live provider with an exact
  painted-tail observation; historical windows retain explicit Jump to latest.
- Removed iOS implicit historical-window replacement and unseen-tail read
  acknowledgement introduced during desktop UX integration.
- Routed desktop notification candidates through Core, bounded recent-event
  deduplication, and made rejected candidate conflicts atomic.
- Honored explicit Matrix mention metadata instead of legacy body matching.
- Restricted privileged desktop document navigation to the application origin.
- Closed CI filename-based validation bypasses and retained simulator gates for
  release branches and explicit iOS opt-ins.
- Updated Rust and JavaScript dependencies and included TestFlight export-retry
  and exact-tag release validation improvements.

## 2.1.25 - 2026-09-03

- Moved timeline reactions, poll voting, reports, encrypted-room forwarding,
  call declines, and their authoritative readback policies through the shared
  Rust ownership path across desktop and iOS.
- Prevented a committed reaction from appearing to fail while its projected
  aggregation catches up, keeping duplicate taps from accidentally reversing
  the successful action.
- Added a shared Matrix and Hermes message-format corpus with stricter
  cross-client sanitization for spoilers, inline media, tables, code, replies,
  and other semantic message relationships.
- Hardened iOS notification preview and HTTP-pusher lifecycle handling,
  including bounded logout cleanup, privacy-safe extension diagnostics, and
  time-sensitive agent-approval classification.
- Preserved actionable encrypted-forwarding errors on iOS and kept verification
  eligibility unknown when neither the homeserver nor local device store can
  provide authoritative evidence.
- Added bounded authenticated Matrix media download and decrypt paths with
  explicit ciphertext/plaintext memory limits and honest diagnostic behavior.
- Improved composer formatting controls, compact iOS room-list rhythm, and
  desktop Inbox handling for valid empty and error-shaped homeserver responses.
- Split iOS unit and UI validation into explicit arm64 simulator lanes while
  retaining full UI coverage for main, release, nightly, and opted-in PR runs.
- See [`docs/releases/v2.1.25.md`](docs/releases/v2.1.25.md) for details.

## 2.1.24 - 2026-09-01

- Improved rich-message readability across desktop and iOS with semantic
  treatments for emphasis, inline code, code blocks, tables, and spoilers.
- Added theme-aware rich-text roles for light, dark, Silver, Butter, and custom
  themes without changing the underlying Matrix message content.
- Enforced accessible authored-color presentation at 4.5:1 contrast normally
  and 7:1 when Increased Contrast is enabled.
- Matched native desktop, compatibility HTML, Prism, and iOS attributed-text
  rendering while preserving safe formatted selection and copying.
- Kept concealed spoiler descendants out of the interface until an accessible
  pointer or keyboard reveal, then resolved colors against the painted surface.
- See [`docs/releases/v2.1.24.md`](docs/releases/v2.1.24.md) for details.

## 2.1.23 - 2026-08-31

- Displayed the authenticated Matrix homeserver in the desktop Home header and
  extended quiet dimensionality to the interactive desktop navigation rail.
- Hardened Inbox response parsing so malformed server responses produce a
  controlled error instead of an `e.forEach` crash.
- Repaired automatic read-state submission around the SDK-owned latest event,
  including hidden state events, focus changes, manual unread state, and exact
  private/read-marker receipt targeting.
- Preserved safe rich-text structure when pasting into desktop composers,
  including lists, links, and emphasis, while bounding and sanitizing HTML.
- Added accessible iOS message text selection with formatted clipboard output,
  complete action icons, safe spoiler concealment, and explicit reveal control.
- Added complete Linux icon sizes and packaging contracts plus diagnostics for
  WebKitGTK acceleration policy and software-rendering overrides.
- See [`docs/releases/v2.1.23.md`](docs/releases/v2.1.23.md) for details.

## 2.1.22 - 2026-08-30

- Centered the macOS and Linux message composer controls optically within the
  input bar, including the add, formatting, emoji, and send actions.
- Removed persistent room-row separators while preserving the restrained hover
  and selected-room depth hierarchy.
- Reworked Personal Notes controls and surfaces so tabs are no longer clipped
  and the panel follows the shared quiet-dimensional design language.
- Expanded accessible quiet depth to room-header and Home navigation actions.
- Made timestamp reveal trackpad/touch-owned on desktop so ordinary mouse text
  selection cannot drag messages; touch and pen behavior remains available on
  Linux-capable hardware.
- See [`docs/releases/v2.1.22.md`](docs/releases/v2.1.22.md) for details.

## 2.1.21 - 2026-08-30

- Proved cold-restart room restoration from the production encrypted SQLite
  Matrix SDK stores while the homeserver is offline, and added bounded,
  privacy-safe timeline recovery that preserves the last readable messages.
- Corrected attachment filenames, captions, mentions, reply/thread relations,
  transaction IDs, 32 MiB limits, and partial-retry behavior across Rust,
  UniFFI, Swift, Tauri, and TypeScript.
- Made attachment retries assign composer text exactly once, including edits,
  cleared text, and text introduced after a partial attachment-only send.
- Removed unsupported outgoing sticker-send controls and APIs while preserving
  incoming stickers, reactions, custom emoji, and existing image-pack metadata.
- Kept iOS room titles and compact status readable at Accessibility XL, with a
  combined VoiceOver description and UI regression coverage.
- See [`docs/releases/v2.1.21.md`](docs/releases/v2.1.21.md) for details.

## 2.1.20 - 2026-08-28

- Rebuilt current-device verification around the Matrix SDK OwnIdentity route,
  authoritative current-device trust, tri-state eligibility, and Rust-owned SAS
  acceptance for either participant's start direction.
- Added a repeatable live proof that begins with a fresh unverified device,
  compares identical SAS values, reaches `Done`, reads the exact device as
  verified, and preserves that result after rebuilding the same crypto store.
- Fixed desktop and iOS verification presentation so peer-row trust cannot be
  mistaken for current-device cross-signing, and hardened the iOS proof against
  `Unverified`/`Verified` substring false positives.
- Kept iOS messages in one leading reading column, automatically returned
  revealed timestamps after 2.5 seconds, and restored authenticated avatar
  hydration for live and pending messages without racing room changes.
- Refined desktop dimensionality into a quieter hierarchy: flat resting message
  planes, restrained selected/hover depth, accessible high-contrast boundaries,
  and reduced-motion-safe transitions.

## 2.1.19 - 2026-08-28

- Corrected the iOS depth rollout so its hierarchy is visibly present on the
  actual room rows, standard and formatted messages, avatars, reactions,
  message actions, and composer rather than only on isolated controls.
- Added restrained light- and dark-mode surface edges and shadows, with
  boundary-first behavior for Increase Contrast and reduced shadow emphasis
  when Reduce Transparency is enabled.
- Added a discoverable 44-point message-actions control while preserving
  grouped-message timestamp reveal and native vertical room-history scrolling.
- Added simulator screenshot, typing, scroll ownership, bottom-content
  reachability, Dynamic Type, and semantic depth regression coverage.

## 2.1.18 - 2026-08-27

- Added a restrained, cross-client depth system for room rows, composers,
  message actions, approval cards, pickers, avatars, and message surfaces,
  preserving contrast, hierarchy, reduced-motion behavior, and touch clarity.
- Rebuilt iOS grouped-message timestamp reveal around a timeline-owned,
  direction-locked gesture so vertical room-history scrolling remains native
  and responsive while a deliberate leftward swipe reveals message time.
- Bound timestamp gestures to exact diffable-snapshot revisions and explicitly
  reconfigured stable identifiers when visible content changes, preventing
  stale gestures or cells from surviving live timeline updates.
- Added focused viewport policy, snapshot repaint, accessibility, and iOS UI
  regressions, including coordinate-level proof of both vertical scrolling and
  visible timestamp reveal.

## 2.1.16 - 2026-08-27

- Refreshed the existing Synara wing-and-network app icon for stronger visual
  mass and small-size legibility across iOS, macOS, Linux, and Windows.
- Added platform-correct iOS, ICNS, ICO, desktop PNG, and Linux symbolic assets,
  including Debian and Arch symbolic-icon installation.
- Added deterministic icon generation, a reviewed asset manifest, and a
  fail-closed icon-only CI path that preserves packaging/signing release proof
  without repeating unrelated hour-plus runtime suites.
- See [`docs/releases/v2.1.16.md`](docs/releases/v2.1.16.md) for details.

## 2.1.15 - 2026-08-27

- Fixed the remaining iOS suspension crash by making foreground authority a
  prerequisite for constructing the active app shell or opening Matrix stores,
  including cold notification/background launches and rapid scene transitions.
- Deferred notification approval handling until the app is active and Matrix
  has resumed, while keeping Approve and Deny actions visibly foregrounded.
- Added reusable TestFlight crash diagnostics and lifecycle regressions for
  cold-background startup, duplicate suspension callbacks, and session relogin.
- Fixed the macOS message composer so its text follows the selected Appearance
  > Message text tone just like the timeline.
- See [`docs/releases/v2.1.15.md`](docs/releases/v2.1.15.md) for details.

## 2.1.14 - 2026-08-26

- Fixed the iOS background `RUNNINGBOARD 0xdead10cc` termination by stopping
  Matrix sync, draining in-flight store work, and closing every retained SQLite
  connection before suspension; foreground activation reopens the stores before
  restarting sync through the same serialized native lifecycle route.
- Started iOS store quiescence at `applicationWillResignActive` so the complete
  persistence boundary begins before UIKit can suspend the process.
- Fixed the desktop message-text appearance setting across both timeline
  renderers and made Bright use true white in dark mode (true black in light
  mode), with distinct AAA-readable Soft and Balanced choices.
- See [`docs/releases/v2.1.14.md`](docs/releases/v2.1.14.md) for details.

## 2.1.13 - 2026-08-26

- Fixed an iOS foreground room crash by serializing and coalescing diffable
  timeline snapshots and replacing run-loop-pumping HTML entity decoding with
  deterministic decoding.
- Improved typing responsiveness in busy rooms by coalescing native timeline
  invalidations, bounding streams to newest state, suppressing unchanged
  snapshots, removing synthetic refreshes, and avoiding redundant full-text
  composer layout work.
- Added privacy-safe performance signposts plus unit and UI regressions for
  snapshot reentrancy, formatted HTML, and exact long-paragraph input during
  rapid live updates.
- See [`docs/releases/v2.1.13.md`](docs/releases/v2.1.13.md) for details.

## 2.1.12 - 2026-08-25

- Fixed iOS background suspension crashes by stopping and awaiting the retained
  native Matrix SyncService under a bounded UIKit background assertion before
  suspension, then serializing foreground restart through the same session
  owner. Rapid foreground/background transitions cannot restart sync while the
  app is backgrounded.
- Added privacy-safe iOS lifecycle signposts for native sync pause, background
  assertion expiry, suppressed stale resume, and foreground restart.
- See [`docs/releases/v2.1.12.md`](docs/releases/v2.1.12.md) for details.

## 2.1.11 - 2026-08-25

- Rich Matrix messages now use semantic, sanitized renderers across iOS and
  desktop, preserving exact code whitespace, nested and ordered lists, tables,
  details, spoilers, headings, colors, links, media fallbacks, and readable
  malformed-content fallbacks without reparsing HTML as Markdown.
- Hermes approval prompts are classified in the shared native core, surfaced as
  time-sensitive notification actions on iOS and distinctive desktop alerts,
  and resolved through the native Matrix reaction path with expiry, existing-
  decision, authentication, and cold-launch safeguards.
- Device verification is proven through the complete Matrix SAS operating path:
  both clients exchange identical emoji/decimal values, confirm trust, and read
  the peer back as Verified after relaunch.
- Opt-in iOS notification previews more reliably retain decrypted message
  content when available while preserving privacy-safe fallback text.
- Added a Pop!\_OS/Debian-family APT repository path that publishes the tagged
  `.deb` and signed flat repository metadata alongside every production
  release.
- Updated Linux update guidance to cover APT as well as pacman/paru, with
  focused repository generation and signature verification tests.
- See [`docs/releases/v2.1.11.md`](docs/releases/v2.1.11.md) for details.

## 2.1.10 - 2026-08-25

- Room lists across iOS, macOS, and Linux now use compact channel markers and
  Slack-like `# Room Name` labels instead of decorative room avatars.
- Cross-client semantic colors, spacing, and typography soften dark-mode
  contrast while preserving readable hierarchy in timelines, tables, replies,
  settings, and composers.
- iOS room notes can be reordered by dragging, and message composition avoids
  unnecessary synchronous layout work for more responsive typing.
- iOS surfaces, Dynamic Type composer sizing, notification disclosure rows,
  and final-list-item clearance are hardened across light and dark appearance.
- Desktop room-note ordering and conflict handling now match the mobile
  behavior, with richer formatted-message and code presentation.
- See [`docs/releases/v2.1.10.md`](docs/releases/v2.1.10.md) for details.

## 2.1.9 - 2026-08-24

- iOS room timelines now include Notes backed by shared Matrix account data,
  bringing synced room notes to the mobile client.
- Opt-in iOS notification previews can show encrypted message content through
  a bounded, cancellation-safe notification service extension, with safe
  fallback text when content cannot be resolved.
- The notification extension uses a purpose-built native core instead of
  linking the full application core, with arm64, linkage, and size guards in
  pull-request and release CI.
- Device-verification session restore/reset preserves durable SAS trust
  readback, and Settings retains clearance above the floating tab bar.
- See [`docs/releases/v2.1.9.md`](docs/releases/v2.1.9.md) for details.

## 2.1.8 - 2026-08-23

- Device verification now targets the exact newly signed-in session, refreshes
  the device list before selection, and retains verified trust after relaunch.
- Direct SAS trust is projected with the Matrix SDK's complete device trust
  result instead of the narrower cross-signing-only state.
- The paired iOS diagnostic proves both devices exchange the same SAS values,
  confirm, and read each other back as Verified after both apps relaunch.
- iOS Rooms and Settings use continuous opaque light-mode surfaces through the
  safe areas, removing the gray veil and mismatched top and bottom colors while
  retaining floating-tab-bar clearance.
- See [`docs/releases/v2.1.8.md`](docs/releases/v2.1.8.md) for details.

## 2.1.7 - 2026-08-23

- Device verification now completes through the real Matrix SAS operating path:
  requests reach both clients, both sides exchange matching emoji or decimal
  codes, confirmation completes, and the verified trust state refreshes.
- iOS verification stays explicitly user-driven, keeps the comparison visible
  while state changes arrive, and identifies the exact session being verified.
- iOS Settings content now clears the floating tab bar, including the final rows
  in Dark Mode, and uses more readable message typography and table treatment.
- macOS message content has more comfortable measure, spacing, hierarchy, and
  alternating table rows for easier scanning in long technical messages.
- Matrix room and event routes are encoded consistently across desktop hosts.
- See [`docs/releases/v2.1.7.md`](docs/releases/v2.1.7.md) for details.

## 2.1.6 - 2026-08-22

- Native Core now owns homeserver push rules, 3PID/email, ignored users,
  per-room notification mode (including Default), user-directory search,
  message search, join-rule write, and presence SET. Linux uses the same
  Tauri commands as macOS.
- iOS can upload an avatar, send attachments, download plain `mxc://`
  media, register HTTP pushers, restore backup from a recovery key, and
  set Online/Away/Offline presence through product FFI rather than
  leftover stubs.
- Desktop Account can set presence; invite search uses the user
  directory; notifications and ignored-user/email settings write through
  Core. Leftover SharedCore FFI stays fail-closed.
- See [`docs/releases/v2.1.6.md`](docs/releases/v2.1.6.md) for details.

## 2.1.5 - 2026-08-22

- Settings → Devices no longer hangs on a spinner while identity lookup waits
  on `/keys/query`. Linux uses the same desktop path; iOS Security uses the
  same bounded Core lookup.
- iOS logout keeps the per-account crypto store so the next password sign-in
  reuses the same Matrix device instead of minting a new session.
- iOS Account → Sessions lists devices and can force-sign-out others with the
  account password. Desktop Settings → Devices → Others already had this.
- See [`docs/releases/v2.1.5.md`](docs/releases/v2.1.5.md) for details.

## 2.1.4 - 2026-08-21

- iOS failed sends retry from a chip, offline text queues until connected,
  and failed local echoes can be edited on the same pending id.
- Long-press Copy copies the plain message body; text selection is a
  best-effort substring path.
- Connection Lost holds through short SDK blips instead of bouncing on
  1–2s Offline gaps.
- Desktop unread badges and Mark as Read use native receipts, typing
  shifts the last message up, and timeline rows use a full-width surface.
- See [`docs/releases/v2.1.4.md`](docs/releases/v2.1.4.md) for details.

## 2.1.3 - 2026-08-20

- Completed the native SAS device-verification path: incoming requests stay
  on the app chrome, Confirm waits for emoji or decimal codes, and trust
  refreshes without a restart. iOS cannot swipe away an in-progress SAS
  sheet, and Security settings hide Verify This Device once verified.
- Tightened desktop chrome so the chat pane matches the rest of the window,
  title-cased Rooms, and made Favorites and Rooms sort independently.
- Removed Twitter Emoji from Appearance, showed the real theme accent
  instead of unused mint, and held Connection Lost until Offline lasts.
- Jump to latest stays available until the loaded window is the live tail.
- See [`docs/releases/v2.1.3.md`](docs/releases/v2.1.3.md) for details.

## 2.1.2 - 2026-08-20

- Highlighted fenced chat code with Prism tokens, a matching line-number
  gutter, and a distinct panel on the desktop native timeline. iOS code
  blocks now draw a line-number gutter.
- Replaced the Recent (24h) room rail with Matrix favorites and a sortable
  rooms list.
- Restored iOS live sync after TestFlight updates, showed connection status,
  and kept composer attachments as drafts until Send.
- Added Discord-like dark/light stacked chrome with a user base color, and
  made Settings lead with native verification, the server avatar, and honest
  controls.
- Release reuses a proven Quality gate for the tagged SHA, skips iOS and
  Synapse on version-only bumps, and publishes the GitHub Release without
  waiting on TestFlight.
- See [`docs/releases/v2.1.2.md`](docs/releases/v2.1.2.md) for details.

## 2.1.1 - 2026-08-19

- Reused leftover local crypto devices on password login so a prior interrupted
  session no longer fails with Olm unavailable on macOS and Linux.
- Opened unread rooms on the live timeline at the newest receipt instead of a
  stale fully-read marker, and made Jump to latest follow the live tail.
- Tightened desktop room-list chips to two-letter initials and a muted palette,
  and rendered timeline avatars, display names, timestamps, grouped sends, and
  formatted message bodies.
- See [`docs/releases/v2.1.1.md`](docs/releases/v2.1.1.md) for details.

## 2.1.0 - 2026-08-18

- Hardened native credential custody, remote transport policy, bounded media
  and file operations, diagnostic redaction, and notification privacy across
  iOS, macOS, and Linux.
- Removed retired renderer session credentials and repaired startup recovery
  so an unrestorable native session can be cleared without an insecure fallback.
- Added versioned GitHub and TestFlight release notes for coordinated client
  releases. See [`docs/releases/v2.1.0.md`](docs/releases/v2.1.0.md) for details.

- Bumped coordinated macOS, Linux, and iOS release metadata to `1.2.59` after
  the `1.2.58` iOS build was promoted to internal TestFlight testing.
- Added opt-in, privacy-filtered desktop diagnostics for performance, session
  persistence, room state and positioning, recent-room organization, and an
  on-screen performance overlay, with bounded local retention and manual
  export controls.
- Stabilized iOS unread/read-marker positioning and variable-height timeline
  anchor restoration by deferring placement until layout settles and using
  view-space cell geometry consistently.
- Restored Tauri app-bundle notarization credentials to the production macOS
  build and made PR/exact-tag validation fail early when the updater,
  notarization, signing, metadata, or distributable-verification contract is
  incomplete.
- Bumped coordinated macOS, Linux, and iOS release metadata to `1.2.34`.
- Activated native desktop spell checking when the shared composer receives
  focus: macOS now enables AppKit continuous spell checking on the active
  webview text responder, while Arch and Debian packages declare the English
  dictionary support required by WebKitGTK.
- Allowed the packaged Tauri localhost webview origin to use the main desktop
  capability set, restoring the native IPC path used by system-browser link
  opening, clipboard image reads, native file drops, desktop events, and update
  checks in release builds.
- Added a release-readiness regression check that fails if the packaged
  localhost webview origin loses native desktop capability access.
- Added native spellcheck language, autocorrect, and capitalization hints to the
  shared Slate editor while preserving the existing composer spellcheck toggle.
- Bumped shared Synara app version metadata to `1.2.22` for packaged
  macOS/Linux update validation.
- Added the user-facing desktop updater layer: Settings/About update checks,
  macOS background prompts with install/relaunch, a macOS app menu update
  command, and Linux package-manager guidance for GitHub-release version checks.
- Tightened release-updater readiness checks to require install-capable updater
  permissions and process relaunch support.
- Added production release automation for a GitHub Release-backed `synara`
  pacman repository so Arch-family Linux updates are package-manager-owned via
  `paru -Syu` / `pacman -Syu` after one-time repo setup.
- Fixed macOS updater metadata generation for GitHub Actions' downloaded
  `macos-updater-artifacts` directory layout.
- Bumped shared Synara app version metadata to `1.2.21`.
- Fixed production macOS release validation by notarizing and stapling the DMG
  after Tauri signs and bundles it.
- Hardened pacman repository release publication by using the GitHub release
  event tag explicitly, setting `GH_REPO` for no-checkout `gh` commands, and
  verifying downloaded repository assets before upload.
- Added a macOS release preflight that validates the Tauri updater private key
  password before the expensive signed/notarized package build.
- Fixed the macOS release workflow bundle set so updater-enabled `.app`
  artifacts remain available for signature verification and updater metadata.
- Revised production release automation so macOS remains Tauri-updater managed
  while Linux no longer publishes AppImage self-update metadata for the current
  release goal.
- Added release-branch Arch/CachyOS pacman package artifact generation for `synara-desktop-bin` package smoke.
- Fixed room re-entry after Jump to Latest by persisting live-tail bottom snapshots and allowing them to override stale unread/read-marker state only when no newer live-tail event has arrived.
- Hardened desktop external-link opening by mounting the interceptor at the app shell, using capture-phase link interception, surfacing native opener failures in desktop diagnostics, and making the injected Tauri bridge fail explicitly when IPC is unavailable.
- Added release-branch CI triggers for core CI, desktop package smoke, and iOS skeleton validation.
- Added a build-and-release runbook and linked it from the README documentation index.
- Added a release-branch CI and controlled client-update publication plan.
- Configured GitHub Actions updater signing secrets and updater public endpoint variables for future signed release workflow validation.
- Updated production-readiness plans with 2026-06-30 smoke feedback: desktop launch works, link opening fails on macOS/Linux, Timeline behavior is tentatively improved, and updater work remains deferred.
- Documented the 2026-06-29 macOS desktop non-launch postmortem and updated validation guardrails for updater config and Timeline helper changes.
- Bumped shared Synara app version metadata to `1.2.20`.
- Tightened the release-updater gate so signed metadata evidence must come from the generated updater metadata workflow.
- Added root-level macOS workstation handoff and deferred GitHub Release updater project plan documents.
- Added regression coverage proving release-time updater config materialization satisfies the strict release-updater readiness inspector.
- Added release workflow updater-channel configuration from GitHub repository variables before strict updater validation and packaging.
- Added release workflow generation and upload of static signed updater metadata from Linux and macOS updater artifacts.
- Tightened the release-updater gate so updater signature sidecars and signed updater metadata uploads are validated independently.
- Added a `check:production-smoke` gate that keeps production smoke checklist cases, signoff rows, preflight commands, and macOS/iOS queue linkage intact.
- Added a consolidated production smoke checklist covering evidence rules, macOS/Linux desktop smoke, Timeline Resurrection cases, iOS Xcode/simulator validation, and updater release smoke.
- Extracted desktop save/drop file-transfer commands, transfer-session state, drag/drop allowlist lifecycle, and tests into `desktop_file_transfer.rs`.
- Extracted desktop integration status DTOs, Linux/KDE/session/portal probes, and tests into `desktop_integration.rs`.
- Extracted desktop notification payload validation, permission commands, route-click dispatch, and tests into `desktop_notifications.rs`.
- Extracted desktop agent-action payload sanitization, local copy/open handling, event emission, and tests into `desktop_agent_actions.rs`.
- Extracted desktop tray/menu state, badge clamping, DND dispatch, and tray tests into `desktop_tray.rs`.
- Extracted desktop global shortcut config, registration lifecycle, integration status, plugin factory, and tests into `desktop_shortcuts.rs`.
- Extracted desktop keyring session persistence flow and error-sanitization tests into `desktop_session_store.rs`, leaving Tauri session commands in `desktop.rs`.
- Moved desktop secret-store platform probes, status caches, credential identity constants, and live probe tests into `desktop_secret_store.rs`, leaving `desktop.rs` focused on command/session storage flow.
- Extracted desktop secret-store status, backend classification, and stable reason/error-code contracts from `desktop.rs` into a focused Rust module with direct tests.
- Extracted desktop session-envelope validation and expiry policy from `desktop.rs` into a focused Rust module with direct tests.
- Aligned the published desktop release workflow with the signed updater gate by exposing Tauri updater signing secrets, removing release-time updater artifact suppression, and uploading generated updater signature artifacts.
- Extracted desktop file-transfer policy helpers from `desktop.rs` into a focused Rust module with direct tests.
- Extracted desktop text and route sanitization helpers from `desktop.rs` into a focused Rust module with direct tests.
- Stabilized the localhost-port Rust test so the validation gate still passes when the preferred dev port is already occupied.
- Split desktop URL safety helpers out of `desktop.rs` into a focused Rust module with direct policy tests.
- Extracted room timeline opening/window/unread helpers from `RoomTimeline.tsx` into a tested timeline utility.
- Extracted Matrix linked-timeline helpers from `RoomTimeline.tsx` into a tested shared timeline utility.
- Removed the commented legacy Jotai `sessionsAtom` implementation now that session bootstrap and persistence own the active session flow.
- Replaced the `/home/join/` route stub with the existing join-address prompt flow and shared room-link URL construction.
- Added desktop Tauri updater plugin scaffolding with check-only frontend permission while production updater metadata remains release-gated.
- Added a release-updater readiness checker and wired published desktop releases to fail until signed updater artifacts, metadata, plugin wiring, and release signing secrets are configured.
- Hardened desktop composer drag/drop detection so file payloads that expose `files` or file items without a `Files` type marker still activate the upload drop zone.
- Improved desktop composer clipboard image paste so image-like native clipboard payloads are uploaded before rich-text insertion, with a rich-text fallback when the native image read yields no file.
- Routed desktop external link opens through the native `desktop_open_external_url` bridge across Hermes cards, profile/server actions, account-management links, auth/info anchors, and agent actions without unsafe desktop `window.open` fallback.
- Added a cross-platform timeline open-focus contract and expanded iOS focus-policy coverage for read-marker and jump-latest behavior.
- Added a desktop timeline viewport restore policy so unread rooms and stale historical anchors no longer override live/read-marker opening.
- Added Codex-Orchestrator-v2 persistent harness artifacts for production-readiness tracking.
- Expanded the living production-readiness backlog to cover the full KB Section 7 recommendation set and reconciliation constraints.
- Fixed existing Prettier drift in timeline, notification, app-link, and timeline lifecycle files so the formatting gate passes.

## 1.0.4 - 2026-05-18

- Fixed room timeline viewport restoration when leaving and returning to a channel after scrolling into history.
- Added explicit saved-anchor restore handling so historical restores load around the saved event before normal pagination resumes.
- Prevented initial bottom pinning and generic pagination from overwriting an in-progress historical viewport restore.
- Updated displayed client version to match the packaged app version.
