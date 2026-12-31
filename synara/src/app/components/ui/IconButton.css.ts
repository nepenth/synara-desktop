import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const containerVar = createVar();
const containerHoverVar = createVar();
const containerActiveVar = createVar();
const containerLineVar = createVar();
const onContainerVar = createVar();

const iconButtonBase = style([
  DefaultReset,
  {
    width: 'auto',
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    lineHeight: 1,
    cursor: 'pointer',
    textDecoration: 'none',
    color: onContainerVar,
    selectors: {
      '&[aria-pressed=true]': {
        backgroundColor: containerActiveVar,
      },
      '&:hover:not(:disabled):not([aria-disabled=true]), &:focus-visible:not(:disabled):not([aria-disabled=true])':
        {
          backgroundColor: containerHoverVar,
        },
      '&:active:not(:disabled):not([aria-disabled=true])': {
        backgroundColor: containerActiveVar,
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
        boxShadow: `inset 0 0 0 ${config.borderWidth.B300} var(--synara-depth-contrast-strong-edge)`,
      },
    },
  },
]);

export const IconButtonRecipe = recipe({
  base: iconButtonBase,
  variants: {
    size: {
      '300': { padding: '0.25rem' },
      '400': { padding: '0.5rem' },
      '500': { padding: '0.75rem' },
      '600': { padding: '1rem' },
    },
    variant: {
      Background: {
        vars: {
          [containerVar]: color.Background.Container,
          [containerHoverVar]: color.Background.ContainerHover,
          [containerActiveVar]: color.Background.ContainerActive,
          [containerLineVar]: color.Background.ContainerLine,
          [onContainerVar]: color.Background.OnContainer,
        },
      },
      Surface: {
        vars: {
          [containerVar]: color.Surface.Container,
          [containerHoverVar]: color.Surface.ContainerHover,
          [containerActiveVar]: color.Surface.ContainerActive,
          [containerLineVar]: color.Surface.ContainerLine,
          [onContainerVar]: color.Surface.OnContainer,
        },
      },
      SurfaceVariant: {
        vars: {
          [containerVar]: color.SurfaceVariant.Container,
          [containerHoverVar]: color.SurfaceVariant.ContainerHover,
          [containerActiveVar]: color.SurfaceVariant.ContainerActive,
          [containerLineVar]: color.SurfaceVariant.ContainerLine,
          [onContainerVar]: color.SurfaceVariant.OnContainer,
        },
      },
      Primary: {
        vars: {
          [containerVar]: color.Primary.Container,
          [containerHoverVar]: color.Primary.ContainerHover,
          [containerActiveVar]: color.Primary.ContainerActive,
          [containerLineVar]: color.Primary.ContainerLine,
          [onContainerVar]: color.Primary.OnContainer,
        },
      },
      Secondary: {
        vars: {
          [containerVar]: color.Secondary.Container,
          [containerHoverVar]: color.Secondary.ContainerHover,
          [containerActiveVar]: color.Secondary.ContainerActive,
          [containerLineVar]: color.Secondary.ContainerLine,
          [onContainerVar]: color.Secondary.OnContainer,
        },
      },
      Success: {
        vars: {
          [containerVar]: color.Success.Container,
          [containerHoverVar]: color.Success.ContainerHover,
          [containerActiveVar]: color.Success.ContainerActive,
          [containerLineVar]: color.Success.ContainerLine,
          [onContainerVar]: color.Success.OnContainer,
        },
      },
      Warning: {
        vars: {
          [containerVar]: color.Warning.Container,
          [containerHoverVar]: color.Warning.ContainerHover,
          [containerActiveVar]: color.Warning.ContainerActive,
          [containerLineVar]: color.Warning.ContainerLine,
          [onContainerVar]: color.Warning.OnContainer,
        },
      },
      Critical: {
        vars: {
          [containerVar]: color.Critical.Container,
          [containerHoverVar]: color.Critical.ContainerHover,
          [containerActiveVar]: color.Critical.ContainerActive,
          [containerLineVar]: color.Critical.ContainerLine,
          [onContainerVar]: color.Critical.OnContainer,
        },
      },
    },
    fill: {
      Soft: {
        backgroundColor: containerVar,
      },
      None: {
        backgroundColor: 'transparent',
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
    size: '400',
    variant: 'Surface',
    fill: 'Soft',
    outlined: false,
    radii: '400',
  },
});

export type IconButtonVariants = RecipeVariants<typeof IconButtonRecipe>;
