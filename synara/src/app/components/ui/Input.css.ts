import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const containerVar = createVar();
const containerLineVar = createVar();
const onContainerVar = createVar();
const fontSizeVar = createVar();
const lineHeightVar = createVar();
const letterSpacingVar = createVar();

const inputBase = style([
  DefaultReset,
  {
    display: 'flex',
    alignItems: 'center',
    color: onContainerVar,
    backgroundColor: containerVar,
    selectors: {
      '&:has(input:focus)': {
        boxShadow: `inset 0 0 0 ${config.borderWidth.B600} ${containerLineVar}`,
      },
      '&:focus-within': {
        boxShadow: `inset 0 0 0 ${config.borderWidth.B600} ${containerLineVar}`,
      },
      '&:has(input:focus-visible)': {
        outline: `${config.borderWidth.B500} solid ${color.Primary.Main}`,
        outlineOffset: `calc(-1 * ${config.borderWidth.B500})`,
      },
      '&:has(input:disabled), &:has(input[aria-disabled=true])': {
        opacity: 0.45,
        cursor: 'not-allowed',
      },
    },
    '@media': {
      '(prefers-contrast: more)': {
        outline: `${config.borderWidth.B300} solid var(--synara-depth-contrast-strong-edge)`,
        outlineOffset: `calc(-1 * ${config.borderWidth.B300})`,
      },
    },
  },
]);

export const InputRecipe = recipe({
  base: inputBase,
  variants: {
    variant: {
      Background: {
        vars: {
          [containerVar]: color.Background.Container,
          [containerLineVar]: color.Background.ContainerLine,
          [onContainerVar]: color.Background.OnContainer,
        },
      },
      Surface: {
        vars: {
          [containerVar]: color.Surface.Container,
          [containerLineVar]: color.Surface.ContainerLine,
          [onContainerVar]: color.Surface.OnContainer,
        },
      },
      SurfaceVariant: {
        vars: {
          [containerVar]: color.SurfaceVariant.Container,
          [containerLineVar]: color.SurfaceVariant.ContainerLine,
          [onContainerVar]: color.SurfaceVariant.OnContainer,
        },
      },
      Primary: {
        vars: {
          [containerVar]: color.Primary.Container,
          [containerLineVar]: color.Primary.ContainerLine,
          [onContainerVar]: color.Primary.OnContainer,
        },
      },
      Secondary: {
        vars: {
          [containerVar]: color.Secondary.Container,
          [containerLineVar]: color.Secondary.ContainerLine,
          [onContainerVar]: color.Secondary.OnContainer,
        },
      },
      Success: {
        vars: {
          [containerVar]: color.Success.Container,
          [containerLineVar]: color.Success.ContainerLine,
          [onContainerVar]: color.Success.OnContainer,
        },
      },
      Warning: {
        vars: {
          [containerVar]: color.Warning.Container,
          [containerLineVar]: color.Warning.ContainerLine,
          [onContainerVar]: color.Warning.OnContainer,
        },
      },
      Critical: {
        vars: {
          [containerVar]: color.Critical.Container,
          [containerLineVar]: color.Critical.ContainerLine,
          [onContainerVar]: color.Critical.OnContainer,
        },
      },
    },
    size: {
      '300': {
        vars: {
          [fontSizeVar]: config.fontSize.T200,
          [lineHeightVar]: config.lineHeight.T200,
          [letterSpacingVar]: config.letterSpacing.T200,
        },
        padding: `0 ${config.space.S200}`,
        gap: config.space.S100,
        height: '2rem',
      },
      '400': {
        vars: {
          [fontSizeVar]: config.fontSize.T300,
          [lineHeightVar]: config.lineHeight.T300,
          [letterSpacingVar]: config.letterSpacing.T300,
        },
        padding: `0 ${config.space.S300}`,
        gap: config.space.S200,
        height: '2.5rem',
      },
      '500': {
        vars: {
          [fontSizeVar]: config.fontSize.T400,
          [lineHeightVar]: config.lineHeight.T400,
          [letterSpacingVar]: config.letterSpacing.T400,
        },
        padding: `0 ${config.space.S400}`,
        gap: config.space.S300,
        height: '3rem',
      },
    },
    outlined: {
      true: {
        boxShadow: `inset 0 0 0 ${config.borderWidth.B400} ${containerLineVar}`,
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
    variant: 'Background',
    size: '400',
    outlined: false,
    radii: '400',
  },
});

export const InputInput = style([
  DefaultReset,
  {
    height: '100%',
    minWidth: 0,
    flexGrow: 1,
    backgroundColor: 'transparent',
    fontWeight: 400,
    fontSize: fontSizeVar,
    lineHeight: lineHeightVar,
    letterSpacing: letterSpacingVar,
    selectors: {
      '&:focus': {
        outline: 'none',
      },
      '&::placeholder': {
        color: 'inherit',
        opacity: config.opacity.Placeholder,
      },
      '&:disabled, &[aria-disabled=true]': {
        cursor: 'not-allowed',
      },
    },
  },
]);

export type InputVariants = RecipeVariants<typeof InputRecipe>;
