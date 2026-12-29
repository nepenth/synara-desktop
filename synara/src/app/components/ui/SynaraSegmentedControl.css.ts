import { style } from '@vanilla-extract/css';
import { color, config, DefaultReset, toRem } from '../../theme';
import { recessedWell } from '../../styles/Depth.css';

export const Track = style([
  recessedWell,
  {
    display: 'inline-grid',
    gridAutoFlow: 'column',
    alignItems: 'center',
    gap: toRem(4),
    padding: toRem(4),
    borderRadius: toRem(12),
    backgroundColor: 'var(--synara-control-track-bg, var(--synara-well-background))',
    border: `${config.borderWidth.B300} solid var(--synara-control-outline, var(--synara-well-border))`,
    width: 'fit-content',
    maxWidth: '100%',
    position: 'relative',
    selectors: {
      '&[data-disabled=true]': {
        borderColor: 'var(--synara-control-outline-disabled, var(--synara-well-border))',
        boxShadow: 'none',
      },
    },
  },
]);

export const TrackBalanced = style({
  gridAutoColumns: 'minmax(0, 1fr)',
});

/**
 * The selected look. It slides to the pressed segment (`slidingSelection`);
 * until it has been measured the segment draws the same look itself.
 */
export const Thumb = style({
  display: 'none',
  borderRadius: toRem(8),
  border: `${config.borderWidth.B300} solid color-mix(in srgb, ${color.Primary.Main} 52%, var(--synara-control-outline, var(--synara-card-border)))`,
  backgroundColor: `color-mix(in srgb, ${color.Primary.Main} 18%, var(--synara-card-elevated, var(--synara-card-background)))`,
  boxShadow: 'var(--synara-control-button-shadow, var(--synara-control-shadow))',
  selectors: {
    [`${Track}[data-sliding=true] > &`]: { display: 'block' },
  },
  '@media': {
    '(prefers-contrast: more)': {
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
      outline: `1px solid var(--synara-depth-contrast-strong-edge)`,
    },
  },
});

export const Segment = style([
  DefaultReset,
  {
    display: 'inline-grid',
    placeItems: 'center',
    height: toRem(32),
    padding: `0 ${toRem(12)}`,
    borderRadius: toRem(8),
    border: `${config.borderWidth.B300} solid transparent`,
    backgroundColor: 'transparent',
    color: 'var(--synara-content-secondary)',
    fontSize: toRem(13),
    fontWeight: config.fontWeight.W500,
    lineHeight: 1,
    cursor: 'pointer',
    whiteSpace: 'nowrap',
    position: 'relative',
    transition:
      'background-color 110ms ease-out, color 110ms ease-out, border-color 110ms ease-out',
    selectors: {
      '&:hover:not(:disabled):not([aria-pressed=true])': {
        color: 'var(--synara-content-heading)',
        backgroundColor: 'color-mix(in srgb, currentColor 8%, transparent)',
      },
      '&[aria-pressed=true]': {
        backgroundColor: `color-mix(in srgb, ${color.Primary.Main} 18%, var(--synara-card-elevated, var(--synara-card-background)))`,
        color: 'var(--synara-content-heading)',
        fontWeight: config.fontWeight.W600,
        borderColor: `color-mix(in srgb, ${color.Primary.Main} 52%, var(--synara-control-outline, var(--synara-card-border)))`,
        boxShadow: 'var(--synara-control-button-shadow, var(--synara-control-shadow))',
      },
      // The thumb draws the fill and the edge once it is in place.
      [`${Track}[data-sliding=true] > &[aria-pressed=true]`]: {
        backgroundColor: 'transparent',
        borderColor: 'transparent',
        boxShadow: 'none',
      },
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: toRem(-2),
      },
      '&:disabled': {
        opacity: 0.42,
        cursor: 'not-allowed',
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
      '(prefers-contrast: more)': {
        selectors: {
          '&[aria-pressed=true]': {
            borderColor: 'var(--synara-depth-contrast-strong-edge)',
            outline: `1px solid var(--synara-depth-contrast-strong-edge)`,
          },
          [`${Track}[data-sliding=true] > &[aria-pressed=true]`]: {
            borderColor: 'transparent',
            outline: 'none',
          },
        },
      },
    },
  },
]);

/** Visible centered label (+ optional active check), stacked in cell 1/1. */
export const SegmentContent = style({
  gridArea: '1 / 1',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(4),
});

/**
 * Hidden bold+check sizer stacked in the same grid cell so every segment
 * reserves its exact active width and switching never shifts the control.
 */
export const SegmentSizer = style({
  gridArea: '1 / 1',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: toRem(4),
  fontWeight: config.fontWeight.W600,
  visibility: 'hidden',
  height: 0,
  overflow: 'hidden',
  pointerEvents: 'none',
  userSelect: 'none',
});
