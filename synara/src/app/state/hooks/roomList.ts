import { Atom, useAtomValue } from 'jotai';
import { useCallback, useMemo } from 'react';
import { getAllParents, isRoom, isSpace, isUnsupportedRoom } from '../../utils/room';
import { compareRoomsEqual } from '../room-list/utils';
import { useNativeRoomListSnapshot } from '../room-list/roomList';
import { RoomToParents } from '../../../types/matrix/room';

import { getNativeRoom } from '../../native/nativeSession';
export type RoomsAtom = Atom<string[]>;
export type RoomSelector = (roomId: string) => boolean | undefined;

/**
 * Keeps a filtered room list while its contents are equal: the first list is
 * returned as given, and a later one with the same ids in the same order
 * returns the list already held.
 */
export const keepEqualRoomList = (): ((filtered: string[]) => string[]) => {
  let held: string[] | undefined;
  return (filtered) => {
    if (!held || !compareRoomsEqual(held, filtered)) held = filtered;
    return held;
  };
};

export const useSelectedRooms = (roomsAtom: RoomsAtom, selector: RoomSelector) => {
  // Native room wrappers update their summaries in place. Observe the native
  // projection as a revision source so a same-ID list still re-renders names,
  // avatars, membership, and unread state after a live snapshot: each snapshot
  // gives callers a new list, which they read the updated wrappers through.
  const nativeSnapshot = useNativeRoomListSnapshot();
  const rooms = useAtomValue(roomsAtom);
  // Within one snapshot an equal list keeps its identity. This used to be a
  // derived atom made, subscribed and dropped again on every snapshot; the
  // list it produced is the same.
  const keep = useMemo(() => {
    void roomsAtom;
    void selector;
    void nativeSnapshot;
    return keepEqualRoomList();
  }, [roomsAtom, selector, nativeSnapshot]);
  return useMemo(() => keep(rooms.filter(selector)), [keep, rooms, selector]);
};

export type SpaceChildSelectorFactory = (parentId: string) => RoomSelector;

export const useRecursiveChildScopeFactory = (
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isRoom(getNativeRoom(roomId)) &&
      roomToParents.has(roomId) &&
      getAllParents(roomToParents, roomId).has(parentId),
    [roomToParents]
  );

export const useChildSpaceScopeFactory = (
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isSpace(getNativeRoom(roomId)) && roomToParents.get(roomId)?.has(parentId),
    [roomToParents]
  );

export const useRecursiveChildSpaceScopeFactory = (
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isSpace(getNativeRoom(roomId)) &&
      roomToParents.has(roomId) &&
      getAllParents(roomToParents, roomId).has(parentId),
    [roomToParents]
  );

export const useChildRoomScopeFactory = (
  mDirects: Set<string>,
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isRoom(getNativeRoom(roomId)) &&
      !mDirects.has(roomId) &&
      roomToParents.get(roomId)?.has(parentId),
    [mDirects, roomToParents]
  );

export const useRecursiveChildRoomScopeFactory = (
  mDirects: Set<string>,
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isRoom(getNativeRoom(roomId)) &&
      !mDirects.has(roomId) &&
      roomToParents.has(roomId) &&
      getAllParents(roomToParents, roomId).has(parentId),
    [mDirects, roomToParents]
  );

export const useChildDirectScopeFactory = (
  mDirects: Set<string>,
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isRoom(getNativeRoom(roomId)) &&
      mDirects.has(roomId) &&
      roomToParents.get(roomId)?.has(parentId),
    [mDirects, roomToParents]
  );

export const useRecursiveChildDirectScopeFactory = (
  mDirects: Set<string>,
  roomToParents: RoomToParents
): SpaceChildSelectorFactory =>
  useCallback(
    (parentId: string) => (roomId) =>
      isRoom(getNativeRoom(roomId)) &&
      mDirects.has(roomId) &&
      roomToParents.has(roomId) &&
      getAllParents(roomToParents, roomId).has(parentId),
    [mDirects, roomToParents]
  );

export const useSpaceChildren = (
  roomsAtom: RoomsAtom,
  spaceId: string,
  selectorFactory: SpaceChildSelectorFactory
) => {
  const recursiveChildRoomSelector = useMemo(
    () => selectorFactory(spaceId),
    [selectorFactory, spaceId]
  );
  return useSelectedRooms(roomsAtom, recursiveChildRoomSelector);
};

export const useSpaces = (roomsAtom: RoomsAtom) => {
  const selector: RoomSelector = useCallback((roomId) => isSpace(getNativeRoom(roomId)), []);
  return useSelectedRooms(roomsAtom, selector);
};

export const useOrphanSpaces = (roomsAtom: RoomsAtom, roomToParents: RoomToParents) => {
  const selector: RoomSelector = useCallback(
    (roomId) => isSpace(getNativeRoom(roomId)) && !roomToParents.has(roomId),
    [roomToParents]
  );
  return useSelectedRooms(roomsAtom, selector);
};

export const useRooms = (roomsAtom: RoomsAtom, mDirects: Set<string>) => {
  const selector: RoomSelector = useCallback(
    (roomId: string) => isRoom(getNativeRoom(roomId)) && !mDirects.has(roomId),
    [mDirects]
  );
  return useSelectedRooms(roomsAtom, selector);
};

export const useOrphanRooms = (
  roomsAtom: RoomsAtom,
  mDirects: Set<string>,
  roomToParents: RoomToParents
) => {
  const selector: RoomSelector = useCallback(
    (roomId) =>
      isRoom(getNativeRoom(roomId)) && !mDirects.has(roomId) && !roomToParents.has(roomId),
    [mDirects, roomToParents]
  );
  return useSelectedRooms(roomsAtom, selector);
};

export const useDirects = (roomsAtom: RoomsAtom, mDirects: Set<string>) => {
  const selector: RoomSelector = useCallback(
    (roomId) => isRoom(getNativeRoom(roomId)) && mDirects.has(roomId),
    [mDirects]
  );
  return useSelectedRooms(roomsAtom, selector);
};

export const useUnsupportedRooms = (roomsAtom: RoomsAtom) => {
  const selector: RoomSelector = useCallback(
    (roomId) => isUnsupportedRoom(getNativeRoom(roomId)),
    []
  );
  return useSelectedRooms(roomsAtom, selector);
};
