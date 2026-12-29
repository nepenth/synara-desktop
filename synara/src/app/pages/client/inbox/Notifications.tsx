/* eslint-disable react/destructuring-assignment */
import React, { MouseEventHandler, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Icon,
  Icons,
  Avatar,
  Box,
  Button,
  Header,
  IconButton,
  Scroll,
  SynaraSegmentedControl,
  Text,
} from '../../../components/ui';
import { config, toRem } from '../../../theme';
import { useSearchParams } from 'react-router-dom';
import { type NotificationEventReading, type NotificationReading } from './notificationResponse';
import { fetchNativeInboxNotifications } from './nativeInboxNotifications';
import {
  allRoomsKey,
  groupNotifications,
  sameNotificationTimeline,
  shouldResetNotificationTimeline,
  type NotificationTimeline,
} from './notificationTimeline';
type NotificationsRoomReading = EventedRoomReading & {
  findEventById(eventId: string): MatrixEventReading | undefined;
};
import type { EventedRoomReading } from '../../../utils/roomEvents';
import type { MatrixEventReading } from '../../../utils/room';
import { useSharedScrollVirtualizer } from '../../../hooks/useSharedScrollVirtualizer';
import { useAtomValue } from 'jotai';
import { useTranslation } from 'react-i18next';
import {
  Page,
  PageContent,
  PageContentCenter,
  PageHeader,
  useHasCollapsibleRoomList,
} from '../../../components/page';
import { getMxIdLocalPart } from '../../../utils/matrix';
import { InboxNotificationsPathSearchParams } from '../../paths';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { SequenceCard } from '../../../components/sequence-card';
import { InlineMessage } from '../../../components/inline-message';
import { composerErrorMessage } from '../../../features/room/composerSendError';
import { RoomAvatar, RoomIcon } from '../../../components/room-avatar';
import {
  getEditedEvent,
  getMemberAvatarMxc,
  getMemberDisplayName,
  getThreadRootEventId,
  getRoomAvatarUrl,
} from '../../../utils/room';
import { ScrollTopContainer } from '../../../components/scroll-top-container';
import { useInterval } from '../../../hooks/useInterval';
import {
  AvatarBase,
  ImageContent,
  MSticker,
  MessageNotDecryptedContent,
  MessageUnsupportedContent,
  ModernLayout,
  RedactedContent,
  Reply,
  Time,
  Username,
  UsernameBold,
} from '../../../components/message';
import { RenderMessageContent } from '../../../components/RenderMessageContent';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import { Image } from '../../../components/media';
import { ImageViewer } from '../../../components/image-viewer';
import { IImageContent } from '../../../../types/matrix/common';
import { GetContentCallback, MessageEvent, StateEvent } from '../../../../types/matrix/room';
import { useMatrixEventRenderer } from '../../../hooks/useMatrixEventRenderer';
import * as customHtmlCss from '../../../styles/CustomHtml.css';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { useRoomUnread } from '../../../state/hooks/unread';
import { roomToUnreadAtom } from '../../../state/room/roomToUnread';
import { markAsReadFromExplicitUserAction } from '../../../utils/notifications';
import { ContainerColor } from '../../../styles/ContainerColor.css';
import { VirtualTile } from '../../../components/virtualizer';
import { UserAvatar } from '../../../components/user-avatar';
import {
  NativeEventContent,
  type NativeEventSource,
} from '../../../features/room/message/NativeEventContent';
import { NativeRoomPermalinks } from '../../../features/room/NativeRoomPermalinks';
import { ScreenSize, useScreenSizeContext } from '../../../hooks/useScreenSize';
import { BackRouteHandler } from '../../../components/BackRouteHandler';
import { useMediaAuthentication } from '../../../hooks/useMediaAuthentication';
import { resolveMatrixThumbnailUrl } from '../../../matrix/media';
import { allRoomsAtom } from '../../../state/room-list/roomList';
import { usePowerLevels } from '../../../hooks/usePowerLevels';
import { usePowerLevelTags } from '../../../hooks/usePowerLevelTags';
import { useTheme } from '../../../hooks/useTheme';
import { PowerIcon } from '../../../components/power';
import colorMXID from '../../../../util/colorMXID';
import { mDirectAtom } from '../../../state/mDirectList';
import {
  getPowerTagIconSrc,
  useAccessiblePowerTagColors,
  useGetMemberPowerTag,
} from '../../../hooks/useMemberPowerTag';
import { useRoomCreatorsTag } from '../../../hooks/useRoomCreatorsTag';
import { useRoomCreators } from '../../../hooks/useRoomCreators';
import { RoomNotificationModeSwitcher } from '../../../components/RoomNotificationSwitcher';
import { normalizeRoomJoinRulePresentation } from '../../../features/matrix-dto/roomJoinRule';
import {
  getRoomNotificationModeIcon,
  useRoomNotificationPreference,
  useRoomsNotificationPreferencesContext,
} from '../../../hooks/useRoomsNotificationPreferences';

import { getNativeRoom } from '../../../native/nativeSession';
import { ShowRoomListButton } from '../../../features/room-list-pane/RoomListToggleButton';
type LoadTimeline = (from?: string) => Promise<void>;
type SilentReloadTimeline = () => Promise<void>;

const useNotificationTimeline = (
  paginationLimit: number,
  onlyHighlight?: boolean
): [NotificationTimeline, LoadTimeline, SilentReloadTimeline] => {
  const allRooms = useAtomValue(allRoomsAtom);
  const allRoomsRef = useRef(allRooms);
  const roomsKey = allRoomsKey(allRooms);
  const prevHighlightRef = useRef(onlyHighlight);

  useEffect(() => {
    allRoomsRef.current = allRooms;
  }, [allRooms, roomsKey]);

  const [notificationTimeline, setNotificationTimeline] = useState<NotificationTimeline>({
    groups: [],
  });

  const fetchNotifications = useCallback(
    (from?: string, limit?: number, only?: 'highlight') =>
      fetchNativeInboxNotifications({ from, limit, only }),
    []
  );

  const loadTimeline: LoadTimeline = useCallback(
    async (from) => {
      const highlightFilterChanged = prevHighlightRef.current !== onlyHighlight;
      prevHighlightRef.current = onlyHighlight;

      setNotificationTimeline((currentTimeline) => {
        if (
          shouldResetNotificationTimeline({
            from,
            hasGroups: currentTimeline.groups.length > 0,
            highlightFilterChanged,
          }) &&
          (currentTimeline.groups.length > 0 || currentTimeline.nextToken !== undefined)
        ) {
          return { groups: [] };
        }
        return currentTimeline;
      });

      const data = await fetchNotifications(
        from,
        paginationLimit,
        onlyHighlight ? 'highlight' : undefined
      );
      const groups = groupNotifications(data.notifications, new Set(allRoomsRef.current));

      setNotificationTimeline((currentTimeline) => {
        if (from) {
          if (currentTimeline.nextToken !== from) {
            return currentTimeline;
          }
          return {
            nextToken: data.next_token,
            groups: currentTimeline.groups.concat(groups),
          };
        }
        if (
          sameNotificationTimeline(currentTimeline, {
            nextToken: data.next_token,
            groups,
          })
        ) {
          return currentTimeline;
        }
        return {
          nextToken: data.next_token,
          groups,
        };
      });
    },
    [paginationLimit, onlyHighlight, fetchNotifications]
  );

  /**
   * Reload timeline silently i.e without setting to default
   * before fetching notifications from start
   */
  const silentReloadTimeline: SilentReloadTimeline = useCallback(async () => {
    const data = await fetchNotifications(
      undefined,
      paginationLimit,
      onlyHighlight ? 'highlight' : undefined
    );
    const groups = groupNotifications(data.notifications, new Set(allRoomsRef.current));
    setNotificationTimeline((currentTimeline) => {
      if (
        sameNotificationTimeline(currentTimeline, {
          nextToken: data.next_token,
          groups,
        })
      ) {
        return currentTimeline;
      }
      return {
        nextToken: data.next_token,
        groups,
      };
    });
  }, [paginationLimit, onlyHighlight, fetchNotifications]);

  return [notificationTimeline, loadTimeline, silentReloadTimeline];
};

type RoomNotificationsGroupProps = {
  room: NotificationsRoomReading;
  notifications: NotificationReading[];
  mediaAutoLoad?: boolean;
  onOpen: (roomId: string, eventId: string) => void;
  legacyUsernameColor?: boolean;
  hour24Clock: boolean;
  dateFormatString: string;
};
/** The inbox sits outside any room view, so each group opens permalinks itself. */
function RoomNotificationsGroupComp(props: RoomNotificationsGroupProps) {
  return (
    <NativeRoomPermalinks roomId={props.room.roomId}>
      <RoomNotificationsGroupBody {...props} />
    </NativeRoomPermalinks>
  );
}

function RoomNotificationsGroupBody({
  room,
  notifications,
  mediaAutoLoad,
  onOpen,
  legacyUsernameColor,
  hour24Clock,
  dateFormatString,
}: RoomNotificationsGroupProps) {
  const { t } = useTranslation();
  const useAuthentication = useMediaAuthentication();
  const unread = useRoomUnread(room.roomId, roomToUnreadAtom);
  const notificationPreferences = useRoomsNotificationPreferencesContext();
  const roomNotificationMode = useRoomNotificationPreference(notificationPreferences, room.roomId);

  const powerLevels = usePowerLevels(room);
  const creators = useRoomCreators(room);

  const creatorsTag = useRoomCreatorsTag();
  const powerLevelTags = usePowerLevelTags(room, powerLevels);
  const getMemberPowerTag = useGetMemberPowerTag(room, creators, powerLevels);

  const theme = useTheme();
  const accessibleTagColors = useAccessiblePowerTagColors(theme.kind, creatorsTag, powerLevelTags);

  const renderMatrixEvent = useMatrixEventRenderer<
    [NotificationEventReading, string, GetContentCallback]
  >(
    {
      [MessageEvent.RoomMessage]: (event, displayName, getContent) => {
        if (event.unsigned?.redacted_because) {
          return <RedactedContent reason={event.unsigned?.redacted_because.content.reason} />;
        }

        return (
          <RenderMessageContent
            displayName={displayName}
            msgType={event.content.msgtype ?? ''}
            ts={event.origin_server_ts}
            getContent={getContent}
            mediaAutoLoad={mediaAutoLoad}
            outlineAttachment
            agentApprovalTarget={{
              roomId: room.roomId,
              eventId: event.event_id,
            }}
          />
        );
      },
      [MessageEvent.RoomMessageEncrypted]: (evt, displayName) => {
        const evtTimeline = room.getTimelineForEvent?.(evt.event_id);

        const mEvent = evtTimeline?.getEvents().find((e) => e.getId() === evt.event_id);

        if (!mEvent || !evtTimeline) {
          return (
            <Box grow="Yes" direction="Column">
              <Text size="T400" priority="300">
                <code className={customHtmlCss.Code}>{evt.type}</code>
                {' event'}
              </Text>
            </Box>
          );
        }

        return (
          <NativeEventContent roomId={room.roomId} mEvent={mEvent as unknown as NativeEventSource}>
            {(resolvedEvent) => {
              if (resolvedEvent.redacted) return <RedactedContent />;
              if (resolvedEvent.type === MessageEvent.Sticker)
                return (
                  <MSticker
                    content={resolvedEvent.content as unknown as IImageContent}
                    renderImageContent={(props) => (
                      <ImageContent
                        {...props}
                        autoPlay={mediaAutoLoad}
                        renderImage={(p) => <Image {...p} loading="lazy" />}
                        renderViewer={(p) => <ImageViewer {...p} />}
                      />
                    )}
                  />
                );
              if (resolvedEvent.type === MessageEvent.RoomMessage) {
                const editedEvent = getEditedEvent(
                  evt.event_id,
                  resolvedEvent,
                  evtTimeline.getTimelineSet()
                );
                const getContent = (() =>
                  editedEvent?.getContent<Record<string, unknown>>()['m.new_content'] ??
                  resolvedEvent.content) as GetContentCallback;

                const msgType =
                  typeof resolvedEvent.content.msgtype === 'string'
                    ? resolvedEvent.content.msgtype
                    : '';

                return (
                  <RenderMessageContent
                    displayName={displayName}
                    msgType={msgType}
                    ts={resolvedEvent.originServerTs}
                    edited={!!editedEvent}
                    getContent={getContent}
                    mediaAutoLoad={mediaAutoLoad}
                    agentApprovalTarget={{
                      roomId: room.roomId,
                      eventId: evt.event_id,
                    }}
                  />
                );
              }
              if (resolvedEvent.type === MessageEvent.RoomMessageEncrypted)
                return (
                  <Text>
                    <MessageNotDecryptedContent />
                  </Text>
                );
              return (
                <Text>
                  <MessageUnsupportedContent />
                </Text>
              );
            }}
          </NativeEventContent>
        );
      },
      [MessageEvent.Sticker]: (event, displayName, getContent) => {
        if (event.unsigned?.redacted_because) {
          return <RedactedContent reason={event.unsigned?.redacted_because.content.reason} />;
        }
        return (
          <MSticker
            content={getContent()}
            renderImageContent={(props) => (
              <ImageContent
                {...props}
                autoPlay={mediaAutoLoad}
                renderImage={(p) => <Image {...p} loading="lazy" />}
                renderViewer={(p) => <ImageViewer {...p} />}
              />
            )}
          />
        );
      },
      [StateEvent.RoomTombstone]: (event) => {
        const { content } = event;
        return (
          <Box grow="Yes" direction="Column">
            <Text size="T400" priority="300">
              {content.body
                ? `This room was upgraded. ${content.body}`
                : 'This room was upgraded to a newer version.'}
            </Text>
          </Box>
        );
      },
    },
    undefined,
    (event) => {
      if (event.unsigned?.redacted_because) {
        return <RedactedContent reason={event.unsigned?.redacted_because.content.reason} />;
      }
      return (
        <Box grow="Yes" direction="Column">
          <Text size="T400" priority="300">
            Unsupported event
          </Text>
        </Box>
      );
    }
  );

  const handleOpenClick: MouseEventHandler = (evt) => {
    const eventId = evt.currentTarget.getAttribute('data-event-id');
    if (!eventId) return;
    onOpen(room.roomId, eventId);
  };
  const [markReadState, markRead] = useAsyncCallback(
    useCallback(() => markAsReadFromExplicitUserAction(room.roomId), [room.roomId])
  );
  const handleMarkAsRead = () => {
    // The failure is rendered from `markReadState`.
    markRead().catch(() => {});
  };

  return (
    <Box direction="Column" gap="200">
      <Header size="300">
        <Box gap="200" grow="Yes">
          <Avatar size="200" radii="300">
            <RoomAvatar
              roomId={room.roomId}
              src={getRoomAvatarUrl(room, 96)}
              alt={room.name}
              renderFallback={() => (
                <RoomIcon
                  size="50"
                  roomType={room.getType()}
                  joinRule={normalizeRoomJoinRulePresentation(room.getJoinRule())}
                  filled
                />
              )}
            />
          </Avatar>
          <Text size="H4" truncate>
            {room.name}
          </Text>
        </Box>
        <Box shrink="No" gap="100">
          <RoomNotificationModeSwitcher roomId={room.roomId} value={roomNotificationMode}>
            {(handleOpen, opened, changing) => (
              <Button
                size="300"
                variant={opened ? 'Primary' : 'Secondary'}
                fill="Soft"
                outlined
                radii="300"
                onClick={handleOpen}
                aria-haspopup="menu"
                aria-expanded={opened}
                disabled={changing}
                before={<Icon size="100" src={getRoomNotificationModeIcon(roomNotificationMode)} />}
              >
                <Text size="B300">{t('modernization.notifications.notify', 'Notify')}</Text>
              </Button>
            )}
          </RoomNotificationModeSwitcher>
          {unread && (
            <Button
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              onClick={handleMarkAsRead}
              disabled={markReadState.status === AsyncStatus.Loading}
              before={<Icon size="100" src={Icons.CheckTwice} />}
            >
              <Text size="B300">Mark as read</Text>
            </Button>
          )}
        </Box>
      </Header>
      {markReadState.status === AsyncStatus.Error && (
        <InlineMessage tone="critical">
          Couldn&apos;t mark {room.name} as read. Try again.
        </InlineMessage>
      )}
      <Box direction="Column" gap="100">
        {notifications.map((notification) => {
          const { event } = notification;

          const displayName =
            getMemberDisplayName(room, event.sender) ??
            getMxIdLocalPart(event.sender) ??
            event.sender;
          const senderAvatarMxc = getMemberAvatarMxc(room, event.sender);
          const getContent = (() => event.content) as GetContentCallback;

          const relation = event.content['m.relates_to'];
          const replyEventId = relation?.['m.in_reply_to']?.event_id;
          const threadRootId = getThreadRootEventId(room.findEventById(event.event_id));
          const openEventId = threadRootId ?? event.event_id;

          const memberPowerTag = getMemberPowerTag(event.sender);
          const tagColor = memberPowerTag?.color
            ? accessibleTagColors?.get(memberPowerTag.color)
            : undefined;
          const tagIconSrc = memberPowerTag?.icon
            ? getPowerTagIconSrc(useAuthentication, memberPowerTag.icon)
            : undefined;

          const usernameColor = legacyUsernameColor ? colorMXID(event.sender) : tagColor;

          return (
            <SequenceCard
              key={notification.event.event_id}
              style={{ padding: config.space.S400 }}
              variant="SurfaceVariant"
              direction="Column"
            >
              <ModernLayout
                before={
                  <AvatarBase>
                    <Avatar size="300">
                      <UserAvatar
                        userId={event.sender}
                        src={
                          senderAvatarMxc
                            ? resolveMatrixThumbnailUrl(senderAvatarMxc, 48, {
                                useAuthentication,
                              })
                            : undefined
                        }
                        alt={displayName}
                        renderFallback={() => <Icon size="200" src={Icons.User} filled />}
                      />
                    </Avatar>
                  </AvatarBase>
                }
              >
                <Box gap="300" justifyContent="SpaceBetween" alignItems="Center" grow="Yes">
                  <Box gap="200" alignItems="Baseline">
                    <Box alignItems="Center" gap="200">
                      <Username style={{ color: usernameColor }}>
                        <Text as="span" truncate>
                          <UsernameBold>{displayName}</UsernameBold>
                        </Text>
                      </Username>
                      {tagIconSrc && <PowerIcon size="100" iconSrc={tagIconSrc} />}
                    </Box>
                    <Time
                      ts={event.origin_server_ts}
                      hour24Clock={hour24Clock}
                      dateFormatString={dateFormatString}
                    />
                  </Box>
                  <Box shrink="No" gap="200" alignItems="Center">
                    <Button
                      size="300"
                      data-event-id={openEventId}
                      onClick={handleOpenClick}
                      variant="Secondary"
                      fill="Soft"
                      outlined
                      radii="300"
                    >
                      <Text size="B300">Open</Text>
                    </Button>
                  </Box>
                </Box>
                {replyEventId && (
                  <Reply
                    room={room}
                    replyEventId={replyEventId}
                    threadRootId={threadRootId}
                    onClick={handleOpenClick}
                    getMemberPowerTag={getMemberPowerTag}
                    accessibleTagColors={accessibleTagColors}
                    legacyUsernameColor={legacyUsernameColor}
                  />
                )}
                {renderMatrixEvent(event.type, false, event, displayName, getContent)}
              </ModernLayout>
            </SequenceCard>
          );
        })}
      </Box>
    </Box>
  );
}

const useNotificationsSearchParams = (
  searchParams: URLSearchParams
): InboxNotificationsPathSearchParams =>
  useMemo(
    () => ({
      only: searchParams.get('only') ?? undefined,
    }),
    [searchParams]
  );

const DEFAULT_REFRESH_MS = 7000;

export function Notifications() {
  const { t } = useTranslation();
  const [mediaAutoLoad] = useSetting(settingsAtom, 'mediaAutoLoad');
  const [legacyUsernameColor] = useSetting(settingsAtom, 'legacyUsernameColor');
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');
  const screenSize = useScreenSizeContext();
  const hasCollapsibleRoomList = useHasCollapsibleRoomList();
  const showMobileBack = screenSize === ScreenSize.Mobile && !hasCollapsibleRoomList;
  const mDirects = useAtomValue(mDirectAtom);

  const { navigateRoom } = useRoomNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const notificationsSearchParams = useNotificationsSearchParams(searchParams);
  const scrollRef = useRef<HTMLDivElement>(null);
  const scrollTopAnchorRef = useRef<HTMLDivElement>(null);
  const [refreshIntervalTime, setRefreshIntervalTime] = useState(DEFAULT_REFRESH_MS);

  const onlyHighlight = notificationsSearchParams.only === 'highlight';
  const setOnlyHighlighted = (highlight: boolean) => {
    if (highlight) {
      setSearchParams(
        new URLSearchParams({
          only: 'highlight',
        })
      );
      return;
    }
    setSearchParams();
  };

  const [notificationTimeline, _loadTimeline, silentReloadTimeline] = useNotificationTimeline(
    24,
    onlyHighlight
  );
  const [timelineState, loadTimeline] = useAsyncCallback(_loadTimeline);
  const [markVisibleState, markVisibleRead] = useAsyncCallback(
    useCallback(async () => {
      await Promise.all(
        notificationTimeline.groups.map((group) => markAsReadFromExplicitUserAction(group.roomId))
      );
      await silentReloadTimeline();
    }, [notificationTimeline.groups, silentReloadTimeline])
  );

  const getGroupKey = useCallback(
    (index: number) => {
      const group = notificationTimeline.groups[index];
      return `${group.roomId}:${group.notifications[0].event.event_id}`;
    },
    [notificationTimeline.groups]
  );
  const { virtualizer, listRef, scrollMargin } = useSharedScrollVirtualizer(
    scrollRef,
    notificationTimeline.groups.length,
    getGroupKey,
    4
  );
  const vItems = virtualizer.getVirtualItems();

  useInterval(
    useCallback(() => {
      silentReloadTimeline();
    }, [silentReloadTimeline]),
    refreshIntervalTime
  );

  const handleScrollTopVisibility = useCallback(
    (onTop: boolean) => setRefreshIntervalTime(onTop ? DEFAULT_REFRESH_MS : -1),
    []
  );

  useEffect(() => {
    loadTimeline();
  }, [loadTimeline]);

  const lastVItem = vItems[vItems.length - 1];
  const lastVItemIndex: number | undefined = lastVItem?.index;
  useEffect(() => {
    if (
      timelineState.status === AsyncStatus.Success &&
      notificationTimeline.groups.length - 1 === lastVItemIndex &&
      notificationTimeline.nextToken
    ) {
      loadTimeline(notificationTimeline.nextToken);
    }
  }, [timelineState, notificationTimeline, lastVItemIndex, loadTimeline]);

  return (
    <Page>
      <PageHeader balance>
        <Box grow="Yes" gap="200">
          <Box grow="Yes" basis="No">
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
          <Box alignItems="Center" gap="200">
            {screenSize !== ScreenSize.Mobile && <Icon size="400" src={Icons.Message} />}
            <Text size="H3" truncate>
              Notification Messages
            </Text>
          </Box>
          <Box grow="Yes" basis="No" />
        </Box>
      </PageHeader>

      <Box style={{ position: 'relative' }} grow="Yes">
        <Scroll ref={scrollRef} hideTrack visibility="Hover">
          <PageContent>
            <PageContentCenter>
              <Box direction="Column" gap="200">
                <Box ref={scrollTopAnchorRef} direction="Column" gap="100">
                  <span data-spacing-node />
                  <Text size="L400">Filter</Text>
                  {/* Wraps to a second row in a narrow window rather than squeezing the labels. */}
                  <Box gap="200" wrap="Wrap" alignItems="Center" style={{ whiteSpace: 'nowrap' }}>
                    <SynaraSegmentedControl
                      label="Filter notifications"
                      value={onlyHighlight ? 'highlighted' : 'all'}
                      onChange={(next) => setOnlyHighlighted(next === 'highlighted')}
                      options={[
                        { value: 'all', label: 'All Notifications' },
                        { value: 'highlighted', label: 'Highlighted' },
                      ]}
                    />
                    <Button
                      size="300"
                      radii="300"
                      variant="Secondary"
                      fill="Soft"
                      outlined
                      onClick={markVisibleRead}
                      disabled={
                        notificationTimeline.groups.length === 0 ||
                        markVisibleState.status === AsyncStatus.Loading
                      }
                      before={<Icon size="100" src={Icons.CheckTwice} />}
                    >
                      <Text size="B300">
                        {t('modernization.notifications.mark_visible_read', 'Mark visible read')}
                      </Text>
                    </Button>
                  </Box>
                </Box>
                <ScrollTopContainer
                  scrollRef={scrollRef}
                  anchorRef={scrollTopAnchorRef}
                  onVisibilityChange={handleScrollTopVisibility}
                >
                  <IconButton
                    onClick={() => virtualizer.scrollToOffset(0)}
                    variant="SurfaceVariant"
                    radii="Pill"
                    outlined
                    size="300"
                    aria-label="Scroll to Top"
                  >
                    <Icon src={Icons.ChevronTop} size="300" />
                  </IconButton>
                </ScrollTopContainer>
                <div
                  ref={listRef}
                  style={{
                    position: 'relative',
                    height: virtualizer.getTotalSize(),
                  }}
                >
                  {vItems.map((vItem) => {
                    const group = notificationTimeline.groups[vItem.index];
                    if (!group) return null;
                    const groupRoom = getNativeRoom(group.roomId);
                    if (!groupRoom) return null;

                    return (
                      <VirtualTile
                        virtualItem={vItem}
                        scrollMargin={scrollMargin}
                        style={{ paddingTop: config.space.S500 }}
                        ref={virtualizer.measureElement}
                        key={vItem.key}
                      >
                        <RoomNotificationsGroupComp
                          room={groupRoom}
                          notifications={group.notifications}
                          mediaAutoLoad={mediaAutoLoad}
                          onOpen={navigateRoom}
                          legacyUsernameColor={
                            legacyUsernameColor || mDirects.has(groupRoom.roomId)
                          }
                          hour24Clock={hour24Clock}
                          dateFormatString={dateFormatString}
                        />
                      </VirtualTile>
                    );
                  })}
                </div>

                {timelineState.status === AsyncStatus.Success &&
                  notificationTimeline.groups.length === 0 && (
                    <Box
                      className={ContainerColor({ variant: 'SurfaceVariant' })}
                      style={{
                        padding: config.space.S300,
                        borderRadius: config.radii.R400,
                      }}
                      direction="Column"
                      gap="200"
                    >
                      <Text>No Notifications</Text>
                      <Text size="T200">
                        You don&apos;t have any new notifications to display yet.
                      </Text>
                    </Box>
                  )}

                {timelineState.status === AsyncStatus.Loading &&
                  notificationTimeline.groups.length === 0 && (
                    <Box direction="Column" gap="100">
                      {[...Array(8).keys()].map((key) => (
                        <SequenceCard
                          variant="SurfaceVariant"
                          key={key}
                          style={{ minHeight: toRem(80) }}
                        />
                      ))}
                    </Box>
                  )}
                {timelineState.status === AsyncStatus.Error && (
                  <Box
                    className={ContainerColor({ variant: 'SurfaceVariant' })}
                    style={{
                      padding: config.space.S400,
                      borderRadius: config.radii.R400,
                    }}
                    direction="Column"
                    gap="200"
                    alignItems="Start"
                  >
                    <InlineMessage tone="critical" role="alert">
                      {composerErrorMessage(
                        timelineState.error,
                        'Could not load notifications. Try again.'
                      )}
                    </InlineMessage>
                    <Button
                      size="300"
                      radii="300"
                      variant="Secondary"
                      fill="Soft"
                      outlined
                      onClick={() => void loadTimeline()}
                    >
                      <Text size="B300">Retry</Text>
                    </Button>
                  </Box>
                )}
              </Box>
            </PageContentCenter>
          </PageContent>
        </Scroll>
      </Box>
    </Page>
  );
}
