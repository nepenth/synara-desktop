import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { isListNearViewport } from '../useSharedScrollVirtualizer';

// A 720px viewport scrolled to 1000, with the room list's reach of 10 rows of 32px.
const near = (listStart: number, listSize: number) =>
  isListNearViewport(listStart, listSize, 1000, 720, 320);

test('a list in or partly in the viewport is near', () => {
  assert.equal(near(1000, 320), true);
  assert.equal(near(900, 200), true);
  assert.equal(near(1700, 5000), true);
  // Larger than the viewport on both sides.
  assert.equal(near(0, 10000), true);
});

test('a list within the overscan of either edge is near, and one beyond it is not', () => {
  // Below: the viewport ends at 1720, the reach at 2040.
  assert.equal(near(2039, 320), true);
  assert.equal(near(2040, 320), false);
  assert.equal(near(12000, 320), false);
  // Above: the reach starts at 680.
  assert.equal(near(300, 381), true);
  assert.equal(near(300, 380), false);
  assert.equal(near(0, 96), false);
});

test('an empty list is placed like any other', () => {
  assert.equal(near(1200, 0), true);
  assert.equal(near(5000, 0), false);
});

test('the shared virtualizer mounts no rows for a far list and keeps measuring rows', () => {
  const hook = readFileSync('src/app/hooks/useSharedScrollVirtualizer.ts', 'utf8');
  assert.match(hook, /rangeExtractor: near \? defaultRangeExtractor : NO_ROWS/);
  // Rows have a minimum height in rem and follow the page zoom, so each is
  // still measured; a fixed 32px would misplace rows at other zoom levels.
  const section = readFileSync('src/app/features/room-nav/VirtualRoomSection.tsx', 'utf8');
  assert.match(section, /ref=\{virtualizer\.measureElement\}/);
  const row = readFileSync('src/app/features/room-nav/styles.css.ts', 'utf8');
  assert.match(row, /RoomSurface = style\(\{\s*minHeight: toRem\(32\)/);
});
