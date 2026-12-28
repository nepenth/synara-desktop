# ADR 0006: Unified Interface Design System, Spacing Grid, and Interactive Control Architecture

Originally accepted: 2026-12-27.

Last reviewed: 2026-12-27.

Status: Accepted

## Context

Synara’s desktop and iOS interfaces grew with quiet, low-contrast visual chrome intended to keep reading surfaces calm during long sessions, alongside ad-hoc spacing values (`3px`, `5px`, `6px`, `7px`, `10px`, `14px`, `22px`), inconsistent responsive breakpoints (`720px` vs. `750px`), and mixed control treatments across sibling screens:

- Editable text fields rendered with flat grey fills on light cards (reading visually as disabled) and near-card-luminance fills on dark cards.
- Secondary row actions (`Upload`, `Copy`, `Edit`, `Refresh`, `Reset`) and value pickers (`Date format`, `Recent activity window`, `Light/Dark theme`) relied on faint hairlines or hover-only fills, forcing users to probe with the pointer to discover what could be changed.
- Multi-option controls mixed borderless text buttons, bordered chips, custom CSS toggles, and dropdowns across neighboring rows, and toggled checkmarks caused horizontal jitter.
- Disabled controls looked nearly identical to active secondary controls, hiding whether a form or option was ready to use.
- Dense form rows (such as `Account › Profile › Status`) squeezed multiple inputs and buttons onto one line, causing placeholder clipping and mismatched heights.

Before extending a visual audit across the entire application (timelines, composers, modals, room/space headers, dashboards/inspectors, navigation, and onboarding), Synara needs one unified, testable design-system specification covering **spacing**, **grids and adaptive layouts**, **typography**, **surface hierarchy**, **interactive controls**, **save semantics**, and **accessibility** — piloted and visually validated in Settings first.

## Decision

Synara adopts one unified **Interface Design System** built on seven non-negotiable pillars.

---

### 1. One Unified Spacing & Radius Scale (4px Atomic Unit · 8px Macro Rhythm)

Synara uses **one single spacing scale** across Desktop and iOS. Mixing competing spacing scales (or introducing arbitrary `3px`, `5px`, `6px`, `7px`, `10px`, `14px`, `18px`, `22px` spacing values) is prohibited.

| Token (Desktop CSS) | Token (iOS Swift) | Value | Role |
| :--- | :--- | :--- | :--- |
| `--synara-space-1` | `SynaraSpacing.xSmall` | `4px` (`0.25rem`) | Micro rhythm: icon-to-label gap, field label to input, segmented track padding |
| `--synara-space-2` | `SynaraSpacing.small` | `8px` (`0.5rem`) | Compact rhythm: sibling buttons, chip gaps, tight inline pairs |
| `--synara-space-3` | `SynaraSpacing.medium` | `12px` (`0.75rem`) | Control interior: button/input horizontal padding, list row spacing |
| `--synara-space-4` | `SynaraSpacing.large` | `16px` (`1rem`) | Standard container padding: section card padding, form field vertical stack |
| `--synara-space-5` | — | `20px` (`1.25rem`) | Transitional compact padding/badge step (4px multiple; aligns with existing `S500` tokens) |
| `--synara-space-6` | `SynaraSpacing.xLarge` | `24px` (`1.5rem`) | Section rhythm: spacing between sections, dialog padding, desktop grid gutters |
| `--synara-space-8` | `SynaraSpacing.xxLarge` | `32px` (`2rem`) | Macro rhythm: wide-screen outer margins, major workspace group separation |
| `--synara-space-10` | — | `40px` (`2.5rem`) | Standard desktop form control height & large macro blocks |
| `--synara-space-12` | `SynaraSpacing.xxxLarge` | `48px` (`3rem`) | Page-bottom clearance & comfortable touch target envelope (`≥44pt` on iOS) |
| `--synara-space-16` | — | `64px` (`4rem`) | Expressive page/hero whitespace |

- **Optical & platform exceptions:** `1px` and `2px` are reserved for borders, focus rings, focus offsets, badge rings, hairline-tight nav clusters, and OS window-chrome control clusters — never arbitrary mid-scale layout padding (`3/5/6/7/10/14/18/22px`). Named optical exceptions on mobile (message bubble grouping radius, unread gutter hairline, fractional avatar squircle radius, and floating capsule/glass composer pill) must be documented as explicit tokens rather than ad-hoc literals.
- **Gestalt containment rule:** External whitespace separating sibling groups MUST be `≥` internal whitespace inside each group (`4px` label-to-field `<` `12–16px` field-to-field `<` `24px` section-to-section).
- **Unified radius scale (locked to 4px grid):** `--synara-radius-sm: 4px` (micro tags), `--synara-radius-md: 8px` (inputs, push-buttons, value pickers, active segment thumb), `--synara-radius-lg: 12px` (section cards, segmented tracks, specimen cards, dialogs), `--synara-radius-pill: 9999px` (switches, input chips, status pills, floating capsule composers, circular avatars).

---

### 2. Responsive Breakpoints, Adaptive Layouts, and Multi-Column Grids

Layouts adapt continuously across five canonical window size classes (measured in effective zoomed CSS pixels on Desktop and horizontal size classes / points on iOS):

| Size Class | Width Range | Canonical Panes | Grid Columns | Margin | Gutter |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Compact** | `< 600px` | 1 pane (single column, stacked sheets) | 4 | `16px` | `16px` |
| **Medium** | `600px – 839px` | 1–2 panes (collapsible nav / supporting pane below) | 8 | `24px` | `16px` |
| **Expanded** | `840px – 1199px` | 2 panes (List-Detail or Primary + Supporting Pane) | 12 (or 24 dense) | `24px` | `24px` |
| **Large** | `1200px – 1599px` | 2–3 panes (Nav + List + Detail / Inspector) | 12 (or 24 dense) | `32px` | `24px` |
| **Extra-Large** | `≥ 1600px` | Multi-pane with capped centered reading columns | 12 (or 24 dense) | `32px` | `24px` |

- **Canonical pane ergonomics:**
  - Single-column **reading and settings forms** cap at **`720px`** and center cleanly so ultra-wide displays never produce unreadable line lengths. Data-dense working lists and directories (such as Inbox, Approvals, Explore, and Space Lobby) may use a wider working measure (`960–1000px`) where scan density benefits from multi-column or tabular width.
  - Supporting panes use per-pane ergonomic minima suited to their content (e.g. `~266px` compact member lists, `360–420px` notes/threads/details honoring persisted user resize widths, up to `~560px` for message search results) and collapse to overlays/sheets on narrow windows.
  - Setting rows wrap their trailing control cleanly below the label/description whenever the host container narrows below **`720px`** (or at high desktop zoom).
- **24-column dense grid for dashboards & asset pickers:** Data-dense diagnostics, theme specimen galleries, and overview dashboards subdivide cleanly on a 24-column grid with at most **4 primary content cards per horizontal row** and responsive 8px-scale gutters (`8px` → `16px` → `24px`).

---

### 3. Typography System (Productive vs. Expressive Sets)

Typography prioritizes clarity, native platform legibility (`--font-secondary` for UI, `--font-mono` for Matrix IDs, session IDs, fingerprints, shortcuts, and hex codes), and a strict 4px line-height rhythm:

- **Productive set** (Settings, forms, timelines, room lists, inspectors — compact, high-scannability):
  - **Caption / Group label:** `11–12px / 16px`, `W600`, subtle uppercase tracking (`0.06em`) for navigation group headers.
  - **Supporting / Metadata:** `12px / 16px`, `W400`, `--synara-content-secondary` for row descriptions, helper text, and timestamps.
  - **Control label:** `13–14px / 20px`, `W500–W600` (`B300`/`B400`) for buttons, tabs, segmented options, and form field labels.
  - **Body / Row title:** `14px / 20px`, `W400–W500` (`T300`) for primary setting titles, input text, and messages.
  - **Section heading:** `15–16px / 24px`, `W600` for grouped card headers.
  - **Page heading:** `20–24px / 28–32px`, `W600` for page and dialog titles.
- **Expressive set** (Onboarding, Welcome, About hero, empty states): larger display headings (`28–36px / 36–44px`) paired with `24–32px` macro whitespace.
- **Tabular & selectable metadata:** Numeric counters, timestamps, and diagnostic tables use tabular numerals; copyable technical identifiers (`Matrix ID`, `Session ID`, fingerprints) enable direct text selection.

---

### 4. Surface Hierarchy & Interactive Boundary Contrast

Interactive boundaries and passive structural dividers MUST NEVER share the same low-contrast token:

- **Decorative dividers (`--synara-card-border`):** Low-contrast hairline reserved strictly for non-interactive section cards and row separators.
- **Interactive data boundaries (`--synara-control-outline`):** Mandatory **≥ 3:1 non-text contrast** against the card surface in both Light and Dark themes.
- **Four-plane surface ladder** (separating *where values live* from *what triggers an action*):

| Plane | Role | Light Theme | Dark Theme |
| :--- | :--- | :--- | :--- |
| **Canvas** | Page reading backdrop | Cool neutral backdrop | Deep obsidian backdrop |
| **Card** | Grouped section container | Soft off-white card + quiet divider hairline | Stepped slate card + quiet divider hairline |
| **Input Well** | Text fields, passwords, textareas, value pickers (*holds a value*) | **Pure white (`#FFFFFF`)** inset well + ≥ 3:1 `--synara-control-outline` | **Deeply recessed dark well** (`--synara-well-background`) + ≥ 3:1 `--synara-control-outline` |
| **Push-Button** | Tonal row & secondary actions (*triggers an action*) | **Elevated crisp push-button** (`#FFFFFF` / subtle tint) + refined button border + Level-1 contact shadow | **Lifted slate push-button** above card + refined button border + top specular hairline highlight |

- **Quiet chrome exception (toolbars & calm app chrome):** Room headers, composer formatting toolbars, message hover rails, navigation rows, Settings close/back controls, overflow `…` triggers, and low-priority footer/hero links intentionally stay visually quiet at rest (`fill="None"` / quiet action surfaces with no resting border or shadow, non-body color, hover/press state layer, and a crisp `:focus-visible` ring). Never box calm toolbar icon buttons with resting outlines or shadows.

---

### 5. Canonical Control Taxonomy, State Layers & Role Safety

- **Primary Action (Filled):** Solid `Primary` fill with `OnMain` contrast label. Reserved strictly for the preferred CTA or active dirty-form submit (`Start Live Voice`, `Enable`, dirty `Save`). **Never assign the Primary role to a destructive action.**
- **Secondary / Row Action (Elevated Tonal Push-Button):** Distinct pressable plane (`--synara-control-button-bg`), resting shadow/highlight, optional compact leading icon (`16px`, optically quieter at `~0.82` opacity) only where it speeds scanning.
- **Destructive Action (Critical Tonal in-page · Critical Solid inside `ConfirmDialog`):** In-page destructive triggers (`Clear token`, `Remove`, `Reset identity`, `End call`) use a Critical-tinted container with high-contrast critical label and critical-mixed outline. Which actions use immediate Undo vs. confirmation follows the shared **Destructive Action & Undo Table** in [ADR 0007 §3](0007-holistic-ux-interaction-architecture.md#3-shared-destructive-action--undo-table-plus-mandatory-lifecycle-states): Tier B (hard-to-undo/disruptive) and Tier C (irreversible/high-blast-radius) actions require confirmation via the shared confirmation dialog (`ConfirmDialog` / `.confirmationDialog`), where **`Cancel` takes initial keyboard focus** and the final irreversible commit button inside the dialog uses **Critical Solid** fill for unmistakable visual weight.
- **Value Pop-Up Picker (4+ mutually exclusive options or wide labels):** On Desktop, Input Well surface with ≥ 3:1 interactive outline, comfortable minimum width (`160px`), `36px` height, and a trailing **up/down dual chevron (`ArrowUpDown`)** to distinguish value pickers from downward command menus; open menus show an explicit active checkmark. On mobile, use native menu pickers with visible labels rather than custom chevrons.
- **Segmented Selector (2–3 exclusive options):** Connected recessed track (`4px` inset, `12px` radius, ≥ 3:1 outline), equal-width balanced segments where labels are concise (`≤ 12` chars), **accent-tinted active thumb (`8px` radius) + leading checkmark (`✓`)**, **zero horizontal width jitter on switch** (via stacked sizer cell), and Arrow / Home / End keyboard navigation.
- **Switch (immediate boolean):** Always `Primary` accent when enabled; off-state track carries a ≥ 3:1 interactive outline.
- **Outlined Text / Password Field:** Always sits in the Input Well plane with ≥ 3:1 resting outline, snaps to a **2px `Primary` border** on focus (zero layout shift), never prepopulates password fields, uses appropriate mobile keyboards (`email`, `URL`, `number`), and uses a built-in visibility toggle for secrets (`PasswordInput`). Prefer pickers over manual typing where feasible.
- **Removable Input Chip:** Tonal pill with ≥ 3:1 interactive outline, explicit trailing `×` remove affordance (or borderless `Remove` button + swipe action on iOS), and full accessible label. Static status badges MUST render as non-interactive elements (`as="span"` on desktop).
- **State Layers & Disabled Clarity:**
  - **Hover:** Visible ~8% state-layer shift, border step-up (`--synara-control-outline-hover`), and push-button hover elevation.
  - **Pressed:** ~12% state-layer shift and collapsed shadow.
  - **Focus (`:focus-visible`):** `2px solid Primary` ring with `2px` offset (`2px Primary` inset border + soft halo on fields).
  - **Disabled:** Drops to ~42–45% content opacity, flat muted fill, faint hairline border (`--synara-control-outline-disabled`), zero shadow, `cursor: not-allowed`.
- **Same-Size Companion Actions & Accessible Touch Targets:** Distinguish preferred vs. secondary actions side-by-side by **style/fill, never mismatched button heights**. Form submit buttons within a card share a uniform `40px` height matching `40px` inputs; compact in-row triggers sit at `32–36px` consistently within their row; mobile interactive controls provide a `≥ 44pt` touch hit-target envelope (preserving compact visual pills inside a 44pt hit area where list density requires it).

---

### 6. Save Semantics Contract

- **Immediate-apply by default:** Switches, segmented selectors, and value pop-up pickers persist immediately upon interaction; failed writes roll back cleanly and report inline via `InlineMessage`.
- **Explicit Save strictly for validated multi-field or server-roundtrip forms:** Display Name, Profile Status, Password, Keyboard Shortcuts, and Live Voice configuration remain clearly disabled when clean and promote to **Filled Primary** as soon as valid unsaved changes exist.
- **Blur + Enter commit for compact scalar fields:** Custom font families and page zoom commit on `Enter` and `onBlur`, restoring the last saved value on `Escape`.

---

### 7. System Accessibility Matrix

Every surface adopting this design system MUST pass all four OS accessibility modes:
- **Differentiate Without Color:** Never communicate selection, status, error, or destructive danger through color alone; pair color with a glyph (`✓`, warning icon, destructive icon), shape/outline change, or text label.
- **Increase Contrast (`prefers-contrast: more` / increased contrast environments):** Supply explicit increased-contrast overrides for interactive outlines, input wells, and push-button surfaces in both Light and Dark themes so dark-mode + increased-contrast never clash.
- **Reduce Motion & Reduce Transparency:** Disable sliding-thumb animations and hover/focus transitions under `prefers-reduced-motion: reduce`; keep surfaces opaque under `prefers-reduced-transparency: reduce`.
- **Zoom & Dynamic Type:** Preserve readable wrapping with zero truncation or overlap up to **200% desktop zoom** and **iOS Accessibility Large** text sizes.

---

## Must not

- Mix spacing scales or introduce arbitrary off-grid spacing values (`3px`, `5px`, `6px`, `7px`, `10px`, `14px`, `18px`, `22px`) in component layout.
- Use low-contrast decorative card borders (`--synara-card-border`) as the sole resting boundary of editable inputs, value pickers, or secondary buttons.
- Assign the Primary Filled button role to any destructive action.
- Render editable text fields in Light mode with flat disabled-looking grey fills.
- Allow segmented controls to shift horizontally when switching selection.
- Use `fill="None"` borderless buttons or clickable `<Chip>` elements for in-row actions or choice selectors.
- Render non-interactive status chips as `<button>` elements.
- Rely on color alone to distinguish selected, error, or destructive states.
- Trigger Tier B (hard-to-undo/disruptive) or Tier C (irreversible/high-blast-radius) actions from [ADR 0007 §3](0007-holistic-ux-interaction-architecture.md#3-shared-destructive-action--undo-table-plus-mandatory-lifecycle-states) without a confirmation dialog (`Cancel` taking initial focus); conversely, never add unnecessary modal confirmations to Tier A reversible actions that belong on immediate Undo.
- Break Settings search-index parity, inventory contracts, or system accessibility modes.

## Rollout Plan

1. **Draft & Pilot (Complete):** Applied the unified 4px/8px scale, surface ladder, control primitives, and layout polish across App Settings and Room/Space Settings on Desktop (plus aligned iOS native Settings), verified by automated guardrails and Light/Dark visual review.
2. **App-Wide Alignment (Beta Complete):** Migrated remaining surfaces (safety/accessibility sweep, auth, shell/navigation, timelines, composers, side panels, viewers, Live Voice, inbox/explore/lobby, approvals, modals, and app-wide CI guardrails) per [docs/ux-audit/adr-0006-app-wide-beta-plan.md](../ux-audit/adr-0006-app-wide-beta-plan.md).
3. **Joint Acceptance (Complete):** Accepted alongside [ADR 0007](0007-holistic-ux-interaction-architecture.md) on `2026-12-27` following 100% end-to-end holistic UX remediation, permanent Desktop and iOS CI guardrails, and live compiled-app review.

## Related documents

- [ADR 0004: Rust and Platform Ownership Boundaries](0004-rust-language-boundaries.md)
- [ADR 0007: Holistic UX Philosophy, Interaction Architecture, and End-to-End Surface Patterns](0007-holistic-ux-interaction-architecture.md)
- [Settings design language reference](../settings-design-language.md)
- [Settings information architecture](../settings-information-architecture.md)
