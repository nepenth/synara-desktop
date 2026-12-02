import chroma from 'chroma-js';

export const DEFAULT_THEME_BASE_COLOR = '#12161f';
export const THEME_BASE_COLOR_SETTING_KEY = 'themeBaseColor';

export const THEME_BASE_PRESETS = [
  { id: 'obsidian', hex: '#12161f', label: 'Obsidian' },
  { id: 'cobalt', hex: '#1c3366', label: 'Cobalt' },
  { id: 'teal', hex: '#0d6b64', label: 'Teal' },
  { id: 'slate', hex: '#475569', label: 'Slate' },
  { id: 'stone', hex: '#3d352e', label: 'Stone' },
  { id: 'rose', hex: '#882b4c', label: 'Rose' },
] as const;

const HEX_COLOR_REGEX = /^#[0-9a-f]{6}$/i;

export type ThemeRampKind = 'light' | 'dark';

/** Folds tokens each chrome column consumes after ThemeManager applies the ramp. */
export const THEME_CHROME_ROLES = {
  rail: 'background',
  roomList: 'surface',
  chat: 'surfaceVariant',
  composer: 'secondaryContainer',
} as const;

export type ThemeChromeRole = keyof typeof THEME_CHROME_ROLES;

export type ThemeSurfaceScale = {
  Container: string;
  ContainerHover: string;
  ContainerActive: string;
  ContainerLine: string;
  OnContainer: string;
};

export type ThemeSurfaceRamp = {
  background: ThemeSurfaceScale;
  surface: ThemeSurfaceScale;
  surfaceVariant: ThemeSurfaceScale;
  secondaryContainer: ThemeSurfaceScale;
  content: ThemeContentRoles;
  richText: ThemeRichTextRoles;
  chrome: string;
  overlay: string;
  shadow: string;
  focusRing: string;
};

/**
 * Semantic presentation colors for Matrix rich text. These are deliberately
 * derived from the chat reading surface rather than a generic Folds surface:
 * a generic token can resolve to the canvas itself and make formatting vanish.
 */
export type ThemeRichTextRoles = {
  readingSurface: string;
  readingSurfaceHover: string;
  inlineCodeBackground: string;
  inlineCodeBorder: string;
  inlineCodeForeground: string;
  codeBlockBackground: string;
  codeBlockBorder: string;
  spoilerBackground: string;
  spoilerHover: string;
  spoilerBorder: string;
  tableCanvas: string;
  tableHeader: string;
  tableOdd: string;
  tableEven: string;
  tableHover: string;
  contrastBorder: string;
  contrastForeground: string;
};

export type ThemeContentRoles = {
  heading: string;
  primary: string;
  secondary: string;
  tertiary: string;
  separator: string;
  selectedSurface: string;
  /** Recessed well (search bar, inputs, command blocks, composer well). */
  wellBackground: string;
  wellBorder: string;
  /** Elevated card (agent cards, settings cards, modals). */
  cardBackground: string;
  cardElevated: string;
  cardBorder: string;
  tableCanvas: string;
  tableHeader: string;
  tableOdd: string;
  tableEven: string;
  tableHover: string;
};

export type ThemeChromeColors = {
  rail: string;
  roomList: string;
  chat: string;
  composer: string;
};

export const normalizeThemeBaseColor = (value?: string): string | undefined => {
  if (!value) return undefined;
  const trimmed = value.trim();
  return HEX_COLOR_REGEX.test(trimmed) ? trimmed.toLowerCase() : undefined;
};

export const resolveThemeBaseColor = (value?: string): string =>
  normalizeThemeBaseColor(value) ?? DEFAULT_THEME_BASE_COLOR;

export const shouldApplyDerivedThemeRamp = (themeId: string | undefined): boolean =>
  themeId === 'light-theme' || themeId === 'dark-theme' || themeId === undefined;

const clamp = (value: number, min: number, max: number): number =>
  Math.min(max, Math.max(min, value));

/** Safe OKLCH -> hex helper; handles achromatic NaN hue cleanly. */
const oklchHex = (lightness: number, chromaValue: number, hue: number): string => {
  const safeL = clamp(lightness, 0, 1);
  const safeC = clamp(chromaValue, 0, 0.4);
  const safeH = Number.isNaN(hue) ? 255 : hue;
  return chroma.oklch(safeL, safeC, safeH).hex();
};

/** Safe OKLCH interpolation that falls back to Lab when either stop is achromatic. */
export const mixOklch = (from: string, to: string, ratio: number): string => {
  const [, fromC] = chroma(from).oklch();
  const [, toC] = chroma(to).oklch();
  const mode = fromC < 0.002 || toC < 0.002 ? 'oklab' : 'oklch';
  return chroma.mix(from, to, clamp(ratio, 0, 1), mode).hex();
};

const scaleFromOklchStops = (
  hue: number,
  chromaValue: number,
  stops: { container: number; hover: number; active: number; line: number },
  onContainer: string
): ThemeSurfaceScale => ({
  Container: oklchHex(stops.container, chromaValue, hue),
  ContainerHover: oklchHex(stops.hover, chromaValue * 0.96, hue),
  ContainerActive: oklchHex(stops.active, chromaValue * 0.94, hue),
  ContainerLine: oklchHex(stops.line, chromaValue * 0.9, hue),
  OnContainer: onContainer,
});

const tintScaleOklch = (
  scale: ThemeSurfaceScale,
  baseHex: string,
  mixRatio: number
): ThemeSurfaceScale => ({
  Container: mixOklch(scale.Container, baseHex, mixRatio),
  ContainerHover: mixOklch(scale.ContainerHover, baseHex, mixRatio),
  ContainerActive: mixOklch(scale.ContainerActive, baseHex, mixRatio),
  ContainerLine: mixOklch(scale.ContainerLine, baseHex, mixRatio),
  OnContainer: scale.OnContainer,
});

/** A surface the softened colour must also stay readable on, and its floor. */
type ContrastFloor = readonly [surface: string, minimumContrast: number];

const softenToContrast = (
  foreground: string,
  background: string,
  minimumContrast: number,
  floors: readonly ContrastFloor[] = []
): string => {
  let resolved = foreground;
  for (let step = 1; step <= 95; step += 1) {
    const candidate = mixOklch(foreground, background, step / 100);
    if (chroma.contrast(candidate, background) < minimumContrast) break;
    if (floors.some(([surface, floor]) => chroma.contrast(candidate, surface) < floor)) break;
    resolved = candidate;
  }
  return resolved;
};

/** WCAG 2.2 AA minimum for body text. */
export const TEXT_CONTRAST_AA = 4.5;

/**
 * folds `priority="300"` dims text with this opacity (folds ships 0.75). It is
 * the smallest value that keeps primary text at AA on every derived surface,
 * the rail, room list, selected row and composer included.
 */
export const MUTED_TEXT_OPACITY: Record<ThemeRampKind, number> = {
  light: 0.86,
  dark: 0.8,
};

const surfaceAtContrast = (surface: string, toward: string, targetContrast: number): string => {
  for (let step = 1; step <= 100; step += 1) {
    const candidate = mixOklch(surface, toward, step / 100);
    if (chroma.contrast(candidate, surface) >= targetContrast) return candidate;
  }
  return toward;
};

const neutralSurfaceAtContrast = (
  surface: string,
  kind: ThemeRampKind,
  targetContrast: number
): string => {
  const [rawL, rawC, rawH] = chroma(surface).oklch();
  const hue = Number.isNaN(rawH) ? 255 : rawH;
  const chromaVal = Math.min(Number.isNaN(rawC) ? 0 : rawC, 0.012);
  const lightness = Number.isNaN(rawL) ? (kind === 'dark' ? 0.2 : 0.98) : rawL;
  const direction = kind === 'dark' ? 1 : -1;
  for (let step = 0; step <= 100; step += 1) {
    const candidateLightness = lightness + direction * ((step / 100) * 0.72);
    const candidate = oklchHex(candidateLightness, chromaVal, hue);
    if (chroma.contrast(candidate, surface) >= targetContrast) return candidate;
  }
  return kind === 'dark' ? '#ffffff' : '#000000';
};

export const deriveThemeRichTextRoles = (
  kind: ThemeRampKind,
  readingSurface: string,
  readingSurfaceHover: string
): ThemeRichTextRoles => {
  const toward = kind === 'dark' ? '#ffffff' : '#000000';
  const inlineCodeBackground = surfaceAtContrast(readingSurface, toward, 1.5);
  // Recessed well for code blocks: subtly darker than the reading canvas in
  // dark mode, subtly cooler/recessed in light mode, keeping syntax tokens crisp.
  const codeBlockTarget = kind === 'dark' ? '#090b10' : '#eef1f6';
  const codeBlockBackground = mixOklch(
    readingSurface,
    codeBlockTarget,
    kind === 'dark' ? 0.55 : 0.78
  );
  const spoilerBackground = surfaceAtContrast(readingSurface, toward, 1.42);
  const contrastForeground = softenToContrast(toward, inlineCodeBackground, 7);

  return {
    readingSurface,
    readingSurfaceHover,
    inlineCodeBackground,
    inlineCodeBorder: surfaceAtContrast(readingSurface, toward, 2),
    inlineCodeForeground: contrastForeground,
    codeBlockBackground:
      codeBlockBackground.toLowerCase() === readingSurface.toLowerCase()
        ? surfaceAtContrast(readingSurface, toward, 1.15)
        : codeBlockBackground,
    codeBlockBorder: neutralSurfaceAtContrast(readingSurface, kind, 1.7),
    spoilerBackground,
    spoilerHover: surfaceAtContrast(readingSurface, toward, 1.62),
    spoilerBorder: surfaceAtContrast(readingSurface, toward, 2),
    tableCanvas: surfaceAtContrast(readingSurface, toward, 1.1),
    tableHeader: surfaceAtContrast(readingSurface, toward, 1.38),
    tableOdd: readingSurface,
    tableEven: surfaceAtContrast(readingSurface, toward, 1.16),
    tableHover: surfaceAtContrast(readingSurface, toward, 1.28),
    contrastBorder: surfaceAtContrast(readingSurface, toward, 3.1),
    contrastForeground,
  };
};

const contentRoles = (
  kind: ThemeRampKind,
  background: string,
  shell: ThemeSurfaceScale,
  surface: ThemeSurfaceScale,
  surfaceVariant: ThemeSurfaceScale,
  secondaryContainer: ThemeSurfaceScale
): ThemeContentRoles => {
  const neutral = kind === 'dark' ? '#ffffff' : '#000000';
  const heading = softenToContrast(neutral, background, 12);
  const primary = softenToContrast(neutral, background, 8);
  const selectedSurface = mixOklch(surface.Container, primary, kind === 'dark' ? 0.11 : 0.07);
  // Secondary text also labels read rooms and timestamps outside the chat
  // column, so it keeps AA on the room list, its selected row and the composer.
  const secondary = softenToContrast(neutral, background, 5.5, [
    [surface.Container, TEXT_CONTRAST_AA],
    [surface.ContainerHover, TEXT_CONTRAST_AA],
    [selectedSurface, TEXT_CONTRAST_AA],
    [secondaryContainer.Container, TEXT_CONTRAST_AA],
  ]);
  // Tertiary names muted rooms (wave 3), so it holds AA on the room list and
  // its hover tint too, not only on the chat surface.
  const tertiary = softenToContrast(neutral, background, 4.5, [
    [surface.Container, TEXT_CONTRAST_AA],
    [surface.ContainerHover, TEXT_CONTRAST_AA],
  ]);

  const wellBackground =
    kind === 'dark'
      ? mixOklch(shell.Container, surface.Container, 0.25)
      : mixOklch(surface.Container, shell.Container, 0.45);
  const wellBorder = surface.ContainerLine;
  const cardBackground =
    kind === 'dark'
      ? secondaryContainer.Container
      : mixOklch(surfaceVariant.Container, surface.Container, 0.35);
  const cardElevated =
    kind === 'dark' ? secondaryContainer.ContainerHover : surfaceVariant.Container;
  const cardBorder = secondaryContainer.ContainerLine;

  return {
    heading,
    primary,
    secondary,
    tertiary,
    separator: softenToContrast(neutral, background, 3),
    selectedSurface,
    wellBackground,
    wellBorder,
    cardBackground,
    cardElevated,
    cardBorder,
    tableCanvas: secondaryContainer.Container,
    tableHeader: secondaryContainer.ContainerActive,
    tableOdd: surfaceVariant.Container,
    tableEven: surface.ContainerHover,
    tableHover: surface.ContainerActive,
  };
};

const withContentRoles = (
  ramp: Omit<ThemeSurfaceRamp, 'content' | 'richText'>,
  kind: ThemeRampKind
): ThemeSurfaceRamp => {
  const content = contentRoles(
    kind,
    ramp.surfaceVariant.Container,
    ramp.background,
    ramp.surface,
    ramp.surfaceVariant,
    ramp.secondaryContainer
  );
  return {
    ...ramp,
    background: { ...ramp.background, OnContainer: content.primary },
    surface: { ...ramp.surface, OnContainer: content.primary },
    surfaceVariant: { ...ramp.surfaceVariant, OnContainer: content.primary },
    secondaryContainer: { ...ramp.secondaryContainer, OnContainer: content.primary },
    content,
    richText: deriveThemeRichTextRoles(
      kind,
      ramp.surfaceVariant.Container,
      ramp.surfaceVariant.ContainerHover
    ),
  };
};

/**
 * Perceptually uniform OKLCH obsidian-machined ramp:
 * shell/rail < room list < reading canvas < elevated card / composer.
 * Preserves crisp dynamic range across every hue without RGB muddiness.
 */
export const deriveThemeSurfaceRamp = (
  baseColor: string,
  kind: ThemeRampKind
): ThemeSurfaceRamp => {
  const hex = resolveThemeBaseColor(baseColor);
  const [, rawChroma, rawHue] = chroma(hex).oklch();
  const hue = Number.isNaN(rawHue) ? 255 : rawHue;
  const sourceChroma = Number.isNaN(rawChroma) ? 0 : rawChroma;

  if (kind === 'dark') {
    // Subtle calibrated chroma keeps obsidian darks crisp and non-muddy across hues.
    const surfaceChroma = clamp(sourceChroma * 0.22, 0.011, 0.028);
    const onContainer = oklchHex(0.95, surfaceChroma * 0.25, hue);
    const mixRatio = clamp(0.06 + sourceChroma * 0.25, 0.06, 0.14);
    const stacked = {
      background: scaleFromOklchStops(
        hue,
        surfaceChroma,
        { container: 0.145, hover: 0.185, active: 0.215, line: 0.255 },
        onContainer
      ),
      surface: scaleFromOklchStops(
        hue,
        surfaceChroma * 0.96,
        { container: 0.176, hover: 0.214, active: 0.244, line: 0.278 },
        onContainer
      ),
      surfaceVariant: scaleFromOklchStops(
        hue,
        surfaceChroma * 0.94,
        { container: 0.202, hover: 0.236, active: 0.264, line: 0.296 },
        onContainer
      ),
      secondaryContainer: scaleFromOklchStops(
        hue,
        surfaceChroma * 0.9,
        { container: 0.226, hover: 0.262, active: 0.292, line: 0.326 },
        onContainer
      ),
    };
    return withContentRoles(
      {
        background: tintScaleOklch(stacked.background, hex, mixRatio),
        surface: tintScaleOklch(stacked.surface, hex, mixRatio),
        surfaceVariant: tintScaleOklch(stacked.surfaceVariant, hex, mixRatio),
        secondaryContainer: tintScaleOklch(stacked.secondaryContainer, hex, mixRatio),
        chrome: mixOklch(oklchHex(0.14, surfaceChroma, hue), hex, mixRatio),
        overlay: 'rgba(5, 7, 12, 0.74)',
        shadow: 'rgba(0, 0, 0, 0.50)',
        focusRing: 'rgba(255, 255, 255, 0.48)',
      },
      kind
    );
  }

  const surfaceChroma = clamp(sourceChroma * 0.14, 0.005, 0.016);
  const onContainer = oklchHex(0.19, surfaceChroma * 1.1, hue);
  const mixRatio = clamp(0.03 + sourceChroma * 0.14, 0.03, 0.08);
  const stacked = {
    background: scaleFromOklchStops(
      hue,
      surfaceChroma * 1.1,
      { container: 0.932, hover: 0.905, active: 0.878, line: 0.848 },
      onContainer
    ),
    surface: scaleFromOklchStops(
      hue,
      surfaceChroma * 0.85,
      { container: 0.964, hover: 0.94, active: 0.916, line: 0.886 },
      onContainer
    ),
    surfaceVariant: scaleFromOklchStops(
      hue,
      surfaceChroma * 0.4,
      { container: 0.998, hover: 0.974, active: 0.952, line: 0.915 },
      onContainer
    ),
    secondaryContainer: scaleFromOklchStops(
      hue,
      surfaceChroma * 0.75,
      { container: 0.948, hover: 0.922, active: 0.896, line: 0.865 },
      onContainer
    ),
  };
  return withContentRoles(
    {
      background: tintScaleOklch(stacked.background, hex, mixRatio),
      surface: tintScaleOklch(stacked.surface, hex, mixRatio),
      surfaceVariant: tintScaleOklch(stacked.surfaceVariant, hex, mixRatio),
      secondaryContainer: tintScaleOklch(stacked.secondaryContainer, hex, mixRatio),
      chrome: mixOklch(oklchHex(0.996, surfaceChroma * 0.4, hue), hex, mixRatio * 0.35),
      overlay: 'rgba(11, 18, 32, 0.44)',
      shadow: 'rgba(15, 23, 42, 0.14)',
      // 0.55 keeps the folds focus ring at >= 3:1 on every light surface.
      focusRing: 'rgba(15, 17, 21, 0.55)',
    },
    kind
  );
};

export const chromeColorsForRamp = (ramp: ThemeSurfaceRamp): ThemeChromeColors => ({
  rail: ramp.background.Container,
  roomList: ramp.surface.Container,
  chat: ramp.surfaceVariant.Container,
  composer: ramp.secondaryContainer.Container,
});

export const themeChromeAssignments = (
  ramp: ThemeSurfaceRamp
): Record<(typeof THEME_CHROME_ROLES)[ThemeChromeRole], ThemeSurfaceScale> => ({
  background: ramp.background,
  surface: ramp.surface,
  surfaceVariant: ramp.surfaceVariant,
  secondaryContainer: ramp.secondaryContainer,
});

export const themeSurfaceLuminance = (hex: string): number => chroma(hex).luminance();

export const themeContrastRatio = (foreground: string, background: string): number =>
  chroma.contrast(foreground, background);
