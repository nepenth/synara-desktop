import assert from 'node:assert/strict';
import test from 'node:test';
import {
  WindowSizeClass,
  getWindowSizeClass,
  getZoomedWindowSizeClass,
} from '../useWindowSizeClass';

test('getWindowSizeClass maps ADR 0006 five canonical window breakpoints', () => {
  assert.equal(getWindowSizeClass(390), WindowSizeClass.Compact);
  assert.equal(getWindowSizeClass(599), WindowSizeClass.Compact);
  assert.equal(getWindowSizeClass(600), WindowSizeClass.Medium);
  assert.equal(getWindowSizeClass(839), WindowSizeClass.Medium);
  assert.equal(getWindowSizeClass(840), WindowSizeClass.Expanded);
  assert.equal(getWindowSizeClass(1199), WindowSizeClass.Expanded);
  assert.equal(getWindowSizeClass(1200), WindowSizeClass.Large);
  assert.equal(getWindowSizeClass(1599), WindowSizeClass.Large);
  assert.equal(getWindowSizeClass(1600), WindowSizeClass.ExtraLarge);
  assert.equal(getWindowSizeClass(1920), WindowSizeClass.ExtraLarge);
});

test('getZoomedWindowSizeClass scales down effective width at 200% zoom', () => {
  assert.equal(getZoomedWindowSizeClass(1440, 2), WindowSizeClass.Medium);
  assert.equal(getZoomedWindowSizeClass(1100, 2), WindowSizeClass.Compact);
  assert.equal(getZoomedWindowSizeClass(1440, 1), WindowSizeClass.Large);
  assert.equal(getZoomedWindowSizeClass(1440, 0), WindowSizeClass.Large);
});
