import { createVar, keyframes, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';
import { continuousMotion } from '../../utils/motion';

const mainBgVar = createVar();
const mainLineVar = createVar();
const containerBgVar = createVar();
const containerLineVar = createVar();

const progressPacket = keyframes({
  '0%': {
    transform: 'translateX(0%)',
    width: '0%',
  },
  '50%': {
    transform: 'translateX(100%)',
    width: '50%',
  },
  '100%': {
    transform: 'translateX(200%)',
    width: '50%',
  },
});

const progressBase = style([
  DefaultReset,
  {
    display: 'flex',
    overflow: 'hidden',
  },
]);

export const ProgressBarRecipe = recipe({
  base: progressBase,
  variants: {
    size: {
      '300': { height: '0.5rem' },
      '400': { height: '0.75rem' },
      '500': { height: '0.875rem' },
    },
    variant: {
      Primary: {
        vars: {
          [mainBgVar]: color.Primary.Main,
          [mainLineVar]: color.Primary.MainLine,
          [containerBgVar]: color.Primary.Container,
          [containerLineVar]: color.Primary.ContainerLine,
        },
      },
      Secondary: {
        vars: {
          [mainBgVar]: color.Secondary.Main,
          [mainLineVar]: color.Secondary.MainLine,
          [containerBgVar]: color.Secondary.Container,
          [containerLineVar]: color.Secondary.ContainerLine,
        },
      },
      Success: {
        vars: {
          [mainBgVar]: color.Success.Main,
          [mainLineVar]: color.Success.MainLine,
          [containerBgVar]: color.Success.Container,
          [containerLineVar]: color.Success.ContainerLine,
        },
      },
      Warning: {
        vars: {
          [mainBgVar]: color.Warning.Main,
          [mainLineVar]: color.Warning.MainLine,
          [containerBgVar]: color.Warning.Container,
          [containerLineVar]: color.Warning.ContainerLine,
        },
      },
      Critical: {
        vars: {
          [mainBgVar]: color.Critical.Main,
          [mainLineVar]: color.Critical.MainLine,
          [containerBgVar]: color.Critical.Container,
          [containerLineVar]: color.Critical.ContainerLine,
        },
      },
    },
    fill: {
      Solid: {
        backgroundColor: mainBgVar,
        borderColor: mainLineVar,
        color: containerBgVar,
      },
      Soft: {
        backgroundColor: containerBgVar,
        borderColor: containerLineVar,
        color: mainBgVar,
      },
      None: {
        backgroundColor: 'inherit',
        borderColor: mainBgVar,
        color: mainBgVar,
      },
    },
    radii: {
      Inherit: { borderRadius: 'inherit' },
      '0': { borderRadius: config.radii.R0 },
      '300': { borderRadius: config.radii.R300 },
      '400': { borderRadius: config.radii.R400 },
      '500': { borderRadius: config.radii.R500 },
      Pill: { borderRadius: config.radii.Pill },
    },
    outlined: {
      true: {
        borderStyle: 'solid',
        borderWidth: config.borderWidth.B300,
      },
      false: {},
    },
  },
  defaultVariants: {
    variant: 'Secondary',
    size: '400',
    fill: 'Soft',
    radii: 'Pill',
    outlined: false,
  },
});

export const ProgressBarFill = style([
  DefaultReset,
  {
    display: 'inline-block',
    backgroundColor: 'currentColor',
    height: '100%',
  },
]);

export const ProgressBarPacket = style([
  DefaultReset,
  continuousMotion(
    {
      display: 'inline-block',
      backgroundColor: 'currentColor',
      height: '100%',
      animationName: progressPacket,
      animationDuration: '2s',
      animationTimingFunction: 'linear',
      animationIterationCount: 'infinite',
      '@media': {
        '(prefers-reduced-motion: reduce)': {
          animationDuration: '4s',
        },
      },
    },
    {
      animationTimingFunction: 'steps(5)',
    }
  ),
]);

export type ProgressBarVariants = RecipeVariants<typeof ProgressBarRecipe>;
