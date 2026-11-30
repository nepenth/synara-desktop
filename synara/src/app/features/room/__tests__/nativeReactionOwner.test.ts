import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

import {
  decideAgentApprovalWithNativeOwner,
  ensureReactionWithNativeOwner,
  nativeReactionsForViewer,
  recordedApprovalDecision,
  redactReactionWithNativeOwner,
  toggleReactionWithNativeOwner,
  type NativeReactionMutationResult,
} from '../nativeReactionOwner';
import {
  subscribeApprovalDecisions,
  type ApprovalDecisionNotice,
} from '../../approvals/approvalDecisionEvents';

test('approval decisions route only through the Core authority command', async () => {
  const calls: Array<{ command: string; args?: Record<string, unknown> }> = [];
  const result = await decideAgentApprovalWithNativeOwner(
    {
      roomId: '!room:example.org',
      eventId: '$approval:example.org',
      actionId: 'agent-approval.approve-always',
    },
    async (command, args) => {
      calls.push({ command, args });
      return {
        available: true,
        value: {
          roomId: '!room:example.org',
          eventId: '$approval:example.org',
          status: 'applied',
          reaction: {
            roomId: '!room:example.org',
            targetEventId: '$approval:example.org',
            key: '♾️',
            mutation: 'added',
          },
        },
      };
    }
  );

  assert.equal(result.status, 'applied');
  assert.deepEqual(calls, [
    {
      command: 'matrix_agent_approval_decide',
      args: {
        roomId: '!room:example.org',
        eventId: '$approval:example.org',
        actionId: 'agent-approval.approve-always',
      },
    },
  ]);
});

test('an approval already decided elsewhere is never recorded as the clicked choice', async () => {
  const notices: ApprovalDecisionNotice[] = [];
  const unsubscribe = subscribeApprovalDecisions((notice) => notices.push(notice));
  const decide = (value: Record<string, unknown>) =>
    decideAgentApprovalWithNativeOwner(
      {
        roomId: '!room:example.org',
        eventId: '$approval:example.org',
        actionId: 'agent-approval.approve-once',
      },
      async () => ({
        available: true,
        value: {
          roomId: '!room:example.org',
          eventId: '$approval:example.org',
          ...value,
        } as never,
      })
    );
  try {
    // Denied on the phone, then "Approve once" on a lingering Mac banner.
    const result = await decide({ status: 'already_decided' });
    assert.equal(result.status, 'already_decided');
    assert.equal(notices.length, 1);
    assert.equal(notices[0].decision, undefined, 'the inbox falls back to Core state');
    assert.equal('decision' in notices[0], false);

    // Once Core reports the recorded decision, that is what the inbox shows.
    await decide({ status: 'already_decided', decision: 'deny' });
    assert.equal(notices[1].decision, 'deny');
    assert.equal('decidedAt' in notices[1], false);

    await decide({ status: 'applied' });
    assert.equal(notices[2].decision, 'approve_once');

    // Core's recorded time travels with the recorded decision.
    await decide({ status: 'already_decided', decision: 'deny', decidedAt: 1_700_000_000_000 });
    assert.equal(notices[3].decision, 'deny');
    assert.equal(notices[3].decidedAt, 1_700_000_000_000);
    // A time without a decision, or an invalid time, is not passed on.
    await decide({ status: 'already_decided', decidedAt: 1_700_000_000_000 });
    assert.equal('decidedAt' in notices[4], false);
    await decide({ status: 'already_decided', decision: 'deny', decidedAt: -1 });
    assert.equal('decidedAt' in notices[5], false);
  } finally {
    unsubscribe();
  }

  assert.equal(recordedApprovalDecision({ status: 'applied' }, 'agent-approval.deny'), 'deny');
  assert.equal(
    recordedApprovalDecision({ status: 'already_decided' }, 'agent-approval.deny'),
    undefined
  );
  assert.equal(
    recordedApprovalDecision(
      { status: 'already_decided', decision: 'approve_always' },
      'agent-approval.deny'
    ),
    'approve_always'
  );
  assert.equal(
    recordedApprovalDecision(
      { status: 'already_decided', decision: 'bogus' as never },
      'agent-approval.deny'
    ),
    undefined
  );
});

test('approval card cannot bypass Core through a generic reaction write', () => {
  const source = readFileSync(
    `${process.cwd()}/src/app/components/agent-approval/AgentApprovalCard.tsx`,
    'utf8'
  );
  assert.match(source, /decideAgentApprovalWithNativeOwner/);
  assert.doesNotMatch(source, /ensureReactionWithNativeOwner|matrix_reaction_ensure/);
});

function ok(result: NativeReactionMutationResult) {
  return async () => ({ available: true as const, value: result });
}

test('toggle routes only through matrix_timeline_reaction_toggle with no fallback', async () => {
  const calls: Array<{ command: string; args?: Record<string, unknown> }> = [];
  const result = await toggleReactionWithNativeOwner(
    {
      roomId: '!room:example.org',
      eventId: '$event:example.org',
      key: '✅',
      expectedOwn: true,
    },
    async (command, args) => {
      calls.push({ command, args });
      return {
        available: true,
        value: {
          roomId: '!room:example.org',
          targetEventId: '$event:example.org',
          key: '✅',
          mutation: 'added',
          readback: { key: '✅', count: 1, me: true, senders: [{ userId: '@me:example.org' }] },
        },
      };
    }
  );

  assert.equal(result.mutation, 'added');
  assert.deepEqual(calls, [
    {
      command: 'matrix_timeline_reaction_toggle',
      args: {
        roomId: '!room:example.org',
        eventId: '$event:example.org',
        key: '✅',
      },
    },
  ]);
});

test('ensure is a distinct idempotent command, never toggle', async () => {
  const calls: string[] = [];
  const result = await ensureReactionWithNativeOwner(
    { roomId: '!room:example.org', eventId: '$event:example.org', key: '👍' },
    async (command, args) => {
      calls.push(command);
      assert.deepEqual(args, {
        roomId: '!room:example.org',
        eventId: '$event:example.org',
        key: '👍',
      });
      return ok({
        roomId: '!room:example.org',
        targetEventId: '$event:example.org',
        key: '👍',
        mutation: 'already_present',
        readback: { key: '👍', count: 1, me: true, senders: [] },
      })();
    }
  );

  assert.equal(result.mutation, 'already_present');
  assert.deepEqual(calls, ['matrix_reaction_ensure']);
});

test('redact binds the selected annotation event id for the viewer path', async () => {
  const calls: Array<{ command: string; args?: Record<string, unknown> }> = [];
  const result = await redactReactionWithNativeOwner(
    {
      roomId: '!room:example.org',
      eventId: '$target:example.org',
      reactionEventId: '$annotation:example.org',
      key: '✅',
    },
    async (command, args) => {
      calls.push({ command, args });
      return ok({
        roomId: '!room:example.org',
        targetEventId: '$target:example.org',
        key: '✅',
        mutation: 'redacted',
      })();
    }
  );

  assert.equal(result.mutation, 'redacted');
  assert.deepEqual(calls, [
    {
      command: 'matrix_reaction_redact',
      args: {
        roomId: '!room:example.org',
        targetEventId: '$target:example.org',
        reactionEventId: '$annotation:example.org',
        key: '✅',
      },
    },
  ]);
});

test('native reaction command failure never invents a JS SDK fallback', async () => {
  await assert.rejects(
    toggleReactionWithNativeOwner(
      {
        roomId: '!room:example.org',
        eventId: '$event:example.org',
        key: '✅',
        expectedOwn: true,
      },
      async () => ({ available: false })
    ),
    /Native Matrix reactions are unavailable/
  );
  await assert.rejects(
    ensureReactionWithNativeOwner(
      { roomId: '!room:example.org', eventId: '$event:example.org', key: '✅' },
      async () => ({ available: true, value: undefined })
    ),
    /Native Matrix reactions are unavailable/
  );
});

test('reaction owners reject mismatched identity and mutation', async () => {
  const request = {
    roomId: '!room:example.org',
    eventId: '$event:example.org',
    key: '✅',
    expectedOwn: true,
  };
  const invalid: NativeReactionMutationResult[] = [
    {
      roomId: '!other:example.org',
      targetEventId: request.eventId,
      key: request.key,
      mutation: 'added',
      readback: { key: request.key, count: 1, me: true, senders: [] },
    },
    {
      roomId: request.roomId,
      targetEventId: '$other:example.org',
      key: request.key,
      mutation: 'added',
      readback: { key: request.key, count: 1, me: true, senders: [] },
    },
    {
      roomId: request.roomId,
      targetEventId: request.eventId,
      key: '👎',
      mutation: 'added',
      readback: { key: '👎', count: 1, me: true, senders: [] },
    },
    {
      roomId: request.roomId,
      targetEventId: request.eventId,
      key: request.key,
      mutation: 'redacted',
    },
  ];

  for (const value of invalid) {
    await assert.rejects(
      toggleReactionWithNativeOwner(request, async () => ({ available: true, value })),
      /readback did not match/
    );
  }
});

test('toggle accepts a committed mutation while immediate aggregation ownership is stale', async () => {
  const addRequest = {
    roomId: '!room:example.org',
    eventId: '$event:example.org',
    key: '✅',
    expectedOwn: true,
  };
  const added = await toggleReactionWithNativeOwner(addRequest, async () => ({
    available: true,
    value: {
      roomId: addRequest.roomId,
      targetEventId: addRequest.eventId,
      key: addRequest.key,
      mutation: 'added',
      readback: { key: addRequest.key, count: 1, me: false, senders: [] },
    },
  }));
  assert.equal(added.mutation, 'added');

  const removeRequest = { ...addRequest, expectedOwn: false };
  const removed = await toggleReactionWithNativeOwner(removeRequest, async () => ({
    available: true,
    value: {
      roomId: removeRequest.roomId,
      targetEventId: removeRequest.eventId,
      key: removeRequest.key,
      mutation: 'removed',
      readback: { key: removeRequest.key, count: 1, me: true, senders: [] },
    },
  }));
  assert.equal(removed.mutation, 'removed');
});

test('toggle accepts committed add without immediate readback but rejects the wrong mutation', async () => {
  const request = {
    roomId: '!room:example.org',
    eventId: '$event:example.org',
    key: '✅',
    expectedOwn: true,
  };
  const added = await toggleReactionWithNativeOwner(request, async () => ({
    available: true,
    value: {
      roomId: request.roomId,
      targetEventId: request.eventId,
      key: request.key,
      mutation: 'added',
    },
  }));
  assert.equal(added.mutation, 'added');

  await assert.rejects(
    toggleReactionWithNativeOwner(request, async () => ({
      available: true,
      value: {
        roomId: request.roomId,
        targetEventId: request.eventId,
        key: request.key,
        mutation: 'removed',
      },
    })),
    /readback did not match/
  );
});

test('nativeReactionsForViewer keeps recovered sender annotation ids', () => {
  assert.deepEqual(
    nativeReactionsForViewer([
      {
        key: '👍',
        count: 2,
        own: true,
        senders: [
          { userId: '@alice:example.org', reactionEventId: '$alice:example.org' },
          { userId: '@bob:example.org' },
        ],
      },
    ]),
    [
      {
        key: '👍',
        count: 2,
        me: true,
        senders: [
          { userId: '@alice:example.org', reactionEventId: '$alice:example.org' },
          { userId: '@bob:example.org' },
        ],
      },
    ]
  );
});

test('retained approval action carries its original generation to native SDK admission', async () => {
  const input = {
    roomId: '!shared:example.org',
    eventId: '$same',
    actionId: 'agent-approval.approve-once',
    notificationSessionGeneration: 7,
  };
  let installedGeneration = 7;
  const admitted: number[] = [];
  const invoke = async (_command: string, args?: Record<string, unknown>) => {
    assert.equal(args?.notificationSessionGeneration, 7);
    if (args?.notificationSessionGeneration !== installedGeneration)
      throw new Error('stale session');
    admitted.push(installedGeneration);
    return {
      available: true,
      value: { roomId: input.roomId, eventId: input.eventId, status: 'applied' as const },
    };
  };
  await decideAgentApprovalWithNativeOwner(input, invoke);
  installedGeneration = 8;
  await assert.rejects(decideAgentApprovalWithNativeOwner(input, invoke), /stale session/);
  assert.deepEqual(admitted, [7]);
});

test('toggle accepts the merged pill readback when the picked key is another spelling', async () => {
  // The emoji board picked the bare heart; the row shows one pill under the
  // U+FE0F spelling and this account owned it, so the toggle removes it.
  const request = {
    roomId: '!room:example.org',
    eventId: '$event:example.org',
    key: '\u2764',
    expectedOwn: false,
  };
  const removed = await toggleReactionWithNativeOwner(request, async () => ({
    available: true,
    value: {
      roomId: request.roomId,
      targetEventId: request.eventId,
      key: request.key,
      mutation: 'removed',
      readback: { key: '\u2764\uFE0F', count: 1, me: false, senders: [] },
    },
  }));
  assert.equal(removed.mutation, 'removed');

  // A readback for a different emoji is still refused.
  await assert.rejects(
    toggleReactionWithNativeOwner(request, async () => ({
      available: true,
      value: {
        roomId: request.roomId,
        targetEventId: request.eventId,
        key: request.key,
        mutation: 'removed',
        readback: { key: '👍', count: 1, me: false, senders: [] },
      },
    })),
    /did not match/
  );
});
