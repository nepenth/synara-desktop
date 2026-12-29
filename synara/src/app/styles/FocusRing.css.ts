import { globalStyle } from '@vanilla-extract/css';
import { Disabled, color, config } from '../theme';

/**
 * App-wide focus indicators for Synara text fields. Fields that carry the
 * shared `Disabled` hook receive a 2px Primary.Main `:focus-visible` outline
 * that reaches 3:1 on every surface and survives forced-colors mode.
 */
const fieldFocusRing = {
  outline: `${config.borderWidth.B500} solid ${color.Primary.Main}`,
  outlineOffset: `calc(-1 * ${config.borderWidth.B500})`,
};

// folds Input: the <input> sits directly inside the bordered field. Checkboxes
// and radios share the class but draw the folds focus ring themselves.
globalStyle(
  `div:has(> input.${Disabled}:not([type=checkbox]):not([type=radio]):focus-visible)`,
  fieldFocusRing
);

// folds TextArea is the bordered <textarea> itself.
globalStyle(`textarea.${Disabled}:focus-visible`, fieldFocusRing);

// Keyboard-focusable split/panel resize separators always draw a crisp 2px Primary ring.
globalStyle(`[role="separator"]:focus-visible`, {
  outline: `${config.borderWidth.B500} solid ${color.Primary.Main}`,
  outlineOffset: '-2px',
});
