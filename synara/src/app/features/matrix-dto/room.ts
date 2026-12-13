/**
 * Room summary DTO — list/nav projection.
 */

import type { RoomId, UserId } from './ids';
import {
  hasForbiddenWireFields,
  isObject,
  optNumber,
  optString,
  optBoolean,
  reqBoolean,
  reqNumber,
  reqString,
} from './parseUtil';
import type { Membership } from './generated';
export type { Membership } from './generated';

export const MEMBERSHIPS = ['invite', 'join', 'knock', 'leave', 'ban'] as const;
const MEMBERSHIP_SET = new Set<string>(MEMBERSHIPS);

export function isMembership(value: unknown): value is Membership {
  return typeof value === 'string' && MEMBERSHIP_SET.has(value);
}

export const NOTIFICATION_MODES = ['all', 'mentions', 'mute', 'default'] as const;
export type NotificationMode = (typeof NOTIFICATION_MODES)[number];
const NOTIFICATION_MODE_SET = new Set<string>(NOTIFICATION_MODES);

export function isNotificationMode(value: unknown): value is NotificationMode {
  return typeof value === 'string' && NOTIFICATION_MODE_SET.has(value);
}

export const ROOM_ENCRYPTION_STATUSES = ['encrypted', 'not_encrypted', 'unknown'] as const;
export type RoomEncryptionStatus = (typeof ROOM_ENCRYPTION_STATUSES)[number];
const ROOM_ENCRYPTION_STATUS_SET = new Set<string>(ROOM_ENCRYPTION_STATUSES);

export function isRoomEncryptionStatus(value: unknown): value is RoomEncryptionStatus {
  return typeof value === 'string' && ROOM_ENCRYPTION_STATUS_SET.has(value);
}

export type RoomHero = {
  userId: UserId;
  displayName?: string;
  inCall?: boolean;
  statusEmoji?: string;
};

export type RoomSummary = {
  roomId: RoomId;
  name?: string;
  canonicalAlias?: string;
  avatarUrl?: string;
  membership: Membership;
  isDirect: boolean;
  directUserId?: string;
  isSpace: boolean;
  isCall: boolean;
  /** Live MatrixRTC membership. Distinct from `isCall` (voice-room type). */
  hasActiveCall: boolean;
  /** Unique live-call participants, capped. Zero when `hasActiveCall` is false. */
  activeCallParticipantCount: number;
  isFavorite: boolean;
  isLowPriority: boolean;
  isEncrypted: boolean;
  /** Authoritative Core projection. Security decisions must not use `isEncrypted`. */
  encryptionStatus: RoomEncryptionStatus;
  /** Optional MSC4362 chrome. Must stay false unless `encryptionStatus` is encrypted. */
  stateEncrypted?: boolean;
  joinRule?: string;
  unreadCount: number;
  highlightCount: number;
  markedUnread: boolean;
  notificationMode?: NotificationMode;
  lastActivityTs?: number;
  lastMessagePreview?: string;
  /** Raw last-event approval signal. Do not classify from lastMessagePreview. */
  lastMessageIsAgentApproval: boolean;
  heroes?: RoomHero[];
  tombstoneSuccessorRoomId?: string;
  /**
   * The user's room folder (`in.synara.room_folders`) holding this room, when
   * filed. Core sets it only for joined rooms that are neither DMs nor
   * spaces; favorites keep theirs.
   */
  folderId?: string;
};

function parseHero(value: unknown): RoomHero | null {
  if (!isObject(value)) return null;
  const userId = reqString(value, 'userId');
  const displayName = optString(value, 'displayName');
  const inCall = optBoolean(value, 'inCall');
  const statusEmoji = optString(value, 'statusEmoji');
  if (userId === null || displayName === null || inCall === null || statusEmoji === null) {
    return null;
  }
  return {
    userId,
    displayName,
    ...(inCall === undefined ? {} : { inCall }),
    ...(statusEmoji === undefined ? {} : { statusEmoji }),
  };
}

export function parseRoomSummary(value: unknown): RoomSummary | null {
  if (!isObject(value) || hasForbiddenWireFields(value)) return null;
  const roomId = reqString(value, 'roomId');
  const name = optString(value, 'name');
  const canonicalAlias = optString(value, 'canonicalAlias');
  const avatarUrl = optString(value, 'avatarUrl');
  const isDirect = reqBoolean(value, 'isDirect');
  const directUserId = optString(value, 'directUserId');
  const isSpace = optBoolean(value, 'isSpace');
  const isCall = optBoolean(value, 'isCall') ?? false;
  const hasActiveCall = optBoolean(value, 'hasActiveCall') ?? false;
  const activeCallParticipantCountRaw = optNumber(value, 'activeCallParticipantCount');
  const isFavorite = optBoolean(value, 'isFavorite') ?? false;
  const isLowPriority = optBoolean(value, 'isLowPriority') ?? false;
  const isEncrypted = reqBoolean(value, 'isEncrypted');
  const encryptionStatus = value.encryptionStatus;
  const stateEncryptedFlag = optBoolean(value, 'stateEncrypted');
  const joinRule = optString(value, 'joinRule');
  const unreadCount = reqNumber(value, 'unreadCount');
  const highlightCount = reqNumber(value, 'highlightCount');
  const markedUnread = reqBoolean(value, 'markedUnread');
  const lastActivityTs = optNumber(value, 'lastActivityTs');
  const lastMessagePreview = optString(value, 'lastMessagePreview');
  const lastMessageIsAgentApproval = optBoolean(value, 'lastMessageIsAgentApproval');
  const tombstoneSuccessorRoomId = optString(value, 'tombstoneSuccessorRoomId');
  const folderId = optString(value, 'folderId');
  if (
    roomId === null ||
    name === null ||
    canonicalAlias === null ||
    avatarUrl === null ||
    isDirect === null ||
    directUserId === null ||
    isSpace === null ||
    activeCallParticipantCountRaw === null ||
    isEncrypted === null ||
    !isRoomEncryptionStatus(encryptionStatus) ||
    joinRule === null ||
    unreadCount === null ||
    highlightCount === null ||
    markedUnread === null ||
    lastActivityTs === null ||
    lastMessagePreview === null ||
    lastMessageIsAgentApproval === null ||
    tombstoneSuccessorRoomId === null ||
    folderId === null ||
    stateEncryptedFlag === null ||
    !isMembership(value.membership)
  ) {
    return null;
  }
  // Keep the legacy display boolean internally consistent, but never infer the
  // authoritative tri-state from it. Unknown deliberately remains fail-closed.
  if (isEncrypted !== (encryptionStatus === 'encrypted')) return null;
  const activeCallParticipantCount = activeCallParticipantCountRaw ?? 0;
  if (!Number.isInteger(activeCallParticipantCount) || activeCallParticipantCount < 0) {
    return null;
  }
  const stateEncrypted = stateEncryptedFlag ?? false;
  if (stateEncrypted && encryptionStatus !== 'encrypted') return null;

  let notificationMode: NotificationMode | undefined;
  if (value.notificationMode !== undefined) {
    if (!isNotificationMode(value.notificationMode)) return null;
    notificationMode = value.notificationMode;
  }

  let heroes: RoomHero[] | undefined;
  if (value.heroes !== undefined) {
    if (!Array.isArray(value.heroes)) return null;
    heroes = [];
    for (const h of value.heroes) {
      const parsed = parseHero(h);
      if (!parsed) return null;
      heroes.push(parsed);
    }
  }

  return {
    roomId,
    name,
    canonicalAlias,
    avatarUrl,
    membership: value.membership,
    isDirect,
    directUserId,
    isSpace: isSpace ?? false,
    isCall: isCall ?? false,
    hasActiveCall: hasActiveCall ?? false,
    activeCallParticipantCount,
    isFavorite: isFavorite ?? false,
    isLowPriority: isLowPriority ?? false,
    isEncrypted,
    encryptionStatus,
    stateEncrypted,
    joinRule,
    unreadCount,
    highlightCount,
    markedUnread,
    notificationMode,
    lastActivityTs,
    lastMessagePreview,
    lastMessageIsAgentApproval: lastMessageIsAgentApproval ?? false,
    heroes,
    tombstoneSuccessorRoomId,
    ...(folderId ? { folderId } : {}),
  };
}
