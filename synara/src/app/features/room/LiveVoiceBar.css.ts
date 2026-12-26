import { keyframes, style } from '@vanilla-extract/css';
import { color, config, toRem } from 'folds';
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
  gap: toRem(10),
  padding: `${toRem(10)} ${toRem(14)}`,
  borderRadius: toRem(16),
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
      gap: `${toRem(8)} ${config.space.S300}`,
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
      width: toRem(34),
      height: toRem(34),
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
  gap: toRem(2.5),
  height: toRem(16),
});

export const WaveBar = style({
  width: toRem(2.5),
  height: toRem(14),
  borderRadius: toRem(999),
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
  gap: toRem(6),
  minWidth: 0,
});

export const StatusLabel = style({
  fontSize: toRem(13),
  fontWeight: 650,
  color: 'var(--synara-content-primary)',
  whiteSpace: 'nowrap',
});

export const RolePill = style({
  display: 'inline-flex',
  alignItems: 'center',
  padding: `${toRem(1.5)} ${toRem(7)}`,
  borderRadius: toRem(999),
  fontSize: toRem(10.5),
  fontWeight: 600,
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
  lineHeight: 1.38,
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
  gap: toRem(6),
  flexShrink: 0,
  maxWidth: '100%',
});

export const ModePillGroup = style({
  display: 'inline-flex',
  alignItems: 'center',
  padding: toRem(2),
  borderRadius: toRem(999),
  backgroundColor: color.Surface.Container,
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  flexShrink: 0,
});

export const ModePillButton = style({
  appearance: 'none',
  border: 'none',
  background: 'transparent',
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(11.5),
  fontWeight: 500,
  padding: `${toRem(4)} ${toRem(9)}`,
  borderRadius: toRem(999),
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  transition: 'background-color 120ms ease, color 120ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      color: 'var(--synara-content-primary)',
    },
    '&:disabled': {
      opacity: 0.55,
      cursor: 'not-allowed',
    },
    '&[aria-pressed="true"]': {
      backgroundColor: color.Primary.Container,
      color: color.Primary.OnContainer,
      fontWeight: 600,
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(-2),
    },
  },
});

export const ActionPill = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(6),
  padding: `${toRem(5)} ${toRem(11)}`,
  borderRadius: toRem(999),
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Surface.Container,
  color: 'var(--synara-content-primary)',
  fontSize: toRem(12),
  fontWeight: 600,
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  transition: 'background-color 120ms ease, border-color 120ms ease, color 120ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Surface.ContainerHover,
    },
    '&:disabled': {
      opacity: 0.55,
      cursor: 'default',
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
      fontWeight: 650,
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
      backgroundColor: color.Critical.Main,
      borderColor: color.Critical.Main,
      color: color.Critical.OnMain,
    },
  },
});

export const KeyHint = style({
  fontSize: toRem(10),
  fontWeight: 600,
  padding: `${toRem(1)} ${toRem(5)}`,
  borderRadius: toRem(4),
  backgroundColor: `color-mix(in srgb, currentColor 12%, transparent)`,
  border: `1px solid color-mix(in srgb, currentColor 22%, transparent)`,
  lineHeight: 1.3,
});

export const HeaderEntryButton = style({
  appearance: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(6),
  height: toRem(32),
  padding: `0 ${toRem(10)}`,
  marginRight: toRem(4),
  borderRadius: toRem(999),
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: 'transparent',
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(12),
  fontWeight: 600,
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
});
