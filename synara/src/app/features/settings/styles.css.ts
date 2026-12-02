import { style } from '@vanilla-extract/css';
import { color, config, toRem } from 'folds';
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
 * Shared quiet rest state for every settings control (close buttons, menu
 * triggers, selector chips/buttons, menu options). Resting controls stay
 * flat; hover/focus-visible/pressed gain the house edge light + soft
 * occlusion shadow. Selection is carried by `aria-pressed`/`aria-selected`,
 * never by a saturated variant fill.
 */
export const SettingsQuietControl = style([quietInteractiveSurface]);

/**
 * Color swatches must keep a focus ring even when unselected. Inline
 * `outline: none` on the unselected rest made keyboard focus invisible,
 * and the previous unselected border was a hardcoded light-only rgba.
 */
export const SettingsThemeSwatch = style({
  width: toRem(22),
  height: toRem(22),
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
  borderRadius: toRem(10),
  border: `${config.borderWidth.B300} solid var(--synara-card-border, ${color.Surface.ContainerLine})`,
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
  padding: `0 ${toRem(6)}`,
  height: toRem(18),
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
  gap: toRem(3),
});

export const ThemeSpecimenStop = style({
  flex: 1,
  height: toRem(8),
  borderRadius: toRem(2),
  border: '1px solid rgba(255, 255, 255, 0.22)',
});

export const ThemeSpecimenBody = style({
  padding: `${config.space.S200} ${config.space.S300}`,
  display: 'flex',
  flexDirection: 'column',
  gap: toRem(2),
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
