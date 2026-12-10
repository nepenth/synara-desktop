/**
 * Matrix-native MSC3245 / MSC1767 voice message recording and waveform helpers.
 *
 * Pure helpers (format selection, waveform extraction/resampling, duration
 * formatting, and group-room agent mention resolution) have no DOM or WebAudio
 * dependencies so they run directly in Node modernization tests.
 */

export const VOICE_WAVEFORM_BAR_COUNT = 64;
export const VOICE_MAX_DURATION_MS = 10 * 60 * 1000; // 10 minutes
export const VOICE_MIN_DURATION_MS = 250;

export type VoiceRecorderFormat = {
  /** Passed to `new MediaRecorder(stream, { mimeType })` when non-empty. */
  recorderMimeType?: string;
  /** Canonical MIME type sent in the Matrix `m.audio` attachment. */
  matrixMimeType: string;
  /** Default filename sent in the Matrix `m.audio` event body. */
  filename: string;
};

const FORMAT_CANDIDATES: ReadonlyArray<{
  probe: string;
  matrixMimeType: string;
  filename: string;
}> = [
  { probe: 'audio/ogg;codecs=opus', matrixMimeType: 'audio/ogg', filename: 'voice-message.ogg' },
  { probe: 'audio/ogg', matrixMimeType: 'audio/ogg', filename: 'voice-message.ogg' },
  { probe: 'audio/webm;codecs=opus', matrixMimeType: 'audio/webm', filename: 'voice-message.webm' },
  { probe: 'audio/webm', matrixMimeType: 'audio/webm', filename: 'voice-message.webm' },
  { probe: 'audio/mp4', matrixMimeType: 'audio/mp4', filename: 'voice-message.m4a' },
];

export function selectVoiceRecorderFormat(
  isTypeSupported?: (mimeType: string) => boolean
): VoiceRecorderFormat {
  if (isTypeSupported) {
    for (const candidate of FORMAT_CANDIDATES) {
      try {
        if (isTypeSupported(candidate.probe)) {
          return {
            recorderMimeType: candidate.probe,
            matrixMimeType: candidate.matrixMimeType,
            filename: candidate.filename,
          };
        }
      } catch {
        // Ignore broken webview probes and try the next candidate.
      }
    }
  }
  return {
    matrixMimeType: 'audio/ogg',
    filename: 'voice-message.ogg',
  };
}

/**
 * Downsample raw PCM float samples (`-1..1`) into `bars` normalized peak
 * amplitudes in `0..1` suitable for MSC1767 (`matrix-sdk` scales `0..1` into
 * `0..1024`).
 */
export function extractWaveformPeaks(
  samples: ArrayLike<number>,
  bars = VOICE_WAVEFORM_BAR_COUNT
): number[] {
  const count = Math.max(1, Math.min(256, Math.floor(bars)));
  if (samples.length === 0) return [];
  const rawPeaks = new Array<number>(count).fill(0);
  const blockSize = samples.length / count;
  let maxPeak = 0;

  for (let i = 0; i < count; i += 1) {
    const start = Math.floor(i * blockSize);
    const end = Math.max(start + 1, Math.min(samples.length, Math.floor((i + 1) * blockSize)));
    let peak = 0;
    for (let j = start; j < end; j += 1) {
      const value = samples[j];
      if (!Number.isFinite(value)) continue;
      const abs = Math.abs(value);
      if (abs > peak) peak = abs;
    }
    rawPeaks[i] = peak;
    if (peak > maxPeak) maxPeak = peak;
  }

  if (maxPeak <= 0) {
    return rawPeaks;
  }
  // Gently normalize quiet recordings so waveforms remain legible while
  // preserving dynamic range.
  const scale = maxPeak < 0.85 ? 0.85 / maxPeak : 1 / maxPeak;
  return rawPeaks.map((peak) => {
    const scaled = Math.min(1, Math.max(0, peak * scale));
    return Math.round(scaled * 1000) / 1000;
  });
}

/**
 * Resample an arbitrary list of amplitudes into `targetBars` normalized `0..1`
 * bar heights for UI rendering. Accepts either MSC1767 `0..1024` integers or
 * already-normalized `0..1` floats.
 */
export function normalizeWaveformForDisplay(
  waveform: readonly number[] | undefined,
  targetBars = 40
): number[] {
  if (!waveform || waveform.length === 0) return [];
  const bars = Math.max(1, Math.min(128, Math.floor(targetBars)));
  const maxInput = waveform.reduce((max, value) => {
    if (!Number.isFinite(value) || value <= 0) return max;
    return value > max ? value : max;
  }, 0);
  const divisor = maxInput > 1 ? 1024 : 1;
  const result = new Array<number>(bars);
  const step = waveform.length / bars;
  for (let i = 0; i < bars; i += 1) {
    const start = Math.floor(i * step);
    const end = Math.max(start + 1, Math.min(waveform.length, Math.floor((i + 1) * step)));
    let peak = 0;
    for (let j = start; j < end; j += 1) {
      const raw = waveform[j];
      if (!Number.isFinite(raw) || raw <= 0) continue;
      const normalized = Math.min(1, raw / divisor);
      if (normalized > peak) peak = normalized;
    }
    result[i] = Math.round(peak * 1000) / 1000;
  }
  return result;
}

/** Format a duration in milliseconds as `M:SS` (e.g. `0:04`, `12:35`). */
export function formatVoiceDurationMs(durationMs: number | undefined): string {
  if (durationMs === undefined || !Number.isFinite(durationMs) || durationMs < 0) {
    return '0:00';
  }
  const totalSeconds = Math.floor(durationMs / 1000);
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  return `${minutes}:${seconds < 10 ? '0' : ''}${seconds}`;
}

/**
 * Derive a download filename for an audio or voice timeline attachment,
 * preserving the attachment's own name when present and otherwise picking an
 * extension matching its MIME type instead of assuming `.ogg`.
 */
export function defaultAudioDownloadFilename(
  filename: string | undefined,
  mimeType: string | undefined,
  isVoice: boolean
): string {
  const trimmed = filename?.trim();
  if (trimmed) return trimmed;
  const essence = mimeType?.split(';')[0]?.trim().toLowerCase();
  const base = isVoice ? 'voice-message' : 'audio';
  switch (essence) {
    case 'audio/ogg':
    case 'audio/opus':
    case 'audio/x-opus+ogg':
    case 'audio/x-ogg':
      return `${base}.ogg`;
    case 'audio/webm':
      return `${base}.webm`;
    case 'audio/mp4':
    case 'audio/x-m4a':
    case 'audio/aac':
      return `${base}.m4a`;
    case 'audio/mpeg':
    case 'audio/mp3':
      return `${base}.mp3`;
    case 'audio/wav':
    case 'audio/x-wav':
      return `${base}.wav`;
    case 'audio/flac':
      return `${base}.flac`;
    default:
      return isVoice ? 'voice-message.ogg' : 'audio';
  }
}

export type ResolveVoiceMentionsInput = {
  isDirect: boolean;
  roomMemberIds: readonly string[];
  agentUserIds: readonly string[];
  currentUserId?: string;
  selectedAgentId?: string;
};

/** Return configured agent user IDs currently joined to the room (excluding self). */
export function getRoomAgentUserIds({
  roomMemberIds,
  agentUserIds,
  currentUserId,
}: Pick<ResolveVoiceMentionsInput, 'roomMemberIds' | 'agentUserIds' | 'currentUserId'>): string[] {
  if (roomMemberIds.length === 0 || agentUserIds.length === 0) return [];
  const memberSet = new Set(roomMemberIds);
  const seen = new Set<string>();
  const result: string[] = [];
  for (const agentId of agentUserIds) {
    const trimmed = agentId.trim();
    if (!trimmed || trimmed === currentUserId || seen.has(trimmed)) continue;
    if (memberSet.has(trimmed)) {
      seen.add(trimmed);
      result.push(trimmed);
    }
  }
  return result;
}

/**
 * In group rooms where an agent requires mentions, attach `m.mentions` for the
 * target agent directly on outbound `m.audio` voice events so agents process
 * the voice note in one turn instead of parking it. DMs need no mention.
 */
export function resolveVoiceMentionUserIds(input: ResolveVoiceMentionsInput): string[] {
  if (input.isDirect) return [];
  const roomAgents = getRoomAgentUserIds(input);
  if (roomAgents.length === 0) return [];
  if (input.selectedAgentId && roomAgents.includes(input.selectedAgentId)) {
    return [input.selectedAgentId];
  }
  return [roomAgents[0]];
}

export type RecordedVoiceClip = {
  bytes: Uint8Array;
  mimeType: string;
  filename: string;
  durationMs: number;
  waveform: number[];
};

async function decodeAudioMetadata(
  blob: Blob,
  fallbackDurationMs: number,
  liveLevels: readonly number[]
): Promise<{ durationMs: number; waveform: number[] }> {
  const fallbackWaveform =
    liveLevels.length > 0
      ? normalizeWaveformForDisplay(liveLevels, VOICE_WAVEFORM_BAR_COUNT)
      : new Array<number>(VOICE_WAVEFORM_BAR_COUNT).fill(0.15);
  if (typeof AudioContext === 'undefined') {
    return { durationMs: Math.max(1, Math.round(fallbackDurationMs)), waveform: fallbackWaveform };
  }
  let ctx: AudioContext | undefined;
  try {
    const arrayBuffer = await blob.arrayBuffer();
    ctx = new AudioContext();
    const decoded = await ctx.decodeAudioData(arrayBuffer.slice(0));
    const channelData = decoded.getChannelData(0);
    const durationMs =
      Number.isFinite(decoded.duration) && decoded.duration > 0
        ? Math.round(decoded.duration * 1000)
        : Math.max(1, Math.round(fallbackDurationMs));
    const peaks = extractWaveformPeaks(channelData, VOICE_WAVEFORM_BAR_COUNT);
    return {
      durationMs,
      waveform: peaks.length > 0 ? peaks : fallbackWaveform,
    };
  } catch {
    return { durationMs: Math.max(1, Math.round(fallbackDurationMs)), waveform: fallbackWaveform };
  } finally {
    if (ctx) {
      await ctx.close().catch(() => undefined);
    }
  }
}

export type ActiveVoiceRecorder = {
  stopAndFinalize: () => Promise<RecordedVoiceClip>;
  cancel: () => void;
};

export function voiceRecordingSupported(): boolean {
  return (
    typeof navigator !== 'undefined' &&
    typeof navigator.mediaDevices?.getUserMedia === 'function' &&
    typeof MediaRecorder !== 'undefined'
  );
}

/**
 * Start capturing microphone audio for a single Matrix voice message.
 * Streams live RMS amplitude (`0..1`) and elapsed milliseconds via callbacks.
 */
export async function startVoiceRecording(callbacks: {
  onLevel: (level: number, elapsedMs: number) => void;
  onMaxDuration?: () => void;
}): Promise<ActiveVoiceRecorder> {
  if (!voiceRecordingSupported()) {
    throw new Error('Microphone recording is not supported in this environment.');
  }

  const stream = await navigator.mediaDevices.getUserMedia({
    audio: {
      echoCancellation: true,
      noiseSuppression: true,
      autoGainControl: true,
    },
    video: false,
  });

  const format = selectVoiceRecorderFormat((mime) => MediaRecorder.isTypeSupported(mime));
  const chunks: Blob[] = [];
  const liveLevels: number[] = [];
  const startedAt = Date.now();
  let cleanedUp = false;
  let audioCtx: AudioContext | undefined;
  let meterTimer: number | undefined;
  const maxDurationTimer = window.setTimeout(() => {
    callbacks.onMaxDuration?.();
  }, VOICE_MAX_DURATION_MS);

  const cleanup = () => {
    if (cleanedUp) return;
    cleanedUp = true;
    if (meterTimer !== undefined) window.clearInterval(meterTimer);
    window.clearTimeout(maxDurationTimer);
    for (const track of stream.getTracks()) {
      track.stop();
    }
    if (audioCtx) {
      void audioCtx.close().catch(() => undefined);
      audioCtx = undefined;
    }
  };

  let recorder: MediaRecorder;
  try {
    recorder = format.recorderMimeType
      ? new MediaRecorder(stream, {
          mimeType: format.recorderMimeType,
          audioBitsPerSecond: 64_000,
        })
      : new MediaRecorder(stream);
  } catch (error) {
    cleanup();
    throw error;
  }

  recorder.ondataavailable = (event) => {
    if (event.data && event.data.size > 0) {
      chunks.push(event.data);
    }
  };

  // Best-effort live level meter via Web Audio AnalyserNode.
  if (typeof AudioContext !== 'undefined') {
    try {
      audioCtx = new AudioContext();
      const source = audioCtx.createMediaStreamSource(stream);
      const analyser = audioCtx.createAnalyser();
      analyser.fftSize = 512;
      source.connect(analyser);
      const buffer = new Float32Array(analyser.fftSize);
      meterTimer = window.setInterval(() => {
        analyser.getFloatTimeDomainData(buffer);
        let sumSq = 0;
        for (let i = 0; i < buffer.length; i += 1) {
          sumSq += buffer[i] * buffer[i];
        }
        const rms = Math.sqrt(sumSq / buffer.length);
        const level = Math.min(1, rms * 3.5);
        liveLevels.push(level);
        callbacks.onLevel(level, Date.now() - startedAt);
      }, 60);
    } catch {
      meterTimer = window.setInterval(() => {
        callbacks.onLevel(0.2, Date.now() - startedAt);
      }, 100);
    }
  } else {
    meterTimer = window.setInterval(() => {
      callbacks.onLevel(0.2, Date.now() - startedAt);
    }, 100);
  }

  // Avoid passing a short timeslice (e.g. 100ms): WebKit emits fragmented EBML
  // clusters with missing durations when chunked, whereas starting without a
  // timeslice flushes one clean contiguous container on `stop()`.
  recorder.start();

  return {
    stopAndFinalize: () =>
      new Promise<RecordedVoiceClip>((resolve, reject) => {
        const elapsedMs = Date.now() - startedAt;
        if (recorder.state === 'inactive') {
          cleanup();
          reject(new Error('Recording was already stopped.'));
          return;
        }
        recorder.onerror = () => {
          cleanup();
          reject(new Error('Voice recording failed.'));
        };
        recorder.onstop = () => {
          const finalElapsedMs = Math.max(elapsedMs, Date.now() - startedAt);
          cleanup();
          const blobMime = recorder.mimeType || format.matrixMimeType;
          const blob = new Blob(chunks, { type: blobMime });
          if (blob.size === 0 || finalElapsedMs < VOICE_MIN_DURATION_MS) {
            reject(new Error('Voice message is too short.'));
            return;
          }
          void (async () => {
            try {
              const [buffer, meta] = await Promise.all([
                blob.arrayBuffer(),
                decodeAudioMetadata(blob, finalElapsedMs, liveLevels),
              ]);
              const bytes = new Uint8Array(buffer);
              // Derive canonical MIME type cleanly without codec parameters for
              // Matrix attachment validation.
              const canonicalMime = blobMime.split(';')[0]?.trim() || format.matrixMimeType;
              const filename =
                canonicalMime === 'audio/webm'
                  ? 'voice-message.webm'
                  : canonicalMime === 'audio/mp4'
                    ? 'voice-message.m4a'
                    : format.filename;
              resolve({
                bytes,
                mimeType: canonicalMime,
                filename,
                durationMs: meta.durationMs,
                waveform: meta.waveform,
              });
            } catch (error) {
              reject(error instanceof Error ? error : new Error('Could not encode voice message.'));
            }
          })();
        };
        recorder.stop();
      }),
    cancel: () => {
      try {
        if (recorder.state !== 'inactive') {
          recorder.onstop = null;
          recorder.onerror = null;
          recorder.stop();
        }
      } catch {
        // Ignore recorder stop errors during cancel.
      }
      cleanup();
    },
  };
}
