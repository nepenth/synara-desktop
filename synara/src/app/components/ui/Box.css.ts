import { style } from '@vanilla-extract/css';
import { recipe, type RecipeVariants } from '@vanilla-extract/recipes';
import { config, DefaultReset } from '../../theme';

const boxBase = style([
  DefaultReset,
  {
    minWidth: 0,
    minHeight: 0,
  },
]);

export const BoxRecipe = recipe({
  base: boxBase,
  variants: {
    display: {
      Flex: { display: 'flex' },
      InlineFlex: { display: 'inline-flex' },
    },
    direction: {
      Inherit: { flexDirection: 'inherit' },
      Row: { flexDirection: 'row' },
      RowReverse: { flexDirection: 'row-reverse' },
      Column: { flexDirection: 'column' },
      ColumnReverse: { flexDirection: 'column-reverse' },
    },
    wrap: {
      Inherit: { flexWrap: 'inherit' },
      NoWrap: { flexWrap: 'nowrap' },
      Wrap: { flexWrap: 'wrap' },
      WrapReverse: { flexWrap: 'wrap-reverse' },
    },
    justifyContent: {
      Inherit: { justifyContent: 'inherit' },
      Start: { justifyContent: 'flex-start' },
      End: { justifyContent: 'flex-end' },
      Stretch: { justifyContent: 'stretch' },
      Center: { justifyContent: 'center' },
      Baseline: { justifyContent: 'baseline' },
      SpaceBetween: { justifyContent: 'space-between' },
      SpaceAround: { justifyContent: 'space-around' },
      SpaceEvenly: { justifyContent: 'space-evenly' },
    },
    justifyItems: {
      Inherit: { justifyItems: 'inherit' },
      Start: { justifyItems: 'start' },
      End: { justifyItems: 'end' },
      Stretch: { justifyItems: 'stretch' },
      Center: { justifyItems: 'center' },
      Baseline: { justifyItems: 'baseline' },
    },
    justifySelf: {
      Inherit: { justifySelf: 'inherit' },
      Start: { justifySelf: 'start' },
      End: { justifySelf: 'end' },
      Stretch: { justifySelf: 'stretch' },
      Center: { justifySelf: 'center' },
      Baseline: { justifySelf: 'baseline' },
    },
    alignContent: {
      Inherit: { alignContent: 'inherit' },
      Start: { alignContent: 'flex-start' },
      End: { alignContent: 'flex-end' },
      Stretch: { alignContent: 'stretch' },
      Center: { alignContent: 'center' },
      Baseline: { alignContent: 'baseline' },
      SpaceBetween: { alignContent: 'space-between' },
      SpaceAround: { alignContent: 'space-around' },
      SpaceEvenly: { alignContent: 'space-evenly' },
    },
    alignItems: {
      Inherit: { alignItems: 'inherit' },
      Start: { alignItems: 'flex-start' },
      End: { alignItems: 'flex-end' },
      Stretch: { alignItems: 'stretch' },
      Center: { alignItems: 'center' },
      Baseline: { alignItems: 'baseline' },
    },
    alignSelf: {
      Inherit: { alignSelf: 'inherit' },
      Start: { alignSelf: 'flex-start' },
      End: { alignSelf: 'flex-end' },
      Stretch: { alignSelf: 'stretch' },
      Center: { alignSelf: 'center' },
      Baseline: { alignSelf: 'baseline' },
    },
    gap: {
      '0': { gap: config.space.S0 },
      '100': { gap: config.space.S100 },
      '200': { gap: config.space.S200 },
      '300': { gap: config.space.S300 },
      '400': { gap: config.space.S400 },
      '500': { gap: config.space.S500 },
      '600': { gap: config.space.S600 },
      '700': { gap: config.space.S700 },
      Inherit: { gap: 'inherit' },
    },
    grow: {
      No: { flexGrow: 0 },
      Yes: { flexGrow: 1 },
    },
    shrink: {
      No: { flexShrink: 0 },
      Yes: { flexShrink: 1 },
    },
    basis: {
      No: { flexBasis: 0 },
      Yes: { flexBasis: 'auto' },
    },
  },
  defaultVariants: {
    display: 'Flex',
  },
});

export type BoxVariants = RecipeVariants<typeof BoxRecipe>;
