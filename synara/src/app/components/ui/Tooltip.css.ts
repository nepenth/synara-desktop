import { keyframes, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const riseIn = keyframes({
  '0%': { transform: 'translateY(2px)' },
  '100%': { transform: 'translateY(0)' },
});

const tooltipBase = style([
  DefaultReset,
  {
    padding: `0.375rem ${config.space.S300}`,
    boxShadow: config.shadow.E200,
    display: 'inline-flex',
    alignItems: 'center',
    animationName: riseIn,
    animationDuration: '100ms',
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

export const TooltipRecipe = recipe({
  base: tooltipBase,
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
    radii: '400',
  },
});

export const TooltipProvider = style({
  display: 'inline-block',
  position: 'fixed',
  maxWidth: '100vw',
  maxHeight: '100vh',
  zIndex: config.zIndex.Max,
  pointerEvents: 'none',
});

export type TooltipVariants = RecipeVariants<typeof TooltipRecipe>;
