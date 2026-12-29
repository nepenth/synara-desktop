import { OriginRect, recentInteractionOrigin } from './interactionOrigin';
import {
  FOLDS_POP_OUT_CLASS,
  FOLDS_POP_OUT_CONTAINER_CLASS,
  TRANSIENT_MOTION,
  transientMotionAllowed,
} from './motion';

/*
 * Menus and popovers grow out of the control that opened them.
 *
 * Every menu in the app is a folds `PopOut`: a layer appended to the portal
 * container, holding one fixed box placed beside the opener. This watches the
 * portal container for a new layer and plays one short scale-and-fade on its
 * box, with the transform origin at the point of the box nearest the opener,
 * so the box unfolds from the button instead of appearing whole.
 *
 * Closing is instant: folds unmounts the box at once and there is nothing
 * left to animate.
 */

export type BoxRect = { left: number; top: number; width: number; height: number };

const clamp = (value: number, min: number, max: number) => Math.min(max, Math.max(min, value));

/**
 * The transform origin, in pixels from the box's top-left corner: the point
 * of the box closest to the opener's centre. Without an opener it is the
 * middle of the top edge.
 */
export const popOutTransformOrigin = (
  box: BoxRect,
  opener: OriginRect | undefined
): { x: number; y: number } => {
  if (!opener) return { x: box.width / 2, y: 0 };
  const centreX = opener.left + opener.width / 2;
  const centreY = opener.top + opener.height / 2;
  return {
    x: clamp(centreX - box.left, 0, box.width),
    y: clamp(centreY - box.top, 0, box.height),
  };
};

/** Start scale: a small box barely moves, a large one must not lurch. */
export const popOutStartScale = (box: BoxRect): number => {
  const longest = Math.max(box.width, box.height);
  // 0.86 up to 160 px, easing to 0.96 at 640 px and beyond.
  return Number((0.86 + clamp((longest - 160) / 480, 0, 1) * 0.1).toFixed(3));
};

const growFrom = (box: HTMLElement, opener: OriginRect | undefined): void => {
  const rect = box.getBoundingClientRect();
  if (rect.width === 0 || rect.height === 0) return;
  const origin = popOutTransformOrigin(rect, opener);
  const scale = popOutStartScale(rect);
  box.animate(
    [
      {
        transformOrigin: `${origin.x}px ${origin.y}px`,
        transform: `scale(${scale})`,
        opacity: 0,
      },
      { transformOrigin: `${origin.x}px ${origin.y}px`, transform: 'none', opacity: 1 },
    ],
    { duration: TRANSIENT_MOTION.popOut.duration, easing: TRANSIENT_MOTION.popOut.easing }
  );
};

/**
 * Starts watching `portal` for folds pop-outs. Returns the function that
 * stops it. Only the portal's own child list is observed, so nothing in the
 * app's tree (the timeline, the room list) reaches this callback.
 */
export const installPopOutMotion = (portal: Element): (() => void) => {
  if (typeof MutationObserver === 'undefined') return () => undefined;
  const observer = new MutationObserver((records) => {
    if (!transientMotionAllowed()) return;
    const opener = recentInteractionOrigin(performance.now());
    records.forEach((record) => {
      record.addedNodes.forEach((node) => {
        if (
          !(node instanceof HTMLElement) ||
          (!node.hasAttribute('data-pop-out') && !node.classList.contains(FOLDS_POP_OUT_CLASS))
        ) {
          return;
        }
        const box = node.querySelector<HTMLElement>(
          `:scope > [data-pop-out-container], :scope > .${FOLDS_POP_OUT_CONTAINER_CLASS}`
        );
        // The observer runs after React's layout effects, so the box is already placed.
        if (box && typeof box.animate === 'function') growFrom(box, opener);
      });
    });
  });
  observer.observe(portal, { childList: true });
  return () => observer.disconnect();
};
