import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  Icon,
  IconSrc,
  Icons,
  Box,
  Button,
  Chip,
  Header,
  IconButton,
  Input,
  Line,
  Scroll,
  SlidingChipRow,
  Spinner,
  Text,
} from '../../../components/ui';
import { config } from '../../../theme';
import { useInfiniteQuery, useQueryClient } from '@tanstack/react-query';
import { ContainerColor } from '../../../styles/ContainerColor.css';
import * as depthCss from '../../../styles/Depth.css';
import type { EventedRoomReading } from '../../../utils/roomEvents';
import { getMemberDisplayName, type RoomReading } from '../../../utils/room';
import { getMxIdLocalPart } from '../../../utils/matrix';
import { copyToClipboard } from '../../../utils/dom';
import { timeDayMonYear } from '../../../utils/time';
import { nativeMediaDisplayUrl, nativeThumbnailContentUri } from '../../../matrix/media';
import { Time } from '../../../components/message';
import { InlineMessage } from '../../../components/inline-message';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import {
  DEFAULT_ROOM_SHARED_RANGE,
  ROOM_SHARED_AUTO_BATCHES,
  ROOM_SHARED_KINDS,
  ROOM_SHARED_RANGES,
  countRoomSharedKinds,
  filterRoomSharedMessages,
  isRoomSharedKind,
  listRoomShared,
  mergeRoomSharedBatches,
  roomLinkParts,
  roomSharedAttachmentMeta,
  roomSharedRangeFromTs,
  type RoomSharedAttachment,
  type RoomSharedAttachmentKind,
  type RoomSharedBatch,
  type RoomSharedKind,
  type RoomSharedMessage,
  type RoomSharedRangeId,
} from './roomShared';
import * as css from './RoomSharedPanel.css';

type RoomSharedPanelProps = {
  room: EventedRoomReading;
  requestClose: () => void;
  /** The panel covers the room (narrow windows): close it when jumping to a message. */
  closeOnJump?: boolean;
};

const PREVIEW_PX = 48;

const ATTACHMENT_ICONS: Record<RoomSharedAttachmentKind, IconSrc> = {
  image: Icons.Photo,
  video: Icons.Play,
  audio: Icons.Headphone,
  file: Icons.File,
};

function AttachmentLine({ attachment }: { attachment: RoomSharedAttachment }) {
  const [failed, setFailed] = useState(false);
  const src = useMemo(
    () =>
      attachment.previewHandle
        ? nativeMediaDisplayUrl(
            nativeThumbnailContentUri(attachment.previewHandle, PREVIEW_PX, PREVIEW_PX, 'crop')
          )
        : undefined,
    [attachment.previewHandle]
  );
  return (
    <Box className={css.Attachment} alignItems="Center" gap="300" data-testid="room-shared-file">
      <span className={css.Preview} data-kind={attachment.kind}>
        {src && !failed ? (
          <img
            className={css.PreviewImage}
            src={src}
            alt=""
            loading="lazy"
            decoding="async"
            draggable={false}
            onError={() => setFailed(true)}
          />
        ) : (
          <Icon size="200" src={ATTACHMENT_ICONS[attachment.kind]} />
        )}
      </span>
      <Box direction="Column" style={{ minWidth: 0 }}>
        <Text size="T300" truncate title={attachment.filename}>
          <b>{attachment.filename || 'Untitled'}</b>
        </Text>
        <Text className={css.Meta} size="T200" truncate>
          {roomSharedAttachmentMeta(attachment)}
        </Text>
      </Box>
    </Box>
  );
}

type RoomSharedRowProps = {
  message: RoomSharedMessage;
  senderName: string;
  hour24Clock: boolean;
  dateFormatString: string;
  onJump: (eventId: string) => void;
};

function RoomSharedRow({
  message,
  senderName,
  hour24Clock,
  dateFormatString,
  onJump,
}: RoomSharedRowProps) {
  const [copied, setCopied] = useState<string>();
  useEffect(() => {
    if (!copied) return undefined;
    const timer = window.setTimeout(() => setCopied(undefined), 1500);
    return () => window.clearTimeout(timer);
  }, [copied]);

  return (
    <Box className={css.Row} direction="Column" gap="100" data-testid="room-shared-row">
      <Box alignItems="Center" gap="200">
        <Box grow="Yes" alignItems="Baseline" gap="200" style={{ minWidth: 0 }}>
          <Text size="T300" truncate>
            <b>{senderName}</b>
          </Text>
          <Time ts={message.ts} hour24Clock={hour24Clock} dateFormatString={dateFormatString} />
        </Box>
        <Button
          className={depthCss.quietInteractiveSurface}
          variant="Secondary"
          fill="Soft"
          outlined
          size="300"
          radii="300"
          onClick={() => onJump(message.eventId)}
          aria-label={`Jump to the message from ${senderName}`}
        >
          <Text size="B300">Jump to message</Text>
        </Button>
      </Box>
      {message.attachment && <AttachmentLine attachment={message.attachment} />}
      {message.links.map((link) => {
        const { host, rest } = roomLinkParts(link);
        return (
          <Box key={link} className={css.LinkLine} alignItems="Center" gap="100">
            <a
              className={css.Link}
              href={link}
              title={link}
              target="_blank"
              rel="noreferrer noopener"
            >
              <span className={css.LinkHost}>{host}</span>
              <span className={css.LinkRest}>{rest}</span>
            </a>
            <IconButton
              className={depthCss.quietInteractiveSurface}
              size="300"
              radii="300"
              fill="None"
              onClick={() => {
                copyToClipboard(link);
                setCopied(link);
              }}
              aria-label={copied === link ? 'Link copied' : `Copy link to ${host}`}
            >
              <Icon size="100" src={copied === link ? Icons.Check : Icons.Link} />
            </IconButton>
          </Box>
        );
      })}
      {message.context && (
        <Text className={css.Context} size="T300">
          {message.context}
        </Text>
      )}
    </Box>
  );
}

export function RoomSharedPanel({ room, requestClose, closeOnJump }: RoomSharedPanelProps) {
  const roomReading = room as unknown as RoomReading;
  const { navigateRoom } = useRoomNavigate();
  const queryClient = useQueryClient();
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');

  const [range, setRange] = useState<RoomSharedRangeId>(DEFAULT_ROOM_SHARED_RANGE);
  const [kind, setKind] = useState<RoomSharedKind>('all');
  const [filter, setFilter] = useState('');
  const [batchBudget, setBatchBudget] = useState(ROOM_SHARED_AUTO_BATCHES);

  // Local midnight, so the key holds still through the day.
  const fromTs = useMemo(() => roomSharedRangeFromTs(range, Date.now()), [range]);
  const queryKey = useMemo(() => ['room-shared', room.roomId, fromTs], [room.roomId, fromTs]);

  const { data, error, status, isFetching, hasNextPage, fetchNextPage } = useInfiniteQuery<
    RoomSharedBatch,
    Error,
    { pages: RoomSharedBatch[] },
    unknown[],
    string
  >({
    queryKey,
    queryFn: ({ pageParam }) =>
      listRoomShared({ roomId: room.roomId, fromTs, nextToken: pageParam || undefined }),
    initialPageParam: '',
    getNextPageParam: (lastPage) => lastPage.nextToken,
    staleTime: 120_000,
    gcTime: 120_000,
    retry: false,
    refetchOnWindowFocus: false,
    refetchOnReconnect: false,
  });

  useEffect(() => setBatchBudget(ROOM_SHARED_AUTO_BATCHES), [room.roomId, range]);

  const batchCount = data?.pages.length ?? 0;
  const paused = !!hasNextPage && !isFetching && !error && batchCount >= batchBudget;
  useEffect(() => {
    if (hasNextPage && !isFetching && !error && batchCount < batchBudget) {
      void fetchNextPage();
    }
  }, [hasNextPage, isFetching, error, batchCount, batchBudget, fetchNextPage]);

  const messages = useMemo(
    () => mergeRoomSharedBatches(data?.pages.map((page) => page.items) ?? []),
    [data]
  );
  const senderName = useCallback(
    (userId: string) =>
      getMemberDisplayName(roomReading, userId) ?? getMxIdLocalPart(userId) ?? userId,
    [roomReading]
  );
  const counts = useMemo(() => countRoomSharedKinds(messages), [messages]);
  const ofKind = useMemo(
    () => messages.filter((message) => isRoomSharedKind(message, kind)),
    [messages, kind]
  );
  const shown = useMemo(
    () => filterRoomSharedMessages(ofKind, filter, senderName),
    [ofKind, filter, senderName]
  );
  const scannedToTs = useMemo(() => {
    const times = (data?.pages ?? [])
      .map((page) => page.scannedToTs)
      .filter((ts): ts is number => typeof ts === 'number' && ts > 0);
    return times.length > 0 ? Math.min(...times) : undefined;
  }, [data]);

  const handleJump = (eventId: string) => {
    navigateRoom(room.roomId, eventId);
    if (closeOnJump) requestClose();
  };
  const handleRefresh = () => {
    setBatchBudget(ROOM_SHARED_AUTO_BATCHES);
    void queryClient.resetQueries({ queryKey });
  };

  const rangeLabel = ROOM_SHARED_RANGES.find((item) => item.id === range)?.label ?? '';
  const period = range === '1y' ? 'the last year' : `the last ${rangeLabel}`;
  const noun = ROOM_SHARED_KINDS.find((item) => item.id === kind)?.noun ?? '';
  const scannedDate = scannedToTs ? timeDayMonYear(scannedToTs, dateFormatString) : undefined;
  const complete = status === 'success' && !hasNextPage;
  const filtering = filter.trim().length > 0;

  let statusText: string | undefined;
  if (status === 'pending') {
    statusText = 'Looking through the room…';
  } else if (error && batchCount === 0) {
    statusText = undefined;
  } else if (isFetching) {
    statusText = scannedDate
      ? `Looking further back… checked to ${scannedDate}.`
      : 'Looking further back…';
  } else if (paused) {
    statusText = scannedDate
      ? `Checked back to ${scannedDate}.`
      : 'There is more history to check.';
  } else if (complete && ofKind.length === 0) {
    statusText =
      range === 'all'
        ? `No ${noun} have been shared in this room.`
        : `No ${noun} were shared in ${period}.`;
  } else if (complete) {
    statusText =
      range === 'all'
        ? 'That is everything shared in this room.'
        : `That is everything from ${period}.`;
  }

  return (
    <Box
      className={ContainerColor({ variant: 'Surface' })}
      direction="Column"
      grow="Yes"
      style={{ minWidth: 0, height: '100%' }}
      data-testid="room-shared-panel"
    >
      <Header
        size="600"
        data-tauri-drag-region
        style={{ padding: `0 ${config.space.S200} 0 ${config.space.S400}`, flexShrink: 0 }}
      >
        <Box grow="Yes" alignItems="Center" gap="200">
          <Icon src={Icons.Link} size="300" />
          <Text size="H4">Links & Files</Text>
        </Box>
        <IconButton
          className={depthCss.quietInteractiveSurface}
          size="300"
          onClick={handleRefresh}
          radii="300"
          disabled={status === 'pending'}
          aria-label="Refresh links and files"
        >
          <Icon src={Icons.Reload} size="200" />
        </IconButton>
        <IconButton
          className={depthCss.quietInteractiveSurface}
          size="300"
          onClick={requestClose}
          radii="300"
          aria-label="Close links and files"
        >
          <Icon src={Icons.Cross} size="400" />
        </IconButton>
      </Header>
      <Line variant="Surface" size="300" />
      <Box className={css.Controls} direction="Column" gap="200" shrink="No">
        <SlidingChipRow value={kind} label="Show">
          {ROOM_SHARED_KINDS.map((item) => {
            const selected = item.id === kind;
            return (
              <Chip
                key={item.id}
                className={depthCss.quietInteractiveSurface}
                variant={selected ? 'Success' : 'Surface'}
                radii="Pill"
                outlined
                role="radio"
                aria-checked={selected}
                aria-label={`${item.label}, ${counts[item.id]}`}
                onClick={() => setKind(item.id)}
                before={selected ? <Icon size="50" src={Icons.Check} /> : undefined}
                after={
                  counts[item.id] > 0 ? (
                    <Text className={selected ? undefined : css.KindCount} size="T200">
                      {counts[item.id]}
                    </Text>
                  ) : undefined
                }
              >
                <Text size="T200">{item.label}</Text>
              </Chip>
            );
          })}
        </SlidingChipRow>
        <SlidingChipRow value={range} label="Posted in the last">
          {ROOM_SHARED_RANGES.map((item) => {
            const selected = item.id === range;
            return (
              <Chip
                key={item.id}
                className={depthCss.quietInteractiveSurface}
                variant={selected ? 'Success' : 'Surface'}
                radii="Pill"
                outlined
                role="radio"
                aria-checked={selected}
                onClick={() => setRange(item.id)}
                before={selected ? <Icon size="50" src={Icons.Check} /> : undefined}
              >
                <Text size="T200">{item.label}</Text>
              </Chip>
            );
          })}
        </SlidingChipRow>
        <Input
          size="300"
          radii="300"
          variant="Background"
          outlined
          value={filter}
          onChange={(evt) => setFilter(evt.currentTarget.value)}
          placeholder="Filter by site, file name, text or person"
          aria-label="Filter links and files"
          before={<Icon size="50" src={Icons.Search} />}
        />
      </Box>
      <Line variant="Surface" size="300" />
      <Scroll size="300" hideTrack visibility="Hover">
        <Box className={css.List} direction="Column" gap="100">
          {shown.map((message) => (
            <RoomSharedRow
              key={message.eventId}
              message={message}
              senderName={senderName(message.sender)}
              hour24Clock={hour24Clock}
              dateFormatString={dateFormatString}
              onJump={handleJump}
            />
          ))}
          {filtering && shown.length === 0 && ofKind.length > 0 && (
            <Text className={css.Status} size="T300">
              {`Nothing matches “${filter.trim()}”${complete ? '.' : ' so far.'}`}
            </Text>
          )}
          {statusText && (
            <Box className={css.Status} alignItems="Center" gap="200" role="status">
              {(status === 'pending' || isFetching) && <Spinner size="100" variant="Secondary" />}
              <Text size="T300">{statusText}</Text>
            </Box>
          )}
          {paused && (
            <Box className={css.Status}>
              <Button
                className={depthCss.quietInteractiveSurface}
                size="300"
                radii="300"
                variant="Secondary"
                fill="Soft"
                outlined
                onClick={() => setBatchBudget(batchCount + ROOM_SHARED_AUTO_BATCHES)}
              >
                <Text size="B300">Keep looking</Text>
              </Button>
            </Box>
          )}
          {error && (
            <Box className={css.Status} direction="Column" gap="200" alignItems="Start">
              <InlineMessage tone="critical">
                {batchCount === 0
                  ? 'The links and files could not be loaded.'
                  : 'Older messages could not be loaded.'}
              </InlineMessage>
              <Button
                className={depthCss.quietInteractiveSurface}
                size="300"
                radii="300"
                variant="Secondary"
                fill="Soft"
                outlined
                onClick={() => (batchCount === 0 ? handleRefresh() : void fetchNextPage())}
              >
                <Text size="B300">Try again</Text>
              </Button>
            </Box>
          )}
        </Box>
      </Scroll>
    </Box>
  );
}
