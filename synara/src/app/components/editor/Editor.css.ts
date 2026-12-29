import { style } from '@vanilla-extract/css';
import { color, config, DefaultReset, toRem } from '../../theme';
import { wellShadow } from '../../styles/Depth.css';

export const Editor = style([
  DefaultReset,
  {
    backgroundColor: `var(--synara-control-field-bg, var(--synara-well-background, ${color.Secondary.Container}))`,
    backgroundImage: 'none',
    color: color.Secondary.OnContainer,
    border: `${config.borderWidth.B300} solid var(--synara-control-outline, var(--synara-well-border, ${color.Secondary.ContainerLine}))`,
    boxShadow: wellShadow,
    borderRadius: 'var(--synara-radius-lg, 12px)',
    overflow: 'hidden',
    transition: 'border-color 110ms ease-out, box-shadow 110ms ease-out',
    selectors: {
      '&:hover:not(:focus-within)': {
        borderColor: 'var(--synara-control-outline-hover, var(--synara-control-outline))',
      },
      '&:focus-within': {
        borderColor: color.Primary.Main,
        boxShadow: `inset 0 0 0 1px ${color.Primary.Main}, 0 0 0 3px color-mix(in srgb, ${color.Primary.Main} 18%, transparent)`,
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
      '(prefers-contrast: more)': {
        backgroundImage: 'none',
        boxShadow: 'none',
        borderColor: color.Secondary.OnContainer,
        selectors: {
          '&:focus-within': {
            boxShadow: 'none',
            borderColor: color.Primary.Main,
            outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
            outlineOffset: `calc(-1 * ${config.borderWidth.B600})`,
          },
        },
      },
    },
  },
]);

export const EditorOptions = style([
  DefaultReset,
  {
    padding: config.space.S200,
  },
]);

export const EditorTextareaArea = style([
  DefaultReset,
  {
    position: 'relative',
    flexGrow: 1,
    minWidth: 0,
  },
]);

export const EditorTextareaScroll = style({
  width: '100%',
  minWidth: 0,
});

export const EditorTextarea = style([
  DefaultReset,
  {
    flexGrow: 1,
    height: '100%',
    color: 'var(--synara-message-foreground)',
    padding: `${toRem(13)} ${toRem(1)}`,
    selectors: {
      [`${EditorTextareaScroll}:first-child &`]: {
        paddingLeft: toRem(13),
      },
      [`${EditorTextareaScroll}:last-child &`]: {
        paddingRight: toRem(13),
      },
      '&:focus': {
        outline: 'none',
      },
    },
  },
]);

export const EditorTextareaWithFloatingOptions = style({
  selectors: {
    '&::before': {
      content: '""',
      float: 'right',
      // Three 32px actions, 2px gaps and 3px padding: no wider than the tools need.
      width: toRem(108),
      height: toRem(36),
      pointerEvents: 'none',
    },
  },
});

export const EditorPlaceholderContainer = style([
  DefaultReset,
  {
    // Opaque secondary text: AA on the composer, unlike the folds placeholder opacity.
    color: 'var(--synara-content-secondary)',
    opacity: 1,
    pointerEvents: 'none',
    userSelect: 'none',
  },
]);

export const EditorPlaceholderTextVisual = style([
  DefaultReset,
  {
    display: 'block',
    paddingTop: toRem(13),
    paddingLeft: toRem(1),
  },
]);

export const EditorToolbarBase = style({
  padding: `0 ${config.borderWidth.B300}`,
});

export const EditorToolbar = style({
  padding: config.space.S100,
});

export const MarkdownBtnBox = style({
  paddingRight: config.space.S100,
});

export const EditorFloatingOptions = style([
  DefaultReset,
  {
    position: 'absolute',
    zIndex: 1,
    top: toRem(6),
    right: toRem(6),
    display: 'flex',
    alignItems: 'center',
    gap: toRem(2),
    padding: toRem(3),
    // Tools share the recessed composer well without a separate enclosure.
    backgroundColor: `var(--synara-well-background, ${color.Secondary.Container})`,
    pointerEvents: 'auto',
  },
]);
