import { defaultRangeExtractor, useVirtualizer } from '@tanstack/react-virtual';
import { RefObject, useCallback, useLayoutEffect, useRef, useState } from 'react';

/** A list that is nowhere near the viewport mounts no rows. */
const NO_ROWS = (): number[] => [];

/**
 * Whether a list occupying `[listStart, listStart + listSize)` of a scroller's
 * content is within `margin` pixels of the part the scroller shows
 * (`[scrollTop, scrollTop + viewportSize)`). The margin is the overscan: rows
 * mount that far ahead of the viewport, as they do inside one list.
 */
export const isListNearViewport = (
  listStart: number,
  listSize: number,
  scrollTop: number,
  viewportSize: number,
  margin: number
): boolean =>
  listStart + listSize > scrollTop - margin && listStart < scrollTop + viewportSize + margin;

/**
 * Lists follow actions, filters, and category headers inside a shared
 * scroller. TanStack measures scroll offsets from that scroller, so account for
 * the list's actual origin before deciding which rows can be unmounted.
 *
 * TanStack always mounts some rows: for a list that is entirely outside the
 * viewport it clamps the range to the list's nearest edge and adds the
 * overscan. One list is not affected, but a pane of many sections would keep
 * the overscan (or more) mounted in every section that is scrolled away. A
 * list farther than the overscan from the viewport therefore mounts no rows,
 * and mounts them again as it comes within the overscan.
 *
 * `layoutKey`: by default the list re-reads its origin after every render,
 * because any render may have moved it. A caller that memoises its lists
 * passes a value that changes whenever the content before this list may have
 * changed size; the origin is then read when that value or the row count
 * changes, and (always) when the list or one of its ancestors resizes.
 */
export const useSharedScrollVirtualizer = (
  scrollRef: RefObject<HTMLDivElement | null>,
  count: number,
  getItemKey: (index: number) => string,
  overscan = 10,
  /** First-paint row height before rows are measured; room rows are 32px. */
  estimatedRowHeight = 40,
  layoutKey?: string
) => {
  const [listElement, listRef] = useState<HTMLDivElement | null>(null);
  const [scrollMargin, setScrollMargin] = useState(0);
  // False until the list has been placed, so a list that starts far from the
  // viewport never mounts rows it would drop again.
  const [near, setNear] = useState(false);
  const placement = useRef({ origin: 0, size: 0, viewportSize: 0 });
  const margin = overscan * estimatedRowHeight;

  const updateNear = useCallback(() => {
    const scroller = scrollRef.current;
    if (!scroller || !listElement) return;
    const { origin, size, viewportSize } = placement.current;
    const next = isListNearViewport(origin, size, scroller.scrollTop, viewportSize, margin);
    setNear((previous) => (previous === next ? previous : next));
  }, [listElement, margin, scrollRef]);

  const measureOrigin = useCallback(() => {
    const scroller = scrollRef.current;
    if (!scroller || !listElement) return;
    const origin =
      listElement.getBoundingClientRect().top -
      scroller.getBoundingClientRect().top -
      scroller.clientTop +
      scroller.scrollTop;
    setScrollMargin((previous) => (Math.abs(previous - origin) < 0.5 ? previous : origin));
    placement.current.origin = origin;
    placement.current.viewportSize = scroller.clientHeight;
    updateNear();
  }, [listElement, scrollRef, updateNear]);

  // Also measure after React changes categories or replaces the list's contents.
  const measureEveryRender = layoutKey === undefined;
  useLayoutEffect(() => {
    if (measureEveryRender) measureOrigin();
  });
  useLayoutEffect(() => {
    if (!measureEveryRender) measureOrigin();
  }, [measureEveryRender, measureOrigin, count, layoutKey]);
  useLayoutEffect(() => {
    const scroller = scrollRef.current;
    if (!scroller || !listElement) return undefined;
    const observer = new ResizeObserver(measureOrigin);
    // Ancestors resize when preceding favorites/header content or font metrics
    // change, even when the list and viewport retain their own dimensions.
    let element: HTMLElement | null = listElement;
    while (element) {
      observer.observe(element);
      if (element === scroller) break;
      element = element.parentElement;
    }
    // The list comes within reach of the viewport, or leaves it, by scrolling.
    scroller.addEventListener('scroll', updateNear, { passive: true });
    return () => {
      observer.disconnect();
      scroller.removeEventListener('scroll', updateNear);
    };
  }, [listElement, measureOrigin, scrollRef, updateNear]);

  const virtualizer = useVirtualizer({
    count,
    getScrollElement: () => scrollRef.current,
    getItemKey,
    estimateSize: () => estimatedRowHeight,
    overscan,
    scrollMargin,
    rangeExtractor: near ? defaultRangeExtractor : NO_ROWS,
  });

  // The list's own height changes with its row count and measured rows.
  const totalSize = virtualizer.getTotalSize();
  useLayoutEffect(() => {
    placement.current.size = totalSize;
    updateNear();
  }, [totalSize, updateNear]);

  return { virtualizer, listRef, scrollMargin };
};
