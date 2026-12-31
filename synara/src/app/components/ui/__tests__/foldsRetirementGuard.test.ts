import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

const read = (relPath: string): string => readFileSync(join(process.cwd(), relPath), 'utf8');
const readCode = (relPath: string): string =>
  read(relPath)
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/^\s*\/\/.*$/gm, '');

const RETIRED_FOLDS_EXPORTS = [
  'Spinner',
  'Badge',
  'Switch',
  'Line',
  'Header',
  'Avatar',
  'AvatarImage',
  'AvatarFallback',
  'Chip',
  'Button',
  'IconButton',
  'Checkbox',
  'ProgressBar',
  'Input',
  'TextArea',
  'Scroll',
  'Overlay',
  'OverlayBackdrop',
  'OverlayCenter',
  'OverlayContainerProvider',
  'Dialog',
  'Modal',
  'Menu',
  'MenuItem',
  'PopOut',
  'PopOutContainerProvider',
  'Tooltip',
  'TooltipProvider',
  'TooltipContainerProvider',
  'RectCords',
  'Position',
  'percent',
  'Box',
  'Text',
  'as',
  'Icon',
  'Icons',
  'IconSrc',
  'IconName',
];

const THEME_EXPORTS = [
  'color',
  'config',
  'configClass',
  'vars',
  'varsClass',
  'toRem',
  'pxToRem',
  'DefaultReset',
  'FocusOutline',
  'Disabled',
  'RadiiVariant',
  'ContainerColor',
  'MainColor',
];

const walkAllFiles = (dir: string): string[] =>
  readdirSync(dir).flatMap((entry) => {
    const full = join(dir, entry);
    if (statSync(full).isDirectory()) {
      return entry === 'node_modules' || entry === 'dist' || entry === 'build'
        ? []
        : walkAllFiles(full);
    }
    return /\.(ts|tsx|js|jsx|mjs|css)$/.test(entry) ? [full] : [];
  });

test('folds package is uninstalled and no source or e2e file imports from folds', () => {
  const pkg = JSON.parse(read('package.json')) as Record<
    string,
    Record<string, string> | undefined
  >;
  for (const field of [
    'dependencies',
    'devDependencies',
    'optionalDependencies',
    'peerDependencies',
  ]) {
    assert.equal(pkg[field]?.folds, undefined, `folds must not remain in package.json ${field}`);
  }

  const offenders: string[] = [];
  const importPattern =
    /(?:from\s+|import\s*\(\s*|import\s+|require\s*\(\s*|@import\s+(?:url\s*\(\s*)?)['"]?folds(?:\/[^'")\s]*)?['"]?/g;

  for (const root of ['src', 'e2e']) {
    for (const file of walkAllFiles(join(process.cwd(), root))) {
      if (file.endsWith('foldsRetirementGuard.test.ts')) continue;
      const src = readFileSync(file, 'utf8');
      for (const match of src.matchAll(importPattern)) {
        offenders.push(`${file.replace(`${process.cwd()}/`, '')}: ${match[0]}`);
      }
    }
  }

  assert.deepEqual(offenders, []);
});

test('owned theme layer stays free of React/tsx imports', () => {
  const themeDir = join(process.cwd(), 'src/app/theme');
  for (const file of readdirSync(themeDir)) {
    assert.equal(file.endsWith('.tsx'), false, `theme file must not be .tsx: ${file}`);
    const src = readFileSync(join(themeDir, file), 'utf8');
    assert.doesNotMatch(src, /from\s+['"](?:react|\.\.\/components\/ui)/);
  }
  const themeIndex = read('src/app/theme/index.ts');
  for (const name of THEME_EXPORTS) {
    assert.match(themeIndex, new RegExp(`\\b${name}\\b`), `theme/index.ts missing ${name}`);
  }
});

test('Synara retired-folds primitives preserve ADR 0006 accessibility invariants', () => {
  const uiIndex = readCode('src/app/components/ui/index.ts');
  const settingTile = readCode('src/app/components/setting-tile/SettingTile.tsx');
  const spinner = readCode('src/app/components/ui/Spinner.tsx');
  const spinnerCss = readCode('src/app/components/ui/Spinner.css.ts');
  const badge = readCode('src/app/components/ui/Badge.tsx');
  const badgeCss = readCode('src/app/components/ui/Badge.css.ts');
  const switchTsx = readCode('src/app/components/ui/Switch.tsx');
  const switchCss = readCode('src/app/components/ui/Switch.css.ts');
  const lineTsx = readCode('src/app/components/ui/Line.tsx');
  const lineCss = readCode('src/app/components/ui/Line.css.ts');

  for (const name of RETIRED_FOLDS_EXPORTS) {
    assert.match(uiIndex, new RegExp(`export\\s*\\{[^}]*\\b${name}\\b`));
  }
  assert.match(settingTile, /import\s*\{[^}]*\bSwitch\b[^}]*\}\s*from\s*'\.\.\/ui'/);
  assert.match(settingTile, /after\.type === Switch/);

  assert.match(spinner, /aria-hidden="true"/);
  assert.match(spinner, /'status'/);
  assert.match(spinnerCss, /continuousMotion\(/);
  assert.match(spinnerCss, /prefers-reduced-motion: reduce/);

  assert.match(badge, /AsBadge = 'span'/);
  assert.match(badgeCss, /prefers-contrast: more/);
  assert.match(badgeCss, /&:focus-visible/);
  assert.match(badgeCss, /&:disabled, &\[aria-disabled=true\]/);

  assert.match(switchTsx, /role="switch"/);
  assert.match(switchTsx, /aria-checked=\{value\}/);
  assert.match(switchTsx, /type="button"/);
  assert.match(switchTsx, /css\.SwitchThumb[^>]*aria-hidden="true"/);
  assert.match(switchCss, /prefers-reduced-motion: reduce/);
  assert.match(switchCss, /prefers-contrast: more/);
  assert.match(switchCss, /\[aria-checked=false\]:not\(:disabled\):not\(\[aria-disabled=true\]\)/);
  assert.match(switchCss, /&:focus-visible/);
  assert.match(switchCss, /&:disabled, &\[aria-disabled=true\]/);

  assert.match(lineTsx, /AsLine = 'div'/);
  assert.match(lineCss, /Horizontal:/);
  assert.match(lineCss, /Vertical:/);

  const headerTsx = readCode('src/app/components/ui/Header.tsx');
  const headerCss = readCode('src/app/components/ui/Header.css.ts');
  const avatarTsx = readCode('src/app/components/ui/Avatar.tsx');
  const avatarCss = readCode('src/app/components/ui/Avatar.css.ts');
  const chipTsx = readCode('src/app/components/ui/Chip.tsx');
  const chipCss = readCode('src/app/components/ui/Chip.css.ts');

  assert.match(headerTsx, /AsHeader = 'header'/);
  assert.match(headerCss, /height: '2\.5rem'/);
  assert.match(avatarTsx, /AsAvatar = 'span'/);
  assert.match(avatarCss, /&:focus-visible/);
  assert.match(avatarCss, /&:disabled, &\[aria-disabled=true\]/);
  assert.match(avatarCss, /AvatarImage = style\(\[\s*DefaultReset,/);
  assert.match(avatarCss, /AvatarFallback = style\(\[\s*DefaultReset,/);
  assert.match(chipTsx, /data-ui-before=/);
  assert.match(chipTsx, /data-ui-after=/);
  assert.match(chipCss, /prefers-reduced-motion: reduce/);
  assert.match(chipCss, /prefers-contrast: more/);
  assert.match(chipCss, /boxShadow: `inset 0 0 0/);
  assert.match(chipCss, /span&:not\(\[role=button\]\), div&:not\(\[role=button\]\)/);
  assert.match(chipCss, /&:focus-visible/);
  assert.match(chipCss, /&:disabled, &\[aria-disabled=true\]/);

  const buttonTsx = readCode('src/app/components/ui/Button.tsx');
  const buttonCss = readCode('src/app/components/ui/Button.css.ts');
  const iconButtonTsx = readCode('src/app/components/ui/IconButton.tsx');
  const iconButtonCss = readCode('src/app/components/ui/IconButton.css.ts');
  const checkboxTsx = readCode('src/app/components/ui/Checkbox.tsx');
  const checkboxCss = readCode('src/app/components/ui/Checkbox.css.ts');
  const progressBarTsx = readCode('src/app/components/ui/ProgressBar.tsx');
  const progressBarCss = readCode('src/app/components/ui/ProgressBar.css.ts');

  assert.match(buttonTsx, /data-ui-before=/);
  assert.match(buttonTsx, /data-ui-after=/);
  assert.match(buttonCss, /&:focus-visible/);
  assert.match(buttonCss, /&:disabled, &\[aria-disabled=true\]/);
  assert.match(buttonCss, /prefers-contrast: more/);

  assert.match(iconButtonTsx, /AsIconButton = 'button'/);
  assert.match(iconButtonCss, /&:focus-visible/);
  assert.match(iconButtonCss, /&:disabled, &\[aria-disabled=true\]/);
  assert.match(iconButtonCss, /prefers-contrast: more/);

  assert.match(checkboxTsx, /type="checkbox"/);
  assert.match(checkboxTsx, /aria-hidden="true"/);
  assert.match(checkboxCss, /&:focus-visible/);
  assert.match(checkboxCss, /&:disabled, &\[aria-disabled=true\]/);
  assert.match(checkboxCss, /prefers-contrast: more/);

  assert.match(progressBarTsx, /role="progressbar"/);
  assert.match(progressBarCss, /continuousMotion\(/);
  assert.match(progressBarCss, /prefers-reduced-motion: reduce/);

  const inputTsx = readCode('src/app/components/ui/Input.tsx');
  const inputCss = readCode('src/app/components/ui/Input.css.ts');
  const textAreaTsx = readCode('src/app/components/ui/TextArea.tsx');
  const textAreaCss = readCode('src/app/components/ui/TextArea.css.ts');
  const scrollTsx = readCode('src/app/components/ui/Scroll.tsx');
  const scrollCss = readCode('src/app/components/ui/Scroll.css.ts');

  assert.match(inputTsx, /data-ui-before=/);
  assert.match(inputTsx, /data-ui-after=/);
  assert.match(inputCss, /&:has\(input:focus-visible\)/);
  assert.match(inputCss, /&:has\(input:disabled\)/);
  assert.match(inputCss, /prefers-contrast: more/);

  assert.match(textAreaTsx, /<textarea/);
  assert.match(textAreaCss, /&:focus-visible/);
  assert.match(textAreaCss, /&:disabled, &\[aria-disabled=true\]/);
  assert.match(textAreaCss, /prefers-contrast: more/);

  assert.match(scrollTsx, /data-x-scrollbar-width/);
  assert.match(scrollTsx, /data-y-scrollbar-width/);
  assert.match(scrollCss, /compoundVariants:/);

  const overlayCss = readCode('src/app/components/ui/Overlay.css.ts');
  const dialogCss = readCode('src/app/components/ui/Dialog.css.ts');
  const modalCss = readCode('src/app/components/ui/Modal.css.ts');
  const menuItemCss = readCode('src/app/components/ui/MenuItem.css.ts');
  const popOutTsx = readCode('src/app/components/ui/PopOut.tsx');
  const tooltipTsx = readCode('src/app/components/ui/Tooltip.tsx');
  const tooltipCss = readCode('src/app/components/ui/Tooltip.css.ts');

  assert.match(overlayCss, /prefers-reduced-motion: reduce/);
  assert.match(dialogCss, /prefers-reduced-motion: reduce/);
  assert.match(modalCss, /prefers-reduced-motion: reduce/);
  assert.match(menuItemCss, /&:focus-visible/);
  assert.match(menuItemCss, /&:disabled, &\[aria-disabled=true\]/);
  assert.match(popOutTsx, /data-pop-out="true"/);
  assert.match(popOutTsx, /data-pop-out-container="true"/);
  assert.match(tooltipTsx, /role="tooltip"/);
  assert.match(tooltipCss, /prefers-reduced-motion: reduce/);

  const boxTsx = readCode('src/app/components/ui/Box.tsx');
  const boxCss = readCode('src/app/components/ui/Box.css.ts');
  const textTsx = readCode('src/app/components/ui/Text.tsx');
  const textCss = readCode('src/app/components/ui/Text.css.ts');

  assert.match(boxTsx, /AsBox = 'div'/);
  assert.match(boxCss, /minWidth: 0/);
  assert.match(textTsx, /AsText = 'p'/);
  assert.match(textCss, /textOverflow: 'ellipsis'/);
});
