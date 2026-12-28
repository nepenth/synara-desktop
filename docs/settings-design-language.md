# Synara Settings Design Language

This quick-reference guide summarizes the Settings control language, affordance rules, save semantics, and accessibility standards across **Desktop (macOS, Linux, and Windows)** and **iOS / iPadOS**. It complements [`docs/settings-information-architecture.md`](./settings-information-architecture.md) (page grouping, naming, and search).

**Authoritative governance:** [ADR 0006](adr/0006-interactive-control-design-language.md) (Unified Interface Design System, Spacing Grid, and Interactive Control Architecture) and [ADR 0007](adr/0007-holistic-ux-interaction-architecture.md) (Holistic UX Philosophy, Interaction Architecture, and End-to-End Surface Patterns) are the binding specifications. If any summary here differs, ADR 0006 and ADR 0007 take precedence.

---

## 1. Core Usability Laws

1. **Perceivable Affordance at Rest (with Intentional Quiet Chrome)**
   - **In-row actions, choice controls, editable fields, and removable tokens MUST show resting affordance before hover** (hairline border, recessed container, visible dropdown chevron, or accented action label). Hover-only tints fail touch devices, keyboard users, and quick visual scanning on macOS, Linux, and iOS.
   - **Navigation, close/back buttons, overflow triggers, and low-priority header/footer links MAY stay quiet** (`quietInteractiveSurface` / `SettingsQuietControl`) provided they have a distinct non-body label color, comfortable hit target, clear hover/press state, and a `2px` `Primary.Main` `:focus-visible` ring.
2. **Strict Separation of Status Labels, Action Buttons, and Removable Tokens**
   - Static status (`Verified`, `Unverified`, `Synced`, `Local only`, `Beta`, `Ready`, `This session`) must never share the silhouette or HTML button semantics of clickable actions (`Edit`, `Copy`, `Log out`, `Remove`).
   - Desktop: static status badges MUST render as non-interactive `as="span"` (never a `<button>` without an action).
   - iOS: static statuses render via `SettingsInfoRow` or adaptive `SynaraStatusTextPalette` text (guaranteeing ≥4.5:1 WCAG AA contrast on both light and dark surfaces).
3. **Decision-Tree Control Selection (Platform-Native)**
   - Every option type maps to one canonical control per platform (see Section 2). Never mix borderless button rows, outlined button rows, custom CSS tracks, and two different dropdown triggers for identical choices.
4. **Honest, Predictable Save Semantics**
   - **Instant-apply preferences** (switches, segmented controls, pop-up/menu pickers) save immediately and roll back with an inline error on failure.
   - **Single text / numeric fields** (e.g., font family, page zoom) commit on **Enter and Blur** (and restore on Escape), never silently dropping edits on blur.
   - **Multi-field or credentialed forms** (e.g., Desktop Live Voice, Profile display name, Password) save explicitly via a primary button with a clear **Unsaved changes** indicator (`Save` disabled when clean) — never silently hiding deferred-save switches inside a page without indicating unsaved changes.
   - **iOS text sync:** debounce text-field writes with a monotonic generation counter, flush pending edits on `.onDisappear`, ignore writes during hydration, and keep secret tokens on explicit Save / Clear.
5. **Proportional Destructive Confirmation & Full Keyboard Accessibility**
   - Confirm **uncommon or hard-to-undo** actions with `ConfirmDialog` (Desktop) or `.confirmationDialog` / `.alert` (iOS): logging out, resetting identity, clearing diagnostics, clearing a Live Voice token, removing an email address or custom CA, removing an agent widget, and reloading the app/session.
   - Skip confirmation alerts for **common, easily undoable** list edits (removing a notification keyword, unblocking a user), **but always use an explicit `Remove` button or swipe-to-delete** — never a bare tap-to-delete row on iOS or an unlabeled borderless chip on Desktop.
   - Never put `tabIndex={-1}` on functional buttons. Every interactive element—including custom textareas and `<input type="color">` wells—must show a clear `2px` `Primary.Main` `:focus-visible` outline.

---

## 2. Canonical Control Decision Tree

| Decision / Control Type | Desktop (`synara/`) | iOS / iPadOS (`synara-ios/`) |
| :--- | :--- | :--- |
| **Binary on/off** (immediate effect) | Folds `Switch variant="Primary"` in `SettingTile after` | SwiftUI `Toggle` inside `Form` `Section` |
| **2–3 short, balanced labels** (e.g. `Soft / Balanced / Bright`, `Push-to-talk / Hands-free`, `Brief / Balanced / Detailed`, `OpenAI Realtime / Gemini Live`) | `SynaraSegmentedControl` (recessed track + elevated sliding thumb + arrow-key navigation) | `Picker` with `.pickerStyle(.segmented)` and visible row label |
| **3 options with longer/uneven labels** (e.g. `All messages / Mentions and keywords / Off`, `Trusted rooms / Always / Off`, `Inline / Side Panel / Full Screen`) | `SynaraSegmentedControl` when labels fit the 720px column cleanly (`Link previews`, `Thread display`); `SettingsSelectButton` when long (`Notifications` modes) | Native menu `Picker` with **visible** row label (never `.labelsHidden()` without an explicit title) |
| **4+ options or descriptive labels** (`Date format`, `Recent activity window`, `Presence`, `Theme`) | `SettingsSelectButton` (`Button variant="Secondary" fill="Soft" outlined`, `ArrowUpDown size="100"`, `Text size="B300"`, `aria-haspopup="menu"`, `Check` icon on selected `MenuItem`) | Native menu `Picker` with visible label |
| **Unbounded server-discovered list** (`Voice` presets) | Wrapping outlined preset chips (`aria-pressed`) + collapsible custom input | Menu `Picker` + collapsible custom ID field |
| **Single-line text / numeric input** | Folds `Input variant="Background" size="400" outlined radii="300"` (Input Well per ADR 0006 §3–§4, or `size="300"` inline); commits on Enter + Blur or explicit Save | SwiftUI `TextField` (debounced on live-sync pages, explicit Save on forms) |
| **Multiline text input** | Folds `TextArea` / bordered textarea with shared `Primary.Main` `:focus-visible` ring (never `outline: none`) | SwiftUI `TextField(..., axis: .vertical)` |
| **Password / API key / secret** | `PasswordInput` (`variant="Background" outlined` by default, always includes show/hide eye toggle) | `SynaraSecretField` (built-in show/hide eye toggle; explicit Save / Clear with `.buttonStyle(.borderless)` when sharing a row) |
| **Primary CTA** (max 1 per card/dialog) | Folds `Button variant="Primary" fill="Solid"` (without `SettingsQuietControl`) or `SynaraButton tone="primary"` | `.buttonStyle(.borderedProminent)` for hero CTA (e.g. `Start Live Voice`), default `Form` button for section Save |
| **Secondary in-row action** (`Upload`, `Test & refresh`, `Copy`, `Refresh`, `Expand`, `Edit`, `Export`, `Reset`) | Folds `Button variant="Secondary" fill="Soft" outlined` (or `SynaraButton tone="secondary"`) — always bordered at rest | Default `Form` action row; `.buttonStyle(.borderless)` whenever 2+ buttons share an `HStack` |
| **Destructive action** (`Remove`, `Clear token`, `Clear records`, `Reload`, `Reset identity`) | Folds `Button variant="Critical" fill="Soft" outlined` (or `SynaraButton tone="critical"`); `Critical Solid` only inside `ConfirmDialog` | `Button(..., role: .destructive)` + `.confirmationDialog` for hard-to-undo ops |
| **Removable list item** (keywords, blocked users, emails, CAs) | Outlined `Chip variant="Secondary" fill="Soft" outlined radii="Pill"` with trailing `×` and explicit `aria-label="Remove <item>"` | `SettingsRemovableRow` (`Text` + trailing `Button("Remove", role: .destructive).buttonStyle(.borderless)` + `.swipeActions`) |
| **Static status badge** | `Badge fill="Soft" outlined radii="Pill"` or `Chip as="span" outlined` (never an interactive `<button>`) | `SettingsInfoRow` or `SynaraStatusChip` using `SynaraStatusTextPalette` (≥4.5:1 AA) |
| **Inline error / notice** | `InlineMessage` (`tone="critical" \| "success" \| "info"`) — never overwrite a tile's description | `SynaraInlineMessage` (`tone: .critical \| .warning \| .info \| .success`); `.synaraTransientNotice` for Copy feedback |
| **Section / Card hierarchy** | Flat `SettingsSection` → `[data-sequence-card]` → `SettingTile` rows (1px hairlines; no nested `SettingsSection`) | Grouped `Form` `Section`s (~5–7 controls per section) |

---

## 3. Scope Boundaries for App-Wide Extension

- **Shared app-wide primitives:** `SynaraButton` tones, `SynaraSegmentedControl`, `PasswordInput`, `ConfirmDialog`, `InlineMessage`, `Primary.Main` `:focus-visible` ring, status-vs-action separation, and destructive confirmation rules.
- **Settings-specific primitives:** `SettingTile`, `SettingsSection`, `SettingsSelectButton`, settings search/reveal (`data-setting-title`), and Settings inventory/search contracts.
- **Toolbars & calm app chrome:** Room headers, composers, thread panels, and message hover rails intentionally use quiet icon chrome (`quietActionButton` / `quietInteractiveSurface`). Extending this language app-wide audits focus rings, hit targets, contrast, and destructive confirmations without adding borders to toolbar icon buttons.
