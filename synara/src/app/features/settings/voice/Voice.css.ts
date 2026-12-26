import { style } from '@vanilla-extract/css';
import { color, config, toRem } from 'folds';

export const PresetRow = style({
  display: 'flex',
  flexWrap: 'wrap',
  gap: config.space.S200,
});

export const PresetChip = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(6),
  padding: `${toRem(7)} ${toRem(12)}`,
  borderRadius: toRem(999),
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Surface.Container,
  color: color.Surface.OnContainer,
  fontSize: toRem(13),
  fontWeight: 500,
  cursor: 'pointer',
  transition: 'border-color 140ms ease, background-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover': {
      backgroundColor: color.Surface.ContainerHover,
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
  width: toRem(7),
  height: toRem(7),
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

export const SegmentedControl = style({
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(2),
  padding: toRem(3),
  borderRadius: toRem(10),
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Surface.Container,
  flexShrink: 0,
});

export const SegmentButton = style({
  appearance: 'none',
  border: 'none',
  borderRadius: toRem(7),
  padding: `${toRem(6)} ${toRem(12)}`,
  background: 'transparent',
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(13),
  fontWeight: 500,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover': {
      color: 'var(--synara-content-primary)',
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(-2),
    },
    '&[aria-pressed="true"]': {
      backgroundColor: color.Primary.Container,
      color: color.Primary.OnContainer,
      fontWeight: 600,
    },
  },
});

export const SecondaryActionButton = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(6),
  height: toRem(32),
  padding: `0 ${toRem(12)}`,
  borderRadius: config.radii.R300,
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Surface.Container,
  color: 'var(--synara-content-primary)',
  fontSize: toRem(13),
  fontWeight: 600,
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  transition: 'background-color 140ms ease, border-color 140ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Surface.ContainerHover,
      borderColor: color.Primary.ContainerLine,
    },
    '&:disabled': {
      opacity: 0.55,
      cursor: 'default',
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
});

export const TextLinkButton = style({
  appearance: 'none',
  border: 'none',
  padding: 0,
  background: 'transparent',
  color: color.Primary.Main,
  fontSize: toRem(12.5),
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
  gap: toRem(6),
  padding: `${toRem(3)} ${toRem(9)}`,
  borderRadius: toRem(999),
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
  width: toRem(6),
  height: toRem(6),
  borderRadius: '50%',
  backgroundColor: 'currentColor',
});

export const SavedBadge = style({
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(6),
  fontSize: toRem(12.5),
  fontWeight: 600,
  color: color.Success.Main,
});

export const ErrorText = style({
  fontSize: toRem(12.5),
  lineHeight: 1.4,
  color: color.Critical.Main,
});

export const InstructionsTextarea = style({
  width: '100%',
  minHeight: toRem(88),
  resize: 'vertical',
  padding: `${toRem(10)} ${toRem(12)}`,
  borderRadius: toRem(8),
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Background.Container,
  color: color.Background.OnContainer,
  fontFamily: 'inherit',
  fontSize: toRem(13),
  lineHeight: 1.45,
  boxSizing: 'border-box',
  selectors: {
    '&:focus': {
      outline: 'none',
      borderColor: color.Primary.Main,
    },
  },
});
