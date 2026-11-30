import type { NativePermalinkTarget } from './nativeTimelineLinks';

/** Display names of a room's members, by Matrix ID. */
export type NativeMentionNames = ReadonlyMap<string, string>;

const MAX_REMEMBERED_ROOMS = 32;
/** How long a room's names are used before the member list is read again. */
const NAMES_FRESH_MS = 5 * 60 * 1000;

type RoomNames = {
  names?: NativeMentionNames;
  loadedAt?: number;
  loading?: Promise<void>;
};

const rooms = new Map<string, RoomNames>();
const listeners = new Set<() => void>();

const entryFor = (roomId: string): RoomNames => {
  let entry = rooms.get(roomId);
  if (entry) {
    // Most recently used last.
    rooms.delete(roomId);
  } else {
    entry = {};
  }
  rooms.set(roomId, entry);
  if (rooms.size > MAX_REMEMBERED_ROOMS) {
    const oldest = rooms.keys().next().value;
    if (oldest !== undefined) rooms.delete(oldest);
  }
  return entry;
};

/** Called when any room's names change. Returns the unsubscribe. */
export const subscribeMentionNames = (listener: () => void): (() => void) => {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
};

/** The display names known for a room's members, if its list was read. */
export const knownMentionNames = (roomId: string): NativeMentionNames | undefined =>
  rooms.get(roomId)?.names;

/**
 * Records a room's member names, for every surface that shows its messages
 * (timeline, pins, inbox, search). An empty list never replaces known names:
 * it is what a member list looks like while it loads.
 */
export const offerMentionNames = (roomId: string, names: NativeMentionNames | undefined): void => {
  if (!names || names.size === 0) return;
  const entry = entryFor(roomId);
  if (entry.names === names) return;
  entry.names = names;
  entry.loadedAt = Date.now();
  listeners.forEach((listener) => listener());
};

/**
 * Reads a room's member names with `read` unless they are known and fresh,
 * or a read is under way. A failed read leaves what is known.
 */
export const loadMentionNames = (
  roomId: string,
  read: (roomId: string) => Promise<NativeMentionNames | undefined>,
  now: number = Date.now()
): Promise<void> => {
  const entry = entryFor(roomId);
  if (entry.loading) return entry.loading;
  if (entry.loadedAt !== undefined && now - entry.loadedAt < NAMES_FRESH_MS) {
    return Promise.resolve();
  }
  entry.loading = read(roomId)
    .then(
      (names) => {
        // An empty answer is still an answer: do not ask again right away.
        entry.loadedAt = Date.now();
        offerMentionNames(roomId, names);
      },
      () => undefined
    )
    .finally(() => {
      entry.loading = undefined;
    });
  return entry.loading;
};

/** Forgets every room (tests). */
export const resetMentionNames = (): void => {
  rooms.clear();
};

/**
 * Whether a link's visible text is the link's own matrix.to address
 * (`written` is that text parsed as a permalink). Such a link is not a
 * disguised label, and stays as the address.
 */
export const isOwnAddressText = (
  target: NativePermalinkTarget,
  written: NativePermalinkTarget | undefined
): boolean => {
  if (!written) return false;
  if (target.kind === 'user') return written.kind === 'user' && written.userId === target.userId;
  return (
    written.kind === 'room' &&
    written.roomIdOrAlias === target.roomIdOrAlias &&
    written.eventId === target.eventId
  );
};

const localpartOf = (userId: string): string => userId.slice(1).split(':', 1)[0];

/**
 * The label of a user mention pill. It names the user the link targets:
 * their display name in the room, or their Matrix ID. The sender's link text
 * only decides whether the name carries an `@`, so a link to `@mallory:evil`
 * written as "@admin:yourserver" cannot read as someone else.
 */
export const nativeMentionLabel = (
  userId: string,
  senderText: string,
  names: NativeMentionNames | undefined
): string => {
  const written = senderText.trim();
  const at = written.startsWith('@') ? '@' : '';
  const name = names?.get(userId)?.trim();
  if (name) return name.startsWith('@') ? name : `${at}${name}`;
  // No name known: the short form only when the sender wrote exactly that.
  const localpart = localpartOf(userId);
  if (localpart && written.replace(/^@/, '').toLowerCase() === localpart.toLowerCase()) {
    return `${at}${localpart}`;
  }
  return userId;
};

const MATRIX_ROOM_IDENTIFIER = /[#!][^\s:/#!]+:[^\s/?#]+/u;

/**
 * The room or alias a room pill should show in place of the sender's text,
 * when that text names a different room than the link opens.
 */
export const nativeRoomPillOverride = (
  target: Extract<NativePermalinkTarget, { kind: 'room' }>,
  senderText: string
): string | undefined => {
  const written = MATRIX_ROOM_IDENTIFIER.exec(senderText)?.[0];
  if (!written || written.toLowerCase() === target.roomIdOrAlias.toLowerCase()) return undefined;
  return target.roomIdOrAlias;
};
