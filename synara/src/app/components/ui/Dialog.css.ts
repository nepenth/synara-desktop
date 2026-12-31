import { keyframes, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const riseIn = keyframes({
  '0%': { transform: 'translateY(5px)' },
  '100%': { transform: 'translateY(0)' },
});

const dialogBase = style([
  DefaultReset,
  {
    borderRadius: config.radii.R400,
    boxShadow: config.shadow.E400,
    width: '100%',
    maxWidth: config.size.DialogWidth,
    overflow: 'hidden',
    animationName: riseIn,
    animationDuration: '200ms',
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        animation: 'none',
      },
      '(prefers-contrast: more)': {
        borderColor: 'var(--synara-depth-contrast-strong-edge)',
      },
    },
  },
]);

export const DialogRecipe = recipe({
  base: dialogBase,
  variants: {
    variant: {
      Background: {
        backgroundColor: color.Background.Container,
        color: color.Background.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Background.ContainerLine}`,
      },
      Surface: {
        backgroundColor: color.Surface.Container,
        color: color.Surface.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
      },
      SurfaceVariant: {
        backgroundColor: color.SurfaceVariant.Container,
        color: color.SurfaceVariant.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
      },
      Primary: {
        backgroundColor: color.Primary.Container,
        color: color.Primary.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Primary.ContainerLine}`,
      },
      Secondary: {
        backgroundColor: color.Secondary.Container,
        color: color.Secondary.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Secondary.ContainerLine}`,
      },
      Success: {
        backgroundColor: color.Success.Container,
        color: color.Success.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Success.ContainerLine}`,
      },
      Warning: {
        backgroundColor: color.Warning.Container,
        color: color.Warning.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Warning.ContainerLine}`,
      },
      Critical: {
        backgroundColor: color.Critical.Container,
        color: color.Critical.OnContainer,
        border: `${config.borderWidth.B300} solid ${color.Critical.ContainerLine}`,
      },
    },
  },
  defaultVariants: {
    variant: 'Surface',
  },
});

export type DialogVariants = RecipeVariants<typeof DialogRecipe>;
