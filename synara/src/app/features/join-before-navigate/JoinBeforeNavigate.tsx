import React from 'react';
import { Icon, Icons, Box, IconButton, Scroll, Text } from '../../components/ui';
import { toRem } from '../../theme';
import { useAtomValue } from 'jotai';
import { RoomCard } from '../../components/room-card';
import { RoomTopicViewer } from '../../components/room-topic-viewer';
import { Page, PageHeader, useHasCollapsibleRoomList } from '../../components/page';
import { RoomSummaryLoader } from '../../components/RoomSummaryLoader';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { allRoomsAtom } from '../../state/room-list/roomList';
import { ScreenSize, useScreenSizeContext } from '../../hooks/useScreenSize';
import { BackRouteHandler } from '../../components/BackRouteHandler';

import { getNativeRoom } from '../../native/nativeSession';
import { ShowRoomListButton } from '../../features/room-list-pane/RoomListToggleButton';
type JoinBeforeNavigateProps = {
  roomIdOrAlias: string;
  eventId?: string;
  threadRootId?: string;
  viaServers?: string[];
};
export function JoinBeforeNavigate({
  roomIdOrAlias,
  eventId,
  threadRootId,
  viaServers,
}: JoinBeforeNavigateProps) {
  const allRooms = useAtomValue(allRoomsAtom);
  const { navigateRoom, navigateSpace, navigateThread } = useRoomNavigate();
  const screenSize = useScreenSizeContext();
  const hasCollapsibleRoomList = useHasCollapsibleRoomList();
  const showMobileBack = screenSize === ScreenSize.Mobile && !hasCollapsibleRoomList;

  const handleView = (roomId: string) => {
    if (getNativeRoom(roomId)?.isSpaceRoom()) {
      navigateSpace(roomId);
      return;
    }
    if (threadRootId) {
      navigateThread(roomId, threadRootId);
      return;
    }
    navigateRoom(roomId, eventId);
  };

  return (
    <Page>
      <PageHeader balance>
        <Box grow="Yes" gap="200">
          <Box shrink="No">
            {showMobileBack && (
              <BackRouteHandler>
                {(onBack) => (
                  <IconButton onClick={onBack} aria-label="Back">
                    <Icon src={Icons.ArrowLeft} />
                  </IconButton>
                )}
              </BackRouteHandler>
            )}
            <ShowRoomListButton />
          </Box>
          <Box grow="Yes" justifyContent="Center" alignItems="Center" gap="200">
            <Text size="H3" truncate>
              {roomIdOrAlias.startsWith('!') ? 'Join room' : roomIdOrAlias}
            </Text>
          </Box>
        </Box>
      </PageHeader>
      <Box grow="Yes">
        <Scroll hideTrack visibility="Hover" size="0">
          <Box style={{ height: '100%' }} grow="Yes" alignItems="Center" justifyContent="Center">
            <RoomSummaryLoader roomIdOrAlias={roomIdOrAlias}>
              {(summary) => (
                <RoomCard
                  style={{ maxWidth: toRem(364), width: '100%' }}
                  roomIdOrAlias={roomIdOrAlias}
                  allRooms={allRooms}
                  avatarUrl={summary?.avatar_url}
                  name={summary?.name}
                  topic={summary?.topic}
                  memberCount={summary?.num_joined_members}
                  roomType={summary?.room_type}
                  viaServers={viaServers}
                  renderTopicViewer={(name, topic, requestClose) => (
                    <RoomTopicViewer name={name} topic={topic} requestClose={requestClose} />
                  )}
                  onView={handleView}
                />
              )}
            </RoomSummaryLoader>
          </Box>
        </Scroll>
      </Box>
    </Page>
  );
}
