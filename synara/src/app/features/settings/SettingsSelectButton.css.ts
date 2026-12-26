import { style } from '@vanilla-extract/css';
import { color, config, toRem } from 'folds';

/**
 * ADR 0006 Value Pop-Up Picker trigger:
 * - Distinct input-well fill (pure white in Light, recessed obsidian in Dark)
 * - >= 3:1 interactive outline at rest + tactile hover/open/focus states
 * - Comfortable 160px minimum width on the 4px/8px grid with up/down indicator
 * - Unmistakable muted disabled recession
 */
export const SelectTrigger = style({
  minHeight: toRem(36),
  minWidth: toRem(160),
  justifyContent: 'space-between',
  gap: toRem(12),
  paddingLeft: toRem(12),
  paddingRight: toRem(12),
  borderRadius: toRem(8),
  backgroundColor: 'var(--synara-control-field-bg)',
  borderColor: 'var(--synara-control-outline)',
  color: 'var(--synara-content-heading)',
  boxShadow: 'inset 0 1px 2px var(--synara-depth-well-inset)',
  transition:
    'background-color 120ms ease-out, border-color 120ms ease-out, box-shadow 120ms ease-out',
  selectors: {
    '&:not(:disabled):hover': {
      borderColor: 'var(--synara-control-outline-hover)',
      backgroundColor: 'var(--synara-control-tonal-bg)',
    },
    '&:not(:disabled)[aria-expanded="true"]': {
      borderColor: color.Primary.Main,
      boxShadow: `inset 0 0 0 1px ${color.Primary.Main}, 0 0 0 3px color-mix(in srgb, ${color.Primary.Main} 18%, transparent)`,
    },
    '&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: toRem(2),
    },
    '&:disabled': {
      backgroundColor: 'var(--synara-control-tonal-disabled-bg)',
      borderColor: 'var(--synara-control-outline-disabled)',
      color: 'var(--synara-content-secondary)',
      opacity: 0.48,
      boxShadow: 'none',
      cursor: 'not-allowed',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

export const SelectChevron = style({
  opacity: 0.78,
  flexShrink: 0,
  transition: 'color 120ms ease-out, opacity 120ms ease-out',
  selectors: {
    [`${SelectTrigger}:not(:disabled):hover &`]: {
      opacity: 1,
    },
    [`${SelectTrigger}[aria-expanded="true"] &`]: {
      color: color.Primary.Main,
      opacity: 1,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});
