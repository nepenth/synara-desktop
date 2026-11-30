import React, { ReactNode, useMemo } from 'react';
import { NativeMentionNamesProvider, NativePermalinkProvider } from './nativeTimelineFormattedBody';
import { useRoomMembers } from '../../hooks/useRoomMembers';
import { reactionSenderNamesFromMembers } from './reactionSenders';
import { useNativePermalinkHandler } from './useNativePermalinkHandler';

/**
 * In-app permalinks for message text shown outside a room view (inbox,
 * message search): user mentions open the profile from `roomId`, room and
 * event links navigate, as they do in the timeline.
 */
export function NativeRoomPermalinks({
  roomId,
  children,
}: {
  roomId: string;
  children: ReactNode;
}) {
  const handler = useNativePermalinkHandler(roomId);
  // Mention pills are labelled from the member list, not the sender's text.
  const members = useRoomMembers(roomId, true);
  const names = useMemo(() => reactionSenderNamesFromMembers(members), [members]);
  return (
    <NativePermalinkProvider value={handler}>
      <NativeMentionNamesProvider roomId={roomId} names={names}>
        {children}
      </NativeMentionNamesProvider>
    </NativePermalinkProvider>
  );
}
