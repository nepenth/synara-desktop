import type { NativePermalinkTarget } from './nativeTimelineLinks';

/** Display names of a room's members, by Matrix ID. */
export type NativeMentionNames = ReadonlyMap<string, string>;

const MAX_REMEMBERED_ROOMS = 32;
const rememberedNames = new Map<string, NativeMentionNames>();

/**
 * The names to label mentions with: `names` once the member list has loaded,
 * and until then the names this room had last time, so pills do not change
 * from IDs to names on every visit.
 */
export const mentionNamesForRoom = (
  roomId: string,
  names: NativeMentionNames | undefined
): NativeMentionNames | undefined => {
  if (!names || names.size === 0) return rememberedNames.get(roomId);
  rememberedNames.delete(roomId);
  rememberedNames.set(roomId, names);
  if (rememberedNames.size > MAX_REMEMBERED_ROOMS) {
    const oldest = rememberedNames.keys().next().value;
    if (oldest !== undefined) rememberedNames.delete(oldest);
  }
  return names;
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

const MATRIX_ROOM_IDENTIFIER = /[#!][^\s:]+:[^\s/?#]+/u;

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
