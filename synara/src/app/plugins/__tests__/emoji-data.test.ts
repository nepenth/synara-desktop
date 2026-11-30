import assert from 'node:assert/strict';
import test from 'node:test';
import { emojis, findEmojiByUnicode, getShortcodeForEmoji } from '../emoji';
import { nextRecentEmoji } from '../recent-emoji';
import { getEmoticonSearchStr } from '../utils';
import { foldReactionKey } from '../../utils/reactionKey';

// Guards the shape of the emojibase data the picker, search and reactions
// rely on. emojibase 18 dropped a redundant U+FE0F from 152 emoji ("👍️"
// became "👍"); everything that matches emoji must survive such a change.

test('every picker emoji has the fields the board, search and autocomplete read', () => {
  assert.ok(emojis.length > 1900, `${emojis.length} emoji`);
  for (const emoji of emojis) {
    assert.equal(typeof emoji.unicode, 'string');
    assert.ok(emoji.unicode.length > 0);
    assert.equal(typeof emoji.hexcode, 'string');
    assert.equal(typeof emoji.label, 'string');
    assert.equal(typeof emoji.shortcode, 'string');
    assert.ok(emoji.shortcode.length > 0, emoji.label);
    // Search reads `:shortcode:`, the label and, when present, the aliases.
    if (emoji.shortcodes !== undefined) assert.ok(Array.isArray(emoji.shortcodes), emoji.label);
    const search = getEmoticonSearchStr(emoji, '');
    assert.ok(Array.isArray(search) && search.includes(`:${emoji.shortcode}:`), emoji.label);
    assert.ok(search.includes(emoji.label), emoji.label);
    if (emoji.tags !== undefined) assert.ok(Array.isArray(emoji.tags), emoji.label);
    for (const skin of emoji.skins ?? []) {
      assert.equal(typeof skin.unicode, 'string');
      assert.equal(typeof skin.hexcode, 'string');
    }
  }
});

test('no two picker emoji are the same reaction once presentation selectors are folded', () => {
  const seen = new Map<string, string>();
  for (const emoji of emojis) {
    const folded = foldReactionKey(emoji.unicode);
    assert.equal(seen.get(folded), undefined, `${emoji.label} collides with ${seen.get(folded)}`);
    seen.set(folded, emoji.label);
  }
});

test('an emoji is found under every presentation-selector spelling', () => {
  const thumbsUp = findEmojiByUnicode('\u{1F44D}');
  assert.equal(thumbsUp?.label, 'thumbs up');
  // emojibase 17 wrote thumbs up with a redundant U+FE0F; recent-emoji
  // entries stored then must still resolve.
  assert.equal(findEmojiByUnicode('\u{1F44D}️'), thumbsUp);
  const heart = findEmojiByUnicode('❤️');
  assert.equal(heart?.label, 'red heart');
  assert.equal(findEmojiByUnicode('❤'), heart);
  assert.equal(findEmojiByUnicode('❤︎'), heart);
  // A skin tone is its own reaction, not the base emoji.
  assert.equal(findEmojiByUnicode('\u{1F44D}\u{1F3FD}'), undefined);
  assert.equal(findEmojiByUnicode('not an emoji'), undefined);
});

test('search finds thumbs up and the heart by shortcode alias and label', () => {
  const thumbsUp = findEmojiByUnicode('\u{1F44D}');
  assert.ok(thumbsUp);
  const thumbsUpSearch = getEmoticonSearchStr(thumbsUp, '');
  assert.ok(Array.isArray(thumbsUpSearch));
  assert.ok(thumbsUpSearch.includes('thumbs up'));
  assert.ok(thumbsUpSearch.some((entry) => /thumbsup|\+1/.test(entry)));
  const heart = findEmojiByUnicode('\u2764');
  assert.ok(heart);
  assert.deepEqual([...getEmoticonSearchStr(heart, '')].slice(0, 2), [':heart:', 'red heart']);
});

test('a use recorded with the new spelling counts on the entry stored with the old one', () => {
  assert.deepEqual(nextRecentEmoji([['\u{1F44D}️', 4]], '\u{1F44D}'), [['\u{1F44D}️', 5]]);
});

test('reaction shortcodes resolve for single emoji, sequences, keycaps and skin tones', () => {
  assert.equal(getShortcodeForEmoji('❤️'), 'heart');
  assert.equal(getShortcodeForEmoji('❤'), 'heart');
  assert.equal(getShortcodeForEmoji('\u{1F44D}️'), getShortcodeForEmoji('\u{1F44D}'));
  // Sequences keep their joiner; a selector on any part does not matter.
  assert.equal(getShortcodeForEmoji('❤️‍\u{1F525}'), 'heart_on_fire');
  assert.equal(getShortcodeForEmoji('❤‍\u{1F525}'), 'heart_on_fire');
  assert.equal(getShortcodeForEmoji('1️⃣'), 'one');
  assert.equal(getShortcodeForEmoji('1⃣'), 'one');
  assert.equal(getShortcodeForEmoji('\u{1F44B}\u{1F3FB}'), 'wave_tone1');
  assert.equal(getShortcodeForEmoji('custom text'), undefined);
  for (const emoji of emojis) {
    assert.equal(getShortcodeForEmoji(emoji.unicode), emoji.shortcode, emoji.label);
  }
});
