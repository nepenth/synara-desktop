import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

const read = (relPath: string): string => readFileSync(join(process.cwd(), relPath), 'utf8');

const walkSources = (dir: string): string[] =>
  readdirSync(dir).flatMap((entry) => {
    const full = join(dir, entry);
    if (statSync(full).isDirectory()) {
      return entry === '__tests__' || entry === 'node_modules' ? [] : walkSources(full);
    }
    return /\.(ts|tsx)$/.test(entry) ? [full] : [];
  });

test('Spinner, Badge, Switch, and Line are no longer imported from folds', () => {
  const retired = new Set(['Spinner', 'Badge', 'Switch', 'Line']);
  const offenders: string[] = [];

  for (const file of walkSources(join(process.cwd(), 'src'))) {
    const src = readFileSync(file, 'utf8');
    for (const match of src.matchAll(/import\s+(?:type\s+)?\{([^}]+)\}\s+from\s+'folds'/gs)) {
      for (const part of match[1].split(',')) {
        const cleaned = part
          .trim()
          .replace(/^type\s+/, '')
          .split(/\s+as\s+/)[0]
          .trim();
        if (retired.has(cleaned)) {
          offenders.push(`${file.replace(`${process.cwd()}/`, '')}: ${cleaned}`);
        }
      }
    }
  }

  assert.deepEqual(offenders, []);
});

test('Synara Spinner, Badge, Switch, and Line preserve ADR 0006 accessibility invariants', () => {
  const spinner = read('src/app/components/ui/Spinner.tsx');
  const spinnerCss = read('src/app/components/ui/Spinner.css.ts');
  const badgeCss = read('src/app/components/ui/Badge.css.ts');
  const switchTsx = read('src/app/components/ui/Switch.tsx');
  const switchCss = read('src/app/components/ui/Switch.css.ts');
  const lineTsx = read('src/app/components/ui/Line.tsx');

  assert.match(spinner, /aria-hidden="true"/);
  assert.match(spinner, /'status'/);
  assert.match(spinnerCss, /prefers-reduced-motion: reduce/);

  assert.match(badgeCss, /prefers-contrast: more/);
  assert.match(badgeCss, /&:focus-visible/);

  assert.match(switchTsx, /role="switch"/);
  assert.match(switchTsx, /aria-checked=\{value\}/);
  assert.match(switchTsx, /type="button"/);
  assert.match(switchCss, /prefers-reduced-motion: reduce/);
  assert.match(switchCss, /prefers-contrast: more/);
  assert.match(switchCss, /&:focus-visible/);

  assert.match(lineTsx, /AsLine = 'div'/);
});
