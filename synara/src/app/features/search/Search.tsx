import FocusTrap from '../../components/FocusTrap';
import {
  Icon,
  Icons,
  Avatar,
  Box,
  Input,
  Line,
  MenuItem,
  Overlay,
  OverlayBackdrop,
  OverlayCenter,
  Scroll,
  Text,
} from '../../components/ui';
import { config, toRem } from '../../theme';
import { Modal } from '../../components/modal-dialog';
import { getSafeMyUserId } from '../../state/nativeIdentity';
import React, {
  ChangeEventHandler,
  KeyboardEventHandler,
  MouseEventHandler,
  useCallback,
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
} from 'react';
import { isKeyHotkey } from 'is-hotkey';
import { useAtom, useAtomValue } from 'jotai';
import type { RoomReading } from '../../utils/room';
import { useTranslation } from 'react-i18next';
import { useNavigate } from 'react-router-dom';
import { useDirects, useOrphanSpaces, useRooms, useSpaces } from '../../state/hooks/roomList';
import { mDirectAtom } from '../../state/mDirectList';
import { allRoomsAtom } from '../../state/room-list/roomList';
import {
  SearchItemStrGetter,
  useAsyncSearch,
  UseAsyncSearchOptions,
} from '../../hooks/useAsyncSearch';
import { useAllJoinedRoomsSet, useGetRoom } from '../../hooks/useGetRoom';
import { RoomAvatar, RoomIcon } from '../../components/room-avatar';
import {
  getAllParents,
  getDirectRoomAvatarUrl,
  getRoomAvatarUrl,
  guessPerfectParent,
} from '../../utils/room';
import { highlightText, makeHighlightRegex } from '../../utils/highlightText';
import { factoryRoomIdByActivity } from '../../utils/sort';
import { nameInitials } from '../../utils/common';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { useListFocusIndex } from '../../hooks/useListFocusIndex';
import { getMxIdLocalPart, getMxIdServer, guessDmRoomUserId } from '../../utils/matrix';
import { roomToParentsAtom } from '../../state/room/roomToParents';
import { roomToUnreadAtom } from '../../state/room/roomToUnread';
import { UnreadBadge, UnreadBadgeCenter } from '../../components/unread-badge';
import { searchModalAtom } from '../../state/searchModal';
import { KeySymbol } from '../../utils/key-symbol';
import { isMacOS } from '../../utils/user-agent';
import { normalizeRoomJoinRulePresentation } from '../matrix-dto/roomJoinRule';
import {
  getCreatePath,
  getDirectCreatePath,
  getExplorePath,
  getHomeCreatePath,
  getHomeJoinPath,
  getHomeSearchPath,
  getInboxInvitesPath,
  getInboxLaterPath,
  getInboxNotificationsPath,
} from '../../pages/pathUtils';
import { useOpenAppSettings } from '../../state/appSettings';
import { useNavigateToApprovals } from '../../hooks/useNavigateToApprovals';

enum SearchRoomType {
  Rooms = '#',
  Spaces = '*',
  Directs = '@',
}

enum SearchMode {
  Rooms = 'rooms',
  Actions = 'actions',
}

type QuickSwitcherAction = {
  id: string;
  label: string;
  description: string;
  icon: React.ComponentProps<typeof Icon>['src'];
  aliases: string[];
  run: () => void;
};

const getSearchPrefixToRoomType = (prefix: string): SearchRoomType | undefined => {
  if (prefix === '#') return SearchRoomType.Rooms;
  if (prefix === '*') return SearchRoomType.Spaces;
  if (prefix === '@') return SearchRoomType.Directs;
  return undefined;
};

const useTopActiveRooms = (
  searchRoomType: SearchRoomType | undefined,
  rooms: string[],
  directs: string[],
  spaces: string[]
) => {
  return useMemo(() => {
    if (searchRoomType === SearchRoomType.Spaces) {
      return spaces;
    }
    if (searchRoomType === SearchRoomType.Directs) {
      return [...directs].sort(factoryRoomIdByActivity()).slice(0, 20);
    }
    if (searchRoomType === SearchRoomType.Rooms) {
      return [...rooms].sort(factoryRoomIdByActivity()).slice(0, 20);
    }
    return [...rooms, ...directs].sort(factoryRoomIdByActivity()).slice(0, 20);
  }, [rooms, directs, spaces, searchRoomType]);
};

const getDmUserId = (
  roomId: string,
  getRoom: (roomId: string) => RoomReading | undefined,
  myUserId: string
): string | undefined => {
  const room = getRoom(roomId);
  const targetUserId = room && guessDmRoomUserId(room, myUserId);
  return targetUserId;
};

const useSearchTargetRooms = (
  searchRoomType: SearchRoomType | undefined,
  rooms: string[],
  directs: string[],
  spaces: string[]
) =>
  useMemo(() => {
    if (searchRoomType === undefined) {
      return [...rooms, ...directs, ...spaces];
    }
    if (searchRoomType === SearchRoomType.Rooms) return rooms;
    if (searchRoomType === SearchRoomType.Spaces) return spaces;
    if (searchRoomType === SearchRoomType.Directs) return directs;

    return [];
  }, [rooms, spaces, directs, searchRoomType]);

const SEARCH_OPTIONS: UseAsyncSearchOptions = {
  matchOptions: {
    contain: true,
  },
  normalizeOptions: {
    ignoreWhitespace: false,
  },
};

type SearchProps = {
  requestClose: () => void;
};
export function Search({ requestClose }: SearchProps) {
  const { t } = useTranslation();
  const navigate = useNavigate();
  const scrollRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const listboxId = useId();
  const optionId = (index: number) => `${listboxId}-option-${index}`;
  // Escape returns focus to where Cmd+K was pressed; opening a room or running
  // an action moves on, so focus is not pulled back to the old place.
  const choseResultRef = useRef(false);
  const { navigateRoom, navigateSpace } = useRoomNavigate();
  const roomToUnread = useAtomValue(roomToUnreadAtom);

  const [searchRoomType, setSearchRoomType] = useState<SearchRoomType>();
  const [searchMode, setSearchMode] = useState<SearchMode>(SearchMode.Rooms);
  const [actionQuery, setActionQuery] = useState('');

  const allRoomsSet = useAllJoinedRoomsSet();
  const getRoom = useGetRoom(allRoomsSet);

  const roomToParents = useAtomValue(roomToParentsAtom);
  const orphanSpaces = useOrphanSpaces(allRoomsAtom, roomToParents);
  const mDirects = useAtomValue(mDirectAtom);
  const rooms = useRooms(allRoomsAtom, mDirects);
  const spaces = useSpaces(allRoomsAtom);
  const directs = useDirects(allRoomsAtom, mDirects);

  const openAppSettings = useOpenAppSettings();
  const navigateToApprovals = useNavigateToApprovals();
  const topActiveRooms = useTopActiveRooms(searchRoomType, rooms, directs, spaces);
  const targetRooms = useSearchTargetRooms(searchRoomType, rooms, directs, spaces);
  const actions: QuickSwitcherAction[] = useMemo(
    () => [
      {
        id: 'approvals',
        label: t('modernization.quick_switcher.approvals', 'Open Approvals'),
        description: t(
          'modernization.quick_switcher.approvals_description',
          'Review pending agent approval requests'
        ),
        icon: Icons.CheckTwice,
        aliases: ['approvals', 'agent', 'pending', 'approve'],
        run: () => navigateToApprovals(),
      },
      {
        id: 'later',
        label: t('modernization.quick_switcher.later', 'Open Later'),
        description: t(
          'modernization.quick_switcher.later_description',
          'Saved messages and reminders'
        ),
        icon: Icons.Bookmark,
        aliases: ['later', 'saved', 'reminders', 'snooze'],
        run: () => navigate(getInboxLaterPath()),
      },
      {
        id: 'notifications',
        label: t('modernization.quick_switcher.notifications', 'Open Notifications'),
        description: t(
          'modernization.quick_switcher.notifications_description',
          'Mentions and notifications in Activity'
        ),
        icon: Icons.Bell,
        aliases: ['notifications', 'mentions', 'activity', 'inbox'],
        run: () => navigate(getInboxNotificationsPath()),
      },
      {
        id: 'invites',
        label: t('modernization.quick_switcher.invites', 'Open Invites'),
        description: t(
          'modernization.quick_switcher.invites_description',
          'Room and space invites'
        ),
        icon: Icons.User,
        aliases: ['invites', 'requests'],
        run: () => navigate(getInboxInvitesPath()),
      },
      {
        id: 'message-search',
        label: t('modernization.quick_switcher.message_search', 'Message Search'),
        description: t(
          'modernization.quick_switcher.message_search_description',
          'Search messages with room, sender, type, and date filters'
        ),
        icon: Icons.Search,
        aliases: ['search', 'messages', 'find'],
        run: () => navigate(getHomeSearchPath()),
      },
      {
        id: 'create-room',
        label: t('modernization.quick_switcher.create_room', 'Create Room'),
        description: t('modernization.quick_switcher.create_room_description', 'Start a new room'),
        icon: Icons.Plus,
        aliases: ['create room', 'new room'],
        run: () => navigate(getHomeCreatePath()),
      },
      {
        id: 'join-room',
        label: t('modernization.quick_switcher.join_room', 'Join Room'),
        description: t('modernization.quick_switcher.join_room_description', 'Join by address'),
        icon: Icons.Link,
        aliases: ['join', 'join room', 'address'],
        run: () => navigate(getHomeJoinPath()),
      },
      {
        id: 'new-direct',
        label: t('modernization.quick_switcher.new_direct', 'New direct message'),
        description: t(
          'modernization.quick_switcher.new_direct_description',
          'Start a private chat with someone'
        ),
        icon: Icons.User,
        aliases: ['dm', 'direct', 'message', 'chat', 'new message'],
        run: () => navigate(getDirectCreatePath()),
      },
      {
        id: 'create-space',
        label: t('modernization.quick_switcher.create_space', 'Create space'),
        description: t(
          'modernization.quick_switcher.create_space_description',
          'Create a space for rooms and teams'
        ),
        icon: Icons.Space,
        aliases: ['create space', 'new space', 'space'],
        run: () => navigate(getCreatePath()),
      },
      {
        id: 'settings',
        label: t('modernization.quick_switcher.settings', 'Open Settings'),
        description: t(
          'modernization.quick_switcher.settings_description',
          'Configure appearance, voice, notifications, and security'
        ),
        icon: Icons.Setting,
        aliases: ['settings', 'preferences', 'config', 'voice', 'account'],
        run: () => openAppSettings(),
      },
      {
        id: 'shortcuts',
        label: t('modernization.quick_switcher.shortcuts', 'Keyboard shortcuts'),
        description: t(
          'modernization.quick_switcher.shortcuts_description',
          'View available keyboard shortcuts'
        ),
        icon: Icons.Info,
        aliases: ['shortcuts', 'hotkeys', 'keys', 'help'],
        run: () => {
          window.setTimeout(() => {
            window.dispatchEvent(new CustomEvent('synara-open-shortcut-help'));
          }, 0);
        },
      },
      {
        id: 'explore',
        label: t('modernization.quick_switcher.explore', 'Explore Rooms'),
        description: t('modernization.quick_switcher.explore_description', 'Discover public rooms'),
        icon: Icons.Bulb,
        aliases: ['explore', 'discover', 'public rooms'],
        run: () => navigate(getExplorePath()),
      },
    ],
    [navigate, navigateToApprovals, openAppSettings, t]
  );

  const getTargetStr: SearchItemStrGetter<string> = useCallback(
    (roomId: string) => {
      const roomName = getRoom(roomId)?.name ?? roomId;
      if (mDirects.has(roomId)) {
        const targetUserId = getDmUserId(roomId, getRoom, getSafeMyUserId());
        const targetUsername = targetUserId && getMxIdLocalPart(targetUserId);
        if (targetUsername) return [roomName, targetUsername];
      }
      return roomName;
    },
    [getRoom, mDirects]
  );

  const [result, search, resetSearch] = useAsyncSearch(targetRooms, getTargetStr, SEARCH_OPTIONS);
  const actionResults = useMemo(() => {
    const normalized = actionQuery.trim().toLowerCase();
    if (!normalized) return actions;
    return actions.filter((action) =>
      [action.label, action.description, ...action.aliases].some((value) =>
        value.toLowerCase().includes(normalized)
      )
    );
  }, [actions, actionQuery]);
  const actionMode = searchMode === SearchMode.Actions;
  const roomsToRender = result ? result.items : topActiveRooms;
  const itemCount = actionMode ? actionResults.length : roomsToRender.length;
  const listFocus = useListFocusIndex(itemCount, 0);

  const queryHighlighRegex = result?.query
    ? makeHighlightRegex(result.query.split(' '))
    : undefined;
  const emptyTitle = actionMode || result ? 'No Match Found' : 'No Rooms';
  let emptyMessage = 'You do not have any Rooms to display yet.';
  if (actionMode) {
    emptyMessage = t(
      'modernization.quick_switcher.no_action_match',
      'No action matched your command.'
    );
  } else if (result) {
    emptyMessage = `No match found for "${result.query}".`;
  }

  const openRoomId = (roomId: string, isSpace: boolean) => {
    choseResultRef.current = true;
    if (isSpace) navigateSpace(roomId);
    else navigateRoom(roomId);
    requestClose();
  };

  const handleInputChange: ChangeEventHandler<HTMLInputElement> = (evt) => {
    listFocus.reset();

    const target = evt.currentTarget;
    let value = target.value.trim();
    if (value.startsWith('>')) {
      setSearchMode(SearchMode.Actions);
      setSearchRoomType(undefined);
      resetSearch();
      setActionQuery(value.slice(1).trim());
      return;
    }
    setSearchMode(SearchMode.Rooms);
    setActionQuery('');
    const prefix = value.match(/^[#@*]/)?.[0];
    const searchType = typeof prefix === 'string' && getSearchPrefixToRoomType(prefix);
    if (searchType) {
      value = value.slice(1);
      setSearchRoomType(searchType);
    } else {
      setSearchRoomType(undefined);
    }

    if (value === '') {
      resetSearch();
      return;
    }
    search(value);
  };

  const handleInputKeyDown: KeyboardEventHandler<HTMLInputElement> = (evt) => {
    const action = actionResults[listFocus.index];
    if (actionMode && isKeyHotkey('enter', evt) && action) {
      choseResultRef.current = true;
      action.run();
      requestClose();
      return;
    }
    const roomId = roomsToRender[listFocus.index];
    if (isKeyHotkey('enter', evt) && roomId) {
      openRoomId(roomId, spaces.includes(roomId));
      return;
    }
    if (isKeyHotkey('arrowdown', evt)) {
      evt.preventDefault();
      listFocus.next();
      return;
    }
    if (isKeyHotkey('arrowup', evt)) {
      evt.preventDefault();
      listFocus.previous();
    }
  };

  const handleRoomClick: MouseEventHandler<HTMLButtonElement> = (evt) => {
    const target = evt.currentTarget;
    const roomId = target.getAttribute('data-room-id');
    const isSpace = target.getAttribute('data-space') === 'true';
    if (!roomId) return;
    openRoomId(roomId, isSpace);
  };

  useEffect(() => {
    const scrollView = scrollRef.current;
    const focusedItem = scrollView?.querySelector(`[data-focus-index="${listFocus.index}"]`);

    if (focusedItem && scrollView) {
      focusedItem.scrollIntoView({
        block: 'center',
      });
    }
  }, [listFocus.index]);

  return (
    <Overlay open backdrop={<OverlayBackdrop />}>
      <OverlayCenter>
        <FocusTrap
          focusTrapOptions={{
            initialFocus: () => inputRef.current,
            setReturnFocus: (previous) => (choseResultRef.current ? false : previous),
            clickOutsideDeactivates: true,
            onDeactivate: requestClose,
            escapeDeactivates: (evt: KeyboardEvent) => {
              evt.stopPropagation();
              return true;
            },
          }}
        >
          <Modal
            size="400"
            style={{ maxHeight: toRem(400), borderRadius: config.radii.R500 }}
            aria-label="Search"
          >
            <Box
              shrink="No"
              style={{ padding: config.space.S400, paddingBottom: 0 }}
              direction="Column"
            >
              <Input
                ref={inputRef}
                size="500"
                variant="Background"
                radii="400"
                outlined
                placeholder="Search"
                aria-label="Search rooms, people, spaces and actions"
                role="combobox"
                aria-autocomplete="list"
                aria-expanded={itemCount > 0}
                aria-controls={listboxId}
                aria-activedescendant={itemCount > 0 ? optionId(listFocus.index) : undefined}
                before={<Icon size="200" src={Icons.Search} />}
                onChange={handleInputChange}
                onKeyDown={handleInputKeyDown}
              />
            </Box>
            <Box grow="Yes">
              {itemCount === 0 && (
                <Box
                  style={{ paddingTop: config.space.S700 }}
                  grow="Yes"
                  alignItems="Center"
                  justifyContent="Center"
                  direction="Column"
                  gap="100"
                >
                  <Text size="H6" align="Center">
                    {emptyTitle}
                  </Text>
                  <Text size="T200" align="Center">
                    {emptyMessage}
                  </Text>
                </Box>
              )}
              {itemCount > 0 && (
                <Scroll ref={scrollRef} size="300" hideTrack>
                  <div
                    id={listboxId}
                    role="listbox"
                    aria-label="Results"
                    style={{ padding: config.space.S400, paddingRight: config.space.S200 }}
                  >
                    {actionMode &&
                      actionResults.map((action, index) => (
                        <MenuItem
                          key={action.id}
                          as="button"
                          data-focus-index={index}
                          onClick={() => {
                            choseResultRef.current = true;
                            action.run();
                            requestClose();
                          }}
                          variant={listFocus.index === index ? 'Primary' : 'Surface'}
                          id={optionId(index)}
                          role="option"
                          tabIndex={-1}
                          aria-selected={listFocus.index === index}
                          radii="400"
                          before={<Icon size="200" src={action.icon} />}
                        >
                          <Box direction="Column" grow="Yes" style={{ minWidth: 0 }}>
                            <Text size="T400" truncate>
                              {action.label}
                            </Text>
                            <Text size="T200" priority="300" truncate>
                              {action.description}
                            </Text>
                          </Box>
                        </MenuItem>
                      ))}
                    {!actionMode &&
                      roomsToRender.map((roomId, index) => {
                        const room = getRoom(roomId);
                        if (!room) return null;

                        const dm = mDirects.has(roomId);
                        const dmUserId = dm && getDmUserId(roomId, getRoom, getSafeMyUserId());
                        const dmUsername = dmUserId && getMxIdLocalPart(dmUserId);
                        const dmUserServer = dmUserId && getMxIdServer(dmUserId);

                        const allParents = getAllParents(roomToParents, roomId);
                        const orphanParents =
                          allParents && orphanSpaces.filter((o) => allParents.has(o));
                        const perfectOrphanParent =
                          orphanParents && guessPerfectParent(roomId, orphanParents);

                        const exactParents = roomToParents.get(roomId);
                        const perfectParent =
                          exactParents && guessPerfectParent(roomId, Array.from(exactParents));

                        const unread = roomToUnread.get(roomId);

                        return (
                          <MenuItem
                            key={roomId}
                            as="button"
                            data-focus-index={index}
                            data-room-id={roomId}
                            data-space={room.isSpaceRoom()}
                            onClick={handleRoomClick}
                            variant={listFocus.index === index ? 'Primary' : 'Surface'}
                            id={optionId(index)}
                            role="option"
                            tabIndex={-1}
                            aria-selected={listFocus.index === index}
                            radii="400"
                            after={
                              <Box gap="100">
                                {dmUserServer && (
                                  <Text size="T200" priority="300" truncate>
                                    <b>{dmUserServer}</b>
                                  </Text>
                                )}
                                {!dm &&
                                  perfectOrphanParent &&
                                  getRoom(perfectOrphanParent)?.name && (
                                    <Text size="T200" priority="300" truncate>
                                      <b>{getRoom(perfectOrphanParent)?.name}</b>
                                    </Text>
                                  )}
                                {unread && (
                                  <UnreadBadgeCenter>
                                    <UnreadBadge
                                      highlight={unread.highlight > 0}
                                      count={unread.total}
                                    />
                                  </UnreadBadgeCenter>
                                )}
                              </Box>
                            }
                            before={
                              <Avatar size="200" radii={dm ? '400' : '300'}>
                                {dm || room.isSpaceRoom() ? (
                                  <RoomAvatar
                                    roomId={room.roomId}
                                    src={
                                      dm
                                        ? getDirectRoomAvatarUrl(room, 32)
                                        : getRoomAvatarUrl(room, 32)
                                    }
                                    alt={room.name}
                                    renderFallback={() => (
                                      <Text as="span" size="H6">
                                        {nameInitials(room.name)}
                                      </Text>
                                    )}
                                  />
                                ) : (
                                  <RoomIcon
                                    size="100"
                                    joinRule={normalizeRoomJoinRulePresentation(room.getJoinRule())}
                                    roomType={room.getType()}
                                  />
                                )}
                              </Avatar>
                            }
                          >
                            <Box grow="Yes" alignItems="Center" gap="100">
                              <Text size="T400" truncate>
                                {queryHighlighRegex
                                  ? highlightText(queryHighlighRegex, [room.name])
                                  : room.name}
                              </Text>
                              {dmUsername && (
                                <Text as="span" size="T200" priority="300" truncate>
                                  @
                                  {queryHighlighRegex
                                    ? highlightText(queryHighlighRegex, [dmUsername])
                                    : dmUsername}
                                </Text>
                              )}
                              {!dm &&
                                perfectParent &&
                                perfectParent !== perfectOrphanParent &&
                                getRoom(perfectParent)?.name && (
                                  <Text size="T200" priority="300" truncate>
                                    — {getRoom(perfectParent)?.name}
                                  </Text>
                                )}
                            </Box>
                          </MenuItem>
                        );
                      })}
                  </div>
                </Scroll>
              )}
            </Box>
            <Line size="300" />
            <Box shrink="No" justifyContent="Center" style={{ padding: config.space.S200 }}>
              <Text size="T200" priority="300">
                Type <b>#</b> for rooms, <b>@</b> for DMs, <b>*</b> for spaces and <b>&gt;</b> for
                actions. Hotkey: <b>{isMacOS() ? KeySymbol.Command : 'Ctrl'} + k</b>
              </Text>
            </Box>
          </Modal>
        </FocusTrap>
      </OverlayCenter>
    </Overlay>
  );
}

/** ⌘K / Ctrl+K (the `search` app shortcut) toggles `searchModalAtom`. */
export function SearchModalRenderer() {
  const [opened, setOpen] = useAtom(searchModalAtom);
  return opened && <Search requestClose={() => setOpen(false)} />;
}
