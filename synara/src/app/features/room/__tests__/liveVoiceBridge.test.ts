import test from 'node:test';
import assert from 'node:assert/strict';
import { formatDelegationMatrixMessage } from '../liveVoiceBridge';

test('formatDelegationMatrixMessage preserves task text verbatim', () => {
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'task',
      text: '  Check cluster disk usage and summarize any warnings.  ',
    }),
    'Check cluster disk usage and summarize any warnings.'
  );
});

test('formatDelegationMatrixMessage prefixes interrupt and cancel intents clearly', () => {
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'interrupt',
      text: 'Only inspect node two instead.',
    }),
    '[Voice update] Only inspect node two instead.'
  );
  assert.equal(
    formatDelegationMatrixMessage({
      roomId: '!room:example.org',
      kind: 'cancel',
      text: '',
    }),
    '[Voice cancel] Stop the current task.'
  );
});
