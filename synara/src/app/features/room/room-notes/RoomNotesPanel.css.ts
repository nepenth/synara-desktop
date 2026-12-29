import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../../theme';
import {
  quietInteractiveSurface,
  raisedShadow,
  restingInnerEdge,
  wellShadow,
} from '../../../styles/Depth.css';

/**
 * Resting notes surfaces sit flat on the reading plane (hairline border,
 * at most the resting inner edge). `raisedShadow` is reserved for
 * hover/selected, matching the settings cards.
 */
export const Panel = style({
  backgroundColor: color.Surface.Container,
  border: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
  '@media': {
    '(prefers-contrast: more)': {
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

export const HeaderAction = style([quietInteractiveSurface]);

export const PanelHeader = style({
  flexShrink: 0,
  height: toRem(46),
  minHeight: toRem(46),
});

/**
 * folds `Box` resets `min-height: 0`, so inside the height-constrained panel
 * column both the composer form and its tab strip could shrink below their
 * content and the later-painted textarea covered the tabs. The composer keeps
 * its intrinsic height; only the notes list below scrolls.
 */
export const ComposerCard = style({
  flexShrink: 0,
  minWidth: 0,
  margin: config.space.S300,
  padding: config.space.S300,
  border: `${config.borderWidth.B300} solid var(--synara-card-border, ${color.SurfaceVariant.ContainerLine})`,
  borderRadius: 'var(--synara-radius-lg, 12px)',
  backgroundColor: `var(--synara-card-background, ${color.SurfaceVariant.Container})`,
  boxShadow: raisedShadow,
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

export const KindSwitch = style({
  flexShrink: 0,
  width: 'fit-content',
  padding: toRem(4),
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, var(--synara-well-border, ${color.SurfaceVariant.ContainerLine}))`,
  borderRadius: 'var(--synara-radius-lg, 12px)',
  backgroundColor: `var(--synara-control-track-bg, var(--synara-well-background, ${color.Surface.Container}))`,
  boxShadow: wellShadow,
  overflow: 'visible',
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      borderColor: 'var(--synara-depth-contrast-strong-edge)',
    },
  },
});

export const KindButton = style([
  quietInteractiveSurface,
  {
    minWidth: toRem(72),
    overflow: 'visible',
  },
]);

export const ComposerTextArea = style({
  flexShrink: 0,
  backgroundColor: `var(--synara-control-field-bg, var(--synara-well-background, ${color.Surface.Container}))`,
  borderColor: `var(--synara-control-outline, var(--synara-well-border, ${color.SurfaceVariant.ContainerLine}))`,
  borderRadius: 'var(--synara-radius-md, 8px)',
  boxShadow: wellShadow,
  transition: 'border-color 110ms ease-out, box-shadow 110ms ease-out',
  selectors: {
    '&:hover:not(:focus)': {
      borderColor: 'var(--synara-control-outline-hover, var(--synara-control-outline))',
    },
    '&:focus': {
      borderColor: color.Primary.Main,
      boxShadow: `inset 0 0 0 1px ${color.Primary.Main}, 0 0 0 3px color-mix(in srgb, ${color.Primary.Main} 18%, transparent)`,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      selectors: {
        '&:focus': {
          boxShadow: 'none',
          outline: `${config.borderWidth.B600} solid var(--synara-depth-contrast-strong-edge)`,
          outlineOffset: `calc(-1 * ${config.borderWidth.B600})`,
        },
      },
    },
  },
});

export const AddAction = style([quietInteractiveSurface]);

export const NotesScroll = style({
  borderTop: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
});

export const NoteItem = style({
  padding: config.space.S300,
  border: `${config.borderWidth.B300} solid var(--synara-card-border, ${color.SurfaceVariant.ContainerLine})`,
  borderRadius: 'var(--synara-radius-lg, 12px)',
  backgroundColor: `var(--synara-card-background, ${color.SurfaceVariant.Container})`,
  boxShadow: restingInnerEdge,
  transition: 'border-color 110ms ease-out, background-color 110ms ease-out',
  selectors: {
    '&:hover, &:focus-within': {
      borderColor: 'var(--synara-content-separator)',
      boxShadow: raisedShadow,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
    '(prefers-contrast: more)': {
      boxShadow: 'none',
      selectors: {
        '&:hover, &:focus-within': {
          borderColor: 'var(--synara-depth-contrast-strong-edge)',
          boxShadow: 'none',
        },
      },
    },
  },
});

export const ItemAction = style([quietInteractiveSurface]);

export const EmptyState = style({
  minHeight: toRem(180),
  padding: config.space.S400,
  textAlign: 'center',
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  borderRadius: config.radii.R400,
  backgroundColor: color.SurfaceVariant.Container,
  boxShadow: restingInnerEdge,
  '@media': {
    '(prefers-contrast: more)': {
      boxShadow: 'none',
    },
  },
});
