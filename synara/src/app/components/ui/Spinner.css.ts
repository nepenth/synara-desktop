import { createVar, keyframes, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';
import { continuousMotion } from '../../utils/motion';

const outerColorVar = createVar();
const innerColorVar = createVar();
const mainOuterVar = createVar();
const mainInnerVar = createVar();
const containerOuterVar = createVar();
const containerInnerVar = createVar();

const spin = keyframes({
  from: { transform: 'rotate(0deg)' },
  to: { transform: 'rotate(360deg)' },
});

const spinnerBase = style([
  DefaultReset,
  {
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
]);

export const SpinnerSvg = style([
  DefaultReset,
  continuousMotion(
    {
      width: '100%',
      height: '100%',
      animationName: spin,
      animationDuration: '1.2s',
      animationTimingFunction: 'cubic-bezier(0.73, 0.32, 0.67, 0.86)',
      animationIterationCount: 'infinite',
      '@media': {
        '(prefers-reduced-motion: reduce)': {
          animationDuration: '3s',
        },
      },
    },
    {
      animationDuration: '1.6s',
      animationTimingFunction: 'steps(8)',
    }
  ),
]);

export const SpinnerOuter = style({
  fill: outerColorVar,
});

export const SpinnerInner = style({
  fill: innerColorVar,
});

export const SpinnerRecipe = recipe({
  base: spinnerBase,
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
          [mainOuterVar]: color.Primary.MainLine,
          [mainInnerVar]: color.Primary.OnMain,
          [containerOuterVar]: color.Primary.ContainerLine,
          [containerInnerVar]: color.Primary.OnContainer,
        },
      },
      Secondary: {
        vars: {
          [mainOuterVar]: color.Secondary.MainLine,
          [mainInnerVar]: color.Secondary.OnMain,
          [containerOuterVar]: color.Secondary.ContainerLine,
          [containerInnerVar]: color.Secondary.OnContainer,
        },
      },
      Success: {
        vars: {
          [mainOuterVar]: color.Success.MainLine,
          [mainInnerVar]: color.Success.OnMain,
          [containerOuterVar]: color.Success.ContainerLine,
          [containerInnerVar]: color.Success.OnContainer,
        },
      },
      Warning: {
        vars: {
          [mainOuterVar]: color.Warning.MainLine,
          [mainInnerVar]: color.Warning.OnMain,
          [containerOuterVar]: color.Warning.ContainerLine,
          [containerInnerVar]: color.Warning.OnContainer,
        },
      },
      Critical: {
        vars: {
          [mainOuterVar]: color.Critical.MainLine,
          [mainInnerVar]: color.Critical.OnMain,
          [containerOuterVar]: color.Critical.ContainerLine,
          [containerInnerVar]: color.Critical.OnContainer,
        },
      },
    },
    fill: {
      Solid: {
        vars: {
          [outerColorVar]: mainOuterVar,
          [innerColorVar]: mainInnerVar,
        },
      },
      Soft: {
        vars: {
          [outerColorVar]: containerOuterVar,
          [innerColorVar]: containerInnerVar,
        },
      },
    },
  },
  defaultVariants: {
    size: '400',
    variant: 'Secondary',
    fill: 'Soft',
  },
});

export type SpinnerVariants = RecipeVariants<typeof SpinnerRecipe>;
