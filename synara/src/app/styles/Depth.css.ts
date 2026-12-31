import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../theme';

/**
 * Synara's Whisper depth system provides quick functional separation between
 * recessed wells (inputs, code, commands), flat reading planes (prose, lists),
 * elevated cards/overlays, and critical agent interrupts — without 3D gloss,
 * chunky bevels, or backdrop-filter blurs (keeping WebKitGTK fast).
 */
export const quietEdgeLight = 'var(--synara-depth-edge-top)';
const quietEdgeLightStrong = 'var(--synara-depth-edge-top-strong)';
const quietShadowNear = 'var(--synara-depth-shadow-near)';
const quietShadowFar = 'var(--synara-depth-shadow-far)';
const quietWellInset = 'var(--synara-depth-well-inset)';
const quietRestEdge = 'var(--synara-depth-rest-edge)';
const quietAvatarShadow = 'var(--synara-depth-avatar-shadow)';

/** Kept as a whisper-subtle tonal fold for floating menus/popouts only. */
export const quietSurfaceFold = `linear-gradient(180deg, var(--synara-depth-surface-highlight), var(--synara-depth-surface-shade))`;

/** Subtle inner edge for recessed surfaces (wells, search bars, command blocks). */
export const restingInnerEdge = `inset 0 1px 0 ${quietRestEdge}`;

/** Z-1: Recessed input/code/command well shadow. */
export const wellShadow = `inset 0 ${toRem(1)} ${toRem(2)} ${quietWellInset}`;

/** Z1: Quiet card/control contact shadow (no heavy double bevel). */
export const raisedShadow = `0 ${toRem(1)} ${toRem(2)} color-mix(in srgb, ${quietShadowNear} 65%, transparent)`;

/** Z2: Floating popout/menu/action-rail shadow. */
export const floatingShadow = `inset 0 1px 0 ${quietEdgeLightStrong}, 0 ${toRem(4)} ${toRem(
  14
)} ${quietShadowNear}, 0 ${toRem(1)} ${toRem(3)} ${quietShadowFar}`;

/** Z3: Pending critical approval interrupt shadow. */
export const criticalShadow = `inset 0 1px 0 ${quietEdgeLight}, 0 ${toRem(4)} ${toRem(
  14
)} ${quietShadowNear}, 0 ${toRem(1)} ${toRem(3)} ${quietShadowFar}`;

/** Z-1: Recessed container for inputs, search bars, code panels, and command blocks. */
export const recessedWell = style({
  backgroundColor: 'var(--synara-well-background)',
  border: `${config.borderWidth.B300} solid var(--synara-well-border)`,
  boxShadow: wellShadow,
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

/**
 * ADR 0006 interactive Input Well plane (additive helper for inputs, search
 * fields, and textareas outside Settings): pure white in Light mode, deeply
 * recessed in Dark mode, >=3:1 resting interactive outline, crisp 2px Primary
 * focus border, and unambiguous muted disabled recession.
 */
export const interactiveInputWell = style({
  backgroundColor: 'var(--synara-control-field-bg, var(--synara-well-background))',
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, var(--synara-well-border))`,
  borderRadius: 'var(--synara-radius-md, 8px)',
  boxShadow: wellShadow,
  transition:
    'border-color 120ms ease-out, box-shadow 120ms ease-out, background-color 120ms ease-out',
  selectors: {
    '&:hover:not(:disabled):not([aria-disabled=true])': {
      borderColor: 'var(--synara-control-outline-hover, var(--synara-control-outline))',
    },
    '&:focus-within, &:focus-visible': {
      borderColor: color.Primary.Main,
      boxShadow: `inset 0 0 0 1px ${color.Primary.Main}, 0 0 0 3px color-mix(in srgb, ${color.Primary.Main} 18%, transparent)`,
      outline: 'none',
    },
    '&:disabled, &[aria-disabled=true], &:has(> input:disabled), &:has(> textarea:disabled)': {
      backgroundColor: 'var(--synara-control-field-disabled-bg)',
      borderColor: 'var(--synara-control-outline-disabled)',
      boxShadow: 'none',
      opacity: 0.62,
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

/** Z1: Restrained elevated card surface for agent questions, settings groups, notes. */
export const elevatedCard = style({
  backgroundColor: 'var(--synara-card-background)',
  border: `${config.borderWidth.B300} solid var(--synara-card-border)`,
  boxShadow: raisedShadow,
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

/** Z3: The highest resting plane — a pending agent decision waiting on the user. */
export const criticalSurface = style({
  boxShadow: criticalShadow,
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

/** Z2: Floating overlays (menus, popouts, hover action rail, What's New card). */
export const floatingSurface = style({
  backgroundColor: 'var(--synara-card-elevated, var(--synara-card-background))',
  backgroundImage: 'none',
  border: `${config.borderWidth.B300} solid var(--synara-card-border)`,
  boxShadow: floatingShadow,
  '@media': {
    '(prefers-contrast: more)': {
      backgroundImage: 'none',
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

export const avatarSurface = style({
  boxShadow: `inset 0 0 0 ${config.borderWidth.B300} var(--synara-depth-avatar-boundary), 0 ${toRem(
    1
  )} ${toRem(2)} ${quietAvatarShadow}`,
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: `inset 0 0 0 ${config.borderWidth.B300} var(--synara-depth-contrast-edge)`,
    },
  },
});

export const avatarMedia = style({
  outline: `${config.borderWidth.B300} solid var(--synara-depth-avatar-boundary)`,
  outlineOffset: `calc(-1 * ${config.borderWidth.B300})`,
  '@media': {
    '(prefers-contrast: more)': {
      outlineColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

/** Whisper tactile press: clean opacity/color response with no bouncy 3D drop. */
export const tactileSurface = style({
  transition:
    'background-color 110ms ease-out, border-color 110ms ease-out, opacity 110ms ease-out',
  selectors: {
    '&:active': {
      opacity: 0.9,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

/**
 * Whisper interactive surface for compact icon controls, menu items, and
 * header actions: flat at rest, crisp surface tint on hover, subtle hairline
 * ring when selected/pressed — zero 3D shadow pop.
 */
export const quietInteractiveSurface = style({
  transition: 'background-color 110ms ease-out, color 110ms ease-out, border-color 110ms ease-out',
  selectors: {
    '&:not(:disabled):not([aria-disabled=true]):hover, &:not(:disabled):not([aria-disabled=true]):focus-visible':
      {
        backgroundColor: 'color-mix(in srgb, currentColor 7%, transparent)',
      },
    '&:not(:disabled):not([aria-disabled=true])[aria-pressed=true], &:not(:disabled):not([aria-disabled=true])[aria-selected=true], &:not(:disabled):not([aria-disabled=true])[data-selected=true], &:not(:disabled):not([aria-disabled=true])[aria-current=page]':
      {
        backgroundColor: 'color-mix(in srgb, currentColor 11%, transparent)',
        boxShadow: `inset 0 0 0 ${config.borderWidth.B300} color-mix(in srgb, currentColor 18%, transparent)`,
      },
    '&:not(:disabled):not([aria-disabled=true]):active': {
      backgroundColor: 'color-mix(in srgb, currentColor 13%, transparent)',
    },
    '&:disabled, &[aria-disabled=true]': {
      boxShadow: 'none',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      selectors: {
        '&:not(:disabled):not([aria-disabled=true]):hover, &:not(:disabled):not([aria-disabled=true]):focus-visible, &:not(:disabled):not([aria-disabled=true])[aria-pressed=true], &:not(:disabled):not([aria-disabled=true])[aria-selected=true], &:not(:disabled):not([aria-disabled=true])[data-selected=true], &:not(:disabled):not([aria-disabled=true])[aria-current=page], &:not(:disabled):not([aria-disabled=true]):active':
          {
            boxShadow: 'none',
            outline: `${config.borderWidth.B600} solid var(--synara-depth-contrast-strong-edge)`,
            outlineOffset: `calc(-1 * ${config.borderWidth.B600})`,
          },
        '&:disabled, &[aria-disabled=true]': {
          boxShadow: 'none',
          outline: 'none',
        },
      },
    },
  },
});

const quietActionHoverShadow = 'none';
const quietActionPressedShadow = `inset 0 0 0 ${config.borderWidth.B300} color-mix(in srgb, currentColor 22%, transparent)`;

/**
 * Composer & toolbar quiet action recipe: transparent at rest, crisp flat
 * `currentColor` tint on hover, stronger tint + hairline inset ring while
 * `aria-pressed`/`aria-expanded`, and a primary-colored focus ring.
 */
export const quietActionButton = style({
  transition: 'background-color 110ms ease-out, color 110ms ease-out, box-shadow 110ms ease-out',
  selectors: {
    '&&': {
      backgroundColor: 'transparent',
      boxShadow: 'none',
    },
    '&&:not(:disabled):not([aria-disabled=true]):hover': {
      backgroundColor: 'color-mix(in srgb, currentColor 7%, transparent)',
      boxShadow: quietActionHoverShadow,
    },
    '&&:not(:disabled):not([aria-disabled=true])[aria-pressed=true], &&:not(:disabled):not([aria-disabled=true])[aria-expanded=true]':
      {
        backgroundColor: 'color-mix(in srgb, currentColor 12%, transparent)',
        boxShadow: quietActionPressedShadow,
      },
    '&&:not(:disabled):not([aria-disabled=true]):active': {
      backgroundColor: 'color-mix(in srgb, currentColor 14%, transparent)',
    },
    '&&:focus-visible': {
      outline: `2px solid ${color.Primary.Main}`,
      outlineOffset: '-2px',
    },
    '&&:disabled, &&[aria-disabled=true]': {
      backgroundColor: 'transparent',
      boxShadow: 'none',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      selectors: {
        '&&:not(:disabled):not([aria-disabled=true]):hover, &&:not(:disabled):not([aria-disabled=true]):active':
          {
            boxShadow: 'none',
          },
        '&&[aria-pressed=true], &&[aria-expanded=true]': {
          outline: '1px solid currentColor',
          outlineOffset: '-2px',
        },
        '&&:focus-visible': {
          outlineWidth: '2px',
        },
      },
    },
  },
});
