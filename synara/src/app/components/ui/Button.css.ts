import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const mainBgVar = createVar();
const mainHoverVar = createVar();
const mainActiveVar = createVar();
const mainLineVar = createVar();
const onMainVar = createVar();
const containerBgVar = createVar();
const containerHoverVar = createVar();
const containerActiveVar = createVar();
const containerLineVar = createVar();
const onContainerVar = createVar();
const activeBgVar = createVar();
const pressedBgVar = createVar();
const iconPadVar = createVar();

const buttonBase = style([
  DefaultReset,
  {
    minWidth: 0,
    maxWidth: '100%',
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    cursor: 'pointer',
    selectors: {
      '&[aria-pressed=true]': {
        backgroundColor: pressedBgVar,
      },
      '&:hover:not(:disabled):not([aria-disabled=true]), &:focus-visible:not(:disabled):not([aria-disabled=true])':
        {
          backgroundColor: activeBgVar,
        },
      '&:active:not(:disabled):not([aria-disabled=true])': {
        backgroundColor: pressedBgVar,
      },
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: toRem(2),
      },
      '&:disabled, &[aria-disabled=true]': {
        opacity: 0.45,
        cursor: 'not-allowed',
      },
      '&[data-ui-before=true]': {
        paddingLeft: iconPadVar,
      },
      '&[data-ui-after=true]': {
        paddingRight: iconPadVar,
      },
    },
    '@media': {
      '(prefers-contrast: more)': {
        boxShadow: `inset 0 0 0 ${config.borderWidth.B300} var(--synara-depth-contrast-strong-edge)`,
      },
    },
  },
]);

export const ButtonRecipe = recipe({
  base: buttonBase,
  variants: {
    size: {
      '300': {
        vars: { [iconPadVar]: config.space.S200 },
        height: '2rem',
        gap: config.space.S100,
        padding: `0 ${config.space.S300}`,
      },
      '400': {
        vars: { [iconPadVar]: config.space.S300 },
        height: '2.5rem',
        gap: config.space.S200,
        padding: `0 ${config.space.S400}`,
      },
      '500': {
        vars: { [iconPadVar]: config.space.S400 },
        height: '3rem',
        gap: config.space.S300,
        padding: `0 ${config.space.S500}`,
      },
    },
    variant: {
      Primary: {
        vars: {
          [mainBgVar]: color.Primary.Main,
          [mainHoverVar]: color.Primary.MainHover,
          [mainActiveVar]: color.Primary.MainActive,
          [mainLineVar]: color.Primary.MainLine,
          [onMainVar]: color.Primary.OnMain,
          [containerBgVar]: color.Primary.Container,
          [containerHoverVar]: color.Primary.ContainerHover,
          [containerActiveVar]: color.Primary.ContainerActive,
          [containerLineVar]: color.Primary.ContainerLine,
          [onContainerVar]: color.Primary.OnContainer,
        },
      },
      Secondary: {
        vars: {
          [mainBgVar]: color.Secondary.Main,
          [mainHoverVar]: color.Secondary.MainHover,
          [mainActiveVar]: color.Secondary.MainActive,
          [mainLineVar]: color.Secondary.MainLine,
          [onMainVar]: color.Secondary.OnMain,
          [containerBgVar]: color.Secondary.Container,
          [containerHoverVar]: color.Secondary.ContainerHover,
          [containerActiveVar]: color.Secondary.ContainerActive,
          [containerLineVar]: color.Secondary.ContainerLine,
          [onContainerVar]: color.Secondary.OnContainer,
        },
      },
      Success: {
        vars: {
          [mainBgVar]: color.Success.Main,
          [mainHoverVar]: color.Success.MainHover,
          [mainActiveVar]: color.Success.MainActive,
          [mainLineVar]: color.Success.MainLine,
          [onMainVar]: color.Success.OnMain,
          [containerBgVar]: color.Success.Container,
          [containerHoverVar]: color.Success.ContainerHover,
          [containerActiveVar]: color.Success.ContainerActive,
          [containerLineVar]: color.Success.ContainerLine,
          [onContainerVar]: color.Success.OnContainer,
        },
      },
      Warning: {
        vars: {
          [mainBgVar]: color.Warning.Main,
          [mainHoverVar]: color.Warning.MainHover,
          [mainActiveVar]: color.Warning.MainActive,
          [mainLineVar]: color.Warning.MainLine,
          [onMainVar]: color.Warning.OnMain,
          [containerBgVar]: color.Warning.Container,
          [containerHoverVar]: color.Warning.ContainerHover,
          [containerActiveVar]: color.Warning.ContainerActive,
          [containerLineVar]: color.Warning.ContainerLine,
          [onContainerVar]: color.Warning.OnContainer,
        },
      },
      Critical: {
        vars: {
          [mainBgVar]: color.Critical.Main,
          [mainHoverVar]: color.Critical.MainHover,
          [mainActiveVar]: color.Critical.MainActive,
          [mainLineVar]: color.Critical.MainLine,
          [onMainVar]: color.Critical.OnMain,
          [containerBgVar]: color.Critical.Container,
          [containerHoverVar]: color.Critical.ContainerHover,
          [containerActiveVar]: color.Critical.ContainerActive,
          [containerLineVar]: color.Critical.ContainerLine,
          [onContainerVar]: color.Critical.OnContainer,
        },
      },
    },
    fill: {
      Solid: {
        vars: {
          [activeBgVar]: mainHoverVar,
          [pressedBgVar]: mainActiveVar,
        },
        backgroundColor: mainBgVar,
        color: onMainVar,
        borderColor: mainLineVar,
      },
      Soft: {
        vars: {
          [activeBgVar]: containerHoverVar,
          [pressedBgVar]: containerActiveVar,
        },
        backgroundColor: containerBgVar,
        color: onContainerVar,
        borderColor: containerLineVar,
      },
      None: {
        vars: {
          [activeBgVar]: containerHoverVar,
          [pressedBgVar]: containerActiveVar,
        },
        backgroundColor: 'inherit',
        color: mainBgVar,
        borderColor: mainBgVar,
      },
    },
    outlined: {
      true: {
        borderStyle: 'solid',
        borderWidth: config.borderWidth.B400,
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
    fill: 'Solid',
    outlined: false,
    radii: '400',
  },
});

export type ButtonVariants = RecipeVariants<typeof ButtonRecipe>;
