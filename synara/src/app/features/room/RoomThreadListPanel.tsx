import React, { useCallback, useEffect, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Header,
  IconButton,
  Line,
  Scroll,
  Spinner,
  Text,
} from '../../components/ui';
import { config } from '../../theme';
import { ContainerColor } from '../../styles/ContainerColor.css';
import * as depthCss from '../../styles/Depth.css';
import { InlineMessage } from '../../components/inline-message';
import { nativeThreadList, type NativeThreadSummary } from './nativeThreadList';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { useRoom } from '../../hooks/useRoom';

type RoomThreadListPanelProps = {
  requestClose: () => void;
};

function formatThreadLabel(thread: NativeThreadSummary, index: number): string {
  if (thread.latestOriginServerTs) {
    try {
      const formatted = new Intl.DateTimeFormat(undefined, {
        month: 'short',
        day: 'numeric',
        hour: 'numeric',
        minute: '2-digit',
      }).format(new Date(thread.latestOriginServerTs));
      return `Thread · Last reply ${formatted}`;
    } catch {
      // Fallback below
    }
  }
  return `Thread ${index + 1}`;
}

export function RoomThreadListPanel({ requestClose }: RoomThreadListPanelProps) {
  const room = useRoom();
  const { navigateThread } = useRoomNavigate();
  const [threads, setThreads] = useState<NativeThreadSummary[]>([]);
  const [endReached, setEndReached] = useState(true);
  const [truncated, setTruncated] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string>();

  const applySnapshot = useCallback(
    async (action: 'open' | 'paginate') => {
      setError(undefined);
      setLoading(true);
      const snapshot = await nativeThreadList(room.roomId, action);
      setLoading(false);
      if (snapshot === 'unavailable') {
        setError('Thread list is unavailable.');
        return;
      }
      setThreads(snapshot.threads);
      setEndReached(snapshot.endReached);
      setTruncated(snapshot.truncated);
    },
    [room.roomId]
  );

  useEffect(() => {
    void applySnapshot('open');
    return () => {
      void nativeThreadList(room.roomId, 'close');
    };
  }, [applySnapshot, room.roomId]);

  return (
    <Box className={ContainerColor({ variant: 'Surface' })} direction="Column" grow="Yes">
      <Header
        size="600"
        data-tauri-drag-region
        style={{ padding: `0 ${config.space.S200} 0 ${config.space.S400}` }}
      >
        <Box grow="Yes" alignItems="Center" gap="200">
          <Icon src={Icons.Thread} size="300" />
          <Text size="H4">Threads</Text>
        </Box>
        <IconButton
          className={depthCss.quietInteractiveSurface}
          size="300"
          onClick={requestClose}
          radii="300"
          aria-label="Close threads"
        >
          <Icon src={Icons.Cross} size="400" />
        </IconButton>
      </Header>
      <Line variant="Surface" size="300" />
      <Scroll size="300" hideTrack visibility="Hover">
        <Box direction="Column" style={{ padding: config.space.S400 }} gap="200">
          {loading && threads.length === 0 && <Spinner size="400" />}
          {error && (
            <Box direction="Column" gap="200" alignItems="Start">
              <InlineMessage tone="critical">{error}</InlineMessage>
              <Button
                size="300"
                radii="300"
                variant="Secondary"
                fill="Soft"
                outlined
                onClick={() => void applySnapshot('open')}
              >
                <Text size="B300">Retry</Text>
              </Button>
            </Box>
          )}
          {!loading && !error && threads.length === 0 && (
            <Text size="T300" priority="400">
              No threads in this room yet. Reply in thread from any message menu to start one.
            </Text>
          )}
          {threads.map((thread, index) => (
            <Box
              key={thread.rootEventId}
              as="button"
              type="button"
              className={depthCss.quietInteractiveSurface}
              direction="Column"
              gap="100"
              style={{
                textAlign: 'left',
                padding: config.space.S200,
                borderRadius: config.radii.R300,
                border: 0,
                background: 'transparent',
                cursor: 'pointer',
              }}
              onClick={() => {
                navigateThread(room.roomId, thread.rootEventId);
                requestClose();
              }}
            >
              <Text size="T300" truncate>
                {formatThreadLabel(thread, index)}
              </Text>
              <Text size="T200" priority="400">
                {thread.replyCount === 1 ? '1 reply' : `${thread.replyCount} replies`}
                {thread.participated ? ' · participated' : ''}
                {thread.unreadCount ? ` · ${thread.unreadCount} unread` : ''}
              </Text>
            </Box>
          ))}
          {truncated && (
            <Text size="T200" priority="400">
              Showing the 256 most recently active threads.
            </Text>
          )}
          {!endReached && (
            <Button
              className={depthCss.quietInteractiveSurface}
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              onClick={() => void applySnapshot('paginate')}
              disabled={loading}
              aria-label="Load more threads"
            >
              <Text size="B300">Load more</Text>
            </Button>
          )}
        </Box>
      </Scroll>
    </Box>
  );
}
