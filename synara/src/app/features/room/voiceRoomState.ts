import { atom } from 'jotai';

export type HermesVoiceMode = 'off' | 'voice_only' | 'all' | 'status';

export type RoomHandsFreeVoiceState = {
  enabled: boolean;
  /**
   * Server-clock baseline timestamp when hands-free was enabled (anchored to
   * the room's latest observed `origin_server_ts`, or a local grace timestamp
   * for an empty room) so older messages never auto-play and client/server
   * clock skew cannot suppress live replies.
   */
  enabledAtMs: number;
  /** When true, require `originServerTs > enabledAtMs` strictly. */
  strictAfterBaseline?: boolean;
};

/**
 * Per-room client-side hands-free auto-play preference. Default is off; when
 * toggled on, only newly arrived live non-self voice messages auto-play.
 */
export const handsFreeVoiceByRoomAtom = atom<Record<string, RoomHandsFreeVoiceState>>({});

/**
 * Optional per-room preferred agent MXID for group rooms with >1 configured
 * agent. Used to auto-attach `m.mentions` on outbound voice notes.
 */
export const selectedVoiceAgentByRoomAtom = atom<Record<string, string>>({});

/** Currently playing timeline audio handle id (single active audio player). */
export const activeAudioPlayerHandleAtom = atom<string | undefined>(undefined);

/**
 * Sequential auto-play queue per room: ordered list of media `handleId`s
 * waiting to play hands-free. The head item is the active auto-play target.
 */
export const voiceAutoPlayQueueByRoomAtom = atom<Record<string, string[]>>({});

export function hermesVoiceModeCommand(mode: HermesVoiceMode): string {
  switch (mode) {
    case 'off':
      return '/voice off';
    case 'voice_only':
      return '/voice on';
    case 'all':
      return '/voice tts';
    case 'status':
      return '/voice status';
    default: {
      const exhaustive: never = mode;
      return exhaustive;
    }
  }
}

export type AutoPlayVoiceCheckInput = {
  handsFree?: RoomHandsFreeVoiceState;
  isVoice?: boolean;
  eventId?: string;
  senderId?: string;
  currentUserId?: string;
  originServerTs?: number;
  playedEventIds: ReadonlySet<string>;
};

/**
 * Pure guard deciding whether an incoming audio timeline row should enqueue
 * for hands-free auto-play. Never replays history, own messages, non-voice
 * audio attachments, or already-played events.
 */
export function shouldAutoPlayVoiceMessage(input: AutoPlayVoiceCheckInput): boolean {
  if (!input.handsFree?.enabled) return false;
  if (!input.isVoice) return false;
  if (!input.eventId) return false;
  if (input.playedEventIds.has(input.eventId)) return false;
  if (input.currentUserId && input.senderId === input.currentUserId) return false;
  if (
    input.originServerTs === undefined ||
    !Number.isFinite(input.originServerTs) ||
    (input.handsFree.strictAfterBaseline
      ? input.originServerTs <= input.handsFree.enabledAtMs
      : input.originServerTs < input.handsFree.enabledAtMs)
  ) {
    return false;
  }
  return true;
}

/**
 * Module-scoped set of event IDs already auto-played during this desktop
 * session so scrolling / remounting rows never replays a voice message.
 */
export const sessionAutoPlayedVoiceEventIds = new Set<string>();
