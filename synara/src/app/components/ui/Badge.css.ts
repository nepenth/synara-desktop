import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const mainBgVar = createVar();
const mainLineVar = createVar();
const onMainVar = createVar();
const containerBgVar = createVar();
const containerLineVar = createVar();
const onContainerVar = createVar();

const badgeBase = style([
  DefaultReset,
  {
    padding: `0 ${config.space.S100}`,
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
    selectors: {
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
        outlineWidth: config.borderWidth.B300,
        outlineStyle: 'solid',
      },
    },
  },
]);

export const BadgeRecipe = recipe({
  base: badgeBase,
  variants: {
    size: {
      '200': {
        height: toRem(8),
        minWidth: toRem(8),
      },
      '300': {
        height: toRem(12),
        minWidth: toRem(12),
      },
      '400': {
        height: toRem(16),
        minWidth: toRem(16),
      },
      '500': {
        height: toRem(20),
        minWidth: toRem(20),
        padding: `0 ${config.space.S200}`,
      },
    },
    variant: {
      Primary: {
        vars: {
          [mainBgVar]: color.Primary.Main,
          [mainLineVar]: color.Primary.MainLine,
          [onMainVar]: color.Primary.OnMain,
          [containerBgVar]: color.Primary.Container,
          [containerLineVar]: color.Primary.ContainerLine,
          [onContainerVar]: color.Primary.OnContainer,
        },
      },
      Secondary: {
        vars: {
          [mainBgVar]: color.Secondary.Main,
          [mainLineVar]: color.Secondary.MainLine,
          [onMainVar]: color.Secondary.OnMain,
          [containerBgVar]: color.Secondary.Container,
          [containerLineVar]: color.Secondary.ContainerLine,
          [onContainerVar]: color.Secondary.OnContainer,
        },
      },
      Success: {
        vars: {
          [mainBgVar]: color.Success.Main,
          [mainLineVar]: color.Success.MainLine,
          [onMainVar]: color.Success.OnMain,
          [containerBgVar]: color.Success.Container,
          [containerLineVar]: color.Success.ContainerLine,
          [onContainerVar]: color.Success.OnContainer,
        },
      },
      Warning: {
        vars: {
          [mainBgVar]: color.Warning.Main,
          [mainLineVar]: color.Warning.MainLine,
          [onMainVar]: color.Warning.OnMain,
          [containerBgVar]: color.Warning.Container,
          [containerLineVar]: color.Warning.ContainerLine,
          [onContainerVar]: color.Warning.OnContainer,
        },
      },
      Critical: {
        vars: {
          [mainBgVar]: color.Critical.Main,
          [mainLineVar]: color.Critical.MainLine,
          [onMainVar]: color.Critical.OnMain,
          [containerBgVar]: color.Critical.Container,
          [containerLineVar]: color.Critical.ContainerLine,
          [onContainerVar]: color.Critical.OnContainer,
        },
      },
    },
    fill: {
      Solid: {
        backgroundColor: mainBgVar,
        color: onMainVar,
        borderColor: mainLineVar,
        outlineColor: mainLineVar,
      },
      Soft: {
        backgroundColor: containerBgVar,
        color: onContainerVar,
        borderColor: containerLineVar,
        outlineColor: containerLineVar,
      },
      None: {
        backgroundColor: 'inherit',
        color: mainBgVar,
        borderColor: mainBgVar,
        outlineColor: mainBgVar,
      },
    },
    outlined: {
      true: {
        outlineWidth: config.borderWidth.B300,
        outlineStyle: 'solid',
      },
      false: {},
    },
    radii: {
      Inherit: { borderRadius: 'inherit' },
      '0': { borderRadius: config.radii.R0 },
      '300': { borderRadius: config.radii.R300 },
      '400': { borderRadius: config.radii.R400 },
      '500': { borderRadius: config.radii.R500 },
      Pill: { borderRadius: config.radii.Pill },
    },
  },
  defaultVariants: {
    size: '400',
    variant: 'Primary',
    fill: 'Soft',
    outlined: false,
    radii: '300',
  },
});

export type BadgeVariants = RecipeVariants<typeof BadgeRecipe>;
