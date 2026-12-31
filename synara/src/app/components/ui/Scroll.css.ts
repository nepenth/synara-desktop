import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset } from '../../theme';

const trackVar = createVar();
const thumbVar = createVar();

const scrollBase = style([
  DefaultReset,
  {
    width: '100%',
    height: '100%',
    overflow: 'hidden',
    scrollbarColor: 'transparent transparent',
    selectors: {
      '&::-webkit-scrollbar-thumb': {
        backgroundColor: 'transparent',
        borderRadius: config.radii.Pill,
        minHeight: '2.1875rem',
      },
      '&::-webkit-scrollbar-track': {
        backgroundColor: 'transparent',
        borderRadius: config.radii.Pill,
      },
      '&::-webkit-scrollbar-corner': {
        backgroundColor: 'transparent',
      },
    },
  },
]);

export const ScrollRecipe = recipe({
  base: scrollBase,
  variants: {
    variant: {
      Background: {
        vars: {
          [trackVar]: color.Background.ContainerHover,
          [thumbVar]: color.Background.ContainerLine,
        },
      },
      Surface: {
        vars: {
          [trackVar]: color.Surface.ContainerHover,
          [thumbVar]: color.Surface.ContainerLine,
        },
      },
      SurfaceVariant: {
        vars: {
          [trackVar]: color.SurfaceVariant.ContainerHover,
          [thumbVar]: color.SurfaceVariant.ContainerLine,
        },
      },
      Primary: {
        vars: {
          [trackVar]: color.Primary.ContainerHover,
          [thumbVar]: color.Primary.ContainerLine,
        },
      },
      Secondary: {
        vars: {
          [trackVar]: color.Secondary.ContainerHover,
          [thumbVar]: color.Secondary.ContainerLine,
        },
      },
      Success: {
        vars: {
          [trackVar]: color.Success.ContainerHover,
          [thumbVar]: color.Success.ContainerLine,
        },
      },
      Warning: {
        vars: {
          [trackVar]: color.Warning.ContainerHover,
          [thumbVar]: color.Warning.ContainerLine,
        },
      },
      Critical: {
        vars: {
          [trackVar]: color.Critical.ContainerHover,
          [thumbVar]: color.Critical.ContainerLine,
        },
      },
    },
    visibility: {
      Always: {
        scrollbarColor: `${thumbVar} ${trackVar}`,
        selectors: {
          '&::-webkit-scrollbar-thumb': { backgroundColor: thumbVar },
          '&::-webkit-scrollbar-track': { backgroundColor: trackVar },
        },
      },
      Hover: {
        selectors: {
          '&:hover': { scrollbarColor: `${thumbVar} ${trackVar}` },
          '&:hover::-webkit-scrollbar-thumb': { backgroundColor: thumbVar },
          '&:hover::-webkit-scrollbar-track': { backgroundColor: trackVar },
        },
      },
    },
    hideTrack: {
      true: {
        vars: {
          [trackVar]: 'transparent',
        },
      },
      false: {},
    },
    size: {
      '0': {
        scrollbarWidth: 'none',
        selectors: {
          '&::-webkit-scrollbar': { display: 'none' },
        },
      },
      '300': {
        scrollbarWidth: 'thin',
        selectors: {
          '&::-webkit-scrollbar': { width: '0.5rem', height: '0.5rem' },
          '&::-webkit-scrollbar-thumb, &::-webkit-scrollbar-track': {
            border: '0.125rem solid transparent',
            backgroundClip: 'padding-box',
          },
        },
      },
      '400': {
        scrollbarWidth: 'auto',
        selectors: {
          '&::-webkit-scrollbar': { width: '1rem', height: '1rem' },
          '&::-webkit-scrollbar-thumb, &::-webkit-scrollbar-track': {
            border: '0.25rem solid transparent',
            backgroundClip: 'padding-box',
          },
        },
      },
    },
    direction: {
      Horizontal: { overflowX: 'scroll' },
      Vertical: { overflowY: 'scroll' },
      Both: { overflow: 'scroll' },
    },
  },
  compoundVariants: [
    {
      variants: { direction: 'Horizontal', size: '300' },
      style: { selectors: { "&[data-x-scrollbar-width='0']": { paddingBottom: '0.5rem' } } },
    },
    {
      variants: { direction: 'Horizontal', size: '400' },
      style: { selectors: { "&[data-x-scrollbar-width='0']": { paddingBottom: '1rem' } } },
    },
    {
      variants: { direction: 'Vertical', size: '300' },
      style: { selectors: { "&[data-y-scrollbar-width='0']": { paddingRight: '0.5rem' } } },
    },
    {
      variants: { direction: 'Vertical', size: '400' },
      style: { selectors: { "&[data-y-scrollbar-width='0']": { paddingRight: '1rem' } } },
    },
    {
      variants: { direction: 'Both', size: '300' },
      style: {
        selectors: {
          "&[data-x-scrollbar-width='0']": { paddingBottom: '0.5rem' },
          "&[data-y-scrollbar-width='0']": { paddingRight: '0.5rem' },
        },
      },
    },
    {
      variants: { direction: 'Both', size: '400' },
      style: {
        selectors: {
          "&[data-x-scrollbar-width='0']": { paddingBottom: '1rem' },
          "&[data-y-scrollbar-width='0']": { paddingRight: '1rem' },
        },
      },
    },
  ],
  defaultVariants: {
    variant: 'Surface',
    visibility: 'Always',
    hideTrack: false,
    size: '400',
    direction: 'Vertical',
  },
});

export type ScrollVariants = RecipeVariants<typeof ScrollRecipe>;
