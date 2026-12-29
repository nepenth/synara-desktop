import React from 'react';
import { Box } from 'folds';
import { InlineMessage } from '../../../components/inline-message';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle } from '../../room-settings/styles.css';
import { SettingTile } from '../../../components/setting-tile';
import { useRoomDirectoryVisibility } from '../../../hooks/useRoomDirectoryVisibility';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { StateEvent } from '../../../../types/matrix/room';
import { RoomPermissionsAPI } from '../../../hooks/useRoomPermissions';
import { useNativeRoomJoinRule } from '../../../hooks/useNativeRoomJoinRule';
import { composerErrorMessage } from '../../room/composerSendError';
import { Spinner, Switch } from '../../../components/ui';

const DIRECTORY_VISIBILITY_FAILED =
  'Synara could not update whether this room is listed in the directory. Try again.';

type RoomPublishProps = {
  permissions: RoomPermissionsAPI;
  roomId: string;
  isSpace: boolean;
};

export function RoomPublish({ permissions, roomId, isSpace }: RoomPublishProps) {
  const joinRuleState = useNativeRoomJoinRule(roomId);
  const { visibilityState, setVisibility } = useRoomDirectoryVisibility(roomId);
  const [toggleState, toggleVisibility] = useAsyncCallback(setVisibility);

  const loading =
    joinRuleState.status === 'loading' ||
    visibilityState.status === AsyncStatus.Loading ||
    toggleState.status === AsyncStatus.Loading;
  const canEditCanonical =
    joinRuleState.status === 'ready' && permissions.stateEvent(StateEvent.RoomCanonicalAlias);
  const validRule =
    joinRuleState.status === 'ready' &&
    (joinRuleState.snapshot.joinRule === 'public' ||
      joinRuleState.snapshot.joinRule === 'knock' ||
      joinRuleState.snapshot.joinRule === 'knock_restricted');
  const errorMessage =
    joinRuleState.status === 'error'
      ? composerErrorMessage(joinRuleState.error, 'Synara could not load who can join. Try again.')
      : visibilityState.status === AsyncStatus.Error
        ? composerErrorMessage(visibilityState.error, DIRECTORY_VISIBILITY_FAILED)
        : toggleState.status === AsyncStatus.Error
          ? composerErrorMessage(toggleState.error, DIRECTORY_VISIBILITY_FAILED)
          : undefined;

  return (
    <SequenceCard
      className={SequenceCardStyle}
      variant="SurfaceVariant"
      direction="Column"
      gap="400"
    >
      <SettingTile
        title="Publish to Directory"
        description={
          isSpace
            ? 'List the space in the public directory to make it discoverable by others.'
            : 'List the room in the public directory to make it discoverable by others.'
        }
        after={
          <Box gap="200" alignItems="Center">
            {loading && <Spinner variant="Secondary" />}
            {!loading && visibilityState.status === AsyncStatus.Success && (
              <Switch
                variant="Primary"
                aria-label="Publish to Directory"
                value={visibilityState.data}
                onChange={toggleVisibility}
                disabled={!canEditCanonical || !validRule}
              />
            )}
          </Box>
        }
      >
        {errorMessage && <InlineMessage tone="critical">{errorMessage}</InlineMessage>}
      </SettingTile>
    </SequenceCard>
  );
}
