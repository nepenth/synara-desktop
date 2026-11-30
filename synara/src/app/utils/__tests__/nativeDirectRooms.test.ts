import assert from 'node:assert/strict';
import test from 'node:test';
import type { DesktopInvokeResult } from '../desktop';
import {
  createNativeSession,
  getNativeRoom,
  nativeSession,
  setNativeSessionForTests,
} from '../../native/nativeSession';
import type { NativeInvoke } from '../../native/nativeWire';
import {
  getCanonicalAliasOrRoomId,
  getDMRoomFor,
  guessDmRoomUserId,
  roomLinkIdSignature,
} from '../matrix';

const ME = '@me:example.org';

const summary = (roomId: string, overrides: Record<string, unknown> = {}) => ({
  roomId,
  name: roomId,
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
});

const withRooms = async (rooms: Record<string, unknown>[], run: () => void) => {
  const routes: Record<string, unknown> = {
    matrix_session_snapshot: {
      status: 'logged_in',
      user_id: ME,
      device_id: 'DEVICE',
      homeserver_url: 'https://example.org',
      sessionGeneration: 3,
    },
    matrix_room_list_snapshot: { sessionGeneration: 3, rooms },
  };
  const invoke: NativeInvoke = async (command) =>
    (Object.prototype.hasOwnProperty.call(routes, command)
      ? { available: true, value: routes[command] }
      : { available: false }) as DesktopInvokeResult<unknown>;
  const session = createNativeSession(invoke);
  await session.refresh();
  const original = nativeSession();
  setNativeSessionForTests(session);
  try {
    run();
  } finally {
    setNativeSessionForTests(original);
  }
};

test('D15: an existing DM is found from Core summaries, most recent first', async () => {
  await withRooms(
    [
      summary('!old:example.org', {
        isDirect: true,
        directUserId: '@bob:example.org',
        lastActivityTs: 10,
      }),
      summary('!new:example.org', {
        isDirect: true,
        directUserId: '@bob:example.org',
        lastActivityTs: 20,
      }),
      summary('!left:example.org', {
        isDirect: true,
        directUserId: '@bob:example.org',
        membership: 'leave',
        lastActivityTs: 30,
      }),
      summary('!group:example.org', { directUserId: undefined, lastActivityTs: 40 }),
    ],
    () => {
      assert.equal(getDMRoomFor('@bob:example.org')?.roomId, '!new:example.org');
      assert.equal(getDMRoomFor('@carol:example.org'), undefined);
    }
  );
});

test('D15: the DM peer never falls back to the signed-in user', async () => {
  await withRooms(
    [
      summary('!dm:example.org', { isDirect: true, directUserId: '@bob:example.org' }),
      summary('!hero:example.org', {
        heroes: [{ userId: ME }, { userId: '@carol:example.org' }],
      }),
      summary('!group:example.org', {
        heroes: [{ userId: '@carol:example.org' }, { userId: '@dave:example.org' }],
      }),
      summary('!alone:example.org'),
    ],
    () => {
      const peer = (roomId: string) => {
        const room = getNativeRoom(roomId);
        assert.ok(room);
        return guessDmRoomUserId(room, ME);
      };
      assert.equal(peer('!dm:example.org'), '@bob:example.org');
      assert.equal(peer('!hero:example.org'), '@carol:example.org');
      assert.equal(peer('!group:example.org'), undefined);
      assert.equal(peer('!alone:example.org'), undefined);
    }
  );
});

test('D15: the room facade reports encryption from Core, so logout can warn', async () => {
  await withRooms(
    [
      summary('!enc:example.org', { isEncrypted: true, encryptionStatus: 'encrypted' }),
      summary('!plain:example.org'),
    ],
    () => {
      assert.equal(getNativeRoom('!enc:example.org')?.hasEncryptionStateEvent(), true);
      assert.equal(getNativeRoom('!plain:example.org')?.hasEncryptionStateEvent(), false);
    }
  );
});

// A list that keeps room links between snapshots relies on this: while the
// signature is unchanged, no room's link id has changed.
test('the link-id signature changes exactly when some room link id can', async () => {
  const read = async (rooms: Record<string, unknown>[]) => {
    let result = { signature: '', links: {} as Record<string, string> };
    await withRooms(rooms, () => {
      result = {
        signature: roomLinkIdSignature(),
        links: Object.fromEntries(
          rooms.map((room) => [room.roomId, getCanonicalAliasOrRoomId(String(room.roomId))])
        ),
      };
    });
    return result;
  };
  const a = summary('!a:example.org', { canonicalAlias: '#a:example.org' });
  const b = summary('!b:example.org');
  const c = summary('!c:example.org', { canonicalAlias: '#c:example.org' });
  const base = await read([a, b, c]);
  assert.equal(base.links['!a:example.org'], '#a:example.org');
  assert.equal(base.links['!b:example.org'], '!b:example.org');

  // Activity, unread and order change no link id, and not the signature.
  const busy = await read([
    c,
    { ...b, unreadCount: 4, lastMessagePreview: 'hello', lastActivityTs: 9 },
    { ...a, name: 'Renamed' },
  ]);
  assert.deepEqual(busy.links, base.links);
  assert.equal(busy.signature, base.signature);

  // A new, changed or dropped alias, and a room joining or leaving, change it.
  const changes = [
    [a, { ...b, canonicalAlias: '#b:example.org' }, c],
    [{ ...a, canonicalAlias: '#other:example.org' }, b, c],
    [{ ...a, canonicalAlias: undefined }, b, c],
    [a, b],
    [a, b, c, summary('!d:example.org')],
  ];
  for (const rooms of changes) {
    // eslint-disable-next-line no-await-in-loop
    assert.notEqual((await read(rooms)).signature, base.signature);
  }

  // Two rooms claiming one alias: the first listed holds it, so order matters
  // there, and the signature follows the link ids.
  const twin = summary('!twin:example.org', { canonicalAlias: '#a:example.org' });
  const first = await read([a, twin]);
  const second = await read([twin, a]);
  assert.equal(first.links['!a:example.org'], '#a:example.org');
  assert.equal(first.links['!twin:example.org'], '!twin:example.org');
  assert.equal(second.links['!a:example.org'], '!a:example.org');
  assert.notEqual(first.signature, second.signature);
});
