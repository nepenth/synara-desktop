import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const borderSizeVar = createVar();

const lineBase = style([
  DefaultReset,
  {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'center',
    borderStyle: 'solid',
    borderWidth: 0,
    position: 'relative',
  },
]);

export const LineRecipe = recipe({
  base: lineBase,
  variants: {
    variant: {
      Inherit: { borderColor: 'inherit' },
      Background: { borderColor: color.Background.ContainerLine },
      Surface: { borderColor: color.Surface.ContainerLine },
      SurfaceVariant: { borderColor: color.SurfaceVariant.ContainerLine },
      Primary: { borderColor: color.Primary.ContainerLine },
      Secondary: { borderColor: color.Secondary.ContainerLine },
      Success: { borderColor: color.Success.ContainerLine },
      Warning: { borderColor: color.Warning.ContainerLine },
      Critical: { borderColor: color.Critical.ContainerLine },
    },
    direction: {
      Horizontal: {
        borderBottomWidth: borderSizeVar,
        height: 0,
      },
      Vertical: {
        borderLeftWidth: borderSizeVar,
        width: 0,
        flexDirection: 'column',
      },
    },
    size: {
      '300': { vars: { [borderSizeVar]: config.borderWidth.B300 } },
      '400': { vars: { [borderSizeVar]: config.borderWidth.B400 } },
      '500': { vars: { [borderSizeVar]: config.borderWidth.B500 } },
      '600': { vars: { [borderSizeVar]: config.borderWidth.B600 } },
      '700': { vars: { [borderSizeVar]: config.borderWidth.B700 } },
    },
  },
  defaultVariants: {
    variant: 'Surface',
    direction: 'Horizontal',
    size: '400',
  },
});

export type LineVariants = RecipeVariants<typeof LineRecipe>;
