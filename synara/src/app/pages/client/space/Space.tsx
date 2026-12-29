import React, {
  MouseEventHandler,
  forwardRef,
  useCallback,
  useMemo,
  useRef,
  useState,
} from 'react';
import { useAtom, useAtomValue } from 'jotai';
import {
  Icon,
  Icons,
  Box,
  Button,
  IconButton,
  Line,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Spinner,
  Text,
} from '../../../components/ui';
import { color, config, toRem } from '../../../theme';
import { useSharedScrollVirtualizer } from '../../../hooks/useSharedScrollVirtualizer';

type RoomJoinRulesEventContent = {
  join_rule: string;
  allow?: Array<{
    type: string;
    room_id?: string;
    not_room_id?: string;
  }>;
};
import FocusTrap from '../../../components/FocusTrap';
import { useTranslation } from 'react-i18next';
import * as navCss from '../../../components/nav/styles.css';
import { useNavigate } from 'react-router-dom';
import {
  NavCategory,
  NavEmptyCenter,
  NavEmptyLayout,
  NavItem,
  NavItemContent,
  NavLink,
  NavLoading,
  NavSearchField,
  NavSectionHeader,
} from '../../../components/nav';
import { getSpaceLobbyPath, getSpaceRoomPath } from '../../pathUtils';
import {
  readSpaceRoomListSort,
  writeSpaceRoomListSort,
  type SpaceRoomListSort,
} from './spaceRoomList';
import { favoriteRoomIdSet } from '../home/homeRoomList';
import { useRoomListSortOptions } from '../home/Home';
import * as roomNavCss from '../../../features/room-nav/styles.css';
import { getCanonicalAliasOrRoomId, isRoomAlias } from '../../../utils/matrix';
import { useSelectedRoom } from '../../../hooks/router/useSelectedRoom';
import { useSpaceLobbySelected } from '../../../hooks/router/useSelectedSpace';
import { useSpace } from '../../../hooks/useSpace';
import { VirtualTile } from '../../../components/virtualizer';
import { RoomListSortMenu, RoomNavItem } from '../../../features/room-nav';
import { makeNavCategoryId } from '../../../state/closedNavCategories';
import { roomToUnreadAtom } from '../../../state/room/roomToUnread';
import { useCategoryHandler } from '../../../hooks/useCategoryHandler';
import { useNavToActivePathMapper } from '../../../hooks/useNavToActivePathMapper';
import { useRoomName } from '../../../hooks/useRoomMeta';
import { useSpaceJoinedHierarchy } from '../../../hooks/useSpaceHierarchy';
import {
  allRoomsAtom,
  useNativeRoomListLoaded,
  useNativeRoomListSnapshot,
} from '../../../state/room-list/roomList';
import { PageNav, PageNavContent } from '../../../components/page';
import { NavPaneHeader } from '../../../features/nav-pane/NavPaneHeader';
import { NavBottomBarSlot } from '../../../features/nav-pane/NavBottomBarSlot';
import { HideRoomListButton } from '../../../features/room-list-pane/RoomListToggleButton';
import { RoomAvatar } from '../../../components/room-avatar';
import { getRoomAvatarUrl } from '../../../utils/room';
import { nameInitials } from '../../../utils/common';
import { usePowerLevels } from '../../../hooks/usePowerLevels';
import { useRecursiveChildScopeFactory, useSpaceChildren } from '../../../state/hooks/roomList';
import { roomToParentsAtom } from '../../../state/room/roomToParents';
import { useMarkRoomsAsRead } from '../../../hooks/useMarkRoomsAsRead';
import { useRoomsUnread } from '../../../state/hooks/unread';
import { UseStateProvider } from '../../../components/UseStateProvider';
import { LeaveSpacePrompt } from '../../../components/leave-space-prompt';
import { joinRoomWithNativeOwner } from '../../../components/nativeRoomJoinOwner';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../../utils/desktop';
import { copyToClipboard } from '../../../utils/dom';
import { showToast } from '../../../components/toast';
import { useClosedNavCategoriesAtom } from '../../../state/hooks/closedNavCategories';
import { useStateEvent } from '../../../hooks/useStateEvent';
import { Membership, StateEvent } from '../../../../types/matrix/room';
import { stopPropagation } from '../../../utils/keyboard';
import type { EventedRoomReading } from '../../../utils/roomEvents';
import { getMatrixToRoom } from '../../../plugins/matrix-to';
import { getViaServers } from '../../../plugins/via-servers';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import {
  getRoomNotificationMode,
  useRoomsNotificationPreferencesContext,
} from '../../../hooks/useRoomsNotificationPreferences';
import { useOpenSpaceSettings } from '../../../state/hooks/spaceSettings';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { useRoomPermissions } from '../../../hooks/useRoomPermissions';
import { ContainerColor } from '../../../styles/ContainerColor.css';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { BreakWord } from '../../../styles/Text.css';
import { InviteUserPrompt } from '../../../components/invite-user-prompt';
import * as depthCss from '../../../styles/Depth.css';

import { getNativeRoom } from '../../../native/nativeSession';
import { composerErrorMessage } from '../../../features/room/composerSendError';
import {
  useRoomListNavSource,
  type RoomListNavSource,
} from '../../../features/desktop-keyboard/roomListNavigation';
import {
  buildRoomFolderSections,
  roomFoldersSignature,
  roomIdsInFolderSections,
  roomListNavSections,
  showsEmptyFolderLine,
} from '../../../features/room-folders/roomFolderSections';
import {
  VirtualRoomSection,
  type RoomSectionReveal,
} from '../../../features/room-nav/VirtualRoomSection';
import { RoomFolderSectionHeader } from '../../../features/room-folders/RoomFolderSectionHeader';
import { RoomFolderDialogs } from '../../../features/room-folders/RoomFolderDialogs';
import {
  useOpenRoomFolderDialog,
  useRoomFoldersReadOnly,
  useRoomFoldersSnapshotLoader,
} from '../../../features/room-folders/roomFolderState';
type SpaceMenuProps = {
  room: EventedRoomReading;
  requestClose: () => void;
};
const SpaceMenu = forwardRef<HTMLDivElement, SpaceMenuProps>(({ room, requestClose }, ref) => {
  const [developerTools] = useSetting(settingsAtom, 'developerTools');
  const roomToParents = useAtomValue(roomToParentsAtom);
  const powerLevels = usePowerLevels(room);

  const permissions = useRoomPermissions(powerLevels);
  const canInvite = permissions.action('invite');
  const openSpaceSettings = useOpenSpaceSettings();
  const { navigateRoom } = useRoomNavigate();

  const [invitePrompt, setInvitePrompt] = useState(false);
  const foldersReadOnly = useRoomFoldersReadOnly();
  const openFolderDialog = useOpenRoomFolderDialog();

  const allChild = useSpaceChildren(
    allRoomsAtom,
    room.roomId,
    useRecursiveChildScopeFactory(roomToParents)
  );
  const unread = useRoomsUnread(allChild, roomToUnreadAtom);

  const { markRead, markingRead, markReadError } = useMarkRoomsAsRead();

  const handleMarkAsRead = async () => {
    if (markingRead) return;
    if (await markRead(allChild)) requestClose();
  };

  const handleCopyLink = async () => {
    const roomIdOrAlias = getCanonicalAliasOrRoomId(room.roomId);
    const viaServers = isRoomAlias(roomIdOrAlias) ? undefined : await getViaServers(room);
    copyToClipboard(getMatrixToRoom(roomIdOrAlias, viaServers));
    showToast('Link copied');
    requestClose();
  };

  const handleInvite = () => {
    setInvitePrompt(true);
  };

  const handleRoomSettings = () => {
    openSpaceSettings(room.roomId);
    requestClose();
  };

  const handleOpenTimeline = () => {
    navigateRoom(room.roomId);
    requestClose();
  };

  return (
    <Menu ref={ref} style={{ maxWidth: toRem(160), width: '100vw' }}>
      <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
        {invitePrompt && room && (
          <InviteUserPrompt
            room={room}
            requestClose={() => {
              setInvitePrompt(false);
              requestClose();
            }}
          />
        )}
        <MenuItem
          variant="Surface"
          fill="None"
          onClick={handleMarkAsRead}
          size="300"
          after={<Icon size="100" src={Icons.CheckTwice} />}
          radii="300"
          disabled={!unread}
        >
          <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
            Mark as read
          </Text>
        </MenuItem>
        {markReadError && (
          <Text as="p" size="T200" role="alert" style={{ paddingInline: config.space.S200 }}>
            {markReadError}
          </Text>
        )}
        {!foldersReadOnly && (
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={() => {
              requestClose();
              openFolderDialog({ kind: 'create' });
            }}
            size="300"
            after={<Icon size="100" src={Icons.Plus} />}
            radii="300"
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              New folder
            </Text>
          </MenuItem>
        )}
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
            Space settings
          </Text>
        </MenuItem>
        {developerTools && (
          <MenuItem
            variant="Surface"
            fill="None"
            onClick={handleOpenTimeline}
            size="300"
            after={<Icon size="100" src={Icons.Terminal} />}
            radii="300"
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Event timeline
            </Text>
          </MenuItem>
        )}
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
                  Leave space
                </Text>
              </MenuItem>
              {promptLeave && (
                <LeaveSpacePrompt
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

function SpaceHeader() {
  const space = useSpace();
  const spaceName = useRoomName(space);
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();

  const joinRules = useStateEvent(
    space,
    StateEvent.RoomJoinRules
  )?.getContent<RoomJoinRulesEventContent>();

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    const cords = evt.currentTarget.getBoundingClientRect();
    setMenuAnchor((currentState) => {
      if (currentState) return undefined;
      return cords;
    });
  };

  return (
    <NavPaneHeader
      title={spaceName}
      mark={
        <RoomAvatar
          roomId={space.roomId}
          src={getRoomAvatarUrl(space, 96) ?? undefined}
          alt=""
          renderFallback={() => (
            <Text as="span" size="H6">
              {nameInitials(spaceName, 2)}
            </Text>
          )}
        />
      }
      titleAfter={joinRules?.join_rule !== 'public' && <Icon src={Icons.Lock} size="50" />}
      chromeAction={<HideRoomListButton />}
      actions={
        <>
          <IconButton
            aria-label={`${spaceName} options`}
            aria-pressed={!!menuAnchor}
            size="300"
            radii="300"
            variant="Surface"
            fill="None"
            onClick={handleOpenMenu}
          >
            <Icon src={Icons.VerticalDots} size="200" />
          </IconButton>
          {menuAnchor && (
            <PopOut
              anchor={menuAnchor}
              position="Bottom"
              align="End"
              offset={6}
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
                  <SpaceMenu room={space} requestClose={() => setMenuAnchor(undefined)} />
                </FocusTrap>
              }
            />
          )}
        </>
      }
    />
  );
}

type SpaceTombstoneProps = { roomId: string; replacementRoomId: string };
export function SpaceTombstone({ roomId, replacementRoomId }: SpaceTombstoneProps) {
  const { navigateSpace } = useRoomNavigate();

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
    if (replacementRoom) navigateSpace(replacementRoom.roomId);
    if (joinState.status === AsyncStatus.Success) navigateSpace(replacementRoomId);
  };

  return (
    <Box
      style={{
        padding: config.space.S200,
        borderRadius: config.radii.R400,
        borderWidth: config.borderWidth.B300,
      }}
      className={ContainerColor({ variant: 'Surface' })}
      direction="Column"
      gap="300"
    >
      <Box direction="Column" grow="Yes" gap="100">
        <Text size="L400">Space Upgraded</Text>
        <Text size="T200">This space has been replaced and is no longer active.</Text>
        {joinState.status === AsyncStatus.Error && (
          <Text className={BreakWord} style={{ color: color.Critical.Main }} size="T200">
            {composerErrorMessage(
              joinState.error,
              'Synara could not join the new space. Try again.'
            )}
          </Text>
        )}
      </Box>
      <Box direction="Column" shrink="No">
        {replacementRoom?.getMyMembership() === Membership.Join ||
        joinState.status === AsyncStatus.Success ? (
          <Button onClick={handleOpen} size="300" variant="Success" fill="Solid" radii="300">
            <Text size="B300">Open New Space</Text>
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
            <Text size="B300">Join New Space</Text>
          </Button>
        )}
      </Box>
    </Box>
  );
}

function SpaceEmpty({ lobbyPath }: { lobbyPath: string }) {
  const { t } = useTranslation();
  const navigate = useNavigate();
  return (
    <NavEmptyCenter>
      <NavEmptyLayout
        icon={<Icon size="600" src={Icons.Space} />}
        title={
          <Text size="H5" align="Center">
            {t('modernization.nav.no_space_rooms_title', 'No rooms yet')}
          </Text>
        }
        content={
          <Text size="T300" align="Center">
            {t(
              'modernization.nav.no_space_rooms_description',
              'You have not joined any rooms in this space.'
            )}
          </Text>
        }
        options={
          <Button variant="Secondary" size="300" onClick={() => navigate(lobbyPath)}>
            <Text size="B300" truncate>
              {t('modernization.nav.open_lobby', 'Open lobby')}
            </Text>
          </Button>
        }
      />
    </NavEmptyCenter>
  );
}

export function Space() {
  const { t } = useTranslation();
  const space = useSpace();
  useNavToActivePathMapper(space.roomId);
  const spaceIdOrAlias = getCanonicalAliasOrRoomId(space.roomId);
  const scrollRef = useRef<HTMLDivElement>(null);
  const roomToUnread = useAtomValue(roomToUnreadAtom);
  const allRooms = useAtomValue(allRoomsAtom);
  const allJoinedRooms = useMemo(() => new Set(allRooms), [allRooms]);
  const notificationPreferences = useRoomsNotificationPreferencesContext();
  const roomListLoaded = useNativeRoomListLoaded();
  const nativeRoomList = useNativeRoomListSnapshot();
  const homeSortOptions = useRoomListSortOptions();

  const tombstoneEvent = useStateEvent(space, StateEvent.RoomTombstone);
  const selectedRoomId = useSelectedRoom();
  const lobbySelected = useSpaceLobbySelected(spaceIdOrAlias);

  const [closedCategories, setClosedCategories] = useAtom(useClosedNavCategoriesAtom());

  // One device-local sort for every space: Space order (default), Recent, Name.
  const sortStorage = typeof localStorage === 'undefined' ? undefined : localStorage;
  const [spaceSort, setSpaceSort] = useState<SpaceRoomListSort>(() =>
    readSpaceRoomListSort(sortStorage)
  );
  const handleSpaceSort = (sort: SpaceRoomListSort) => {
    setSpaceSort(sort);
    writeSpaceRoomListSort(sortStorage, sort);
  };
  const spaceSortOptions = useMemo(
    () => [
      { value: 'space' as const, label: t('modernization.nav.sort_space_order', 'Space order') },
      ...homeSortOptions,
    ],
    [homeSortOptions, t]
  );

  const favoriteIds = useMemo(
    () => favoriteRoomIdSet(nativeRoomList.presentation),
    [nativeRoomList.presentation]
  );
  const favoritesCategoryId = makeNavCategoryId(space.roomId, 'favorites');
  const favoritesClosed = closedCategories.has(favoritesCategoryId);

  const getRoom = useCallback(
    (rId: string): EventedRoomReading | undefined => {
      if (allJoinedRooms.has(rId)) {
        return getNativeRoom(rId) ?? undefined;
      }
      return undefined;
    },
    [allJoinedRooms]
  );

  const fullHierarchy = useSpaceJoinedHierarchy(
    space.roomId,
    getRoom,
    useCallback(() => false, []),
    useCallback(() => 'space' as const, [])
  );
  const spaceRoomIds = useMemo(
    () =>
      Array.from(new Set(fullHierarchy.flatMap((item) => ('space' in item ? [] : [item.roomId])))),
    [fullHierarchy]
  );

  // Room folders with rooms in this space, after Pinned and before the
  // space's own groups. Rooms follow the space sort (Core's folder orders for
  // Recent and Name); a folder with none of this space's rooms is not shown.
  useRoomFoldersSnapshotLoader(roomFoldersSignature(nativeRoomList.presentation));
  const hasUnread = useCallback((rId: string) => roomToUnread.has(rId), [roomToUnread]);
  const folderSections = useMemo(() => {
    const inSpace = new Set(spaceRoomIds);
    return buildRoomFolderSections({
      presentation: nativeRoomList.presentation,
      scope: space.roomId,
      inView: (roomId) => inSpace.has(roomId),
      order: spaceSort === 'space' ? spaceRoomIds : spaceSort,
      closedCategories,
      hasUnread,
      selectedRoomId,
      keepEmpty: 'unfiled',
    });
  }, [
    spaceRoomIds,
    nativeRoomList.presentation,
    space.roomId,
    spaceSort,
    closedCategories,
    hasUnread,
    selectedRoomId,
  ]);
  const filedRoomIds = useMemo(() => roomIdsInFolderSections(folderSections), [folderSections]);

  // Filed rooms move out of their sub-space into their folder; pinned rooms
  // remain in their folder/sub-space as a non-destructive lens. A collapsed
  // section (any kind) keeps unread and selected rows visible.
  const hierarchy = useSpaceJoinedHierarchy(
    space.roomId,
    getRoom,
    useCallback(
      (parentId, roomId) => {
        if (filedRoomIds.has(roomId)) return true;
        if (!closedCategories.has(makeNavCategoryId(space.roomId, parentId))) {
          return false;
        }
        const showRoomAnyway = roomToUnread.has(roomId) || roomId === selectedRoomId;
        return !showRoomAnyway;
      },
      [space.roomId, closedCategories, roomToUnread, selectedRoomId, filedRoomIds]
    ),
    useCallback(
      (sId) => (closedCategories.has(makeNavCategoryId(space.roomId, sId)) ? 'recent' : spaceSort),
      [closedCategories, space.roomId, spaceSort]
    )
  );

  const favoriteRoomIds = useMemo(() => {
    const ids = spaceRoomIds.filter((roomId) => favoriteIds.has(roomId));
    const order =
      spaceSort === 'name'
        ? nativeRoomList.presentation.nameOrder
        : nativeRoomList.presentation.recentOrder;
    if (spaceSort === 'space') return Array.from(new Set(ids));
    const rank = new Map(order.map((roomId, index) => [roomId, index]));
    return Array.from(new Set(ids)).sort(
      (a, b) => (rank.get(a) ?? Number.MAX_SAFE_INTEGER) - (rank.get(b) ?? Number.MAX_SAFE_INTEGER)
    );
  }, [spaceRoomIds, favoriteIds, spaceSort, nativeRoomList.presentation]);
  const visibleFavoriteRoomIds = useMemo(
    () =>
      favoritesClosed
        ? favoriteRoomIds.filter((rId) => roomToUnread.has(rId) || rId === selectedRoomId)
        : favoriteRoomIds,
    [favoriteRoomIds, favoritesClosed, roomToUnread, selectedRoomId]
  );
  const noRoomToDisplay = spaceRoomIds.length === 0;

  const getRoomKey = useCallback(
    (index: number) => JSON.stringify([hierarchy[index].parentId, hierarchy[index].roomId]),
    [hierarchy]
  );
  const { virtualizer, listRef, scrollMargin } = useSharedScrollVirtualizer(
    scrollRef,
    hierarchy.length,
    getRoomKey,
    10,
    // Room rows (`RoomSurface`) are 32px.
    32
  );

  // Each folder section's virtual list registers how to scroll a row into view.
  const reveals = useRef(new Map<string, RoomSectionReveal>());
  const revealSetters = useRef(new Map<string, (reveal?: RoomSectionReveal) => void>());
  const revealSetter = (sectionId: string) => {
    let setter = revealSetters.current.get(sectionId);
    if (!setter) {
      setter = (reveal) => {
        if (reveal) reveals.current.set(sectionId, reveal);
        else reveals.current.delete(sectionId);
      };
      revealSetters.current.set(sectionId, setter);
    }
    return setter;
  };

  // Previous/next (unread) room walk these rows, not the rendered ones:
  // Favorites, each folder, then the space's own groups.
  useRoomListNavSource(
    useMemo<RoomListNavSource>(() => {
      const pathFor = (roomId: string) =>
        getSpaceRoomPath(spaceIdOrAlias, getCanonicalAliasOrRoomId(roomId));
      return {
        selectedRoomId,
        sections: [
          { rows: visibleFavoriteRoomIds, pathFor },
          ...roomListNavSections(folderSections, pathFor, (sectionId, index) =>
            reveals.current.get(sectionId)?.(index)
          ),
          {
            // Sub-space headers are rows of the same virtual list.
            rows: hierarchy.map((item) => ('space' in item ? undefined : item.roomId)),
            pathFor,
            reveal: (index) => virtualizer.scrollToIndex(index, { align: 'auto' }),
          },
        ],
      };
    }, [
      selectedRoomId,
      spaceIdOrAlias,
      visibleFavoriteRoomIds,
      folderSections,
      hierarchy,
      virtualizer,
    ])
  );

  const handleCategoryClick = useCategoryHandler(setClosedCategories, (categoryId) =>
    closedCategories.has(categoryId)
  );

  const getToLink = (roomId: string) =>
    getSpaceRoomPath(spaceIdOrAlias, getCanonicalAliasOrRoomId(roomId));
  const renderSpaceRoom = (roomId: string) => {
    const room = getNativeRoom(roomId);
    if (!room) return null;
    return (
      <RoomNavItem
        room={room}
        selected={selectedRoomId === roomId}
        linkPath={getToLink(roomId)}
        notificationMode={getRoomNotificationMode(notificationPreferences, room.roomId)}
      />
    );
  };
  const lobbyPath = getSpaceLobbyPath(getCanonicalAliasOrRoomId(space.roomId));
  const roomsLabel = t('modernization.nav.rooms', 'Rooms');
  const favoritesLabel = t('modernization.nav.pinned', 'Pinned');

  const lobbyRow = (
    <NavCategory>
      <NavItem variant="Surface" radii="300" selected={lobbySelected}>
        <NavLink aria-current={lobbySelected ? 'page' : undefined} to={lobbyPath}>
          <NavItemContent>
            <Box as="span" grow="Yes" alignItems="Center" gap="200">
              <Text as="span" className={roomNavCss.RoomGlyph} aria-hidden="true">
                <Icon
                  className={roomNavCss.RoomGlyphIcon}
                  src={Icons.Flag}
                  size="100"
                  filled={lobbySelected}
                />
              </Text>
              <Box as="span" grow="Yes">
                <Text as="span" size="Inherit" truncate>
                  {t('modernization.nav.lobby', 'Lobby')}
                </Text>
              </Box>
            </Box>
          </NavItemContent>
        </NavLink>
      </NavItem>
    </NavCategory>
  );

  return (
    <PageNav label={roomsLabel} header={<SpaceHeader />} footer={<NavBottomBarSlot />}>
      <NavSearchField />
      {noRoomToDisplay ? (
        <>
          <div style={{ padding: `${config.space.S200} ${config.space.S200} 0` }}>
            {tombstoneEvent && (
              <SpaceTombstone
                roomId={space.roomId}
                replacementRoomId={tombstoneEvent.getContent().replacement_room}
              />
            )}
            {lobbyRow}
          </div>
          {roomListLoaded ? (
            <SpaceEmpty lobbyPath={lobbyPath} />
          ) : (
            <NavLoading label={t('modernization.nav.loading_space', 'Loading space…')} />
          )}
        </>
      ) : (
        <PageNavContent scrollRef={scrollRef}>
          <Box direction="Column" gap="300">
            {tombstoneEvent && (
              <SpaceTombstone
                roomId={space.roomId}
                replacementRoomId={tombstoneEvent.getContent().replacement_room}
              />
            )}
            {lobbyRow}
            {favoriteRoomIds.length > 0 && (
              <NavCategory data-room-section="favorites">
                <NavSectionHeader
                  sectionId="favorites"
                  label={favoritesLabel}
                  closed={favoritesClosed}
                  categoryId={favoritesCategoryId}
                  onToggle={handleCategoryClick}
                />
                {visibleFavoriteRoomIds.map((roomId) => {
                  const room = getNativeRoom(roomId);
                  if (!room) return null;
                  return (
                    <RoomNavItem
                      key={`favorites:${roomId}`}
                      room={room}
                      selected={selectedRoomId === roomId}
                      linkPath={getToLink(roomId)}
                      notificationMode={getRoomNotificationMode(
                        notificationPreferences,
                        room.roomId
                      )}
                      favoriteMarker
                      sectionKey="favorites"
                    />
                  );
                })}
              </NavCategory>
            )}
            {/* Spaced by the column's gap, as this pane's Favorites are. */}
            {folderSections.map((section) =>
              section.folder ? (
                <VirtualRoomSection
                  key={section.id}
                  sectionId={section.id}
                  scrollRef={scrollRef}
                  header={
                    <RoomFolderSectionHeader
                      folderId={section.folder.id}
                      name={section.folder.name}
                      index={section.folder.index}
                      folderCount={section.folder.count}
                      categoryId={section.categoryId}
                      closed={section.closed}
                      onToggle={handleCategoryClick}
                      unread={section.unread}
                    />
                  }
                  rows={section.rows}
                  renderRoom={renderSpaceRoom}
                  empty={
                    showsEmptyFolderLine(section) ? (
                      <Text
                        as="p"
                        size="T200"
                        priority="300"
                        className={navCss.NavSectionEmpty}
                        data-room-folder-empty=""
                      >
                        {t('modernization.nav.folder_no_rooms', 'No rooms')}
                      </Text>
                    ) : undefined
                  }
                  onReveal={revealSetter(section.id)}
                />
              ) : null
            )}
            <NavCategory
              data-testid="space-room-list"
              ref={listRef}
              style={{
                height: virtualizer.getTotalSize(),
                position: 'relative',
              }}
            >
              {virtualizer.getVirtualItems().map((vItem) => {
                const { roomId } = hierarchy[vItem.index] ?? {};
                const room = getNativeRoom(roomId);
                if (!room) return null;

                if (room.isSpaceRoom()) {
                  const categoryId = makeNavCategoryId(space.roomId, roomId);

                  return (
                    <VirtualTile
                      virtualItem={vItem}
                      scrollMargin={scrollMargin}
                      key={vItem.key}
                      ref={virtualizer.measureElement}
                    >
                      <div
                        style={{ paddingTop: vItem.index === 0 ? undefined : config.space.S500 }}
                      >
                        <NavSectionHeader
                          sectionId={roomId === space.roomId ? 'rooms' : `space:${roomId}`}
                          label={roomId === space.roomId ? roomsLabel : room?.name}
                          closed={closedCategories.has(categoryId)}
                          categoryId={categoryId}
                          onToggle={handleCategoryClick}
                          actions={
                            <RoomListSortMenu
                              sectionLabel={
                                roomId === space.roomId ? roomsLabel : (room?.name ?? '')
                              }
                              value={spaceSort}
                              options={spaceSortOptions}
                              onChange={handleSpaceSort}
                            />
                          }
                        />
                      </div>
                    </VirtualTile>
                  );
                }

                return (
                  <VirtualTile
                    virtualItem={vItem}
                    scrollMargin={scrollMargin}
                    key={vItem.key}
                    ref={virtualizer.measureElement}
                  >
                    <RoomNavItem
                      room={room}
                      selected={selectedRoomId === roomId}
                      linkPath={getToLink(roomId)}
                      notificationMode={getRoomNotificationMode(
                        notificationPreferences,
                        room.roomId
                      )}
                    />
                  </VirtualTile>
                );
              })}
            </NavCategory>
          </Box>
        </PageNavContent>
      )}
      <RoomFolderDialogs />
    </PageNav>
  );
}
