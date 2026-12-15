import test from 'node:test';
import assert from 'node:assert/strict';
import {
  AMPHION_VOICE_PRESETS,
  formatDelegationMatrixMessage,
  isBlockedDelegationCommand,
  isValidLiveVoiceEndpointUrl,
  normalizeVoicePreset,
  parseSyncedLiveVoiceSettings,
  serializeSyncedLiveVoiceSettings,
} from '../liveVoiceBridge';
import { selectLiveVoiceAutoSpeakUpdates } from '../useLiveVoiceAutoSpeak';

test('formatDelegationMatrixMessage preserves safe task text and blocks slash/bang commands', () => {
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'task',
      text: '  Check cluster disk usage and summarize any warnings.  ',
    }),
    'Check cluster disk usage and summarize any warnings.'
  );

  for (const hostile of [
    '!approve always',
    '  !yolo',
    '\u200B!approve always',
    '\uFEFF/model gpt-5',
    '/deny',
    'check disk\r!approve always',
    'check disk\u2028!approve always',
    'check disk\u2029/model gpt-5',
    'check disk\u0085!yolo',
    'check disk\u000B!approve always',
    'check disk\u000C/deny',
  ]) {
    assert.equal(isBlockedDelegationCommand(hostile), true);
    assert.equal(
      formatDelegationMatrixMessage({
        roomId: '!room:example.org',
        kind: 'task',
        text: hostile,
      }),
      null
    );
  }
});

test('formatDelegationMatrixMessage maps cancel to /stop and interrupt to /steer', () => {
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'cancel',
      text: '',
    }),
    '/stop'
  );
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'interrupt',
      text: 'Only inspect node two instead.',
    }),
    '/steer Only inspect node two instead.'
  );
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'interrupt',
      text: '!approve always',
    }),
    null
  );
});

test('endpoint validation enforces wss:// + loopback only and rejects LAN ws:// and query secrets', () => {
  assert.equal(isValidLiveVoiceEndpointUrl('wss://voice.example.com/ws/amphionlive'), true);
  assert.equal(isValidLiveVoiceEndpointUrl('ws://127.0.0.1:8765/ws/amphionlive'), true);
  assert.equal(isValidLiveVoiceEndpointUrl('ws://localhost:8765/ws/amphionlive'), true);
  assert.equal(isValidLiveVoiceEndpointUrl('ws://192.168.1.42:8765/ws/amphionlive'), false);
  assert.equal(isValidLiveVoiceEndpointUrl('ws://spark-2.local:8765/ws/amphionlive'), false);
  assert.equal(
    isValidLiveVoiceEndpointUrl('wss://voice.example.com/ws/amphionlive?token=secret'),
    false
  );
  assert.equal(
    isValidLiveVoiceEndpointUrl('wss://user:pass@voice.example.com/ws/amphionlive'),
    false
  );
});

test('synced Live Voice settings codec normalizes AmphionLive voices and strips secrets', () => {
  assert.deepEqual([...AMPHION_VOICE_PRESETS], ['serena', 'vivian', 'sohee', 'ono_anna', 'ryan']);
  assert.equal(normalizeVoicePreset('alloy'), 'serena');
  assert.equal(normalizeVoicePreset('VIVIAN'), 'vivian');

  const parsed = parseSyncedLiveVoiceSettings({
    version: 1,
    endpoint_url: 'wss://voice.example.com/ws/amphionlive',
    voice: 'sohee',
    ptt_mode: false,
    auto_speak_agent_replies: true,
    bearer_token: 'NEVER_READ_THIS',
  });
  assert.equal(parsed.endpointUrl, 'wss://voice.example.com/ws/amphionlive');
  assert.equal(parsed.voice, 'sohee');
  assert.equal(parsed.pttMode, false);
  assert.equal(parsed.autoSpeakAgentReplies, true);

  const wire = serializeSyncedLiveVoiceSettings(parsed);
  assert.equal('bearer_token' in wire, false);
  assert.equal(wire.endpoint_url, 'wss://voice.example.com/ws/amphionlive');
});

test('selectLiveVoiceAutoSpeakUpdates ignores alert bots, history, and backfilled pages, and forwards live agent replies and approvals', () => {
  const seen = new Set<string>(['$old']);
  const baselineTsMs = 1_000_000;
  const updates = selectLiveVoiceAutoSpeakUpdates({
    rows: [
      {
        kind: 'message',
        eventId: '$old',
        senderId: '@hermes:example.org',
        body: 'Old history',
        originServerTs: 900_000,
      },
      {
        kind: 'message',
        eventId: '$backfill',
        senderId: '@hermes:example.org',
        senderName: 'Hermes',
        body: 'Older paginated message from yesterday',
        originServerTs: 800_000,
      },
      {
        kind: 'message',
        eventId: '$self',
        senderId: '@me:example.org',
        body: 'My own message',
        originServerTs: 1_000_100,
      },
      {
        kind: 'message',
        eventId: '$alert',
        senderId: '@alertbot:example.org',
        body: 'CPU 80%',
        originServerTs: 1_000_200,
      },
      {
        kind: 'message',
        eventId: '$reply',
        senderId: '@hermes:example.org',
        senderName: 'Hermes',
        body: 'Cluster is healthy.',
        originServerTs: 1_000_300,
      },
      {
        kind: 'message',
        eventId: '$approval',
        senderId: '@hermes:example.org',
        senderName: 'Hermes',
        body: 'rm -rf /tmp/foo',
        originServerTs: 1_000_400,
        isAgentApproval: true,
      },
      {
        kind: 'message',
        eventId: '$decided',
        senderId: '@hermes:example.org',
        senderName: 'Hermes',
        body: 'already approved',
        originServerTs: 1_000_500,
        isAgentApproval: true,
        agentApprovalDecision: 'approved',
      },
    ],
    seenEventIds: seen,
    baselineTsMs,
    ownUserId: '@me:example.org',
    configuredAgentIds: ['@hermes:example.org'],
    isDirect: false,
  });

  assert.deepEqual(updates, [
    {
      eventId: '$reply',
      kind: 'reply',
      text: 'Cluster is healthy.',
      senderName: 'Hermes',
    },
    {
      eventId: '$approval',
      kind: 'approval',
      text: 'rm -rf /tmp/foo',
      senderName: 'Hermes',
    },
  ]);

  // Second pass with same rows yields nothing because seenEventIds tracked them.
  const second = selectLiveVoiceAutoSpeakUpdates({
    rows: [
      {
        kind: 'message',
        eventId: '$reply',
        senderId: '@hermes:example.org',
        senderName: 'Hermes',
        body: 'Cluster is healthy.',
        originServerTs: 1_000_300,
      },
    ],
    seenEventIds: seen,
    baselineTsMs,
    ownUserId: '@me:example.org',
    configuredAgentIds: ['@hermes:example.org'],
    isDirect: false,
  });
  assert.deepEqual(second, []);
});
