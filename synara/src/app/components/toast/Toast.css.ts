import { style } from '@vanilla-extract/css';
import { config, toRem } from '../../theme';
import { floatingSurface } from '../../styles/Depth.css';

export const Toast = style([
  floatingSurface,
  {
    position: 'fixed',
    zIndex: config.zIndex.Max,
    display: 'inline-flex',
    alignItems: 'center',
    gap: config.space.S200,
    maxWidth: `min(${toRem(360)}, calc(100vw - ${toRem(24)}))`,
    minHeight: toRem(32),
    padding: `${config.space.S100} ${config.space.S300} ${config.space.S100} ${config.space.S200}`,
    borderRadius: config.radii.Pill,
    color: 'var(--synara-content-heading)',
    pointerEvents: 'none',
    // Hidden until it has been measured and placed; never animated at rest.
    visibility: 'hidden',
    selectors: {
      '&[data-placed="true"]': { visibility: 'visible' },
      '&[data-interactive="true"]': { pointerEvents: 'auto' },
    },
  },
]);

export const ToastText = style({
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
});
