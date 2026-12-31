import { keyframes, style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';
import { continuousMotion } from '../../utils/motion';

const auraBreath = keyframes({
  '0%, 100%': { transform: 'scale(0.95)', opacity: 0.45 },
  '50%': { transform: 'scale(1.06)', opacity: 0.85 },
});

const orbitSpin = keyframes({
  '0%': { transform: 'rotate(0deg)' },
  '100%': { transform: 'rotate(360deg)' },
});

const eqPulse = keyframes({
  '0%, 100%': { transform: 'scaleY(0.32)' },
  '50%': { transform: 'scaleY(1)' },
});

export const Backdrop = style({
  position: 'fixed',
  inset: 0,
  zIndex: 1200,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  padding: config.space.S400,
  background: color.Other.Overlay,
  backdropFilter: 'blur(10px)',
  '@media': {
    '(prefers-contrast: more)': {
      backdropFilter: 'none',
      background: 'rgba(0, 0, 0, 0.78)',
    },
    '(prefers-reduced-transparency: reduce)': {
      backdropFilter: 'none',
      background: 'rgba(0, 0, 0, 0.82)',
    },
  },
});

export const DialogSurface = style({
  width: 'min(480px, 100%)',
  maxHeight: 'min(640px, calc(100vh - 32px))',
  display: 'flex',
  flexDirection: 'column',
  overflow: 'hidden',
  borderRadius: toRem(16),
  backgroundColor: color.SurfaceVariant.Container,
  color: color.SurfaceVariant.OnContainer,
  border: `${config.borderWidth.B300} solid color-mix(in srgb, ${color.Primary.Main} 36%, ${color.SurfaceVariant.ContainerLine})`,
  boxShadow: `0 24px 60px -16px rgba(0, 0, 0, 0.42), 0 0 0 1px ${color.SurfaceVariant.ContainerLine}`,
  transition: 'border-color 180ms ease, box-shadow 180ms ease',
  selectors: {
    '&[data-tone="speaking"]': {
      borderColor: `color-mix(in srgb, ${color.Primary.Main} 60%, ${color.SurfaceVariant.ContainerLine})`,
      boxShadow: `0 24px 60px -16px color-mix(in srgb, ${color.Primary.Main} 28%, rgba(0, 0, 0, 0.36))`,
    },
    '&[data-tone="error"]': {
      borderColor: `color-mix(in srgb, ${color.Critical.Main} 55%, ${color.SurfaceVariant.ContainerLine})`,
      boxShadow: `0 24px 56px -16px color-mix(in srgb, ${color.Critical.Main} 24%, rgba(0, 0, 0, 0.34))`,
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

export const Header = style({
  flexShrink: 0,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: config.space.S300,
  padding: `${config.space.S300} ${config.space.S500}`,
  borderBottom: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
});

export const HeaderMeta = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S200,
  minWidth: 0,
});

export const Title = style({
  fontSize: toRem(16),
  fontWeight: config.fontWeight.W600,
  color: 'var(--synara-content-primary)',
  letterSpacing: '-0.01em',
  whiteSpace: 'nowrap',
});

export const MetaPill = style({
  display: 'inline-flex',
  alignItems: 'center',
  gap: config.space.S100,
  padding: `${toRem(2)} ${config.space.S200}`,
  borderRadius: config.radii.Pill,
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
  letterSpacing: '0.01em',
  backgroundColor: color.Primary.Container,
  color: color.Primary.OnContainer,
  border: `${config.borderWidth.B300} solid ${color.Primary.ContainerLine}`,
  whiteSpace: 'nowrap',
});

export const HeaderButton = style({
  appearance: 'none',
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
  backgroundColor: color.Surface.Container,
  color: 'var(--synara-content-primary)',
  borderRadius: config.radii.Pill,
  minHeight: toRem(32),
  padding: `${config.space.S100} ${config.space.S300}`,
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
  cursor: 'pointer',
  flexShrink: 0,
  transition: 'background-color 140ms ease, border-color 140ms ease',
  selectors: {
    '&:hover': {
      backgroundColor: color.Surface.ContainerHover,
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      borderColor: 'currentColor',
      selectors: {
        '&[data-active], &[data-variant], &:hover:not(:disabled)': {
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

export const StageScroll = style({
  flex: '1 1 auto',
  minHeight: 0,
  overflowY: 'auto',
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  padding: config.space.S500,
  '@media': {
    '(max-height: 600px)': {
      padding: `${config.space.S400} ${config.space.S500}`,
    },
  },
});

/** Safe vertical centering that never clips top/bottom content when overflowing. */
export const StageContent = style({
  width: '100%',
  margin: 'auto 0',
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: toRem(16),
  '@media': {
    '(max-height: 600px)': {
      gap: toRem(12),
    },
  },
});

export const OrbStage = style({
  position: 'relative',
  width: toRem(136),
  height: toRem(136),
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  '@media': {
    '(max-height: 600px)': {
      width: toRem(96),
      height: toRem(96),
    },
  },
});

export const OrbAurora = style(
  continuousMotion(
    {
      position: 'absolute',
      inset: toRem(-8),
      borderRadius: '50%',
      background: `radial-gradient(circle, color-mix(in srgb, ${color.Primary.Main} 30%, transparent) 0%, color-mix(in srgb, ${color.Primary.Main} 10%, transparent) 52%, transparent 74%)`,
      filter: 'blur(12px)',
      animation: `${auraBreath} 3.2s ease-in-out infinite`,
      transition: 'transform 90ms linear, background 220ms ease',
      selectors: {
        '[data-tone="speaking"] &': {
          background: `radial-gradient(circle, color-mix(in srgb, ${color.Primary.Main} 42%, transparent) 0%, color-mix(in srgb, ${color.Success.Main} 16%, transparent) 54%, transparent 74%)`,
        },
        '[data-tone="error"] &': {
          background: `radial-gradient(circle, color-mix(in srgb, ${color.Critical.Main} 28%, transparent) 0%, transparent 72%)`,
          animation: 'none',
        },
        '[data-tone="muted"] &': {
          background: `radial-gradient(circle, color-mix(in srgb, ${color.SurfaceVariant.ContainerLine} 35%, transparent) 0%, transparent 70%)`,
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

export const OrbRing = style(
  continuousMotion(
    {
      position: 'absolute',
      inset: toRem(4),
      borderRadius: '50%',
      padding: toRem(2),
      background: `conic-gradient(from 0deg, ${color.Primary.Main}, color-mix(in srgb, ${color.Primary.Main} 28%, transparent), color-mix(in srgb, ${color.Primary.Main} 14%, transparent), ${color.Primary.Main})`,
      WebkitMask: 'linear-gradient(#fff 0 0) content-box, linear-gradient(#fff 0 0)',
      WebkitMaskComposite: 'xor',
      maskComposite: 'exclude',
      animation: `${orbitSpin} 7s linear infinite`,
      selectors: {
        '[data-tone="speaking"] &': {
          background: `conic-gradient(from 0deg, ${color.Primary.Main}, ${color.Success.Main}, color-mix(in srgb, ${color.Primary.Main} 32%, transparent), ${color.Primary.Main})`,
          animationDuration: '4s',
        },
        '[data-tone="error"] &': {
          background: color.Critical.Main,
          animation: 'none',
        },
        '[data-tone="muted"] &': {
          background: color.SurfaceVariant.ContainerLine,
          animation: 'none',
        },
      },
      '@media': {
        '(prefers-reduced-motion: reduce)': {
          animation: 'none',
        },
      },
    },
    { animationTimingFunction: 'steps(6, end)' }
  )
);

export const OrbCore = style({
  position: 'relative',
  width: '82%',
  height: '82%',
  borderRadius: '50%',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  background: `radial-gradient(circle at 32% 28%, color-mix(in srgb, ${color.Primary.Main} 18%, ${color.Surface.Container}), ${color.Surface.Container} 78%)`,
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  boxShadow: `inset 0 1px 10px color-mix(in srgb, ${color.Primary.Main} 10%, transparent)`,
  selectors: {
    '[data-tone="speaking"] &': {
      background: `radial-gradient(circle at 32% 28%, color-mix(in srgb, ${color.Primary.Main} 26%, ${color.Primary.Container}), ${color.Surface.Container} 78%)`,
    },
    '[data-tone="error"] &': {
      background: `radial-gradient(circle at 32% 28%, color-mix(in srgb, ${color.Critical.Main} 18%, ${color.Critical.Container}), ${color.Surface.Container} 78%)`,
    },
  },
});

export const EqBars = style({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: config.space.S100,
  height: toRem(40),
  '@media': {
    '(max-height: 600px)': {
      height: toRem(32),
      gap: config.space.S100,
    },
  },
});

export const EqBar = style({
  width: toRem(4),
  height: '100%',
  borderRadius: config.radii.Pill,
  backgroundColor: color.Primary.Main,
  transformOrigin: 'center',
  transition: 'transform 75ms linear',
  selectors: {
    '[data-tone="speaking"] &': {
      backgroundColor: color.Primary.Main,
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

export const EqBarAnimated = style(
  continuousMotion(
    {
      animation: `${eqPulse} 0.95s ease-in-out infinite`,
      '@media': {
        '(prefers-reduced-motion: reduce)': {
          animation: 'none',
        },
      },
    },
    { animationTimingFunction: 'steps(4, end)' }
  )
);

export const StatusBlock = style({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: toRem(4),
  textAlign: 'center',
  maxWidth: '100%',
  flexShrink: 0,
});

export const StatusHeadline = style({
  fontSize: toRem(20),
  fontWeight: config.fontWeight.W600,
  letterSpacing: '-0.02em',
  color: 'var(--synara-content-primary)',
  '@media': {
    '(max-height: 600px)': {
      fontSize: toRem(16),
    },
  },
});

export const StatusSubtle = style({
  fontSize: toRem(12),
  color: 'var(--synara-content-secondary)',
  maxWidth: '100%',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
});

export const TranscriptCard = style({
  flexShrink: 0,
  width: '100%',
  minHeight: toRem(56),
  maxHeight: toRem(144),
  overflowY: 'auto',
  padding: `${config.space.S300} ${config.space.S400}`,
  borderRadius: config.radii.R500,
  backgroundColor: color.Surface.Container,
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  fontSize: toRem(14),
  lineHeight: 1.5,
  color: 'var(--synara-content-primary)',
  boxSizing: 'border-box',
  '@media': {
    '(max-height: 600px)': {
      maxHeight: toRem(104),
      padding: `${config.space.S200} ${config.space.S300}`,
    },
  },
});

export const ErrorCard = style({
  flexShrink: 0,
  width: '100%',
  display: 'flex',
  alignItems: 'flex-start',
  gap: config.space.S200,
  padding: `${config.space.S300} ${config.space.S400}`,
  borderRadius: config.radii.R500,
  backgroundColor: color.Critical.Container,
  border: `${config.borderWidth.B300} solid ${color.Critical.ContainerLine}`,
  color: color.Critical.OnContainer,
  fontSize: toRem(13),
  lineHeight: 1.45,
  boxSizing: 'border-box',
});

export const FooterDock = style({
  flexShrink: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S300,
  padding: `${config.space.S400} ${config.space.S500}`,
  borderTop: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  backgroundColor: color.Surface.Container,
});

export const ModeLockHint = style({
  fontSize: toRem(12),
  color: 'var(--synara-content-secondary)',
  textAlign: 'center',
});

export const PrimaryActionRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S300,
});

export const PrimaryButton = style({
  appearance: 'none',
  flex: '1 1 auto',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: config.space.S200,
  minHeight: toRem(44),
  padding: `${config.space.S300} ${config.space.S400}`,
  borderRadius: config.radii.Pill,
  border: `${config.borderWidth.B300} solid ${color.Primary.ContainerLine}`,
  backgroundColor: color.Primary.Container,
  color: color.Primary.OnContainer,
  fontSize: toRem(14),
  fontWeight: config.fontWeight.W600,
  cursor: 'pointer',
  transition:
    'background-color 140ms ease, color 140ms ease, border-color 140ms ease, transform 90ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Primary.ContainerHover,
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
      backgroundColor: color.Primary.Main,
      borderColor: color.Primary.Main,
      color: color.Primary.OnMain,
    },
    '&[data-variant="muted"]': {
      borderColor: `var(--synara-control-outline, ${color.SurfaceVariant.ContainerLine})`,
      backgroundColor: color.SurfaceVariant.Container,
      color: 'var(--synara-content-primary)',
    },
    '&[data-variant="muted"]:hover:not(:disabled)': {
      backgroundColor: color.SurfaceVariant.ContainerHover,
    },
    '&[data-variant="muted"][data-active="true"]': {
      borderColor: color.Warning.ContainerLine,
      backgroundColor: color.Warning.Container,
      color: color.Warning.OnContainer,
    },
    '&[data-variant="solid"]': {
      backgroundColor: color.Primary.Main,
      borderColor: color.Primary.Main,
      color: color.Primary.OnMain,
    },
    '&[data-variant="solid"]:hover:not(:disabled)': {
      backgroundColor: color.Primary.MainHover,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      borderColor: 'currentColor',
      selectors: {
        '&[data-active], &[data-variant], &:hover:not(:disabled)': {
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

export const EndCallButton = style({
  appearance: 'none',
  flexShrink: 0,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: config.space.S200,
  minHeight: toRem(44),
  padding: `0 ${config.space.S500}`,
  borderRadius: config.radii.Pill,
  border: `${config.borderWidth.B300} solid ${color.Critical.ContainerLine}`,
  backgroundColor: color.Critical.Container,
  color: color.Critical.OnContainer,
  fontSize: toRem(14),
  fontWeight: config.fontWeight.W600,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, border-color 140ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Critical.ContainerHover,
      borderColor: color.Critical.Main,
    },
    '&:disabled': {
      opacity: 0.48,
      cursor: 'not-allowed',
    },
    '&:focus-visible': {
      outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      borderColor: color.Critical.Main,
    },
  },
});

export const FloatingPill = style({
  position: 'fixed',
  right: config.space.S500,
  bottom: config.space.S500,
  zIndex: 1100,
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S300,
  padding: `${config.space.S200} ${config.space.S300}`,
  borderRadius: config.radii.Pill,
  backgroundColor: color.SurfaceVariant.Container,
  color: color.SurfaceVariant.OnContainer,
  border: `${config.borderWidth.B300} solid ${color.Primary.ContainerLine}`,
  boxShadow: `0 14px 36px -10px rgba(0, 0, 0, 0.36), 0 0 0 1px ${color.SurfaceVariant.ContainerLine}`,
  maxWidth: 'calc(100vw - 32px)',
  '@media': {
    '(prefers-contrast: more)': {
      borderColor: color.Surface.OnContainer,
      boxShadow: 'none',
    },
  },
});

export const FloatingPillOpen = style({
  appearance: 'none',
  border: 'none',
  background: 'transparent',
  borderRadius: config.radii.Pill,
  display: 'inline-flex',
  alignItems: 'center',
  gap: config.space.S200,
  padding: 0,
  cursor: 'pointer',
  textAlign: 'left',
  color: 'var(--synara-content-primary)',
  selectors: {
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
  },
});

export const FloatingPillGlyph = style({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  width: toRem(28),
  height: toRem(28),
  borderRadius: '50%',
  backgroundColor: color.Primary.Container,
  color: color.Primary.OnContainer,
  flexShrink: 0,
});

export const FloatingPillEnd = style({
  appearance: 'none',
  border: `${config.borderWidth.B300} solid ${color.Critical.ContainerLine}`,
  borderRadius: config.radii.Pill,
  minHeight: toRem(32),
  padding: `${config.space.S100} ${config.space.S300}`,
  backgroundColor: color.Critical.Container,
  color: color.Critical.OnContainer,
  fontSize: toRem(12),
  fontWeight: config.fontWeight.W600,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, border-color 140ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      backgroundColor: color.Critical.ContainerHover,
      borderColor: color.Critical.Main,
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
    '(prefers-contrast: more)': {
      borderColor: color.Critical.Main,
    },
  },
});
