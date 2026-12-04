import assert from 'node:assert/strict';
import test from 'node:test';
import { Presence } from '../nativePresence';
import {
  createOwnPresenceStore,
  formatUserStatus,
  type OwnPresenceDependencies,
} from '../ownPresence';

const USER = '@alice:example.org';

const memoryStorage = () => {
  const items = new Map<string, string>();
  return {
    items,
    getItem: (key: string) => items.get(key) ?? null,
    setItem: (key: string, value: string) => {
      items.set(key, value);
    },
    removeItem: (key: string) => {
      items.delete(key);
    },
  };
};

/** Core as the store sees it: snapshots answer with the last write or server read. */
const fakeServer = (initial: Presence | undefined = Presence.Online) => {
  const calls: string[] = [];
  const storage = memoryStorage();
  const server = {
    cached: initial as Presence | undefined,
    status: undefined as { emoji: string; text: string } | undefined,
    failPresenceRead: false,
    failPresenceWrite: false,
  };
  const deps: OwnPresenceDependencies = {
    snapshotPresence: async () => {
      calls.push('snapshotPresence');
      if (server.failPresenceRead) throw new Error('unavailable');
      return server.cached ? { presence: server.cached } : undefined;
    },
    setPresence: async (state) => {
      calls.push(`setPresence:${state}`);
      if (server.failPresenceWrite) throw new Error('unavailable');
      server.cached = state;
    },
    snapshotStatus: async () => {
      calls.push('snapshotStatus');
      return server.status ? { userStatus: server.status } : {};
    },
    setStatus: async (emoji, text) => {
      calls.push(`setStatus:${emoji}:${text}`);
      server.status = { emoji, text };
    },
    clearStatus: async () => {
      calls.push('clearStatus');
      server.status = undefined;
    },
    storage,
  };
  return { server, calls, storage, store: createOwnPresenceStore(deps) };
};

test('the first read fills presence and status, once per user', async () => {
  const { store, server, calls } = fakeServer(Presence.Unavailable);
  server.status = { emoji: '☕', text: 'Coffee' };
  await Promise.all([store.load(USER), store.load(USER)]);
  assert.deepEqual(store.getState(), {
    userId: USER,
    loaded: true,
    presenceUnavailable: false,
    presence: Presence.Unavailable,
    status: { emoji: '☕', text: 'Coffee' },
  });
  assert.deepEqual(calls, ['snapshotPresence', 'snapshotStatus']);
});

test('a write shows at once, and a refresh picks up another device', async () => {
  const { store, server } = fakeServer(Presence.Online);
  await store.load(USER);
  await store.setPresence(USER, Presence.Offline);
  assert.equal(store.getState().presence, Presence.Offline);
  await store.refresh(USER);
  assert.equal(store.getState().presence, Presence.Offline);
  // Changed on the phone meanwhile; the menu reads again when it opens.
  server.cached = Presence.Unavailable;
  server.status = { emoji: '🚆', text: 'Commuting' };
  await store.refresh(USER);
  assert.equal(store.getState().presence, Presence.Unavailable);
  assert.deepEqual(store.getState().status, { emoji: '🚆', text: 'Commuting' });
});

test('a refresh that knows nothing keeps what is known', async () => {
  const { store, server } = fakeServer(Presence.Online);
  await store.load(USER);
  server.cached = undefined;
  await store.refresh(USER);
  assert.equal(store.getState().presence, Presence.Online);
  assert.equal(store.getState().presenceUnavailable, false);
});

test('Away and Appear offline are remembered and put back on the next start', async () => {
  const first = fakeServer(Presence.Online);
  await first.store.load(USER);
  await first.store.setPresence(USER, Presence.Offline);
  assert.equal(first.storage.items.get(`synara.ownPresence.${USER}`), 'offline');

  // A new session: the SDK starts Online and the server still says so.
  const next = fakeServer(Presence.Online);
  next.storage.items.set(`synara.ownPresence.${USER}`, 'offline');
  await next.store.load(USER);
  assert.deepEqual(next.calls, ['setPresence:offline', 'snapshotPresence', 'snapshotStatus']);
  assert.equal(next.store.getState().presence, Presence.Offline);

  // Back to Online: nothing left to restore.
  await next.store.setPresence(USER, Presence.Online);
  assert.equal(next.storage.items.has(`synara.ownPresence.${USER}`), false);
});

test('a choice that cannot be restored falls back to what the server says', async () => {
  const { store, server, storage } = fakeServer(Presence.Online);
  storage.items.set(`synara.ownPresence.${USER}`, 'unavailable');
  server.failPresenceWrite = true;
  await store.load(USER);
  assert.equal(store.getState().presence, Presence.Online);
  // A junk value is ignored.
  const other = fakeServer(Presence.Online);
  other.storage.items.set(`synara.ownPresence.${USER}`, 'busy');
  await other.store.load(USER);
  assert.deepEqual(other.calls, ['snapshotPresence', 'snapshotStatus']);
});

test('a failed write changes nothing and is not remembered', async () => {
  const { store, server, storage } = fakeServer(Presence.Online);
  await store.load(USER);
  server.failPresenceWrite = true;
  await assert.rejects(store.setPresence(USER, Presence.Unavailable));
  assert.equal(store.getState().presence, Presence.Online);
  assert.equal(storage.items.size, 0);
});

test('with no native session, presence is unavailable and status still loads', async () => {
  const { store, server } = fakeServer();
  server.failPresenceRead = true;
  server.status = { emoji: '', text: 'Heads down' };
  await store.load(USER);
  assert.equal(store.getState().presenceUnavailable, true);
  assert.equal(store.getState().presence, undefined);
  assert.deepEqual(store.getState().status, { emoji: '', text: 'Heads down' });
});

test('status writes update the shared state and notify subscribers', async () => {
  const { store } = fakeServer();
  await store.load(USER);
  let notified = 0;
  const unsubscribe = store.subscribe(() => {
    notified += 1;
  });
  await store.setStatus(USER, '🌴', 'On holiday');
  assert.deepEqual(store.getState().status, { emoji: '🌴', text: 'On holiday' });
  await store.clearStatus(USER);
  assert.equal(store.getState().status, undefined);
  assert.equal(notified, 2);
  unsubscribe();
  await store.setStatus(USER, '', 'Back');
  assert.equal(notified, 2);
});

test('another account starts clean', async () => {
  const { store } = fakeServer(Presence.Unavailable);
  await store.load(USER);
  await store.setStatus(USER, '☕', 'Coffee');
  const loading = store.load('@bob:example.org');
  assert.equal(store.getState().presence, undefined);
  assert.equal(store.getState().loaded, false);
  await loading;
  assert.equal(store.getState().userId, '@bob:example.org');
});

test('a status reads as its emoji and text', () => {
  assert.equal(formatUserStatus({ emoji: '☕', text: 'Coffee' }), '☕ Coffee');
  assert.equal(formatUserStatus({ emoji: '', text: 'Coffee' }), 'Coffee');
  assert.equal(formatUserStatus({ emoji: '☕', text: '' }), '☕');
  assert.equal(formatUserStatus({ emoji: '', text: '' }), undefined);
  assert.equal(formatUserStatus(undefined), undefined);
});
