import { style } from '@vanilla-extract/css';
import { toRem } from '../theme';

const FILM_GRAIN_SVG = `url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='120' height='120'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.85' numOctaves='2' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='120' height='120' filter='url(%23n)'/%3E%3C/svg%3E")`;

/**
 * Continuous full-width top horizon wash spanning seamlessly across sidebar,
 * column divider, and right-hand conversation / approvals surfaces.
 * Opt-in only (`data-synara-atmosphere="on"`), static (zero animation/repaint
 * cost in Linux WebKitGTK safe mode), and dissolved smoothly into solid chrome.
 */
export const HorizonWash = style({
  display: 'none',
  position: 'absolute',
  inset: '0 0 auto 0',
  height: toRem(180),
  pointerEvents: 'none',
  zIndex: 5,
  backgroundImage: 'var(--synara-wash-top)',
  WebkitMaskImage:
    'linear-gradient(180deg, rgba(0, 0, 0, 0.95) 0%, rgba(0, 0, 0, 0.5) 48%, transparent 100%)',
  maskImage:
    'linear-gradient(180deg, rgba(0, 0, 0, 0.95) 0%, rgba(0, 0, 0, 0.5) 48%, transparent 100%)',
  selectors: {
    'html[data-synara-atmosphere="on"] &': {
      display: 'block',
    },
    'html[data-synara-atmosphere="on"] &::after': {
      content: '""',
      position: 'absolute',
      inset: 0,
      pointerEvents: 'none',
    },
    'html[data-synara-atmosphere="on"][data-synara-texture="film-grain"] &::after': {
      opacity: 0.04,
      backgroundImage: FILM_GRAIN_SVG,
    },
    'html[data-synara-atmosphere="on"][data-synara-texture="micro-grid"] &::after': {
      opacity: 0.055,
      backgroundImage: 'radial-gradient(currentColor 0.85px, transparent 0.85px)',
      backgroundSize: '9px 9px',
    },
    'html[data-synara-atmosphere="on"][data-synara-texture="fluted-ribs"] &::after': {
      opacity: 0.045,
      backgroundImage: 'repeating-linear-gradient(90deg, currentColor 0 1px, transparent 1px 12px)',
    },
    'html[data-synara-atmosphere="on"][data-synara-texture="flow-lines"] &::after': {
      opacity: 0.045,
      backgroundImage: 'repeating-linear-gradient(0deg, currentColor 0 1px, transparent 1px 11px)',
    },
    'html[data-synara-atmosphere="on"][data-synara-texture="wave-lines"] &::after': {
      opacity: 0.05,
      backgroundImage:
        'repeating-linear-gradient(-12deg, currentColor 0 1px, transparent 1px 12px)',
    },
    'html[data-synara-atmosphere="on"][data-synara-texture="ring-halftone"] &::after': {
      opacity: 0.05,
      backgroundImage:
        'radial-gradient(circle, transparent 1.2px, currentColor 1.2px, currentColor 1.8px, transparent 1.8px)',
      backgroundSize: '12px 12px',
    },
  },
  '@media': {
    '(prefers-contrast: more)': {
      display: 'none !important',
    },
    '(prefers-reduced-transparency: reduce)': {
      display: 'none !important',
    },
  },
});
