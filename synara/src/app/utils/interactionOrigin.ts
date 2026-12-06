/*
 * Where the user's last action happened: the button that was pressed, the
 * point that was right-clicked, or the element that had focus when a key
 * opened something. A menu grows out of it and a toast rises from it.
 *
 * It is recorded in capture-phase listeners, before the handler that opens
 * the menu runs, and read back a moment later. Nothing is stored but one
 * rectangle and a time.
 */

export type OriginRect = { left: number; top: number; width: number; height: number };

export type InteractionOrigin = { rect: OriginRect; at: number };

/** How long after an action its place still counts as the cause of what appears. */
export const INTERACTION_ORIGIN_MAX_AGE_MS = 1500;

/** Elements that open or do things; a press inside one counts as a press on it. */
const OPENER_SELECTOR =
  'button, a[href], [role="button"], [role="menuitem"], [role="menuitemradio"], [role="menuitemcheckbox"], [role="radio"], [role="tab"], [aria-haspopup]';

/** Keys that open a menu or act on the focused control. */
const ACTION_KEYS = new Set(['Enter', ' ', 'ArrowDown', 'ArrowUp', 'ContextMenu', 'F10']);

let last: InteractionOrigin | undefined;

const isEditable = (element: Element): boolean =>
  element instanceof HTMLInputElement ||
  element instanceof HTMLTextAreaElement ||
  (element instanceof HTMLElement && element.isContentEditable);

export const pointRect = (x: number, y: number): OriginRect => ({
  left: x,
  top: y,
  width: 0,
  height: 0,
});

const rectOf = (element: Element): OriginRect => {
  const { left, top, width, height } = element.getBoundingClientRect();
  return { left, top, width, height };
};

export const recordInteractionOrigin = (rect: OriginRect, at: number): void => {
  last = { rect, at };
};

/** The place of the last action, if it is recent enough to be the cause. */
export const recentInteractionOrigin = (
  now: number,
  maxAge: number = INTERACTION_ORIGIN_MAX_AGE_MS
): OriginRect | undefined => (last && now - last.at <= maxAge ? last.rect : undefined);

export const clearInteractionOrigin = (): void => {
  last = undefined;
};

/**
 * Starts recording on `target` (the document). Returns the function that
 * stops it. The listeners are passive and do one `closest()` and one
 * `getBoundingClientRect()` per press.
 */
export const installInteractionOrigin = (target: Document): (() => void) => {
  const onPointerDown = (event: PointerEvent) => {
    // A secondary press opens a context menu at the pointer, not at a control.
    const opener =
      event.button === 0 && event.target instanceof Element
        ? event.target.closest(OPENER_SELECTOR)
        : null;
    recordInteractionOrigin(
      opener ? rectOf(opener) : pointRect(event.clientX, event.clientY),
      performance.now()
    );
  };
  const onContextMenu = (event: MouseEvent) => {
    // The keyboard's context-menu key reports no pointer position.
    if (event.clientX === 0 && event.clientY === 0) return;
    recordInteractionOrigin(pointRect(event.clientX, event.clientY), performance.now());
  };
  const onKeyDown = (event: KeyboardEvent) => {
    if (!ACTION_KEYS.has(event.key)) return;
    const focused = target.activeElement;
    if (!focused || focused === target.body) return;
    // Typing must not pay for a layout read on every space and Enter.
    if (isEditable(focused)) return;
    recordInteractionOrigin(rectOf(focused), performance.now());
  };

  const options = { capture: true, passive: true } as const;
  target.addEventListener('pointerdown', onPointerDown, options);
  target.addEventListener('contextmenu', onContextMenu, options);
  target.addEventListener('keydown', onKeyDown, options);
  return () => {
    target.removeEventListener('pointerdown', onPointerDown, options);
    target.removeEventListener('contextmenu', onContextMenu, options);
    target.removeEventListener('keydown', onKeyDown, options);
    clearInteractionOrigin();
  };
};
