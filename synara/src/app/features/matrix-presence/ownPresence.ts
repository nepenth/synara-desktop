/**
 * The signed-in user's own presence and status, shared by the account menu,
 * the avatar's dot and Settings › Account so they never disagree.
 *
 * A successful write updates the shared state at once. Snapshots fill in the
 * first value and pick up a change made on another device; one that knows
 * nothing (presence turned off on the homeserver) never clears what is known.
 */

import { useEffect, useSyncExternalStore } from 'react';
import { Presence, setOwnPresenceNative, snapshotOwnPresenceNative } from './nativePresence';
import {
  clearOwnUserStatusNative,
  setOwnUserStatusNative,
  snapshotUserStatusNative,
  type NativeUserStatus,
} from './nativeUserStatus';

export type OwnPresenceState = {
  userId?: string;
  /** The first read for this user has finished. */
  loaded: boolean;
  /** `undefined` while unknown (not read yet, or the homeserver has presence off). */
  presence?: Presence;
  /** The presence read failed: there is no native session to ask. */
  presenceUnavailable: boolean;
  status?: NativeUserStatus;
};

export type OwnPresenceDependencies = {
  snapshotPresence: (userId: string) => Promise<{ presence: Presence } | undefined>;
  setPresence: (state: Presence) => Promise<void>;
  snapshotStatus: (userId: string) => Promise<{ userStatus?: NativeUserStatus } | null>;
  setStatus: (emoji: string, text: string) => Promise<void>;
  clearStatus: () => Promise<void>;
  storage: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> | undefined;
};

const PREFERENCE_KEY_PREFIX = 'synara.ownPresence.';

const isPresence = (value: unknown): value is Presence =>
  value === Presence.Online || value === Presence.Unavailable || value === Presence.Offline;

const safeStorage = (): OwnPresenceDependencies['storage'] => {
  try {
    return typeof localStorage === 'undefined' ? undefined : localStorage;
  } catch {
    return undefined;
  }
};

const defaultDependencies = (): OwnPresenceDependencies => ({
  snapshotPresence: (userId) => snapshotOwnPresenceNative(userId),
  setPresence: (state) => setOwnPresenceNative(state),
  snapshotStatus: (userId) => snapshotUserStatusNative(userId),
  setStatus: (emoji, text) => setOwnUserStatusNative(emoji, text),
  clearStatus: () => clearOwnUserStatusNative(),
  storage: safeStorage(),
});

const INITIAL: OwnPresenceState = { loaded: false, presenceUnavailable: false };

/** One store per signed-in shell; `createOwnPresenceStore` exists for tests. */
export function createOwnPresenceStore(overrides: Partial<OwnPresenceDependencies> = {}) {
  const deps = (): OwnPresenceDependencies => ({ ...defaultDependencies(), ...overrides });
  let state: OwnPresenceState = INITIAL;
  let loading: Promise<void> | undefined;
  const listeners = new Set<() => void>();

  const update = (next: Partial<OwnPresenceState>) => {
    state = { ...state, ...next };
    listeners.forEach((listener) => listener());
  };

  const readPreference = (userId: string): Presence | undefined => {
    try {
      const saved = deps().storage?.getItem(PREFERENCE_KEY_PREFIX + userId);
      return isPresence(saved) ? saved : undefined;
    } catch {
      return undefined;
    }
  };

  const writePreference = (userId: string, presence: Presence) => {
    try {
      // Online is the SDK's default on every start: nothing to remember.
      if (presence === Presence.Online) {
        deps().storage?.removeItem(PREFERENCE_KEY_PREFIX + userId);
      } else {
        deps().storage?.setItem(PREFERENCE_KEY_PREFIX + userId, presence);
      }
    } catch {
      /* A full or blocked store only loses the choice on the next start. */
    }
  };

  const read = async (userId: string, restorePreference: boolean) => {
    if (state.userId !== userId) {
      state = { ...INITIAL, userId };
      listeners.forEach((listener) => listener());
    }
    const { snapshotPresence, snapshotStatus, setPresence } = deps();

    // A new session starts Online; put back Away or Offline if that was chosen.
    let restored: Presence | undefined;
    const preference = restorePreference ? readPreference(userId) : undefined;
    if (preference) {
      try {
        await setPresence(preference);
        restored = preference;
      } catch {
        /* Not ready or presence is off: show what the server says instead. */
      }
    }

    const [presence, status] = await Promise.allSettled([
      snapshotPresence(userId),
      snapshotStatus(userId),
    ]);
    if (state.userId !== userId) return;
    update({
      loaded: true,
      presenceUnavailable: presence.status === 'rejected',
      // A write made meanwhile, or the restored choice, wins over the snapshot.
      presence:
        restored ??
        state.presence ??
        (presence.status === 'fulfilled' ? presence.value?.presence : undefined),
      status: status.status === 'fulfilled' ? status.value?.userStatus : state.status,
    });
  };

  return {
    getState: (): OwnPresenceState => state,
    subscribe: (listener: () => void): (() => void) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    /** The first read for `userId`; later calls for the same user share it. */
    load(userId: string): Promise<void> {
      if (state.userId === userId && loading) return loading;
      loading = read(userId, true);
      return loading;
    },
    /** Read again, for a surface that is about to show the values. */
    async refresh(userId: string): Promise<void> {
      const { snapshotPresence, snapshotStatus } = deps();
      const [presence, status] = await Promise.allSettled([
        snapshotPresence(userId),
        snapshotStatus(userId),
      ]);
      if (state.userId !== userId) return;
      update({
        loaded: true,
        presenceUnavailable: presence.status === 'rejected',
        // An unknown snapshot must not clear what is already known.
        presence:
          (presence.status === 'fulfilled' ? presence.value?.presence : undefined) ??
          state.presence,
        status: status.status === 'fulfilled' ? status.value?.userStatus : state.status,
      });
    },
    async setPresence(userId: string, presence: Presence): Promise<void> {
      await deps().setPresence(presence);
      writePreference(userId, presence);
      if (state.userId === userId) update({ presence, presenceUnavailable: false });
    },
    async setStatus(userId: string, emoji: string, text: string): Promise<void> {
      await deps().setStatus(emoji, text);
      if (state.userId !== userId) return;
      update({ status: emoji.length > 0 || text.length > 0 ? { emoji, text } : undefined });
    },
    async clearStatus(userId: string): Promise<void> {
      await deps().clearStatus();
      if (state.userId === userId) update({ status: undefined });
    },
    reset() {
      state = INITIAL;
      loading = undefined;
      listeners.forEach((listener) => listener());
    },
  };
}

export type OwnPresenceStore = ReturnType<typeof createOwnPresenceStore>;

export const ownPresenceStore = createOwnPresenceStore();

/** The signed-in user's presence and status; reads them once per session. */
export function useOwnPresence(userId: string | undefined): OwnPresenceState {
  const state = useSyncExternalStore(ownPresenceStore.subscribe, ownPresenceStore.getState);
  useEffect(() => {
    if (userId) ownPresenceStore.load(userId).catch(() => undefined);
  }, [userId]);
  return state.userId === userId ? state : INITIAL;
}

/** What the avatar dot and menus call each state. */
export const OWN_PRESENCE_OPTIONS: { state: Presence; label: string; hint: string }[] = [
  { state: Presence.Online, label: 'Online', hint: 'Others see you as online' },
  { state: Presence.Unavailable, label: 'Away', hint: 'Others see you as away' },
  {
    state: Presence.Offline,
    label: 'Appear offline',
    hint: 'You still get messages and notifications',
  },
];

/** "😀 Out for lunch", or `undefined` when there is no status. */
export const formatUserStatus = (status: NativeUserStatus | undefined): string | undefined => {
  if (!status) return undefined;
  const text = [status.emoji, status.text].filter((part) => part.length > 0).join(' ');
  return text.length > 0 ? text : undefined;
};
