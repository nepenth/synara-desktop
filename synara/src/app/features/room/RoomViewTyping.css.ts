import { keyframes, style } from '@vanilla-extract/css';
import { DefaultReset, color, config } from '../../theme';

const SlideUpAnime = keyframes({
  from: {
    transform: 'translateY(100%)',
  },
  to: {
    transform: 'translateY(0)',
  },
});

export const RoomViewTypingSlot = style({
  overflow: 'hidden',
  width: '100%',
  flexShrink: 0,
});

export const RoomViewTyping = style([
  DefaultReset,
  {
    padding: `0 ${config.space.S500}`,
    width: '100%',
    backgroundColor: color.Surface.Container,
    color: color.Surface.OnContainer,
    animation: `${SlideUpAnime} 100ms ease-in-out`,
    '@media': {
      '(prefers-reduced-motion: reduce)': {
        animation: 'none',
      },
    },
  },
]);
export const TypingText = style({
  flexGrow: 1,
});
