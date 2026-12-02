import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { DARK_THEME_ACCENT_COLOR, DEFAULT_ACCENT_COLOR } from '../themeAccent';
import { CURATED_THEMES, curatedThemeTokensForKind } from '../themeCatalog';
import {
  DEFAULT_THEME_BASE_COLOR,
  deriveThemeSurfaceRamp,
  MUTED_TEXT_OPACITY,
  THEME_BASE_PRESETS,
  type ThemeRampKind,
  type ThemeSurfaceRamp,
} from '../themeBase';

// A WCAG 2.2 contrast helper independent of chroma-js, so the ramp's own
// arithmetic is checked rather than reused.
type Rgb = [number, number, number];

const hexRgb = (hex: string): Rgb => {
  const value = hex.replace('#', '');
  return [0, 2, 4].map((at) => parseInt(value.slice(at, at + 2), 16)) as Rgb;
};

const hslRgb = (hue: number, saturation: number, lightness: number): Rgb => {
  const s = saturation / 100;
  const l = lightness / 100;
  const k = (n: number) => (n + hue / 30) % 12;
  const a = s * Math.min(l, 1 - l);
  const f = (n: number) => l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)));
  return [f(0), f(8), f(4)].map((channel) => Math.round(channel * 255)) as Rgb;
};

const parseRgba = (value: string): { rgb: Rgb; alpha: number } => {
  const parts = value.match(/[\d.]+/g)?.map(Number) ?? [];
  return { rgb: [parts[0], parts[1], parts[2]], alpha: parts[3] ?? 1 };
};

const luminance = ([r, g, b]: Rgb): number => {
  const linear = (channel: number) => {
    const c = channel / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
};

const contrast = (a: Rgb, b: Rgb): number => {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
};

/** `foreground` at `alpha` composited over `background`. */
const over = (foreground: Rgb, background: Rgb, alpha: number): Rgb =>
  foreground.map((channel, i) => channel * alpha + background[i] * (1 - alpha)) as Rgb;

const KINDS: ThemeRampKind[] = ['light', 'dark'];

/** Every derived surface text can sit on, for every base-colour preset. */
const surfaces = (ramp: ThemeSurfaceRamp): Record<string, Rgb> => ({
  rail: hexRgb(ramp.background.Container),
  roomList: hexRgb(ramp.surface.Container),
  roomListHover: hexRgb(ramp.surface.ContainerHover),
  selectedRow: hexRgb(ramp.content.selectedSurface),
  chat: hexRgb(ramp.surfaceVariant.Container),
  chatHover: hexRgb(ramp.surfaceVariant.ContainerHover),
  composer: hexRgb(ramp.secondaryContainer.Container),
});

const eachSurface = (
  check: (kind: ThemeRampKind, ramp: ThemeSurfaceRamp, name: string, surface: Rgb) => void
) => {
  KINDS.forEach((kind) =>
    THEME_BASE_PRESETS.forEach((preset) => {
      const ramp = deriveThemeSurfaceRamp(preset.hex, kind);
      Object.entries(surfaces(ramp)).forEach(([name, surface]) =>
        check(kind, ramp, `${preset.id} ${kind} ${name}`, surface)
      );
    })
  );
};

test('the contrast helper matches known WCAG ratios', () => {
  assert.equal(contrast([0, 0, 0], [255, 255, 255]).toFixed(1), '21.0');
  assert.equal(contrast(hexRgb('#767676'), [255, 255, 255]).toFixed(2), '4.54');
  assert.deepEqual(hslRgb(213, 100, 35), hexRgb('#0050b3'));
});

test('secondary text (read rooms, timestamps, placeholder) is AA on every text surface', () => {
  eachSurface((_kind, ramp, label, surface) => {
    // The rail holds only avatars and icons; secondary text never sits on it.
    if (label.endsWith(' rail')) return;
    const ratio = contrast(hexRgb(ramp.content.secondary), surface);
    assert.ok(ratio >= 4.5, `${label}: secondary ${ratio.toFixed(2)}`);
  });
});

test('the default OKLCH ramp keeps calm secondary text contrast on light and dark', () => {
  const light = deriveThemeSurfaceRamp(DEFAULT_THEME_BASE_COLOR, 'light');
  assert.ok(
    contrast(hexRgb(light.content.secondary), hexRgb(light.surfaceVariant.Container)) >= 5.5
  );
  assert.ok(contrast(hexRgb(light.content.secondary), hexRgb(light.surface.Container)) >= 4.5);
  const dark = deriveThemeSurfaceRamp(DEFAULT_THEME_BASE_COLOR, 'dark');
  assert.ok(contrast(hexRgb(dark.content.secondary), hexRgb(dark.surfaceVariant.Container)) >= 5.5);
  assert.ok(contrast(hexRgb(dark.content.secondary), hexRgb(dark.surface.Container)) >= 4.5);
});

test('priority="300" text keeps AA at the muted opacity on every surface', () => {
  eachSurface((kind, ramp, label, surface) => {
    const muted = over(hexRgb(ramp.content.primary), surface, MUTED_TEXT_OPACITY[kind]);
    const ratio = contrast(muted, surface);
    assert.ok(ratio >= 4.5, `${label}: muted primary ${ratio.toFixed(2)}`);
  });
  // folds' 0.75 failed in light (header topic 4.26, room list 3.97).
  assert.ok(MUTED_TEXT_OPACITY.light > 0.75);
});

test('the spoiler label is AA on the spoiler fill', () => {
  KINDS.forEach((kind) =>
    THEME_BASE_PRESETS.forEach((preset) => {
      const ramp = deriveThemeSurfaceRamp(preset.hex, kind);
      const ratio = contrast(hexRgb(ramp.content.primary), hexRgb(ramp.richText.spoilerBackground));
      assert.ok(ratio >= 4.5, `${preset.id} ${kind}: spoiler label ${ratio.toFixed(2)}`);
    })
  );
});

test('the folds focus ring reaches 3:1 on every surface', () => {
  eachSurface((_kind, ramp, label, surface) => {
    const ring = parseRgba(ramp.focusRing);
    const ratio = contrast(over(ring.rgb, surface, ring.alpha), surface);
    assert.ok(ratio >= 3, `${label}: focus ring ${ratio.toFixed(2)}`);
  });
  const colors = readFileSync('src/colors.css.ts', 'utf8');
  assert.match(colors, /FocusRing: 'rgba\(15, 17, 21, 0\.55\)'/);
});

test('Primary.Main focus outlines (room list, fields, Following bar) reach 3:1', () => {
  eachSurface((kind, _ramp, label, surface) => {
    const primary = hexRgb(kind === 'dark' ? DARK_THEME_ACCENT_COLOR : DEFAULT_ACCENT_COLOR);
    const ratio = contrast(primary, surface);
    assert.ok(ratio >= 3, `${label}: Primary.Main ${ratio.toFixed(2)}`);
  });
});

const cssBlock = (css: string, selector: string): string => {
  const start = css.indexOf(`${selector} {`);
  assert.ok(start >= 0, `missing ${selector}`);
  return css.slice(start, css.indexOf('}', start));
};

const hslVar = (block: string, name: string): Rgb => {
  const match = block.match(new RegExp(`${name}: hsl\\((\\d+)(?:deg)?,? (\\d+)%,? (\\d+)%\\)`));
  assert.ok(match, `missing ${name}`);
  return hslRgb(Number(match[1]), Number(match[2]), Number(match[3]));
};

test('links, user colors and avatar initials are AA on every surface', () => {
  const css = readFileSync('src/index.css', 'utf8');
  const blocks: Record<ThemeRampKind, string> = {
    light: cssBlock(css, ':root'),
    dark: cssBlock(css, '.dark-theme,\n.butter-theme'),
  };
  eachSurface((kind, ramp, label, surface) => {
    const block = blocks[kind];
    const link = contrast(hslVar(block, '--tc-link'), surface);
    assert.ok(link >= 4.5, `${label}: link ${link.toFixed(2)}`);
    for (let n = 1; n <= 8; n += 1) {
      const userColor = hslVar(block, `--mx-uc-${n}`);
      const name = contrast(userColor, surface);
      assert.ok(name >= 4.5, `${label}: --mx-uc-${n} ${name.toFixed(2)}`);
      // Fallback avatars draw Surface.Container initials on the user colour.
      const initials = contrast(hexRgb(ramp.surface.Container), userColor);
      assert.ok(initials >= 4.5, `${label}: initials on --mx-uc-${n} ${initials.toFixed(2)}`);
    }
  });
});

// Wave 3 room-list hierarchy: read names secondary, unread primary, muted
// tertiary; the selected row is Primary.OnContainer on Primary.Container.
const PRIMARY_CONTAINER: Record<ThemeRampKind, { fill: string; on: string }> = {
  light: { fill: '#D4E2FC', on: '#10327A' },
  dark: { fill: '#182B4A', on: '#EAF3FF' },
};

test('the colors.css.ts Primary container pair is the one checked here', () => {
  const colors = readFileSync('src/colors.css.ts', 'utf8');
  KINDS.forEach((kind) => {
    const { fill, on } = PRIMARY_CONTAINER[kind];
    assert.match(colors, new RegExp(`Container: '${fill}',[\\s\\S]{0,160}OnContainer: '${on}'`));
  });
});

test('room-list reading roles are AA on the list and its hover tint (muted included)', () => {
  KINDS.forEach((kind) =>
    THEME_BASE_PRESETS.forEach((preset) => {
      const ramp = deriveThemeSurfaceRamp(preset.hex, kind);
      const list = { rest: ramp.surface.Container, hover: ramp.surface.ContainerHover };
      Object.entries(list).forEach(([state, surface]) => {
        (['primary', 'secondary', 'tertiary'] as const).forEach((role) => {
          const ratio = contrast(hexRgb(ramp.content[role]), hexRgb(surface));
          assert.ok(ratio >= 4.5, `${preset.id} ${kind} ${state}: ${role} ${ratio.toFixed(2)}`);
        });
        // The unread gutter marker (primary) is a graphic: 3:1.
        assert.ok(contrast(hexRgb(ramp.content.primary), hexRgb(surface)) >= 3);
      });
      // Each step down the hierarchy is darker/lighter than the one above it.
      const surface = hexRgb(list.rest);
      const [p, s, t] = (['primary', 'secondary', 'tertiary'] as const).map((role) =>
        contrast(hexRgb(ramp.content[role]), surface)
      );
      assert.ok(p > s && s >= t, `${preset.id} ${kind}: ${p} > ${s} >= ${t}`);
    })
  );
});

test('the selected row is AA and visibly stronger than hover on every list surface', () => {
  KINDS.forEach((kind) => {
    const { fill, on } = PRIMARY_CONTAINER[kind];
    const name = contrast(hexRgb(on), hexRgb(fill));
    assert.ok(name >= 7, `${kind}: selected name ${name.toFixed(2)}`);
    THEME_BASE_PRESETS.forEach((preset) => {
      const ramp = deriveThemeSurfaceRamp(preset.hex, kind);
      const list = hexRgb(ramp.surface.Container);
      const selected = contrast(hexRgb(fill), list);
      const hover = contrast(hexRgb(ramp.surface.ContainerHover), list);
      assert.ok(selected > hover, `${preset.id} ${kind}: selected ${selected} vs hover ${hover}`);
      // Tertiary state glyphs left on a selected row would still read as graphics.
      const glyph = contrast(hexRgb(ramp.content.tertiary), hexRgb(fill));
      assert.ok(glyph >= 3, `${preset.id} ${kind}: tertiary on selected ${glyph.toFixed(2)}`);
    });
  });
});

test('all 6 curated OKLCH themes pass WCAG AA/AAA across accents, links, selected rows, and reading roles', () => {
  for (const curated of CURATED_THEMES) {
    for (const kind of KINDS) {
      const tokens = curatedThemeTokensForKind(curated.id, kind);
      const ramp = deriveThemeSurfaceRamp(tokens.baseHex, kind);
      const chat = hexRgb(ramp.surfaceVariant.Container);
      const nav = hexRgb(ramp.surface.Container);
      const label = `${curated.id} ${kind}`;

      assert.ok(contrast(hexRgb(tokens.accentHex), chat) >= 4.5, `${label}: accent on chat`);
      assert.ok(
        contrast(hexRgb(tokens.onAccentHex), hexRgb(tokens.accentHex)) >= 4.5,
        `${label}: onAccent on accent`
      );
      assert.ok(contrast(hexRgb(tokens.linkHex), chat) >= 4.5, `${label}: link on chat`);
      assert.ok(contrast(hexRgb(tokens.linkHex), nav) >= 4.5, `${label}: link on nav`);
      assert.ok(
        contrast(hexRgb(tokens.selectedForeground), hexRgb(tokens.selectedFill)) >= 7,
        `${label}: selected row text`
      );
      assert.ok(contrast(hexRgb(ramp.content.heading), chat) >= 12, `${label}: heading`);
      assert.ok(contrast(hexRgb(ramp.content.primary), chat) >= 8, `${label}: primary`);
      assert.ok(contrast(hexRgb(ramp.content.secondary), nav) >= 4.5, `${label}: secondary on nav`);
      assert.ok(contrast(hexRgb(ramp.content.tertiary), nav) >= 4.5, `${label}: tertiary on nav`);
    }
  }
});
