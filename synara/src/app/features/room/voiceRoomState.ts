import { atom } from 'jotai';

/**
 * Optional per-room preferred agent MXID for group rooms with >1 configured
 * agent. Used to auto-attach `m.mentions` on outbound voice notes and Live Voice.
 */
export const selectedVoiceAgentByRoomAtom = atom<Record<string, string>>({});

/** Currently playing timeline audio handle id (single active audio player). */
export const activeAudioPlayerHandleAtom = atom<string | undefined>(undefined);
