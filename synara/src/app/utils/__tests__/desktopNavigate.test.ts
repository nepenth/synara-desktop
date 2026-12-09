import assert from 'node:assert/strict';
import test from 'node:test';
import {
  applyNativeNavigateRoute,
  NATIVE_DESKTOP_NAVIGATE_EVENT,
  normalizeNativeNavigateRoute,
} from '../desktopNavigate';

test('normalizeNativeNavigateRoute accepts only internal app routes', () => {
  assert.equal(NATIVE_DESKTOP_NAVIGATE_EVENT, 'synara://navigate');
  assert.equal(normalizeNativeNavigateRoute('/settings/'), '/settings/');
  assert.equal(normalizeNativeNavigateRoute('#/inbox/later/'), '/inbox/later/');
  assert.equal(
    normalizeNativeNavigateRoute('  /room/!abc:example.org  '),
    '/room/!abc:example.org'
  );
  assert.equal(normalizeNativeNavigateRoute('//evil.example/path'), undefined);
  assert.equal(normalizeNativeNavigateRoute('https://evil.example/'), undefined);
  assert.equal(normalizeNativeNavigateRoute('javascript:alert(1)'), undefined);
  assert.equal(normalizeNativeNavigateRoute(''), undefined);
  assert.equal(normalizeNativeNavigateRoute(null), undefined);
});

test('applyNativeNavigateRoute updates location.hash for valid routes only', () => {
  const loc = { hash: '#/home/' };
  assert.equal(applyNativeNavigateRoute('/inbox/notifications/', loc), true);
  assert.equal(loc.hash, '#/inbox/notifications/');
  assert.equal(applyNativeNavigateRoute('https://evil.example', loc), false);
  assert.equal(loc.hash, '#/inbox/notifications/');
});
