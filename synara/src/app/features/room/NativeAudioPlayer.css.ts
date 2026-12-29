import { style } from '@vanilla-extract/css';
import { color, config, DefaultReset, toRem } from '../../theme';

export const AudioPlayerWrapper = style({
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S100,
  width: '100%',
  maxWidth: '100%',
});

export const AudioPlayer = style([
  DefaultReset,
  {
    display: 'flex',
    flexDirection: 'column',
    gap: config.space.S100,
    width: '100%',
    maxWidth: toRem(380),
    minWidth: toRem(240),
    padding: `${config.space.S200} ${config.space.S300}`,
    borderRadius: config.radii.R400,
    backgroundColor: color.SurfaceVariant.Container,
    color: color.SurfaceVariant.OnContainer,
  },
]);

export const AudioRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S200,
  minWidth: 0,
});

export const AudioTrackColumn = style({
  display: 'flex',
  flexDirection: 'column',
  gap: toRem(4),
  flex: 1,
  minWidth: 0,
});

export const AudioMetaRow = style({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: config.space.S200,
  minWidth: 0,
});

export const AudioFilename = style({
  color: 'var(--synara-content-secondary)',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
  minWidth: 0,
});

export const AudioDuration = style({
  fontVariantNumeric: 'tabular-nums',
  color: 'var(--synara-content-tertiary)',
  whiteSpace: 'nowrap',
  flexShrink: 0,
});

export const WaveformScrubber = style({
  display: 'flex',
  alignItems: 'center',
  gap: toRem(2),
  height: toRem(24),
  width: '100%',
  cursor: 'pointer',
  userSelect: 'none',
  borderRadius: config.radii.R300,
  selectors: {
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: '2px',
    },
  },
});

export const WaveformBar = style({
  flex: 1,
  minWidth: toRem(2),
  borderRadius: config.radii.Pill,
  backgroundColor: color.SurfaceVariant.ContainerLine,
  transition: 'background-color 100ms ease-out',
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

export const WaveformBarPlayed = style({
  backgroundColor: color.Primary.Main,
});

export const ProgressScrubber = style({
  position: 'relative',
  display: 'flex',
  alignItems: 'center',
  height: toRem(16),
  width: '100%',
  cursor: 'pointer',
  userSelect: 'none',
  borderRadius: config.radii.R300,
  selectors: {
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: '2px',
    },
  },
});

export const ProgressTrack = style({
  position: 'relative',
  width: '100%',
  height: toRem(4),
  borderRadius: config.radii.Pill,
  backgroundColor: color.SurfaceVariant.ContainerLine,
  overflow: 'hidden',
});

export const ProgressFill = style({
  height: '100%',
  borderRadius: config.radii.Pill,
  backgroundColor: color.Primary.Main,
});

export const SpeedButton = style([
  DefaultReset,
  {
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    minWidth: toRem(40),
    height: toRem(32),
    padding: `0 ${config.space.S200}`,
    borderRadius: config.radii.R300,
    border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
    backgroundColor: color.Surface.Container,
    color: 'var(--synara-content-primary)',
    fontVariantNumeric: 'tabular-nums',
    cursor: 'pointer',
    flexShrink: 0,
    transition: 'background-color 140ms ease-out, border-color 140ms ease-out',
    selectors: {
      '&:hover': {
        backgroundColor: color.Surface.ContainerHover,
      },
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: '2px',
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
      '(prefers-contrast: more)': {
        borderColor: color.Surface.OnContainer,
      },
    },
  },
]);
