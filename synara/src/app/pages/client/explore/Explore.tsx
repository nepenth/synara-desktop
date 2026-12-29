import React, { FormEventHandler, useEffect, useRef, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import FocusTrap from '../../../components/FocusTrap';
import {
  Icon,
  Icons,
  Avatar,
  Box,
  Button,
  Header,
  IconButton,
  Input,
  Overlay,
  OverlayBackdrop,
  OverlayCenter,
  Text,
} from '../../../components/ui';
import { config } from '../../../theme';
import { Dialog } from '../../../components/modal-dialog';
import {
  NavCategory,
  NavCategoryHeader,
  NavItem,
  NavItemContent,
  NavLink,
} from '../../../components/nav';
import { getExploreFeaturedPath, getExploreServerPath } from '../../pathUtils';
import { useClientConfig } from '../../../hooks/useClientConfig';
import {
  useExploreFeaturedSelected,
  useExploreServer,
} from '../../../hooks/router/useExploreSelected';
import { useNavToActivePathMapper } from '../../../hooks/useNavToActivePathMapper';
import { PageNav, PageNavContent } from '../../../components/page';
import { NavPaneHeader } from '../../../features/nav-pane/NavPaneHeader';
import { NavBottomBarSlot } from '../../../features/nav-pane/NavBottomBarSlot';
import { HideRoomListButton } from '../../../features/room-list-pane/RoomListToggleButton';
import { stopPropagation } from '../../../utils/keyboard';
import * as depthCss from '../../../styles/Depth.css';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../../utils/desktop';
import { readNativeRoomDirectorySession } from './nativeRoomDirectoryOwner';

export function AddServer() {
  const navigate = useNavigate();
  const [dialog, setDialog] = useState(false);
  const serverInputRef = useRef<HTMLInputElement>(null);

  const getInputServer = (): string | undefined => {
    const serverInput = serverInputRef.current;
    if (!serverInput) return undefined;
    const server = serverInput.value.trim();
    return server || undefined;
  };

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    const server = getInputServer();
    if (!server) return;
    navigate(getExploreServerPath(server));
    setDialog(false);
  };

  return (
    <>
      <Overlay open={dialog} backdrop={<OverlayBackdrop />}>
        <OverlayCenter>
          <FocusTrap
            focusTrapOptions={{
              initialFocus: () => serverInputRef.current ?? false,
              clickOutsideDeactivates: true,
              onDeactivate: () => setDialog(false),
              escapeDeactivates: stopPropagation,
            }}
          >
            <Dialog variant="Surface">
              <Header
                style={{
                  padding: `0 ${config.space.S200} 0 ${config.space.S400}`,
                  borderBottomWidth: config.borderWidth.B300,
                }}
                variant="Surface"
                size="500"
              >
                <Box grow="Yes">
                  <Text as="h2" size="H4">
                    Add Server
                  </Text>
                </Box>
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  variant="Surface"
                  fill="None"
                  size="300"
                  onClick={() => setDialog(false)}
                  radii="300"
                  aria-label="Close"
                >
                  <Icon src={Icons.Cross} />
                </IconButton>
              </Header>
              <Box
                as="form"
                onSubmit={handleSubmit}
                style={{ padding: config.space.S400 }}
                direction="Column"
                gap="400"
              >
                <Text priority="400">Add server name to explore public communities.</Text>
                <Box direction="Column" gap="100">
                  <Text as="label" size="L400" htmlFor="explore-add-server-name">
                    Server Name
                  </Text>
                  <Input
                    ref={serverInputRef}
                    id="explore-add-server-name"
                    name="serverInput"
                    variant="Background"
                    outlined
                    required
                    aria-label="Server Name"
                  />
                </Box>
                <Box justifyContent="End" gap="200">
                  <Button
                    type="button"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    radii="300"
                    onClick={() => setDialog(false)}
                  >
                    <Text size="B400">Cancel</Text>
                  </Button>
                  <Button type="submit" variant="Primary" fill="Solid" radii="300">
                    <Text size="B400">View server</Text>
                  </Button>
                </Box>
              </Box>
            </Dialog>
          </FocusTrap>
        </OverlayCenter>
      </Overlay>
      <Button
        className={depthCss.quietInteractiveSurface}
        variant="Secondary"
        fill="None"
        size="300"
        before={<Icon size="100" src={Icons.Plus} />}
        onClick={() => setDialog(true)}
        aria-haspopup="dialog"
        aria-expanded={dialog}
      >
        <Text size="B300" truncate>
          Add Server
        </Text>
      </Button>
    </>
  );
}

export function Explore() {
  useNavToActivePathMapper('explore');
  const [userServer, setUserServer] = useState<string>();
  useEffect(() => {
    let mounted = true;
    if (!isSynaraDesktop()) return undefined;
    void readNativeRoomDirectorySession(true, invokeDesktopWithAvailability)
      .then((session) => {
        if (mounted) setUserServer(session?.serverName);
      })
      .catch(() => {
        if (mounted) setUserServer(undefined);
      });
    return () => {
      mounted = false;
    };
  }, []);
  const clientConfig = useClientConfig();
  const servers =
    clientConfig.featuredCommunities?.servers?.filter((server) => server !== userServer) ?? [];

  const featuredSelected = useExploreFeaturedSelected();
  const selectedServer = useExploreServer();
  const displayServers =
    selectedServer && selectedServer !== userServer && !servers.includes(selectedServer)
      ? [...servers, selectedServer]
      : servers;

  return (
    <PageNav
      label="Explore"
      header={<NavPaneHeader title="Explore rooms" chromeAction={<HideRoomListButton />} />}
      footer={<NavBottomBarSlot />}
    >
      <PageNavContent>
        <Box direction="Column" gap="300">
          <NavCategory>
            <NavItem variant="Surface" radii="400" selected={featuredSelected}>
              <NavLink
                aria-current={featuredSelected ? 'page' : undefined}
                to={getExploreFeaturedPath()}
              >
                <NavItemContent>
                  <Box as="span" grow="Yes" alignItems="Center" gap="200">
                    <Avatar size="200" radii="400">
                      <Icon src={Icons.Bulb} size="100" filled={featuredSelected} />
                    </Avatar>
                    <Box as="span" grow="Yes">
                      <Text as="span" size="Inherit" truncate>
                        Featured
                      </Text>
                    </Box>
                  </Box>
                </NavItemContent>
              </NavLink>
            </NavItem>
            {userServer && (
              <NavItem variant="Surface" radii="400" selected={selectedServer === userServer}>
                <NavLink
                  aria-current={selectedServer === userServer ? 'page' : undefined}
                  to={getExploreServerPath(userServer)}
                >
                  <NavItemContent>
                    <Box as="span" grow="Yes" alignItems="Center" gap="200">
                      <Avatar size="200" radii="400">
                        <Icon
                          src={Icons.Server}
                          size="100"
                          filled={selectedServer === userServer}
                        />
                      </Avatar>
                      <Box as="span" grow="Yes">
                        <Text as="span" size="Inherit" truncate>
                          {userServer}
                        </Text>
                      </Box>
                    </Box>
                  </NavItemContent>
                </NavLink>
              </NavItem>
            )}
          </NavCategory>
          {displayServers.length > 0 && (
            <NavCategory>
              <NavCategoryHeader>
                <Text size="O400" style={{ paddingLeft: config.space.S200 }}>
                  Servers
                </Text>
              </NavCategoryHeader>
              {displayServers.map((server) => (
                <NavItem
                  key={server}
                  variant="Surface"
                  radii="400"
                  selected={server === selectedServer}
                >
                  <NavLink
                    aria-current={server === selectedServer ? 'page' : undefined}
                    to={getExploreServerPath(server)}
                  >
                    <NavItemContent>
                      <Box as="span" grow="Yes" alignItems="Center" gap="200">
                        <Avatar size="200" radii="400">
                          <Icon src={Icons.Server} size="100" filled={server === selectedServer} />
                        </Avatar>
                        <Box as="span" grow="Yes">
                          <Text as="span" size="Inherit" truncate>
                            {server}
                          </Text>
                        </Box>
                      </Box>
                    </NavItemContent>
                  </NavLink>
                </NavItem>
              ))}
            </NavCategory>
          )}
          <Box direction="Column">
            <AddServer />
          </Box>
        </Box>
      </PageNavContent>
    </PageNav>
  );
}
