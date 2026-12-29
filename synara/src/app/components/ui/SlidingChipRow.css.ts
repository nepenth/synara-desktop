import { globalStyle, style } from '@vanilla-extract/css';
import { color, config } from '../../theme';

export const Row = style({
  position: 'relative',
});

const chosen = '[aria-checked=true], [aria-pressed=true]';
const chosenChip = (prefix: string) =>
  chosen
    .split(', ')
    .map((attribute) => `${prefix} > :not(span)${attribute}`)
    .join(', ');

/** The chosen chip's look (folds `Chip`, Success, outlined, pill), drawn once and moved. */
export const Selection = style({
  display: 'none',
  borderRadius: config.radii.Pill,
  border: `${config.borderWidth.B300} solid ${color.Success.ContainerLine}`,
  backgroundColor: color.Success.Container,
  selectors: {
    [`${Row}[data-sliding=true] > &`]: { display: 'block' },
  },
});

// The chips sit above the selection, and the chosen one lets it show through.
globalStyle(`${Row} > :not(span)`, { position: 'relative' });
globalStyle(chosenChip(`${Row}[data-sliding=true]`), {
  backgroundColor: 'transparent',
  borderColor: 'transparent',
});
