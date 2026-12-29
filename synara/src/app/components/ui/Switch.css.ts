import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const mainVar = createVar();
const onMainVar = createVar();

const switchBase = style([
  DefaultReset,
  {
    flexShrink: 0,
    display: 'inline-flex',
    alignItems: 'center',
    width: toRem(44),
    height: toRem(24),
    boxShadow: `inset 0 0 0 ${config.borderWidth.B400} currentColor`,
    color: 'currentColor',
    backgroundColor: 'transparent',
    borderRadius: config.radii.Pill,
    cursor: 'pointer',
    transition:
      'background-color 140ms ease-out, box-shadow 140ms ease-out, opacity 140ms ease-out',
    selectors: {
      '&[aria-checked=false]': {
        opacity: config.opacity.P300,
      },
      '&[aria-checked=true]': {
        backgroundColor: mainVar,
        color: onMainVar,
        boxShadow: 'none',
        opacity: 1,
      },
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: toRem(2),
      },
      '&:disabled, &[aria-disabled=true]': {
        opacity: 0.45,
        cursor: 'not-allowed',
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
      '(prefers-contrast: more)': {
        selectors: {
          '&[aria-checked=false]:not(:disabled):not([aria-disabled=true])': {
            opacity: 1,
          },
          '&[aria-checked=true]:not(:disabled):not([aria-disabled=true])': {
            boxShadow: `inset 0 0 0 ${config.borderWidth.B300} ${onMainVar}`,
          },
        },
      },
    },
  },
]);

export const SwitchThumb = style([
  DefaultReset,
  {
    width: toRem(14),
    height: toRem(14),
    display: 'inline-flex',
    justifyContent: 'center',
    alignItems: 'center',
    transform: `translateX(${toRem(5)})`,
    backgroundColor: 'currentColor',
    borderRadius: config.radii.Pill,
    transition:
      'transform 140ms ease-out, width 140ms ease-out, height 140ms ease-out, background-color 140ms ease-out',
    selectors: {
      [`${switchBase}[aria-checked=true] &`]: {
        width: toRem(18),
        height: toRem(18),
        transform: `translateX(${toRem(23)})`,
        backgroundColor: onMainVar,
        color: mainVar,
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
    },
  },
]);

export const SwitchThumbCheck = style({
  display: 'inline-flex',
  opacity: 0,
  transition: 'opacity 100ms ease-out',
  selectors: {
    [`${switchBase}[aria-checked=true] &`]: {
      opacity: 1,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

export const SwitchRecipe = recipe({
  base: switchBase,
  variants: {
    variant: {
      Primary: {
        vars: {
          [mainVar]: color.Primary.Main,
          [onMainVar]: color.Primary.OnMain,
        },
      },
      Secondary: {
        vars: {
          [mainVar]: color.Secondary.Main,
          [onMainVar]: color.Secondary.OnMain,
        },
      },
      Success: {
        vars: {
          [mainVar]: color.Success.Main,
          [onMainVar]: color.Success.OnMain,
        },
      },
      Warning: {
        vars: {
          [mainVar]: color.Warning.Main,
          [onMainVar]: color.Warning.OnMain,
        },
      },
      Critical: {
        vars: {
          [mainVar]: color.Critical.Main,
          [onMainVar]: color.Critical.OnMain,
        },
      },
    },
  },
  defaultVariants: {
    variant: 'Primary',
  },
});

export type SwitchVariants = RecipeVariants<typeof SwitchRecipe>;
