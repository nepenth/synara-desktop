import { keyframes, style } from '@vanilla-extract/css';
import { color, config, DefaultReset } from '../../theme';

const fadeIn = keyframes({
  '0%': { opacity: 0 },
  '100%': { opacity: 1 },
});

export const Overlay = style([
  DefaultReset,
  {
    position: 'absolute',
    top: 0,
    right: 0,
    bottom: 0,
    left: 0,
    zIndex: config.zIndex.Max,
  },
]);

export const OverlayBackdrop = style([
  DefaultReset,
  {
    position: 'absolute',
    top: 0,
    right: 0,
    bottom: 0,
    left: 0,
    zIndex: -1,
    backgroundColor: color.Other.Overlay,
    opacity: 1,
    animationName: fadeIn,
    animationDuration: '100ms',
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        animation: 'none',
      },
    },
  },
]);

export const OverlayCenter = style([
  DefaultReset,
  {
    height: '100%',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'center',
  },
]);
