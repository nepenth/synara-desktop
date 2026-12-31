import { style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const buttonBase = style([
  DefaultReset,
  {
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    gap: toRem(8),
    borderRadius: toRem(8),
    border: `${config.borderWidth.B300} solid transparent`,
    fontSize: toRem(13),
    fontWeight: config.fontWeight.W500,
    lineHeight: 1,
    whiteSpace: 'nowrap',
    cursor: 'pointer',
    userSelect: 'none',
    boxShadow: 'none',
    backgroundImage: 'none',
    transition:
      'background-color 110ms ease-out, border-color 110ms ease-out, color 110ms ease-out, opacity 110ms ease-out',
    selectors: {
      '&:active:not(:disabled):not([aria-disabled=true])': {
        opacity: 0.88,
      },
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: toRem(2),
      },
      '&:disabled, &[aria-disabled=true]': {
        opacity: 0.48,
        cursor: 'not-allowed',
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
      '(prefers-contrast: more)': {
        borderColor: 'var(--synara-depth-contrast-strong-edge)',
      },
    },
  },
]);

/**
 * Flat-crisp Whisper button taxonomy: zero 3D gloss or bevels.
 * Affordance is carried cleanly by tone contrast and crisp hairline borders.
 */
export const SynaraButtonRecipe = recipe({
  base: buttonBase,
  variants: {
    tone: {
      primary: {
        backgroundColor: color.Primary.Main,
        color: color.Primary.OnMain,
        borderColor: 'transparent',
        selectors: {
          '&:hover:not(:disabled):not([aria-disabled=true])': {
            backgroundColor: color.Primary.MainHover,
          },
          '&:active:not(:disabled):not([aria-disabled=true])': {
            backgroundColor: color.Primary.MainActive,
          },
        },
      },
      secondary: {
        backgroundColor:
          'var(--synara-control-button-bg, color-mix(in srgb, currentColor 5%, transparent))',
        color: 'var(--synara-content-heading)',
        borderColor: 'var(--synara-control-button-border, var(--synara-control-outline))',
        selectors: {
          '&:hover:not(:disabled):not([aria-disabled=true])': {
            backgroundColor:
              'var(--synara-control-button-hover-bg, var(--synara-card-elevated, var(--synara-card-background)))',
            borderColor: 'var(--synara-control-outline-hover, var(--synara-control-button-border))',
          },
          '&:active:not(:disabled):not([aria-disabled=true])': {
            backgroundColor:
              'var(--synara-control-button-active-bg, var(--synara-control-button-hover-bg))',
          },
        },
      },
      ghost: {
        backgroundColor: 'transparent',
        color: 'var(--synara-content-secondary)',
        borderColor: 'transparent',
        selectors: {
          '&:hover:not(:disabled):not([aria-disabled=true])': {
            backgroundColor: 'color-mix(in srgb, currentColor 7%, transparent)',
            color: 'var(--synara-content-heading)',
          },
        },
      },
      critical: {
        backgroundColor: 'transparent',
        color: color.Critical.Main,
        borderColor: `color-mix(in srgb, ${color.Critical.Main} 45%, var(--synara-card-border))`,
        selectors: {
          '&:hover:not(:disabled):not([aria-disabled=true])': {
            backgroundColor: `color-mix(in srgb, ${color.Critical.Main} 13%, transparent)`,
          },
        },
      },
    },
    size: {
      sm: {
        height: toRem(28),
        padding: `0 ${toRem(12)}`,
        fontSize: toRem(12),
      },
      md: {
        height: toRem(32),
        padding: `0 ${toRem(12)}`,
        fontSize: toRem(13),
      },
      lg: {
        height: toRem(40),
        padding: `0 ${toRem(16)}`,
        fontSize: toRem(14),
      },
    },
    selected: {
      true: {
        backgroundColor: color.Primary.Container,
        color: color.Primary.OnContainer,
        borderColor: color.Primary.ContainerLine,
      },
      false: {},
    },
  },
  defaultVariants: {
    tone: 'secondary',
    size: 'md',
    selected: false,
  },
});

export type SynaraButtonVariants = RecipeVariants<typeof SynaraButtonRecipe>;
