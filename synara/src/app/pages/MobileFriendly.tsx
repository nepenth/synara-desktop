import { ReactNode } from 'react';
import { matchPath, useLocation } from 'react-router-dom';
import { ScreenSize, useScreenSizeContext } from '../hooks/useScreenSize';
import { usePageNavCollapsed } from '../components/page';

type MobileFriendlyPageNavProps = {
  /**
   * The pane's base path(s); Home serves both `/home/` and `/direct/` (NAV-12).
   * Inside a collapsible `PageRoot`, the pane stays mounted and collapses via
   * the room-list show/hide drawer at every width. Outside one, Mobile shows
   * the list only on these exact paths. `[]`: never.
   */
  path: string | readonly string[];
  children: ReactNode;
};
export function MobileFriendlyPageNav({ path, children }: MobileFriendlyPageNavProps) {
  const screenSize = useScreenSizeContext();
  const collapsed = usePageNavCollapsed();
  const { pathname } = useLocation();
  const paths: readonly string[] = typeof path === 'string' ? [path] : path;
  const exactPath = paths.some(
    (base) => matchPath({ path: base, caseSensitive: true, end: true }, pathname) !== null
  );

  if (collapsed !== undefined) {
    return children;
  }

  if (screenSize === ScreenSize.Mobile && !exactPath) {
    return null;
  }

  return children;
}
