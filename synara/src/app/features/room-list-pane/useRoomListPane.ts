import { useCallback, useEffect, useLayoutEffect, useRef } from 'react';
import { atom, useAtom, useAtomValue, useSetAtom } from 'jotai';
import { useSetting } from '../../state/hooks/settings';
import { desktopPlatformSettingsAtom } from '../../state/settings';
import {
  ROOM_LIST_CURRENT_ROW,
  ROOM_LIST_PANE_ID,
  ROOM_LIST_TOGGLE_ID,
  isRoomListHidden,
  roomListFocusTarget,
} from './roomListPane';

/** The user's choice: the list is hidden (saved per device). */
export const useRoomListCollapsed = () =>
  useSetting(desktopPlatformSettingsAtom, 'roomListCollapsed');

/**
 * The list is hidden for now by the app, not by the user: at Tablet width a
 * thread pane hides it to make room (L2). Never saved; the user's own show or
 * hide clears it.
 */
const roomListAutoHiddenAtom = atom(false);

/** Whether the active collapsible `PageRoot` is currently narrow (<= 750px). */
const roomListNarrowModeAtom = atom(false);

/**
 * On narrow windows (<= 750px), the room list auto-hides just like clicking
 * "Hide room list" and opens as an ephemeral slide-over drawer when shown.
 */
const roomListNarrowHiddenAtom = atom(true);

/** Hidden by the user's choice, by Tablet auto-hide, or by narrow window width. */
export const useRoomListHidden = (narrowOverride?: boolean): boolean => {
  const [savedCollapsed] = useRoomListCollapsed();
  const autoHidden = useAtomValue(roomListAutoHiddenAtom);
  const narrowAtom = useAtomValue(roomListNarrowModeAtom);
  const narrowHidden = useAtomValue(roomListNarrowHiddenAtom);
  const narrow = narrowOverride ?? narrowAtom;
  return isRoomListHidden({ savedCollapsed, autoHidden, narrow, narrowHidden });
};

/**
 * Tracks whether the active collapsible `PageRoot` is narrow (<= 750px).
 * Entering narrow width automatically hides the room list without overwriting
 * the user's persisted desktop/tablet collapse preference.
 */
export const useNarrowRoomListMode = (narrow: boolean) => {
  const setNarrowMode = useSetAtom(roomListNarrowModeAtom);
  const setNarrowHidden = useSetAtom(roomListNarrowHiddenAtom);
  useLayoutEffect(() => {
    setNarrowMode(narrow);
    if (narrow) setNarrowHidden(true);
  }, [narrow, setNarrowHidden, setNarrowMode]);
};

/**
 * While `active`, hide a shown list for the time being and show it again
 * afterwards. A list the user hid stays theirs (nothing to restore), and a
 * list the user shows or hides meanwhile keeps their choice.
 */
export const useAutoHideRoomList = (active: boolean) => {
  const [collapsed] = useRoomListCollapsed();
  const setAutoHidden = useSetAtom(roomListAutoHiddenAtom);
  const collapsedRef = useRef(collapsed);
  collapsedRef.current = collapsed;
  useEffect(() => {
    if (!active || collapsedRef.current) return undefined;
    setAutoHidden(true);
    return () => setAutoHidden(false);
  }, [active, setAutoHidden]);
};

const isEditable = (element: Element | null): boolean =>
  element instanceof HTMLElement &&
  (element.isContentEditable || element.tagName === 'INPUT' || element.tagName === 'TEXTAREA');

const focusRoomListToggle = (framesLeft = 10) =>
  requestAnimationFrame(() => {
    const toggle = document.getElementById(ROOM_LIST_TOGGLE_ID);
    if (toggle) toggle.focus();
    else if (framesLeft > 0) focusRoomListToggle(framesLeft - 1);
  });

/** Close the narrow slide-over room list drawer without changing the saved preference. */
export const useDismissNarrowRoomList = () => {
  const setNarrowHidden = useSetAtom(roomListNarrowHiddenAtom);
  return useCallback(() => {
    const pane = document.getElementById(ROOM_LIST_PANE_ID);
    const focusWasInPane = !!pane?.contains(document.activeElement);
    setNarrowHidden(true);
    if (focusWasInPane) focusRoomListToggle();
  }, [setNarrowHidden]);
};

/**
 * Hide or show the room list. `revealFocus` (the shortcut) moves focus into
 * the list it shows, unless the user is typing: the composer keeps it.
 */
export const useToggleRoomList = () => {
  const [savedCollapsed, setCollapsed] = useRoomListCollapsed();
  const [autoHidden, setAutoHidden] = useAtom(roomListAutoHiddenAtom);
  const narrow = useAtomValue(roomListNarrowModeAtom);
  const [narrowHidden, setNarrowHidden] = useAtom(roomListNarrowHiddenAtom);
  const collapsed = isRoomListHidden({ savedCollapsed, autoHidden, narrow, narrowHidden });

  return useCallback(
    (options: { revealFocus?: boolean } = {}) => {
      const pane = document.getElementById(ROOM_LIST_PANE_ID);
      if (!collapsed) {
        // The hidden pane is inert, which would drop focus to <body>: hand it
        // to the page header's "Show room list" button, which mounts with the
        // hidden state.
        const focusWasInPane = !!pane?.contains(document.activeElement);
        if (narrow) setNarrowHidden(true);
        else setCollapsed(true);
        if (focusWasInPane) focusRoomListToggle();
        return;
      }
      // Showing it on narrow windows opens the ephemeral drawer; on wider
      // windows it is the user's saved choice, also over an automatic hide.
      if (narrow) {
        setNarrowHidden(false);
      } else {
        setAutoHidden(false);
        setCollapsed(false);
      }
      if (!options.revealFocus || !pane || isEditable(document.activeElement)) return;
      // Focus once React has dropped `inert` (an inert element ignores
      // focus) and the open room's row is back: at zero width the list's
      // virtualizer renders no rows, so for a few frames only the search
      // field exists. Fall back to it when no room row appears.
      const focusWhenShown = (framesLeft: number) =>
        requestAnimationFrame(() => {
          const current = pane.querySelector<HTMLElement>(ROOM_LIST_CURRENT_ROW);
          if (pane.hasAttribute('inert') || (!current && framesLeft > 0)) {
            if (framesLeft > 0) focusWhenShown(framesLeft - 1);
            return;
          }
          (current ?? roomListFocusTarget(pane))?.focus();
        });
      focusWhenShown(20);
    },
    [collapsed, narrow, setAutoHidden, setCollapsed, setNarrowHidden]
  );
};
