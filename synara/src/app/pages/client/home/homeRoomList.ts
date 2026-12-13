import type { RoomListPresentation } from '../../../features/matrix-dto/generated';
import {
  favoriteRoomIdsFromPresentation,
  orderRoomIdsByPresentation,
} from '../../../state/room-list/roomListPresentation';
import { makeNavCategoryId } from '../../../state/closedNavCategories';
import {
  buildRoomFolderSections,
  roomIdsInFolderSections,
  visibleWhenClosed,
  type RoomListSectionModel,
} from '../../../features/room-folders/roomFolderSections';

/**
 * Device-local room-list sort chrome. Legacy key `synara.roomListSort` is the
 * fallback when a section has no preference yet. Favorites and Rooms (and iOS
 * Channels / Direct messages) each persist their own order. Not Matrix account
 * data; favorites sync via `m.favourite`, sort stays per-device.
 */
export const ROOM_LIST_SORT_STORAGE_KEY = 'synara.roomListSort';

export type RoomListSort = 'recent' | 'name';

/**
 * The default sections, each with its own stored sort. Room folders are
 * sections too (`buildHomeRoomListSections`) but follow the Rooms sort.
 */
export type RoomListSection = 'favorites' | 'rooms' | 'directs';

export const DEFAULT_ROOM_LIST_SORT: RoomListSort = 'recent';

export const roomListSortStorageKey = (section: RoomListSection): string =>
  `${ROOM_LIST_SORT_STORAGE_KEY}.${section}`;

export const partitionHomeRooms = (
  roomIds: readonly string[],
  favoriteIds: ReadonlySet<string>
): { favoriteRoomIds: string[]; remainingRoomIds: string[] } => {
  const favoriteRoomIds: string[] = [];
  const remainingRoomIds: string[] = [];
  for (const roomId of roomIds) {
    if (favoriteIds.has(roomId)) {
      favoriteRoomIds.push(roomId);
    } else {
      remainingRoomIds.push(roomId);
    }
  }
  return { favoriteRoomIds, remainingRoomIds };
};

/** Joined `m.favourite` rooms, as Core classifies them. */
export const favoriteRoomIdSet = (presentation: RoomListPresentation): Set<string> =>
  favoriteRoomIdsFromPresentation(presentation);

const parseRoomListSort = (value: string | null | undefined): RoomListSort | undefined =>
  value === 'name' || value === 'recent' ? value : undefined;

export const readRoomListSort = (
  storage: Pick<Storage, 'getItem'> | undefined,
  section?: RoomListSection
): RoomListSort => {
  if (section) {
    const scoped = parseRoomListSort(storage?.getItem(roomListSortStorageKey(section)));
    if (scoped) return scoped;
  }
  return parseRoomListSort(storage?.getItem(ROOM_LIST_SORT_STORAGE_KEY)) ?? DEFAULT_ROOM_LIST_SORT;
};

export const writeRoomListSort = (
  storage: Pick<Storage, 'setItem'> | undefined,
  sort: RoomListSort,
  section?: RoomListSection
): void => {
  storage?.setItem(section ? roomListSortStorageKey(section) : ROOM_LIST_SORT_STORAGE_KEY, sort);
};

/**
 * Sort one section's room ids by Core's order for the chosen sort. Core owns
 * name normalization and the recent-activity rules (missing timestamps last).
 */
export const sortHomeRoomIds = (
  roomIds: readonly string[],
  presentation: RoomListPresentation,
  sort: RoomListSort
): string[] => orderRoomIdsByPresentation(roomIds, presentation, sort);

/** One sort per default section; folders follow `rooms`. */
export type RoomListSorts = Record<RoomListSection, RoomListSort>;

export const readRoomListSorts = (
  storage: Pick<Storage, 'getItem'> | undefined
): RoomListSorts => ({
  favorites: readRoomListSort(storage, 'favorites'),
  rooms: readRoomListSort(storage, 'rooms'),
  directs: readRoomListSort(storage, 'directs'),
});

/** Collapse ids. Direct messages keeps the former Direct pane's id, so its state carries over. */
export const HOME_SECTION_CATEGORY_IDS: Record<RoomListSection, string> = {
  favorites: makeNavCategoryId('home', 'favorites'),
  rooms: makeNavCategoryId('home', 'room'),
  directs: makeNavCategoryId('direct', 'direct'),
};

export type HomeRoomListSectionsInput = {
  /** Home rooms (outside any space, not DMs). */
  roomIds: readonly string[];
  directIds: readonly string[];
  presentation: RoomListPresentation;
  sorts: RoomListSorts;
  closedCategories: ReadonlySet<string>;
  hasUnread: (roomId: string) => boolean;
  selectedRoomId?: string;
  /** When true, the top section is "Recent & Pinned" instead of "Pinned" only. */
  recentPinnedEnabled?: boolean;
  /** Eligible recent room IDs (already filtered by recency window and excluding low priority). */
  recentRoomIds?: ReadonlySet<string>;
};

/**
 * The one Home list (NAV-12): a non-destructive Pinned (or Recent & Pinned)
 * lens at the top, followed by one section per room folder in folder order,
 * Rooms, then Direct messages.
 *
 * Pinned and recent rooms remain in their home folder / Rooms / Direct
 * messages section; a room appears at most twice (once in the top lens, once
 * in its directory location).
 */
export const buildHomeRoomListSections = ({
  roomIds,
  directIds,
  presentation,
  sorts,
  closedCategories,
  hasUnread,
  selectedRoomId,
  recentPinnedEnabled = false,
  recentRoomIds,
}: HomeRoomListSectionsInput): RoomListSectionModel[] => {
  const favoriteIds = favoriteRoomIdSet(presentation);
  const allHomeIds = [...roomIds, ...directIds];
  const pinnedIds = allHomeIds.filter((roomId) => favoriteIds.has(roomId));
  const pinnedSet = new Set(pinnedIds);

  const sortedPinnedIds = sortHomeRoomIds(pinnedIds, presentation, sorts.favorites);
  const topIds =
    recentPinnedEnabled && recentRoomIds
      ? [
          ...sortedPinnedIds,
          ...sortHomeRoomIds(
            allHomeIds.filter((roomId) => !pinnedSet.has(roomId) && recentRoomIds.has(roomId)),
            presentation,
            'recent'
          ),
        ]
      : sortedPinnedIds;

  const homeRoomIdSet = new Set(roomIds);
  const folders = buildRoomFolderSections({
    presentation,
    scope: 'home',
    inView: (roomId) => homeRoomIdSet.has(roomId),
    order: sorts.rooms,
    closedCategories,
    hasUnread,
    selectedRoomId,
    keepEmpty: 'all',
  });
  const filed = roomIdsInFolderSections(folders);

  const buildTopSection = (): RoomListSectionModel[] => {
    if (topIds.length === 0) return [];
    const categoryId = HOME_SECTION_CATEGORY_IDS.favorites;
    const closed = closedCategories.has(categoryId);
    return [
      {
        id: 'favorites',
        kind: 'favorites',
        categoryId,
        closed,
        roomIds: topIds,
        rows: visibleWhenClosed(topIds, closed, hasUnread, selectedRoomId),
      },
    ];
  };

  const section = (kind: RoomListSection, ids: readonly string[]): RoomListSectionModel[] => {
    if (ids.length === 0) return [];
    const categoryId = HOME_SECTION_CATEGORY_IDS[kind];
    const closed = closedCategories.has(categoryId);
    const sorted = sortHomeRoomIds(ids, presentation, sorts[kind]);
    return [
      {
        id: kind,
        kind,
        categoryId,
        closed,
        roomIds: sorted,
        rows: visibleWhenClosed(sorted, closed, hasUnread, selectedRoomId),
      },
    ];
  };
  return [
    ...buildTopSection(),
    ...folders,
    ...section(
      'rooms',
      roomIds.filter((roomId) => !filed.has(roomId))
    ),
    ...section('directs', directIds),
  ];
};
