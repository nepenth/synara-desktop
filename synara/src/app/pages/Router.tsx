import React from 'react';
import { Box, Text } from 'folds';
import {
  Outlet,
  Route,
  createBrowserRouter,
  createHashRouter,
  createRoutesFromElements,
  redirect,
  useNavigate,
  useParams,
  useSearchParams,
} from 'react-router-dom';

import { ClientConfig } from '../hooks/useClientConfig';
import { AuthLayout, Login, Register, ResetPassword } from './auth';
import {
  DIRECT_PATH,
  EXPLORE_PATH,
  HOME_PATH,
  LOGIN_PATH,
  INBOX_PATH,
  REGISTER_PATH,
  RESET_PASSWORD_PATH,
  SETTINGS_PAGE_PATH,
  SETTINGS_PATH,
  SPACE_PATH,
  _CREATE_PATH,
  _FEATURED_PATH,
  _INVITES_PATH,
  _JOIN_PATH,
  _LATER_PATH,
  _LOBBY_PATH,
  _NOTIFICATIONS_PATH,
  _ROOM_PATH,
  _ROOM_THREAD_PATH,
  _SEARCH_PATH,
  _SERVER_PATH,
  CREATE_PATH,
  APPROVALS_PATH,
} from './paths';
import {
  getAppPathFromHref,
  getExploreFeaturedPath,
  getHomePath,
  getInboxNotificationsPath,
  getLoginPath,
  getOriginBaseUrl,
  getSpaceLobbyPath,
} from './pathUtils';
import { ClientBindAtoms, ClientLayout, ClientRoot } from './client';
import { Home, HomeJoin, HomeRouteRoomProvider, HomeSearch } from './client/home';
import { DirectCreate, DirectRouteRoomProvider } from './client/direct';
import { RouteSpaceProvider, Space, SpaceRouteRoomProvider, SpaceSearch } from './client/space';
import { Explore, FeaturedRooms, PublicRooms } from './client/explore';
import { Notifications, Inbox, Invites, Later } from './client/inbox';
import { setAfterLoginRedirectPath } from './afterLoginRedirectPath';
import { Room } from '../features/room';
import { Lobby } from '../features/lobby';
import { WelcomePage } from './client/WelcomePage';
import { PageRoot } from '../components/page';
import { MobileFriendlyPageNav } from './MobileFriendly';
import { ClientInitStorageAtom } from './client/ClientInitStorageAtom';
import { ClientNonUIFeatures } from './client/ClientNonUIFeatures';
import { AuthRouteThemeManager, UnAuthRouteThemeManager } from './ThemeManager';
import { NativeVerificationInboxRenderer } from '../features/verification/NativeDeviceVerification';
import { DeviceVerificationPromptRenderer } from '../features/cross-signing/DeviceVerificationPrompt';
import { RoomSettingsRenderer } from '../features/room-settings';
import { ClientRoomsNotificationPreferences } from './client/ClientRoomsNotificationPreferences';
import { SpaceSettingsRenderer } from '../features/space-settings';
import { UserRoomProfileRenderer } from '../components/UserRoomProfileRenderer';
import { CreateRoomModalRenderer } from '../features/create-room';
import { HomeCreateRoom } from './client/home/CreateRoom';
import { Create } from './client/create';
import { CreateSpaceModalRenderer } from '../features/create-space';
import { SearchModalRenderer } from '../features/search';
import { getActiveSession } from '../state/sessionBootstrap';
import { AppSettingsRenderer, Settings } from '../features/settings';
import { NavBottomBarHost } from '../features/nav-pane/NavBottomBarSlot';
import { WhatsNewHost } from '../features/whats-new/WhatsNewCard';
import { settingsPageFromSlug } from '../features/settings/settingsPages';
import { SettingsModal } from '../components/settings-layout';
import { RouteError } from './RouteError';
import { ApprovalInboxProvider } from '../features/approvals/ApprovalInboxProvider';
import { Approvals } from '../features/approvals/Approvals';
import { lastActiveRoomPath, readStoredActivePaths } from './client/lastActiveRoomPath';
import { Button } from '../components/ui';

/**
 * Home and Direct index routes reopen the scope's last room (NAV-1). Only a
 * brand-new account, or a scope without a remembered room, sees Welcome.
 * Home is one list of rooms and DMs (NAV-12), so its last place may be a DM.
 */
const lastRoomLoader =
  (navId: 'home' | 'direct', basePath: string | string[], utility: string[]) => () => {
    const session = getActiveSession();
    if (!session) return null;
    const target = lastActiveRoomPath(
      readStoredActivePaths(session.userId),
      navId,
      basePath,
      utility
    );
    return target ? redirect(target) : null;
  };

/**
 * `/settings/` opens on the last page viewed; `/settings/<page>/` opens that
 * page, and `?setting=<row title>` also scrolls to and highlights the row.
 */
function SettingsRoute() {
  const navigate = useNavigate();
  const { page } = useParams();
  const [searchParams] = useSearchParams();
  const closeSettings = () => {
    if (typeof window !== 'undefined' && window.history.state?.idx > 0) {
      navigate(-1);
    } else {
      navigate(getHomePath());
    }
  };
  const initialPage = settingsPageFromSlug(page);
  const initialSetting = searchParams.get('setting') ?? undefined;

  return (
    <SettingsModal requestClose={closeSettings}>
      <Settings
        key={`${page ?? ''}:${initialSetting ?? ''}`}
        initialPage={initialPage}
        initialSetting={initialSetting}
        requestClose={closeSettings}
      />
    </SettingsModal>
  );
}

export const createRouter = (clientConfig: ClientConfig) => {
  const { hashRouter } = clientConfig;

  const routes = createRoutesFromElements(
    <Route errorElement={<RouteError />}>
      <Route
        index
        loader={() => {
          if (getActiveSession()) return redirect(getHomePath());
          const afterLoginPath = getAppPathFromHref(getOriginBaseUrl(), window.location.href);
          if (afterLoginPath) setAfterLoginRedirectPath(afterLoginPath);
          return redirect(getLoginPath());
        }}
      />
      <Route
        loader={() => {
          if (getActiveSession()) {
            return redirect(getHomePath());
          }

          return null;
        }}
        element={
          <>
            <AuthLayout />
            <UnAuthRouteThemeManager />
          </>
        }
      >
        <Route path={LOGIN_PATH} element={<Login />} />
        <Route path={REGISTER_PATH} element={<Register />} />
        <Route path={RESET_PASSWORD_PATH} element={<ResetPassword />} />
      </Route>

      <Route
        loader={() => {
          const session = getActiveSession();
          if (!session) {
            const afterLoginPath = getAppPathFromHref(
              getOriginBaseUrl(hashRouter),
              window.location.href
            );
            if (afterLoginPath) setAfterLoginRedirectPath(afterLoginPath);
            return redirect(getLoginPath());
          }
          return null;
        }}
        element={
          <AuthRouteThemeManager>
            <ClientRoot>
              <ClientInitStorageAtom>
                <ClientRoomsNotificationPreferences>
                  <ClientBindAtoms>
                    <ApprovalInboxProvider>
                      <ClientNonUIFeatures>
                        <ClientLayout>
                          <Outlet />
                          {/* "What's new" after an update, in the shell's corner. */}
                          <WhatsNewHost />
                        </ClientLayout>
                        <SearchModalRenderer />
                        <UserRoomProfileRenderer />
                        <CreateRoomModalRenderer />
                        <CreateSpaceModalRenderer />
                        {/* The bottom bar lives here, for the whole signed-in shell, and is
                            placed into each pane's list column by NavBottomBarSlot. */}
                        <NavBottomBarHost />
                        <AppSettingsRenderer />
                        <RoomSettingsRenderer />
                        <SpaceSettingsRenderer />
                        <NativeVerificationInboxRenderer />
                        <DeviceVerificationPromptRenderer />
                      </ClientNonUIFeatures>
                    </ApprovalInboxProvider>
                  </ClientBindAtoms>
                </ClientRoomsNotificationPreferences>
              </ClientInitStorageAtom>
            </ClientRoot>
          </AuthRouteThemeManager>
        }
      >
        <Route path={SETTINGS_PATH} element={<SettingsRoute />} />
        <Route path={SETTINGS_PAGE_PATH} element={<SettingsRoute />} />
        {/*
          One Home list for rooms and DMs (NAV-12): the pane stays mounted
          across `/home/` and `/direct/` routes; DMs keep their own route.
        */}
        <Route
          element={
            <PageRoot
              collapsibleNav
              nav={
                <MobileFriendlyPageNav path={[HOME_PATH, DIRECT_PATH]}>
                  <Home />
                </MobileFriendlyPageNav>
              }
            >
              <Outlet />
            </PageRoot>
          }
        >
          <Route path={HOME_PATH}>
            <Route
              index
              loader={lastRoomLoader(
                'home',
                [HOME_PATH, DIRECT_PATH],
                [_CREATE_PATH, _JOIN_PATH, _SEARCH_PATH]
              )}
              element={<WelcomePage />}
            />
            <Route path={_CREATE_PATH} element={<HomeCreateRoom />} />
            <Route path={_JOIN_PATH} element={<HomeJoin />} />
            <Route path={_SEARCH_PATH} element={<HomeSearch />} />
            <Route
              path={_ROOM_THREAD_PATH}
              element={
                <HomeRouteRoomProvider>
                  <Room />
                </HomeRouteRoomProvider>
              }
            />
            <Route
              path={_ROOM_PATH}
              element={
                <HomeRouteRoomProvider>
                  <Room />
                </HomeRouteRoomProvider>
              }
            />
          </Route>
          <Route path={DIRECT_PATH}>
            <Route
              index
              loader={lastRoomLoader('direct', DIRECT_PATH, [_CREATE_PATH])}
              element={<WelcomePage />}
            />
            <Route path={_CREATE_PATH} element={<DirectCreate />} />
            <Route
              path={_ROOM_THREAD_PATH}
              element={
                <DirectRouteRoomProvider>
                  <Room />
                </DirectRouteRoomProvider>
              }
            />
            <Route
              path={_ROOM_PATH}
              element={
                <DirectRouteRoomProvider>
                  <Room />
                </DirectRouteRoomProvider>
              }
            />
          </Route>
        </Route>
        <Route
          path={SPACE_PATH}
          element={
            <RouteSpaceProvider>
              <PageRoot
                collapsibleNav
                nav={
                  <MobileFriendlyPageNav path={SPACE_PATH}>
                    <Space />
                  </MobileFriendlyPageNav>
                }
              >
                <Outlet />
              </PageRoot>
            </RouteSpaceProvider>
          }
        >
          <Route
            index
            loader={({ params }) => {
              const { spaceIdOrAlias } = params;
              if (spaceIdOrAlias) {
                return redirect(getSpaceLobbyPath(spaceIdOrAlias));
              }
              return null;
            }}
            element={<WelcomePage />}
          />
          <Route path={_LOBBY_PATH} element={<Lobby />} />
          <Route path={_SEARCH_PATH} element={<SpaceSearch />} />
          <Route
            path={_ROOM_THREAD_PATH}
            element={
              <SpaceRouteRoomProvider>
                <Room />
              </SpaceRouteRoomProvider>
            }
          />
          <Route
            path={_ROOM_PATH}
            element={
              <SpaceRouteRoomProvider>
                <Room />
              </SpaceRouteRoomProvider>
            }
          />
        </Route>
        <Route
          path={EXPLORE_PATH}
          element={
            <PageRoot
              collapsibleNav
              nav={
                <MobileFriendlyPageNav path={EXPLORE_PATH}>
                  <Explore />
                </MobileFriendlyPageNav>
              }
            >
              <Outlet />
            </PageRoot>
          }
        >
          <Route
            index
            loader={() => redirect(getExploreFeaturedPath())}
            element={<WelcomePage />}
          />
          <Route path={_FEATURED_PATH} element={<FeaturedRooms />} />
          <Route path={_SERVER_PATH} element={<PublicRooms />} />
        </Route>
        <Route
          path={CREATE_PATH}
          element={
            <PageRoot
              collapsibleNav
              nav={
                <MobileFriendlyPageNav path={[]}>
                  <Home />
                </MobileFriendlyPageNav>
              }
            >
              <Create />
            </PageRoot>
          }
        />
        {/*
          Approvals has no list of its own; it borrows the Home list as its
          column (D2) so the bottom bar never disappears. On Mobile the page
          stands alone with its Back button, as a room does.
        */}
        <Route
          path={APPROVALS_PATH}
          element={
            <PageRoot
              collapsibleNav
              nav={
                <MobileFriendlyPageNav path={[]}>
                  <Home />
                </MobileFriendlyPageNav>
              }
            >
              <Approvals />
            </PageRoot>
          }
        />
        <Route
          path={INBOX_PATH}
          element={
            <PageRoot
              collapsibleNav
              nav={
                <MobileFriendlyPageNav path={INBOX_PATH}>
                  <Inbox />
                </MobileFriendlyPageNav>
              }
            >
              <Outlet />
            </PageRoot>
          }
        >
          <Route
            index
            loader={() => redirect(getInboxNotificationsPath())}
            element={<WelcomePage />}
          />
          <Route path={_NOTIFICATIONS_PATH} element={<Notifications />} />
          <Route path={_INVITES_PATH} element={<Invites />} />
          <Route path={_LATER_PATH} element={<Later />} />
        </Route>
      </Route>
      <Route
        path="/*"
        element={
          <>
            <UnAuthRouteThemeManager />
            <NotFoundPage />
          </>
        }
      />
    </Route>
  );

  if (hashRouter?.enabled) {
    return createHashRouter(routes, { basename: hashRouter.basename });
  }
  return createBrowserRouter(routes, {
    basename: import.meta.env.BASE_URL,
  });
};

function NotFoundPage() {
  const navigate = useNavigate();
  return (
    <Box
      grow="Yes"
      direction="Column"
      alignItems="Center"
      justifyContent="Center"
      gap="400"
      style={{ minHeight: '100%', padding: '24px' }}
    >
      <Text as="h1" size="H3">
        Page not found
      </Text>
      <Text size="T300" priority="300">
        The link you opened doesn’t match a screen in Synara.
      </Text>
      <Button
        variant="Primary"
        fill="Solid"
        size="400"
        radii="300"
        onClick={() => navigate(getHomePath())}
      >
        <Text size="B400">Go home</Text>
      </Button>
    </Box>
  );
}
