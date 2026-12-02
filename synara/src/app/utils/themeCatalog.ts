import type { ThemeRampKind } from './themeBase';

export const CURATED_THEME_IDS = [
  'moon-haze',
  'kyoto-dusk',
  'kelp-forest',
  'cedar-smoke',
  'low-tide',
  'harbor-dawn',
] as const;

export type CuratedThemeId = (typeof CURATED_THEME_IDS)[number];

export const DEFAULT_CURATED_THEME_ID: CuratedThemeId = 'moon-haze';

export type CuratedThemeTextureKind =
  'film-grain' | 'micro-grid' | 'fluted-ribs' | 'flow-lines' | 'wave-lines' | 'ring-halftone';

export type CuratedThemeModeTokens = {
  /** Base hex seed fed into the OKLCH surface ramp engine. */
  baseHex: string;
  /** Primary accent fill (verified >= 4.5:1 against its surface and OnMain). */
  accentHex: string;
  /** Foreground text on Primary.Main. */
  onAccentHex: string;
  /** Link color (verified >= 4.5:1 on chat and room list). */
  linkHex: string;
  /** Primary container (selected room/row) fill and foreground. */
  selectedFill: string;
  selectedForeground: string;
  /** Agent/active telemetry signal hue. */
  signalHex: string;
  /** Opt-in continuous full-width top horizon wash gradient. */
  washTop: string;
  /** Subtle ambient gradient for Sign-In / Auth hero stage. */
  authGrad: string;
};

export type CuratedTheme = {
  id: CuratedThemeId;
  name: string;
  badge: string;
  effectLabel: string;
  texture: CuratedThemeTextureKind;
  description: string;
  specimenGradient: string;
  specimenStops: readonly [string, string, string, string, string];
  dark: CuratedThemeModeTokens;
  light: CuratedThemeModeTokens;
};

export const CURATED_THEMES: readonly CuratedTheme[] = [
  {
    id: 'moon-haze',
    name: 'Moon Haze',
    badge: 'Default',
    effectLabel: 'Film grain',
    texture: 'film-grain',
    description: 'Deep obsidian-slate and luminous silver-pearl with Synara Cobalt-Cyan.',
    specimenGradient: 'linear-gradient(135deg, #090b10 0%, #242d3e 45%, #8f9bb0 78%, #3b82f6 100%)',
    specimenStops: ['#090b10', '#12161f', '#8c96a9', '#5a9bff', '#67e8f9'],
    dark: {
      baseHex: '#12161f',
      accentHex: '#5a9bff',
      onAccentHex: '#07152e',
      linkHex: '#7cb2ff',
      selectedFill: '#182b4a',
      selectedForeground: '#eaf3ff',
      signalHex: '#67e8f9',
      washTop:
        'linear-gradient(165deg, rgba(196, 208, 224, 0.13) 0%, rgba(59, 130, 246, 0.09) 44%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(196, 208, 224, 0.14), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(59, 130, 246, 0.12), transparent 70%)',
    },
    light: {
      baseHex: '#12161f',
      accentHex: '#2563eb',
      onAccentHex: '#ffffff',
      linkHex: '#1d4ed8',
      selectedFill: '#d4e2fc',
      selectedForeground: '#10327a',
      signalHex: '#0284c7',
      washTop:
        'linear-gradient(165deg, rgba(148, 163, 184, 0.18) 0%, rgba(37, 99, 235, 0.08) 48%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(148, 163, 184, 0.22), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(37, 99, 235, 0.08), transparent 70%)',
    },
  },
  {
    id: 'kyoto-dusk',
    name: 'Kyoto Dusk',
    badge: 'Dusk',
    effectLabel: 'Micro-grid',
    texture: 'micro-grid',
    description: 'Twilight navy-cobalt paired with warm sand and terracotta accents.',
    specimenGradient: 'linear-gradient(135deg, #080c17 0%, #2b4a86 46%, #d9b995 78%, #e07a47 100%)',
    specimenStops: ['#080c17', '#11182b', '#2b4a86', '#e9c496', '#e08252'],
    dark: {
      baseHex: '#11182b',
      accentHex: '#e08252',
      onAccentHex: '#1a0b04',
      linkHex: '#f09c72',
      selectedFill: '#3b251c',
      selectedForeground: '#ffefe5',
      signalHex: '#e9c496',
      washTop:
        'linear-gradient(160deg, rgba(59, 104, 196, 0.22) 0%, rgba(224, 122, 71, 0.12) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 22% 35%, rgba(47, 94, 196, 0.22), transparent 68%), radial-gradient(ellipse 50% 48% at 75% 75%, rgba(224, 122, 71, 0.14), transparent 68%)',
    },
    light: {
      baseHex: '#25324a',
      accentHex: '#b34b1e',
      onAccentHex: '#ffffff',
      linkHex: '#9c3f17',
      selectedFill: '#f2d9cc',
      selectedForeground: '#6b280c',
      signalHex: '#2b54a3',
      washTop:
        'linear-gradient(160deg, rgba(43, 84, 163, 0.13) 0%, rgba(196, 88, 40, 0.10) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 22% 35%, rgba(43, 84, 163, 0.13), transparent 68%), radial-gradient(ellipse 50% 48% at 75% 75%, rgba(196, 88, 40, 0.10), transparent 68%)',
    },
  },
  {
    id: 'kelp-forest',
    name: 'Kelp Forest',
    badge: 'Forest',
    effectLabel: 'Fluted ribs',
    texture: 'fluted-ribs',
    description: 'Deep spruce-obsidian with calm sage green and parchment highlights.',
    specimenGradient: 'linear-gradient(135deg, #081210 0%, #1d423a 45%, #73997d 78%, #d8cfa0 100%)',
    specimenStops: ['#080f0e', '#111c1a', '#52b788', '#8fa196', '#d8cfa0'],
    dark: {
      baseHex: '#111c1a',
      accentHex: '#52b788',
      onAccentHex: '#041a10',
      linkHex: '#74d1a6',
      selectedFill: '#17362a',
      selectedForeground: '#e5f7ee',
      signalHex: '#d8cfa0',
      washTop:
        'linear-gradient(160deg, rgba(46, 110, 96, 0.22) 0%, rgba(216, 207, 160, 0.10) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(46, 110, 96, 0.22), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(216, 207, 160, 0.10), transparent 70%)',
    },
    light: {
      baseHex: '#1e352e',
      accentHex: '#17664b',
      onAccentHex: '#ffffff',
      linkHex: '#12543d',
      selectedFill: '#cde6db',
      selectedForeground: '#0b422f',
      signalHex: '#4f6d3d',
      washTop:
        'linear-gradient(160deg, rgba(29, 110, 82, 0.13) 0%, rgba(180, 170, 110, 0.11) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(29, 110, 82, 0.13), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(161, 145, 80, 0.10), transparent 70%)',
    },
  },
  {
    id: 'cedar-smoke',
    name: 'Cedar Smoke',
    badge: 'Warm',
    effectLabel: 'Flow lines',
    texture: 'flow-lines',
    description: 'Smoked charcoal-umber and stone for warm, low-fatigue reading.',
    specimenGradient: 'linear-gradient(135deg, #12100e 0%, #3d332a 48%, #8f8072 80%, #d4c4b0 100%)',
    specimenStops: ['#12100e', '#1d1b18', '#9d9589', '#c89b6e', '#e3cba8'],
    dark: {
      baseHex: '#1d1b18',
      accentHex: '#c89b6e',
      onAccentHex: '#17110b',
      linkHex: '#dfb58c',
      selectedFill: '#362a1f',
      selectedForeground: '#fbf3e8',
      signalHex: '#e3cba8',
      washTop:
        'linear-gradient(160deg, rgba(168, 134, 102, 0.16) 0%, rgba(120, 110, 98, 0.08) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(168, 134, 102, 0.16), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(212, 198, 178, 0.08), transparent 70%)',
    },
    light: {
      baseHex: '#3c342c',
      accentHex: '#804f29',
      onAccentHex: '#ffffff',
      linkHex: '#6e4220',
      selectedFill: '#eadbc9',
      selectedForeground: '#523015',
      signalHex: '#735336',
      washTop:
        'linear-gradient(160deg, rgba(140, 90, 50, 0.12) 0%, rgba(180, 165, 145, 0.12) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(140, 90, 50, 0.12), transparent 68%)',
    },
  },
  {
    id: 'low-tide',
    name: 'Low Tide',
    badge: 'Coastal',
    effectLabel: 'Wave lines',
    texture: 'wave-lines',
    description: 'Deep ocean slate fading through dusty teal into misty seafoam.',
    specimenGradient: 'linear-gradient(135deg, #071117 0%, #174957 46%, #53a2a8 78%, #b2e6e3 100%)',
    specimenStops: ['#070e12', '#101d24', '#42b8b2', '#8be0db', '#eef7f8'],
    dark: {
      baseHex: '#101d24',
      accentHex: '#42b8b2',
      onAccentHex: '#041a19',
      linkHex: '#6fd3ce',
      selectedFill: '#15363a',
      selectedForeground: '#e5fafc',
      signalHex: '#8be0db',
      washTop:
        'linear-gradient(160deg, rgba(139, 224, 219, 0.16) 0%, rgba(36, 108, 122, 0.14) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(56, 178, 172, 0.18), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(36, 108, 122, 0.14), transparent 70%)',
    },
    light: {
      baseHex: '#18323c',
      accentHex: '#0d6b64',
      onAccentHex: '#ffffff',
      linkHex: '#0a5751',
      selectedFill: '#cbe6e4',
      selectedForeground: '#08423d',
      signalHex: '#0e7490',
      washTop:
        'linear-gradient(160deg, rgba(15, 118, 110, 0.13) 0%, rgba(100, 175, 180, 0.11) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(15, 118, 110, 0.13), transparent 68%)',
    },
  },
  {
    id: 'harbor-dawn',
    name: 'Harbor Dawn',
    badge: 'Dawn',
    effectLabel: 'Ring halftone',
    texture: 'ring-halftone',
    description: 'Steel slate-navy warmed by muted mauve and soft dawn blush.',
    specimenGradient: 'linear-gradient(135deg, #0d1221 0%, #3a4c70 46%, #a67c90 78%, #e8c2ce 100%)',
    specimenStops: ['#0b0d15', '#151927', '#93b4e8', '#d48fa6', '#f6f2f5'],
    dark: {
      baseHex: '#151927',
      accentHex: '#d48fa6',
      onAccentHex: '#1d0c13',
      linkHex: '#e3abc0',
      selectedFill: '#352230',
      selectedForeground: '#fceef3',
      signalHex: '#93b4e8',
      washTop:
        'linear-gradient(160deg, rgba(102, 134, 184, 0.18) 0%, rgba(212, 143, 166, 0.13) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(102, 134, 184, 0.18), transparent 68%), radial-gradient(ellipse 48% 50% at 78% 72%, rgba(212, 143, 166, 0.14), transparent 70%)',
    },
    light: {
      baseHex: '#2c2538',
      accentHex: '#963e60',
      onAccentHex: '#ffffff',
      linkHex: '#7d314f',
      selectedFill: '#edd6e0',
      selectedForeground: '#5e1d38',
      signalHex: '#3b5e9c',
      washTop:
        'linear-gradient(160deg, rgba(59, 94, 156, 0.12) 0%, rgba(158, 72, 106, 0.11) 55%, transparent 100%)',
      authGrad:
        'radial-gradient(ellipse 60% 55% at 24% 38%, rgba(158, 72, 106, 0.12), transparent 68%)',
    },
  },
] as const;

const CURATED_THEME_MAP = new Map<string, CuratedTheme>(
  CURATED_THEMES.map((theme) => [theme.id, theme])
);

export const normalizeCuratedThemeId = (value: unknown): CuratedThemeId | undefined => {
  if (typeof value !== 'string') return undefined;
  const trimmed = value.trim().toLowerCase();
  return CURATED_THEME_MAP.has(trimmed) ? (trimmed as CuratedThemeId) : undefined;
};

export const resolveCuratedTheme = (id: string | undefined): CuratedTheme =>
  (id ? CURATED_THEME_MAP.get(id) : undefined) ?? CURATED_THEMES[0];

export const curatedThemeTokensForKind = (
  id: string | undefined,
  kind: ThemeRampKind
): CuratedThemeModeTokens => {
  const theme = resolveCuratedTheme(id);
  return kind === 'dark' ? theme.dark : theme.light;
};
