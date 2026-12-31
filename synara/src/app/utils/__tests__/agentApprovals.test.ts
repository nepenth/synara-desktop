import assert from 'node:assert/strict';
import test from 'node:test';
import {
  AGENT_APPROVAL_NATIVE_NOTIFICATION_ACTIONS,
  AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
  AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
  AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION,
  AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
  AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW,
  AGENT_APPROVAL_NOTIFICATION_ACTIONS,
  AGENT_APPROVAL_NOTIFICATION_KIND,
  AGENT_APPROVAL_REACTION_APPROVE_ONCE,
  AGENT_APPROVAL_REACTION_DENY,
  AGENT_APPROVAL_TTL_MS,
  buildAgentApprovalNativeActionDedupeKey,
  buildAgentApprovalNotificationText,
  createAgentApprovalNativeActionDedupeStore,
  describeAgentApprovalDecision,
  executeAgentApprovalNativeActionOnce,
  formatCoreAgentApprovalPrompt,
  hasLocalAgentApprovalReactionFromSenders,
  planAgentApprovalNativeNotificationAction,
} from '../agentApprovals';

test('Core-approved prompt formatting preserves command and context without classifying', () => {
  const prompt = formatCoreAgentApprovalPrompt(
    'ordinary text\n```sh\necho hello\n```\nReason: demonstrate formatting'
  );
  assert.equal(prompt.title, 'Approval Required: Dangerous Command');
  assert.equal(prompt.command, 'echo hello');
  assert.match(prompt.sourceContext ?? '', /ordinary text/);
  assert.match(prompt.body, /demonstrate formatting/);
});

test('native notification actions exclude approve-always', () => {
  assert.ok(
    AGENT_APPROVAL_NOTIFICATION_ACTIONS.some(
      (action) => action.id === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS
    )
  );
  assert.equal(
    AGENT_APPROVAL_NATIVE_NOTIFICATION_ACTIONS.some(
      (action) => action.id === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS
    ),
    false
  );
  assert.deepEqual(
    AGENT_APPROVAL_NATIVE_NOTIFICATION_ACTIONS.map((action) => action.id),
    [
      AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
      AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
      AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW,
    ]
  );
});

test('native Review action opens the exact prompt without requiring event validation', () => {
  assert.deepEqual(
    planAgentApprovalNativeNotificationAction({
      actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW,
      context: {
        kind: AGENT_APPROVAL_NOTIFICATION_KIND,
        roomId: '!room:matrix.org',
        eventId: '$event:matrix.org',
      },
    }),
    {
      type: 'open-room',
      roomId: '!room:matrix.org',
      eventId: '$event:matrix.org',
      reason: 'review-requested',
    }
  );
});

test('planAgentApprovalNativeNotificationAction rejects malformed payloads', () => {
  assert.equal(
    planAgentApprovalNativeNotificationAction({
      actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
      context: { kind: 'message', roomId: '!r', eventId: '$e' },
    }).type,
    'reject'
  );
  assert.equal(
    planAgentApprovalNativeNotificationAction({
      actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
      context: { kind: AGENT_APPROVAL_NOTIFICATION_KIND, roomId: '', eventId: '$e' },
    }).type,
    'reject'
  );
  assert.equal(
    planAgentApprovalNativeNotificationAction({
      actionId: 'agent-approval.unknown',
      context: {
        kind: AGENT_APPROVAL_NOTIFICATION_KIND,
        roomId: '!room:matrix.org',
        eventId: '$event:matrix.org',
      },
    }).type,
    'reject'
  );
});

test('planAgentApprovalNativeNotificationAction blocks approve-always from native path', () => {
  const plan = planAgentApprovalNativeNotificationAction({
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
    context: {
      kind: AGENT_APPROVAL_NOTIFICATION_KIND,
      roomId: '!room:matrix.org',
      eventId: '$event:matrix.org',
    },
    eventResolved: true,
    isApprovalPrompt: true,
  });

  assert.deepEqual(plan, {
    type: 'open-room',
    roomId: '!room:matrix.org',
    eventId: '$event:matrix.org',
    reason: 'approve-always-requires-in-app-confirmation',
  });
});

test('planAgentApprovalNativeNotificationAction requires validated approval prompt before send', () => {
  const base = {
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    context: {
      kind: AGENT_APPROVAL_NOTIFICATION_KIND,
      roomId: '!room:matrix.org',
      eventId: '$event:matrix.org',
    },
  };

  assert.equal(
    planAgentApprovalNativeNotificationAction({ ...base, eventResolved: false }).type,
    'reject'
  );
  assert.equal(
    planAgentApprovalNativeNotificationAction({
      ...base,
      eventResolved: true,
      isApprovalPrompt: false,
    }).type,
    'reject'
  );

  assert.deepEqual(
    planAgentApprovalNativeNotificationAction({
      ...base,
      eventResolved: true,
      isApprovalPrompt: true,
    }),
    {
      type: 'send-reaction',
      roomId: '!room:matrix.org',
      eventId: '$event:matrix.org',
      actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
      reaction: AGENT_APPROVAL_REACTION_APPROVE_ONCE,
      dedupeKey: buildAgentApprovalNativeActionDedupeKey('!room:matrix.org', '$event:matrix.org'),
    }
  );

  const denyPlan = planAgentApprovalNativeNotificationAction({
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
    context: base.context,
    eventResolved: true,
    isApprovalPrompt: true,
  });
  assert.equal(denyPlan.type, 'send-reaction');
  if (denyPlan.type === 'send-reaction') {
    assert.equal(denyPlan.reaction, AGENT_APPROVAL_REACTION_DENY);
  }
});

test('native presentation planner retains delivery dedupe; Core owns expiry', () => {
  const plan = planAgentApprovalNativeNotificationAction({
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    context: { kind: AGENT_APPROVAL_NOTIFICATION_KIND, roomId: '!r:example.org', eventId: '$e' },
    alreadyActed: true,
  });
  assert.equal(plan.type, 'reject');
  if (plan.type === 'reject') assert.equal(plan.reason, 'already-acted');
});

test('native action dedupe store persists across store instances sharing storage', () => {
  const memory = new Map<string, string>();
  const storage = {
    getItem: (key: string) => memory.get(key) ?? null,
    setItem: (key: string, value: string) => {
      memory.set(key, value);
    },
    removeItem: (key: string) => {
      memory.delete(key);
    },
    clear: () => memory.clear(),
    key: () => null,
    length: 0,
  } as Storage;

  const first = createAgentApprovalNativeActionDedupeStore(storage, '@alice:example.org');
  const key = buildAgentApprovalNativeActionDedupeKey('!r', '$e');
  assert.equal(key, buildAgentApprovalNativeActionDedupeKey('!r', '$e'));
  assert.equal(first.has(key), false);
  first.add(key);
  assert.equal(first.has(key), true);

  const second = createAgentApprovalNativeActionDedupeStore(storage, '@alice:example.org');
  assert.equal(second.has(key), true);
  const otherAccount = createAgentApprovalNativeActionDedupeStore(storage, '@bob:example.org');
  assert.equal(otherAccount.has(key), false);
  second.remove(key);
  assert.equal(second.has(key), false);
});

test('hasLocalAgentApprovalReactionFromSenders detects current user approval reactions', () => {
  assert.equal(
    hasLocalAgentApprovalReactionFromSenders(
      [
        ['👍', ['@alice:matrix.org']],
        [AGENT_APPROVAL_REACTION_APPROVE_ONCE, ['@bob:matrix.org']],
      ],
      '@alice:matrix.org'
    ),
    false
  );
  assert.equal(
    hasLocalAgentApprovalReactionFromSenders(
      [[AGENT_APPROVAL_REACTION_DENY, ['@alice:matrix.org']]],
      '@alice:matrix.org'
    ),
    true
  );
});

test('native action dedupe persists only completed actions, permits restart retry, and excludes concurrent clicks', async () => {
  const values = new Map<string, string>();
  const storage = {
    getItem: (key: string) => values.get(key) ?? null,
    setItem: (key: string, value: string) => {
      values.set(key, value);
    },
  } as Storage;
  const scope = '@user:example.org';
  const key = buildAgentApprovalNativeActionDedupeKey('!room:example.org', '$event');
  values.set(
    `synara.agent-approval.native-action-dedupe.${encodeURIComponent(scope)}`,
    JSON.stringify([key])
  );
  const completed = createAgentApprovalNativeActionDedupeStore(storage, scope);
  assert.equal(completed.has(key), false, 'legacy provisional entries cannot veto a retry');
  const inFlight = new Set<string>();
  let release!: () => void;
  const pending = new Promise<void>((resolve) => {
    release = resolve;
  });
  let executions = 0;
  const operation = {
    key,
    completed,
    inFlight,
    execute: async () => {
      executions += 1;
      await pending;
    },
  };
  const first = executeAgentApprovalNativeActionOnce(operation);
  assert.equal(await executeAgentApprovalNativeActionOnce(operation), false);
  assert.equal(executions, 1);
  assert.equal(
    createAgentApprovalNativeActionDedupeStore(storage, scope).has(key),
    false,
    'a restarted process never inherits an unfinished action'
  );
  release();
  assert.equal(await first, true);
  assert.equal(createAgentApprovalNativeActionDedupeStore(storage, scope).has(key), true);
  assert.equal(await executeAgentApprovalNativeActionOnce(operation), false);
  assert.equal(inFlight.size, 0);

  const retryKey = buildAgentApprovalNativeActionDedupeKey('!room:example.org', '$retry');
  await assert.rejects(
    executeAgentApprovalNativeActionOnce({
      ...operation,
      key: retryKey,
      execute: async () => {
        throw new Error('Core rejected');
      },
    })
  );
  assert.equal(inFlight.size, 0);
  assert.equal(createAgentApprovalNativeActionDedupeStore(storage, scope).has(retryKey), false);
  assert.equal(
    await executeAgentApprovalNativeActionOnce({
      ...operation,
      key: retryKey,
      execute: async () => undefined,
    }),
    true
  );
});

test('approval notification text shows reason and command only with details enabled', () => {
  const summary = { reason: 'find -delete', command: 'find /tmp/forge -delete' };
  assert.deepEqual(
    buildAgentApprovalNotificationText({ roomName: 'forge', summary, showDetails: true }),
    {
      title: 'forge: find -delete',
      body: 'find /tmp/forge -delete',
    }
  );
  assert.deepEqual(
    buildAgentApprovalNotificationText({ roomName: 'forge', summary, showDetails: false }),
    { title: 'Approval Required: Dangerous Command', body: 'forge: Review a request in Synara.' }
  );
  assert.deepEqual(
    buildAgentApprovalNotificationText({
      roomName: 'forge',
      summary: { command: 'rm -rf build' },
      showDetails: true,
    }),
    { title: 'forge: Approval required', body: 'rm -rf build' }
  );
  assert.deepEqual(
    buildAgentApprovalNotificationText({
      roomName: 'forge',
      summary: { reason: 'cleanup' },
      showDetails: true,
    }),
    { title: 'forge: cleanup', body: 'Review the command in Synara.' }
  );
  assert.deepEqual(
    buildAgentApprovalNotificationText({ roomName: 'forge', summary: {}, showDetails: true }),
    { title: 'Approval Required: Dangerous Command', body: 'forge: Review a request in Synara.' }
  );
});

test('a Core-projected own decision reads as the decided state with its time', () => {
  const at = (ms: number) => `t${ms}`;
  assert.equal(
    describeAgentApprovalDecision({ decision: 'approve_once', decidedAt: 1_700_000_060_000 }, at),
    'Approved once at t1700000060000.'
  );
  assert.equal(
    describeAgentApprovalDecision({ decision: 'approve_session' }, at),
    'Approved for session.'
  );
  assert.equal(
    describeAgentApprovalDecision({ decision: 'approve_always' }, at),
    'Approved always.'
  );
  assert.equal(describeAgentApprovalDecision({ decision: 'deny', decidedAt: 0 }, at), 'Denied.');
});

test('upstream Hermes headings, reason label, timeout window, and offered actions are parsed', () => {
  const schedule =
    "⚠️ **Hermes wants to schedule a job**\n```\nname: daily\n```\nWhy it was flagged: cron creation\n\nIf you don't answer within 15 minutes the job will NOT be created.\n\nYou can also click the reaction to approve:\n✅ = approve once\n🌀 = approve for this session\n♾️ = approve always\n❎ = deny";
  const parsedSchedule = formatCoreAgentApprovalPrompt(schedule);
  assert.equal(parsedSchedule.title, 'Approval Required: Scheduled Job');
  assert.equal(parsedSchedule.body, 'cron creation');
  assert.equal(parsedSchedule.ttlMs, 15 * 60 * 1000);
  assert.deepEqual(parsedSchedule.offeredActions, [
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION,
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
    AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
  ]);

  const denyOnly = formatCoreAgentApprovalPrompt(
    '⚠️ **Hermes wants to run a command that needs your OK**\nPreview shortened (25000 characters) and the full command could not be shown here, so only Deny is offered.'
  );
  assert.deepEqual(denyOnly.offeredActions, [AGENT_APPROVAL_NOTIFICATION_ACTION_DENY]);
  assert.equal(denyOnly.ttlMs, AGENT_APPROVAL_TTL_MS);

  const smartDeny = formatCoreAgentApprovalPrompt(
    '⚠️ **Smart DENY — owner override for one operation:**\n```\nrm -rf /var/tmp/x\n```\nIf you don’t answer within 90 seconds it will NOT run.\n\n✅ = approve once\n🌀 = approve for this session\n♾️ = approve always\n❎ = deny'
  );
  assert.equal(smartDeny.title, 'Approval Required: Smart DENY Override');
  assert.equal(smartDeny.ttlMs, 90_000);
  assert.deepEqual(smartDeny.offeredActions, [
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
  ]);

  const paidVideo = formatCoreAgentApprovalPrompt(
    "⚠️ **Hermes wants to start a paid video**\n```\nmodel: veo\n```\nIf you don't answer within 10 minutes it will NOT run."
  );
  assert.equal(paidVideo.title, 'Approval Required: Paid Video');
  assert.equal(paidVideo.ttlMs, 10 * 60 * 1000);

  const matrixSmartDeny = formatCoreAgentApprovalPrompt(
    '⚠️ **Hermes wants to run a command that needs your OK**\n```\necho hi\n```\nSmart DENY: owner override applies to this one operation only.'
  );
  assert.equal(matrixSmartDeny.title, 'Approval Required: Smart DENY Override');

  const spoofedTtl = formatCoreAgentApprovalPrompt(
    "⚠️ **Hermes wants to run a command that needs your OK**\n```\necho 'will not finish within 2 hours'\n```"
  );
  assert.equal(spoofedTtl.ttlMs, AGENT_APPROVAL_TTL_MS);

  assert.deepEqual(
    planAgentApprovalNativeNotificationAction({
      actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION,
      context: {
        kind: AGENT_APPROVAL_NOTIFICATION_KIND,
        roomId: '!room:matrix.org',
        eventId: '$event:matrix.org',
      },
      eventResolved: true,
      isApprovalPrompt: true,
    }),
    {
      type: 'open-room',
      roomId: '!room:matrix.org',
      eventId: '$event:matrix.org',
      reason: 'approve-session-requires-in-app-action',
    }
  );
});
