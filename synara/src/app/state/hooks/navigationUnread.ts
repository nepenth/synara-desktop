import { atom, useAtomValue, type Atom } from 'jotai';
import { selectAtom } from 'jotai/utils';
import type { RoomToParents, Unread } from '../../../types/matrix/room';
import type { RoomSummary } from '../../features/matrix-dto/room';
import type { RoomListPresentation } from '../../features/matrix-dto/generated';
import {
  nativeRoomListSnapshotAtom,
  sameStringList,
  useNativeRoomListSnapshot,
} from '../room-list/roomList';
import { roomToParentsAtom } from '../room/roomToParents';
import { unreadEqual, unreadInfosFromPresentation } from '../room/roomToUnread';

/**
 * `home`: rooms outside any space (the Home pane's Rooms and their route).
 * `direct`: DMs (the Direct messages section and `/direct/` routes).
 * `merged`: both, the one Home list (NAV-12) and its rail badge, so one
 * attention count is not split between two tabs.
 */
export type NavigationScope = 'home' | 'direct' | 'merged';

export type NativeNavigationScope = {
  roomIds: string[];
  unread: Unread | undefined;
  /**
   * Red-count attention (Slack): mentions in rooms plus every unread DM
   * message. Plain unread in a room adds nothing here; it shows as a dot.
   */
  attention: number;
};

const inScope = (
  room: RoomSummary,
  roomToParents: RoomToParents,
  scope: NavigationScope
): boolean => {
  const homeRoom = !room.isDirect && !roomToParents.has(room.roomId);
  if (scope === 'direct') return room.isDirect;
  if (scope === 'home') return homeRoom;
  return room.isDirect || homeRoom;
};

/** Keep the rail scope and counts on the same native revision as room tiles. */
export const nativeNavigationScope = (
  rooms: readonly RoomSummary[],
  presentation: RoomListPresentation,
  roomToParents: RoomToParents,
  scope: NavigationScope
): NativeNavigationScope => {
  const scopedRooms = rooms.filter(
    (room) => room.membership === 'join' && !room.isSpace && inScope(room, roomToParents, scope)
  );
  const directIds = new Set(scopedRooms.filter((room) => room.isDirect).map((r) => r.roomId));
  const unreadInfos = unreadInfosFromPresentation(
    presentation,
    new Set(scopedRooms.map((room) => room.roomId))
  );
  const unread: Unread | undefined =
    unreadInfos.length === 0
      ? undefined
      : {
          total: unreadInfos.reduce((sum, info) => sum + info.total, 0),
          highlight: unreadInfos.reduce((sum, info) => sum + info.highlight, 0),
          from: new Set(unreadInfos.map((info) => info.roomId)),
        };
  const attention = unreadInfos.reduce(
    (sum, info) =>
      sum + (directIds.has(info.roomId) ? Math.max(info.total, info.highlight) : info.highlight),
    0
  );
  return { roomIds: scopedRooms.map((room) => room.roomId), unread, attention };
};

/**
 * `next`, keeping the room ids, the unread and the whole scope of `previous`
 * where they are equal. Most snapshots change one room's summary and leave a
 * scope's rooms and counts as they were; readers keyed on these then do no
 * work.
 */
export const shareNativeNavigationScope = (
  previous: NativeNavigationScope | undefined,
  next: NativeNavigationScope
): NativeNavigationScope => {
  if (!previous) return next;
  const roomIds = sameStringList(previous.roomIds, next.roomIds) ? previous.roomIds : next.roomIds;
  const sameUnread =
    previous.unread === next.unread ||
    (!!previous.unread && !!next.unread && unreadEqual(previous.unread, next.unread));
  const unread = sameUnread ? previous.unread : next.unread;
  if (
    roomIds === previous.roomIds &&
    unread === previous.unread &&
    previous.attention === next.attention
  ) {
    return previous;
  }
  return { roomIds, unread, attention: next.attention };
};

/** One scope for every reader: built once per snapshot, not once per caller. */
const navigationScopeAtom = (scope: NavigationScope): Atom<NativeNavigationScope> =>
  selectAtom(
    atom((get) => {
      const snapshot = get(nativeRoomListSnapshotAtom);
      return nativeNavigationScope(
        snapshot.rooms,
        snapshot.presentation,
        get(roomToParentsAtom),
        scope
      );
    }),
    (next, previous?: NativeNavigationScope) => shareNativeNavigationScope(previous, next)
  );

const navigationScopeAtoms: Record<NavigationScope, Atom<NativeNavigationScope>> = {
  home: navigationScopeAtom('home'),
  direct: navigationScopeAtom('direct'),
  merged: navigationScopeAtom('merged'),
};

/** The shared scope atom; exported for tests. */
export const nativeNavigationScopeAtom = (scope: NavigationScope): Atom<NativeNavigationScope> =>
  navigationScopeAtoms[scope];

export const useNativeNavigationScope = (scope: NavigationScope): NativeNavigationScope => {
  // Callers have always rendered on every room-list snapshot and space-parent
  // change, and some read the room facade while they do. Keep that; what
  // changes is that the scope they get back keeps its identity.
  useNativeRoomListSnapshot();
  useAtomValue(roomToParentsAtom);
  return useAtomValue(navigationScopeAtoms[scope]);
};
