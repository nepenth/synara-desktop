import React, { MouseEventHandler, useCallback, useMemo, useState } from 'react';
import {
  Icon,
  Icons,
  Button,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Spinner,
  Text,
} from '../../../components/ui';
import { config } from '../../../theme';
import FocusTrap from '../../../components/FocusTrap';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle } from '../../room-settings/styles.css';
import { SettingsQuietControl } from '../../settings/styles.css';
import { SelectChevron, SelectTrigger } from '../../settings/SettingsSelectButton.css';
import { SettingTile } from '../../../components/setting-tile';
import { InlineMessage } from '../../../components/inline-message';
import { composerErrorMessage } from '../../room/composerSendError';
import { useRoom } from '../../../hooks/useRoom';
import { StateEvent } from '../../../../types/matrix/room';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { useStateEvent } from '../../../hooks/useStateEvent';
import { stopPropagation } from '../../../utils/keyboard';
import { RoomPermissionsAPI } from '../../../hooks/useRoomPermissions';

import { sendNativeStateEvent } from '../../../native/nativeCommands';
type HistoryVisibility = 'invited' | 'joined' | 'shared' | 'world_readable';
type RoomHistoryVisibilityEventContent = {
  history_visibility?: HistoryVisibility;
};

const HistoryVisibility = {
  Invited: 'invited',
  Joined: 'joined',
  Shared: 'shared',
  WorldReadable: 'world_readable',
} as const satisfies Record<string, HistoryVisibility>;

const useVisibilityStr = () =>
  useMemo(
    () => ({
      [HistoryVisibility.Invited]: 'After Invite',
      [HistoryVisibility.Joined]: 'After Join',
      [HistoryVisibility.Shared]: 'All Messages',
      [HistoryVisibility.WorldReadable]: 'All Messages (Guests)',
    }),
    []
  );

const useVisibilityMenu = () =>
  useMemo(
    () => [
      HistoryVisibility.Shared,
      HistoryVisibility.Invited,
      HistoryVisibility.Joined,
      HistoryVisibility.WorldReadable,
    ],
    []
  );

type RoomHistoryVisibilityProps = {
  permissions: RoomPermissionsAPI;
};
export function RoomHistoryVisibility({ permissions }: RoomHistoryVisibilityProps) {
  const room = useRoom();

  const canEdit = permissions.stateEvent(StateEvent.RoomHistoryVisibility);

  const visibilityEvent = useStateEvent(room, StateEvent.RoomHistoryVisibility);
  const historyVisibility: HistoryVisibility =
    visibilityEvent?.getContent<RoomHistoryVisibilityEventContent>().history_visibility ??
    HistoryVisibility.Shared;
  const visibilityMenu = useVisibilityMenu();
  const visibilityStr = useVisibilityStr();

  const [menuAnchor, setMenuAnchor] = useState<RectCords>();

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  const [submitState, submit] = useAsyncCallback(
    useCallback(
      async (visibility: HistoryVisibility) => {
        const content: RoomHistoryVisibilityEventContent = {
          history_visibility: visibility,
        };
        await sendNativeStateEvent(room.roomId, StateEvent.RoomHistoryVisibility as any, content);
      },
      [room.roomId]
    )
  );
  const submitting = submitState.status === AsyncStatus.Loading;

  const handleChange = (visibility: HistoryVisibility) => {
    submit(visibility);
    setMenuAnchor(undefined);
  };

  return (
    <SequenceCard
      className={SequenceCardStyle}
      variant="SurfaceVariant"
      direction="Column"
      gap="400"
    >
      <SettingTile
        title="Message History Visibility"
        description="Changes to history visibility will only apply to future messages. The visibility of existing history will have no effect."
        after={
          <PopOut
            anchor={menuAnchor}
            position="Bottom"
            align="End"
            content={
              <FocusTrap
                focusTrapOptions={{
                  initialFocus: false,
                  onDeactivate: () => setMenuAnchor(undefined),
                  clickOutsideDeactivates: true,
                  isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
                  isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
                  escapeDeactivates: stopPropagation,
                }}
              >
                <Menu style={{ padding: config.space.S100 }}>
                  {visibilityMenu.map((visibility) => (
                    <MenuItem
                      key={visibility}
                      className={SettingsQuietControl}
                      size="300"
                      radii="300"
                      onClick={() => handleChange(visibility)}
                      aria-pressed={visibility === historyVisibility}
                      after={
                        visibility === historyVisibility ? (
                          <Icon size="100" src={Icons.Check} />
                        ) : undefined
                      }
                    >
                      <Text as="span" size="T300" truncate>
                        {visibilityStr[visibility]}
                      </Text>
                    </MenuItem>
                  ))}
                </Menu>
              </FocusTrap>
            }
          >
            <Button
              className={SelectTrigger}
              variant="Secondary"
              fill="Soft"
              size="300"
              radii="300"
              outlined
              aria-label="Message History Visibility"
              aria-haspopup="menu"
              aria-expanded={menuAnchor !== undefined}
              disabled={!canEdit || submitting}
              onClick={handleOpenMenu}
              after={
                submitting ? (
                  <Spinner size="100" variant="Secondary" />
                ) : (
                  <Icon size="100" src={Icons.ArrowUpDown} className={SelectChevron} />
                )
              }
            >
              <Text size="B300">{visibilityStr[historyVisibility]}</Text>
            </Button>
          </PopOut>
        }
      >
        {submitState.status === AsyncStatus.Error && (
          <InlineMessage tone="critical">
            {composerErrorMessage(
              submitState.error,
              'Could not update message history visibility. Try again.'
            )}
          </InlineMessage>
        )}
      </SettingTile>
    </SequenceCard>
  );
}
