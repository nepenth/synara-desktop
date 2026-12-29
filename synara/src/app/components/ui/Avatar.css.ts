import { createVar, style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { color, config, DefaultReset, toRem } from '../../theme';

const avatarSizeVar = createVar();

const avatarBase = style([
  DefaultReset,
  {
    userSelect: 'none',
    display: 'inline-flex',
    justifyContent: 'center',
    alignItems: 'center',
    flexShrink: 0,
    width: avatarSizeVar,
    height: avatarSizeVar,
    overflow: 'hidden',
    position: 'relative',
    selectors: {
      '&:focus-visible': {
        outline: `2px solid ${color.Primary.Main}`,
        outlineOffset: toRem(2),
      },
      '&:disabled, &[aria-disabled=true]': {
        opacity: 0.45,
        cursor: 'not-allowed',
      },
    },
  },
]);

export const AvatarRecipe = recipe({
  base: avatarBase,
  variants: {
    size: {
      '200': { vars: { [avatarSizeVar]: '1.5rem' } },
      '300': { vars: { [avatarSizeVar]: '2.25rem' } },
      '400': { vars: { [avatarSizeVar]: '2.625rem' } },
      '500': { vars: { [avatarSizeVar]: '3.625rem' } },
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
    radii: '400',
  },
});

export const AvatarImage = style([
  DefaultReset,
  {
    objectFit: 'cover',
    width: '100%',
    height: '100%',
    borderRadius: 'inherit',
    position: 'absolute',
  },
]);

export const AvatarFallback = style([
  DefaultReset,
  {
    display: 'inline-flex',
    justifyContent: 'center',
    alignItems: 'center',
    width: '100%',
    height: '100%',
    borderRadius: 'inherit',
    position: 'absolute',
  },
]);

export type AvatarVariants = RecipeVariants<typeof AvatarRecipe>;
