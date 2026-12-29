import { recipe, RecipeVariants } from '@vanilla-extract/recipes';
import { DefaultReset, config } from '../../theme';

export const Icon = recipe({
  base: [
    {
      flexShrink: 0,
      color: 'currentColor',
    },
    DefaultReset,
  ],
  variants: {
    size: {
      Inherit: {
        width: config.size.XInherit,
        height: config.size.XInherit,
      },
      '50': {
        width: config.size.X50,
        height: config.size.X50,
      },
      '100': {
        width: config.size.X100,
        height: config.size.X100,
      },
      '200': {
        width: config.size.X200,
        height: config.size.X200,
      },
      '300': {
        width: config.size.X300,
        height: config.size.X300,
      },
      '400': {
        width: config.size.X400,
        height: config.size.X400,
      },
      '500': {
        width: config.size.X500,
        height: config.size.X500,
      },
      '600': {
        width: config.size.X600,
        height: config.size.X600,
      },
    },
  },
  defaultVariants: {
    size: '400',
  },
});

export type IconVariants = RecipeVariants<typeof Icon>;
