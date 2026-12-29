import { style } from '@vanilla-extract/css';
import { color, config, DefaultReset, toRem } from '../../theme';

export const RecordingBar = style([
  DefaultReset,
  {
    display: 'flex',
    alignItems: 'center',
    gap: config.space.S300,
    minHeight: toRem(44),
    padding: `${config.space.S200} ${config.space.S300}`,
    margin: `0 ${config.space.S300} ${config.space.S200}`,
    borderRadius: config.radii.R400,
    backgroundColor: color.SurfaceVariant.Container,
    border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
    color: color.SurfaceVariant.OnContainer,
  },
]);

export const RecordingDot = style({
  width: toRem(8),
  height: toRem(8),
  borderRadius: config.radii.Pill,
  backgroundColor: color.Critical.Main,
  flexShrink: 0,
});

export const RecordingTimer = style({
  fontVariantNumeric: 'tabular-nums',
  minWidth: toRem(36),
  color: color.Surface.OnContainer,
  flexShrink: 0,
});

export const LevelMeter = style({
  display: 'flex',
  alignItems: 'center',
  gap: toRem(2),
  flex: 1,
  minWidth: toRem(64),
  height: toRem(24),
  overflow: 'hidden',
});

export const LevelBar = style({
  flex: 1,
  minWidth: toRem(2),
  maxWidth: toRem(4),
  borderRadius: config.radii.Pill,
  backgroundColor: color.Primary.Main,
  opacity: 0.8,
  transition: 'height 70ms ease-out',
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

export const MentionHint = style({
  padding: `${toRem(2)} ${config.space.S200}`,
  borderRadius: config.radii.Pill,
  backgroundColor: color.Surface.Container,
  color: color.Surface.OnContainer,
  whiteSpace: 'nowrap',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  maxWidth: toRem(140),
  flexShrink: 0,
});
