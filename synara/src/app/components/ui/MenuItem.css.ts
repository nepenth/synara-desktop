import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const containerVar = createVar();
const containerHoverVar = createVar();
const containerActiveVar = createVar();
const onContainerVar = createVar();
const iconPadVar = createVar();

const menuItemBase = style([
  DefaultReset,
  {
    width: '100%',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'start',
    cursor: 'pointer',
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
        outlineOffset: toRem(-2),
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
  },
]);

export const MenuItemRecipe = recipe({
  base: menuItemBase,
  variants: {
    variant: {
      Background: {
        vars: {
          [containerVar]: color.Background.Container,
          [containerHoverVar]: color.Background.ContainerHover,
          [containerActiveVar]: color.Background.ContainerActive,
          [onContainerVar]: color.Background.OnContainer,
        },
      },
      Surface: {
        vars: {
          [containerVar]: color.Surface.Container,
          [containerHoverVar]: color.Surface.ContainerHover,
          [containerActiveVar]: color.Surface.ContainerActive,
          [onContainerVar]: color.Surface.OnContainer,
        },
      },
      SurfaceVariant: {
        vars: {
          [containerVar]: color.SurfaceVariant.Container,
          [containerHoverVar]: color.SurfaceVariant.ContainerHover,
          [containerActiveVar]: color.SurfaceVariant.ContainerActive,
          [onContainerVar]: color.SurfaceVariant.OnContainer,
        },
      },
      Primary: {
        vars: {
          [containerVar]: color.Primary.Container,
          [containerHoverVar]: color.Primary.ContainerHover,
          [containerActiveVar]: color.Primary.ContainerActive,
          [onContainerVar]: color.Primary.OnContainer,
        },
      },
      Secondary: {
        vars: {
          [containerVar]: color.Secondary.Container,
          [containerHoverVar]: color.Secondary.ContainerHover,
          [containerActiveVar]: color.Secondary.ContainerActive,
          [onContainerVar]: color.Secondary.OnContainer,
        },
      },
      Success: {
        vars: {
          [containerVar]: color.Success.Container,
          [containerHoverVar]: color.Success.ContainerHover,
          [containerActiveVar]: color.Success.ContainerActive,
          [onContainerVar]: color.Success.OnContainer,
        },
      },
      Warning: {
        vars: {
          [containerVar]: color.Warning.Container,
          [containerHoverVar]: color.Warning.ContainerHover,
          [containerActiveVar]: color.Warning.ContainerActive,
          [onContainerVar]: color.Warning.OnContainer,
        },
      },
      Critical: {
        vars: {
          [containerVar]: color.Critical.Container,
          [containerHoverVar]: color.Critical.ContainerHover,
          [containerActiveVar]: color.Critical.ContainerActive,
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
    radii: '0',
  },
});

export type MenuItemVariants = RecipeVariants<typeof MenuItemRecipe>;
