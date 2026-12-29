import React, {
  KeyboardEventHandler,
  MouseEventHandler,
  forwardRef,
  useId,
  useRef,
  useState,
} from 'react';
import {
  Icon,
  Icons,
  Box,
  IconButton,
  Line,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Spinner,
  Text,
} from '../../components/ui';
import { config, toRem } from '../../theme';
import classNames from 'classnames';
import { useStore } from 'jotai';
import { useFocusWithin, useHover } from 'react-aria';
import FocusTrap, { returnFocusOrFallback } from '../../components/FocusTrap';
import { NavItem, NavItemContent, NavItemOptions, NavLink } from '../../components/nav';
import { UnreadBadge, UnreadBadgeCenter } from '../../components/unread-badge';
import { usePowerLevels } from '../../hooks/usePowerLevels';
import { copyToClipboard } from '../../utils/dom';
import { showToast } from '../../components/toast';
import { setRoomReadStateWithNativeOwner } from '../../utils/nativeRoomReadStateOwner';
import { markAsReadFromExplicitUserAction } from '../../utils/notifications';
import { UseStateProvider } from '../../components/UseStateProvider';
import { LeaveRoomPrompt } from '../../components/leave-room-prompt';
import { listNavigationIndex, stopPropagation } from '../../utils/keyboard';
import type { EventedRoomReading } from '../../utils/roomEvents';
import { getMatrixToRoom } from '../../plugins/matrix-to';
import { getCanonicalAliasOrRoomId, isRoomAlias } from '../../utils/matrix';
import { getViaServers } from '../../plugins/via-servers';
import { useOpenRoomSettings } from '../../state/hooks/roomSettings';
import { useSpaceOptionally } from '../../hooks/useSpace';
import {
  getRoomNotificationModeIcon,
  RoomNotificationMode,
} from '../../hooks/useRoomsNotificationPreferences';
import { RoomNotificationModeSwitcher } from '../../components/RoomNotificationSwitcher';
import { useRoomPermissions } from '../../hooks/useRoomPermissions';
import { InviteUserPrompt } from '../../components/invite-user-prompt';
import { useRoomName } from '../../hooks/useRoomMeta';
import { useNativeRoomSummary, useNativeRoomUnread } from '../../state/room-list/roomList';
import {
  setRoomFavoriteWithNativeOwner,
  setRoomLowPriorityWithNativeOwner,
} from '../../components/nativeRoomFavoriteOwner';
import {
  getDesktopWindowEnvironment,
  invokeDesktopWithAvailability,
  isSynaraDesktop,
} from '../../utils/desktop';
import { LiveCallChip } from './LiveCallChip';
import { useNativeUserStatus } from '../matrix-presence/nativeUserStatus';
import { Presence, useNativeUserPresence } from '../matrix-presence/nativePresence';
import { MiddleTruncatedText } from '../../components/text';
import * as css from './styles.css';
import { desktopPlatformSettingsAtom } from '../../state/settings';
import { resolveTilingMode } from '../../utils/tilingMode';
import { isLinuxDesktopShell } from '../../hooks/useTilingMode';
import { handleVimListKey, resolveVimListKeys } from '../desktop-keyboard/vimListKeys';
import * as depthCss from '../../styles/Depth.css';
import { PersonGlyph, roomGlyphFor } from '../../components/room-glyph';
import { RoomFolderMenuItem } from '../room-folders/RoomFolderMenuItem';

type RoomNavItemMenuProps = {
  room: EventedRoomReading;
  requestClose: () => void;
  notificationMode?: RoomNotificationMode;
};
const RoomNavItemMenu = forwardRef<HTMLDivElement, RoomNavItemMenuProps>(
  ({ room, requestClose, notificationMode }, ref) => {
    const nativeRoom = useNativeRoomSummary(room.roomId);
    const unread = useNativeRoomUnread(room.roomId);
    const isFavorite = nativeRoom?.isFavorite === true;
    const isLowPriority = nativeRoom?.isLowPriority === true;
    const [favoriteError, setFavoriteError] = useState<string>();
    const [favoriteBusy, setFavoriteBusy] = useState(false);
    const [lowPriorityError, setLowPriorityError] = useState<string>();
    const [lowPriorityBusy, setLowPriorityBusy] = useState(false);
    const [readError, setReadError] = useState<string>();
    const [readBusy, setReadBusy] = useState(false);
    const powerLevels = usePowerLevels(room);

    const permissions = useRoomPermissions(powerLevels);
    const canInvite = permissions.action('invite');
    const openRoomSettings = useOpenRoomSettings();
    const space = useSpaceOptionally();

    const [invitePrompt, setInvitePrompt] = useState(false);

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
        await setRoomReadStateWithNativeOwner(
          room.roomId,
          'mark_unread',
          isSynaraDesktop(),
          invokeDesktopWithAvailability
        );
        requestClose();
      } catch {
        setReadError("Couldn't mark this channel as unread.");
      } finally {
        setReadBusy(false);
      }
    };

    const handleToggleFavorite = async () => {
      if (favoriteBusy) return;
      setFavoriteError(undefined);
      setFavoriteBusy(true);
      try {
        await setRoomFavoriteWithNativeOwner(
          room.roomId,
          !isFavorite,
          isSynaraDesktop(),
          invokeDesktopWithAvailability
        );
        requestClose();
      } catch {
        setFavoriteError('Could not update pin state.');
      } finally {
        setFavoriteBusy(false);
      }
    };

    const handleToggleLowPriority = async () => {
      if (lowPriorityBusy) return;
      setLowPriorityError(undefined);
      setLowPriorityBusy(true);
      try {
        await setRoomLowPriorityWithNativeOwner(
          room.roomId,
          !isLowPriority,
          isSynaraDesktop(),
          invokeDesktopWithAvailability
        );
        requestClose();
      } catch {
        setLowPriorityError('Could not update low priority.');
      } finally {
        setLowPriorityBusy(false);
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

    const handleRoomSettings = () => {
      openRoomSettings(room.roomId, space?.roomId);
      requestClose();
    };

    return (
      <Menu ref={ref} style={{ maxWidth: toRem(160), width: '100vw' }}>
        {invitePrompt && room && (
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
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={() => {
              void handleToggleFavorite();
            }}
            size="300"
            disabled={favoriteBusy}
            after={
              favoriteBusy ? (
                <Spinner size="100" variant="Secondary" />
              ) : (
                <Icon size="100" src={Icons.Pin} filled={isFavorite} />
              )
            }
            radii="300"
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              {isFavorite ? 'Unpin room' : 'Pin room'}
            </Text>
          </MenuItem>
          {favoriteError && (
            <Text as="p" size="T200" style={{ paddingInline: config.space.S200 }}>
              {favoriteError}
            </Text>
          )}
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={() => {
              void handleToggleLowPriority();
            }}
            size="300"
            disabled={lowPriorityBusy}
            after={
              lowPriorityBusy ? (
                <Spinner size="100" variant="Secondary" />
              ) : (
                <Icon size="100" src={Icons.ArrowBottom} />
              )
            }
            radii="300"
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              {isLowPriority ? 'Remove from low priority' : 'Mark as low priority'}
            </Text>
          </MenuItem>
          {lowPriorityError && (
            <Text as="p" size="T200" style={{ paddingInline: config.space.S200 }}>
              {lowPriorityError}
            </Text>
          )}
          <RoomFolderMenuItem roomId={room.roomId} requestClose={requestClose} />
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
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Copy link
            </Text>
          </MenuItem>
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={handleRoomSettings}
            size="300"
            after={<Icon size="100" src={Icons.Setting} />}
            radii="300"
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Room settings
            </Text>
          </MenuItem>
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

type RoomNavItemProps = {
  room: EventedRoomReading;
  selected: boolean;
  linkPath: string;
  notificationMode?: RoomNotificationMode;
  /** Show a small pin after a pinned room's name. */
  favoriteMarker?: boolean;
  /** Section identifier so duplicated rows (top lens + directory) stay distinct for focus/keyboard nav. */
  sectionKey?: string;
};
function RoomNavItemImpl({
  room,
  selected,
  notificationMode,
  linkPath,
  favoriteMarker,
  sectionKey,
}: RoomNavItemProps) {
  const menuId = useId();
  const [hover, setHover] = useState(false);
  const { hoverProps } = useHover({ onHoverChange: setHover });
  const { focusWithinProps } = useFocusWithin({ onFocusWithinChange: setHover });
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  // The options button is hover-revealed: focus inside the menu portal clears
  // the row's focus-within, so it must stay mounted while focus returns to it.
  const [returningFocus, setReturningFocus] = useState(false);
  const linkRef = useRef<HTMLAnchorElement>(null);
  const store = useStore();
  // Per-room subscriptions: a row re-renders when its own summary or unread
  // state changes, not on every other room's activity (D10). A new summary
  // also refreshes the reads that go through the in-place room facade.
  const nativeRoom = useNativeRoomSummary(room.roomId);
  const unread = useNativeRoomUnread(room.roomId);
  const dmPeerId =
    nativeRoom?.isDirect === true &&
    typeof nativeRoom.directUserId === 'string' &&
    nativeRoom.hasActiveCall !== true
      ? nativeRoom.directUserId
      : undefined;
  const dmPeerStatus = useNativeUserStatus(dmPeerId);
  const showDmInCall = Boolean(dmPeerId && dmPeerStatus?.inCall);
  // Core's live presence for the DM peer (`matrix_presence_subscribe`); the
  // dot stays hidden while presence is unknown or unavailable.
  const dmPresence = useNativeUserPresence(
    nativeRoom?.isDirect === true && typeof nativeRoom.directUserId === 'string'
      ? nativeRoom.directUserId
      : undefined
  );
  const presenceDot: 'online' | 'unavailable' | 'offline' | undefined = dmPresence
    ? dmPresence.presence === Presence.Online || dmPresence.presence === Presence.Unavailable
      ? dmPresence.presence
      : 'offline'
    : undefined;
  const presenceDotLabel = { online: 'Online', unavailable: 'Away', offline: 'Offline' };

  const roomName = useRoomName(room);
  const glyph = roomGlyphFor(nativeRoom, roomName);
  const muted = notificationMode === RoomNotificationMode.Mute;
  const isDirect = nativeRoom?.isDirect === true;
  // Slack rule: a mention (or any DM) earns a red count; plain unread in a
  // room is carried by weight alone, so the list is not a wall of numbers.
  const attention = unread && (unread.highlight > 0 || isDirect);
  const attentionCount = unread ? (unread.highlight > 0 ? unread.highlight : unread.total) : 0;
  const showFavoriteStar = favoriteMarker === true && nativeRoom?.isFavorite === true;

  const handleContextMenu: MouseEventHandler<HTMLElement> = (evt) => {
    evt.preventDefault();
    setMenuAnchor({
      x: evt.clientX,
      y: evt.clientY,
      width: 0,
      height: 0,
    });
  };

  // Arrow keys, Home and End move between rooms; Tab still leaves the list.
  // Rows render in a virtual list, so only the rows on screen are reachable.
  const handleLinkKeyDown: KeyboardEventHandler<HTMLAnchorElement> = (evt) => {
    // Vim-style list keys (a setting, read when pressed so rows do not
    // re-render on every settings change).
    const { tilingMode, vimListKeys } = store.get(desktopPlatformSettingsAtom);
    const tiling = resolveTilingMode(
      tilingMode,
      getDesktopWindowEnvironment(),
      isLinuxDesktopShell()
    );
    if (
      resolveVimListKeys(vimListKeys, tiling) &&
      handleVimListKey(evt.nativeEvent, evt.currentTarget)
    ) {
      evt.preventDefault();
      return;
    }
    if (evt.altKey || evt.ctrlKey || evt.metaKey || evt.shiftKey) return;
    const links = Array.from(document.querySelectorAll<HTMLAnchorElement>('a[data-room-nav-link]'));
    const next = listNavigationIndex(evt.key, links.indexOf(evt.currentTarget), links.length);
    if (next === undefined) return;
    evt.preventDefault();
    links[next]?.focus();
  };

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  // The kebab is always laid out in a reserved slot (opacity reveals it), so
  // badges and state glyphs never unmount under the pointer. It only joins the
  // tab order while the row has focus, a menu is open, or focus is returning.
  const optionsFocusable = hover || !!menuAnchor || returningFocus;

  const glyphClassName = classNames(
    css.RoomGlyph,
    muted ? css.RoomGlyphMuted : unread ? css.RoomGlyphUnread : undefined
  );
  const nameClassName = classNames(
    css.RoomName,
    muted ? css.RoomNameMuted : !unread && css.RoomNameRead
  );

  return (
    <NavItem
      className={css.RoomSurface}
      variant="Surface"
      radii="300"
      highlight={unread !== undefined}
      selected={selected}
      data-hover={!!menuAnchor}
      data-muted={muted || undefined}
      onContextMenu={handleContextMenu}
      {...hoverProps}
      {...focusWithinProps}
    >
      <NavLink
        to={linkPath}
        ref={linkRef}
        data-room-nav-link
        data-room-nav-id={room.roomId}
        data-room-nav-section={sectionKey}
        aria-current={selected ? 'page' : undefined}
        onKeyDown={handleLinkKeyDown}
      >
        <NavItemContent>
          <Box as="span" grow="Yes" alignItems="Center" gap="200">
            {glyph.kind === 'person' ? (
              <span className={css.RoomPersonGlyphSlot}>
                <PersonGlyph className={css.RoomPersonGlyph} glyph={glyph} />
                {presenceDot && (
                  <span
                    className={css.RoomPresenceDot}
                    data-presence={presenceDot}
                    aria-hidden="true"
                  />
                )}
              </span>
            ) : glyph.locked ? (
              <Text as="span" className={glyphClassName} aria-hidden="true" data-room-glyph="lock">
                <Icon className={css.RoomGlyphIcon} size="100" src={Icons.Lock} />
              </Text>
            ) : (
              <Text as="span" className={glyphClassName} aria-hidden="true" data-room-glyph="hash">
                #
              </Text>
            )}
            <Box as="span" grow="Yes" direction="Column" style={{ minWidth: 0 }}>
              <Text as="span" size="Inherit" className={nameClassName} data-room-name="">
                <MiddleTruncatedText text={roomName} />
              </Text>
              {presenceDot && (
                // The dot is aria-hidden; its meaning joins the link's name.
                <span className={css.RoomPresenceLabel} data-presence-label="">
                  {`, ${presenceDotLabel[presenceDot]}`}
                </span>
              )}
            </Box>
            {showFavoriteStar && (
              <Icon
                className={css.RoomStateGlyph}
                size="50"
                src={Icons.Pin}
                filled
                aria-label="Pinned"
                data-room-state="pinned"
              />
            )}
            {nativeRoom?.hasActiveCall && (
              <LiveCallChip participantCount={nativeRoom.activeCallParticipantCount} />
            )}
            {showDmInCall && !nativeRoom?.hasActiveCall && <LiveCallChip participantCount={1} />}
            {attention && (
              <UnreadBadgeCenter>
                <UnreadBadge highlight count={attentionCount} />
              </UnreadBadgeCenter>
            )}
            {notificationMode !== undefined && notificationMode !== RoomNotificationMode.Unset && (
              <Icon
                className={css.RoomStateGlyph}
                size="50"
                src={getRoomNotificationModeIcon(notificationMode)}
                aria-label={ROOM_NOTIFICATION_MODE_LABELS[notificationMode]}
                data-room-state={muted ? 'muted' : 'notifications'}
              />
            )}
          </Box>
        </NavItemContent>
      </NavLink>
      <NavItemOptions>
        <PopOut
          id={`menu-${menuId}`}
          aria-expanded={!!menuAnchor}
          anchor={menuAnchor}
          offset={menuAnchor?.width === 0 ? 0 : undefined}
          alignOffset={menuAnchor?.width === 0 ? 0 : -5}
          position="Bottom"
          align={menuAnchor?.width === 0 ? 'Start' : 'End'}
          content={
            <FocusTrap
              focusTrapOptions={{
                initialFocus: false,
                // Keep the trigger mounted until focus is back on it (or the row).
                setReturnFocus: returnFocusOrFallback(() => linkRef.current),
                onDeactivate: () => {
                  setReturningFocus(true);
                  setMenuAnchor(undefined);
                },
                onPostDeactivate: () => setReturningFocus(false),
                clickOutsideDeactivates: true,
                isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
                isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
                escapeDeactivates: stopPropagation,
              }}
            >
              <RoomNavItemMenu
                room={room}
                requestClose={() => setMenuAnchor(undefined)}
                notificationMode={notificationMode}
              />
            </FocusTrap>
          }
        >
          <IconButton
            className={depthCss.quietInteractiveSurface}
            onClick={handleOpenMenu}
            aria-expanded={!!menuAnchor}
            aria-controls={`menu-${room.roomId}`}
            aria-label="More options"
            variant="Background"
            fill="None"
            size="300"
            radii="300"
            tabIndex={optionsFocusable ? 0 : -1}
          >
            <Icon size="50" src={Icons.VerticalDots} />
          </IconButton>
        </PopOut>
      </NavItemOptions>
    </NavItem>
  );
}

function areRoomNavItemPropsEqual(prev: RoomNavItemProps, next: RoomNavItemProps): boolean {
  // Room objects are normally stable and internal hooks subscribe to mutable room state. If the
  // SDK replaces an object, render against the new instance so those subscriptions move with it.
  if (prev.room !== next.room) return false;
  if (prev.selected !== next.selected) return false;
  if (prev.linkPath !== next.linkPath) return false;
  if (prev.notificationMode !== next.notificationMode) return false;
  if (prev.favoriteMarker !== next.favoriteMarker) return false;
  return true;
}

/** Spoken names for the room row's notification icon (not the enum value). */
const ROOM_NOTIFICATION_MODE_LABELS: Record<RoomNotificationMode, string> = {
  [RoomNotificationMode.Unset]: 'Default notifications',
  [RoomNotificationMode.AllMessages]: 'Notifications: all messages',
  [RoomNotificationMode.SpecialMessages]: 'Notifications: mentions and keywords',
  [RoomNotificationMode.Mute]: 'Muted',
};

export const RoomNavItem = React.memo(RoomNavItemImpl, areRoomNavItemPropsEqual);
