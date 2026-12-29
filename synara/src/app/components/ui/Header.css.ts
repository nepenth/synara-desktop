import { style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, DefaultReset } from '../../theme';

const headerBase = style([
  DefaultReset,
  {
    display: 'flex',
    alignItems: 'center',
    flexShrink: 0,
  },
]);

export const HeaderRecipe = recipe({
  base: headerBase,
  variants: {
    variant: {
      Background: {
        color: color.Background.OnContainer,
        border: `0 solid ${color.Background.ContainerLine}`,
      },
      Surface: {
        color: color.Surface.OnContainer,
        border: `0 solid ${color.Surface.ContainerLine}`,
      },
      SurfaceVariant: {
        color: color.SurfaceVariant.OnContainer,
        border: `0 solid ${color.SurfaceVariant.ContainerLine}`,
      },
      Primary: {
        color: color.Primary.OnContainer,
        border: `0 solid ${color.Primary.ContainerLine}`,
      },
      Secondary: {
        color: color.Secondary.OnContainer,
        border: `0 solid ${color.Secondary.ContainerLine}`,
      },
      Success: {
        color: color.Success.OnContainer,
        border: `0 solid ${color.Success.ContainerLine}`,
      },
      Warning: {
        color: color.Warning.OnContainer,
        border: `0 solid ${color.Warning.ContainerLine}`,
      },
      Critical: {
        color: color.Critical.OnContainer,
        border: `0 solid ${color.Critical.ContainerLine}`,
      },
    },
    size: {
      '300': { height: '2rem' },
      '400': { height: '2.5rem' },
      '500': { height: '3rem' },
      '600': { height: '3.375rem' },
      '700': { height: '4rem' },
    },
  },
  defaultVariants: {
    variant: 'Surface',
    size: '400',
  },
});

export type HeaderVariants = RecipeVariants<typeof HeaderRecipe>;
