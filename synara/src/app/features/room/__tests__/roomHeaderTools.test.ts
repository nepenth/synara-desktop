import assert from 'node:assert/strict';
import test from 'node:test';
import {
  DEFAULT_PINNED_ROOM_HEADER_TOOLS,
  ROOM_HEADER_TOOL_IDS,
  normalizePinnedRoomHeaderTools,
  roomHeaderToolCapacity,
  toggleRoomHeaderToolPin,
  visibleRoomHeaderTools,
  type RoomHeaderToolId,
} from '../roomHeaderTools';

const ALL: RoomHeaderToolId[] = [...ROOM_HEADER_TOOL_IDS];

test('the default header keeps Search, Threads and Members (Call stays unpinned until active)', () => {
  assert.deepEqual(DEFAULT_PINNED_ROOM_HEADER_TOOLS, ['search', 'threads', 'members']);
  assert.deepEqual(visibleRoomHeaderTools(DEFAULT_PINNED_ROOM_HEADER_TOOLS, ALL, 900), [
    'search',
    'threads',
    'members',
  ]);
});

test('a stored pin list drops unknown ids and keeps the header order', () => {
  assert.deepEqual(normalizePinnedRoomHeaderTools(['members', 'bogus', 'call', 'call', 7]), [
    'call',
    'members',
  ]);
  // No pins at all is a choice; anything that is not a list is the default.
  assert.deepEqual(normalizePinnedRoomHeaderTools([]), []);
  assert.deepEqual(normalizePinnedRoomHeaderTools(undefined), [
    ...DEFAULT_PINNED_ROOM_HEADER_TOOLS,
  ]);
  assert.deepEqual(normalizePinnedRoomHeaderTools('search'), [...DEFAULT_PINNED_ROOM_HEADER_TOOLS]);
});

test('pinning and unpinning a tool keeps the header order', () => {
  assert.deepEqual(toggleRoomHeaderToolPin(['call', 'members'], 'search'), [
    'call',
    'search',
    'members',
  ]);
  assert.deepEqual(toggleRoomHeaderToolPin(['call', 'search', 'members'], 'call'), [
    'search',
    'members',
  ]);
});

test('an unmeasured header shows every pinned tool; a 600px one fits six', () => {
  assert.equal(roomHeaderToolCapacity(0), ROOM_HEADER_TOOL_IDS.length);
  assert.equal(roomHeaderToolCapacity(600), 6);
  assert.equal(roomHeaderToolCapacity(599), 5);
  // A phone-width header still has room for one: a pinned Call.
  assert.equal(roomHeaderToolCapacity(375), 1);
  assert.deepEqual(visibleRoomHeaderTools(ALL, ALL, 0), ALL);
});

test('a narrow header drops tools one at a time, least important first', () => {
  const shownAt = (width: number) => visibleRoomHeaderTools(ALL, ALL, width);
  assert.deepEqual(shownAt(680), ALL);
  assert.deepEqual(shownAt(640), [
    'call',
    'search',
    'threads',
    'pins',
    'shared',
    'notes',
    'members',
  ]);
  assert.deepEqual(shownAt(600), ['call', 'search', 'threads', 'pins', 'shared', 'members']);
  assert.deepEqual(shownAt(560), ['call', 'search', 'threads', 'pins', 'members']);
  assert.deepEqual(shownAt(520), ['call', 'search', 'threads', 'members']);
  assert.deepEqual(shownAt(480), ['call', 'search', 'threads']);
  assert.deepEqual(shownAt(440), ['call', 'search']);
  assert.deepEqual(shownAt(375), ['call']);
});

test('tools a room does not have are never shown, and never take a place', () => {
  const available: RoomHeaderToolId[] = ['call', 'search', 'threads', 'pins', 'notes'];
  assert.deepEqual(visibleRoomHeaderTools(ALL, available, 900), available);
  // With Call unpinned, the one place a phone-width header has goes to Search.
  assert.deepEqual(visibleRoomHeaderTools(['search', 'threads'], available, 375), ['search']);
  assert.deepEqual(visibleRoomHeaderTools([], available, 900), []);
});
