import { useEffect } from 'react';
import { isSynaraDesktop, listen } from './desktop';

/** Emitted by the desktop shell (`src-tauri/src/desktop.rs::navigate_main_window`). */
export const NATIVE_DESKTOP_NAVIGATE_EVENT = 'synara://navigate';

/** Accepts only app-internal routes starting with a single `/`. */
export const normalizeNativeNavigateRoute = (route: unknown): string | undefined => {
  if (typeof route !== 'string') return undefined;
  const trimmed = route.trim().replace(/^#/, '');
  if (!trimmed.startsWith('/') || trimmed.startsWith('//')) return undefined;
  return trimmed;
};

export const applyNativeNavigateRoute = (
  route: unknown,
  loc: Pick<Location, 'hash'> = window.location
): boolean => {
  const normalized = normalizeNativeNavigateRoute(route);
  if (!normalized) return false;
  loc.hash = `#${normalized}`;
  return true;
};

/** Listens for shell-initiated navigation (`synara://navigate`) without `window.eval`. */
export function useNativeDesktopNavigate(): void {
  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let unlisten: (() => void | Promise<void>) | undefined;
    let disposed = false;
    void listen<string>(NATIVE_DESKTOP_NAVIGATE_EVENT, (event) => {
      applyNativeNavigateRoute(event.payload);
    })
      .then((unsubscribe) => {
        if (disposed) {
          void unsubscribe?.();
          return;
        }
        unlisten = unsubscribe;
      })
      .catch(() => undefined);
    return () => {
      disposed = true;
      void unlisten?.();
    };
  }, []);
}
