import assert from 'node:assert/strict';
import test from 'node:test';
import {
  clampRecentPinnedDays,
  DEFAULT_RECENT_PINNED_DAYS,
  MAX_RECENT_PINNED_DAYS,
  MIN_RECENT_PINNED_DAYS,
  selectRecentRoomIds,
} from '../recentRooms';
import {
  buildHomeRoomListSections,
  type RoomListSorts,
} from '../../../pages/client/home/homeRoomList';
import { EMPTY_ROOM_LIST_PRESENTATION } from '../roomListPresentation';

const DAY_MS = 86_400_000;
const NOW = 1_800_000_000_000;

test('clampRecentPinnedDays clamps to 1..14 days with 7-day default', () => {
  assert.equal(clampRecentPinnedDays(undefined), DEFAULT_RECENT_PINNED_DAYS);
  assert.equal(clampRecentPinnedDays(Number.NaN), DEFAULT_RECENT_PINNED_DAYS);
  assert.equal(clampRecentPinnedDays(0), MIN_RECENT_PINNED_DAYS);
  assert.equal(clampRecentPinnedDays(-5), MIN_RECENT_PINNED_DAYS);
  assert.equal(clampRecentPinnedDays(3.6), 4);
  assert.equal(clampRecentPinnedDays(99), MAX_RECENT_PINNED_DAYS);
});

test('selectRecentRoomIds includes joined rooms within window, excludes low priority, invites, and old rooms', () => {
  const recent = selectRecentRoomIds(
    [
      {
        roomId: '!fresh:x',
        membership: 'join',
        isLowPriority: false,
        lastActivityTs: NOW - 2 * DAY_MS,
      },
      {
        roomId: '!boundary:x',
        membership: 'join',
        isLowPriority: false,
        lastActivityTs: NOW - 7 * DAY_MS,
      },
      {
        roomId: '!stale:x',
        membership: 'join',
        isLowPriority: false,
        lastActivityTs: NOW - 8 * DAY_MS,
      },
      {
        roomId: '!lowpri-fresh:x',
        membership: 'join',
        isLowPriority: true,
        lastActivityTs: NOW - 1 * DAY_MS,
      },
      {
        roomId: '!invite-fresh:x',
        membership: 'invite',
        isLowPriority: false,
        lastActivityTs: NOW - 1 * DAY_MS,
      },
      { roomId: '!no-ts:x', membership: 'join', isLowPriority: false, lastActivityTs: undefined },
    ],
    7,
    NOW
  );
  assert.deepEqual([...recent].sort(), ['!boundary:x', '!fresh:x']);

  // Advancing the clock past the boundary expires !boundary:x without mutating rooms.
  const later = selectRecentRoomIds(
    [
      {
        roomId: '!fresh:x',
        membership: 'join',
        isLowPriority: false,
        lastActivityTs: NOW - 2 * DAY_MS,
      },
      {
        roomId: '!boundary:x',
        membership: 'join',
        isLowPriority: false,
        lastActivityTs: NOW - 7 * DAY_MS,
      },
    ],
    7,
    NOW + 60_000
  );
  assert.deepEqual([...later], ['!fresh:x']);
});

test('Recent & Pinned puts pinned first, deduplicates pinned+recent, and keeps rooms in folders', () => {
  const sorts: RoomListSorts = { favorites: 'recent', rooms: 'recent', directs: 'recent' };
  const presentation = {
    ...EMPTY_ROOM_LIST_PRESENTATION,
    recentOrder: [
      '!recent-dm',
      '!pinned-and-recent',
      '!recent-filed',
      '!pinned-stale',
      '!old-unread',
    ],
    nameOrder: [
      '!old-unread',
      '!pinned-and-recent',
      '!pinned-stale',
      '!recent-dm',
      '!recent-filed',
    ],
    favoriteRoomIds: ['!pinned-and-recent', '!pinned-stale'],
    folders: [
      {
        id: 'work',
        name: 'Work',
        roomIds: ['!pinned-and-recent', '!recent-filed'],
        recentOrder: ['!pinned-and-recent', '!recent-filed'],
        nameOrder: ['!pinned-and-recent', '!recent-filed'],
        unreadHighlight: 0,
        unreadTotal: 0,
        unreadRoomIds: [],
      },
    ],
  };

  // `!old-unread` has an unread message outside the window and is NOT pinned: must NOT enter Recent & Pinned.
  const recentRoomIds = new Set(['!pinned-and-recent', '!recent-filed', '!recent-dm']);
  const sections = buildHomeRoomListSections({
    roomIds: ['!pinned-and-recent', '!pinned-stale', '!recent-filed', '!old-unread'],
    directIds: ['!recent-dm'],
    presentation,
    sorts,
    closedCategories: new Set(),
    hasUnread: (id) => id === '!old-unread' || id === '!pinned-stale',
    recentPinnedEnabled: true,
    recentRoomIds,
  });

  const byId = Object.fromEntries(sections.map((section) => [section.id, section.roomIds]));
  // Pinned first (even stale), then unpinned recent in Core recent order; deduplicated; no !old-unread.
  assert.deepEqual(byId.favorites, [
    '!pinned-and-recent',
    '!pinned-stale',
    '!recent-dm',
    '!recent-filed',
  ]);
  // Non-destructive: both stay in Work folder; stale pinned stays in Rooms; DM stays in Directs.
  assert.deepEqual(byId['folder:work'], ['!pinned-and-recent', '!recent-filed']);
  assert.deepEqual(byId.rooms, ['!pinned-stale', '!old-unread']);
  assert.deepEqual(byId.directs, ['!recent-dm']);
});
