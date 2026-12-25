import { keyframes, style } from '@vanilla-extract/css';
import { color, config, toRem } from 'folds';
import { continuousMotion } from '../../utils/motion';

const auraBreath = keyframes({
  '0%, 100%': { transform: 'scale(0.95)', opacity: 0.55 },
  '50%': { transform: 'scale(1.07)', opacity: 0.92 },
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
  zIndex: 900,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  padding: config.space.S400,
  background: 'rgba(6, 10, 18, 0.56)',
  backdropFilter: 'blur(10px)',
  '@media': {
    '(prefers-contrast: more)': {
      backdropFilter: 'none',
      background: 'rgba(0, 0, 0, 0.78)',
    },
  },
});

export const DialogSurface = style({
  width: 'min(480px, 100%)',
  maxHeight: 'min(640px, calc(100vh - 48px))',
  display: 'flex',
  flexDirection: 'column',
  overflow: 'hidden',
  borderRadius: toRem(24),
  background: 'color-mix(in srgb, var(--bg-surface-variant) 94%, transparent)',
  backdropFilter: 'blur(24px)',
  border: '1px solid color-mix(in srgb, #22d3ee 32%, var(--bg-surface-border))',
  boxShadow:
    '0 24px 64px -16px rgba(0, 0, 0, 0.55), 0 0 0 1px color-mix(in srgb, #22d3ee 14%, transparent) inset',
  transition: 'border-color 180ms ease, box-shadow 180ms ease',
  selectors: {
    '&[data-tone="speaking"]': {
      borderColor: 'color-mix(in srgb, #818cf8 46%, var(--bg-surface-border))',
      boxShadow:
        '0 24px 64px -16px rgba(99, 102, 241, 0.42), 0 0 0 1px color-mix(in srgb, #a855f7 18%, transparent) inset',
    },
    '&[data-tone="error"]': {
      borderColor: 'color-mix(in srgb, #ef4444 50%, var(--bg-surface-border))',
      boxShadow: '0 24px 56px -16px rgba(239, 68, 68, 0.34)',
    },
    '&[data-tone="muted"]': {
      borderColor: 'color-mix(in srgb, var(--bg-surface-border) 95%, transparent)',
    },
  },
});

export const Header = style({
  flexShrink: 0,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: config.space.S300,
  padding: `${toRem(16)} ${toRem(20)} ${toRem(12)}`,
  borderBottom: `1px solid color-mix(in srgb, ${color.SurfaceVariant.ContainerLine} 70%, transparent)`,
});

export const HeaderMeta = style({
  display: 'flex',
  flexDirection: 'column',
  gap: toRem(4),
  minWidth: 0,
});

export const TitleRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: toRem(8),
  flexWrap: 'wrap',
});

export const Title = style({
  fontSize: toRem(15),
  fontWeight: 650,
  color: 'var(--tc-surface-high)',
  letterSpacing: '-0.01em',
});

export const BadgeRow = style({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: toRem(6),
});

export const MetaPill = style({
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(4),
  padding: `${toRem(2.5)} ${toRem(8)}`,
  borderRadius: toRem(999),
  fontSize: toRem(11),
  fontWeight: 600,
  letterSpacing: '0.01em',
  background: 'color-mix(in srgb, #22d3ee 14%, transparent)',
  color: '#22d3ee',
  border: '1px solid color-mix(in srgb, #22d3ee 32%, transparent)',
  selectors: {
    '&[data-kind="subtle"]': {
      background: color.Surface.Container,
      color: 'var(--tc-surface-normal)',
      borderColor: color.SurfaceVariant.ContainerLine,
    },
    '&[data-kind="tools"]': {
      background: 'color-mix(in srgb, #818cf8 16%, transparent)',
      color: '#a5b4fc',
      borderColor: 'color-mix(in srgb, #818cf8 36%, transparent)',
    },
  },
});

export const HeaderButton = style({
  appearance: 'none',
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: color.Surface.Container,
  color: 'var(--tc-surface-normal)',
  borderRadius: toRem(999),
  padding: `${toRem(5)} ${toRem(12)}`,
  fontSize: toRem(12),
  fontWeight: 600,
  cursor: 'pointer',
  flexShrink: 0,
  transition: 'background-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover': {
      background: color.Surface.ContainerHover,
      color: 'var(--tc-surface-high)',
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
  justifyContent: 'center',
  gap: toRem(18),
  padding: `${toRem(24)} ${toRem(22)}`,
});

export const OrbStage = style({
  position: 'relative',
  width: toRem(148),
  height: toRem(148),
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
});

export const OrbAurora = style(
  continuousMotion(
    {
      position: 'absolute',
      inset: toRem(-10),
      borderRadius: '50%',
      background:
        'radial-gradient(circle, rgba(34, 211, 238, 0.34) 0%, rgba(99, 102, 241, 0.14) 52%, transparent 74%)',
      filter: 'blur(12px)',
      animation: `${auraBreath} 3.2s ease-in-out infinite`,
      transition: 'transform 90ms linear, background 220ms ease',
      selectors: {
        '[data-tone="speaking"] &': {
          background:
            'radial-gradient(circle, rgba(129, 140, 248, 0.42) 0%, rgba(168, 85, 247, 0.22) 52%, transparent 74%)',
        },
        '[data-tone="error"] &': {
          background: 'radial-gradient(circle, rgba(239, 68, 68, 0.34) 0%, transparent 72%)',
          animation: 'none',
        },
        '[data-tone="muted"] &': {
          background: 'radial-gradient(circle, rgba(148, 163, 184, 0.18) 0%, transparent 70%)',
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
      background:
        'conic-gradient(from 0deg, rgba(34, 211, 238, 0.78), rgba(99, 102, 241, 0.28), rgba(34, 211, 238, 0.14), rgba(34, 211, 238, 0.78))',
      WebkitMask: 'linear-gradient(#fff 0 0) content-box, linear-gradient(#fff 0 0)',
      WebkitMaskComposite: 'xor',
      maskComposite: 'exclude',
      animation: `${orbitSpin} 7s linear infinite`,
      selectors: {
        '[data-tone="speaking"] &': {
          background:
            'conic-gradient(from 0deg, rgba(129, 140, 248, 0.9), rgba(192, 132, 252, 0.55), rgba(34, 211, 238, 0.3), rgba(129, 140, 248, 0.9))',
          animationDuration: '4s',
        },
        '[data-tone="error"] &': {
          background: 'rgba(239, 68, 68, 0.65)',
          animation: 'none',
        },
        '[data-tone="muted"] &': {
          background: 'rgba(148, 163, 184, 0.35)',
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
  width: toRem(120),
  height: toRem(120),
  borderRadius: '50%',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  background:
    'radial-gradient(circle at 32% 28%, rgba(34, 211, 238, 0.24), rgba(15, 23, 42, 0.55) 75%)',
  border: '1px solid rgba(255, 255, 255, 0.12)',
  boxShadow: 'inset 0 1px 14px rgba(255, 255, 255, 0.14)',
  selectors: {
    '[data-tone="speaking"] &': {
      background:
        'radial-gradient(circle at 32% 28%, rgba(129, 140, 248, 0.32), rgba(30, 27, 75, 0.6) 75%)',
    },
    '[data-tone="error"] &': {
      background:
        'radial-gradient(circle at 32% 28%, rgba(239, 68, 68, 0.24), rgba(24, 10, 12, 0.6))',
    },
  },
});

export const EqBars = style({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(5),
  height: toRem(46),
});

export const EqBar = style({
  width: toRem(4.5),
  height: toRem(40),
  borderRadius: toRem(999),
  background: 'linear-gradient(180deg, #67e8f9 0%, #22d3ee 100%)',
  transformOrigin: 'center',
  transition: 'transform 75ms linear',
  selectors: {
    '[data-tone="speaking"] &': {
      background: 'linear-gradient(180deg, #c4b5fd 0%, #818cf8 100%)',
    },
    '[data-tone="error"] &': {
      background: '#f87171',
    },
    '[data-tone="muted"] &': {
      background: 'var(--tc-surface-low)',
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
});

export const StatusHeadline = style({
  fontSize: toRem(20),
  fontWeight: 650,
  letterSpacing: '-0.02em',
  color: 'var(--tc-surface-high)',
});

export const StatusSubtle = style({
  fontSize: toRem(12.5),
  color: 'var(--tc-surface-normal)',
  maxWidth: '100%',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
});

export const TranscriptCard = style({
  width: '100%',
  maxHeight: toRem(148),
  overflowY: 'auto',
  padding: `${toRem(12)} ${toRem(14)}`,
  borderRadius: toRem(16),
  background: color.Surface.Container,
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  fontSize: toRem(13.5),
  lineHeight: 1.5,
  color: 'var(--tc-surface-high)',
  boxSizing: 'border-box',
});

export const ErrorCard = style({
  width: '100%',
  padding: `${toRem(10)} ${toRem(14)}`,
  borderRadius: toRem(14),
  background: 'color-mix(in srgb, #ef4444 12%, transparent)',
  border: '1px solid color-mix(in srgb, #ef4444 38%, transparent)',
  color: '#fca5a5',
  fontSize: toRem(13),
  lineHeight: 1.45,
  boxSizing: 'border-box',
});

export const FooterDock = style({
  flexShrink: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: toRem(10),
  padding: `${toRem(14)} ${toRem(20)} ${toRem(18)}`,
  borderTop: `1px solid color-mix(in srgb, ${color.SurfaceVariant.ContainerLine} 70%, transparent)`,
  background: 'color-mix(in srgb, var(--bg-surface) 64%, transparent)',
});

export const ModeSegmented = style({
  display: 'grid',
  gridTemplateColumns: '1fr 1fr',
  gap: toRem(3),
  padding: toRem(3),
  borderRadius: toRem(999),
  background: color.Surface.Container,
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
});

export const ModeSegmentBtn = style({
  appearance: 'none',
  border: 'none',
  borderRadius: toRem(999),
  padding: `${toRem(7)} ${toRem(12)}`,
  background: 'transparent',
  color: 'var(--tc-surface-normal)',
  fontSize: toRem(12.5),
  fontWeight: 600,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, color 140ms ease',
  selectors: {
    '&[aria-pressed="true"]': {
      background: 'color-mix(in srgb, #22d3ee 20%, transparent)',
      color: 'var(--tc-surface-high)',
    },
  },
});

export const PrimaryActionRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: toRem(10),
});

export const PrimaryButton = style({
  appearance: 'none',
  flex: '1 1 auto',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(8),
  minHeight: toRem(46),
  padding: `${toRem(10)} ${toRem(18)}`,
  borderRadius: toRem(999),
  border: '1px solid color-mix(in srgb, #22d3ee 50%, transparent)',
  background: 'color-mix(in srgb, #22d3ee 16%, transparent)',
  color: '#22d3ee',
  fontSize: toRem(14),
  fontWeight: 650,
  cursor: 'pointer',
  transition:
    'background-color 140ms ease, color 140ms ease, border-color 140ms ease, transform 90ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      background: 'color-mix(in srgb, #22d3ee 24%, transparent)',
    },
    '&:disabled': {
      opacity: 0.55,
      cursor: 'default',
    },
    '&[data-active="true"]': {
      background: '#22d3ee',
      borderColor: '#22d3ee',
      color: '#06131a',
    },
    '&[data-variant="muted"]': {
      borderColor: color.SurfaceVariant.ContainerLine,
      background: color.Surface.Container,
      color: 'var(--tc-surface-high)',
    },
    '&[data-variant="muted"][data-active="true"]': {
      borderColor: 'color-mix(in srgb, #f59e0b 55%, transparent)',
      background: 'color-mix(in srgb, #f59e0b 18%, transparent)',
      color: '#fbbf24',
    },
    '&[data-variant="solid"]': {
      background: '#22d3ee',
      borderColor: '#22d3ee',
      color: '#06131a',
    },
  },
});

export const EndCallButton = style({
  appearance: 'none',
  flexShrink: 0,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(6),
  minHeight: toRem(46),
  padding: `0 ${toRem(18)}`,
  borderRadius: toRem(999),
  border: '1px solid color-mix(in srgb, #ef4444 65%, transparent)',
  background: '#ef4444',
  color: '#ffffff',
  fontSize: toRem(13.5),
  fontWeight: 650,
  cursor: 'pointer',
  transition: 'filter 140ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      filter: 'brightness(1.08)',
    },
    '&:disabled': {
      opacity: 0.55,
      cursor: 'default',
    },
  },
});

export const FloatingPill = style({
  position: 'fixed',
  right: toRem(20),
  bottom: toRem(20),
  zIndex: 850,
  display: 'flex',
  alignItems: 'center',
  gap: toRem(10),
  padding: `${toRem(8)} ${toRem(12)} ${toRem(8)} ${toRem(10)}`,
  borderRadius: toRem(999),
  background: 'color-mix(in srgb, var(--bg-surface-variant) 92%, transparent)',
  backdropFilter: 'blur(18px)',
  border: '1px solid color-mix(in srgb, #22d3ee 48%, var(--bg-surface-border))',
  boxShadow: '0 14px 36px -10px rgba(0, 0, 0, 0.5), 0 0 0 1px rgba(34, 211, 238, 0.14) inset',
  maxWidth: 'calc(100vw - 32px)',
});

export const FloatingPillOpen = style({
  appearance: 'none',
  border: 'none',
  background: 'transparent',
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(10),
  padding: 0,
  cursor: 'pointer',
  textAlign: 'left',
  color: 'var(--tc-surface-high)',
});

export const FloatingPillEnd = style({
  appearance: 'none',
  border: 'none',
  borderRadius: toRem(999),
  padding: `${toRem(6)} ${toRem(12)}`,
  background: '#ef4444',
  color: '#ffffff',
  fontSize: toRem(12),
  fontWeight: 650,
  cursor: 'pointer',
});
