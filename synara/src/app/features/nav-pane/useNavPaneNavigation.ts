import { useCallback } from 'react';
import { useNavigate } from 'react-router-dom';
import { useAtomValue } from 'jotai';
import { useNavToActivePathAtom } from '../../state/hooks/navToActivePath';
import {
  getHomePath,
  getInboxInvitesPath,
  getInboxLaterPath,
  getInboxNotificationsPath,
  getSpaceLobbyPath,
  getSpacePath,
  joinPathComponent,
} from '../../pages/pathUtils';
import { getCanonicalAliasOrRoomId } from '../../utils/matrix';
import { activityLandingPage } from './navBarBadges';

/**
 * Where Home, a space and Activity open: the scope's last place (the former
 * rail's rule), falling back to its default landing page.
 */
export const useNavPaneNavigation = () => {
  const navigate = useNavigate();
  const navToActivePath = useAtomValue(useNavToActivePathAtom());

  const openHome = useCallback(() => {
    const activePath = navToActivePath.get('home');
    if (activePath) {
      navigate(joinPathComponent(activePath));
      return;
    }
    navigate(getHomePath());
  }, [navigate, navToActivePath]);

  const openSpace = useCallback(
    (spaceId: string) => {
      const spacePath = getSpacePath(getCanonicalAliasOrRoomId(spaceId));
      const activePath = navToActivePath.get(spaceId);
      if (activePath && activePath.pathname.startsWith(spacePath)) {
        navigate(joinPathComponent(activePath));
        return;
      }
      navigate(getSpaceLobbyPath(getCanonicalAliasOrRoomId(spaceId)));
    },
    [navigate, navToActivePath]
  );

  const openActivity = useCallback(
    (inviteCount: number, laterActive: number) => {
      const activePath = navToActivePath.get('inbox');
      if (activePath) {
        navigate(joinPathComponent(activePath));
        return;
      }
      const page = activityLandingPage(inviteCount, laterActive);
      navigate(
        page === 'invites'
          ? getInboxInvitesPath()
          : page === 'later'
            ? getInboxLaterPath()
            : getInboxNotificationsPath()
      );
    },
    [navigate, navToActivePath]
  );

  return { openHome, openSpace, openActivity };
};
