import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { keepEqualRoomList } from '../roomList';

test('an equal room list keeps the list already held', () => {
  const keep = keepEqualRoomList();
  const first = ['!a', '!b'];
  assert.equal(keep(first), first);
  // The joined-room ids changed elsewhere; this selection did not.
  assert.equal(keep(['!a', '!b']), first);
  const grown = ['!a', '!b', '!c'];
  assert.equal(keep(grown), grown);
  assert.equal(keep(['!a', '!b', '!c']), grown);
  // Order is part of the list.
  const reordered = ['!b', '!a', '!c'];
  assert.equal(keep(reordered), reordered);
  const empty: string[] = [];
  assert.equal(keep(empty), empty);
  assert.equal(keep([]), empty);
});

test('each snapshot starts a new list, so callers read the updated rooms through it', () => {
  // Two holders, as for two snapshots: equal contents, separate lists.
  const before = keepEqualRoomList()(['!a']);
  const after = keepEqualRoomList()(['!a']);
  assert.notEqual(before, after);
  assert.deepEqual(before, after);
});

test('selected rooms build no atom per snapshot', () => {
  const source = readFileSync('src/app/state/hooks/roomList.ts', 'utf8');
  assert.doesNotMatch(source, /selectAtom/);
  // The holder is renewed with the snapshot, the rooms atom and the selector.
  assert.match(source, /\[roomsAtom, selector, nativeSnapshot\]/);
});
