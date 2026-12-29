import React, { useCallback } from 'react';
import { Box, Button, Text } from 'folds';
import { InlineMessage } from '../../components/inline-message';

import * as css from './RoomTombstone.css';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { Membership } from '../../../types/matrix/room';
import { RoomInputPlaceholder } from './RoomInputPlaceholder';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { getViaServers } from '../../plugins/via-servers';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { joinRoomWithNativeOwner } from '../../components/nativeRoomJoinOwner';
import { composerErrorMessage } from './composerSendError';

import { getNativeRoom } from '../../native/nativeSession';
import { Spinner } from '../../components/ui';
type RoomTombstoneProps = { roomId: string; body?: string; replacementRoomId: string };
export function RoomTombstone({ roomId, body, replacementRoomId }: RoomTombstoneProps) {
  const { navigateRoom } = useRoomNavigate();

  const [joinState, handleJoin] = useAsyncCallback(
    useCallback(async () => {
      const currentRoom = getNativeRoom(roomId);
      if (!currentRoom) throw new Error('Source room is unavailable.');
      const via = await getViaServers(currentRoom);
      return joinRoomWithNativeOwner(
        replacementRoomId,
        via,
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
    }, [roomId, replacementRoomId])
  );
  const replacementRoom = getNativeRoom(replacementRoomId);

  const handleOpen = () => {
    if (replacementRoom) navigateRoom(replacementRoom.roomId);
    if (joinState.status === AsyncStatus.Success) navigateRoom(replacementRoomId);
  };

  return (
    <RoomInputPlaceholder alignItems="Center" gap="600" className={css.RoomTombstone}>
      <Box direction="Column" grow="Yes">
        <Text size="T400">{body || 'This room has been replaced and is no longer active.'}</Text>
        {joinState.status === AsyncStatus.Error && (
          <InlineMessage tone="critical">
            {composerErrorMessage(
              joinState.error,
              'Synara could not join the new room. Try again.'
            )}
          </InlineMessage>
        )}
      </Box>
      <Box shrink="No">
        {replacementRoom?.getMyMembership() === Membership.Join ||
        joinState.status === AsyncStatus.Success ? (
          <Button onClick={handleOpen} size="300" variant="Primary" fill="Solid" radii="300">
            <Text size="B300">Open New Room</Text>
          </Button>
        ) : (
          <Button
            onClick={handleJoin}
            size="300"
            variant="Primary"
            fill="Solid"
            radii="300"
            before={
              joinState.status === AsyncStatus.Loading && (
                <Spinner size="100" variant="Primary" fill="Solid" />
              )
            }
            disabled={joinState.status === AsyncStatus.Loading}
          >
            <Text size="B300">Join New Room</Text>
          </Button>
        )}
      </Box>
    </RoomInputPlaceholder>
  );
}
