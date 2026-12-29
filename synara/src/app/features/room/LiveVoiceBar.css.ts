import { keyframes, style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';
import { continuousMotion } from '../../utils/motion';

const pulseWave = keyframes({
  '0%, 100%': { transform: 'scaleY(0.38)' },
  '50%': { transform: 'scaleY(1)' },
});

const shimmerRing = keyframes({
  '0%, 100%': { opacity: 0.72 },
  '50%': { opacity: 1 },
});

export const HudContainer = style({
  flexShrink: 0,
  padding: `${config.space.S200} ${config.space.S300}`,
  borderBottom: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
  backgroundColor: color.Surface.Container,
  pointerEvents: 'none',
  zIndex: 2,
});

export const HudSurface = style({
  pointerEvents: 'auto',
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S200,
  padding: `${config.space.S300} ${config.space.S400}`,
  borderRadius: config.radii.R500,
  backgroundColor: color.SurfaceVariant.Container,
  color: color.SurfaceVariant.OnContainer,
  border: `${config.borderWidth.B300} solid color-mix(in srgb, ${color.Primary.Main} 40%, ${color.SurfaceVariant.ContainerLine})`,
  boxShadow: `0 8px 24px -10px ${color.Other.Shadow}, 0 0 0 1px ${color.SurfaceVariant.ContainerLine}`,
  transition: 'border-color 180ms ease, box-shadow 180ms ease',
  selectors: {
    '&[data-layout="inline"]': {
      flexDirection: 'row',
      flexWrap: 'wrap',
      alignItems: 'center',
      justifyContent: 'space-between',
      gap: `${config.space.S200} ${config.space.S300}`,
    },
    '&[data-tone="speaking"]': {
      borderColor: `color-mix(in srgb, ${color.Primary.Main} 65%, ${color.SurfaceVariant.ContainerLine})`,
      boxShadow: `0 8px 24px -10px color-mix(in srgb, ${color.Primary.Main} 24%, ${color.Other.Shadow})`,
    },
    '&[data-tone="summary"]': {
      borderColor: `color-mix(in srgb, ${color.Success.Main} 55%, ${color.SurfaceVariant.ContainerLine})`,
    },
    '&[data-tone="elsewhere"]': {
      borderColor: color.Warning.ContainerLine,
    },
    '&[data-tone="error"]': {
      borderColor: color.Critical.ContainerLine,
    },
    '&[data-tone="muted"]': {
      borderColor: color.SurfaceVariant.ContainerLine,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      borderColor: color.Surface.OnContainer,
      boxShadow: 'none',
      selectors: {
        '&[data-tone]': {
          borderColor: color.Surface.OnContainer,
          boxShadow: 'none',
        },
      },
    },
  },
});

export const HudTopRow = style({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: config.space.S300,
  minWidth: 0,
  width: '100%',
});

export const OrbWrap = style(
  continuousMotion(
    {
      position: 'relative',
      width: toRem(36),
      height: toRem(36),
      borderRadius: '50%',
      display: 'inline-flex',
      alignItems: 'center',
      justifyContent: 'center',
      flexShrink: 0,
      backgroundColor: color.Primary.Container,
      border: `${config.borderWidth.B300} solid ${color.Primary.ContainerLine}`,
      animation: `${shimmerRing} 2.6s ease-in-out infinite`,
      selectors: {
        '[data-tone="speaking"] &': {
          backgroundColor: color.Primary.Container,
          borderColor: color.Primary.Main,
        },
        '[data-tone="summary"] &': {
          backgroundColor: color.Success.Container,
          borderColor: color.Success.ContainerLine,
        },
        '[data-tone="elsewhere"] &': {
          backgroundColor: color.Warning.Container,
          borderColor: color.Warning.ContainerLine,
          animation: 'none',
        },
        '[data-tone="error"] &': {
          backgroundColor: color.Critical.Container,
          borderColor: color.Critical.ContainerLine,
          animation: 'none',
        },
        '[data-tone="muted"] &': {
          backgroundColor: color.Surface.Container,
          borderColor: color.SurfaceVariant.ContainerLine,
          animation: 'none',
        },
      },
      '@media': {
        '(prefers-reduced-motion: reduce)': {
          animation: 'none',
        },
      },
    },
    { animationTimingFunction: 'steps(4, end)' }
  )
);

export const WaveBars = style({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(2),
  height: toRem(16),
});

export const WaveBar = style({
  width: toRem(2),
  height: toRem(16),
  borderRadius: config.radii.Pill,
  backgroundColor: color.Primary.Main,
  transformOrigin: 'center',
  transition: 'transform 70ms linear',
  selectors: {
    '[data-tone="summary"] &': {
      backgroundColor: color.Success.Main,
    },
    '[data-tone="elsewhere"] &': {
      backgroundColor: color.Warning.Main,
    },
    '[data-tone="error"] &': {
      backgroundColor: color.Critical.Main,
    },
    '[data-tone="muted"] &': {
      backgroundColor: 'var(--synara-content-tertiary)',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

export const WaveBarAnimated = style(
  continuousMotion(
    {
      animation: `${pulseWave} 1.05s ease-in-out infinite`,
      '@media': {
        '(prefers-reduced-motion: reduce)': {
          animation: 'none',
        },
      },
    },
    { animationTimingFunction: 'steps(4, end)' }
  )
);

export const StatusStack = style({
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
  flexGrow: 1,
  gap: toRem(2),
});

export const StatusHeaderRow = style({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: config.space.S200,
  minWidth: 0,
});

export const StatusLabel = style({
  fontSize: toRem(14),
  fontWeight: config.fontWeight.W600,
  color: 'var(--synara-content-primary)',
  whiteSpace: 'nowrap',
});

export const RolePill = style({
  display: 'inline-flex',
  alignItems: 'center',
  padding: `${toRem(2)} ${config.space.S200}`,
  borderRadius: config.radii.Pill,
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
  letterSpacing: '0.01em',
  backgroundColor: color.Primary.Container,
  color: color.Primary.OnContainer,
  border: `${config.borderWidth.B300} solid ${color.Primary.ContainerLine}`,
  whiteSpace: 'nowrap',
  selectors: {
    '&[data-kind="subtle"]': {
      backgroundColor: color.Surface.Container,
      color: 'var(--synara-content-secondary)',
      borderColor: color.SurfaceVariant.ContainerLine,
    },
  },
});

export const CaptionText = style({
  fontSize: toRem(12),
  lineHeight: 1.4,
  color: 'var(--synara-content-secondary)',
  display: '-webkit-box',
  WebkitLineClamp: 2,
  WebkitBoxOrient: 'vertical',
  overflow: 'hidden',
});

export const ControlsRow = style({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: config.space.S200,
  flexShrink: 0,
  maxWidth: '100%',
});

export const ActionPill = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  gap: config.space.S200,
  minHeight: toRem(32),
  padding: `${config.space.S100} ${config.space.S300}`,
  borderRadius: config.radii.Pill,
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
  backgroundColor: color.Surface.Container,
  color: 'var(--synara-content-primary)',
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  transition: 'background-color 120ms ease, border-color 120ms ease, color 120ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Surface.ContainerHover,
    },
    '&:disabled': {
      opacity: 0.48,
      cursor: 'not-allowed',
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
    '&[data-active="true"]': {
      borderColor: color.Primary.ContainerLine,
      backgroundColor: color.Primary.Container,
      color: color.Primary.OnContainer,
    },
    '&[data-variant="talk"]': {
      borderColor: color.Primary.ContainerLine,
      backgroundColor: color.Primary.Container,
      color: color.Primary.OnContainer,
    },
    '&[data-variant="talk"]:hover:not(:disabled)': {
      backgroundColor: color.Primary.ContainerHover,
    },
    '&[data-variant="talk"][data-active="true"]': {
      borderColor: color.Primary.Main,
      backgroundColor: color.Primary.Main,
      color: color.Primary.OnMain,
    },
    '&[data-variant="muted"][data-active="true"]': {
      borderColor: color.Warning.ContainerLine,
      backgroundColor: color.Warning.Container,
      color: color.Warning.OnContainer,
    },
    '&[data-variant="danger"]': {
      borderColor: color.Critical.ContainerLine,
      backgroundColor: color.Critical.Container,
      color: color.Critical.OnContainer,
    },
    '&[data-variant="danger"]:hover:not(:disabled)': {
      backgroundColor: color.Critical.ContainerHover,
      borderColor: color.Critical.Main,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      borderColor: 'currentColor',
      selectors: {
        '&[data-active], &[data-variant], &[data-live], &:hover:not(:disabled)': {
          borderColor: 'currentColor',
        },
        '&[data-variant][data-active], &[data-variant]:hover:not(:disabled), &[data-active]:hover:not(:disabled)':
          {
            borderColor: 'currentColor',
          },
      },
    },
  },
});

export const KeyHint = style({
  fontFamily: 'var(--font-mono)',
  fontSize: toRem(11),
  fontWeight: config.fontWeight.W600,
  padding: `${toRem(2)} ${config.space.S100}`,
  borderRadius: config.radii.R300,
  backgroundColor: `color-mix(in srgb, currentColor 12%, transparent)`,
  border: `1px solid color-mix(in srgb, currentColor 22%, transparent)`,
  lineHeight: 1.3,
});

export const HeaderEntryButton = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: config.space.S100,
  height: toRem(32),
  padding: `0 ${config.space.S300}`,
  marginRight: config.space.S100,
  borderRadius: config.radii.Pill,
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
  backgroundColor: 'transparent',
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, border-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Surface.ContainerHover,
      color: 'var(--synara-content-primary)',
      borderColor: color.Primary.ContainerLine,
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
    '&[data-live="here"]': {
      borderColor: color.Primary.ContainerLine,
      backgroundColor: color.Primary.Container,
      color: color.Primary.OnContainer,
    },
    '&[data-live="elsewhere"]': {
      borderColor: color.Warning.ContainerLine,
      backgroundColor: color.Warning.Container,
      color: color.Warning.OnContainer,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      borderColor: 'currentColor',
      selectors: {
        '&:hover:not(:disabled), &[data-active], &[data-variant], &[data-live], &[data-live]:hover:not(:disabled)':
          {
            borderColor: 'currentColor',
          },
      },
    },
  },
});
