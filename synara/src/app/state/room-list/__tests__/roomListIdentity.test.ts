import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import type { RoomSummary } from '../../../features/matrix-dto/room';
import {
  knownRoomListRevision,
  parseNativeRoomListSnapshotReply,
  sameNativeRoomListSnapshot,
  sameStringList,
  shareNativeRoomListSnapshot,
} from '../roomList';
import { EMPTY_ROOM_LIST_PRESENTATION, roomRankByOrder } from '../roomListPresentation';

const room = (overrides: Partial<RoomSummary> & Pick<RoomSummary, 'roomId'>): RoomSummary =>
  ({
    membership: 'join',
    isDirect: false,
    isSpace: false,
    isCall: false,
    hasActiveCall: false,
    activeCallParticipantCount: 0,
    isFavorite: false,
    isEncrypted: false,
    encryptionStatus: 'not_encrypted',
    unreadCount: 0,
    highlightCount: 0,
    markedUnread: false,
    lastMessageIsAgentApproval: false,
    ...overrides,
  }) as RoomSummary;

test('sameStringList compares order and identity, not array reference', () => {
  const first = ['!a', '!b'];
  assert.equal(sameStringList(first, ['!a', '!b']), true);
  assert.equal(sameStringList(first, first), true);
  assert.equal(sameStringList(first, ['!b', '!a']), false);
  assert.equal(sameStringList(first, ['!a']), false);
});

test('sameNativeRoomListSnapshot ignores a new object with the same unread-bearing fields', () => {
  const snapshot = {
    sessionGeneration: 3,
    orderedRoomIds: ['!a'],
    rooms: [room({ roomId: '!a', unreadCount: 2, name: 'Room' })],
    presentation: EMPTY_ROOM_LIST_PRESENTATION,
  };
  assert.equal(
    sameNativeRoomListSnapshot(snapshot, {
      sessionGeneration: 3,
      orderedRoomIds: ['!a'],
      rooms: [room({ roomId: '!a', unreadCount: 2, name: 'Room' })],
      presentation: { ...EMPTY_ROOM_LIST_PRESENTATION },
    }),
    true
  );
  assert.equal(
    sameNativeRoomListSnapshot(snapshot, {
      sessionGeneration: 3,
      orderedRoomIds: ['!a'],
      rooms: [room({ roomId: '!a', unreadCount: 3, name: 'Room' })],
      presentation: EMPTY_ROOM_LIST_PRESENTATION,
    }),
    false
  );
  assert.equal(
    sameNativeRoomListSnapshot(snapshot, {
      ...snapshot,
      presentation: { ...EMPTY_ROOM_LIST_PRESENTATION, unreadTotal: 2 },
    }),
    false
  );
});

test('room list poll skips atom writes when the snapshot is unchanged', () => {
  const source = readFileSync('src/app/state/room-list/roomList.ts', 'utf8');
  assert.match(
    source,
    /export const allRoomsAtom = selectAtom\(\s*nativeRoomListSnapshotAtom,\s*\(snapshot\) => snapshot\.orderedRoomIds,\s*sameStringList\s*\)/
  );
  assert.match(
    source,
    /if \(sameNativeRoomListSnapshot\(latestNativeRoomListSnapshot, snapshot\)\) return/
  );
});

const wireSnapshot = (sessionGeneration = 3) => ({
  sessionGeneration,
  orderedRoomIds: [],
  rooms: [],
  presentation: EMPTY_ROOM_LIST_PRESENTATION,
});

test('room list reply parser accepts exactly the unchanged and snapshot shapes', () => {
  assert.deepEqual(parseNativeRoomListSnapshotReply({ sessionGeneration: 3, revision: 7 }), {
    kind: 'unchanged',
    sessionGeneration: 3,
    revision: 7,
  });
  const reply = parseNativeRoomListSnapshotReply({ revision: 0, snapshot: wireSnapshot() });
  assert.equal(reply?.kind, 'snapshot');
  assert.equal(reply?.revision, 0);
  assert.equal(reply?.kind === 'snapshot' && reply.snapshot.sessionGeneration, 3);
});

test('room list reply parser fails closed on unknown or malformed shapes', () => {
  const rejected: unknown[] = [
    null,
    undefined,
    7,
    'unchanged',
    [],
    {},
    { revision: 7 },
    { sessionGeneration: 3 },
    { sessionGeneration: 3, revision: -1 },
    { sessionGeneration: 3, revision: 1.5 },
    { sessionGeneration: '3', revision: 7 },
    { sessionGeneration: 3, revision: 7, extra: true },
    { revision: 7, snapshot: wireSnapshot(), sessionGeneration: 3 },
    { revision: 7, snapshot: null },
    { revision: '7', snapshot: wireSnapshot() },
    { revision: 7, snapshot: { ...wireSnapshot(), rooms: [{}] } },
    // A bare snapshot (the old command's shape) is not a reply.
    wireSnapshot(),
  ];
  for (const value of rejected) {
    assert.equal(parseNativeRoomListSnapshotReply(value), null, JSON.stringify(value));
  }
});

test('knownRevision is sent only for a held snapshot of the signed-in session', () => {
  const held = { ...wireSnapshot(3), presentation: EMPTY_ROOM_LIST_PRESENTATION };
  assert.equal(knownRoomListRevision(held, 5, 3), 5);
  assert.equal(knownRoomListRevision(held, 0, 3), 0);
  assert.equal(knownRoomListRevision(held, undefined, 3), undefined);
  assert.equal(knownRoomListRevision(held, 5, 4), undefined);
});

test('room list refresh probes with the held revision and skips work when unchanged', () => {
  const source = readFileSync('src/app/state/room-list/roomList.ts', 'utf8');
  assert.match(source, /'matrix_room_list_snapshot_since',\s*\{ knownRevision \}/);
  assert.doesNotMatch(
    source,
    /invokeDesktopWithAvailability<unknown>\('matrix_room_list_snapshot'\)/
  );
  assert.match(source, /latestNativeRoomListSnapshot,\s*latestNativeRoomListRevision,/);
  assert.match(source, /latestNativeRoomListRevision = reply\.revision;/);
});

test('a published snapshot keeps the previous objects for everything that did not change', () => {
  const presentation = {
    ...EMPTY_ROOM_LIST_PRESENTATION,
    recentOrder: ['!a', '!b', '!c'],
    nameOrder: ['!a', '!b', '!c'],
    favoriteRoomIds: ['!c'],
    unread: [{ roomId: '!a', highlight: 0, total: 1 }],
  };
  const previous = {
    sessionGeneration: 3,
    orderedRoomIds: ['!a', '!b', '!c'],
    rooms: [
      room({ roomId: '!a', name: 'A', unreadCount: 1 }),
      room({ roomId: '!b', name: 'B', heroes: [{ userId: '@h:example.org', inCall: false }] }),
      room({ roomId: '!c', name: 'C' }),
    ],
    presentation,
  };
  // What Core sends after one message in !b: all-new objects, !b moved first.
  const reparsed: typeof previous = JSON.parse(JSON.stringify(previous));
  const next = {
    ...reparsed,
    orderedRoomIds: ['!b', '!a', '!c'],
    rooms: [
      { ...reparsed.rooms[1], lastMessagePreview: 'hello' },
      reparsed.rooms[0],
      reparsed.rooms[2],
    ],
    presentation: { ...reparsed.presentation, recentOrder: ['!b', '!a', '!c'] },
  };
  const shared = shareNativeRoomListSnapshot(previous, next);

  // Same values as Core sent.
  assert.deepEqual(shared, next);
  // Unchanged rooms keep their object, wherever they moved; the changed one is new.
  assert.equal(shared.rooms[1], previous.rooms[0]);
  assert.equal(shared.rooms[2], previous.rooms[2]);
  assert.equal(shared.rooms[0], next.rooms[0]);
  // Unchanged presentation parts keep theirs; the changed order is new.
  assert.equal(shared.presentation.nameOrder, presentation.nameOrder);
  assert.equal(shared.presentation.favoriteRoomIds, presentation.favoriteRoomIds);
  assert.equal(shared.presentation.unread, presentation.unread);
  assert.equal(shared.presentation.folders, presentation.folders);
  assert.equal(shared.presentation.recentOrder, next.presentation.recentOrder);
  assert.notEqual(shared.presentation, presentation);
});

test('a snapshot that only changes one room keeps the lists and the whole presentation', () => {
  const previous = {
    sessionGeneration: 3,
    orderedRoomIds: ['!a', '!b'],
    rooms: [room({ roomId: '!a', name: 'A' }), room({ roomId: '!b', name: 'B' })],
    presentation: { ...EMPTY_ROOM_LIST_PRESENTATION, recentOrder: ['!a', '!b'] },
  };
  const next: typeof previous = JSON.parse(JSON.stringify(previous));
  next.rooms[0] = { ...next.rooms[0], lastMessagePreview: 'edited' };
  const shared = shareNativeRoomListSnapshot(previous, next);
  assert.deepEqual(shared, next);
  assert.equal(shared.presentation, previous.presentation);
  assert.equal(shared.orderedRoomIds, previous.orderedRoomIds);
  assert.equal(shared.rooms[1], previous.rooms[1]);
  assert.notEqual(shared.rooms, previous.rooms);

  // Nothing is shared with another session's snapshot.
  const other = { ...next, sessionGeneration: 4 };
  assert.equal(shareNativeRoomListSnapshot(previous, other), other);
});

test('one rank map serves every section sorted by the same order', () => {
  const order = ['!b', '!a'];
  assert.equal(roomRankByOrder(order), roomRankByOrder(order));
  assert.notEqual(roomRankByOrder(order), roomRankByOrder([...order]));
  assert.deepEqual(
    [...roomRankByOrder(order)],
    [
      ['!b', 0],
      ['!a', 1],
    ]
  );
});
