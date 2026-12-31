import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const containerVar = createVar();
const containerHoverVar = createVar();
const containerActiveVar = createVar();
const containerLineVar = createVar();
const onContainerVar = createVar();
const iconPadVar = createVar();

const chipBase = style([
  DefaultReset,
  {
    display: 'inline-flex',
    alignItems: 'center',
    color: onContainerVar,
    cursor: 'pointer',
    transition:
      'background-color 110ms ease-out, border-color 110ms ease-out, opacity 110ms ease-out',
    selectors: {
      '&[aria-selected=true], &[aria-pressed=true]': {
        backgroundColor: containerActiveVar,
      },
      '&:not(span):not(div):hover:not(:disabled):not([aria-disabled=true]), &:not(span):not(div):focus-visible:not(:disabled):not([aria-disabled=true]), &[role=button]:hover:not(:disabled):not([aria-disabled=true]), &[role=button]:focus-visible:not(:disabled):not([aria-disabled=true])':
        {
          backgroundColor: containerHoverVar,
        },
      '&:not(span):not(div):active:not(:disabled):not([aria-disabled=true]), &[role=button]:active:not(:disabled):not([aria-disabled=true])':
        {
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
      '&[data-ui-before=true]': {
        paddingLeft: iconPadVar,
      },
      '&[data-ui-after=true]': {
        paddingRight: iconPadVar,
      },
      'span&:not([role=button]), div&:not([role=button])': {
        cursor: 'default',
      },
    },
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        transition: 'none',
      },
      '(prefers-contrast: more)': {
        boxShadow: `inset 0 0 0 ${config.borderWidth.B300} var(--synara-depth-contrast-strong-edge)`,
        borderColor: 'var(--synara-depth-contrast-strong-edge)',
      },
    },
  },
]);

export const ChipRecipe = recipe({
  base: chipBase,
  variants: {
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
    size: {
      '400': {
        vars: { [iconPadVar]: config.space.S200 },
        height: '1.5rem',
        padding: `0 ${config.space.S300}`,
        gap: config.space.S100,
      },
      '500': {
        vars: { [iconPadVar]: config.space.S300 },
        height: '2rem',
        padding: `0 ${config.space.S400}`,
        gap: config.space.S200,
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
        border: `${config.borderWidth.B400} solid ${containerLineVar}`,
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
    variant: 'Surface',
    fill: 'Soft',
    size: '400',
    outlined: false,
    radii: '400',
  },
});

export type ChipVariants = RecipeVariants<typeof ChipRecipe>;
