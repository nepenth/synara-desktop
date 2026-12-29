import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const mainVar = createVar();
const onMainVar = createVar();

const checkboxBase = style([
  DefaultReset,
  {
    flexShrink: 0,
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    position: 'relative',
  },
]);

export const CheckboxRecipe = recipe({
  base: checkboxBase,
  variants: {
    size: {
      Inherit: { width: config.size.XInherit, height: config.size.XInherit },
      '50': { width: config.size.X50, height: config.size.X50 },
      '100': { width: config.size.X100, height: config.size.X100 },
      '200': { width: config.size.X200, height: config.size.X200 },
      '300': { width: config.size.X300, height: config.size.X300 },
      '400': { width: config.size.X400, height: config.size.X400 },
      '500': { width: config.size.X500, height: config.size.X500 },
      '600': { width: config.size.X600, height: config.size.X600 },
    },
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
    size: '400',
    variant: 'Secondary',
  },
});

export const CheckboxInput = style([
  DefaultReset,
  {
    position: 'absolute',
    width: '100%',
    height: '100%',
    selectors: {
      '&[type=checkbox]': {
        appearance: 'none',
        margin: 0,
        padding: 0,
        cursor: 'pointer',
        borderRadius: config.radii.R300,
        boxShadow: `inset 0 0 0 ${config.borderWidth.B400} currentColor`,
      },
      '&[type=checkbox]:checked': {
        boxShadow: 'none',
        backgroundColor: mainVar,
      },
      '&:not(:checked)': {
        opacity: config.opacity.P300,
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
      '(prefers-contrast: more)': {
        selectors: {
          '&:not(:checked):not(:disabled):not([aria-disabled=true])': {
            opacity: 1,
          },
          '&[type=checkbox]:checked:not(:disabled):not([aria-disabled=true])': {
            boxShadow: `inset 0 0 0 ${config.borderWidth.B300} ${onMainVar}`,
          },
        },
      },
    },
  },
]);

export const CheckboxIcon = style([
  DefaultReset,
  {
    position: 'absolute',
    pointerEvents: 'none',
    color: 'transparent',
    selectors: {
      [`${CheckboxInput}:checked + &`]: {
        color: onMainVar,
      },
      [`${CheckboxInput}[disabled] + &, ${CheckboxInput}[aria-disabled=true] + &`]: {
        opacity: 0.45,
      },
    },
  },
]);

export type CheckboxVariants = RecipeVariants<typeof CheckboxRecipe>;
