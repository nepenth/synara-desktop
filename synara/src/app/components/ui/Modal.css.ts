import { keyframes, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const riseIn = keyframes({
  '0%': { transform: 'translateY(5px)' },
  '100%': { transform: 'translateY(0)' },
});

const modalBase = style([
  DefaultReset,
  {
    borderRadius: config.radii.R400,
    boxShadow: config.shadow.E300,
    width: '100%',
    height: '100%',
    display: 'flex',
    flexDirection: 'column',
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

export const ModalRecipe = recipe({
  base: modalBase,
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
    size: {
      '300': {
        maxWidth: config.size.ModalWidth300,
        maxHeight: config.size.ModalHeight300,
      },
      '400': {
        maxWidth: config.size.ModalWidth400,
        maxHeight: config.size.ModalHeight400,
      },
      '500': {
        maxWidth: config.size.ModalWidth500,
        maxHeight: config.size.ModalHeight500,
      },
    },
    flexHeight: {
      true: { height: 'unset' },
      false: {},
    },
  },
  defaultVariants: {
    variant: 'Surface',
    size: '400',
    flexHeight: false,
  },
});

export type ModalVariants = RecipeVariants<typeof ModalRecipe>;
