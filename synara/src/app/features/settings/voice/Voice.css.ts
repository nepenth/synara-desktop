import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../../theme';

export const PresetRow = style({
  display: 'flex',
  flexWrap: 'wrap',
  gap: config.space.S200,
});

export const PresetChip = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(8),
  padding: `${toRem(8)} ${toRem(12)}`,
  borderRadius: 'var(--synara-radius-pill, 9999px)',
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
  backgroundColor: 'var(--synara-control-button-bg, var(--synara-control-tonal-bg))',
  color: 'var(--synara-content-heading)',
  fontSize: toRem(13),
  fontWeight: 500,
  cursor: 'pointer',
  transition: 'border-color 140ms ease, background-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover': {
      backgroundColor:
        'var(--synara-control-button-hover-bg, var(--synara-control-tonal-hover-bg))',
      borderColor: 'var(--synara-control-outline-hover)',
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
    '&[aria-pressed="true"]': {
      borderColor: color.Primary.ContainerLine,
      backgroundColor: color.Primary.Container,
      color: color.Primary.OnContainer,
      fontWeight: 600,
    },
  },
});

export const PresetDot = style({
  width: toRem(8),
  height: toRem(8),
  borderRadius: '50%',
  backgroundColor: 'currentColor',
  opacity: 0.4,
  selectors: {
    [`${PresetChip}[aria-pressed="true"] &`]: {
      backgroundColor: color.Primary.Main,
      opacity: 1,
    },
  },
});

export const TextLinkButton = style({
  appearance: 'none',
  border: 'none',
  padding: 0,
  background: 'transparent',
  color: color.Primary.Main,
  fontSize: toRem(13),
  fontWeight: 600,
  cursor: 'pointer',
  alignSelf: 'flex-start',
  selectors: {
    '&:hover': {
      textDecoration: 'underline',
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
      borderRadius: toRem(4),
    },
  },
});

export const SyncStatusPill = style({
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(8),
  padding: `${toRem(4)} ${toRem(12)}`,
  borderRadius: 'var(--synara-radius-pill, 9999px)',
  fontSize: toRem(11),
  fontWeight: 600,
  letterSpacing: '0.01em',
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Surface.Container,
  color: 'var(--synara-content-secondary)',
  selectors: {
    '&[data-sync="synced"]': {
      borderColor: color.Success.ContainerLine,
      backgroundColor: color.Success.Container,
      color: color.Success.OnContainer,
    },
    '&[data-sync="local_only"]': {
      borderColor: color.Warning.ContainerLine,
      backgroundColor: color.Warning.Container,
      color: color.Warning.OnContainer,
    },
  },
});

export const SyncDot = style({
  width: toRem(8),
  height: toRem(8),
  borderRadius: '50%',
  backgroundColor: 'currentColor',
});

export const InstructionsTextarea = style({
  width: '100%',
  minHeight: toRem(88),
  resize: 'vertical',
  padding: `${toRem(12)} ${toRem(12)}`,
  borderRadius: 'var(--synara-radius-md, 8px)',
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
  backgroundColor: 'var(--synara-control-field-bg, var(--synara-well-background))',
  color: 'var(--synara-content-primary)',
  fontFamily: 'inherit',
  fontSize: toRem(13),
  lineHeight: 1.5,
  boxSizing: 'border-box',
  selectors: {
    '&:focus': {
      borderColor: color.Primary.Main,
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B500} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
      borderColor: color.Primary.Main,
    },
  },
});
