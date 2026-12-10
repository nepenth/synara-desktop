import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

import {
  defaultAudioDownloadFilename,
  downsampleFloat32Pcm,
  encodeMonoWav16,
  extractWaveformPeaks,
  formatVoiceDurationMs,
  getRoomAgentUserIds,
  normalizeWaveformForDisplay,
  PCM_FALLBACK_SAMPLE_RATE,
  resolveVoiceMentionUserIds,
  selectVoiceRecorderFormat,
} from '../voiceRecorder';
import { hermesVoiceModeCommand, shouldAutoPlayVoiceMessage } from '../voiceRoomState';

test('selectVoiceRecorderFormat prefers Ogg Opus, then WebM Opus, then MP4', () => {
  const ogg = selectVoiceRecorderFormat((mime) => mime === 'audio/ogg;codecs=opus');
  assert.deepEqual(ogg, {
    recorderMimeType: 'audio/ogg;codecs=opus',
    matrixMimeType: 'audio/ogg',
    filename: 'voice-message.ogg',
  });

  const webm = selectVoiceRecorderFormat((mime) => mime === 'audio/webm;codecs=opus');
  assert.deepEqual(webm, {
    recorderMimeType: 'audio/webm;codecs=opus',
    matrixMimeType: 'audio/webm',
    filename: 'voice-message.webm',
  });

  const mp4 = selectVoiceRecorderFormat((mime) => mime === 'audio/mp4');
  assert.deepEqual(mp4, {
    recorderMimeType: 'audio/mp4',
    matrixMimeType: 'audio/mp4',
    filename: 'voice-message.m4a',
  });

  const fallback = selectVoiceRecorderFormat(() => false);
  assert.deepEqual(fallback, {
    matrixMimeType: 'audio/ogg',
    filename: 'voice-message.ogg',
  });
});

test('extractWaveformPeaks normalizes PCM samples and skips non-finite values', () => {
  assert.deepEqual(extractWaveformPeaks([]), []);
  const silence = extractWaveformPeaks([0, 0, 0, 0], 4);
  assert.deepEqual(silence, [0, 0, 0, 0]);

  const peaks = extractWaveformPeaks([0.1, -0.5, Number.NaN, 0.25, -1.0, 0.0], 3);
  assert.equal(peaks.length, 3);
  assert.ok(peaks.every((v) => v >= 0 && v <= 1));
  assert.equal(peaks[2], 1);
});

test('normalizeWaveformForDisplay scales MSC1767 0..1024 integers and normalized floats', () => {
  assert.deepEqual(normalizeWaveformForDisplay(undefined, 8), []);
  assert.deepEqual(normalizeWaveformForDisplay([], 8), []);

  const fromMsc = normalizeWaveformForDisplay([0, 512, 1024, 256], 4);
  assert.deepEqual(fromMsc, [0, 0.5, 1, 0.25]);

  const fromNormalized = normalizeWaveformForDisplay([0.2, 0.8, 0.4, 1.0], 2);
  assert.deepEqual(fromNormalized, [0.8, 1]);
});

test('formatVoiceDurationMs formats M:SS cleanly', () => {
  assert.equal(formatVoiceDurationMs(undefined), '0:00');
  assert.equal(formatVoiceDurationMs(-100), '0:00');
  assert.equal(formatVoiceDurationMs(0), '0:00');
  assert.equal(formatVoiceDurationMs(4_200), '0:04');
  assert.equal(formatVoiceDurationMs(65_000), '1:05');
  assert.equal(formatVoiceDurationMs(12 * 60_000 + 35_000), '12:35');
});

test('resolveVoiceMentionUserIds skips DMs and auto-mentions the active room agent in groups', () => {
  const roomMemberIds = ['@alice:example.org', '@agent-a:example.org', '@agent-b:example.org'];
  const agentUserIds = ['@agent-a:example.org', '@agent-b:example.org', '@other:example.org'];

  assert.deepEqual(
    getRoomAgentUserIds({ roomMemberIds, agentUserIds, currentUserId: '@alice:example.org' }),
    ['@agent-a:example.org', '@agent-b:example.org']
  );

  // Direct messages need no explicit mention.
  assert.deepEqual(
    resolveVoiceMentionUserIds({
      isDirect: true,
      roomMemberIds,
      agentUserIds,
      currentUserId: '@alice:example.org',
    }),
    []
  );

  // Group rooms default to the first joined configured agent.
  assert.deepEqual(
    resolveVoiceMentionUserIds({
      isDirect: false,
      roomMemberIds,
      agentUserIds,
      currentUserId: '@alice:example.org',
    }),
    ['@agent-a:example.org']
  );

  // Group rooms honor an explicit selected agent override when joined.
  assert.deepEqual(
    resolveVoiceMentionUserIds({
      isDirect: false,
      roomMemberIds,
      agentUserIds,
      currentUserId: '@alice:example.org',
      selectedAgentId: '@agent-b:example.org',
    }),
    ['@agent-b:example.org']
  );

  // Group rooms with no configured agents send no forced mentions.
  assert.deepEqual(
    resolveVoiceMentionUserIds({
      isDirect: false,
      roomMemberIds: ['@alice:example.org', '@bob:example.org'],
      agentUserIds,
      currentUserId: '@alice:example.org',
    }),
    []
  );
});

test('hermesVoiceModeCommand maps room voice modes to slash commands', () => {
  assert.equal(hermesVoiceModeCommand('off'), '/voice off');
  assert.equal(hermesVoiceModeCommand('voice_only'), '/voice on');
  assert.equal(hermesVoiceModeCommand('all'), '/voice tts');
  assert.equal(hermesVoiceModeCommand('status'), '/voice status');
});

test('shouldAutoPlayVoiceMessage only allows live non-self unplayed voice notes after enablement', () => {
  const enabledAtMs = 1_700_000_000_000;
  const handsFree = { enabled: true, enabledAtMs };
  const playedEventIds = new Set<string>(['$already-played:example.org']);

  // Live non-self voice note after toggle-on -> auto-play.
  assert.equal(
    shouldAutoPlayVoiceMessage({
      handsFree,
      isVoice: true,
      eventId: '$live-voice:example.org',
      senderId: '@agent:example.org',
      currentUserId: '@alice:example.org',
      originServerTs: enabledAtMs + 500,
      playedEventIds,
    }),
    true
  );

  // Historical voice note before toggle-on -> never auto-play.
  assert.equal(
    shouldAutoPlayVoiceMessage({
      handsFree,
      isVoice: true,
      eventId: '$old-voice:example.org',
      senderId: '@agent:example.org',
      currentUserId: '@alice:example.org',
      originServerTs: enabledAtMs - 1,
      playedEventIds,
    }),
    false
  );

  // Own voice message -> never auto-play.
  assert.equal(
    shouldAutoPlayVoiceMessage({
      handsFree,
      isVoice: true,
      eventId: '$own-voice:example.org',
      senderId: '@alice:example.org',
      currentUserId: '@alice:example.org',
      originServerTs: enabledAtMs + 500,
      playedEventIds,
    }),
    false
  );

  // Non-voice audio briefing -> never auto-play.
  assert.equal(
    shouldAutoPlayVoiceMessage({
      handsFree,
      isVoice: false,
      eventId: '$briefing:example.org',
      senderId: '@agent:example.org',
      currentUserId: '@alice:example.org',
      originServerTs: enabledAtMs + 500,
      playedEventIds,
    }),
    false
  );

  // Already played -> never auto-play again on remount.
  assert.equal(
    shouldAutoPlayVoiceMessage({
      handsFree,
      isVoice: true,
      eventId: '$already-played:example.org',
      senderId: '@agent:example.org',
      currentUserId: '@alice:example.org',
      originServerTs: enabledAtMs + 500,
      playedEventIds,
    }),
    false
  );

  // Hands-free disabled -> never auto-play.
  assert.equal(
    shouldAutoPlayVoiceMessage({
      handsFree: { enabled: false, enabledAtMs },
      isVoice: true,
      eventId: '$live-voice:example.org',
      senderId: '@agent:example.org',
      currentUserId: '@alice:example.org',
      originServerTs: enabledAtMs + 500,
      playedEventIds,
    }),
    false
  );
});

test('defaultAudioDownloadFilename preserves explicit names and matches MIME extensions', () => {
  assert.equal(defaultAudioDownloadFilename('briefing.mp3', 'audio/ogg', true), 'briefing.mp3');
  assert.equal(
    defaultAudioDownloadFilename(undefined, 'audio/webm; codecs=opus', true),
    'voice-message.webm'
  );
  assert.equal(defaultAudioDownloadFilename('   ', 'audio/mp4', true), 'voice-message.m4a');
  assert.equal(defaultAudioDownloadFilename(undefined, 'audio/ogg', false), 'audio.ogg');
  assert.equal(defaultAudioDownloadFilename(undefined, undefined, true), 'voice-message.ogg');
  assert.equal(defaultAudioDownloadFilename(undefined, undefined, false), 'audio');
});

test('NativeAudioPlayer delegates playback to room-level controller, shows save feedback, and desktop uses native Rust capture', () => {
  const playerSource = readFileSync('src/app/features/room/NativeAudioPlayer.tsx', 'utf8');
  assert.match(playerSource, /nativeAudioController/);
  assert.match(playerSource, /NativeTimelineFileSaveProgress/);
  assert.match(playerSource, /NativeTimelineFileSaveResult/);
  assert.doesNotMatch(
    playerSource,
    /<audio\b/,
    'Audio playback must live in the off-DOM nativeAudioController so virtualized row unmounts never cut off playback or wedge hands-free queues'
  );

  const composerSource = readFileSync('src/app/features/room/useRoomVoiceComposer.ts', 'utf8');
  assert.match(composerSource, /desktop_voice_record_start/);
  assert.match(composerSource, /desktop_voice_record_stop/);
  assert.match(composerSource, /desktop_voice_record_cancel/);
  assert.match(composerSource, /member\.membership === 'join'/);
  assert.doesNotMatch(
    composerSource,
    /member\.membership === 'invite'/,
    'Group-room voice mentions must only target joined agents, never invited-but-absent ones'
  );

  const recorderSource = readFileSync('src/app/features/room/voiceRecorder.ts', 'utf8');
  assert.match(recorderSource, /recorder\.start\(\);/);
  assert.doesNotMatch(
    recorderSource,
    /recorder\.start\(\s*\d+\s*\)/,
    'MediaRecorder should not use short timeslices that fragment WebKit WebM containers'
  );
  assert.match(
    recorderSource,
    /startWebAudioPcmRecorder/,
    'Browser-mode voice recorder keeps Web Audio PCM fallback when MediaRecorder is unsupported'
  );
});

test('downsampleFloat32Pcm and encodeMonoWav16 produce valid 16 kHz mono WAV for Linux fallback', () => {
  assert.equal(downsampleFloat32Pcm([], 48_000, PCM_FALLBACK_SAMPLE_RATE).length, 0);

  // 48 kHz -> 16 kHz is 3:1 box-filter averaging.
  const downsampled = downsampleFloat32Pcm(
    [new Float32Array([0.3, 0.6, 0.9]), new Float32Array([-0.3, -0.6, -0.9])],
    48_000,
    16_000
  );
  assert.equal(downsampled.length, 2);
  assert.ok(Math.abs(downsampled[0] - 0.6) < 1e-6);
  assert.ok(Math.abs(downsampled[1] - -0.6) < 1e-6);

  // Input already at or below target rate passes through without upsampling.
  const passthrough = downsampleFloat32Pcm([new Float32Array([0.25, -0.5])], 16_000, 16_000);
  assert.deepEqual([...passthrough], [0.25, -0.5]);

  // Canonical 44-byte RIFF/WAVE PCM16 header + clamped little-endian samples.
  const wav = encodeMonoWav16(new Float32Array([0, 1.5, -1.5, Number.NaN]), 16_000);
  assert.equal(wav.length, 44 + 4 * 2);
  assert.equal(Buffer.from(wav.subarray(0, 4)).toString('ascii'), 'RIFF');
  assert.equal(Buffer.from(wav.subarray(8, 12)).toString('ascii'), 'WAVE');
  assert.equal(Buffer.from(wav.subarray(12, 16)).toString('ascii'), 'fmt ');
  assert.equal(Buffer.from(wav.subarray(36, 40)).toString('ascii'), 'data');

  const view = new DataView(wav.buffer, wav.byteOffset, wav.byteLength);
  assert.equal(view.getUint32(4, true), 36 + 8);
  assert.equal(view.getUint16(20, true), 1); // PCM
  assert.equal(view.getUint16(22, true), 1); // mono
  assert.equal(view.getUint32(24, true), 16_000); // sample rate
  assert.equal(view.getUint32(28, true), 32_000); // byte rate
  assert.equal(view.getUint16(32, true), 2); // block align
  assert.equal(view.getUint16(34, true), 16); // bits per sample
  assert.equal(view.getUint32(40, true), 8); // data bytes

  assert.equal(view.getInt16(44, true), 0);
  assert.equal(view.getInt16(46, true), 32767);
  assert.equal(view.getInt16(48, true), -32768);
  assert.equal(view.getInt16(50, true), 0);
});
