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
  padding: `${config.space.S100} ${config.space.S300} 0`,
  pointerEvents: 'none',
  zIndex: 2,
});

export const HudSurface = style({
  pointerEvents: 'auto',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: `${toRem(8)} ${config.space.S300}`,
  padding: `${toRem(10)} ${toRem(14)}`,
  borderRadius: toRem(16),
  background: 'color-mix(in srgb, var(--bg-surface-variant) 88%, transparent)',
  backdropFilter: 'blur(20px)',
  border: '1px solid color-mix(in srgb, #22d3ee 36%, var(--bg-surface-border))',
  boxShadow:
    '0 10px 30px -12px rgba(0, 0, 0, 0.42), 0 0 0 1px color-mix(in srgb, #22d3ee 14%, transparent) inset',
  transition: 'border-color 180ms ease, box-shadow 180ms ease',
  selectors: {
    '&[data-tone="speaking"]': {
      borderColor: 'color-mix(in srgb, #818cf8 48%, var(--bg-surface-border))',
      boxShadow:
        '0 8px 28px -10px rgba(99, 102, 241, 0.32), 0 0 0 1px color-mix(in srgb, #818cf8 18%, transparent) inset',
    },
    '&[data-tone="summary"]': {
      borderColor: 'color-mix(in srgb, #2dd4bf 46%, var(--bg-surface-border))',
      boxShadow:
        '0 8px 28px -10px rgba(45, 212, 191, 0.28), 0 0 0 1px color-mix(in srgb, #2dd4bf 18%, transparent) inset',
    },
    '&[data-tone="elsewhere"]': {
      borderColor: 'color-mix(in srgb, #f59e0b 46%, var(--bg-surface-border))',
      boxShadow: '0 6px 20px -10px rgba(245, 158, 11, 0.24)',
    },
    '&[data-tone="error"]': {
      borderColor: 'color-mix(in srgb, #ef4444 52%, var(--bg-surface-border))',
      boxShadow: '0 6px 20px -10px rgba(239, 68, 68, 0.28)',
    },
    '&[data-tone="muted"]': {
      borderColor: 'color-mix(in srgb, var(--bg-surface-border) 95%, transparent)',
      boxShadow: '0 6px 20px -10px rgba(0, 0, 0, 0.28)',
    },
  },
  '@media': {
    '(prefers-contrast: more)': {
      backdropFilter: 'none',
      background: color.SurfaceVariant.Container,
    },
  },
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
      background:
        'radial-gradient(circle at 30% 30%, rgba(34, 211, 238, 0.24), rgba(99, 102, 241, 0.14) 70%, transparent)',
      border: '1px solid color-mix(in srgb, #22d3ee 45%, transparent)',
      animation: `${shimmerRing} 2.6s ease-in-out infinite`,
      selectors: {
        '[data-tone="speaking"] &': {
          background:
            'radial-gradient(circle at 30% 30%, rgba(129, 140, 248, 0.3), rgba(168, 85, 247, 0.18) 70%, transparent)',
          borderColor: 'color-mix(in srgb, #818cf8 55%, transparent)',
        },
        '[data-tone="summary"] &': {
          background:
            'radial-gradient(circle at 30% 30%, rgba(45, 212, 191, 0.28), rgba(34, 211, 238, 0.14) 70%, transparent)',
          borderColor: 'color-mix(in srgb, #2dd4bf 55%, transparent)',
        },
        '[data-tone="elsewhere"] &': {
          background: 'rgba(245, 158, 11, 0.16)',
          borderColor: 'color-mix(in srgb, #f59e0b 50%, transparent)',
          animation: 'none',
        },
        '[data-tone="error"] &': {
          background: 'rgba(239, 68, 68, 0.16)',
          borderColor: 'color-mix(in srgb, #ef4444 55%, transparent)',
          animation: 'none',
        },
        '[data-tone="muted"] &': {
          background: color.Surface.Container,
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
  background: '#22d3ee',
  transformOrigin: 'center',
  transition: 'transform 70ms linear',
  selectors: {
    '[data-tone="speaking"] &': {
      background: '#a5b4fc',
    },
    '[data-tone="summary"] &': {
      background: '#2dd4bf',
    },
    '[data-tone="elsewhere"] &': {
      background: '#f59e0b',
    },
    '[data-tone="error"] &': {
      background: '#f87171',
    },
    '[data-tone="muted"] &': {
      background: 'var(--tc-surface-low)',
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
  color: 'var(--tc-surface-high)',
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
  background: 'color-mix(in srgb, #22d3ee 14%, transparent)',
  color: '#22d3ee',
  border: '1px solid color-mix(in srgb, #22d3ee 30%, transparent)',
  whiteSpace: 'nowrap',
  selectors: {
    '&[data-kind="subtle"]': {
      background: color.Surface.Container,
      color: 'var(--tc-surface-normal)',
      borderColor: color.SurfaceVariant.ContainerLine,
    },
  },
});

export const CaptionText = style({
  fontSize: toRem(12),
  lineHeight: 1.38,
  color: 'var(--tc-surface-normal)',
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
  background: color.Surface.Container,
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  flexShrink: 0,
});

export const ModePillButton = style({
  appearance: 'none',
  border: 'none',
  background: 'transparent',
  color: 'var(--tc-surface-normal)',
  fontSize: toRem(11.5),
  fontWeight: 500,
  padding: `${toRem(4)} ${toRem(9)}`,
  borderRadius: toRem(999),
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  transition: 'background-color 120ms ease, color 120ms ease',
  selectors: {
    '&:hover': {
      color: 'var(--tc-surface-high)',
    },
    '&[aria-pressed="true"]': {
      background: 'color-mix(in srgb, #22d3ee 18%, transparent)',
      color: 'var(--tc-surface-high)',
      fontWeight: 600,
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
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: color.Surface.Container,
  color: 'var(--tc-surface-high)',
  fontSize: toRem(12),
  fontWeight: 550,
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  transition: 'background-color 120ms ease, border-color 120ms ease, color 120ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      background: color.Surface.ContainerHover,
    },
    '&:disabled': {
      opacity: 0.55,
      cursor: 'default',
    },
    '&[data-active="true"]': {
      borderColor: 'color-mix(in srgb, #22d3ee 58%, transparent)',
      background: 'color-mix(in srgb, #22d3ee 18%, transparent)',
      color: '#22d3ee',
    },
    '&[data-variant="talk"]': {
      borderColor: 'color-mix(in srgb, #22d3ee 46%, transparent)',
      background: 'color-mix(in srgb, #22d3ee 14%, transparent)',
    },
    '&[data-variant="talk"][data-active="true"]': {
      borderColor: '#22d3ee',
      background: '#22d3ee',
      color: '#08131a',
      fontWeight: 650,
    },
    '&[data-variant="muted"][data-active="true"]': {
      borderColor: 'color-mix(in srgb, #f59e0b 55%, transparent)',
      background: 'color-mix(in srgb, #f59e0b 16%, transparent)',
      color: '#f59e0b',
    },
    '&[data-variant="danger"]': {
      borderColor: 'color-mix(in srgb, #ef4444 45%, transparent)',
      background: 'color-mix(in srgb, #ef4444 16%, transparent)',
      color: '#f87171',
    },
    '&[data-variant="danger"]:hover:not(:disabled)': {
      background: '#ef4444',
      borderColor: '#ef4444',
      color: '#ffffff',
    },
  },
});

export const KeyHint = style({
  fontSize: toRem(10),
  fontWeight: 600,
  padding: `${toRem(1)} ${toRem(5)}`,
  borderRadius: toRem(4),
  background: 'rgba(255, 255, 255, 0.1)',
  border: '1px solid rgba(255, 255, 255, 0.14)',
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
  border: `1px solid ${color.SurfaceVariant.ContainerLine}`,
  background: 'transparent',
  color: 'var(--tc-surface-normal)',
  fontSize: toRem(12),
  fontWeight: 600,
  cursor: 'pointer',
  transition: 'background-color 140ms ease, border-color 140ms ease, color 140ms ease',
  selectors: {
    '&:hover:not(:disabled)': {
      background: color.Surface.ContainerHover,
      color: 'var(--tc-surface-high)',
      borderColor: 'color-mix(in srgb, #22d3ee 42%, var(--bg-surface-border))',
    },
    '&[data-live="here"]': {
      borderColor: 'color-mix(in srgb, #22d3ee 58%, transparent)',
      background: 'color-mix(in srgb, #22d3ee 16%, transparent)',
      color: '#22d3ee',
    },
    '&[data-live="elsewhere"]': {
      borderColor: 'color-mix(in srgb, #f59e0b 48%, transparent)',
      background: 'color-mix(in srgb, #f59e0b 12%, transparent)',
      color: '#f59e0b',
    },
  },
});
