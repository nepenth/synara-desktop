# ADR 0006 App-Wide Alignment Audit & Beta Rollout Plan (Desktop + iOS)

**Status:** Planning & Audit Complete (no new builds run yet; awaiting disk-space clearance and Beta kickoff approval)
**Target Specification:** [ADR 0006: Unified Interface Design System, Spacing Grid, and Interactive Control Architecture](../adr/0006-interactive-control-design-language.md)
**Audit Date:** 2026-12-26
**Scope:** Exhaustive screen-by-screen review of **1,223 Desktop TS/TSX files** (13 domains) and **167 iOS Swift files** (9 domains).

---

## Executive Summary & Quantitative Baseline

Following the ADR 0006 pilot in Desktop and iOS Settings, we audited every remaining screen, modal, drawer, popover, and shared UI primitive across both clients against all seven pillars of ADR 0006:

1. **Pillar 1:** One Unified Spacing & Radius Scale (`4px` atomic / `8px` macro: `4, 8, 12, 16, 24, 32, 40, 48, 64`; radii `4 / 8 / 12 / 9999px`; zero off-grid `3, 5, 6, 7, 9, 10, 11, 14, 18, 22px` layout values; `1px`/`2px` strictly hairlines/focus offsets).
2. **Pillar 2:** Five Adaptive Window Size Classes (`<600`, `600–839`, `840–1199`, `1200–1599`, `≥1600`), `720px` capped reading/settings column, `360px`/`412px` supporting panes, and 24-column dense grids.
3. **Pillar 3:** Productive vs. Expressive Typography on a 4px line-height rhythm, full Dynamic Type scaling on iOS, tabular numerals, and selectable monospace technical IDs.
4. **Pillar 4:** Four-Plane Surface Ladder (Canvas → Card → Input Well vs. Elevated Push-Button) with ≥3:1 resting interactive outlines (`--synara-control-outline`).
5. **Pillar 5:** Canonical Control Taxonomy & Role Safety (Primary never on destructive, elevated tonal push-buttons, Critical Tonal + `ConfirmDialog` with `Cancel` initial focus, `ArrowUpDown` value pop-up pickers, zero-jitter `SynaraSegmentedControl` with leading `✓`, `Primary` switches, outlined inputs/passwords with show/hide, removable chips vs. `as="span"` static badges, same-size companion buttons, ≥44pt iOS touch targets).
6. **Pillar 6:** Save Semantics Contract (immediate-apply with rollback on error; explicit Save disabled when clean and promoted to Filled Primary when dirty; blur+Enter with Escape revert for scalar fields).
7. **Pillar 7:** System Accessibility Matrix (Differentiate Without Color, explicit Light & Dark Increase Contrast, Reduce Motion & Reduce Transparency, 200% Desktop Zoom / iOS Accessibility Large, complete labels & focus traps).

### Baseline Metrics Captured

| Metric | Desktop (`synara/src/app/`) | iOS (`synara-ios/Synara/`) | Beta Target |
| :--- | :---: | :---: | :---: |
| Source files scanned | 1,223 TS/TSX | 167 Swift | 100% covered |
| Off-grid layout spacing/radius values | 178 (173 `toRem` + 5 `px`) across 23 domains | 48 across 6 files + 3 core `SynaraRadius` tokens (`6, 8, 22`) | **0** |
| Borderless `fill="None"` / `.borderless` action buttons | 44 across 13 domains | 7 across 3 files (where non-Form/ambiguous) | **0** (except quiet chrome / native Form rows) |
| Clickable `<Chip onClick>` as buttons/pickers/tabs | 72 across 17 domains | N/A (`SynaraFilterChip` 32pt / custom `modeButton`) | **0** (removable input chips only) |
| Static `<Chip>` missing `as="span"` | 5 screens (`Later`, `Lobby`, `AdditionalCreatorInput`, `RoomNotesPanel`, `RoomPinMenu`) | N/A | **0** |
| Non-`Primary` `<Switch>` | 1 (`RoomPublish.tsx:65`) | 0 | **0** |
| Keyboard-unreachable `IconButton tabIndex={-1}` | 2 (`PasswordLoginForm.tsx:110`, `SpaceSwitcher.tsx:211`) | N/A | **0** |
| Hardcoded fixed-size fonts breaking Dynamic Type | Fractional sizes (`10.5–13.5px`, `fontWeight: 550/650`) | **70** `.font(.system(size:))` across 12 files | **0** |
| Sub-44pt iOS interactive touch targets | N/A | **20+** shared & feature controls (`15–36pt`) | **0** |
| Missing `ConfirmDialog` / missing `Cancel` / wrong focus on destructive/high-risk actions | 12+ flows | 2 flows (`Confirm approve always` prominent red; `InviteRoomListRow` Decline) | **0** |
| Files checking `prefers-contrast` / `colorSchemeContrast` | 17 | 1 | All surface & control tokens |
| Files checking `accessibilityDifferentiateWithoutColor` | Color-only cues across 12+ surfaces | **0** | All status, presence, swatch & selection controls |
| `prefers-reduced-transparency` / `accessibilityReduceTransparency` | 2 files (`index.css` has 0) | `synaraChromeGlass` + `.ultraThinMaterial` unguarded | 100% of glass/blur/translucent surfaces |

---

## Part I — Systemic Root Causes (Fix Once, Heal Everywhere)

Fixing these shared foundations in **Phase 0** eliminates ~60% of downstream screen drift automatically.

### Desktop Shared Foundations
1. **Promote ADR 0006 surface tokens globally beyond Settings** (`synara/src/index.css`, `synara/src/app/styles/Depth.css.ts`):
   - `recessedWell` (`Depth.css.ts:42-51`) currently uses flat grey `--synara-well-background` in Light mode and low-contrast `--synara-well-border` (`<3:1`). Create a distinct **interactive input-well recipe** using `--synara-control-field-bg` (`#FFFFFF` Light / deeply recessed Dark) + `--synara-control-outline` (`>=3:1`) + 2px Primary `:focus-within` border + muted disabled state, while keeping `recessedWell` only for non-interactive structural wells.
   - Add global `@media (prefers-reduced-transparency: reduce)` overrides to `synara/src/index.css` (currently 0 rules) and add `prefers-contrast: more` to `ContainerColor.css.ts`.
2. **Complete `SynaraButton` alignment** (`synara/src/app/components/ui/SynaraButton.css.ts`):
   - Add resting `--synara-control-button-shadow` and hover `--synara-control-button-shadow-hover` to `secondary` push-buttons (updating the legacy `boxShadow: 'none'` check in `quietDepthSourceGuard.test.ts` to enforce ADR 0006's shadow tokens instead of banning resting contact shadows).
   - Upgrade `critical` tone from `transparent` + `--synara-card-border` to Critical Tonal container + critical-mixed `--synara-control-outline`.
   - Upgrade disabled state from `opacity: 0.48` alone to `--synara-control-tonal-disabled-bg` + `--synara-control-outline-disabled`.
   - Add canonical `36px` in-row trigger size alongside `40px` form-submit size.
3. **Retire `SlidingChipRow`** (`synara/src/app/components/ui/SlidingChipRow.tsx/.css.ts`):
   - Codifies clickable `<Chip role="radio" variant="Success">` choice selectors — directly prohibited by ADR 0006 Pillar 5. Migrate consumers (`RoomSharedPanel`) to `SynaraSegmentedControl` (2–3 options) or Value Pop-Up Pickers (4+ options), and remove `SlidingChipRow`.
4. **Canonical 5-Class Breakpoints & Pane Widths** (`synara/src/app/hooks/useScreenSize.ts`, `synara/src/app/components/page/style.css.ts`, `synara/src/app/features/room/RoomSidePanel.tsx`):
   - Replace legacy `MOBILE_BREAKPOINT = 750` and `TABLET_BREAKPOINT = 1124` with ADR 0006's five classes (`Compact <600`, `Medium 600–839`, `Expanded 840–1199`, `Large 1200–1599`, `Extra-Large ≥1600`).
   - Snap `PageContentCenter` (`style.css.ts:276`) from `964px` to `720px` for single-column reading/form screens; snap `PageHeader`/`PageNavHeader` (`:171,220`) from `46px` to `48px` (or `44px` on 4px grid); snap `PageNavDivider` (`:132-135`) off `5/10/3px` onto `4/8px`.
   - Fix `PageHero` (`Page.tsx:419-426`) invalid `<p>`-inside-`<h2>` markup.
   - Snap all `RoomSidePanel` supporting panes (`shared`, `notes`, `pins`, `search`, `threads`, `widgets`, `MembersDrawer`) from `266/380/420/560px` to canonical `360px` / `412px` defaults.
5. **Upgrade `ConfirmDialog` & `ToastHost`** (`components/confirm-dialog/ConfirmDialog.tsx/.css.ts`, `components/toast/ToastHost.tsx`):
   - Increase dialog padding from `16px` (`S400`) to `24px` (`--synara-space-6`); apply elevated push-button styling to `Cancel` and Critical Tonal to destructive confirm (and ensure `Cancel` always receives initial focus).
   - Add semantic `tone: 'success' | 'info' | 'warning' | 'critical'` to `ToastHost` so failure toasts in Live Voice and elsewhere stop showing `Icons.Check` (`ToastHost.tsx:73`).
6. **Upgrade `SynaraSegmentedControl` disabled track** (`SynaraSegmentedControl.css.ts`):
   - Dampen the outer `Track` border to `--synara-control-outline-disabled` when `disabled={true}`.

### iOS Shared Foundations
1. **Fix `SynaraRadius` off-grid tokens** (`SharedUI/SynaraDesign.swift:938-943`):
   - `small`: `6` → `4`; `card`: `8` → `12`; `composer`: `22` → `12` (or capsule pill); remove `unreadMarkerWidth = 3` (`:685`) and `SynaraMessageBubble` `groupedRadius = 6` (`:297`).
2. **Add ADR 0006 4-Plane Surface & Accessibility Tokens** (`SharedUI/SynaraDesign.swift:165-292, 1317-1323`):
   - Add `controlOutline` (≥3:1 Light & Dark), `inputWell` (pure white Light / deeply recessed Dark), `pushButton` (elevated surface + border/shadow), and `disabledControl` tokens.
   - Update `SynaraThemeRamp.tokens` to strengthen `separator`, `mutedControl`, and `controlOutline` when `colorSchemeContrast == .increased`.
   - Gate `synaraChromeGlass(in:interactive:)` (`:1317-1323`) on `@Environment(\.accessibilityReduceTransparency)` with an opaque `SynaraColor.elevatedSurface` + border fallback.
3. **Wire `SynaraMetrics.readableSettingsWidth` (`720pt`) & iPad Supporting Panes** (`App/SynaraCanvasLayout.swift`, `Features/SettingsView.swift`):
   - Currently dead code (`SynaraDesign.swift:694`, 0 usages). Apply centered `maxWidth: 720` across `SynaraSettingsCanvas`, `SynaraSettingsChrome`, Auth `Form`s, and `GeneralLiveVoiceSheet` on iPad regular/large widths.
   - Add optional `360pt`/`412pt` trailing inspector column support in `SynaraConversationCanvas` on Expanded/Large iPad widths for Room Details, Threads, Members, Notes, Shared, and Search.
4. **Fix Shared Sub-44pt Controls & Differentiate Without Color**:
   - `SynaraToolbarIconButton` (`28×28` → `minWidth: 44, minHeight: 44`), `SynaraFilterChip` (`minHeight: 32` → `44`, add ≥3:1 outline + active `checkmark` glyph), `SynaraCompactBorderedButtonStyle` (add ≥3:1 outline + opaque fallback).
   - `SynaraPresenceDot` (`SynaraRoomAvatar.swift:67-90`): add distinct shapes/glyphs for Online vs. Away vs. Offline under `accessibilityDifferentiateWithoutColor`.
5. **Dynamic Type & Monospace Sweep**:
   - Eliminate all **70** `.font(.system(size: ...))` calls in favor of `SynaraTypography` / `@ScaledMetric`; standardize Matrix IDs, Device IDs, Room IDs, and fingerprints on `SynaraTypography.monoBody` + `.textSelection(.enabled)` and counters/timestamps on `.monospacedDigit()`.

---

## Part II — Exhaustive Desktop Screen-by-Screen Audit

### Domain 1: Authentication & Onboarding (`synara/src/app/pages/auth/`)
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `AuthLayout.tsx`, `styles.css.ts` | P1 | P1, P2, P3, P7 | Inline `marginTop/Bottom: 6` (`AuthLayout.tsx:190`); `ServerStatusDot` `7px` (`styles.css.ts:181-182`); `AuthCard` `16px` radius (`:134`); off-scale `gap: 72px`, `28px`/`20px` padding (`:51,152,154`); non-canonical `920px`/`480px` breakpoints (`:4,154`); `12.5px`/`17px` fonts & `52.8px` line-height (`:89-91,102,169`); color-only `AuthNotice` missing warning icon (`AuthLayout.tsx:180-184`); unstyled `ServerStatusRetry` missing `:focus-visible` (`styles.css.ts:188-199`). |
| `ServerPicker.tsx` | P1 | P4, P5, P7 | Flat-grey `Surface` input lacking ≥3:1 outline (`:89`); trigger uses `ChevronBottom` + `aria-pressed` instead of `ArrowUpDown` + `aria-haspopup="menu"`/`aria-expanded` (`:139-146`); `ArrowDown` closes menu instead of opening/navigating (`:57-60`); open menu items lack active `Icons.Check` (`:120-128`). |
| `login/Login.tsx`, `PasswordLoginForm.tsx`, `OAuthLoginSection.tsx` | **P0** | P3, P4, P5, P7 | **P0:** `IconButton aria-label="Username hint"` has `tabIndex={-1}` (`PasswordLoginForm.tsx:110`); Local Store Recovery dialog (`:389-478`) bypasses `ConfirmDialog`, sets `initialFocus: false`, puts Solid Critical `Archive and Rebuild` before `Cancel`, and omits `htmlFor` on confirmation label (`:419`). **P1:** Color-only unsupported login error lacking icon/`role="alert"` (`Login.tsx:56`); flat inputs & soft buttons (`PasswordLoginForm.tsx:266,287,335,351,422,466`, `OAuthLoginSection.tsx:96`). **P2:** `Diagnostic code` not `--font-mono` (`:321-323,447-449`). |
| `register/Register.tsx`, `PasswordRegisterForm.tsx` | **P0** | P4, P5, P7 | **P0:** Password mismatch turns text red only with silent submit failure (`PasswordRegisterForm.tsx:287,401`); unlabeled Terms `<Checkbox>` (`:436`). **P1:** Color-only errors lacking icon/`role="alert"` (`Register.tsx:59,81,86,91,102`); inconsistent heading semantics (`:46,56,73`); flat inputs (`PasswordRegisterForm.tsx:346,367,395,414,429,465`). |
| `reset-password/ResetPassword.tsx`, `PasswordResetForm.tsx` | **P0** | P5, P7 | **P0:** All 3 `<Text as="label">` elements unassociated (`PasswordResetForm.tsx:267-312`); color-only mismatch + silent return (`:214,309`); `ResetPasswordComplete` (`:56`) & `EmailVerifyDialog` (`:92`) lack headings → unnamed dialogs. **P1:** Non-destructive `Cancel` styled `variant="Critical" fill="None"` (`:116`); color-only error (`:99-103`). |

### Domain 2: App Shell, Titlebar & Primary Navigation
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `SyncStatus.tsx`, `ConnectionBeam.tsx/.css.ts`, `WelcomePage.tsx`, `DesktopTitleBar.css.ts` | **P0** | P1, P3, P7 | **P0:** `SyncStatus.tsx:74-96` banners omit `role="alert"`/`role="status"` and warning icons. **P1:** `DesktopTitleBar.css.ts:11,25` uses `gap: 2px` and `height: 46px`. **P2:** `WelcomePage.tsx:50` under-scaled `H3` vs Expressive set; `ConnectionBeam` reduced-motion relies on red vs green color alone (`ConnectionBeam.css.ts:35-69`). |
| `features/nav-pane/` (`NavPane.css.ts`, `NavPaneHeader.tsx`, `AccountMenu.tsx`, `ManageSpacesDialog.tsx`, `SpaceSwitcher.tsx`) | **P0** | P1, P4, P5, P6, P7 | **P0:** `SpaceSwitcher.tsx:211` options `<IconButton>` uses `tabIndex={-1}`. **P1:** Off-grid values in `NavPane.css.ts` (`22×22px`, `6px` radius, `-3px`, `5px`, `7px`, `18px`/`14px` line-height, `9/10px` padding, `2px` gap, `10px` dot; `NavPaneHeader` `offset={6}`); borderless flat inputs in `AccountMenu.tsx:145-167`, `ManageSpacesDialog.tsx:108,387`, `SpaceSwitcher.tsx:520`; `fill="None"` buttons in `AccountMenu.tsx:174` & `ManageSpacesDialog.tsx:298`; `AccountMenu.tsx:184` `Save` enabled when clean; `ManageSpacesDialog.tsx:368` native `<select>` lacks ≥3:1 outline/36px height/`ArrowUpDown`; `FolderNameField` (`:103-124`) lacks `Escape` revert; color-only Online vs Away dot (`NavPane.css.ts:389-397`). |
| `components/nav/styles.css.ts`, `features/room-nav/`, `features/room-folders/` | P1 | P1, P4, P5, P7 | `NavSearchField` (`nav/styles.css.ts:355-363,401`) uses `7px` radius, `18px` line-height, `5px` shortcut padding, low-contrast `--synara-well-border`; `room-nav/styles.css.ts:37,55,76,86` (`3px`/`18px`); `RoomNavItem.tsx:265,294` plain unstyled error `<Text>` lacking `role="alert"`/icon (`:579` `alignOffset={-5}`); `RoomFolderDialogs.tsx:83` borderless flat input; `RoomFolderMenuItem.tsx:79,173` & `RoomFolderSectionHeader.tsx:209` (`offset={5}`, color-only errors). |

### Domain 3: Home, Inbox (`Invites`, `Later`, `Notifications`), Explore, Search & What's New
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `pages/client/home/Home.tsx` | P1 | P1, P5, P7 | Options button uses `aria-pressed` instead of `aria-haspopup="menu"`/`aria-expanded` (`:293`); `HomeEmpty` primary CTA "Create room" uses grey `Secondary` instead of Filled `Primary` (`:347-357`); `SynaraMark size={22}` & `offset={6}` (`:273,304,314`). |
| `pages/client/inbox/Invites.tsx` | **P0** | P2, P5, P7 | **P0:** Public `Decline All` (`:415`, clickable `<Chip>`), Spam `Decline All` (`:530`, Solid Critical), and `Block All` (`:550`) execute irreversible bulk actions with **NO `ConfirmDialog`**; clickable topic `<Text>` lacks `role="button"` & focus ring (`:175-182`). **P1:** `InviteFilters` (`:290-335`) uses clickable `<Chip>` tabs with jittering `Check` icon instead of `SynaraSegmentedControl`; color-only errors (`:84,204,213`). **P2:** Non-canonical `548px` breakpoint (`:56`). |
| `pages/client/inbox/Later.tsx` | **P0** | P4, P5, P7 | **P0:** 3 static status `<Chip>` badges omit `as="span"` (`:161-190`); `Clear completed` (`:371-379`) is `fill="None"` and permanently clears with **NO `ConfirmDialog`**. **P1:** 5 in-row `fill="None"` buttons (`:203-246`); raw unstyled `<input type="datetime-local">` (`:263-268`); active/done toggle should be `SynaraSegmentedControl` (`:358-370`); color-only errors (`:277,390`). |
| `pages/client/inbox/Notifications.tsx` | P1 | P5, P7 | Clickable `<Chip>` buttons for `Notify`, `Mark as read`, `Open` (`:431-452,530-538`); jittering `<Chip>` filter tabs (`:728-747`) instead of `SynaraSegmentedControl`; color-only error (`:458`). |
| `pages/client/explore/` (`Explore.tsx`, `Server.tsx`, `style.css.ts`) & `RoomCard.tsx` | **P0** | P2, P4, P5, P7 | **P0:** `RoomCardTopic` (`RoomCard.tsx:211`) clickable `<Text>` lacks `role="button"`/focus ring; `ErrorDialog` (`:113-122`) has no heading (`aria-labelledby`) and color-only error. **P1:** Borderless flat inputs (`Explore.tsx:112`, `Server.tsx:120`); `AddServer` `View` CTA uses `Secondary Soft` (`Explore.tsx:123`); clickable `<Chip>` buttons/pickers/jittering filters (`Server.tsx:133-155,248-259,297-332,366-378,559,612-629`); `fill="None"` pagination (`:692-717`); `Retry` uses Solid Critical (`RoomCard.tsx:255`); red-border-only `PublicRoomsError` (`Server.tsx:655`). **P2:** `498px`/`748px` grid cutoffs (`RoomCard.tsx:41-42`). |
| `features/search/Search.tsx`, `features/whats-new/WhatsNewCard.css.ts` | P1 | P1, P3, P4 | Quick Switcher input lacks Input Well/≥3:1 outline (`Search.tsx:350`), uses `16px` modal radius (`:341`), renders shortcuts in `<b>` instead of `<kbd>`/`--font-mono` (`:516`); `WhatsNewCard.css.ts:13,18` uses `46px` & `-6px`. |

### Domain 4: Space Lobby (`synara/src/app/features/lobby/`)
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `HierarchyItemMenu.tsx`, `Lobby.tsx`, `LobbyHero.tsx`, `RoomItem.tsx/.css.ts`, `SpaceItem.tsx`, `DnD.css.ts` | **P0** | P1, P2, P3, P5, P7 | **P0:** `RemoveMenuItem` (`HierarchyItemMenu.tsx:89-107`) removes rooms/subspaces immediately with **NO `ConfirmDialog`** and no delete icon (`:220` uses `aria-pressed` instead of `aria-haspopup`/`aria-expanded`); static `Reordering` `<Chip>` omits `as="span"` (`Lobby.tsx:508`); clickable topic `<Text>` lacks `role="button"` & focus ring (`LobbyHero.tsx:64-72`, `RoomItem.tsx:248-255`). **P1:** Clickable `<Chip>` buttons & dismissible error banner (`Lobby.tsx:530`, `RoomItem.tsx:95,372`, `SpaceItem.tsx:120,174,215,293,358`); color-only DnD valid/invalid drop targets (`DnD.css.ts:57-66`). **P2:** `2px` layout gap (`RoomItem.css.ts:20`), `14px` target height (`DnD.css.ts:78`), non-mono `roomId` (`RoomItem.tsx:166`), legacy `1124px` drawer gate (`Lobby.tsx:550`). |

### Domain 5: Agent Approvals & Questions
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `features/approvals/Approvals.tsx/.css.ts` | P1 | P2, P4, P5, P7 | Search `<Input size="300" variant="Surface">` (`Approvals.tsx:118-130`) has grey Light fill, low-contrast border, and `32px` height mismatched beside `36px` controls; `fill="None"` `Open message` button (`:227-241`); un-iconified error/incomplete notices (`:154-166`); `1000px` max-width (`Approvals.css.ts:7`) & `12px` Compact margin (`:14`, ADR specifies `16px`). |
| `components/agent-approval/AgentApprovalCard.tsx/.css.ts` | **P0** | P2, P3, P5, P7 | **P0:** Permanent `Confirm approve always` auto-focuses `confirmRef` instead of `Cancel` (`AgentApprovalCard.tsx:83-85,193`). **P1:** Borderless `ghost` `Cancel` beside Primary Confirm (`:183-190`); color-only yellow `ConfirmAlways` warning lacking icon (`:177-182`); hidden `<summary>` disclosure chevron (`AgentApprovalCard.css.ts:62-70`). **P2:** `760px` card vs `720px` `CommandWell`; `17.76px` line-height (`:38`). |
| `components/agent-question/AgentQuestionCard.tsx/.css.ts` | P1 | P1, P2, P4, P5 | `RecommendedBadge` `padding: 0 6px; height: 18px` (`AgentQuestionCard.css.ts:31-32`); `maxWidth: 760px` (`:110`); `Other…` `<Input variant="Background" size="300">` grey Light fill & mismatched height (`:207-225`). |

### Domain 6: Modals, Dialogs, Create Flows, Verification, UIA, Shortcuts & User Profile
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `ConfirmDialog.tsx/.css.ts` | P1 | P1, P4, P5 | `Cancel` uses `Secondary Soft` without push-button elevation; destructive confirm uses Solid `Critical` (`:146-174`); `16px` padding instead of `24px` (`ConfirmDialog.css.ts:14-26`). |
| `InviteUserPrompt.tsx`, `JoinAddressPrompt.tsx` | **P0** | P3, P4, P5, P6, P7 | **P0:** Unassociated form labels (`InviteUserPrompt.tsx:273-286,347-354`; `JoinAddressPrompt.tsx:108-116`); color-only errors omitting `role="alert"`/icon (`InviteUserPrompt.tsx:357`, `JoinAddressPrompt.tsx:118`). **P1:** Borderless flat inputs (`variant="Background"` without `outlined`). **P2:** Matrix examples not `--font-mono`; `Open` enabled when empty. |
| `CreateRoom.tsx`, `CreateSpace.tsx`, `CreateChat.tsx`, `CreateRoomAliasInput.tsx`, `AdditionalCreatorInput.tsx`, `RoomVersionSelector.tsx` | **P0** | P1, P4, P5, P7 | **P0:** Unassociated labels on every text input across all 5 files; static founder `<Chip>` rendered as `<button>` instead of `as="span"` (`AdditionalCreatorInput.tsx:161`). **P1:** Borderless flat `SurfaceVariant` inputs everywhere; clickable `<Chip>` disclosures & menu items (`CreateRoom:229`, `CreateSpace:178`, `RoomVersionSelector:76,96`, `AdditionalCreatorInput:275`); color-only green alias availability (`CreateRoomAliasInput.tsx:90`); `RoomVersionSelector` lacks `ArrowUpDown`, `aria-haspopup`/`aria-expanded`, active checkmark, and uses `offset={5}` (`:52`); founder remove chips lack `aria-label` (`:164-175`); Solid `Success` `Enter` button (`:215`); errors omit `role="alert"`. |
| `IdentityReset.tsx`, `SecretStorage.tsx`, `DeviceVerificationPrompt.tsx`, `NativeDeviceVerification.tsx` | **P0** | P3, P4, P5, P7 | **P0:** `IdentityReset.tsx:130-253` bypasses `ConfirmDialog`, uses `initialFocus: false`, Solid Critical confirm, borderless `fill="None"` action (`:240`), and clean-enabled `Continue`; `SecretStorage.tsx:87-111` unassociated password labels, `Warning`/`Success` submit roles (`:116`), no `ConfirmDialog` on Replace Recovery Key, non-mono `recoveryKey` (`:154`). **P1:** Mismatched `32px` vs `40px` stacked buttons (`DeviceVerificationPrompt.tsx:117-121`), `fill="None"` footer/mismatch buttons (`:131`, `NativeDeviceVerification.tsx:166,250`); non-mono/non-tabular SAS decimals (`:241`). |
| `UIAFlowOverlay.tsx`, `uia-stages/*.tsx` (5 stages) | **P0** | P5, P7 | **P0:** All 5 UIA stages (`EmailStage`, `RegistrationTokenStage`, `ReCaptchaStage`, `TermsStage`, `DummyStage`) render `<Dialog>` without headings → unnamed dialogs; unassociated labels in `EmailStage:51-60` & `RegistrationTokenStage:39-48`. **P1:** Non-destructive `Cancel` styled `Critical fill="None"` across all 5 stages; non-destructive `Retry` styled Solid `Critical`; color-only error (`EmailStage:148`). |
| `ShortcutHelpSheet.tsx` | P1 | P1, P3, P4 | Overrides `<kbd>` font back to `fontFamily: 'inherit'` instead of `--font-mono` (`:23`); `lineHeight: 18px` (`:25`); uses `--synara-content-tertiary` for border (`:28`). |
| `components/user-profile/` (`UserModeration.tsx`, `PowerChip.tsx`, `UserChips.tsx`, `UserHero.tsx`, `CreatorChip.tsx`, `UserRoomProfile.tsx`) | **P0** | P3, P4, P5, P7 | **P0:** `ModerationConfirmDialog` (`UserModeration.tsx:243-295`), `SelfDemoteAlert` (`PowerChip.tsx:52-94`), and `SharedPowerAlert` (`PowerChip.tsx:101-143`) bypass `ConfirmDialog`, omit a **`Cancel` button in the footer entirely**, use `role="dialog"` + `initialFocus: false`, and Solid Critical/Warning; `OptionsChip` `Ignore` (`UserChips.tsx:502-521`) and `UserInviteAlert` `Cancel Invite` (`UserModeration.tsx:226`, green `Success`!) run with **NO `ConfirmDialog`**; `UserHero` avatar button (`UserHero.tsx:59-64`, `styles.css.ts:40`) lacks `aria-label` and hides `:focus-visible`; `Reason` input (`UserModeration.tsx:382-389`) is borderless and unlabeled. **P1:** Solid Critical `Unban`/`Ban` (`:154,531`); 6 clickable `<Chip>` menus using `aria-pressed` instead of `aria-haspopup`/`aria-expanded` & `ArrowUpDown`; color-only `PowerChip` active option & `ServerChip` remote indicator; color-only errors & `CutoutCard` alerts. **P2:** `@username` not `--font-mono` (`UserHero.tsx:124`). |

### Domain 7: Room Header, Timeline & Message Rendering
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `NativeTimelinePresenter.tsx`, `NativeTimelineMessageEditor.tsx`, `NativeTimelineRedactConfirm.tsx`, `NativeTimelineHistoryStatus.tsx`, `RoomTombstone.tsx` | **P0** | P3, P4, P5, P7 | **P0:** Raw HTML `<textarea>`, `<input>`, and `<input type="checkbox">` (`NativeTimelinePresenter.tsx:1145-1215`) stripped invisible by `index.css:407-427` reset; `NativeTimelineMessageEditor.tsx:310-322` uses clickable `<Chip>` for `Save`/`Cancel`; `NativeTimelineRedactConfirm.tsx:1-64` bypasses `ConfirmDialog`, puts Solid Critical `Remove` left of `Cancel`, lacks heading. **P1:** Report/Forward-to-unencrypted confirmations bypass `ConfirmDialog` (`:1159-1193`); Solid Critical `Retry` (`NativeTimelineHistoryStatus.tsx:125`); Solid `Success` `Open New Room` (`RoomTombstone.tsx:54`); color-only poll selection (`:2417-2443`) & missing tabular poll counts (`:2441`); color-only error banners. |
| `RoomViewHeader.tsx/.css.ts`, `nativeTimelineHtml.css.ts`, `components/message/`, `Presence.tsx`, `UnreadBadge.css.ts`, `TypingIndicator.tsx` | **P0** | P1, P3, P4, P5, P7 | **P0:** `Presence.tsx:58-67` Online vs Unavailable color-only + dangling `aria-labelledby`; `UnreadBadge.css.ts:36-45` mention vs neutral color-only dot; clickable `<Chip>` media/location actions (`AudioContent:126`, `ImageContent:194`, `VideoContent:162`, `MsgTypeRenderers:374`). **P1:** Off-grid `22px`, `3px`, `7px`, `5px`, `9px`, `10px`, `14px`, `18px`, `1px`/`2px` layout gaps across `RoomViewHeader`, `nativeTimelineHtml.css.ts`, `UnreadBadge`, `TypingIndicator`, `Reaction`/`Reply`; missing `:focus-visible` (`HeaderTopic`, `UnsentAction`, `SenderAvatarButton`, `CodeCopyButton`); missing `prefers-reduced-motion` (`layout.css.ts:60-66,114-125`) & `prefers-contrast: more` (`ReactionPill`); missing `tabular-nums` (`Time.tsx`, `ReactionPill`); low-contrast `UnsentAction`/`UnfurlRevealButton`/`ReactionPill` borders; unstyled error text (`RoomViewHeader.tsx:284`). |

### Domain 8: Room Side Panels & Drawers
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `RoomSidePanel.tsx`, `MembersDrawer.tsx/.css.ts`, `ThreadSidePanel.css.ts`, `RoomThreadListPanel.tsx`, `Room.tsx` | **P0** | P1, P2, P3, P4, P5, P7 | **P0:** Non-canonical panel widths (`266/380/420/560px` vs `360/412px`); non-focusable `div` resize handle (`RoomSidePanel.tsx:129-142`); clickable `<Chip>` triggers for `MembershipFilterMenu`/`MemberSortMenu` (`MembersDrawer.tsx:295-337`). **P1:** Off-grid `46px` headers, `3/6px` resize handle; legacy `750/1124px` collapse (`Room.tsx:79-80`); grey Light search input (`MembersDrawer.tsx:346`); `<IconButton>` wrapping text `"Load more"` (`RoomThreadListPanel.tsx:113`); thread row button missing hover/`:focus-visible` (`:80-95`); menus lacking active `Icons.Check` (`MembershipFilterMenu`, `MemberSortMenu`); `DrawerScrollTop` missing `prefers-reduced-motion`. **P2:** Event ID not `--font-mono`, counts not `tabular-nums`. |
| `RoomNotesPanel.tsx/.css.ts` | **P0** | P1, P4, P5, P7 | **P0:** Static badge `<Chip>` missing `as="span"` (`:140`); borderless `fill="None"` `Open`/`Delete` (`:193-214`); unconfirmed immediate `Delete` (`:207`); hand-rolled jittering `KindSwitch` (`:318-346`, `padding: 3px`, `radius: 9px`) instead of `SynaraSegmentedControl`. **P1:** `46px` header, `10px` card radii; grey Light `ComposerTextArea` (`--synara-well-background`/`border`); `Add` CTA uses `Primary Soft` instead of Filled Primary (`:372`); color-only errors (`:217,366`). |
| `features/message-search/` (`SearchInput`, `SearchFilters`, `SearchResultGroup`), `RoomPinMenu`, `RoomSharedPanel`, `RoomWidgetsPanel`, `RoomNotificationSwitcher` | **P0** | P1, P2, P4, P5, P6, P7 | **P0:** Clickable `<Chip>` buttons, pickers, and choice selectors across `SearchInput:57-81`, `SearchFilters:113,307,419,430,471`, `SearchResultGroup:298-307`, `RoomPinMenu:140,269`, `RoomSharedPanel:141-149,342-383` (`SlidingChipRow`); static reaction `<Chip>` missing `as="span"` (`RoomPinMenu:326`). **P1:** `SearchFilters` clean `Apply` buttons Solid Primary (`:508,546`), unassociated filter labels & narrow wrapping (`:488-580`), removable room chips missing remove `aria-label` (`:449`); `RoomWidgetsPanel:114-123` boolean grant without `Switch`/`aria-pressed`; grey Light search inputs; menus lacking `Icons.Check`; color-only errors; `RoomNotificationSwitcher` `offset={5}` (`:115`), `RoomPinMenu` `padding: 60px` (`:657`). |

### Domain 9: Room Composer, Editor, Attachments & Pickers
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `Editor.css.ts`, `Toolbar.tsx`, `RoomComposer.css.ts`, `RoomInput.tsx`, `ComposerSafetyNet.tsx`, `CommandAutocomplete.tsx`, `VoiceComposerControls.css.ts` | **P0** | P1, P3, P4, P5, P7 | **P0:** Primary composer (`Editor.css.ts:8-22`) uses grey Light `--synara-well-background`, `<3:1` `--synara-well-border`, and 1px focus border instead of Input Well + `--synara-control-outline` + 2px Primary focus; borderless `fill="None"` actions in Poll/GIF popouts (`RoomInput.tsx:2170-2195,2310-2355`) and `ComposerSafetyNet.tsx:155-167` (`Start fresh` unconfirmed, `Try again` Soft instead of Filled Primary). **P1:** Off-grid `50px`, `10px`, `13px`, `1px`/`2px`/`3px`/`5px`/`6px`/`22px`/`60px` spacing across `RoomComposer`, `Editor`, `Toolbar`, `VoiceComposerControls`, `RoomInput`; raw `fontFamily: 'monospace'` (`CommandAutocomplete:111`, `ComposerCommandDialogs:61`); `ExitFormatting` text inside `<IconButton>` (`Toolbar:289`); grey un-iconified errors (`RoomInput:2331`); Poll popout `role="group"` without `<label>`s. |
| `GifPicker.tsx`, `emoji-board/`, `upload-board/`, `upload-card/` | **P0** | P1, P2, P4, P5, P7 | **P0:** Clickable `<Chip>` actions (`Send`, `Remove`, `Spoiler`, `Retry`, `React`) across `UploadBoard:97-135`, `UploadCardRenderer:90-100`, `CompactUploadCardRenderer:89-100`, `emoji-board/SearchInput:33-42`. **P1:** Off-grid `450px`, `54px`, `18px`; flat grey search inputs (`GifPicker:157`, `emoji-board:26`); mismatched `size="400"` input vs `size="300"` button (`GifPicker:157-172`); `UploadBoard` header missing `aria-expanded`/`:focus-visible` (`:78-88`) and `prefers-contrast: more` (`UploadBoard.css.ts:29-31`); grey error (`GifPicker:194`). **P2:** Fixed 3-col GIF grid on Compact viewports (`:188`). |

### Domain 10: Live Voice Surfaces (`LiveVoiceBar`, `GeneralLiveVoiceModal`, `NativeAudioPlayer`)
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `LiveVoiceBar.tsx/.css.ts`, `GeneralLiveVoiceModal.tsx/.css.ts`, `NativeAudioPlayer.tsx/.css.ts` | **P0** | P1, P3, P4, P5, P7 | **P0:** Highest off-grid concentration on Desktop — `22px`, `18px`, `16px`, `14px`, `11px`, `10px`, `9px`, `7px`, `6px`, `5px`, `3px`, `2.5px`, `2px`, `1.5px`, `34px` throughout `LiveVoiceBar.css.ts` & `GeneralLiveVoiceModal.css.ts`; `GeneralLiveVoiceModal` (`:357-545`) has **NO `FocusTrap`** and no focus restoration; `backdropFilter: blur(10px)` (`:27`) has **NO `prefers-reduced-transparency`** override; `FloatingPillOpen`/`End` lack `:focus-visible` (`:543-585`); hand-rolled segmented toggles (`LiveVoiceBar:489-515`, `GeneralLiveVoiceModal:441-466`) instead of `SynaraSegmentedControl`; Solid Critical `EndCallButton`/`FloatingPillEnd` instead of Critical Tonal. **P1:** Fractional fonts (`10.5–13.5px`) & `fontWeight: 650`; low-contrast `ContainerLine` borders & borderless `SpeedButton` (`NativeAudioPlayer.css.ts:127`, `24px` vs `32px` companions); **0** `prefers-contrast: more` rules & unguarded `transition`s under `prefers-reduced-motion`; `ErrorCard` missing warning glyph (`:409`); weak disabled styling (`opacity: 0.55`, `cursor: default`). |

### Domain 11: Media/Content Viewers & Popovers
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `ImageViewer`, `ImageEditor`, `PdfViewer`, `TextViewer`, `ImagePackView`/`Content`/`Tile`/`PackMeta`, `DatePicker`, `TimePicker`, `JumpToTime`, `HexColorPickerPopOut`, `ReactionViewer`, `NativeTimelineMediaViewer`, `NativeTimelineMarkdownPreview` | **P0** | P1, P3, P4, P5, P7 | **P0:** Clickable `<Chip>` buttons/pickers across all 9 viewers (`ImageViewer:61,74`, `ImageEditor:35`, `PdfViewer:146-260`, `TextViewer:66`, `ImagePackView:21`, `ImageTile:48-63`, `PackMeta:71`, `DatePicker`/`TimePicker`, `JumpToTime:116-216` using `ChevronBottom`); borderless `fill="None"` actions (`ImagePackContent:251`, `PackMeta:167-186`, `ImageTile:48`); non-keyboard clickable `<MenuItem as="div">` in `ReactionViewer:162`. **P1:** `Success` submit CTAs instead of `Primary` (`ImagePackContent:261`, `ImageTile:157`, `PackMeta:208`); green bar shown on error (`ImagePackContent:234`); `HexColorPickerPopOut:39-48` non-critical `Remove`; flat grey inputs; missing `floatingSurface` on popouts; `PdfViewer:207,265` & `JumpToTime:238` `aria-disabled` without `disabled`; color-only zoom state & errors; missing `tabular-nums` on zoom/page/date/time; `ImageViewer.css.ts:40` missing `prefers-reduced-motion`; `JumpToTime` `offset={5}` (`:130,165`). |

### Domain 12 & 13: Shared UI Primitives & Settings Pilot Residual
- **Shared UI Primitives:** Covered in **Part I (Desktop Shared Foundations)** (`SynaraButton`, `Depth.css.ts`, `SlidingChipRow`, `useScreenSize`, `Page/style.css.ts`, `ConfirmDialog`, `ToastHost`, `SynaraSegmentedControl`, `index.css`, `Modal.css.ts`).
- **Settings Pilot Residual (1 item found):** `synara/src/app/features/common-settings/general/RoomPublish.tsx:65` — single remaining `<Switch>` lacking `variant="Primary"`. (All other Desktop App Settings and Room/Space Settings files already pass ADR 0006 with 0 off-grid layout values.)

---

## Part III — Exhaustive iOS Screen-by-Screen Audit (`synara-ios/Synara/`)

### Domain 1: App Shell & Adaptive Layout
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `App/SynaraCanvasLayout.swift`, `App/RootShellView.swift`, `App/AppTab.swift`, `SharedUI/SynaraNavigation.swift` | P1 | P1, P2, P3, P5, P7 | `SynaraSettingsCanvas` (`:222-246`) never applies `readableSettingsWidth` (`720pt`); `SynaraConversationCanvas` (`:89-190`) lacks `360/412pt` iPad supporting-pane inspector; unchecked `accessibilityReduceMotion` (`RootShellView:48`, `AppTab:130`, `SynaraNavigation:166`); off-grid `EdgeInsets` `3pt`/`1pt` (`AppTab:18,175,191,240`) & `cornerRadius: 16` + raw `.systemBackground` (`RootShellView:623,681`); hardcoded `size: 40/44` fonts & non-mono IDs in `CryptoVerificationSheet` (`RootShellView:698,708,843-855`, `minHeight: 32` buttons `:745-758`); color-only error banner (`AppTab:38-47`). |

### Domain 2: Shared Design System & Chrome
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `SharedUI/SynaraDesign.swift`, `ConnectionStatusBanner.swift`, `SynaraMessageBubble.swift`, `SynaraMotion.swift`, `SynaraRoomAvatar.swift` | **P0** | P1, P3, P4, P5, P7 | **P0:** Prohibited core radii `small=6`, `card=8`, `composer=22` (`SynaraDesign:939-942`), `unreadMarkerWidth=3` (`:685`), `groupedRadius=6` (`SynaraMessageBubble:297`); missing 4-plane tokens (`controlOutline`, `inputWell`, `pushButton`, `increasedContrast`); `synaraChromeGlass` (`SynaraDesign:1317-1323`) & `ConnectionStatusBanner` (`:74,117-127`) unguarded for `accessibilityReduceTransparency`; sub-44pt `SynaraToolbarIconButton` (`28×28`, `:1851-1869`), `SynaraFilterChip` (`32pt`, `0.5pt` stroke, color-only selection, `:1503-1547`), `discardChip`/`retryChip` (`~22pt`, unconfirmed discard, `SynaraMessageBubble:154-183`); color-only `SynaraPresenceDot` (`SynaraRoomAvatar:67-90`) & `ConnectionBeam` (`ConnectionStatusBanner:200,214-230`, also unguarded `reduceMotion`). **P1:** Hardcoded fonts (`SynaraDesign:1572,1676`, `SynaraMessageBubble:97,127,134`); `SynaraKeyboardAdaptiveInsetModifier` ignores `reduceMotion` (`SynaraMotion:98`). |

### Domain 3: Auth & Onboarding
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `LoginView.swift`, `HomeserverSelectionView.swift`, `PlaceholderScreen.swift`, `WhatsNewCard.swift` | P1 | P1, P2, P3, P5, P6, P7 | `SecureField("Password")` lacks show/hide toggle (`LoginView:134-139`); `Sign in`/`Continue` enabled when inputs empty (`LoginView:154`, `HomeserverSelectionView:56`); no `720pt` iPad width cap (`LoginView:79`, `HomeserverSelectionView:16`, `PlaceholderScreen:89`); off-grid `.padding(-10)` & `<44pt` borderless link (`WhatsNewCard:80,82,91-97`); unguarded `withAnimation` (`LoginView:71`); color-only errors lacking warning glyph (`LoginView:165`, `HomeserverSelectionView:84`, `PlaceholderScreen:136`); `28×28` toolbar button & non-mono IDs (`PlaceholderScreen:19,180-194`). |

### Domain 4: Room List, Folders & Later
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `RoomListView.swift`, `RoomFolderNameSheet.swift`, `LaterListView.swift` | **P0** | P1, P4, P5, P6, P7 | **P0:** `RoomSearchField` (`RoomListView:2004-2007`) flat grey `mutedControl.opacity(0.6)` fill with zero resting border; sub-44pt targets — folder menu `36×28` (`:606`), section header `28pt` (`:1963`), search clear (`:1992`), `LaterListView` toolbar (`:74`); WCAG AA Light-mode contrast failures — raw `warning`/`critical` text in `LaterListView:289-295,339-351` and raw `accent` in `RoomListView:2108,2117`. **P1:** Off-grid `3/1/7/9/10/6/2pt` spacing (`RoomListView:78,1020,1364,1672,1951,2071,2109`, `LaterListView:18,271,291,321`); unconfirmed `Decline` invite (`RoomListView:2251`); `RoomManagementSheet` submit enabled when empty (`:1611`); unchecked `reduceMotion` in `presentSearch`/`dismissSearch` (`:1225,1249`); icon-less errors (`RoomListView:318,1598`, `RoomFolderNameSheet:103`). |

### Domain 5: Room Timeline, Embeds, Notes, Shared & Members
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `RoomTimelineView.swift`, `RichLinkEmbeds.swift`, `VoiceMessageViews.swift`, `RoomNotesView.swift`, `RoomSharedView.swift`, `RoomMemberActions.swift`, `MentionProfile.swift` | **P0** | P1, P3, P4, P5, P6, P7 | **P0:** `.borderedProminent` + `SynaraColor.critical` on `"Confirm approve always"` (`RoomTimelineView:10533-10540`, fallback `:10653`); sub-44pt touch targets across `CryptoRecoveryBanner` (`24×24`, `:8043`), `ReactionPill`/`addReactionPill` (`28pt`, no ≥3:1 border, `:9197,10196`), `ComposerAttachmentDraftChip` (`~16pt`, `:12169`), spoiler/code-copy/poll/search-clear/small banners (`:4738-4819,5125,6929,7310,9821,12316`), `VoiceMessageViews` (`18–36pt`, `:140-291`), `RoomNotesView` (`22pt` ToDo, `:341,381`), `RoomSharedView` (`:245,318,443`); WCAG AA contrast failures (`RoomTimelineView:7950,7996`, `RoomNotesView:360`); unguarded `.ultraThinMaterial`/`.synaraChromeGlass` (`RoomTimelineView:4907-5094,6477,11497,11949`); borderless flat search/link cards (`RichLinkEmbeds:147,207`, `RoomTimelineView:5137`). **P1:** 20+ off-grid spacings/radii (`3,5,6,9,10,14,16pt` + `1/2pt` layout gaps); **38** hardcoded `.font(.system(size:))` calls (including visible `"H1/H2/H3"` & `"GIF"` labels); non-mono Room/User IDs (`RoomTimelineView:7511`, `RoomMemberActions:136`, `MentionProfile:77`); missing rollback on failed `updateNotificationMode` (`RoomTimelineView:7798-7810`); clean-enabled `RoomNoteEditView` `Save` (`RoomNotesView:436`); unguarded animations; color-only `TimelineReactionsSheet` tab (`:10415`); `RoomSharedView` `rangeMenu` missing chevron (`:259`); `Leave this room?` omits `titleVisibility: .visible` (`:7651`). |

### Domain 6: Composer & Pickers
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `ComposerTextView.swift`, `GifPickerSheet.swift`, `ComposerCommands.swift`, `SyncedDraftBanner.swift` | P1 | P1, P2, P4, P5, P7 | Off-grid `6pt` inset (`ComposerTextView:10`), `3pt`/`5pt` decorations (`:752-769`), `6pt` grid spacing (`GifPickerSheet:63,88`), `2pt` gaps (`ComposerCommands:276,326,341`); fixed 3-col GIF grid on iPad (`GifPickerSheet:63`); `GifPickerSheet` flat borderless search field (`:160`) & small clear button (`:149`); `SyncedDraftBanner` (`:12-30`) `<44pt` equal-weight buttons & no AX Large vertical wrapping; un-iconified composer errors (`RoomTimelineView:11005-11033`, `GifPickerSheet:196`). |

### Domain 7: Live Voice (`Features/LiveVoiceBarView.swift`)
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `LiveVoiceBarView.swift` (HUD, `GeneralLiveVoiceSheet`, `ActiveGeneralLiveVoicePill`) | **P0** | P1, P2, P3, P4, P5, P7 | **P0:** Highest iOS violation density — **25+** off-grid spacings/radii (`18, 16, 14, 11, 10, 9, 7, 6, 5, 3, 2.5, 2, 1pt`); **10+** sub-44pt controls (`15–34pt`); custom `GeneralLiveVoiceModeToggle` (`:1106-1118`) instead of native `Picker(.segmented)`; Solid Critical `End`/`Cancel` capsules (`:279,487,1098,1227,1372`); flat borderless translucent capsules without ≥3:1 outline or Reduce Transparency fallback; **16** hardcoded `.font(.system(size:))` calls. **P1:** Unchecked `accessibilityReduceMotion` on waveform/hero orbs (`:699,1022,1063`); color-only `7×7` dot (`:77-80`); `ActiveGeneralLiveVoicePill` truncates at AX Large & lacks iPad width cap (`:1317-1390`); `GeneralLiveVoiceSheet` lacks `720pt` iPad centering. |

### Domain 8: Agent Approvals & Questions
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `ApprovalsView.swift`, `AgentQuestionTimelineCard.swift` | P1 | P1, P2, P3, P5, P7 | Off-grid `3pt` skeleton inset (`ApprovalsView:79,81`); mismatched `~34pt` TextField beside `44×44` send button (`AgentQuestionTimelineCard:172-193`) & `<44pt` `Skip` (`:57-67`); hardcoded `size: 17` & raw `.subheadline` (`AgentQuestionTimelineCard:40,119,152,249`); non-mono sender ID (`ApprovalsView:247`); status labels missing icons & uncapped iPad segmented picker (`ApprovalsView:33,242`). |

### Domain 9: Settings Post-Pilot Residuals
| Screen / File | Sev | Pillars | Concrete Findings (File & Line) |
| :--- | :---: | :---: | :--- |
| `SettingsView.swift`, `AgentNotificationSettingsView.swift` | P1 | P1, P2, P3, P5, P6, P7 | `readableSettingsWidth` (`720pt`) not applied on iPad (`SettingsView:158-167`, `AgentNotificationSettingsView:156`); remaining off-grid literals (`-11`, `22×22` swatches `:2553,2570`; `6×6` dot `:1221`; `2pt` layout padding/gaps `:1177,1385,1392,1429,1454,2198`); clean-enabled `Save display name` (`:428`) & `Save status` (`:519`); color-only selected theme swatches (`:2546-2568`), `SecuritySettingsView` status rows (`:2814,2898`), and un-iconified/grey errors (`:264,454-972,1199,1269,1353,1986,2890,2948,3179,3453`); non-mono technical IDs (`SettingsView:393,1697,1726,1732`, `AgentNotificationSettingsView:85`) & duplicate `device.id` in `SessionDeviceRow` (`:1697,1732`); 9 `SecureField`s missing show/hide toggle; `VoiceSettingsView` token actions lacking `minHeight: 44` & AX Large wrapping (`:1249-1265`). |

---

## Part IV — Phased Beta Implementation Plan

Execution starts only after disk space is cleared and you give the green light. Each phase lands cleanly with automated unit/guardrail tests, typechecks, lint, and Light/Dark visual verification before proceeding to the next phase.

### Phase 0 — Settings Pilot Sign-Off, ADR 0006 Promotion & Shared Foundations
- **Goal:** Verify the completed Settings pilot, promote ADR 0006 from `Proposed` to `Accepted`, and establish every shared token/primitive on Desktop and iOS so all subsequent screen migrations are mechanical and uniform.
- **Desktop Work:**
  - Verify existing Settings pilot (`prettier`, `eslint`, `npm run typecheck`, `npm run test:modernization`, Playwright `settings-layout.spec.ts` + `settings-entry.spec.ts`) and capture Light/Dark visual gallery.
  - Fix final Settings pilot residual (`RoomPublish.tsx:65` `variant="Primary"`).
  - Promote `docs/adr/0006-interactive-control-design-language.md` to `Accepted` and move entry in `docs/adr/README.md`.
  - Upgrade shared foundations: global interactive Input Well + `prefers-reduced-transparency` in `index.css` & `Depth.css.ts`; `SynaraButton.css.ts` (push-button elevation, Critical Tonal, `36px` size, disabled tokens); `SynaraSegmentedControl.css.ts` (disabled track); `ConfirmDialog.tsx/.css.ts` (`24px` padding, push-button `Cancel`, Critical Tonal confirm); `ToastHost.tsx` (semantic icons by tone); `useScreenSize.ts` (5 canonical breakpoints); `Page.tsx`/`style.css.ts` (`720px` cap, `48px` header, valid `<h2>` in `PageHero`); `ContainerColor.css.ts` (`prefers-contrast: more`).
- **iOS Work:**
  - Verify Settings pilot with `xcodebuild build-for-testing` & `SettingsInventoryTests`.
  - Fix `SynaraRadius` (`4 / 8 / 12 / pill`), add 4-plane tokens (`controlOutline`, `inputWell`, `pushButton`, `disabledControl`) + `increasedContrast` overrides + `synaraChromeGlass` `accessibilityReduceTransparency` fallback in `SynaraDesign.swift`.
  - Bring `SynaraToolbarIconButton` & `SynaraFilterChip` to `≥44pt` with ≥3:1 outline + active checkmark; add `accessibilityDifferentiateWithoutColor` shapes to `SynaraPresenceDot`.
  - Wire `SynaraMetrics.readableSettingsWidth` (`720pt`) into `SynaraSettingsCanvas` and `SynaraSettingsChrome`, and clean up the Phase 0 Settings residuals in `SettingsView.swift` & `AgentNotificationSettingsView.swift`.
- **Gate:** Desktop & iOS builds green; Settings Light/Dark screenshots approved; ADR 0006 `Accepted`.

### Phase 1 — P0 Safety, Accessibility & Broken Controls Sweep (Both Clients)
- **Goal:** Eliminate every P0 blocker across both clients before cosmetic polish begins.
- **Desktop Work:**
  - Replace invisible raw `<textarea>`/`<input>`/`<input type="checkbox">` in `NativeTimelinePresenter.tsx:1145-1215` with canonical outlined controls.
  - Add `FocusTrap` + focus restoration + `prefers-reduced-transparency` + pill `:focus-visible` to `GeneralLiveVoiceModal.tsx/.css.ts`.
  - Fix every unsafe destructive/high-risk confirmation to use shared `ConfirmDialog` with `Cancel` first & initial focus: `PasswordLoginForm` Local Store Recovery, `Invites` bulk `Decline All`/`Block All`, `Later` `Clear completed`, `Lobby/HierarchyItemMenu` `Remove`, `AgentApprovalCard` `Approve always` focus, `IdentityReset`, `SecretStorage` Replace Recovery Key, `UserModeration` (`ModerationConfirmDialog` + `Cancel Invite`), `PowerChip` (`SelfDemoteAlert`, `SharedPowerAlert`), `UserChips` `Ignore`, `NativeTimelineRedactConfirm`, `NativeTimelinePresenter` forward-to-unencrypted, `RoomNotesPanel` `Delete`, `ComposerSafetyNet` `Start fresh`.
  - Fix all unassociated form labels (`PasswordResetForm`, `InviteUserPrompt`, `JoinAddressPrompt`, `CreateRoom/Space/Chat/Alias/Founder`, `SecretStorage`, `UIA` stages, `UserModeration`) and unnamed dialogs (`PasswordResetForm`, all 5 `UIA` stages, `RoomCard` `ErrorDialog`).
  - Remove `tabIndex={-1}` on `PasswordLoginForm.tsx:110` & `SpaceSwitcher.tsx:211`; fix `UserHero` avatar focus ring + label; fix clickable `<Text>` topics (`Invites`, `LobbyHero`, `RoomItem`, `RoomCard`) and `<MenuItem as="div">` (`ReactionViewer:162`); add `as="span"` to all 5 static `<Chip>` badges (`Later`, `Lobby`, `AdditionalCreatorInput`, `RoomNotesPanel`, `RoomPinMenu`); add `role="alert"` + icons to `SyncStatus` & password mismatch errors (`Register`/`ResetPassword`); fix `Presence` & `UnreadBadge` color-only states.
- **iOS Work:**
  - Remove `.borderedProminent` + `SynaraColor.critical` on `"Confirm approve always"` (`RoomTimelineView.swift:10538`) → `.confirmationDialog` / Critical Tonal.
  - Fix all WCAG AA Light-mode contrast failures (`LaterListView`, `RoomTimelineView`, `RoomListView`, `RoomNotesView`).
  - Bring all remaining sub-44pt touch targets to `≥44pt` (`RoomListView` folder menu/section header/search clear, `CryptoRecoveryBanner`, `ReactionPill`/`addReactionPill`, `ComposerAttachmentDraftChip`, `VoiceMessageViews`, `RoomNotesView`, `SyncedDraftBanner`, `AgentQuestionTimelineCard`).
  - Upgrade `RoomSearchField` (`RoomListView:2004`) to Input Well + ≥3:1 outline and guard `.ultraThinMaterial` (`JumpToLatestButton`/`JumpToLastReadButton`) + `ConnectionStatusBanner` on `accessibilityReduceTransparency`.
- **Gate:** Zero P0 violations remaining on either platform; automated a11y & safety tests passing.

### Phase 2 — Auth, App Shell, Navigation & Adaptive Layouts (Both Clients)
- **Goal:** Align entry flows, navigation chrome, and adaptive multi-pane ergonomics across all 5 size classes.
- **Desktop Work:**
  - Auth suite (`AuthLayout`, `ServerPicker` with `ArrowUpDown` + `Icons.Check` + `ArrowDown` fix, `Login`, `Register`, `ResetPassword`, `OAuthLoginSection`).
  - Shell & Nav (`DesktopTitleBar`, `WelcomePage`, `ConnectionBeam`, `NavPane`, `AccountMenu` dirty `Save` + outlined inputs, `ManageSpacesDialog` Value Pop-Up Picker + `Escape` revert, `SpaceSwitcher`, `components/nav`, `room-nav`, `room-folders`).
- **iOS Work:**
  - `LoginView` (password visibility toggle, empty-input disable, `720pt` cap), `HomeserverSelectionView`, `PlaceholderScreen`, `WhatsNewCard`, `AppTab`, `RootShellView` (`CryptoVerificationSheet` Dynamic Type + mono IDs), `RoomListView`, `RoomFolderNameSheet`, `LaterListView` (including `InviteRoomListRow` `Decline` confirmation).
  - Add iPad `360pt`/`412pt` trailing inspector support in `SynaraConversationCanvas` for Expanded/Large widths.
- **Gate:** Playwright responsive tests across `Compact (390px)`, `Medium (720px)`, `Expanded (1024px)`, `Large (1440px)` + iPhone/iPad simulator layout verification.

### Phase 3 — Core Messaging: Room Timeline, Side Panels, Composer, Pickers & Viewers (Both Clients)
- **Goal:** Bring the primary daily workspace into 100% ADR 0006 compliance.
- **Desktop Work:**
  - Room Header & Timeline (`RoomViewHeader`, `nativeTimelineHtml.css.ts`, `NativeTimelineMessageEditor`, `NativeTimelineHistoryStatus`, `RoomTombstone`, `components/message/`, `TypingIndicator`).
  - Side Panels (`RoomSidePanel` `360/412px` snaps + keyboard-focusable resize handle, `MembersDrawer`, `MembershipFilterMenu`/`MemberSortMenu`/`RoomNotificationSwitcher` with `Icons.Check` & `ArrowUpDown`, `ThreadSidePanel`, `RoomThreadListPanel`, `RoomNotesPanel` with `SynaraSegmentedControl`, `RoomPinMenu`, `RoomSharedPanel` retiring `SlidingChipRow`, `RoomWidgetsPanel`, `MessageSearch`/`SearchInput`/`SearchFilters`/`SearchResultGroup`).
  - Composer & Pickers (`Editor.css.ts` Input Well + 2px focus + 4px padding, `RoomComposer.css.ts`, `Toolbar.tsx`, `RoomInput.tsx` Poll/GIF popouts, `ComposerSafetyNet`, `CommandAutocomplete`, `VoiceComposerControls`, `GifPicker`, `EmojiBoard`, `UploadBoard`/`UploadCard`).
  - All Viewers (`ImageViewer`, `ImageEditor`, `PdfViewer`, `TextViewer`, `ImagePackView`/`Content`/`Tile`/`PackMeta`, `DatePicker`, `TimePicker`, `JumpToTime`, `HexColorPickerPopOut`, `ReactionViewer`, `NativeTimelineMediaViewer`, `NativeTimelineMarkdownPreview`).
- **iOS Work:**
  - `RoomTimelineView` (snap remaining 20+ off-grid spacings, fix 38 fixed-size fonts, rollback failed `updateNotificationMode`, mono Room/User IDs, `reduceMotion` guards), `RichLinkEmbeds`, `VoiceMessageViews`, `RoomNotesView` (dirty check on `Save`), `RoomSharedView` (range menu chevron), `RoomMemberActions`, `MentionProfile`.
  - `ComposerTextView`, `GifPickerSheet` (adaptive iPad columns, outlined search well), `ComposerCommands`, `SyncedDraftBanner` (AX Large wrap + clear primary/secondary roles).
- **Gate:** Timeline, Composer, Side Panel, and Viewer Playwright + XCTest suites green; zero clickable `<Chip>` actions or off-grid values in messaging surfaces.

### Phase 4 — Live Voice Unified Overhaul (Desktop + iOS)
- **Goal:** Snap the two highest-density off-grid files in the repository (`LiveVoiceBar.css.ts` + `GeneralLiveVoiceModal.css.ts` on Desktop, `LiveVoiceBarView.swift` on iOS) onto ADR 0006 while keeping all PR #1382 functional behavior intact.
- **Desktop Work:**
  - Snap all 30+ off-grid spacing/radius/font values in `LiveVoiceBar.css.ts`, `GeneralLiveVoiceModal.css.ts`, and `NativeAudioPlayer.css.ts` onto the 4px/8px grid & 4px line-height rhythm.
  - Replace hand-rolled mode pills with `SynaraSegmentedControl`; convert `EndCallButton`/`FloatingPillEnd` to Critical Tonal; align `NativeAudioPlayer` `SpeedButton` border & `32px` height; add `prefers-contrast: more` & `prefers-reduced-motion` across all Live Voice CSS.
- **iOS Work:**
  - Snap all 25+ off-grid values & replace all 16 `.font(.system(size:))` calls in `LiveVoiceBarView.swift` with `SynaraSpacing`/`SynaraTypography`/`@ScaledMetric`.
  - Replace `GeneralLiveVoiceModeToggle` with native `Picker(.segmented)`; convert `End`/`Cancel` to Critical Tonal; add ≥3:1 interactive outlines + Reduce Transparency & Reduce Motion guards + `720pt` iPad centering + AX Large pill wrapping.
- **Gate:** Live Voice E2E simulation + iOS LiveVoice tests + Light/Dark/High-Contrast visual check.

### Phase 5 — Secondary Surfaces: Home, Inbox, Explore, Lobby, Approvals, Create & User Profile
- **Goal:** Finish every remaining secondary surface so zero legacy pockets remain anywhere in either client.
- **Desktop Work:**
  - `Home`, `Invites`, `Later` (styled date/time input, `SynaraSegmentedControl`, bordered row buttons), `Notifications`, `Explore`/`Server`/`RoomCard`, `Search` (`<kbd>`/`--font-mono`), `WhatsNewCard`, `Lobby` (`LobbyHero`, `RoomItem`, `SpaceItem`, `DnD` shape/icon cue).
  - `Approvals` (align search height to `36px`, `SynaraButton` for `Open message`, `InlineMessage` notices, `720px` cap / `16px` Compact margin), `AgentApprovalCard` (`Cancel` `secondary`, warning glyph, `<summary>` chevron), `AgentQuestionCard`.
  - `CreateRoom`/`CreateSpace`/`CreateChat`/`RoomVersionSelector`/`AdditionalCreatorInput`, `InviteUserPrompt`, `JoinAddressPrompt`, `DeviceVerificationPrompt`/`NativeDeviceVerification` (same-height buttons, mono SAS codes), `UIAFlowOverlay` + 5 stages, `ShortcutHelpSheet` (`--font-mono`), `UserProfile` (`UserHero`, `UserChips`, `PowerChip`, `UserModeration`, `UserRoomProfile`).
- **iOS Work:**
  - `ApprovalsView` (mono sender ID, status icons, `720pt` cap, `4pt` skeleton inset), `AgentQuestionTimelineCard` (same-height companion input + send button, `SynaraTypography`), `SettingsView` final polish (password visibility toggles across 9 `SecureField`s, dirty-state `Save display name`/`Save status`, theme swatch active checkmark, `SecuritySettingsView` icons, `SessionDeviceRow` deduplication).
- **Gate:** Zero off-grid spacing, zero borderless action buttons, zero clickable `<Chip>` controls, zero fixed-size iOS fonts across the entire repo.

### Phase 6 — App-Wide Guardrails, Full Visual Regression & Beta Cut
- **Goal:** Lock ADR 0006 permanently in CI and produce a complete Light/Dark/Accessibility Beta sign-off package.
- **Automated CI Guardrails:**
  - Expand `settingsDesignLanguageGuard.test.ts` into a repo-wide `designLanguageGuard.test.ts` enforcing: zero off-grid layout `toRem()`/`px`, zero non-`Primary` `<Switch>`, zero `IconButton tabIndex={-1}`, zero static `<Chip>` without `as="span"`, zero clickable `<Chip onClick>` outside allowlisted removable input chips, zero `fill="None"` action buttons outside quiet chrome, and ADR 0006 vendor-neutrality.
  - Add `SynaraTests/DesignLanguageGuardTests.swift` asserting: zero off-grid `SynaraRadius`/spacing literals, zero `.font(.system(size:))` outside explicit `@ScaledMetric` icon exceptions, zero `.borderedProminent` combined with `.critical`, and `readableSettingsWidth` usage.
- **Visual & Accessibility Verification Matrix:**
  - Desktop Playwright screenshot suite across flagship screens (Auth, Room Timeline + Composer + Side Panels, Live Voice Bar + Modal, Approvals, Inbox/Later, Explore, Lobby, User Profile, Settings) in **Light**, **Dark**, **Increased Contrast**, **Reduced Motion**, and **200% Zoom** at Compact (`390px`), Medium (`720px`), Expanded (`1024px`), and Large (`1440px`).
  - iOS Simulator snapshot/UI pass on iPhone SE/16 Pro + iPad Air in **Light**, **Dark**, **Increase Contrast**, **Differentiate Without Color**, **Reduce Transparency**, and **Accessibility Large**.
- **Beta Cut:** Tag/package Desktop & iOS Beta builds for dogfooding and visual sign-off before merging to `main`.
