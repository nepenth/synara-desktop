import { style } from '@vanilla-extract/css';
import { TRANSIENT_MOTION, transientTransition } from '../../utils/motion';

const { duration, easing } = TRANSIENT_MOTION.selection;

/**
 * Base of a sliding selection indicator: placed at the track's origin and
 * moved by the inline `transform`, `width` and `height` from
 * `useSlidingSelection`. Compose it with the look (fill, edge, radius). The
 * track must be `position: relative` and the options must sit above it.
 */
export const SelectionIndicator = style([
  {
    position: 'absolute',
    top: 0,
    left: 0,
    boxSizing: 'border-box',
    pointerEvents: 'none',
  },
  // Absolutely placed, so animating its size lays out nothing else.
  transientTransition(
    `transform ${duration}ms ${easing}, width ${duration}ms ${easing}, height ${duration}ms ${easing}`,
    '&[data-animate="true"]'
  ),
]);
