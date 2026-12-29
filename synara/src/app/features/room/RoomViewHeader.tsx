import React, {
  MouseEventHandler,
  forwardRef,
  useCallback,
  useEffect,
  useRef,
  useState,
} from 'react';
import classNames from 'classnames';
import { useAtom, useAtomValue } from 'jotai';
import FocusTrap from '../../components/FocusTrap';
import {
  Icon,
  Icons,
  IconSrc,
  Badge,
  Box,
  IconButton,
  Line,
  Menu,
  MenuItem,
  Overlay,
  OverlayBackdrop,
  OverlayCenter,
  PopOut,
  RectCords,
  Spinner,
  Text,
  Tooltip,
  TooltipProvider,
} from '../../components/ui';
import { toRem, config } from '../../theme';
import { useNavigate } from 'react-router-dom';
import { PageHeader, useHasCollapsibleRoomList } from '../../components/page';
import { UseStateProvider } from '../../components/UseStateProvider';
import { RoomTopicViewer } from '../../components/room-topic-viewer';
import { useRoom } from '../../hooks/useRoom';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { useSpaceOptionally } from '../../hooks/useSpace';
import { getHomeSearchPath, getSpaceSearchPath, withSearchParam } from '../../pages/pathUtils';
import { getCanonicalAliasOrRoomId, isRoomAlias } from '../../utils/matrix';
import { _SearchPathSearchParams } from '../../pages/paths';
import * as css from './RoomViewHeader.css';
import { useRoomUnread } from '../../state/hooks/unread';
import { usePowerLevelsContext } from '../../hooks/usePowerLevels';
import { markAsReadFromExplicitUserAction, markAsUnread } from '../../utils/notifications';
import { roomToUnreadAtom } from '../../state/room/roomToUnread';
import { copyToClipboard } from '../../utils/dom';
import { showToast } from '../../components/toast';
import { LeaveRoomPrompt } from '../../components/leave-room-prompt';
import { useRoomName, useRoomTopic } from '../../hooks/useRoomMeta';
import { ScreenSize, useScreenSizeContext } from '../../hooks/useScreenSize';
import { stopPropagation } from '../../utils/keyboard';
import { getMatrixToRoom } from '../../plugins/matrix-to';
import { getViaServers } from '../../plugins/via-servers';
import { BackRouteHandler } from '../../components/BackRouteHandler';
import { useRoomPinnedEvents } from '../../hooks/useRoomPinnedEvents';
import { pinnedEventCount, useNativePinnedEvents } from './nativePinnedEvents';
import { RoomPinMenu } from './room-pin-menu';
import { useOpenRoomSettings } from '../../state/hooks/roomSettings';
import { RoomNotificationModeSwitcher } from '../../components/RoomNotificationSwitcher';
import {
  getRoomNotificationMode,
  getRoomNotificationModeIcon,
  useRoomsNotificationPreferencesContext,
} from '../../hooks/useRoomsNotificationPreferences';
import { JumpToTime } from './jump-to-time';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { isSynaraDesktop } from '../../utils/desktop';
import { useRoomPermissions } from '../../hooks/useRoomPermissions';
import { InviteUserPrompt } from '../../components/invite-user-prompt';
import { ContainerColor } from '../../styles/ContainerColor.css';
import { getRoomNotesSummary } from '../../utils/roomNotes';
import { roomNotesContentAtom } from '../../state/roomNotesList';
import { RoomNotesPanel } from './room-notes/RoomNotesPanel';
import { RoomThreadListPanel } from './RoomThreadListPanel';
import type { RoomSidePanelType } from './RoomSidePanel';
import * as depthCss from '../../styles/Depth.css';
import { useNativeRoomSummary } from '../../state/room-list/roomList';
import { PersonGlyph, roomGlyphFor } from '../../components/room-glyph';
import {
  snapshotRtcTransportsNative,
  type NativeRtcTransportsSnapshot,
} from '../matrix-rtc/nativeRtcTransports';
import {
  activeCallChromeCopy,
  rtcCallAvailabilityCopy,
  startCallDisabledReason,
} from '../matrix-rtc/liveCallChrome';
import { ShowRoomListButton } from '../../features/room-list-pane/RoomListToggleButton';
import { useElementSizeObserver } from '../../hooks/useElementSizeObserver';
import { pinnedRoomHeaderToolsAtom } from '../../state/roomHeaderTools';
import {
  toggleRoomHeaderToolPin,
  visibleRoomHeaderTools,
  type RoomHeaderToolId,
} from './roomHeaderTools';
import { LiveVoiceHeaderButton } from './LiveVoiceBar';

/** One of the room's tools: a header button when pinned and it fits, and a row in More options. */
export type RoomHeaderTool = {
  id: RoomHeaderToolId;
  /** Its plain name, for "Keep Search in the header". */
  name: string;
  /** Its accessible name and menu label; may carry a count or a state. */
  label: string;
  tooltip: string;
  icon: IconSrc;
  /** Open or active: shown in More options, and by the dot on it. */
  pressed?: boolean;
  /** `aria-pressed` and a filled icon on the header button, for tools that toggle. */
  headerPressed?: boolean;
  badge?: { text: string | number; variant: 'Secondary' | 'Warning' };
  /** `anchor`: the pressed button, or More options when chosen from its menu. */
  onSelect: (anchor: RectCords | undefined) => void;
};

/** A tool as More options lists it. */
type RoomMenuTool = RoomHeaderTool & { pinned: boolean; onTogglePin: () => void };

type Room = ReturnType<typeof useRoom>;

type RoomMenuProps = {
  room: Room;
  requestClose: () => void;
  /** The room's tools, each with its pin; `moreAnchor` is where their menus open from here. */
  tools: RoomMenuTool[];
  moreAnchor: () => RectCords | undefined;
};
const RoomMenu = forwardRef<HTMLDivElement, RoomMenuProps>(
  ({ room, requestClose, tools, moreAnchor }, ref) => {
    const unread = useRoomUnread(room.roomId, roomToUnreadAtom);
    const powerLevels = usePowerLevelsContext();

    const permissions = useRoomPermissions(powerLevels);
    const canInvite = permissions.action('invite');
    const notificationPreferences = useRoomsNotificationPreferencesContext();
    const notificationMode = getRoomNotificationMode(notificationPreferences, room.roomId);
    const { navigateRoom } = useRoomNavigate();

    const [invitePrompt, setInvitePrompt] = useState(false);
    const [readError, setReadError] = useState<string>();
    const [readBusy, setReadBusy] = useState(false);

    const handleMarkAsRead = async () => {
      if (readBusy) return;
      setReadError(undefined);
      setReadBusy(true);
      try {
        await markAsReadFromExplicitUserAction(room.roomId);
        requestClose();
      } catch {
        setReadError("Couldn't mark this channel as read.");
      } finally {
        setReadBusy(false);
      }
    };

    const handleMarkAsUnread = async () => {
      if (readBusy) return;
      setReadError(undefined);
      setReadBusy(true);
      try {
        await markAsUnread(room.roomId);
        requestClose();
      } catch {
        setReadError("Couldn't mark this channel as unread.");
      } finally {
        setReadBusy(false);
      }
    };

    const handleInvite = () => {
      setInvitePrompt(true);
    };

    const handleCopyLink = async () => {
      const roomIdOrAlias = getCanonicalAliasOrRoomId(room.roomId);
      const viaServers = isRoomAlias(roomIdOrAlias) ? undefined : await getViaServers(room);
      copyToClipboard(getMatrixToRoom(roomIdOrAlias, viaServers));
      showToast('Link copied');
      requestClose();
    };

    const openSettings = useOpenRoomSettings();
    const parentSpace = useSpaceOptionally();
    const handleOpenSettings = () => {
      openSettings(room.roomId, parentSpace?.roomId);
      requestClose();
    };

    return (
      <Menu
        ref={ref}
        className={depthCss.floatingSurface}
        style={{
          maxWidth: toRem(240),
          width: '100vw',
          // A short window scrolls the menu rather than cutting off its last items.
          maxHeight: `calc(100vh - ${toRem(16)})`,
          overflowY: 'auto',
        }}
      >
        <Box
          direction="Column"
          gap="100"
          style={{ padding: config.space.S100 }}
          role="group"
          aria-label="Room tools"
        >
          {tools.map((tool) => (
            <div key={tool.id} className={css.MenuToolRow} data-room-menu-tool={tool.id}>
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                style={{ flexGrow: 1, minWidth: 0 }}
                before={<Icon size="100" src={tool.icon} filled={tool.pressed} />}
                className={depthCss.quietInteractiveSurface}
                aria-pressed={tool.pressed}
                onClick={() => {
                  const anchor = moreAnchor();
                  requestClose();
                  tool.onSelect(anchor);
                }}
              >
                <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                  {tool.label}
                </Text>
              </MenuItem>
              <TooltipProvider
                position="Left"
                offset={4}
                delay={400}
                tooltip={
                  <Tooltip>
                    <Text size="T300">{tool.pinned ? 'In the header' : 'Keep in the header'}</Text>
                  </Tooltip>
                }
              >
                {(triggerRef) => (
                  <IconButton
                    ref={triggerRef}
                    size="300"
                    variant="Surface"
                    fill="None"
                    radii="300"
                    className={classNames(depthCss.quietInteractiveSurface, css.MenuToolPin)}
                    aria-pressed={tool.pinned}
                    aria-label={`Keep ${tool.name} in the header`}
                    onClick={tool.onTogglePin}
                  >
                    <Icon size="100" src={Icons.Star} filled={tool.pinned} />
                  </IconButton>
                )}
              </TooltipProvider>
            </div>
          ))}
        </Box>
        <Line variant="Surface" size="300" />
        {invitePrompt && (
          <InviteUserPrompt
            room={room}
            requestClose={() => {
              setInvitePrompt(false);
              requestClose();
            }}
          />
        )}
        <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={() => {
              if (unread) void handleMarkAsRead();
              else void handleMarkAsUnread();
            }}
            disabled={readBusy}
            size="300"
            after={<Icon size="100" src={unread ? Icons.CheckTwice : Icons.MessageUnread} />}
            radii="300"
            className={depthCss.quietInteractiveSurface}
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              {unread ? 'Mark as read' : 'Mark as unread'}
            </Text>
          </MenuItem>
          {readError && (
            <Text as="p" size="T200" role="alert" style={{ paddingInline: config.space.S200 }}>
              {readError}
            </Text>
          )}
          <RoomNotificationModeSwitcher roomId={room.roomId} value={notificationMode}>
            {(handleOpen, opened, changing) => (
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                after={
                  changing ? (
                    <Spinner size="100" variant="Secondary" />
                  ) : (
                    <Icon size="100" src={getRoomNotificationModeIcon(notificationMode)} />
                  )
                }
                radii="300"
                className={depthCss.quietInteractiveSurface}
                aria-pressed={opened}
                onClick={handleOpen}
              >
                <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                  Notifications
                </Text>
              </MenuItem>
            )}
          </RoomNotificationModeSwitcher>
        </Box>
        <Line variant="Surface" size="300" />
        <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
          <MenuItem
            onClick={handleInvite}
            variant="Surface"
            fill="None"
            size="300"
            after={<Icon size="100" src={Icons.UserPlus} />}
            radii="300"
            className={depthCss.quietInteractiveSurface}
            aria-pressed={invitePrompt}
            disabled={!canInvite}
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Invite
            </Text>
          </MenuItem>
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={handleCopyLink}
            size="300"
            after={<Icon size="100" src={Icons.Link} />}
            radii="300"
            className={depthCss.quietInteractiveSurface}
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Copy link
            </Text>
          </MenuItem>
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={handleOpenSettings}
            size="300"
            after={<Icon size="100" src={Icons.Setting} />}
            radii="300"
            className={depthCss.quietInteractiveSurface}
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Room settings
            </Text>
          </MenuItem>
          <UseStateProvider initial={false}>
            {(promptJump, setPromptJump) => (
              <>
                <MenuItem
                  variant="Surface"
                  fill="None"
                  onClick={() => setPromptJump(true)}
                  size="300"
                  after={<Icon size="100" src={Icons.RecentClock} />}
                  radii="300"
                  className={depthCss.quietInteractiveSurface}
                  aria-pressed={promptJump}
                >
                  <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                    Jump to time
                  </Text>
                </MenuItem>
                {promptJump && (
                  <JumpToTime
                    onSubmit={(eventId) => {
                      setPromptJump(false);
                      navigateRoom(room.roomId, eventId);
                      requestClose();
                    }}
                    onCancel={() => setPromptJump(false)}
                  />
                )}
              </>
            )}
          </UseStateProvider>
        </Box>
        <Line variant="Surface" size="300" />
        <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
          <UseStateProvider initial={false}>
            {(promptLeave, setPromptLeave) => (
              <>
                <MenuItem
                  onClick={() => setPromptLeave(true)}
                  variant="Critical"
                  fill="None"
                  size="300"
                  after={<Icon size="100" src={Icons.ArrowGoLeft} />}
                  radii="300"
                  className={depthCss.quietInteractiveSurface}
                  aria-pressed={promptLeave}
                >
                  <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                    Leave room
                  </Text>
                </MenuItem>
                {promptLeave && (
                  <LeaveRoomPrompt
                    roomId={room.roomId}
                    onDone={requestClose}
                    onCancel={() => setPromptLeave(false)}
                  />
                )}
              </>
            )}
          </UseStateProvider>
        </Box>
      </Menu>
    );
  }
);

const RoomCallMenu = forwardRef<HTMLDivElement>((_, ref) => {
  const room = useRoom();
  const nativeRoom = useNativeRoomSummary(room.roomId);
  const [snapshot, setSnapshot] = useState<NativeRtcTransportsSnapshot | null>(null);

  useEffect(() => {
    let cancelled = false;
    snapshotRtcTransportsNative()
      .then((next) => {
        if (!cancelled) setSnapshot(next);
      })
      .catch(() => {
        if (!cancelled) setSnapshot(null);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const status = snapshot?.status ?? null;
  const activeCopy = activeCallChromeCopy({
    hasActiveCall: nativeRoom?.hasActiveCall === true,
    liveParticipantCount: nativeRoom?.activeCallParticipantCount ?? 0,
  });

  return (
    <Menu
      ref={ref}
      className={depthCss.floatingSurface}
      style={{ maxWidth: toRem(320), width: '100vw' }}
    >
      <Box direction="Column" gap="200" style={{ padding: config.space.S200 }}>
        <Text size="L400">Call</Text>
        <Text size="T200" priority="300">
          {rtcCallAvailabilityCopy({
            status,
            transports: snapshot?.transports,
          })}
        </Text>
        {activeCopy && (
          <Text size="T200" priority="300">
            {activeCopy}
          </Text>
        )}
      </Box>
      <Line variant="Surface" size="300" />
      <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
        <MenuItem
          variant="Surface"
          fill="None"
          size="300"
          radii="300"
          disabled
          className={depthCss.quietInteractiveSurface}
          after={<Icon size="100" src={Icons.Phone} />}
        >
          <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
            Start call
          </Text>
        </MenuItem>
        <Text size="T200" priority="300" style={{ padding: `0 ${config.space.S100}` }}>
          {startCallDisabledReason({ status })}
        </Text>
      </Box>
    </Menu>
  );
});

type RoomViewHeaderProps = {
  activeSidePanel?: RoomSidePanelType | 'members';
  onToggleSidePanel?: (panel: RoomSidePanelType) => void;
  onToggleMembers?: () => void;
};

export function RoomViewHeader({
  activeSidePanel,
  onToggleSidePanel,
  onToggleMembers,
}: RoomViewHeaderProps) {
  const navigate = useNavigate();
  const screenSize = useScreenSizeContext();
  const hasCollapsibleRoomList = useHasCollapsibleRoomList();
  const showMobileBack = screenSize === ScreenSize.Mobile && !hasCollapsibleRoomList;
  const room = useRoom();
  const space = useSpaceOptionally();
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  const [callMenuAnchor, setCallMenuAnchor] = useState<RectCords>();
  const [pinMenuAnchor, setPinMenuAnchor] = useState<RectCords>();
  const [notesOverlayOpen, setNotesOverlayOpen] = useState(false);
  const [threadsOverlayOpen, setThreadsOverlayOpen] = useState(false);
  const headerRef = useRef<HTMLDivElement>(null);
  const moreRef = useRef<HTMLButtonElement>(null);
  // 0 until measured: every pinned tool shows, as it does in a wide header.
  const [headerWidth, setHeaderWidth] = useState(0);
  useElementSizeObserver(
    useCallback(() => headerRef.current, []),
    useCallback((width: number) => setHeaderWidth(width), [])
  );
  const [pinnedTools, setPinnedTools] = useAtom(pinnedRoomHeaderToolsAtom);

  const jsPinnedEvents = useRoomPinnedEvents(room);
  const nativePinned = useNativePinnedEvents(room);
  const pinnedCount = pinnedEventCount(nativePinned, jsPinnedEvents);
  const notesContent = useAtomValue(roomNotesContentAtom);
  const notesSummary = getRoomNotesSummary(notesContent, room.roomId);
  const name = useRoomName(room);
  const topic = useRoomTopic(room);
  const nativeSummary = useNativeRoomSummary(room.roomId);
  const glyph = roomGlyphFor(nativeSummary, name);
  const hasActiveCall = (nativeSummary?.activeCallParticipantCount ?? 0) > 0;

  const [peopleDrawer, setPeopleDrawer] = useSetting(settingsAtom, 'isPeopleDrawer');
  // With a room's own toggle (Room), what is on screen; else the drawer setting.
  const membersOpen = onToggleMembers ? activeSidePanel === 'members' : peopleDrawer;
  const pinsOpen = activeSidePanel === 'pins' || !!pinMenuAnchor;
  const notesOpen = activeSidePanel === 'notes' || notesOverlayOpen;
  const threadsOpen = activeSidePanel === 'threads' || threadsOverlayOpen;
  const widgetsOpen = activeSidePanel === 'widgets';
  const sharedOpen = activeSidePanel === 'shared';

  const handleSearchClick = () => {
    if (onToggleSidePanel) {
      onToggleSidePanel('search');
      return;
    }
    const searchParams: _SearchPathSearchParams = {
      rooms: room.roomId,
    };
    const path = space
      ? getSpaceSearchPath(getCanonicalAliasOrRoomId(space.roomId))
      : getHomeSearchPath();
    navigate(withSearchParam(path, searchParams));
  };

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  const openPins = (anchor: RectCords | undefined) => {
    if (onToggleSidePanel) {
      onToggleSidePanel('pins');
      return;
    }
    setPinMenuAnchor(anchor);
  };

  const handleOpenNotes = () => {
    if (onToggleSidePanel) {
      onToggleSidePanel('notes');
      return;
    }
    setNotesOverlayOpen(true);
  };

  const handleOpenThreads = () => {
    if (onToggleSidePanel) {
      onToggleSidePanel('threads');
      return;
    }
    setThreadsOverlayOpen(true);
  };

  const handleMemberToggle = () => {
    if (onToggleMembers) {
      onToggleMembers();
      return;
    }
    setPeopleDrawer(!peopleDrawer);
  };
  const showMembersButton = !!onToggleMembers || screenSize === ScreenSize.Desktop;
  const pinnedLabel = pinnedCount > 0 ? `Pinned Messages, ${pinnedCount}` : 'Pinned Messages';

  const callTool: RoomHeaderTool = {
    id: 'call',
    name: 'Call',
    label: 'Call',
    tooltip: 'Call',
    icon: Icons.Phone,
    headerPressed: !!callMenuAnchor,
    onSelect: (anchor) => setCallMenuAnchor(anchor),
  };
  const tools: RoomHeaderTool[] = [
    ...(hasActiveCall ? [callTool] : []),
    ...(isSynaraDesktop() && onToggleSidePanel
      ? [
          {
            id: 'widgets' as const,
            name: 'Widgets',
            label: 'Widgets',
            tooltip: 'Widgets',
            icon: Icons.Code,
            pressed: widgetsOpen,
            headerPressed: widgetsOpen,
            onSelect: () => onToggleSidePanel('widgets'),
          },
        ]
      : []),
    {
      id: 'search',
      name: 'Search',
      label: 'Search',
      tooltip: 'Search',
      icon: Icons.Search,
      onSelect: handleSearchClick,
    },
    {
      id: 'threads',
      name: 'Threads',
      label: 'Threads',
      tooltip: 'Threads',
      icon: Icons.Thread,
      pressed: threadsOpen,
      headerPressed: threadsOpen,
      onSelect: handleOpenThreads,
    },
    {
      id: 'pins',
      name: 'Pinned Messages',
      label: pinnedLabel,
      tooltip: 'Pinned Messages',
      icon: Icons.Pin,
      pressed: pinsOpen,
      headerPressed: pinsOpen,
      badge: pinnedCount > 0 ? { text: pinnedCount, variant: 'Secondary' } : undefined,
      onSelect: openPins,
    },
    ...(onToggleSidePanel
      ? [
          {
            id: 'shared' as const,
            name: 'Links & Files',
            label: 'Links & Files',
            tooltip: 'Links & Files',
            icon: Icons.Link,
            pressed: sharedOpen,
            headerPressed: sharedOpen,
            onSelect: () => onToggleSidePanel('shared'),
          },
        ]
      : []),
    {
      id: 'notes',
      name: 'Personal Notes',
      label: 'Personal Notes',
      tooltip: 'Personal Notes',
      icon: Icons.Pencil,
      pressed: notesOpen,
      headerPressed: notesOpen,
      badge:
        notesSummary.total > 0
          ? {
              text: notesSummary.activeTodos || notesSummary.total,
              variant: notesSummary.activeTodos > 0 ? 'Warning' : 'Secondary',
            }
          : undefined,
      onSelect: handleOpenNotes,
    },
    ...(showMembersButton
      ? [
          {
            id: 'members' as const,
            name: 'Members',
            label: membersOpen ? 'Hide Members' : 'Show Members',
            tooltip: membersOpen ? 'Hide Members' : 'Show Members',
            icon: Icons.User,
            pressed: membersOpen,
            onSelect: handleMemberToggle,
          },
        ]
      : []),
  ];
  const shownTools = visibleRoomHeaderTools(
    pinnedTools,
    tools.map((tool) => tool.id),
    headerWidth
  );
  // A tool that is open but not in the header: the dot on More options says so.
  const hiddenToolOpen = tools.some(
    (tool) => tool.id !== 'call' && tool.pressed === true && !shownTools.includes(tool.id)
  );
  const menuTools: RoomMenuTool[] = tools.map((tool) => ({
    ...tool,
    pinned: pinnedTools.includes(tool.id),
    onTogglePin: () => setPinnedTools(toggleRoomHeaderToolPin(pinnedTools, tool.id)),
  }));

  return (
    <PageHeader
      ref={headerRef}
      data-tauri-drag-region
      className={ContainerColor({ variant: 'SurfaceVariant' })}
      balance={showMobileBack}
    >
      <Box grow="Yes" gap="300">
        {showMobileBack && (
          <BackRouteHandler>
            {(onBack) => (
              <Box shrink="No" alignItems="Center">
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  onClick={onBack}
                  aria-label="Back"
                >
                  <Icon src={Icons.ArrowLeft} />
                </IconButton>
              </Box>
            )}
          </BackRouteHandler>
        )}
        <ShowRoomListButton />
        <Box grow="Yes" alignItems="Center" gap="300" style={{ minWidth: 0 }}>
          {!showMobileBack &&
            (glyph.kind === 'person' ? (
              <PersonGlyph className={css.RoomPersonGlyph} glyph={glyph} />
            ) : (
              <Text as="span" className={css.RoomChannelGlyph} aria-hidden="true">
                #
              </Text>
            ))}
          <Box direction="Column" style={{ minWidth: 0 }}>
            <Text as="h1" size="H5" className={css.RoomTitle} truncate>
              {name}
            </Text>
            {topic && (
              <UseStateProvider initial={false}>
                {(viewTopic, setViewTopic) => (
                  <>
                    <Overlay open={viewTopic} backdrop={<OverlayBackdrop />}>
                      <OverlayCenter>
                        <FocusTrap
                          focusTrapOptions={{
                            initialFocus: false,
                            clickOutsideDeactivates: true,
                            onDeactivate: () => setViewTopic(false),
                            escapeDeactivates: stopPropagation,
                          }}
                        >
                          <RoomTopicViewer
                            name={name}
                            topic={topic}
                            requestClose={() => setViewTopic(false)}
                          />
                        </FocusTrap>
                      </OverlayCenter>
                    </Overlay>
                    <Text
                      as="button"
                      type="button"
                      onClick={() => setViewTopic(true)}
                      className={css.HeaderTopic}
                      size="T200"
                      priority="300"
                      truncate
                    >
                      {topic}
                    </Text>
                  </>
                )}
              </UseStateProvider>
            )}
          </Box>
          <div
            style={{ flexGrow: 1, alignSelf: 'stretch', minWidth: 0 }}
            data-tauri-drag-region
            data-synara-window-drag
          />
        </Box>

        <Box shrink="No" alignItems="Center">
          <LiveVoiceHeaderButton roomId={room.roomId} />
          {tools.map((tool) => {
            const shown = shownTools.includes(tool.id);
            return (
              <span
                key={tool.id}
                className={css.HeaderTool}
                data-shown={shown}
                data-room-header-tool={tool.id}
              >
                <TooltipProvider
                  position="Bottom"
                  offset={4}
                  tooltip={
                    <Tooltip>
                      <Text>{tool.tooltip}</Text>
                    </Tooltip>
                  }
                >
                  {(triggerRef) => (
                    <IconButton
                      className={depthCss.quietInteractiveSurface}
                      fill="None"
                      style={tool.badge ? { position: 'relative' } : undefined}
                      ref={triggerRef}
                      onClick={(evt) => tool.onSelect(evt.currentTarget.getBoundingClientRect())}
                      aria-label={tool.label}
                      aria-pressed={tool.headerPressed}
                      tabIndex={shown ? undefined : -1}
                    >
                      {tool.badge && (
                        <Badge
                          style={{
                            position: 'absolute',
                            left: toRem(3),
                            top: toRem(3),
                          }}
                          variant={tool.badge.variant}
                          size="400"
                          fill="Solid"
                          radii="Pill"
                        >
                          <Text as="span" size="L400">
                            {tool.badge.text}
                          </Text>
                        </Badge>
                      )}
                      <Icon size="400" src={tool.icon} filled={tool.headerPressed} />
                    </IconButton>
                  )}
                </TooltipProvider>
              </span>
            );
          })}
          <PopOut
            anchor={callMenuAnchor}
            position="Bottom"
            content={
              <FocusTrap
                focusTrapOptions={{
                  initialFocus: false,
                  onDeactivate: () => setCallMenuAnchor(undefined),
                  clickOutsideDeactivates: true,
                  isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
                  isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
                  escapeDeactivates: stopPropagation,
                }}
              >
                <RoomCallMenu />
              </FocusTrap>
            }
          />
          {!onToggleSidePanel && (
            <Overlay open={threadsOverlayOpen} backdrop={<OverlayBackdrop />}>
              <OverlayCenter>
                <FocusTrap
                  focusTrapOptions={{
                    initialFocus: false,
                    onDeactivate: () => setThreadsOverlayOpen(false),
                    clickOutsideDeactivates: true,
                    escapeDeactivates: stopPropagation,
                  }}
                >
                  <RoomThreadListPanel requestClose={() => setThreadsOverlayOpen(false)} />
                </FocusTrap>
              </OverlayCenter>
            </Overlay>
          )}
          {!onToggleSidePanel && (
            <PopOut
              anchor={pinMenuAnchor}
              position="Bottom"
              content={
                <FocusTrap
                  focusTrapOptions={{
                    initialFocus: false,
                    onDeactivate: () => setPinMenuAnchor(undefined),
                    clickOutsideDeactivates: true,
                    isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
                    isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
                    escapeDeactivates: stopPropagation,
                  }}
                >
                  <RoomPinMenu
                    room={room as unknown as React.ComponentProps<typeof RoomPinMenu>['room']}
                    requestClose={() => setPinMenuAnchor(undefined)}
                  />
                </FocusTrap>
              }
            />
          )}
          {!onToggleSidePanel && (
            <Overlay open={notesOverlayOpen} backdrop={<OverlayBackdrop />}>
              <OverlayCenter>
                <FocusTrap
                  focusTrapOptions={{
                    initialFocus: false,
                    onDeactivate: () => setNotesOverlayOpen(false),
                    clickOutsideDeactivates: true,
                    escapeDeactivates: stopPropagation,
                  }}
                >
                  <RoomNotesPanel room={room} requestClose={() => setNotesOverlayOpen(false)} />
                </FocusTrap>
              </OverlayCenter>
            </Overlay>
          )}

          <TooltipProvider
            position="Bottom"
            align="End"
            offset={4}
            tooltip={
              <Tooltip>
                <Text>More Options</Text>
              </Tooltip>
            }
          >
            {(triggerRef) => (
              <span className={css.HeaderMore}>
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  onClick={handleOpenMenu}
                  ref={(el: HTMLButtonElement | null) => {
                    triggerRef(el);
                    moreRef.current = el;
                  }}
                  aria-label="More Options"
                  aria-pressed={!!menuAnchor}
                >
                  <Icon size="400" src={Icons.VerticalDots} filled={!!menuAnchor} />
                </IconButton>
                {hiddenToolOpen && (
                  <span
                    className={css.HeaderMoreDot}
                    data-testid="room-header-more-dot"
                    aria-hidden="true"
                  />
                )}
              </span>
            )}
          </TooltipProvider>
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
                <RoomMenu
                  room={room}
                  tools={menuTools}
                  moreAnchor={() => moreRef.current?.getBoundingClientRect()}
                  requestClose={() => setMenuAnchor(undefined)}
                />
              </FocusTrap>
            }
          />
        </Box>
      </Box>
    </PageHeader>
  );
}
