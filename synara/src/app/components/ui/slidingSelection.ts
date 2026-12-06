import { CSSProperties, RefObject, useLayoutEffect, useRef, useState } from 'react';

/*
 * A selection that slides. The selected look (fill, edge) is drawn by one
 * absolutely placed element, the indicator, that sits behind the options and
 * is moved to the selected option's box. When the selection changes it
 * travels there with a CSS transition; on first paint, and when the layout
 * changes under it (a resize, a label that grows), it is placed without one.
 */

export type Box = { left: number; top: number; width: number; height: number };

export type SelectionBox = { x: number; y: number; width: number; height: number };

/** Options that are currently chosen, in the ARIA forms the app uses. */
export const SELECTED_OPTION_SELECTOR =
  '[aria-pressed="true"], [aria-checked="true"], [aria-selected="true"]';

const round = (value: number) => Math.round(value * 100) / 100;

/**
 * The selected option's box in the track's padding box, which is where an
 * absolutely placed child at `top: 0; left: 0` starts. `border` is the
 * track's own border width on the left and top.
 */
export const selectionBoxWithin = (
  track: Box,
  selected: Box,
  border: { left: number; top: number } = { left: 0, top: 0 }
): SelectionBox | undefined => {
  if (selected.width <= 0 || selected.height <= 0) return undefined;
  return {
    x: round(selected.left - track.left - border.left),
    y: round(selected.top - track.top - border.top),
    width: round(selected.width),
    height: round(selected.height),
  };
};

export const sameSelectionBox = (a: SelectionBox | undefined, b: SelectionBox | undefined) =>
  a === b ||
  (!!a && !!b && a.x === b.x && a.y === b.y && a.width === b.width && a.height === b.height);

/** Whether a move is the user's choice (slide) or the layout shifting (jump). */
export const slidesFor = <T>(previous: T | undefined, next: T, measuredBefore: boolean): boolean =>
  measuredBefore && previous !== undefined && previous !== next;

export const selectionIndicatorStyle = (box: SelectionBox): CSSProperties => ({
  width: box.width,
  height: box.height,
  transform: `translate(${box.x}px, ${box.y}px)`,
});

export type SlidingSelection<T extends HTMLElement> = {
  /** Put on the element that holds the options and the indicator. */
  trackRef: RefObject<T | null>;
  /** True once the selected option has been measured: the indicator draws the selection. */
  active: boolean;
  /** Spread on the indicator element. */
  indicatorProps: {
    'aria-hidden': true;
    'data-animate': 'true' | 'false';
    style: CSSProperties | undefined;
  };
};

/**
 * Measures the selected option of the track and keeps the indicator on it.
 * `value` is what is selected; a change of it is the only thing that slides.
 */
export function useSlidingSelection<T extends HTMLElement, V>(value: V): SlidingSelection<T> {
  const trackRef = useRef<T | null>(null);
  const [box, setBox] = useState<SelectionBox>();
  const [animate, setAnimate] = useState(false);
  const boxRef = useRef<SelectionBox | undefined>(undefined);
  const valueRef = useRef<V | undefined>(undefined);

  useLayoutEffect(() => {
    const track = trackRef.current;
    if (!track) return undefined;

    const measure = (slide: boolean) => {
      const selected = track.querySelector(SELECTED_OPTION_SELECTOR);
      const next = selected
        ? selectionBoxWithin(track.getBoundingClientRect(), selected.getBoundingClientRect(), {
            left: track.clientLeft,
            top: track.clientTop,
          })
        : undefined;
      if (sameSelectionBox(boxRef.current, next)) return;
      boxRef.current = next;
      setAnimate(slide && next !== undefined);
      setBox(next);
    };

    measure(slidesFor(valueRef.current, value, boxRef.current !== undefined));
    valueRef.current = value;

    if (typeof ResizeObserver === 'undefined') return undefined;
    // The track and its options: a label that changes width moves the
    // selection without the track changing size.
    const observer = new ResizeObserver(() => measure(false));
    observer.observe(track);
    Array.from(track.children).forEach((child) => observer.observe(child));
    return () => observer.disconnect();
  }, [value]);

  return {
    trackRef,
    active: box !== undefined,
    indicatorProps: {
      'aria-hidden': true,
      'data-animate': animate ? 'true' : 'false',
      style: box ? selectionIndicatorStyle(box) : undefined,
    },
  };
}
