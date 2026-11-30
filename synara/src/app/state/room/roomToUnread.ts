import { atom, useSetAtom } from 'jotai';
import { useEffect } from 'react';
import type { RoomListPresentation } from '../../features/matrix-dto/generated';
import { attentionToUnread, roomAttentionRows } from '../room-list/roomListPresentation';
import { RoomToUnread, UnreadInfo, Unread } from '../../../types/matrix/room';
import { useNativeRoomListSnapshot } from '../room-list/roomList';

export const unreadEqual = (u1: Unread, u2: Unread): boolean => {
  const countEqual = u1.highlight === u2.highlight && u1.total === u2.total;

  if (!countEqual) return false;

  const f1 = u1.from;
  const f2 = u2.from;
  if (f1 === null && f2 === null) return true;
  if (f1 === null || f2 === null) return false;

  if (f1.size !== f2.size) return false;

  let fromEqual = true;
  f1?.forEach((item) => {
    if (!f2?.has(item)) {
      fromEqual = false;
    }
  });

  return fromEqual;
};

/** Core's per-room attention rows (no space rollups) as unread infos. */
export const unreadInfosFromPresentation = (
  presentation: RoomListPresentation,
  roomIds?: ReadonlySet<string>
): UnreadInfo[] =>
  roomAttentionRows(presentation, roomIds).map((row) => ({
    roomId: row.roomId,
    highlight: row.highlight,
    total: row.total,
  }));

const baseRoomToUnread = atom<RoomToUnread>(new Map());

/** Room and space unread from Core's presentation; written only by the binder below. */
export const roomToUnreadAtom = atom<RoomToUnread>((get) => get(baseRoomToUnread));

/** Map Core's attention rows, space rollups included, to the unread atom shape. */
export const roomToUnreadFromPresentation = (presentation: RoomListPresentation): RoomToUnread =>
  new Map(presentation.unread.map((row) => [row.roomId, attentionToUnread(row)]));

/**
 * Same rooms in the same order with equal unread. Lets the binder keep the
 * published map, so whole-map readers do not re-render on a snapshot that
 * changed no unread row.
 */
export const sameRoomToUnread = (left: RoomToUnread, right: RoomToUnread): boolean => {
  if (left === right) return true;
  if (left.size !== right.size) return false;
  const rightEntries = right.entries();
  for (const [roomId, unread] of left) {
    const entry = rightEntries.next().value;
    if (!entry || entry[0] !== roomId || !unreadEqual(unread, entry[1])) return false;
  }
  return true;
};

/**
 * Drive list/nav/platform unread badges from the native room-list snapshot.
 * Core computes per-room attention and the space parent rollup.
 */
export const useBindRoomToUnreadAtom = () => {
  const setRoomToUnread = useSetAtom(baseRoomToUnread);
  const snapshot = useNativeRoomListSnapshot();

  useEffect(() => {
    const next = roomToUnreadFromPresentation(snapshot.presentation);
    // Every snapshot carries a fresh presentation; most change no unread row.
    setRoomToUnread((previous) => (sameRoomToUnread(previous, next) ? previous : next));
  }, [setRoomToUnread, snapshot.presentation]);
};
