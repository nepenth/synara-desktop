import { Icon, Icons, Box, Menu, MenuItem, PopOut, RectCords, Text } from './ui';
import { config } from '../theme';
import React, { MouseEventHandler, ReactNode, useMemo, useState } from 'react';
import FocusTrap from './FocusTrap';
import { useTranslation } from 'react-i18next';
import { stopPropagation } from '../utils/keyboard';
import * as depthCss from '../styles/Depth.css';
import { InlineMessage } from './inline-message';
import {
  getRoomNotificationModeIcon,
  RoomNotificationMode,
  useRoomsNotificationPreferencesLoadFailed,
  useSetRoomNotificationPreference,
} from '../hooks/useRoomsNotificationPreferences';
import { AsyncStatus } from '../hooks/useAsyncCallback';

const useRoomNotificationModes = (): RoomNotificationMode[] =>
  useMemo(
    () => [
      RoomNotificationMode.Unset,
      RoomNotificationMode.AllMessages,
      RoomNotificationMode.SpecialMessages,
      RoomNotificationMode.Mute,
    ],
    []
  );

type RoomNotificationModeLabel = {
  title: string;
  description: string;
};

const useRoomNotificationModeStr = (): Record<RoomNotificationMode, RoomNotificationModeLabel> => {
  const { t } = useTranslation();
  return useMemo(
    () => ({
      [RoomNotificationMode.Unset]: {
        title: t('modernization.notifications.mode_default', 'Default'),
        description: t(
          'modernization.notifications.mode_default_description',
          'Use your global notification rules for this room.'
        ),
      },
      [RoomNotificationMode.AllMessages]: {
        title: t('modernization.notifications.mode_all', 'All messages'),
        description: t(
          'modernization.notifications.mode_all_description',
          'Notify for every new message in this room.'
        ),
      },
      [RoomNotificationMode.SpecialMessages]: {
        title: t('modernization.notifications.mode_mentions', 'Mentions and keywords'),
        description: t(
          'modernization.notifications.mode_mentions_description',
          'Notify for mentions, keywords, and other high-signal messages.'
        ),
      },
      [RoomNotificationMode.Mute]: {
        title: t('modernization.notifications.mode_mute', 'Mute'),
        description: t(
          'modernization.notifications.mode_mute_description',
          'Suppress push and desktop notifications for this room.'
        ),
      },
    }),
    [t]
  );
};

type NotificationModeSwitcherProps = {
  roomId: string;
  value?: RoomNotificationMode;
  children: (
    handleOpen: MouseEventHandler<HTMLButtonElement>,
    opened: boolean,
    changing: boolean
  ) => ReactNode;
};
export function RoomNotificationModeSwitcher({
  roomId,
  value = RoomNotificationMode.Unset,
  children,
}: NotificationModeSwitcherProps) {
  const modes = useRoomNotificationModes();
  const modeToStr = useRoomNotificationModeStr();

  const { modeState, setMode } = useSetRoomNotificationPreference(roomId);
  const changing = modeState.status === AsyncStatus.Loading;
  const loadFailed = useRoomsNotificationPreferencesLoadFailed();
  const [failedMode, setFailedMode] = useState<RoomNotificationMode>();

  const [menuCords, setMenuCords] = useState<RectCords>();

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setFailedMode(undefined);
    setMenuCords(evt.currentTarget.getBoundingClientRect());
  };

  const handleClose = () => {
    setMenuCords(undefined);
  };

  const handleSelect = (mode: RoomNotificationMode) => {
    if (changing) return;
    setFailedMode(undefined);
    // Close only once the mode is saved; a failure stays visible in the menu.
    setMode(mode).then(handleClose, () => setFailedMode(mode));
  };

  return (
    <PopOut
      anchor={menuCords}
      offset={4}
      position="Right"
      align="Start"
      content={
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            onDeactivate: handleClose,
            clickOutsideDeactivates: true,
            isKeyForward: (evt: KeyboardEvent) =>
              evt.key === 'ArrowDown' || evt.key === 'ArrowRight',
            isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp' || evt.key === 'ArrowLeft',
            escapeDeactivates: stopPropagation,
          }}
        >
          <Menu className={depthCss.floatingSurface}>
            <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
              {modes.map((mode) => (
                <MenuItem
                  key={mode}
                  size="300"
                  variant="Surface"
                  aria-pressed={mode === value}
                  radii="300"
                  disabled={changing}
                  onClick={() => handleSelect(mode)}
                  before={
                    <Icon
                      size="100"
                      src={getRoomNotificationModeIcon(mode)}
                      filled={mode === value}
                    />
                  }
                  after={mode === value ? <Icon size="100" src={Icons.Check} /> : undefined}
                >
                  <Text size="T300">
                    {mode === value ? <b>{modeToStr[mode].title}</b> : modeToStr[mode].title}
                  </Text>
                  <Text size="T200" priority="300">
                    {modeToStr[mode].description}
                  </Text>
                </MenuItem>
              ))}
              {failedMode && (
                <Box style={{ padding: config.space.S100 }}>
                  <InlineMessage tone="critical">
                    {`Couldn't switch this room to "${modeToStr[failedMode].title}". Try again.`}
                  </InlineMessage>
                </Box>
              )}
              {!failedMode && loadFailed && (
                <Box style={{ padding: config.space.S100 }}>
                  <InlineMessage tone="info">
                    Couldn&apos;t load this room&apos;s notification setting, so the one marked here
                    may be out of date.
                  </InlineMessage>
                </Box>
              )}
            </Box>
          </Menu>
        </FocusTrap>
      }
    >
      {children(handleOpenMenu, !!menuCords, changing)}
    </PopOut>
  );
}
