import { globalStyle, style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';
import { quietInteractiveSurface } from '../../styles/Depth.css';

/**
 * Settings groups rest on the reading plane like every other settings surface
 * (room, space, common). Depth is reserved for interactive controls inside
 * them; the card itself is separated only by its container tint and border.
 */
export const SequenceCardStyle = style({
  padding: config.space.S300,
});

/**
 * Shared quiet rest state for quiet chrome controls (close buttons, menu
 * options, navigation chrome). Resting controls stay flat; hover/focus/pressed
 * gain the house tint.
 */
export const SettingsQuietControl = style([quietInteractiveSurface]);

/**
 * ADR 0006 Elevated Tonal Push-Button (row & secondary actions):
 * Distinct pressable plane (separate from inset input wells) with crisp
 * resting elevation, tactile hover lift, primary focus ring, quiet icon
 * weight, and unmistakable low-contrast disabled recession.
 */
export const SettingsTonalButton = style({
  backgroundColor: 'var(--synara-control-button-bg, var(--synara-control-tonal-bg))',
  borderColor: 'var(--synara-control-button-border, var(--synara-control-outline))',
  color: 'var(--synara-content-heading)',
  boxShadow: 'var(--synara-control-button-shadow, var(--synara-control-shadow))',
  borderRadius: toRem(8),
  transition:
    'background-color 120ms ease-out, border-color 120ms ease-out, box-shadow 120ms ease-out, opacity 120ms ease-out',
  selectors: {
    '&:not(:disabled):not([aria-disabled=true]):hover': {
      backgroundColor:
        'var(--synara-control-button-hover-bg, var(--synara-control-tonal-hover-bg))',
      borderColor: 'var(--synara-control-outline-hover)',
      boxShadow: 'var(--synara-control-button-shadow-hover, var(--synara-control-shadow-hover))',
    },
    '&:not(:disabled):not([aria-disabled=true]):active': {
      backgroundColor:
        'var(--synara-control-button-active-bg, var(--synara-control-tonal-active-bg))',
      boxShadow: 'none',
    },
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
    '&:disabled, &[aria-disabled=true]': {
      backgroundColor: 'var(--synara-control-tonal-disabled-bg)',
      borderColor: 'var(--synara-control-outline-disabled)',
      color: 'var(--synara-content-secondary)',
      opacity: 0.45,
      boxShadow: 'none',
      cursor: 'not-allowed',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

globalStyle(`${SettingsTonalButton} svg`, {
  opacity: 0.82,
});

/**
 * ADR 0006 Critical Tonal destructive action button:
 * Distinct critical-tinted container with >=3:1 critical outline and clear
 * hover/focus/disabled differentiation.
 */
export const SettingsDestructiveButton = style({
  backgroundColor: `color-mix(in srgb, ${color.Critical.Main} 12%, var(--synara-card-elevated, var(--synara-card-background)))`,
  borderColor: `color-mix(in srgb, ${color.Critical.Main} 55%, var(--synara-control-outline))`,
  color: color.Critical.Main,
  boxShadow: 'var(--synara-control-shadow)',
  borderRadius: toRem(8),
  transition:
    'background-color 120ms ease-out, border-color 120ms ease-out, box-shadow 120ms ease-out, opacity 120ms ease-out',
  selectors: {
    '&:not(:disabled):not([aria-disabled=true]):hover': {
      backgroundColor: `color-mix(in srgb, ${color.Critical.Main} 20%, var(--synara-card-elevated, var(--synara-card-background)))`,
      borderColor: color.Critical.Main,
      boxShadow: 'var(--synara-control-shadow-hover)',
    },
    '&:not(:disabled):not([aria-disabled=true]):active': {
      backgroundColor: `color-mix(in srgb, ${color.Critical.Main} 26%, var(--synara-card-elevated, var(--synara-card-background)))`,
      boxShadow: 'none',
    },
    '&:focus-visible': {
      outline: `2px solid ${color.Critical.Main}`,
      outlineOffset: toRem(2),
    },
    '&:disabled, &[aria-disabled=true]': {
      backgroundColor: 'var(--synara-control-tonal-disabled-bg)',
      borderColor: 'var(--synara-control-outline-disabled)',
      color: 'var(--synara-content-secondary)',
      opacity: 0.45,
      boxShadow: 'none',
      cursor: 'not-allowed',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: color.Critical.Main,
    },
  },
});

/**
 * ADR 0006 Removable Input Chip (keywords, blocked users, emails):
 * Crisp tonal pill with >=3:1 interactive outline and hover lift.
 */
export const SettingsInputChip = style({
  backgroundColor: 'var(--synara-control-tonal-bg)',
  borderColor: 'var(--synara-control-outline)',
  color: 'var(--synara-content-heading)',
  boxShadow: 'var(--synara-control-shadow)',
  transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
  selectors: {
    '&:not(:disabled):hover': {
      backgroundColor: 'var(--synara-control-tonal-hover-bg)',
      borderColor: 'var(--synara-control-outline-hover)',
    },
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
});

/**
 * Color swatches must keep a focus ring even when unselected. Inline
 * `outline: none` on the unselected rest made keyboard focus invisible,
 * and the previous unselected border was a hardcoded light-only rgba.
 */
export const SettingsThemeSwatch = style({
  width: toRem(24),
  height: toRem(24),
  padding: 0,
  borderRadius: '50%',
  cursor: 'pointer',
  border: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
  selectors: {
    '&[aria-pressed=true]': {
      outline: '2px solid currentColor',
      outlineOffset: '2px',
    },
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: '2px',
    },
    '&:disabled, &[aria-disabled=true]': {
      cursor: 'not-allowed',
    },
  },
});

/** Hairline around a colour sample so a light swatch still reads on a light card. */
export const SettingsThemeSwatchOutline = style({
  boxShadow: `inset 0 0 0 ${config.borderWidth.B300} ${color.Surface.ContainerLine}`,
  selectors: {
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
});

export const ThemeSpecimenGrid = style({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(176px, 1fr))',
  gap: config.space.S200,
});

export const ThemeSpecimenCard = style({
  display: 'flex',
  flexDirection: 'column',
  textAlign: 'left',
  padding: 0,
  overflow: 'hidden',
  borderRadius: toRem(12),
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.Surface.ContainerLine})`,
  backgroundColor: `var(--synara-well-background, ${color.Surface.Container})`,
  color: 'var(--synara-content-heading)',
  cursor: 'pointer',
  transition: 'border-color 110ms ease-out, background-color 110ms ease-out',
  selectors: {
    '&:hover': {
      borderColor: 'var(--synara-content-separator)',
    },
    '&[aria-pressed=true]': {
      borderColor: color.Primary.Main,
      boxShadow: `0 0 0 ${config.borderWidth.B300} ${color.Primary.Main}`,
    },
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

export const ThemeSpecimenSwatch = style({
  height: toRem(56),
  padding: config.space.S200,
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'space-between',
});

export const ThemeSpecimenBadge = style({
  alignSelf: 'flex-end',
  padding: `0 ${toRem(8)}`,
  height: toRem(20),
  display: 'inline-flex',
  alignItems: 'center',
  borderRadius: config.radii.Pill,
  fontFamily: 'var(--font-mono)',
  fontSize: toRem(11),
  color: '#ffffff',
  backgroundColor: 'rgba(0, 0, 0, 0.45)',
});

export const ThemeSpecimenStops = style({
  display: 'flex',
  gap: toRem(4),
});

export const ThemeSpecimenStop = style({
  flex: 1,
  height: toRem(8),
  borderRadius: toRem(4),
  border: '1px solid rgba(255, 255, 255, 0.22)',
});

export const ThemeSpecimenBody = style({
  padding: `${config.space.S200} ${config.space.S300}`,
  display: 'flex',
  flexDirection: 'column',
  gap: toRem(4),
});

export const ThemeSpecimenHeader = style({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: config.space.S100,
});

export const ThemeSpecimenActive = style({
  color: color.Primary.Main,
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
});

export const ThemeSpecimenDesc = style({
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(12),
  lineHeight: 1.35,
});
