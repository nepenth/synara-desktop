import React, { useCallback, useEffect, useRef, useState } from 'react';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { Box, Icon, Icons } from 'folds';

import * as depthCss from '../../styles/Depth.css';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { isLinuxOS, isMacOS } from '../../utils/user-agent';
import * as css from './DesktopTitleBar.css';
import { observeNativeMaximizedState } from './nativeMaximizedState';
import { appShortcutAction } from '../desktop-keyboard/appShortcuts';
import { announceBeforeQuit } from '../../utils/beforeQuit';
import { useTilingMode } from '../../hooks/useTilingMode';
import { IconButton } from '../../components/ui';

/**
 * True on borderless Linux desktop when not running under a tiling window
 * manager. Window controls dock into the unified 46px header row; switching
 * Tiling mode shows or hides them live.
 */
export function useDesktopTitleBarVisible(): boolean {
  const tiling = useTilingMode();
  return isSynaraDesktop() && isLinuxOS() && !tiling;
}

// Drawn on the folds 24-unit grid with the Cross icon's 1.5-unit line, and
// rendered through `Icon` so all three window controls share one size.
const MaximizeIconSrc = () => (
  <path
    fillRule="evenodd"
    clipRule="evenodd"
    d="M5 5H19V19H5V5ZM6.5 6.5V17.5H17.5V6.5H6.5Z"
    fill="currentColor"
  />
);

const RestoreIconSrc = () => (
  <path
    fillRule="evenodd"
    clipRule="evenodd"
    d="M8 5H19V16H16.5V14.5H17.5V6.5H9.5V7.5H8V5ZM5 8.5H15.5V19H5V8.5ZM6.5 10V17.5H14V10H6.5Z"
    fill="currentColor"
  />
);

/**
 * Tracks native macOS fullscreen state so headers keep a traffic-light safe
 * zone only while overlay traffic lights are actually visible.
 */
function useMacOsOverlaySafeZone(): void {
  const macDesktop = isSynaraDesktop() && isMacOS();
  useEffect(() => {
    const root = document.documentElement;
    if (!macDesktop) {
      root.removeAttribute('data-synara-macos-overlay');
      return undefined;
    }
    let active = true;
    const setOverlay = (fullscreen: boolean) => {
      if (!active) return;
      root.setAttribute('data-synara-macos-overlay', fullscreen ? 'false' : 'true');
    };
    setOverlay(false);
    const win = getCurrentWindow();
    const sync = () => {
      void win
        .isFullscreen()
        .then(setOverlay)
        .catch(() => setOverlay(false));
    };
    sync();
    let unlisten: (() => void) | undefined;
    void win
      .onResized(sync)
      .then((dispose) => {
        if (!active) dispose();
        else unlisten = dispose;
      })
      .catch(() => undefined);
    return () => {
      active = false;
      unlisten?.();
      root.removeAttribute('data-synara-macos-overlay');
    };
  }, [macDesktop]);
}

/**
 * True while the macOS overlay titlebar traffic lights are visible inside the
 * sidebar top band (windowed macOS desktop; false in fullscreen or other OSes).
 */
export function useMacOsOverlayActive(): boolean {
  const readActive = () =>
    typeof document !== 'undefined' &&
    document.documentElement.getAttribute('data-synara-macos-overlay') === 'true';

  const [active, setActive] = useState<boolean>(
    () => readActive() || (isSynaraDesktop() && isMacOS())
  );

  useEffect(() => {
    if (typeof document === 'undefined' || typeof MutationObserver === 'undefined') {
      return undefined;
    }
    const root = document.documentElement;
    const sync = () => setActive(readActive());
    sync();
    const observer = new MutationObserver(sync);
    observer.observe(root, { attributes: true, attributeFilter: ['data-synara-macos-overlay'] });
    return () => observer.disconnect();
  }, []);

  return active;
}

/**
 * Compact Minimize / Maximize / Close cluster docked inside the unified 46px
 * page header row on floating Linux desktop.
 */
export function WindowControlsCluster({ standalone }: { standalone?: boolean }) {
  const [maximized, setMaximized] = useState(false);
  const visible = useDesktopTitleBarVisible();
  const observation = useRef<ReturnType<typeof observeNativeMaximizedState> | undefined>(undefined);

  useEffect(() => {
    if (!visible) return undefined;
    const current = observeNativeMaximizedState(getCurrentWindow(), setMaximized);
    observation.current = current;
    return () => {
      current.dispose();
      observation.current = undefined;
    };
  }, [visible]);

  const toggleMaximize = useCallback(() => {
    const current = observation.current;
    void invokeDesktopWithAvailability<boolean>('desktop_window_toggle_maximize').then(() => {
      // Read current authority; the command result may predate another native resize.
      void current?.refresh();
    });
  }, []);

  if (!visible) return null;

  return (
    <Box
      shrink="No"
      alignItems="Center"
      gap="100"
      className={standalone ? undefined : css.ControlsCluster}
      data-synara-window-controls
    >
      <IconButton
        size="300"
        radii="300"
        aria-label="Minimize"
        title="Minimize"
        className={depthCss.quietInteractiveSurface}
        onClick={() => {
          void invokeDesktopWithAvailability('desktop_window_minimize');
        }}
      >
        <Icon size="100" src={Icons.Minus} />
      </IconButton>
      <IconButton
        size="300"
        radii="300"
        aria-label={maximized ? 'Restore' : 'Maximize'}
        title={maximized ? 'Restore' : 'Maximize'}
        className={depthCss.quietInteractiveSurface}
        onClick={toggleMaximize}
      >
        <Icon size="100" src={maximized ? RestoreIconSrc : MaximizeIconSrc} />
      </IconButton>
      <IconButton
        size="300"
        radii="300"
        aria-label="Close"
        title="Close"
        className={depthCss.quietInteractiveSurface}
        onClick={() => {
          void invokeDesktopWithAvailability('desktop_window_close');
        }}
      >
        <Icon size="100" src={Icons.Cross} />
      </IconButton>
    </Box>
  );
}

/**
 * Floating drag region + window controls for unauthenticated full-canvas routes
 * (Auth / Login) that do not render a `PageHeader`.
 */
export function AuthWindowChrome() {
  const visible = useDesktopTitleBarVisible();
  if (!visible) return null;
  return (
    <div className={css.AuthStrip} aria-label="Window title bar">
      <div className={css.AuthDragRegion} data-tauri-drag-region data-synara-window-drag />
      <div className={css.AuthControlsWrap}>
        <WindowControlsCluster standalone />
      </div>
    </div>
  );
}

/**
 * Root desktop window-chrome controller:
 * - Owns the Linux `Ctrl+Q` quit shortcut on every screen (including tiling mode and sign-in).
 * - Syncs macOS overlay traffic-light safe-zone state across windowed and fullscreen modes.
 * Visual window controls live inline inside the unified 46px header (`WindowControlsCluster`).
 */
export function DesktopTitleBar() {
  const linuxShell = isSynaraDesktop() && isLinuxOS();
  useMacOsOverlaySafeZone();

  useEffect(() => {
    if (!linuxShell) return undefined;
    const onKeyDown = (evt: KeyboardEvent) => {
      if (appShortcutAction(evt, { macOS: false, linux: true }) !== 'quit') return;
      evt.preventDefault();
      // Pending drafts are written before the shell is asked to exit.
      announceBeforeQuit();
      void invokeDesktopWithAvailability('desktop_quit');
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [linuxShell]);

  return null;
}
