# ADR 0007: Holistic UX Philosophy, Interaction Architecture, and End-to-End Surface Patterns

Originally accepted: 2026-12-27.

Last reviewed: 2026-12-27.

Status: Accepted

## Context

[ADR 0006](0006-interactive-control-design-language.md) defines Synara’s atomic visual and component contract: a single 4px/8px spacing and radius scale, adaptive breakpoints and grids, productive and expressive typography, a four-plane surface ladder with ≥3:1 interactive boundary contrast, canonical controls, save semantics, and system accessibility modes.

Component craft alone does not guarantee a cohesive, calm, and trustworthy product. Across an encrypted messaging and agent-coordination client spanning desktop (macOS, Linux, Windows) and mobile/tablet (iOS, iPadOS), holistic UX breakdowns occur above the control layer:

- Workflows disagree on container choice (primary pane vs. side inspector vs. sheet vs. modal vs. popover), leading to lost context, awkward modal stacking, and inconsistent back navigation.
- Lifecycle states are uneven across screens: some surfaces render blank canvases, infinite spinners, silent no-ops, or raw protocol/SDK error strings (`M_FORBIDDEN`, raw room IDs, internal command names).
- Agent workflows (approvals, structured questions, delegation, Live Voice) require explicit trust, blast-radius, and privacy rules across both in-app surfaces and OS notifications.
- Encryption, recovery, search, spaces/folders, privacy previews, and capability settings accumulate organically across platforms, drifting in terminology, defaults, and ergonomics.

Synara adopts this companion **Holistic UX & Interaction Architecture Standard** paired with ADR 0006. Where ADR 0006 governs *how controls look, space, scale, contrast, and behave atomically*, ADR 0007 governs *how the product navigates, protects trust and privacy, handles every lifecycle state, communicates, and maintains cross-platform capability hygiene*.

## Scope and Non-Goals

- **In scope:** All user-facing screens, flows, settings, options, dialogs, banners, toasts, OS notifications, search surfaces, encryption/recovery flows, and agent/voice experiences across Desktop (`synara/`) and iOS/iPadOS (`synara-ios/`).
- **Mandatory ADR 0006 inheritance:** Every flow and surface governed by ADR 0007 MUST ALSO satisfy all seven pillars of [ADR 0006](0006-interactive-control-design-language.md), including §6 (Save Semantics) and §7 (System Accessibility Matrix: Differentiate Without Color, Increase Contrast, Reduce Motion, Reduce Transparency, 200% Desktop Zoom, and Dynamic Type). Quiet-chrome controls permitted by ADR 0006 §4 still require accessible names, `:focus-visible` rings, and `≥ 44pt` touch hit-target envelopes on touch devices.
- **Explicit platform scope & documented divergences:**
  - Primary shipping targets are macOS, Linux, iOS, and iPadOS; Windows is supported as a secondary desktop target with explicitly tracked OS divergences (taskbar numeric badge limits, OS notification action limits, and custom URI protocol parity) rather than silent regressions.
  - **Multi-window / multi-scene:** Desktop currently operates as a single primary window (multi-window is out of scope for this revision). Account switching is sequential rather than concurrent multi-account.
  - **Screen sharing & video calling:** Full multi-party video/screen-share UX is out of scope except for privacy redaction boundaries where sensitive surfaces appear on screen.

## Decision

Synara adopts eleven enforceable pillars governing holistic UX and interaction architecture.

---

### 1. Core UX Philosophy & Observable Bar

Every screen and interaction is evaluated against six ranked principles expressed as observable checks:

1. **Content First, Quiet Chrome:** Messages, shared artifacts, and agent work own the visual foreground; chrome stays quiet until focused or hovered.
2. **Clarity Over Cleverness:** Every destination displays an unambiguous title, an active navigation state, and a predictable visible result for its primary action.
3. **Forgiveness & Reversibility:** Prefer immediate Undo for reversible actions; gate disruptive or irreversible loss behind the shared Destructive Action & Undo Table (§3).
4. **Progressive Disclosure:** Everyday paths align with Settings IA groups (`App`, `Chat`, `Account`); power-user, diagnostic, and protocol-level controls sit behind clearly labeled secondary sections (`Advanced`, `Diagnostics`, `Developer tools`).
5. **Direct Manipulation & Immediate Feedback:** Act directly on objects in context (messages, rooms, folders, drafts, notes, reactions, voice) with immediate visual or tactile acknowledgement.
6. **Calm Attention:** Communicate urgency strictly through the four-tier Attention Budget (§8); never interrupt active typing for passive background state.

---

### 2. Information Architecture, Navigation & Container Decision Tree

Every surface MUST select its container deterministically using the size classes in ADR 0006 §2:

| Container | Canonical Surfaces | Compact (`< 600px`) | Medium (`600–839px`) | Expanded / Large / XL (`≥ 840px`) |
| :--- | :--- | :--- | :--- | :--- |
| **Primary Pane** | Room Timeline, Approvals Center, Activity, Explore, Space Lobby, Home | 1 pane at a time (List-Detail: active row highlighted in list; Back control on detail) | 1–2 panes (collapsible nav or split list-detail where timeline keeps readable measure) | Persistent 2–3 pane workspace; preserves scroll & draft state on switch |
| **Supporting Side Inspector** | Members, Thread, Message Search, Links & Files, Room Notes, Pinned Messages, Widgets | Full-height sheet / pushed view with Close/Back | Sheet or overlay drawer so timeline is never crushed | Docked beside Primary Pane using ADR 0006 §2 per-pane minima; never navigates away from the room |
| **Navigable Settings Hierarchy** | App Settings, Room Settings, Space Settings | Dedicated navigation stack / sheet with section list & Back | Dedicated modal/sheet hierarchy with Back | Deep-linkable multi-page overlay (`/settings/<page>/?setting=`) with independent section rail and Close |
| **Focused Task Sheet / Modal** | Create Room/Space, Invite People, Add Existing, Media Lightbox, Device Verification, Direct Live Voice | Native sheet with explicit detents or full-screen modal | Centered modal / sheet | Centered modal over dimmed backdrop; prompts on dismiss only if unsaved work would be lost |
| **Confirmation Dialog (`alertdialog`)** | Tier B & Tier C actions (§3) | Native confirmation dialog / alert | Centered `ConfirmDialog` | Centered `ConfirmDialog`; stays open while busy or on error |
| **Popover / Context Menu** | Message actions, room menu, notification mode, emoji/GIF picker, account menu | Native menu or compact sheet | Anchored popover | Anchored popover; Arrow keys navigate, `Escape` restores focus to trigger |
| **Persistent Floating Chrome** | Minimized Direct Live Voice pill, `⌘K` Quick Switcher, Connection status banner, `ToastHost` | Docked safe-area bar/pill | Docked safe-area pill / centered palette | Floating pill (`Live Voice` shows active-mic state + `Open` + always-visible `End`), centered `⌘K` palette, non-blocking banner/toast |

- **Forbidden Stacking Rules:**
  - Never stack two modal task dialogs on top of each other (dismiss or replace the first before presenting the second).
  - At most one `alertdialog` may be open at a time.
  - Always dismiss an open popover/context menu before launching a `ConfirmDialog` so focus traps never nest and focus restores cleanly.
  - Pressing `Escape` dismisses strictly the topmost layer and restores focus to its invoker.
- **Spaces vs. Room Folders (IA Disambiguation):**
  - **Spaces** are shared Matrix hierarchies grouping rooms and sub-spaces across members.
  - **Room Folders** are private, user-curated organization groups in the room list (`Favorites` takes precedence; at most one custom folder per room; Direct Messages and Space headers are not filed into custom room folders).
  - **Desktop ↔ iOS/iPadOS Parity:** Core destinations (`Home`, `Activity`, `Approvals`, `Rooms`, `Direct messages`, `Spaces`, `Room folders`, `Links & Files`, `Room Notes`, `Settings`) share one mental model and vocabulary while honoring native platform idioms (including iPadOS split views, hardware keyboard shortcuts, and pointer hover/context menus).

---

### 3. Shared Destructive Action & Undo Table, Plus Mandatory Lifecycle States

This table is the single source of truth shared by both **ADR 0006** and **ADR 0007**:

| Tier | Action Class | Examples | Required Pattern |
| :--- | :--- | :--- | :--- |
| **Tier A — Reversible / Undoable** | Low-blast-radius edits trivially reversed | Pin/unpin message, mark Later/done, mute/unmute room, reassign room folder, remove re-addable filter/tag chip | **No modal.** Apply immediately and show an Undo toast (`≥ 8s` duration, pauses on hover/focus, exposes Undo to keyboard and screen reader) where reversal is non-obvious. |
| **Tier B — Hard-to-Undo / Disruptive** | Re-creatable or session-disrupting actions | Discard unsaved draft, leave room/space, remove email/CA/widget/sticker pack, remove child from space, sign out remote session, reload application, clear diagnostics | **`ConfirmDialog` / `.confirmationDialog`** (`Cancel` focused initially, action-specific verb label, stays open while busy or on error). |
| **Tier C — Irreversible / High-Blast-Radius** | Permanent data loss, security mutation, or permanent agent authority | Remove (redact) message, kick/ban member, clear Live Voice token, reset E2EE identity, log out with unbacked-up keys, permanent `Approve always` agent rule | **`ConfirmDialog` + explicit plain-language consequence sentence** (`Cancel` focused initially; Critical Solid commit button inside dialog; permanent approval requires second explicit confirmation in-app). |

#### Mandatory Lifecycle States (Every Surface & Capability)

Every screen, panel, list, and detail view MUST intentionally handle all applicable states:

1. **Populated:** Clear hierarchy, predictable ordering, scannable metadata, visible primary action.
2. **Empty / First-Run:** Title + one-sentence explanation of what belongs here + at most one clear primary action (or calm confirmation when empty is the goal).
3. **Loading / Progressive:** Region-scoped skeleton or inline spinner; layout headers and panes do not jump; never block the entire shell for a single panel.
4. **Offline / Degraded / Reconnecting:** Non-blocking passive status (`role="status"` on Desktop, equivalent non-focus-stealing banner on iOS); cached timelines, rooms, notes, and drafts remain readable; queued sends are visibly marked.
5. **Error & Inline Recovery:** Plain three-part error copy (§10) inline via `InlineMessage` or region error card with a direct action (`Retry`, `Open Settings`, `Dismiss`). Never leave an infinite spinner or silent failure.
6. **Zero-Results / Filtered:** Keep the user’s query/filters visible, distinguish *no matches* from *empty room*, and provide a one-click `Clear filters` reset.
7. **Permission-Denied / Encrypted-Unavailable / Partial:** Explicitly state when the user lacks room permission (read-only composer, restricted setting), when encrypted data cannot yet be decrypted (§6), or when results are partial (e.g., degraded sync or unindexed history) rather than presenting silent omission as complete truth.

- **Optimistic vs. Confirmed Writes:**
  - Low-risk reversible toggles (reactions, mute, pin, notification preference, read markers) may update optimistically, MUST prevent stale responses from overwriting a newer local selection, and MUST roll back cleanly with an inline or critical toast explanation on failure.
  - High-stakes mutations (approvals, moderation, E2EE reset, room creation/deletion, account/security writes) MUST show explicit busy state, prevent double-submit, and commit UI state only after confirmation.

---

### 4. Human–Agent Interaction, Trust & Approval Decision Table

Agent interactions carry higher trust and blast-radius stakes than human chat:

- **Unmistakable Attribution:** Agent messages, structured agent questions, delegated voice responses, and approval prompts MUST display a clear agent indicator combining shape/badge + text label (never color alone).
- **Approval Card Anatomy:** Display in scannable order: (1) Requesting agent + room context, (2) Exact command/action in a recessed monospace well (with full untruncated readability or explicit expand toggle when long — never silently clipped), (3) Plain-language summary of impact, (4) Live expiry countdown, and (5) Safe tiered actions.
- **Approval Decision Table (In-App vs. OS Notification):**

| Action | In-App Approval Card | OS Notification Banner | Focus & Safety Rule |
| :--- | :--- | :--- | :--- |
| **Deny** | Critical Tonal button | Allowed | Safe default path; never obscured or harder to reach than Approve. |
| **Approve once** | Primary Filled commit action (single-use scope, never auto-focused; command well always readable above buttons) | Allowed (requires device unlock where OS supports it) | Initial keyboard focus lands on the card container or `Deny` — **never** on `Approve once` or `Approve always`. |
| **Approve always (permanent / scoped)** | Secondary button → requires explicit second confirmation step naming the scope | **Prohibited (in-app only; CI-enforced)** | Never granted in one click or from an OS banner. |
| **Review / Open message** | Navigates to source message in room | Opens the in-app approval card | Always available as a non-committal inspection path. |

- **Expiry & Multi-Device Honesty:** When an approval expires or is decided on another device, BOTH the in-app card and OS notification state MUST transition cleanly (`Approved`, `Denied`, `Expired`) and disable stale action buttons so duplicate decisions cannot fire.
- **Structured Agent Questions & Capability Limits:** Multi-choice and free-form agent questions display clear selection state, an accessible `Skip` path where permitted, clear post-submission confirmation, and honest retry/error recovery if submission fails. When an agent or Live Voice endpoint is unavailable, offer a clear fallback to standard text messaging rather than dead-ending the user.

---

### 5. Search Architecture Map

Synara maintains four distinct search surfaces; each MUST display its current scope clearly and never silently return empty results when indexing is disabled:

| Surface | Container | Trigger | Scope Label | Disabled / Zero-Results Contract |
| :--- | :--- | :--- | :--- | :--- |
| **Quick Switcher** | Centered modal palette | `⌘K` / `Ctrl+K` or sidebar Search well | Rooms, direct messages, spaces, actions | Keeps query visible; shows zero-results message + quick create/explore fallback |
| **Message Search** | Supporting Side Inspector (up to `~560px` Desktop) / dedicated Search view (iOS) | Room header Search / global search | Explicit `This room` vs. `All rooms` scope indicator | Supports jump-to-event with highlight. **When encrypted local search index is off**, states clearly that encrypted search runs locally (no homeserver plaintext fallback) and links directly to Settings to enable it |
| **Settings Search** | Inline filter inside Settings navigation rail | Settings search input well | All settings on this device | Reveals matching section and highlights target row; clear button resets filter |
| **In-Panel / Directory Filters** | Inline filter inside Links & Files, Approvals, Explore, Members | Panel filter input well | Current panel/directory | Preserves query in zero-results + one-click `Clear filters` |

---

### 6. Onboarding, Authentication, E2EE & Account Lifecycle Choreography

- **Skippable, Calm Onboarding:** Postpone nonessential setup; pre-validate homeserver connectivity cleanly; distinguish network/server errors from invalid credentials; preserve entered non-secret fields on error; request OS permissions (microphone, notifications, camera, files) **only at the moment the feature is used**, never on cold launch.
- **Plain-Language Security First:** Lead every E2EE surface with human consequences before optional cryptographic identifiers (device ID, fingerprint).
- **Mandatory Encryption Lifecycle Flows:**
  1. **First-Run Recovery Setup:** Present Recovery clearly during onboarding/post-login with a plain explanation of what it protects; allow skipping without trapping the user, and surface calm non-alarmist setup status in `Settings › Security & recovery`.
  2. **Unable-to-Decrypt (UTD) & Late Decryption:** Render a calm UTD message row stating why the message cannot be read yet, with a direct inline action (`Verify device`, `Restore from Recovery`, or `Request keys`). When keys arrive late, replace the UTD row in-place without jumping scroll position.
  3. **Device Verification (Emoji/SAS, QR, Incoming Requests):** Present incoming verification prompts cleanly without hijacking active typing; show explicit comparison state and a clear verified confirmation; keep unverified-device notices passive and actionable.
  4. **Recovery Restore & Identity Reset:** Explain clearly before `Reset identity` which encrypted history will become unreadable, gated by Tier C `ConfirmDialog`.
  5. **Logout Key-Loss Guard:** When logging out of a device holding unbacked-up encryption keys, display a Tier C `ConfirmDialog` warning before clearing local key storage, with a direct path to set up Recovery first.
  6. **Session Hygiene:** Clearly distinguish *This device* from remote sessions in `Settings › Sessions` with recognizable platform/activity metadata and Tier B confirmation before signing out remote devices.

---

### 7. Privacy, Redaction, Notification Previews & Permissions

- **OS Notification Privacy:**
  - Every OS notification MUST have a generic preview-off fallback (e.g., *“New message”* / *“Approval requested”*).
  - Message body preview visibility and agent approval detail visibility are independent user preferences.
  - Foreground delivery in the currently viewed room MUST NOT spawn a duplicate OS pop-up alert.
  - Notification grouping must stay coherent by room/category without duplicate bursts.
- **Data Redaction in Exports & Sharing:** Diagnostics exports, bug-report bundles, clipboard copy helpers, and error dialogs MUST strip access tokens, Recovery keys/passphrases, and raw internal credentials; avoid leaking raw internal room IDs into primary UI copy.
- **Network & Presence Privacy:** External link-preview fetches, typing indicators, read receipts, and presence broadcasts MUST honor explicit user privacy preferences so disabled previews never leak reader IP or timing.
- **Permission Timing:** Request microphone, notification, camera, and photo/file access at the point of user intent with a plain one-sentence purpose string, and handle denied OS permissions gracefully with an inline link to OS Settings.

---

### 8. Conversation, Composer & Multimodal Voice Ergonomics

- **Timeline Stability:** History prepend, image/link-preview expansion, late UTD decryption, and inspector open/close MUST NOT jump the visible reading anchor by more than one row (verified by automated scroll-correctness tests). Show `Jump to latest` / unread anchor when scrolled away from live bottom.
- **Reply vs. Thread Clarity:** Keep inline replies (contextual quote in the main timeline) visually distinct from Threads (dedicated side inspector / pushed view with reply count and unread state).
- **Composer & Cross-Device Draft Safety:**
  - Persist per-room and per-thread drafts across room switches and restarts; protect unsaved edits from cross-device overwrite with an explicit safety prompt (`Keep current` / `Use synced` / `Discard draft`), and clearly communicate when unverified devices delay synced draft delivery.
  - Surface failed sends directly on the message with `Retry` and `Remove` actions.
- **Multimodal Voice Lifecycle (`Live Voice`):**
  - Unify text, voice notes (with transcripts/captions where available), Room Live Voice delegation, and Direct Live Voice under one mental model.
  - Always display unmistakable scope (`Direct` vs. `#room-name`), mic mode (`Push-to-talk` vs. `Hands-free`), active-mic/speaking/muted state, and an always-visible `End` button (never hover-only).
  - Minimizing Direct Live Voice transitions to the persistent Floating Pill with visible live-mic indicator, `Open`, and `End`; backgrounding/locking or switching rooms preserves honest state without leaving a hidden live microphone.
  - Voice Summary and live agent turns provide clear streaming/progress feedback and clean cancel/barge-in.

---

### 9. Attention, Notification & Feedback Budget

Every notification maps strictly to one of four tiers:

| Tier | Mechanism | Appropriate For | Enforceable Rules |
| :--- | :--- | :--- | :--- |
| **1. Ambient** | Unread count badge, mention pill, live dot | Unread activity, pending approval count, active call | Pair color with shape or numeral; no sound/banner inside the active room |
| **2. Passive Status** | `InlineMessage`, subtle room/connection banner | Syncing/reconnecting, read-only notice, form validation, inline save failure | `role="status"` (or iOS equivalent); never steals focus or blocks unrelated controls |
| **3. Transient Toast** | `ToastHost` with semantic glyph + tone (`info`/`success`/`critical`) | Completed background actions, brief Undo offers | Standard toasts auto-dismiss cleanly; Undo toasts stay `≥ 8s`, pause on hover/focus, and expose Undo to keyboard & screen readers; never use for multi-line blocking errors |
| **4. Interruptive Modal** | `ConfirmDialog`, active security challenge, explicit user modal | Tier B/C confirmations, verification, user-invoked dialogs | Never interrupt typing mid-compose for passive sync or update notices |

- **Badge Math Parity:** Unread counts, mention highlights, and pending approval badges MUST agree across nav rail, room list, room folders, and OS app badges on macOS, Linux, iOS, and iPadOS (with Windows taskbar badge limits documented under §Scope).

---

### 10. Input Modality Ergonomics, UX Writing & Glossary

- **Desktop & iPadOS Hardware-Keyboard / Pointer Ergonomics:**
  - Full keyboard traversal (`⌘K`/`Ctrl+K`, Arrow keys in lists/menus/segmented controls, `Escape` single-layer dismiss with focus restoration, Full Keyboard Access / Switch Control compatibility).
  - Hover-reveal controls (message hover rails, room row actions) MUST also reveal on `:focus-within` on Desktop and have visible or context-menu equivalents on touch devices.
  - Shortcut Help Sheet MUST remain accurate to active bindings; never write `"Click"` in touch-only mobile copy.
- **iOS Touch & Semantic Haptics:**
  - Place frequent primary controls in the comfortable lower thumb zone on Compact screens; keep destructive actions out of accidental thumb reach; pair every swipe/long-press gesture with a visible menu equivalent.
  - Map tactile feedback strictly to semantic intents: *Selection* (toggles, segmented switches), *Light Impact* (commit/end actions), *Outcome Notification* (success, warning, error) — never fire haptics on scroll or passive background updates.
- **UX Writing & Copy Rules:**
  - Sentence case everywhere (except proper nouns and product terms).
  - Verb + object action labels (`Remove message`, `Discard draft`, `Leave room`, `Approve once`) — never generic `OK`, `Yes`, `No`, or `Submit` on confirmations or high-stakes actions.
  - **Three-Part Error Formula:** (1) Plain statement of what failed, (2) brief actionable cause, (3) immediate next step. Raw Matrix codes (`M_FORBIDDEN`, `M_LIMIT_EXCEEDED`), raw room IDs (`!opaque:server`), and internal command names are prohibited in primary UI copy.
  - Localization & RTL readiness: avoid concatenated sentence fragments and hard-coded directional arrows where logical start/end alignment applies.
- **Canonical Cross-Platform Glossary:**

| Concept | Canonical Term | Prohibited Drift |
| :--- | :--- | :--- |
| AI voice feature | `Live Voice` | Realtime Voice, Voice Mode, AI Call |
| Direct vs. room voice | `Direct` / `#room-name` | General Call, Assistant Call |
| Secret Storage / backup | `Recovery` | SSSS, Cross-Signing Backup, Key Vault |
| Agent command prompts | `Approvals` | Tool Calls, Command Prompts |
| Shared room media & URLs | `Links & Files` | Shared Media, Attachments Panel |
| Private room groups | `Room folders` (in-app: `Folders`) | Tags, Categories |
| Shared Matrix hierarchies | `Spaces` | Communities, Teams |
| 1:1 chats | `Direct messages` | DMs (in headings), Private Chats |
| Message redaction | `Remove` (*“This can’t be undone.”*) | Redact (in confirmation button), Delete Forever |
| Primary navigation hubs | `Home`, `Activity`, `Approvals`, `Explore` | Dashboard, Inbox (as conflicting visible top-level label) |

---

### 11. Functional Motion, Perceived Latency & Capability Hygiene

- **Non-Overlapping Motion Timing Bands:**
  - **Micro feedback:** `100–150ms` (button/state-layer shifts, icon toggles).
  - **Standard transition:** `180–230ms` (segmented thumb glide, inspector/banner expand-collapse).
  - **Sheet / Overlay:** `240–300ms` (modal, sheet, drawer enter/exit).
  - Every motion transition MUST collapse to instant or opacity-only under system Reduce Motion preferences.
- **Perceived Latency Contract:**
  - `< 100ms`: Instant — no spinner.
  - `100ms – 1000ms`: Inline/button busy state; block duplicate submission.
  - `> 1000ms`: Scoped skeleton or progress state + ability to cancel or keep working elsewhere; interactive fetches surface a timeout + `Retry` past a bounded ceiling (default `10s`).
  - **Agent / Voice Streaming Turns:** Use explicit staged status copy (*“Listening…”*, *“Thinking…”*, *“Speaking…”*) rather than a generic fetch spinner, with clear cancel/barge-in.
- **Capability & Option Hygiene Rubric (Audit Standard):**
  Every surface, setting, option, toggle, and toolbar entry is scored against six criteria with explicit evidence (`surface`, `platform`, `criterion`, `severity`, `owner`):
  1. **Real & Wired:** Zero dead buttons, placeholder screens, or silent no-op controls.
  2. **Single Clear Home:** Duplicate controls are permitted only as documented shortcuts that open or mirror the single canonical home.
  3. **User-Mental-Model Grouping:** Controls grouped by user goal (`App`, `Chat`, `Account`, `Advanced`), never backend architecture.
  4. **Honest Defaults & Plain Trade-Offs:** Everyday defaults work safely out of the box; technical toggles state their real-world trade-off in one sentence.
  5. **Complete Lifecycle Coverage:** All applicable §3 states verified.
  6. **Intentional Cross-Platform Parity:** Shared features behave and read consistently across Desktop, iOS, and iPadOS; platform-specific differences are intentional and documented.

---

## Must not

- Present blank empty views, placeholder screens, silent no-ops, or infinite spinners without an actionable error/recovery path.
- Leak raw protocol codes (`M_FORBIDDEN`, `M_LIMIT_EXCEEDED`), raw Matrix room IDs (`!opaque:server`), internal command names, or secrets into primary UI copy, notifications, or diagnostics exports.
- Allow permanent agent approvals (`Approve always`) from OS notifications, or auto-focus `Approve once` / `Approve always` on an approval card.
- Use generic `OK` / `Yes` / `No` / `Submit` labels on confirmation dialogs or high-stakes actions.
- Stack modal dialogs or leave a popover/menu open behind a `ConfirmDialog`.
- Steal keyboard focus or launch interruptive modals for passive background sync, reconnect, or update notices.
- Hide essential capabilities behind hover-only controls without `:focus-within` parity on Desktop or visible menu equivalents on touch devices.
- Silently discard composer drafts, filter queries, or form edits on navigation, or leave stale/expired approvals actionable.
- Diverge from the Canonical Cross-Platform Glossary between Desktop and iOS/iPadOS.
- Ship dead, un-wired, or redundant settings/options without wiring, consolidating, or removing them.

## Rejected Alternatives

1. **Fold all holistic UX rules into ADR 0006:** Rejected because combining atomic tokens/controls with end-to-end flows, E2EE choreography, privacy, and agent trust into one document creates an unmaintainable monolith and blurs component-level vs. flow-level audit ownership.
2. **Treat holistic UX as informal design guidelines outside ADRs:** Rejected because non-binding prose drifts rapidly across Desktop and iOS; binding ADR rules enable automated CI guardrails (glossary parity, raw error bans, approval notification constraints, draft/state coverage).
3. **Force identical platform chrome across Desktop and iOS:** Rejected because native ergonomics differ (window chrome, split views, and keyboard shortcuts on Desktop/iPadOS vs. sheets, thumb reach, and touch gestures on iPhone); parity applies to mental models, terminology, safety guarantees, and capability completeness.

## Consequences

- **Positive:** Gives Synara one durable two-ADR Human Interface Standard (ADR 0006 + ADR 0007) with concrete pass/fail audit criteria, unified destructive/undo semantics, safe agent approvals, explicit privacy/E2EE choreography, and enforceable CI guardrails.
- **Trade-off:** Raises the bar for shipping new features and settings — every new surface must account for all lifecycle states, search/glossary consistency, and cross-platform parity before merging.

## Acceptance Bar & Rollout Plan

Both **ADR 0006** and **ADR 0007** were jointly promoted to **`Accepted`** on `2026-12-27` after satisfying all four milestones:

1. **Spec Hardening (Complete):** Hardened ADR 0007 against ADR 0006, aligned destructive/approval/search/container/privacy/E2EE contracts, and verified vendor-neutrality and documentation hygiene.
2. **100% End-to-End Holistic Audit (Complete):** Audited every Desktop (`synara/`) and iOS/iPadOS (`synara-ios/`) surface, flow, setting, option, and capability against ADR 0006 + ADR 0007 with a pass/fail surface inventory in [adr-0007-holistic-ux-audit-and-plan.md](../ux-audit/adr-0007-holistic-ux-audit-and-plan.md).
3. **Phased Remediation & CI Guardrails (Complete):** Closed all 26 P0 findings (0 open P0) and Phases H1a–H6 across Desktop and iOS, adding permanent automated CI guardrails in `designLanguageGuard.test.ts` and `SettingsAccessibilityTests.swift`.
4. **Compiled-App Visual & Live Beta Review (Complete):** Validated compiled macOS and iOS builds and jointly promoted **ADR 0006** and **ADR 0007** to `Accepted` in [docs/adr/README.md](README.md).

## Related documents

- [ADR 0004: Rust and Platform Ownership Boundaries](0004-rust-language-boundaries.md)
- [ADR 0005: Native Media Handle and Byte Channels](0005-native-media-handle-channel.md)
- [ADR 0006: Unified Interface Design System, Spacing Grid, and Interactive Control Architecture](0006-interactive-control-design-language.md)
- [ADR 0006 + ADR 0007 holistic UX audit and phased remediation plan](../ux-audit/adr-0007-holistic-ux-audit-and-plan.md)
- [ADR 0006 app-wide Beta rollout plan](../ux-audit/adr-0006-app-wide-beta-plan.md)
- [Settings design language reference](../settings-design-language.md)
- [Settings information architecture](../settings-information-architecture.md)
