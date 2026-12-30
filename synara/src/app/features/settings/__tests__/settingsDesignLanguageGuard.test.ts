import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

const read = (relPath: string): string => readFileSync(join(process.cwd(), relPath), 'utf8');

const walkTsx = (dir: string): string[] =>
  readdirSync(dir).flatMap((entry) => {
    const full = join(dir, entry);
    if (statSync(full).isDirectory()) return entry === '__tests__' ? [] : walkTsx(full);
    return full.endsWith('.tsx') ? [full] : [];
  });

test('every Settings Switch uses variant="Primary" (docs/settings-design-language.md)', () => {
  const missingVariant: string[] = [];
  const roots = [
    join(process.cwd(), 'src/app/features/settings'),
    join(process.cwd(), 'src/app/features/common-settings'),
  ];
  for (const root of roots) {
    for (const file of walkTsx(root)) {
      const src = readFileSync(file, 'utf8');
      for (const match of src.matchAll(/<Switch\b[^>]*?\/>/gs)) {
        if (!/variant="Primary"/.test(match[0])) {
          const line = src.slice(0, match.index).split('\n').length;
          missingVariant.push(`${file.replace(`${process.cwd()}/`, '')}:${line}`);
        }
      }
    }
  }
  assert.deepEqual(missingVariant, []);
});

test('Settings IconButtons remain keyboard reachable (no tabIndex={-1})', () => {
  const unreachable: string[] = [];
  for (const file of walkTsx(join(process.cwd(), 'src/app/features/settings'))) {
    const src = readFileSync(file, 'utf8');
    for (const match of src.matchAll(/<IconButton\b[^>]*?>/gs)) {
      if (/tabIndex=\{-1\}/.test(match[0])) {
        const line = src.slice(0, match.index).split('\n').length;
        unreachable.push(`${file.replace(`${process.cwd()}/`, '')}:${line}`);
      }
    }
  }
  assert.deepEqual(unreachable, []);
});

test('Settings design-language primitives enforce resting affordance, focus, and semantics', () => {
  const selectButton = read('src/app/features/settings/SettingsSelectButton.tsx');
  assert.match(selectButton, /fill="Soft"/);
  assert.match(selectButton, /\boutlined\b/);
  assert.match(selectButton, /aria-haspopup="menu"/);
  assert.match(selectButton, /aria-expanded=\{expanded\}/);
  assert.match(selectButton, /Icons\.ArrowUpDown/);

  const passwordInput = read('src/app/components/password-input/PasswordInput.tsx');
  assert.match(passwordInput, /outlined = true/);

  const segmented = read('src/app/components/ui/SynaraSegmentedControl.tsx');
  assert.match(segmented, /ArrowRight/);
  assert.match(segmented, /ArrowLeft/);
  assert.match(segmented, /Home/);
  assert.match(segmented, /End/);

  const desktopIntegration = read('src/app/features/settings/diagnostics/DesktopIntegration.tsx');
  assert.match(
    desktopIntegration,
    /<Chip as="span" variant=\{badgeVariant\} radii="Pill" outlined>/
  );

  const deviceTile = read('src/app/features/settings/devices/DeviceTile.tsx');
  assert.doesNotMatch(deviceTile, /<Chip[^>]*onClick=/);

  const permissionGroups = read(
    'src/app/features/common-settings/permissions/PermissionGroups.tsx'
  );
  assert.match(permissionGroups, /<SettingsSelectButton/);
  assert.doesNotMatch(permissionGroups, /<Chip[^>]*onClick=/);

  const roomAddress = read('src/app/features/common-settings/general/RoomAddress.tsx');
  assert.doesNotMatch(roomAddress, /<Chip[^>]*onClick=/);

  const synaraButtonCss = read('src/app/components/ui/SynaraButton.css.ts');
  assert.match(synaraButtonCss, /gap: toRem\(8\)/);
  assert.match(synaraButtonCss, /borderRadius: toRem\(8\)/);
  assert.match(synaraButtonCss, /--synara-control-button-bg/);
});

test('Voice Settings uses canonical segmented controls, PasswordInput, InlineMessage, and ConfirmDialog', () => {
  const voice = read('src/app/features/settings/voice/Voice.tsx');
  assert.match(voice, /<SynaraSegmentedControl/);
  assert.match(voice, /<PasswordInput/);
  assert.match(voice, /<InlineMessage tone="critical"/);
  assert.match(voice, /<ConfirmDialog/);
  assert.doesNotMatch(voice, /className=\{SettingsQuietControl\}[\s\S]{0,120}fill="Solid"/);
});

test('Settings design language spec, ADR 0006, and information architecture docs are in sync', () => {
  const repoRoot = join(process.cwd(), '..');
  const specPath = join(repoRoot, 'docs/settings-design-language.md');
  const iaPath = join(repoRoot, 'docs/settings-information-architecture.md');
  const adrPath = join(repoRoot, 'docs/adr/0006-interactive-control-design-language.md');
  assert.equal(existsSync(specPath), true, 'docs/settings-design-language.md must exist');
  assert.equal(existsSync(adrPath), true, 'ADR 0006 must exist');
  const adr = readFileSync(adrPath, 'utf8');
  assert.doesNotMatch(
    adr,
    /\b(Google|Apple|Microsoft|Atlassian|IBM|Ant Design|Material Design|Fluent|Carbon|Human Interface Guidelines)\b/i,
    'ADR 0006 must stay vendor-neutral'
  );
  const ia = readFileSync(iaPath, 'utf8');
  assert.match(ia, /settings-design-language\.md/);
  assert.match(ia, /\|\s*AI & Agents\s*\|\s*Voice assistant/);

  const css = read('src/index.css');
  assert.match(css, /--synara-space-1:\s*4px/);
  assert.match(css, /--synara-space-2:\s*8px/);
  assert.match(css, /--synara-control-outline:/);
  assert.match(css, /--synara-control-field-bg:/);
  assert.match(css, /--synara-control-button-bg:/);
  assert.match(css, /--synara-control-tonal-bg:/);
});
