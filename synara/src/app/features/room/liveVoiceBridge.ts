import {
  invokeDesktopWithAvailability,
  isSynaraDesktop,
  listen,
  type DesktopUnlisten,
} from '../../utils/desktop';
import {
  getCachedAccountData,
  loadNativeAccountData,
  setNativeAccountData,
  type AccountDataObject,
} from '../../native/nativeAccountData';

export const EVENT_LIVE_VOICE_STATE = 'synara://live-voice-state';
export const EVENT_LIVE_VOICE_LEVEL = 'synara://live-voice-level';
export const EVENT_LIVE_VOICE_DELEGATE = 'synara://live-voice-delegate';
export const EVENT_LIVE_VOICE_TRANSCRIPT = 'synara://live-voice-transcript';
export const EVENT_LIVE_VOICE_SETTINGS_UPDATED = 'matrix-live-voice-settings-updated';

/** Matrix global account-data type for non-secret Live Voice settings sync. */
export const LIVE_VOICE_ACCOUNT_DATA_TYPE = 'in.synara.live_voice';
export const LIVE_VOICE_SYNCED_SETTINGS_VERSION = 2;

export type LiveVoiceProtocol = 'openai_realtime' | 'gemini_live';
export const DEFAULT_LIVE_VOICE_PROTOCOL: LiveVoiceProtocol = 'openai_realtime';

export const GEMINI_LIVE_DEFAULT_ENDPOINT =
  'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

export type LiveVoiceMode = 'delegation' | 'general' | 'qa';
export type LiveVoiceReplyDetail = 'brief' | 'balanced' | 'detailed';
export const DEFAULT_LIVE_VOICE_REPLY_DETAIL: LiveVoiceReplyDetail = 'balanced';
export const LIVE_VOICE_ROOM_INSTRUCTIONS_MAX_CHARS = 1_500;

export type LiveVoiceOption = {
  id: string;
  label: string;
  description?: string | null;
};

export type LiveVoiceCapabilities = {
  dialect?: 'ga' | 'xai' | 'beta' | null;
  model?: string | null;
  defaultVoice?: string | null;
  voices: LiveVoiceOption[];
  inputSampleRate?: number | null;
  outputSampleRate?: number | null;
};

export type LiveVoiceSyncedSettings = {
  version: number;
  protocol: LiveVoiceProtocol;
  endpointUrl: string;
  model: string;
  /** Empty string means "Server default". */
  voice: string;
  pttMode: boolean;
  autoSpeakAgentReplies: boolean;
  roomReplyDetail: LiveVoiceReplyDetail;
  roomInstructions: string;
};

export type DesktopLiveVoiceConfigureInput = {
  protocol: LiveVoiceProtocol;
  endpointUrl: string;
  model?: string;
  bearerToken?: string;
  clearToken?: boolean;
  voice?: string;
  pttMode: boolean;
  autoSpeakAgentReplies: boolean;
  roomReplyDetail?: LiveVoiceReplyDetail;
  roomInstructions?: string;
};

export type DesktopLiveVoiceProbeInput = {
  protocol?: LiveVoiceProtocol;
  endpointUrl?: string;
  model?: string;
  bearerToken?: string;
};

export type DesktopLiveVoiceProbeResult = {
  ok: boolean;
  protocol: LiveVoiceProtocol;
  capabilities: LiveVoiceCapabilities;
  message: string;
};

export type LiveVoiceTokenSyncState = 'none' | 'local_only' | 'synced';

export type DesktopLiveVoiceStatus = {
  configured: boolean;
  hasToken: boolean;
  tokenSyncState: LiveVoiceTokenSyncState;
  protocol: LiveVoiceProtocol;
  endpointUrl: string;
  model: string;
  voice: string;
  mode: LiveVoiceMode;
  pttMode: boolean;
  pttModeLocked?: boolean;
  autoSpeakAgentReplies: boolean;
  roomReplyDetail: LiveVoiceReplyDetail;
  roomInstructions: string;
  state: 'idle' | 'connecting' | 'live' | 'error';
  pttActive: boolean;
  muted: boolean;
  playbackActive: boolean;
  activeRoomId: string | null;
  activeMode: LiveVoiceMode | null;
  lastError: string | null;
  lastErrorMode?: LiveVoiceMode | null;
  lastErrorRoomId?: string | null;
  discoveredCapabilities?: LiveVoiceCapabilities | null;
};

/** Trims a rolling caption to at most `maxChars` without slicing mid-word. */
export function trimCaptionAtWordBoundary(raw: string, maxChars: number): string {
  if (raw.length <= maxChars) return raw;
  const tail = raw.slice(-maxChars);
  const firstSpace = tail.search(/\s/);
  if (firstSpace > 0 && firstSpace < Math.min(36, Math.floor(maxChars * 0.25))) {
    return `…${tail.slice(firstSpace + 1).trimStart()}`;
  }
  return `…${tail.trimStart()}`;
}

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
  reason?: string | null;
  finalText?: string | null;
};

export function normalizeLiveVoiceProtocol(raw: unknown): LiveVoiceProtocol {
  if (typeof raw === 'string') {
    const lower = raw.trim().toLowerCase().replace(/-/g, '_');
    if (lower === 'gemini_live' || lower === 'gemini' || lower === 'google_live') {
      return 'gemini_live';
    }
  }
  return 'openai_realtime';
}

export function normalizeVoiceId(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > 64) return '';
  return /^[A-Za-z0-9._:-]+$/.test(trimmed) ? trimmed : '';
}

export function normalizeVoiceModel(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > 128) return '';
  if (/^(?:sk-|pk-|AIza|gh[pousr]_|syt_|syd_|syn_|AKIA|eyJ)/i.test(trimmed)) return '';
  return /^[A-Za-z0-9._:/-]+$/.test(trimmed) ? trimmed : '';
}

export function normalizeRoomReplyDetail(raw: unknown): LiveVoiceReplyDetail {
  if (typeof raw === 'string') {
    const lower = raw.trim().toLowerCase().replace(/-/g, '_');
    if (lower === 'brief' || lower === 'short' || lower === 'concise') return 'brief';
    if (lower === 'detailed' || lower === 'full' || lower === 'thorough') return 'detailed';
  }
  return DEFAULT_LIVE_VOICE_REPLY_DETAIL;
}

export function normalizeRoomInstructions(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  let out = '';
  let consecutiveNewlines = 0;
  for (const ch of raw) {
    if (ch === '\r') continue;
    if (ch === '\n') {
      consecutiveNewlines += 1;
      if (consecutiveNewlines <= 2) out += '\n';
      continue;
    }
    const code = ch.codePointAt(0) ?? 0;
    if (
      code <= 0x1f ||
      (code >= 0x7f && code <= 0x9f) ||
      code === 0x00ad ||
      code === 0x061c ||
      code === 0x180e ||
      (code >= 0x200b && code <= 0x200f) ||
      (code >= 0x202a && code <= 0x202e) ||
      (code >= 0x2060 && code <= 0x2069) ||
      code === 0xfeff
    ) {
      continue;
    }
    consecutiveNewlines = 0;
    out += ch;
  }
  const trimmed = out.trim();
  return Array.from(trimmed).slice(0, LIVE_VOICE_ROOM_INSTRUCTIONS_MAX_CHARS).join('');
}

export function isValidLiveVoiceEndpointUrl(raw: string): boolean {
  const trimmed = raw.trim();
  if (!trimmed) return true;
  try {
    const parsed = new URL(trimmed);
    if (parsed.username || parsed.password) return false;
    const forbidden = new Set([
      'token',
      'access_token',
      'refresh_token',
      'id_token',
      'auth',
      'authorization',
      'bearer',
      'api_key',
      'apikey',
      'key',
      'password',
      'secret',
    ]);
    for (const [k] of parsed.searchParams.entries()) {
      if (forbidden.has(k.trim().toLowerCase().replace(/-/g, '_'))) return false;
    }
    if (parsed.protocol === 'wss:') return Boolean(parsed.hostname);
    if (parsed.protocol === 'ws:') {
      const host = parsed.hostname.replace(/\.$/, '').toLowerCase();
      return host === 'localhost' || host === '127.0.0.1' || host === '::1' || host === '[::1]';
    }
    return false;
  } catch {
    return false;
  }
}

export function parseSyncedLiveVoiceSettings(
  raw: AccountDataObject | null | undefined
): LiveVoiceSyncedSettings {
  const protocol = normalizeLiveVoiceProtocol(raw?.protocol);
  const endpointRaw =
    typeof raw?.endpoint_url === 'string'
      ? raw.endpoint_url.trim()
      : typeof raw?.endpointUrl === 'string'
        ? raw.endpointUrl.trim()
        : '';
  const endpointUrl = isValidLiveVoiceEndpointUrl(endpointRaw) ? endpointRaw : '';
  const model = normalizeVoiceModel(raw?.model);
  const voice = normalizeVoiceId(raw?.voice);
  const pttMode =
    typeof raw?.ptt_mode === 'boolean'
      ? raw.ptt_mode
      : typeof raw?.pttMode === 'boolean'
        ? raw.pttMode
        : true;
  const autoSpeakAgentReplies =
    typeof raw?.auto_speak_agent_replies === 'boolean'
      ? raw.auto_speak_agent_replies
      : typeof raw?.autoSpeakAgentReplies === 'boolean'
        ? raw.autoSpeakAgentReplies
        : false;
  const roomReplyDetail = normalizeRoomReplyDetail(raw?.room_reply_detail ?? raw?.roomReplyDetail);
  const roomInstructions = normalizeRoomInstructions(
    raw?.room_instructions ?? raw?.roomInstructions
  );
  return {
    version: LIVE_VOICE_SYNCED_SETTINGS_VERSION,
    protocol,
    endpointUrl,
    model,
    voice,
    pttMode,
    autoSpeakAgentReplies,
    roomReplyDetail,
    roomInstructions,
  };
}

export function serializeSyncedLiveVoiceSettings(
  settings: Omit<LiveVoiceSyncedSettings, 'version'>
): AccountDataObject {
  const endpointUrl = settings.endpointUrl.trim();
  return {
    version: LIVE_VOICE_SYNCED_SETTINGS_VERSION,
    protocol: normalizeLiveVoiceProtocol(settings.protocol),
    endpoint_url: isValidLiveVoiceEndpointUrl(endpointUrl) ? endpointUrl : '',
    model: normalizeVoiceModel(settings.model),
    voice: normalizeVoiceId(settings.voice),
    ptt_mode: Boolean(settings.pttMode),
    auto_speak_agent_replies: Boolean(settings.autoSpeakAgentReplies),
    room_reply_detail: normalizeRoomReplyDetail(settings.roomReplyDetail),
    room_instructions: normalizeRoomInstructions(settings.roomInstructions),
  };
}

export async function loadSyncedLiveVoiceSettings(): Promise<LiveVoiceSyncedSettings> {
  const content = await loadNativeAccountData(LIVE_VOICE_ACCOUNT_DATA_TYPE);
  return parseSyncedLiveVoiceSettings(content);
}

export function getCachedSyncedLiveVoiceSettings(): LiveVoiceSyncedSettings {
  return parseSyncedLiveVoiceSettings(getCachedAccountData(LIVE_VOICE_ACCOUNT_DATA_TYPE));
}

export async function saveSyncedLiveVoiceSettings(
  settings: Omit<LiveVoiceSyncedSettings, 'version'>
): Promise<void> {
  await setNativeAccountData(
    LIVE_VOICE_ACCOUNT_DATA_TYPE,
    serializeSyncedLiveVoiceSettings(settings)
  );
}

function isIgnorableOrWrapperChar(ch: string): boolean {
  const code = ch.charCodeAt(0);
  if (code <= 0x1f || (code >= 0x7f && code <= 0x9f)) return true;
  if (
    code === 0x00ad ||
    code === 0x061c ||
    code === 0x180e ||
    (code >= 0x200b && code <= 0x200f) ||
    (code >= 0x202a && code <= 0x202e) ||
    (code >= 0x2060 && code <= 0x2069) ||
    code === 0xfeff
  ) {
    return true;
  }
  return /^[\s>`"'*([{\u201C\u2018]$/.test(ch);
}

function isPythonLineBreakCode(code: number): boolean {
  return (
    code === 0x0a || // LF
    code === 0x0d || // CR
    code === 0x0b || // VT
    code === 0x0c || // FF
    code === 0x1c || // FS
    code === 0x1d || // GS
    code === 0x1e || // RS
    code === 0x85 || // NEL
    code === 0x2028 || // LS
    code === 0x2029 // PS
  );
}

function splitPythonLines(text: string): string[] {
  const lines: string[] = [];
  let start = 0;
  for (let i = 0; i < text.length; i += 1) {
    const code = text.charCodeAt(i);
    if (isPythonLineBreakCode(code)) {
      lines.push(text.slice(start, i));
      if (code === 0x0d && text.charCodeAt(i + 1) === 0x0a) {
        i += 1;
      }
      start = i + 1;
    }
  }
  lines.push(text.slice(start));
  return lines;
}

/**
 * Strip leading whitespace, invisible/bidi/control characters, and markdown/quote
 * wrappers, and normalize Unicode confusable `/` and `!` before checking every
 * line (splitting on the full Python `splitlines()` boundary set) for Hermes
 * slash/bang commands.
 */
export function isBlockedDelegationCommand(text: string): boolean {
  const isCmdLine = (line: string): boolean => {
    let idx = 0;
    while (idx < line.length && isIgnorableOrWrapperChar(line[idx])) {
      idx += 1;
    }
    const first = line[idx];
    if (!first) return false;
    return (
      first === '/' ||
      first === '!' ||
      first === '\uFF0F' ||
      first === '\u2044' ||
      first === '\u2215' ||
      first === '\u29F8' ||
      first === '\uFF01' ||
      first === '\u01C3'
    );
  };
  return splitPythonLines(text).some(isCmdLine);
}

/**
 * Convert a voice `delegate` tool event into a safe Matrix message body.
 */
export function formatDelegationMatrixMessage(event: LiveVoiceDelegateEvent): string | null {
  if (event.kind === 'cancel') {
    return '/stop';
  }
  const trimmed = event.text.trim();
  if (!trimmed || isBlockedDelegationCommand(trimmed)) {
    return null;
  }
  if (event.kind === 'interrupt') {
    return `/steer ${trimmed}`;
  }
  return trimmed;
}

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

export async function probeLiveVoiceCapabilities(
  input: DesktopLiveVoiceProbeInput = {}
): Promise<DesktopLiveVoiceProbeResult | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceProbeResult>(
    'desktop_live_voice_probe',
    { input }
  );
  return res.available ? (res.value ?? null) : null;
}

export async function startLiveVoice(input: {
  roomId?: string;
  mode?: LiveVoiceMode;
  voice?: string;
}): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_start',
    {
      input: {
        roomId: input.roomId ?? '',
        mode: input.mode ?? 'delegation',
        voice: input.voice,
      },
    }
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

export async function setLiveVoiceMuted(muted: boolean): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_set_muted',
    { muted }
  );
  return res.available ? (res.value ?? null) : null;
}

export async function syncLiveVoiceToken(): Promise<DesktopLiveVoiceStatus | null> {
  if (!isSynaraDesktop()) return null;
  const res = await invokeDesktopWithAvailability<DesktopLiveVoiceStatus>(
    'desktop_live_voice_sync_token'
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

export async function sendLiveVoiceToolUpdate(input: {
  roomId: string;
  kind: 'reply' | 'approval';
  text: string;
  senderName?: string;
}): Promise<boolean> {
  if (!isSynaraDesktop()) return false;
  const res = await invokeDesktopWithAvailability<boolean>('desktop_live_voice_send_tool_update', {
    input,
  });
  return res.available ? Boolean(res.value) : false;
}

export async function listenLiveVoiceState(
  handler: (status: DesktopLiveVoiceStatus) => void
): Promise<DesktopUnlisten> {
  if (!isSynaraDesktop()) return () => {};
  return (
    (await listen<DesktopLiveVoiceStatus>(EVENT_LIVE_VOICE_STATE, (evt) => handler(evt.payload))) ??
    (() => {})
  );
}

export async function listenLiveVoiceLevel(
  handler: (level: LiveVoiceLevelEvent) => void
): Promise<DesktopUnlisten> {
  if (!isSynaraDesktop()) return () => {};
  return (
    (await listen<LiveVoiceLevelEvent>(EVENT_LIVE_VOICE_LEVEL, (evt) => handler(evt.payload))) ??
    (() => {})
  );
}

export async function listenLiveVoiceDelegate(
  handler: (event: LiveVoiceDelegateEvent) => void
): Promise<DesktopUnlisten> {
  if (!isSynaraDesktop()) return () => {};
  return (
    (await listen<LiveVoiceDelegateEvent>(EVENT_LIVE_VOICE_DELEGATE, (evt) =>
      handler(evt.payload)
    )) ?? (() => {})
  );
}

export async function listenLiveVoiceTranscript(
  handler: (event: LiveVoiceTranscriptEvent) => void
): Promise<DesktopUnlisten> {
  if (!isSynaraDesktop()) return () => {};
  return (
    (await listen<LiveVoiceTranscriptEvent>(EVENT_LIVE_VOICE_TRANSCRIPT, (evt) =>
      handler(evt.payload)
    )) ?? (() => {})
  );
}

export async function listenLiveVoiceSettingsUpdated(
  handler: () => void
): Promise<DesktopUnlisten> {
  if (!isSynaraDesktop()) return () => {};
  return (await listen(EVENT_LIVE_VOICE_SETTINGS_UPDATED, () => handler())) ?? (() => {});
}
