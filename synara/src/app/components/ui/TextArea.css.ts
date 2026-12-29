import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const containerVar = createVar();
const containerLineVar = createVar();
const onContainerVar = createVar();
const fontSizeVar = createVar();
const lineHeightVar = createVar();
const letterSpacingVar = createVar();
const borderWidthVar = createVar();

const textAreaBase = style([
  DefaultReset,
  {
    vars: {
      [borderWidthVar]: config.borderWidth.B400,
    },
    display: 'flex',
    alignItems: 'center',
    minWidth: 0,
    width: '100%',
    maxWidth: '100%',
    flexGrow: 1,
    color: onContainerVar,
    backgroundColor: containerVar,
    fontSize: fontSizeVar,
    lineHeight: lineHeightVar,
    letterSpacing: letterSpacingVar,
    scrollbarColor: `${containerLineVar} transparent`,
    scrollbarWidth: 'thin',
    selectors: {
      '&:focus': {
        vars: {
          [borderWidthVar]: config.borderWidth.B600,
        },
        outline: 'none',
        boxShadow: `inset 0 0 0 ${borderWidthVar} ${containerLineVar}`,
      },
      '&:focus-visible': {
        outline: `${config.borderWidth.B500} solid ${color.Primary.Main}`,
        outlineOffset: `calc(-1 * ${config.borderWidth.B500})`,
      },
      '&::placeholder': {
        color: 'inherit',
        opacity: config.opacity.Placeholder,
      },
      '&:disabled, &[aria-disabled=true]': {
        opacity: 0.45,
        cursor: 'not-allowed',
      },
      '&::-webkit-scrollbar': {
        width: '0.5rem',
        height: '0.5rem',
      },
      '&::-webkit-scrollbar-thumb, &::-webkit-scrollbar-track': {
        border: '0.125rem solid transparent',
        backgroundClip: 'padding-box',
      },
      '&::-webkit-scrollbar-thumb': {
        backgroundColor: containerLineVar,
        borderRadius: config.radii.Pill,
        minHeight: '1.25rem',
      },
      '&::-webkit-scrollbar-track': {
        backgroundColor: 'transparent',
        borderRadius: config.radii.Pill,
      },
      '&::-webkit-scrollbar-corner': {
        backgroundColor: 'transparent',
      },
      '&::-webkit-resizer': {
        background: 'transparent',
        borderBottom: `${borderWidthVar} solid currentColor`,
        borderRight: `${borderWidthVar} solid currentColor`,
        borderBottomRightRadius: 'inherit',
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

export const TextAreaRecipe = recipe({
  base: textAreaBase,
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
        minHeight: '2rem',
        padding: `calc((2rem - ${lineHeightVar}) / 2) ${config.space.S200}`,
        paddingRight: 0,
      },
      '400': {
        vars: {
          [fontSizeVar]: config.fontSize.T300,
          [lineHeightVar]: config.lineHeight.T300,
          [letterSpacingVar]: config.letterSpacing.T300,
        },
        minHeight: '2.5rem',
        padding: `calc((2.5rem - ${lineHeightVar}) / 2) ${config.space.S300}`,
        paddingRight: 0,
      },
      '500': {
        vars: {
          [fontSizeVar]: config.fontSize.T400,
          [lineHeightVar]: config.lineHeight.T400,
          [letterSpacingVar]: config.letterSpacing.T400,
        },
        minHeight: '3rem',
        padding: `calc((3rem - ${lineHeightVar}) / 2) ${config.space.S400}`,
        paddingRight: config.space.S100,
      },
    },
    outlined: {
      true: {
        boxShadow: `inset 0 0 0 ${borderWidthVar} ${containerLineVar}`,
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
    resize: {
      Vertical: { resize: 'vertical' },
      Horizontal: { resize: 'horizontal' },
      Both: { resize: 'both' },
      None: { resize: 'none' },
      Block: { resize: 'block' },
      Inline: { resize: 'inline' },
    },
  },
  defaultVariants: {
    variant: 'Background',
    size: '400',
    outlined: false,
    radii: '400',
    resize: 'Vertical',
  },
});

export type TextAreaVariants = RecipeVariants<typeof TextAreaRecipe>;
