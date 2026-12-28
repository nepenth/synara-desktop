import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

const read = (relPath: string): string => readFileSync(join(process.cwd(), relPath), 'utf8');
const readRepo = (relPath: string): string =>
  readFileSync(join(process.cwd(), '..', relPath), 'utf8');

test('ADR 0006 and ADR 0007 are indexed, Accepted, and vendor-neutral across ADRs and rollout plans', () => {
  const adr0006 = readRepo('docs/adr/0006-interactive-control-design-language.md');
  const adr0007 = readRepo('docs/adr/0007-holistic-ux-interaction-architecture.md');
  const readme = readRepo('docs/adr/README.md');
  const settingsLang = readRepo('docs/settings-design-language.md');
  const plan0006 = readRepo('docs/ux-audit/adr-0006-app-wide-beta-plan.md');
  const plan0007 = readRepo('docs/ux-audit/adr-0007-holistic-ux-audit-and-plan.md');

  assert.match(adr0006, /Status:\s*Accepted/);
  assert.match(adr0007, /Status:\s*Accepted/);
  assert.match(readme, /0006-interactive-control-design-language\.md/);
  assert.match(readme, /0007-holistic-ux-interaction-architecture\.md/);

  const vendorRegex =
    /\b(Google|Apple|Microsoft|Atlassian|IBM|Ant Design|Material Design|Fluent|Carbon|Human Interface Guidelines)\b/i;
  assert.doesNotMatch(adr0006, vendorRegex, 'ADR 0006 must remain vendor-neutral');
  assert.doesNotMatch(adr0007, vendorRegex, 'ADR 0007 must remain vendor-neutral');
  assert.doesNotMatch(
    settingsLang,
    vendorRegex,
    'Settings design language doc must remain vendor-neutral'
  );
  assert.doesNotMatch(plan0006, vendorRegex, 'ADR 0006 rollout plan must remain vendor-neutral');
  assert.doesNotMatch(plan0007, vendorRegex, 'ADR 0007 audit plan must remain vendor-neutral');
});

test('ConfirmDialog enforces alertdialog semantics, Cancel-first order, and Cancel initial focus', () => {
  const dialog = read('src/app/components/confirm-dialog/ConfirmDialog.tsx');
  assert.match(dialog, /role="alertdialog"/);
  assert.match(dialog, /destructive && !hideCancel \? cancelRef\.current : confirmRef\.current/);
  const cancelIdx = dialog.indexOf('ref={cancelRef}');
  const confirmIdx = dialog.indexOf('ref={confirmRef}');
  assert.ok(cancelIdx > 0 && confirmIdx > cancelIdx, 'Cancel must precede Confirm in footer');
});

test('high-risk destructive flows route through ConfirmDialog', () => {
  const flows = [
    'src/app/features/room/NativeTimelineRedactConfirm.tsx',
    'src/app/features/common-settings/emojis-stickers/RoomPacks.tsx',
    'src/app/features/room/room-notes/RoomNotesPanel.tsx',
    'src/app/pages/client/inbox/Invites.tsx',
    'src/app/pages/client/inbox/Later.tsx',
    'src/app/components/user-profile/UserModeration.tsx',
    'src/app/components/user-profile/UserChips.tsx',
    'src/app/components/user-profile/PowerChip.tsx',
    'src/app/features/lobby/HierarchyItemMenu.tsx',
    'src/app/features/room/ComposerSafetyNet.tsx',
    'src/app/components/SecretStorage.tsx',
  ];
  for (const path of flows) {
    const src = read(path);
    assert.match(src, /<ConfirmDialog\b/, `${path} must use ConfirmDialog`);
  }
});

test('P0 raw HTML controls do not regress in NativeTimelinePresenter', () => {
  const presenter = read('src/app/features/room/NativeTimelinePresenter.tsx');
  assert.doesNotMatch(presenter, /<textarea\b/);
  assert.doesNotMatch(presenter, /<input\s+type="checkbox"/);
});

test('Live Voice surfaces preserve FocusTrap, SegmentedControl, Critical Tonal, and a11y media queries', () => {
  const modal = read('src/app/features/room/GeneralLiveVoiceModal.tsx');
  const modalCss = read('src/app/features/room/GeneralLiveVoiceModal.css.ts');
  const bar = read('src/app/features/room/LiveVoiceBar.tsx');
  const barCss = read('src/app/features/room/LiveVoiceBar.css.ts');
  const audioCss = read('src/app/features/room/NativeAudioPlayer.css.ts');

  assert.match(modal, /<FocusTrap/);
  assert.match(modal, /returnFocusOnDeactivate:\s*true/);
  assert.match(modal, /<SynaraSegmentedControl/);
  assert.match(modal, /Icons\.Warning/);
  assert.match(modalCss, /prefers-reduced-transparency: reduce/);
  assert.match(modalCss, /prefers-contrast: more/);
  assert.match(modalCss, /prefers-reduced-motion: reduce/);
  assert.match(modalCss, /EndCallButton[\s\S]*?color\.Critical\.Container/);
  assert.match(modalCss, /FloatingPillEnd[\s\S]*?color\.Critical\.Container/);

  assert.match(bar, /<SynaraSegmentedControl/);
  assert.match(bar, /tone:\s*'critical'/);
  assert.match(barCss, /prefers-contrast: more/);
  assert.match(barCss, /prefers-reduced-motion: reduce/);

  assert.match(audioCss, /SpeedButton[\s\S]*?height: toRem\(32\)/);
  assert.match(audioCss, /--synara-control-outline/);
});

test('shared foundations maintain reduced-transparency, high-contrast, toast tones, and focus rings', () => {
  const indexCss = read('src/index.css');
  const containerCss = read('src/app/styles/ContainerColor.css.ts');
  const depthCss = read('src/app/styles/Depth.css.ts');
  const focusRingCss = read('src/app/styles/FocusRing.css.ts');
  const toastHost = read('src/app/components/toast/ToastHost.tsx');
  const segmented = read('src/app/components/ui/SynaraSegmentedControl.tsx');
  const segmentedCss = read('src/app/components/ui/SynaraSegmentedControl.css.ts');
  const widgets = read('src/app/features/room/RoomWidgetsPanel.tsx');

  assert.match(indexCss, /prefers-reduced-transparency: reduce/);
  assert.match(containerCss, /prefers-contrast: more/);
  assert.match(depthCss, /export const interactiveInputWell/);
  assert.match(focusRingCss, /\[role="separator"\]:focus-visible/);
  assert.match(toastHost, /Icons\.Warning/);
  assert.match(toastHost, /Icons\.Info/);
  assert.match(toastHost, /Icons\.Check/);
  assert.match(segmented, /data-disabled/);
  assert.match(segmentedCss, /data-disabled=true/);
  assert.match(widgets, /<Switch[\s\S]*?variant="Primary"/);
});

test('ADR 0007 OS approval notifications exclude Approve always and in-app card requires confirmation', () => {
  const approvalsUtil = read('src/app/utils/agentApprovals.ts');
  const approvalCard = read('src/app/components/agent-approval/AgentApprovalCard.tsx');

  assert.match(approvalsUtil, /reason:\s*'approve-always-requires-in-app-confirmation'/);
  assert.match(approvalCard, /confirmApproveAlways/);
  assert.match(approvalCard, /Confirm approve always/);
});

test('ADR 0007 active Live Voice mic visibility, attribution, privacy masking, and UTD recovery invariants hold', () => {
  const generalVoice = read('src/app/features/room/GeneralLiveVoiceModal.tsx');
  const voiceBar = read('src/app/features/room/LiveVoiceBar.tsx');
  const voiceController = read('src/app/features/room/LiveVoiceController.tsx');
  const secretStorage = read('src/app/components/SecretStorage.tsx');
  const backupRestore = read('src/app/components/BackupRestore.tsx');
  const timeline = read('src/app/features/room/NativeTimelinePresenter.tsx');
  const shortcuts = read('src/app/features/desktop-keyboard/DesktopAppShortcuts.tsx');
  const toastHost = read('src/app/components/toast/ToastHost.tsx');
  const widgets = read('src/app/features/room/RoomWidgetsPanel.tsx');

  // Floating pill stays visible for active room sessions too (not gated solely on general sessions)
  assert.match(generalVoice, /isRoomSession/);
  assert.match(voiceBar, /Delegating ·/);
  assert.match(voiceController, /tone:\s*'critical'/);

  // Recovery keys are masked by default with explicit reveal/hide controls
  assert.match(secretStorage, /revealed \? 'Hide' : 'Reveal'/);
  assert.match(backupRestore, /Reveal key/);
  assert.match(backupRestore, /Hide key/);

  // UTD messages offer inline recovery instead of a dead passive string
  assert.match(timeline, /Verify device|Restore from Recovery/);

  // Shortcuts defer to open alertdialogs; critical toasts mount role="alert" conditionally
  assert.match(shortcuts, /\[role="alertdialog"\]/);
  assert.match(toastHost, /role="alert"/);
  assert.doesNotMatch(widgets, /Allow sending m\.room\.message/);
});

test('ADR 0007 user-facing copy stays free of internal type leaks, raw jargon, and known typos', () => {
  const checkedFiles = [
    'src/app/pages/client/inbox/Notifications.tsx',
    'src/app/pages/auth/register/PasswordRegisterForm.tsx',
    'src/app/features/lobby/SpaceHierarchy.tsx',
    'src/app/features/common-settings/permissions/Powers.tsx',
    'src/app/components/join-address-prompt/JoinAddressPrompt.tsx',
    'src/app/features/room-settings/permissions/usePermissionItems.ts',
    'src/app/features/space-settings/permissions/usePermissionItems.ts',
    'src/app/features/settings/advanced/Advanced.tsx',
    'src/app/features/settings/appearance/Appearance.tsx',
    'src/app/features/create-chat/CreateChat.tsx',
    'src/app/features/create-room/CreateRoom.tsx',
    'src/app/features/common-settings/general/RoomEncryption.tsx',
  ];
  const bannedCopy = [
    /NotificationsRoomReading Tombstone/,
    /please choosing more strong/i,
    /does not contains/i,
    /Founding members has/i,
    /Addresses looks like/i,
    /Change All Permission\b/,
    /Experimental MSC4362/,
    /OKLCH-calibrated/,
  ];

  for (const relPath of checkedFiles) {
    const src = read(relPath);
    for (const pattern of bannedCopy) {
      assert.doesNotMatch(src, pattern, `${relPath} must not contain banned copy ${pattern}`);
    }
  }
});
