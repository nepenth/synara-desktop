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
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: color.Surface.Container,
  color: color.Surface.OnContainer,
  fontSize: toRem(13),
  fontWeight: 500,
  cursor: 'pointer',
  transition: 'border-color 140ms ease, background-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover': {
      background: color.Surface.ContainerHover,
    },
    '&[aria-pressed="true"]': {
      borderColor: 'color-mix(in srgb, var(--tc-primary-high, #22d3ee) 65%, transparent)',
      background: 'color-mix(in srgb, var(--bg-primary, #22d3ee) 16%, transparent)',
      color: 'var(--tc-surface-high)',
      fontWeight: 600,
    },
  },
});

export const PresetDot = style({
  width: toRem(7),
  height: toRem(7),
  borderRadius: '50%',
  background: 'currentColor',
  opacity: 0.4,
  selectors: {
    [`${PresetChip}[aria-pressed="true"] &`]: {
      background: '#22d3ee',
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
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: color.Surface.Container,
  flexShrink: 0,
});

export const SegmentButton = style({
  appearance: 'none',
  border: 'none',
  borderRadius: toRem(7),
  padding: `${toRem(6)} ${toRem(12)}`,
  background: 'transparent',
  color: color.Surface.OnContainer,
  opacity: 0.72,
  fontSize: toRem(13),
  fontWeight: 500,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, opacity 140ms ease, color 140ms ease',
  selectors: {
    '&:hover': {
      opacity: 1,
    },
    '&[aria-pressed="true"]': {
      background: 'color-mix(in srgb, var(--bg-primary, #22d3ee) 20%, transparent)',
      color: 'var(--tc-surface-high)',
      opacity: 1,
      fontWeight: 600,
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
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: color.Surface.Container,
  color: color.Surface.OnContainer,
  selectors: {
    '&[data-sync="synced"]': {
      borderColor: 'color-mix(in srgb, #22d3ee 45%, transparent)',
      background: 'color-mix(in srgb, #22d3ee 12%, transparent)',
      color: '#22d3ee',
    },
    '&[data-sync="local_only"]': {
      borderColor: 'color-mix(in srgb, #f59e0b 45%, transparent)',
      background: 'color-mix(in srgb, #f59e0b 12%, transparent)',
      color: '#f59e0b',
    },
  },
});

export const SyncDot = style({
  width: toRem(6),
  height: toRem(6),
  borderRadius: '50%',
  background: 'currentColor',
});

export const InstructionsTextarea = style({
  width: '100%',
  minHeight: toRem(88),
  resize: 'vertical',
  padding: `${toRem(10)} ${toRem(12)}`,
  borderRadius: toRem(8),
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: color.Background.Container,
  color: color.Background.OnContainer,
  fontFamily: 'inherit',
  fontSize: toRem(13),
  lineHeight: 1.45,
  boxSizing: 'border-box',
  selectors: {
    '&:focus': {
      outline: 'none',
      borderColor: 'color-mix(in srgb, var(--tc-primary-high, #22d3ee) 70%, transparent)',
    },
  },
});
