import assert from 'node:assert/strict';
import test from 'node:test';
import { findReactionByKey, foldReactionKey, sameReactionKey } from '../reactionKey';

const HEART = '❤';
const HEART_EMOJI = '❤️';
const HEART_TEXT = '❤︎';

test('reaction keys that differ only by a presentation selector are the same reaction', () => {
  assert.notEqual(HEART, HEART_EMOJI);
  assert.equal(foldReactionKey(HEART_EMOJI), HEART);
  assert.equal(foldReactionKey(HEART_TEXT), HEART);
  assert.equal(foldReactionKey('👍'), '👍');
  assert.ok(sameReactionKey(HEART, HEART_EMOJI));
  assert.ok(sameReactionKey(HEART_TEXT, HEART_EMOJI));
  // Keycap one with and without U+FE0F.
  assert.ok(sameReactionKey('1️⃣', '1⃣'));
  assert.ok(!sameReactionKey(HEART, '👍'));
});

test('ZWJ sequences fold with a selector on any part; the joiner and skin tones stay', () => {
  const eye = '\u{1F441}‍\u{1F5E8}';
  for (const spelling of ['\u{1F441}️‍\u{1F5E8}️', '\u{1F441}️‍\u{1F5E8}', '\u{1F441}‍\u{1F5E8}️']) {
    assert.equal(foldReactionKey(spelling), eye);
  }
  // Heart on fire is not the heart, and a skin tone is another emoji.
  assert.ok(sameReactionKey('❤️‍\u{1F525}', '❤‍\u{1F525}'));
  assert.ok(!sameReactionKey('❤️‍\u{1F525}', HEART_EMOJI));
  assert.ok(!sameReactionKey('👍', '👍\u{1F3FD}'));
  assert.ok(!sameReactionKey('\u{1F469}‍⚕️', '\u{1F469}\u{1F3FD}‍⚕️'));
});

test('a picked key finds the pill that shows another spelling, exact match first', () => {
  const pills = [
    { key: '👍', own: false },
    { key: HEART_EMOJI, own: true },
  ];
  assert.equal(findReactionByKey(pills, HEART), pills[1]);
  assert.equal(findReactionByKey(pills, HEART_TEXT), pills[1]);
  assert.equal(findReactionByKey(pills, HEART_EMOJI), pills[1]);
  assert.equal(findReactionByKey(pills, '🎉'), undefined);
  // Rows from a core that did not merge still resolve to the exact pill.
  const unmerged = [{ key: HEART_EMOJI }, { key: HEART }];
  assert.equal(findReactionByKey(unmerged, HEART), unmerged[1]);
});
