import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeSecureHomeserverUrl } from '../cs-api';

test('normalizeSecureHomeserverUrl rejects remote plaintext homeservers', () => {
  assert.equal(normalizeSecureHomeserverUrl('http://matrix.example.org'), undefined);
  assert.equal(normalizeSecureHomeserverUrl('https://user:pass@matrix.example.org'), undefined);
  assert.equal(normalizeSecureHomeserverUrl('https://matrix.example.org/?a=1'), undefined);
  assert.equal(normalizeSecureHomeserverUrl('https://matrix.example.org/#frag'), undefined);
  assert.equal(normalizeSecureHomeserverUrl('javascript:alert(1)'), undefined);
});

test('normalizeSecureHomeserverUrl accepts HTTPS and loopback HTTP only', () => {
  assert.equal(
    normalizeSecureHomeserverUrl('https://matrix.example.org/'),
    'https://matrix.example.org'
  );
  assert.equal(normalizeSecureHomeserverUrl('http://127.0.0.1:8008/'), 'http://127.0.0.1:8008');
  assert.equal(normalizeSecureHomeserverUrl('http://localhost:8008'), 'http://localhost:8008');
  assert.equal(normalizeSecureHomeserverUrl('http://[::1]:8008/'), 'http://[::1]:8008');
});

test('well-known types accept either rtc_foci key and non-livekit transports', () => {
  const msc4143: import('../cs-api').AutoDiscoveryInfo = {
    'm.homeserver': { base_url: 'https://matrix.example.org' },
    'org.matrix.msc4143.rtc_foci': [
      { type: 'livekit', livekit_service_url: 'https://livekit.example.org' },
      { type: 'local.custom.sfu' },
    ],
  };
  const stable: import('../cs-api').AutoDiscoveryInfo = {
    'm.homeserver': { base_url: 'https://matrix.example.org' },
    'm.rtc_foci': [{ type: 'livekit', livekit_service_url: 'https://livekit.example.org' }],
  };
  assert.equal(msc4143['org.matrix.msc4143.rtc_foci']?.[0]?.type, 'livekit');
  assert.equal(msc4143['org.matrix.msc4143.rtc_foci']?.[1]?.type, 'local.custom.sfu');
  assert.equal(stable['m.rtc_foci']?.[0]?.type, 'livekit');
  assert.equal('m.rtc_foci' in msc4143 && 'org.matrix.msc4143.rtc_foci' in stable, false);
});
