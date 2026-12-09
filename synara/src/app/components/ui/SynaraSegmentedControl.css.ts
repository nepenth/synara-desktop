import { style } from '@vanilla-extract/css';
import { color, config, DefaultReset, toRem } from 'folds';
import { recessedWell } from '../../styles/Depth.css';

export const Track = style([
  recessedWell,
  {
    display: 'inline-flex',
    alignItems: 'center',
    flexWrap: 'wrap',
    gap: toRem(2),
    padding: toRem(3),
    borderRadius: toRem(9),
    width: 'fit-content',
    maxWidth: '100%',
    position: 'relative',
  },
]);

/**
 * The selected look. It slides to the pressed segment (`slidingSelection`);
 * until it has been measured the segment draws the same look itself.
 */
export const Thumb = style({
  display: 'none',
  borderRadius: toRem(6),
  border: `${config.borderWidth.B300} solid var(--synara-card-border)`,
  backgroundColor: 'var(--synara-card-elevated, var(--synara-card-background))',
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
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    gap: toRem(5),
    height: toRem(26),
    padding: `0 ${toRem(10)}`,
    borderRadius: toRem(6),
    border: `${config.borderWidth.B300} solid transparent`,
    backgroundColor: 'transparent',
    color: 'var(--synara-content-secondary)',
    fontSize: toRem(12.5),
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
        backgroundColor: 'color-mix(in srgb, currentColor 5%, transparent)',
      },
      '&[aria-pressed=true]': {
        backgroundColor: 'var(--synara-card-elevated, var(--synara-card-background))',
        color: 'var(--synara-content-heading)',
        borderColor: 'var(--synara-card-border)',
      },
      // The thumb draws the fill and the edge once it is in place.
      [`${Track}[data-sliding=true] > &[aria-pressed=true]`]: {
        backgroundColor: 'transparent',
        borderColor: 'transparent',
      },
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: toRem(-2),
      },
      '&:disabled': {
        opacity: 0.48,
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
