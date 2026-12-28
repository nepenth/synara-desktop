import { useEffect, useState } from 'react';

/**
 * ADR 0006 five canonical responsive window size classes (measured in effective
 * zoomed CSS pixels). Additive companion to `useScreenSize.ts` so screens can
 * migrate incrementally without breaking existing 3-class consumers.
 */
export const WINDOW_SIZE_BREAKPOINTS = {
  medium: 600,
  expanded: 840,
  large: 1200,
  extraLarge: 1600,
} as const;

export enum WindowSizeClass {
  Compact = 'Compact',
  Medium = 'Medium',
  Expanded = 'Expanded',
  Large = 'Large',
  ExtraLarge = 'ExtraLarge',
}

export const getWindowSizeClass = (width: number): WindowSizeClass => {
  if (width >= WINDOW_SIZE_BREAKPOINTS.extraLarge) return WindowSizeClass.ExtraLarge;
  if (width >= WINDOW_SIZE_BREAKPOINTS.large) return WindowSizeClass.Large;
  if (width >= WINDOW_SIZE_BREAKPOINTS.expanded) return WindowSizeClass.Expanded;
  if (width >= WINDOW_SIZE_BREAKPOINTS.medium) return WindowSizeClass.Medium;
  return WindowSizeClass.Compact;
};

export const getZoomedWindowSizeClass = (width: number, zoom: number): WindowSizeClass =>
  getWindowSizeClass(Number.isFinite(zoom) && zoom > 0 ? width / zoom : width);

const createZoomProbe = (doc: Document): HTMLElement => {
  const probe = doc.createElement('div');
  probe.setAttribute('aria-hidden', 'true');
  probe.setAttribute('data-window-size-class-probe', '');
  probe.style.cssText =
    'position:fixed;top:0;left:0;width:1rem;height:0;overflow:hidden;visibility:hidden;pointer-events:none;font-size:medium;';
  doc.body.appendChild(probe);
  return probe;
};

const probeZoom = (probe: HTMLElement): number => {
  const rem = probe.getBoundingClientRect().width;
  const medium = parseFloat(getComputedStyle(probe).fontSize);
  return rem > 0 && medium > 0 ? rem / medium : 1;
};

export const useWindowSizeClass = (): WindowSizeClass => {
  const [sizeClass, setSizeClass] = useState<WindowSizeClass>(() =>
    getWindowSizeClass(document.body.clientWidth)
  );

  useEffect(() => {
    const probe = createZoomProbe(document);
    const update = () =>
      setSizeClass(getZoomedWindowSizeClass(document.body.clientWidth, probeZoom(probe)));
    const observer = new ResizeObserver(update);
    observer.observe(document.body);
    observer.observe(probe);
    update();
    return () => {
      observer.disconnect();
      probe.remove();
    };
  }, []);

  return sizeClass;
};
