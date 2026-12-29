import React, { MouseEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { Icon, Icons, Box, Button, Text } from '../../components/ui';
import { color, config, toRem } from '../../theme';
import { Page } from '../../components/page';
import { SynaraMark } from '../auth/SynaraMark';
import { getDirectCreatePath, getExplorePath, getHomeCreatePath } from '../pathUtils';
import {
  APP_VERSION,
  SYNARA_BUYMEACOFFEE_URL,
  SYNARA_KOFI_URL,
  SYNARA_PROJECT_URL,
  SYNARA_RELEASES_URL,
  SYNARA_SOURCE_CODE_URL,
  SYNARA_SUPPORT_URL,
  openExternalUrlFromClick,
} from '../../utils/appLinks';
import { ShowRoomListHeader } from '../../features/room-list-pane/RoomListToggleButton';

function ExternalLink({
  href,
  onClick,
  children,
}: {
  href: string;
  onClick: (evt: MouseEvent<HTMLAnchorElement>) => void;
  children: string;
}) {
  return (
    <a href={href} onClick={onClick} target="_blank" rel="noreferrer noopener">
      {children}
    </a>
  );
}

export function WelcomePage() {
  const navigate = useNavigate();

  return (
    <Page>
      <ShowRoomListHeader />
      <Box
        grow="Yes"
        alignItems="Center"
        justifyContent="Center"
        style={{ padding: config.space.S400 }}
      >
        <Box
          direction="Column"
          alignItems="Center"
          gap="400"
          style={{ width: '100%', maxWidth: toRem(360), textAlign: 'center' }}
        >
          <Box direction="Column" alignItems="Center" gap="400">
            <SynaraMark size={88} decorative />
            <Box direction="Column" alignItems="Center" gap="100">
              <Text as="h1" size="H3">
                Synara
              </Text>
              <Text size="T300" priority="300">
                <ExternalLink
                  href={SYNARA_RELEASES_URL}
                  onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_RELEASES_URL)}
                >
                  {`v${APP_VERSION}`}
                </ExternalLink>
              </Text>
            </Box>
          </Box>
          <Text size="T300" priority="400">
            Pick a room or direct message from the sidebar, or start a new conversation.
          </Text>
          <Box gap="200" wrap="Wrap" justifyContent="Center">
            <Button
              type="button"
              size="300"
              radii="300"
              variant="Primary"
              fill="Solid"
              before={<Icon size="100" src={Icons.Plus} />}
              onClick={() => navigate(getHomeCreatePath())}
            >
              <Text size="B300">Create room</Text>
            </Button>
            <Button
              type="button"
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              before={<Icon size="100" src={Icons.User} />}
              onClick={() => navigate(getDirectCreatePath())}
            >
              <Text size="B300">New message</Text>
            </Button>
            <Button
              type="button"
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              before={<Icon size="100" src={Icons.Explore} />}
              onClick={() => navigate(getExplorePath())}
            >
              <Text size="B300">Explore rooms</Text>
            </Button>
          </Box>
          <Box
            as="nav"
            aria-label="Synara links"
            justifyContent="Center"
            gap="400"
            wrap="Wrap"
            style={{
              width: '100%',
              paddingTop: config.space.S300,
              borderTop: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
            }}
          >
            <Text size="T300">
              <ExternalLink
                href={SYNARA_SOURCE_CODE_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_SOURCE_CODE_URL)}
              >
                Source code
              </ExternalLink>
            </Text>
            <Text size="T300">
              <ExternalLink
                href={SYNARA_PROJECT_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_PROJECT_URL)}
              >
                Project
              </ExternalLink>
            </Text>
            <Text size="T300">
              <ExternalLink
                href={SYNARA_SUPPORT_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_SUPPORT_URL)}
              >
                Support this project
              </ExternalLink>
            </Text>
            <Text size="T300">
              <ExternalLink
                href={SYNARA_KOFI_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_KOFI_URL)}
              >
                Ko-fi
              </ExternalLink>
            </Text>
            <Text size="T300">
              <ExternalLink
                href={SYNARA_BUYMEACOFFEE_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_BUYMEACOFFEE_URL)}
              >
                Buy Me a Coffee
              </ExternalLink>
            </Text>
          </Box>
        </Box>
      </Box>
    </Page>
  );
}
