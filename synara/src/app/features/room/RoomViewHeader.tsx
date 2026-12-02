import React, {
  MouseEventHandler,
  forwardRef,
  useCallback,
  useEffect,
  useRef,
  useState,
} from 'react';
import { useAtomValue } from 'jotai';
import FocusTrap from '../../components/FocusTrap';
import {
  Box,
  Text,
  Overlay,
  OverlayCenter,
  OverlayBackdrop,
  IconButton,
  Icon,
  Icons,
  Tooltip,
  TooltipProvider,
  Menu,
  MenuItem,
  toRem,
  config,
  Line,
  PopOut,
  RectCords,
  Badge,
  IconSrc,
  Spinner,
} from 'folds';
import { useNavigate } from 'react-router-dom';
import { PageHeader } from '../../components/page';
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

/**
 * Below this header width the room's tools (search, threads, pins, notes,
 * members, widgets) move into More options, so the title and the remaining
 * buttons fit a narrow window or a room squeezed by the list and a side pane.
 */
export const ROOM_HEADER_COMPACT_WIDTH = 600;

/** A room tool listed in More options when the header is compact. */
export type RoomHeaderTool = {
  label: string;
  icon: IconSrc;
  pressed?: boolean;
  onSelect: () => void;
};

type Room = ReturnType<typeof useRoom>;

type RoomMenuProps = {
  room: Room;
  requestClose: () => void;
  /** The header's tool buttons, listed first when the header is too narrow for them. */
  tools?: RoomHeaderTool[];
};
const RoomMenu = forwardRef<HTMLDivElement, RoomMenuProps>(({ room, requestClose, tools }, ref) => {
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
        maxWidth: toRem(tools?.length ? 220 : 160),
        width: '100vw',
        // A short window scrolls the menu rather than cutting off its last items.
        maxHeight: `calc(100vh - ${toRem(16)})`,
        overflowY: 'auto',
      }}
    >
      {tools && tools.length > 0 && (
        <>
          <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
            {tools.map((tool) => (
              <MenuItem
                key={tool.label}
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                after={<Icon size="100" src={tool.icon} filled={tool.pressed} />}
                className={depthCss.quietInteractiveSurface}
                aria-pressed={tool.pressed}
                onClick={() => {
                  requestClose();
                  tool.onSelect();
                }}
              >
                <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                  {tool.label}
                </Text>
              </MenuItem>
            ))}
          </Box>
          <Line variant="Surface" size="300" />
        </>
      )}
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
});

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
  const room = useRoom();
  const space = useSpaceOptionally();
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  const [callMenuAnchor, setCallMenuAnchor] = useState<RectCords>();
  const [pinMenuAnchor, setPinMenuAnchor] = useState<RectCords>();
  const [notesOverlayOpen, setNotesOverlayOpen] = useState(false);
  const [threadsOverlayOpen, setThreadsOverlayOpen] = useState(false);
  const headerRef = useRef<HTMLDivElement>(null);
  const moreRef = useRef<HTMLButtonElement>(null);
  const [compact, setCompact] = useState(false);
  useElementSizeObserver(
    useCallback(() => headerRef.current, []),
    useCallback((width: number) => setCompact(width > 0 && width < ROOM_HEADER_COMPACT_WIDTH), [])
  );

  const jsPinnedEvents = useRoomPinnedEvents(room);
  const nativePinned = useNativePinnedEvents(room);
  const pinnedCount = pinnedEventCount(nativePinned, jsPinnedEvents);
  const notesContent = useAtomValue(roomNotesContentAtom);
  const notesSummary = getRoomNotesSummary(notesContent, room.roomId);
  const name = useRoomName(room);
  const topic = useRoomTopic(room);
  const glyph = roomGlyphFor(useNativeRoomSummary(room.roomId), name);

  const [peopleDrawer, setPeopleDrawer] = useSetting(settingsAtom, 'isPeopleDrawer');
  // With a room's own toggle (Room), what is on screen; else the drawer setting.
  const membersOpen = onToggleMembers ? activeSidePanel === 'members' : peopleDrawer;
  const pinsOpen = activeSidePanel === 'pins' || !!pinMenuAnchor;
  const notesOpen = activeSidePanel === 'notes' || notesOverlayOpen;
  const threadsOpen = activeSidePanel === 'threads' || threadsOverlayOpen;
  const widgetsOpen = activeSidePanel === 'widgets';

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

  const handleOpenCallMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setCallMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  const openPins = (anchor: RectCords | undefined) => {
    if (onToggleSidePanel) {
      onToggleSidePanel('pins');
      return;
    }
    setPinMenuAnchor(anchor);
  };
  const handleOpenPinMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    openPins(evt.currentTarget.getBoundingClientRect());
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

  // Compact: the same tools, listed in More options.
  const tools: RoomHeaderTool[] | undefined = compact
    ? [
        { label: 'Search', icon: Icons.Search, onSelect: handleSearchClick },
        {
          label: 'Threads',
          icon: Icons.Thread,
          pressed: threadsOpen,
          onSelect: handleOpenThreads,
        },
        {
          label: pinnedLabel,
          icon: Icons.Pin,
          pressed: pinsOpen,
          onSelect: () => openPins(moreRef.current?.getBoundingClientRect()),
        },
        {
          label: 'Personal Notes',
          icon: Icons.Pencil,
          pressed: notesOpen,
          onSelect: handleOpenNotes,
        },
        ...(showMembersButton
          ? [
              {
                label: membersOpen ? 'Hide Members' : 'Show Members',
                icon: Icons.User,
                pressed: membersOpen,
                onSelect: handleMemberToggle,
              },
            ]
          : []),
        ...(isSynaraDesktop() && onToggleSidePanel
          ? [
              {
                label: 'Widgets',
                icon: Icons.Code,
                pressed: widgetsOpen,
                onSelect: () => onToggleSidePanel('widgets'),
              },
            ]
          : []),
      ]
    : undefined;

  return (
    <PageHeader
      ref={headerRef}
      data-tauri-drag-region
      data-compact={compact || undefined}
      className={ContainerColor({ variant: 'SurfaceVariant' })}
      balance={screenSize === ScreenSize.Mobile}
    >
      <Box grow="Yes" gap="300">
        {screenSize === ScreenSize.Mobile && (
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
          {screenSize !== ScreenSize.Mobile &&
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

        <Box shrink="No">
          <TooltipProvider
            position="Bottom"
            offset={4}
            tooltip={
              <Tooltip>
                <Text>Call</Text>
              </Tooltip>
            }
          >
            {(triggerRef) => (
              <IconButton
                className={depthCss.quietInteractiveSurface}
                fill="None"
                ref={triggerRef}
                onClick={handleOpenCallMenu}
                aria-label="Call"
                aria-pressed={!!callMenuAnchor}
              >
                <Icon size="400" src={Icons.Phone} filled={!!callMenuAnchor} />
              </IconButton>
            )}
          </TooltipProvider>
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
          {!compact && isSynaraDesktop() && onToggleSidePanel && (
            <TooltipProvider
              position="Bottom"
              offset={4}
              tooltip={
                <Tooltip>
                  <Text>Widgets</Text>
                </Tooltip>
              }
            >
              {(triggerRef) => (
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  ref={triggerRef}
                  onClick={() => onToggleSidePanel('widgets')}
                  aria-label="Widgets"
                  aria-pressed={widgetsOpen}
                >
                  <Icon size="400" src={Icons.Code} filled={widgetsOpen} />
                </IconButton>
              )}
            </TooltipProvider>
          )}
          {!compact && (
            <TooltipProvider
              position="Bottom"
              offset={4}
              tooltip={
                <Tooltip>
                  <Text>Search</Text>
                </Tooltip>
              }
            >
              {(triggerRef) => (
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  ref={triggerRef}
                  onClick={handleSearchClick}
                  aria-label="Search"
                >
                  <Icon size="400" src={Icons.Search} />
                </IconButton>
              )}
            </TooltipProvider>
          )}
          {!compact && (
            <TooltipProvider
              position="Bottom"
              offset={4}
              tooltip={
                <Tooltip>
                  <Text>Threads</Text>
                </Tooltip>
              }
            >
              {(triggerRef) => (
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  ref={triggerRef}
                  onClick={handleOpenThreads}
                  aria-label="Threads"
                  aria-pressed={threadsOpen}
                >
                  <Icon size="400" src={Icons.Thread} filled={threadsOpen} />
                </IconButton>
              )}
            </TooltipProvider>
          )}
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
          {!compact && (
            <TooltipProvider
              position="Bottom"
              offset={4}
              tooltip={
                <Tooltip>
                  <Text>Pinned Messages</Text>
                </Tooltip>
              }
            >
              {(triggerRef) => (
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  style={{ position: 'relative' }}
                  onClick={handleOpenPinMenu}
                  ref={triggerRef}
                  aria-label={pinnedLabel}
                  aria-pressed={pinsOpen}
                >
                  {pinnedCount > 0 && (
                    <Badge
                      style={{
                        position: 'absolute',
                        left: toRem(3),
                        top: toRem(3),
                      }}
                      variant="Secondary"
                      size="400"
                      fill="Solid"
                      radii="Pill"
                    >
                      <Text as="span" size="L400">
                        {pinnedCount}
                      </Text>
                    </Badge>
                  )}
                  <Icon size="400" src={Icons.Pin} filled={pinsOpen} />
                </IconButton>
              )}
            </TooltipProvider>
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

          {!compact && (
            <TooltipProvider
              position="Bottom"
              offset={4}
              tooltip={
                <Tooltip>
                  <Text>Personal Notes</Text>
                </Tooltip>
              }
            >
              {(triggerRef) => (
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  style={{ position: 'relative' }}
                  ref={triggerRef}
                  onClick={handleOpenNotes}
                  aria-label="Personal Notes"
                  aria-pressed={notesOpen}
                >
                  {notesSummary.total > 0 && (
                    <Badge
                      style={{
                        position: 'absolute',
                        left: toRem(3),
                        top: toRem(3),
                      }}
                      variant={notesSummary.activeTodos > 0 ? 'Warning' : 'Secondary'}
                      size="400"
                      fill="Solid"
                      radii="Pill"
                    >
                      <Text as="span" size="L400">
                        {notesSummary.activeTodos || notesSummary.total}
                      </Text>
                    </Badge>
                  )}
                  <Icon size="400" src={Icons.Pencil} filled={notesOpen} />
                </IconButton>
              )}
            </TooltipProvider>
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

          {!compact && showMembersButton && (
            <TooltipProvider
              position="Bottom"
              offset={4}
              tooltip={
                <Tooltip>
                  <Text>{membersOpen ? 'Hide Members' : 'Show Members'}</Text>
                </Tooltip>
              }
            >
              {(triggerRef) => (
                <IconButton
                  className={depthCss.quietInteractiveSurface}
                  fill="None"
                  ref={triggerRef}
                  aria-label={membersOpen ? 'Hide Members' : 'Show Members'}
                  onClick={handleMemberToggle}
                >
                  <Icon size="400" src={Icons.User} />
                </IconButton>
              )}
            </TooltipProvider>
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
                <RoomMenu room={room} tools={tools} requestClose={() => setMenuAnchor(undefined)} />
              </FocusTrap>
            }
          />
        </Box>
      </Box>
    </PageHeader>
  );
}
