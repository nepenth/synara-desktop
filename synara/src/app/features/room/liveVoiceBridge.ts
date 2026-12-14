import { listen, type UnlistenFn } from '@tauri-apps/api/event';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';

export const EVENT_LIVE_VOICE_STATE = 'synara://live-voice-state';
export const EVENT_LIVE_VOICE_LEVEL = 'synara://live-voice-level';
export const EVENT_LIVE_VOICE_DELEGATE = 'synara://live-voice-delegate';
export const EVENT_LIVE_VOICE_TRANSCRIPT = 'synara://live-voice-transcript';

export type LiveVoiceMode = 'delegation' | 'qa';

export type DesktopLiveVoiceConfigureInput = {
  endpointUrl: string;
  bearerToken?: string;
  clearToken?: boolean;
  voice?: string;
  mode?: LiveVoiceMode;
  pttMode: boolean;
  allowInsecureLanWs?: boolean;
};

export type DesktopLiveVoiceStatus = {
  configured: boolean;
  hasToken: boolean;
  endpointUrl: string;
  voice: string;
  mode: LiveVoiceMode;
  pttMode: boolean;
  allowInsecureLanWs: boolean;
  state: 'idle' | 'connecting' | 'live' | 'error';
  pttActive: boolean;
  playbackActive: boolean;
  activeRoomId: string | null;
  lastError: string | null;
};

export type LiveVoiceLevelEvent = {
  level: number;
  pttActive: boolean;
  playbackActive: boolean;
};

export type LiveVoiceDelegateEvent = {
  roomId: string;
  kind: 'task' | 'interrupt' | 'cancel';
  text: string;
  callId?: string | null;
};

export type LiveVoiceTranscriptEvent = {
  roomId: string;
  delta: string;
  done: boolean;
};

export async function getLiveVoiceStatus(): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_status'
  );
  return res.available ? (res.value ?? null) : null;
}

export async function configureLiveVoice(
  input: DesktopLiveVoiceConfigureInput
): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_configure',
    { input }
  );
  return res.available ? (res.value ?? null) : null;
}

export async function startLiveVoice(input: {
  roomId: string;
  mode?: LiveVoiceMode;
  voice?: string;
}): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_start',
    { input }
  );
  return res.available ? (res.value ?? null) : null;
}

export async function stopLiveVoice(): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res =
    await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>('desktop_live_voice_stop');
  return res.available ? (res.value ?? null) : null;
}

export async function setLiveVoicePtt(active: boolean): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_set_ptt',
    { active }
  );
  return res.available ? (res.value ?? null) : null;
}

export async function summarizeMessageWithLiveVoice(input: {
  roomId: string;
  text: string;
  senderName?: string;
}): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_summarize_text',
    { input }
  );
  return res.available ? (res.value ?? null) : null;
}

export function formatDelegationMatrixMessage(event: LiveVoiceDelegateEvent): string {
  const trimmed = event.text.trim();
  if (event.kind === 'cancel') {
    return trimmed ? `[Voice cancel] ${trimmed}` : '[Voice cancel] Stop the current task.';
  }
  if (event.kind === 'interrupt') {
    return `[Voice update] ${trimmed}`;
  }
  return trimmed;
}

export async function listenLiveVoiceState(
  handler: (status: DesktopLiveVoiceStatus) => void
): Promise<UnlistenFn> {
  if (!isSynaraDesktop()) return () => {};
  return listen<DesktopLiveVoiceStatus>(EVENT_LIVE_VOICE_STATE, (evt) => handler(evt.payload));
}

export async function listenLiveVoiceLevel(
  handler: (level: LiveVoiceLevelEvent) => void
): Promise<UnlistenFn> {
  if (!isSynaraDesktop()) return () => {};
  return listen<LiveVoiceLevelEvent>(EVENT_LIVE_VOICE_LEVEL, (evt) => handler(evt.payload));
}

export async function listenLiveVoiceDelegate(
  handler: (event: LiveVoiceDelegateEvent) => void
): Promise<UnlistenFn> {
  if (!isSynaraDesktop()) return () => {};
  return listen<LiveVoiceDelegateEvent>(EVENT_LIVE_VOICE_DELEGATE, (evt) => handler(evt.payload));
}

export async function listenLiveVoiceTranscript(
  handler: (event: LiveVoiceTranscriptEvent) => void
): Promise<UnlistenFn> {
  if (!isSynaraDesktop()) return () => {};
  return listen<LiveVoiceTranscriptEvent>(EVENT_LIVE_VOICE_TRANSCRIPT, (evt) =>
    handler(evt.payload)
  );
}
