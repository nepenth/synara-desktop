import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

const read = (relPath: string): string => readFileSync(join(process.cwd(), relPath), 'utf8');
const readRepo = (relPath: string): string =>
  readFileSync(join(process.cwd(), '..', relPath), 'utf8');

test('ADR 0006 and ADR 0007 are indexed, properly statused, and vendor-neutral across ADRs and rollout plan', () => {
  const adr0006 = readRepo('docs/adr/0006-interactive-control-design-language.md');
  const adr0007 = readRepo('docs/adr/0007-holistic-ux-interaction-architecture.md');
  const readme = readRepo('docs/adr/README.md');
  const plan0006 = readRepo('docs/ux-audit/adr-0006-app-wide-beta-plan.md');
  const plan0007 = readRepo('docs/ux-audit/adr-0007-holistic-ux-audit-and-plan.md');

  assert.match(adr0006, /Status:\s*(Proposed|Accepted)/);
  assert.match(adr0007, /Status:\s*(Proposed|Accepted)/);
  assert.match(readme, /0006-interactive-control-design-language\.md/);
  assert.match(readme, /0007-holistic-ux-interaction-architecture\.md/);

  const vendorRegex =
    /\b(Google|Apple|Microsoft|Atlassian|IBM|Ant Design|Material Design|Fluent|Carbon|Human Interface Guidelines)\b/i;
  assert.doesNotMatch(adr0006, vendorRegex, 'ADR 0006 must remain vendor-neutral');
  assert.doesNotMatch(adr0007, vendorRegex, 'ADR 0007 must remain vendor-neutral');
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
