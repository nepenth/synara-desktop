import type { OriginRect } from '../../utils/interactionOrigin';

export type Size = { width: number; height: number };

export type ToastPlacement = {
  /** Resting position of the toast's top-left corner, in viewport pixels. */
  left: number;
  top: number;
  /** Pixels the toast travels to its resting place: positive starts lower, negative higher. */
  travel: number;
  /** Transform origin in pixels from the toast's top-left corner: the point nearest its cause. */
  originX: number;
  originY: number;
};

/** Space kept between the toast and the window's edges. */
export const TOAST_EDGE_MARGIN = 12;
/** Space between the toast and the control it rose from. */
export const TOAST_ORIGIN_GAP = 10;
/** Distance from the bottom of the window when the toast has no cause on screen. */
export const TOAST_BOTTOM_OFFSET = 32;
/** How far it rises. */
export const TOAST_TRAVEL = 14;

const clamp = (value: number, min: number, max: number) =>
  Math.min(Math.max(min, max), Math.max(min, value));

/**
 * Where a toast rests and where it comes from. With a cause it sits just
 * above it (below when there is no room above), centred on it and kept
 * inside the window, and it rises out of the cause. Without one it comes up
 * at the bottom centre of the window.
 */
export const toastPlacement = (
  origin: OriginRect | undefined,
  toast: Size,
  viewport: Size
): ToastPlacement => {
  const maxLeft = viewport.width - toast.width - TOAST_EDGE_MARGIN;
  const maxTop = viewport.height - toast.height - TOAST_EDGE_MARGIN;
  if (!origin) {
    return {
      left: clamp((viewport.width - toast.width) / 2, TOAST_EDGE_MARGIN, maxLeft),
      top: clamp(viewport.height - toast.height - TOAST_BOTTOM_OFFSET, TOAST_EDGE_MARGIN, maxTop),
      travel: TOAST_TRAVEL,
      originX: toast.width / 2,
      originY: toast.height,
    };
  }
  const centreX = origin.left + origin.width / 2;
  const left = clamp(centreX - toast.width / 2, TOAST_EDGE_MARGIN, maxLeft);
  const above = origin.top - TOAST_ORIGIN_GAP - toast.height;
  const fitsAbove = above >= TOAST_EDGE_MARGIN;
  const top = clamp(
    fitsAbove ? above : origin.top + origin.height + TOAST_ORIGIN_GAP,
    TOAST_EDGE_MARGIN,
    maxTop
  );
  return {
    left,
    top,
    travel: fitsAbove ? TOAST_TRAVEL : -TOAST_TRAVEL,
    originX: clamp(centreX - left, 0, toast.width),
    originY: fitsAbove ? toast.height : 0,
  };
};
