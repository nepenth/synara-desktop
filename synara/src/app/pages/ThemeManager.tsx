import React, { ReactNode, useEffect, useMemo, useRef } from 'react';
import { color, config, configClass, varsClass } from '../theme';
import {
  DarkTheme,
  LightTheme,
  ThemeContextProvider,
  ThemeKind,
  useActiveTheme,
  useSystemThemeKind,
  type Theme,
} from '../hooks/useTheme';
import { useSystemPalette } from '../hooks/useSystemPalette';
import { useSetting } from '../state/hooks/settings';
import { getSharedSettings, settingsAtom } from '../state/settings';
import { normalizeAccentColor } from '../utils/themeAccent';
import { messageTextForeground } from '../utils/messageTextTone';
import { applyInterfaceFonts, type InterfaceFontSettings } from '../utils/interfaceFonts';
import {
  curatedThemeTokensForKind,
  resolveCuratedTheme,
  type CuratedThemeId,
  type CuratedThemeModeTokens,
} from '../utils/themeCatalog';
import {
  deriveExternalAccent,
  deriveExternalPaletteTheme,
  isExternalSurfacePalette,
  type ExternalPalette,
  type ExternalPaletteAccent,
  type ExternalPaletteTheme,
} from '../utils/themeExternalPalette';
import {
  deriveThemeSurfaceRamp,
  deriveThemeRichTextRoles,
  MUTED_TEXT_OPACITY,
  normalizeThemeBaseColor,
  resolveThemeBaseColor,
  shouldApplyDerivedThemeRamp,
  type ThemeContentRoles,
  type ThemeRichTextRoles,
  type ThemeSurfaceScale,
} from '../utils/themeBase';

const LEGACY_RICH_TEXT_SURFACES: Record<
  string,
  { kind: ThemeKind; readingSurface: string; readingSurfaceHover: string }
> = {
  'silver-theme': {
    kind: ThemeKind.Light,
    readingSurface: '#DEDEDE',
    readingSurfaceHover: '#D3D3D3',
  },
  'butter-theme': {
    kind: ThemeKind.Dark,
    readingSurface: '#1D1B18',
    readingSurfaceHover: '#272420',
  },
};

const RICH_TEXT_ROLE_VARIABLES: Record<keyof ThemeRichTextRoles, string> = {
  readingSurface: '--synara-rich-text-reading-surface',
  readingSurfaceHover: '--synara-rich-text-reading-surface-hover',
  inlineCodeBackground: '--synara-rich-text-inline-code-background',
  inlineCodeBorder: '--synara-rich-text-inline-code-border',
  inlineCodeForeground: '--synara-rich-text-inline-code-foreground',
  codeBlockBackground: '--synara-rich-text-code-block-background',
  codeBlockBorder: '--synara-rich-text-code-block-border',
  spoilerBackground: '--synara-rich-text-spoiler-background',
  spoilerHover: '--synara-rich-text-spoiler-hover',
  spoilerBorder: '--synara-rich-text-spoiler-border',
  tableCanvas: '--synara-rich-text-table-canvas',
  tableHeader: '--synara-rich-text-table-header',
  tableOdd: '--synara-rich-text-table-odd',
  tableEven: '--synara-rich-text-table-even',
  tableHover: '--synara-rich-text-table-hover',
  contrastBorder: '--synara-rich-text-contrast-border',
  contrastForeground: '--synara-rich-text-contrast-foreground',
};

const CONTENT_ROLE_VARIABLES: Record<keyof ThemeContentRoles, string> = {
  heading: '--synara-content-heading',
  primary: '--synara-content-primary',
  secondary: '--synara-content-secondary',
  tertiary: '--synara-content-tertiary',
  separator: '--synara-content-separator',
  selectedSurface: '--synara-selected-surface',
  wellBackground: '--synara-well-background',
  wellBorder: '--synara-well-border',
  cardBackground: '--synara-card-background',
  cardElevated: '--synara-card-elevated',
  cardBorder: '--synara-card-border',
  tableCanvas: '--synara-table-canvas',
  tableHeader: '--synara-table-header',
  tableOdd: '--synara-table-odd',
  tableEven: '--synara-table-even',
  tableHover: '--synara-table-hover',
};

const syncContentRoles = (target: HTMLElement, roles: ThemeContentRoles) => {
  (Object.keys(CONTENT_ROLE_VARIABLES) as Array<keyof ThemeContentRoles>).forEach((role) => {
    target.style.setProperty(CONTENT_ROLE_VARIABLES[role], roles[role]);
  });
};

const clearContentRoles = (target: HTMLElement) => {
  Object.values(CONTENT_ROLE_VARIABLES).forEach((variable) => {
    target.style.removeProperty(variable);
  });
};

const syncRichTextRoles = (target: HTMLElement, roles: ThemeRichTextRoles) => {
  (Object.keys(RICH_TEXT_ROLE_VARIABLES) as Array<keyof ThemeRichTextRoles>).forEach((role) => {
    target.style.setProperty(RICH_TEXT_ROLE_VARIABLES[role], roles[role]);
  });
};

const clearRichTextRoles = (target: HTMLElement) => {
  Object.values(RICH_TEXT_ROLE_VARIABLES).forEach((variable) => {
    target.style.removeProperty(variable);
  });
};

const syncDocumentThemeChrome = (themeKind: ThemeKind, chromeColor: string) => {
  const themeColorMeta = document.querySelector<HTMLMetaElement>('meta[name="theme-color"]');

  document.documentElement.style.colorScheme = themeKind;
  document.documentElement.style.backgroundColor = chromeColor;
  document.body.style.colorScheme = themeKind;
  document.body.style.backgroundColor = chromeColor;
  themeColorMeta?.setAttribute('content', chromeColor);
};

const cssVarName = (value: string): string | undefined => value.match(/^var\((--[^)]+)\)$/)?.[1];

const setColorVar = (target: HTMLElement, token: string, value: string) => {
  const varName = cssVarName(token);
  if (varName) target.style.setProperty(varName, value);
};

const clearColorVar = (target: HTMLElement, token: string) => {
  const varName = cssVarName(token);
  if (varName) target.style.removeProperty(varName);
};

const applyContainerScale = (
  target: HTMLElement,
  tokens: ThemeSurfaceScale,
  scale: ThemeSurfaceScale
) => {
  setColorVar(target, tokens.Container, scale.Container);
  setColorVar(target, tokens.ContainerHover, scale.ContainerHover);
  setColorVar(target, tokens.ContainerActive, scale.ContainerActive);
  setColorVar(target, tokens.ContainerLine, scale.ContainerLine);
  setColorVar(target, tokens.OnContainer, scale.OnContainer);
};

const CONTAINER_TOKENS: ThemeSurfaceScale[] = [
  color.Background,
  color.Surface,
  color.SurfaceVariant,
  color.Secondary,
];

const clearContainerScale = (target: HTMLElement, tokens: ThemeSurfaceScale) => {
  clearColorVar(target, tokens.Container);
  clearColorVar(target, tokens.ContainerHover);
  clearColorVar(target, tokens.ContainerActive);
  clearColorVar(target, tokens.ContainerLine);
  clearColorVar(target, tokens.OnContainer);
};

const syncAtmosphereTokens = (
  presetId: CuratedThemeId | undefined,
  themeKind: ThemeKind,
  ambientAtmosphere: boolean
) => {
  const theme = resolveCuratedTheme(presetId);
  const tokens = curatedThemeTokensForKind(
    theme.id,
    themeKind === ThemeKind.Dark ? 'dark' : 'light'
  );
  document.documentElement.setAttribute('data-synara-theme', theme.id);
  document.documentElement.setAttribute('data-synara-texture', theme.texture);
  document.documentElement.setAttribute('data-synara-atmosphere', ambientAtmosphere ? 'on' : 'off');
  document.body.style.setProperty('--synara-signal', tokens.signalHex);
  document.body.style.setProperty('--synara-wash-top', tokens.washTop);
  document.body.style.setProperty('--synara-auth-grad', tokens.authGrad);
  return tokens;
};

const syncThemeBaseColor = (
  baseColor: string | undefined,
  themeKind: ThemeKind,
  themeId?: string,
  curatedTokens?: CuratedThemeModeTokens
): string => {
  const target = document.body;
  const effectiveBase =
    normalizeThemeBaseColor(baseColor) ??
    curatedTokens?.baseHex ??
    resolveThemeBaseColor(baseColor);
  const ramp = deriveThemeSurfaceRamp(effectiveBase, themeKind);
  if (!shouldApplyDerivedThemeRamp(themeId)) {
    clearContentRoles(target);
    const legacySurface = themeId ? LEGACY_RICH_TEXT_SURFACES[themeId] : undefined;
    if (legacySurface) {
      syncRichTextRoles(
        target,
        deriveThemeRichTextRoles(
          legacySurface.kind,
          legacySurface.readingSurface,
          legacySurface.readingSurfaceHover
        )
      );
    } else {
      clearRichTextRoles(target);
    }
    CONTAINER_TOKENS.forEach((tokens) => clearContainerScale(target, tokens));
    clearColorVar(target, color.Other.FocusRing);
    clearColorVar(target, color.Other.Shadow);
    clearColorVar(target, color.Other.Overlay);
    return themeKind === ThemeKind.Dark ? '#090b10' : '#ffffff';
  }

  syncContentRoles(target, ramp.content);
  syncRichTextRoles(target, ramp.richText);
  applyContainerScale(target, color.Background, ramp.background);
  applyContainerScale(target, color.Surface, ramp.surface);
  applyContainerScale(target, color.SurfaceVariant, ramp.surfaceVariant);
  applyContainerScale(target, color.Secondary, ramp.secondaryContainer);
  setColorVar(target, color.Other.FocusRing, ramp.focusRing);
  setColorVar(target, color.Other.Shadow, ramp.shadow);
  setColorVar(target, color.Other.Overlay, ramp.overlay);

  return ramp.chrome;
};

/**
 * An external palette (H1): the same variables as the derived ramp above,
 * from `deriveExternalPaletteTheme`, which already clamps them to AA.
 */
const syncExternalPaletteRamp = (palette: ExternalPaletteTheme): string => {
  const target = document.body;
  const { ramp } = palette;
  syncContentRoles(target, ramp.content);
  syncRichTextRoles(target, ramp.richText);
  applyContainerScale(target, color.Background, ramp.background);
  applyContainerScale(target, color.Surface, ramp.surface);
  applyContainerScale(target, color.SurfaceVariant, ramp.surfaceVariant);
  applyContainerScale(target, color.Secondary, ramp.secondaryContainer);
  setColorVar(target, color.Other.FocusRing, ramp.focusRing);
  setColorVar(target, color.Other.Shadow, ramp.shadow);
  setColorVar(target, color.Other.Overlay, ramp.overlay);
  return ramp.chrome;
};

/** The theme whose classes and kind an external palette runs under. */
const externalPaletteBaseTheme = (palette: ExternalPaletteTheme): Theme =>
  palette.kind === 'dark' ? DarkTheme : LightTheme;

type FollowedPalette = {
  /** A whole desktop theme (Omarchy): its surfaces, text and accent apply. */
  external?: ExternalPaletteTheme;
  /** An accent alone (macOS): the user's theme stays, with this accent. */
  accentOnly?: ExternalPaletteAccent;
};

const NOTHING_FOLLOWED: FollowedPalette = {};

/** Follow the desktop palette while the setting is on and the shell has one. */
const useFollowedPalette = (followSystemPalette: boolean): FollowedPalette => {
  const { palette } = useSystemPalette();
  const followed: ExternalPalette | null = followSystemPalette ? palette : null;
  return useMemo(() => {
    if (!followed) return NOTHING_FOLLOWED;
    return isExternalSurfacePalette(followed)
      ? { external: deriveExternalPaletteTheme(followed) }
      : { accentOnly: deriveExternalAccent(followed) };
  }, [followed]);
};

const syncFonts = (settings: InterfaceFontSettings) => {
  applyInterfaceFonts(document.documentElement, settings);
};

/** folds dims `priority="300"` text by opacity; keep it at AA on our surfaces. */
const syncMutedTextOpacity = (themeKind: ThemeKind) => {
  const opacity = MUTED_TEXT_OPACITY[themeKind === ThemeKind.Dark ? 'dark' : 'light'];
  setColorVar(document.body, config.opacity.P300, String(opacity));
};

const syncAccentColor = (
  accentColor: string | undefined,
  themeKind: ThemeKind,
  external?: ExternalPaletteAccent,
  curated?: CuratedThemeModeTokens
) => {
  const target = document.body;
  const userAccent = normalizeAccentColor(accentColor);
  const dark = themeKind === ThemeKind.Dark;
  const primaryTokens = [
    color.Primary.Main,
    color.Primary.MainHover,
    color.Primary.MainActive,
    color.Primary.MainLine,
    color.Primary.OnMain,
    color.Primary.Container,
    color.Primary.ContainerHover,
    color.Primary.ContainerActive,
    color.Primary.ContainerLine,
    color.Primary.OnContainer,
  ];

  // Precedence: external system palette accent > explicit user custom accent > curated theme preset > default colors.css.ts.
  if (external) {
    const normalized = external.main;
    setColorVar(target, color.Primary.OnMain, external.onMain);
    setColorVar(target, color.Primary.Main, normalized);
    setColorVar(target, color.Primary.MainHover, `color-mix(in srgb, ${normalized} 88%, black)`);
    setColorVar(target, color.Primary.MainActive, `color-mix(in srgb, ${normalized} 78%, black)`);
    setColorVar(target, color.Primary.MainLine, `color-mix(in srgb, ${normalized} 68%, black)`);
    setColorVar(
      target,
      color.Primary.Container,
      `color-mix(in srgb, ${normalized} ${dark ? '26%' : '20%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerHover,
      `color-mix(in srgb, ${normalized} ${dark ? '32%' : '26%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerActive,
      `color-mix(in srgb, ${normalized} ${dark ? '38%' : '32%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerLine,
      `color-mix(in srgb, ${normalized} ${dark ? '46%' : '40%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(target, color.Primary.OnContainer, dark ? '#f2f5fa' : '#0b1220');
    document.documentElement.style.setProperty('--tc-link', external.link);
    return;
  }

  if (userAccent) {
    clearColorVar(target, color.Primary.OnMain);
    setColorVar(target, color.Primary.Main, userAccent);
    setColorVar(target, color.Primary.MainHover, `color-mix(in srgb, ${userAccent} 88%, black)`);
    setColorVar(target, color.Primary.MainActive, `color-mix(in srgb, ${userAccent} 78%, black)`);
    setColorVar(target, color.Primary.MainLine, `color-mix(in srgb, ${userAccent} 68%, black)`);
    setColorVar(
      target,
      color.Primary.Container,
      `color-mix(in srgb, ${userAccent} ${dark ? '26%' : '20%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerHover,
      `color-mix(in srgb, ${userAccent} ${dark ? '32%' : '26%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerActive,
      `color-mix(in srgb, ${userAccent} ${dark ? '38%' : '32%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerLine,
      `color-mix(in srgb, ${userAccent} ${dark ? '46%' : '40%'}, ${dark ? 'black' : 'white'})`
    );
    setColorVar(target, color.Primary.OnContainer, dark ? '#f2f5fa' : '#0b1220');
    document.documentElement.style.setProperty('--tc-link', userAccent);
    return;
  }

  if (curated) {
    setColorVar(target, color.Primary.Main, curated.accentHex);
    setColorVar(
      target,
      color.Primary.MainHover,
      `color-mix(in srgb, ${curated.accentHex} 88%, black)`
    );
    setColorVar(
      target,
      color.Primary.MainActive,
      `color-mix(in srgb, ${curated.accentHex} 78%, black)`
    );
    setColorVar(
      target,
      color.Primary.MainLine,
      `color-mix(in srgb, ${curated.accentHex} 68%, black)`
    );
    setColorVar(target, color.Primary.OnMain, curated.onAccentHex);
    setColorVar(target, color.Primary.Container, curated.selectedFill);
    setColorVar(
      target,
      color.Primary.ContainerHover,
      `color-mix(in srgb, ${curated.selectedFill} 88%, ${dark ? 'white' : 'black'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerActive,
      `color-mix(in srgb, ${curated.selectedFill} 80%, ${dark ? 'white' : 'black'})`
    );
    setColorVar(
      target,
      color.Primary.ContainerLine,
      `color-mix(in srgb, ${curated.accentHex} 45%, ${curated.selectedFill})`
    );
    setColorVar(target, color.Primary.OnContainer, curated.selectedForeground);
    document.documentElement.style.setProperty('--tc-link', curated.linkHex);
    return;
  }

  primaryTokens.forEach((token) => clearColorVar(target, token));
  document.documentElement.style.removeProperty('--tc-link');
};

export function UnAuthRouteThemeManager() {
  const systemThemeKind = useSystemThemeKind();
  const { external, accentOnly } = useFollowedPalette(getSharedSettings().followSystemPalette);
  const followedPalette = useRef(false);

  useEffect(() => {
    const stored = getSharedSettings();
    syncFonts(stored);
    document.body.className = '';
    document.body.classList.add(configClass, varsClass);
    if (external) {
      const theme = externalPaletteBaseTheme(external);
      document.body.classList.add(...theme.classNames);
      syncAtmosphereTokens(stored.themePreset, theme.kind, stored.ambientAtmosphere);
      const chrome = syncExternalPaletteRamp(external);
      syncDocumentThemeChrome(theme.kind, chrome);
      syncMutedTextOpacity(theme.kind);
      syncAccentColor(undefined, theme.kind, external.accent);
      followedPalette.current = true;
      return;
    }
    if (systemThemeKind === ThemeKind.Dark) {
      document.body.classList.add(...DarkTheme.classNames);
    }
    if (systemThemeKind === ThemeKind.Light) {
      document.body.classList.add(...LightTheme.classNames);
    }
    const curatedTokens = syncAtmosphereTokens(
      stored.themePreset,
      systemThemeKind,
      stored.ambientAtmosphere
    );
    const storedBase = stored.themeBaseColor;
    const themeId = systemThemeKind === ThemeKind.Dark ? DarkTheme.id : LightTheme.id;
    const chrome = syncThemeBaseColor(storedBase, systemThemeKind, themeId, curatedTokens);
    syncDocumentThemeChrome(systemThemeKind, chrome);
    syncMutedTextOpacity(systemThemeKind);
    if (accentOnly) {
      syncAccentColor(undefined, systemThemeKind, accentOnly, curatedTokens);
      followedPalette.current = true;
    } else {
      syncAccentColor(stored.customAccentColor, systemThemeKind, undefined, curatedTokens);
      followedPalette.current = false;
    }
  }, [systemThemeKind, external, accentOnly]);

  return null;
}

export function AuthRouteThemeManager({ children }: { children: ReactNode }) {
  const userTheme = useActiveTheme();
  const [monochromeMode] = useSetting(settingsAtom, 'monochromeMode');
  const [customAccentColor] = useSetting(settingsAtom, 'customAccentColor');
  const [themeBaseColor] = useSetting(settingsAtom, 'themeBaseColor');
  const [themePreset] = useSetting(settingsAtom, 'themePreset');
  const [ambientAtmosphere] = useSetting(settingsAtom, 'ambientAtmosphere');
  const [messageTextTone] = useSetting(settingsAtom, 'messageTextTone');
  const [followSystemPalette] = useSetting(settingsAtom, 'followSystemPalette');
  const [interfaceFont] = useSetting(settingsAtom, 'interfaceFont');
  const [interfaceFontFamily] = useSetting(settingsAtom, 'interfaceFontFamily');
  const [monospaceFont] = useSetting(settingsAtom, 'monospaceFont');
  const [monospaceFontFamily] = useSetting(settingsAtom, 'monospaceFontFamily');
  // With no palette to follow (none yet, or the provider went away), the
  // user's own theme applies.
  const { external, accentOnly } = useFollowedPalette(followSystemPalette);
  const activeTheme = external ? externalPaletteBaseTheme(external) : userTheme;

  useEffect(() => {
    syncFonts({ interfaceFont, interfaceFontFamily, monospaceFont, monospaceFontFamily });
  }, [interfaceFont, interfaceFontFamily, monospaceFont, monospaceFontFamily]);

  useEffect(() => {
    document.body.className = '';
    document.body.classList.add(configClass, varsClass);

    document.body.classList.add(...activeTheme.classNames);
    const curatedTokens = syncAtmosphereTokens(
      themePreset,
      activeTheme.kind,
      ambientAtmosphere === true
    );
    const derived = shouldApplyDerivedThemeRamp(activeTheme.id);
    const chrome = external
      ? syncExternalPaletteRamp(external)
      : syncThemeBaseColor(themeBaseColor, activeTheme.kind, activeTheme.id, curatedTokens);
    syncDocumentThemeChrome(activeTheme.kind, chrome);
    syncMutedTextOpacity(activeTheme.kind);
    syncAccentColor(
      customAccentColor,
      activeTheme.kind,
      external?.accent ?? accentOnly,
      !external && derived ? curatedTokens : undefined
    );
    document.body.style.setProperty(
      '--synara-message-foreground',
      external
        ? external.messageText[messageTextTone]
        : messageTextForeground(
            messageTextTone,
            activeTheme.kind === ThemeKind.Dark ? 'dark' : 'light'
          )
    );

    if (monochromeMode) {
      document.body.style.filter = 'grayscale(1)';
    } else {
      document.body.style.filter = '';
    }
  }, [
    activeTheme,
    external,
    accentOnly,
    monochromeMode,
    customAccentColor,
    themeBaseColor,
    themePreset,
    ambientAtmosphere,
    messageTextTone,
  ]);

  return <ThemeContextProvider value={activeTheme}>{children}</ThemeContextProvider>;
}
