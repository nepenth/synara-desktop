import assert from 'node:assert/strict';
import test from 'node:test';
import { NativeLoginFlowsError } from '../login/nativeLoginFlows';
import { resolveAuthServer, type AuthServerResolutionDeps } from '../authServerResolution';

const deps = (overrides: Partial<AuthServerResolutionDeps> = {}): AuthServerResolutionDeps => ({
  resolveHomeserver: async (server) => ({
    homeserverUrl: `https://${server}`,
    specVersions: ['v1.12'],
    loginFlows: { flows: [{ kind: 'password', matrixType: 'm.login.password' }] },
    nativeSlidingSync: true,
  }),
  ...overrides,
});

test('resolves discovery, versions and login flows in one native Core step', async () => {
  const result = await resolveAuthServer('matrix.example.test', deps());
  assert.equal(result.ok, true);
  if (!result.ok) return;
  assert.equal(result.resolved.serverName, 'matrix.example.test');
  assert.equal(
    result.resolved.autoDiscoveryInfo['m.homeserver'].base_url,
    'https://matrix.example.test'
  );
  assert.deepEqual(result.resolved.specVersions.versions, ['v1.12']);
  assert.equal(result.resolved.authFlows.loginFlows.flows[0].kind, 'password');
});

test('each failing native resolution category reports a short, distinct message', async () => {
  const invalid = await resolveAuthServer(
    'bad host',
    deps({
      resolveHomeserver: async () => {
        throw new NativeLoginFlowsError('InvalidRequest', 'invalid');
      },
    })
  );
  assert.deepEqual(invalid, {
    ok: false,
    message: 'bad host has an invalid homeserver address.',
  });

  const down = await resolveAuthServer(
    'down.test',
    deps({
      resolveHomeserver: async () => {
        throw new NativeLoginFlowsError('InvalidServer', 'offline');
      },
    })
  );
  assert.deepEqual(down, { ok: false, message: "down.test isn't responding right now." });

  const rateLimited = await resolveAuthServer(
    'busy.test',
    deps({
      resolveHomeserver: async () => {
        throw new NativeLoginFlowsError('RateLimited', '429');
      },
    })
  );
  assert.deepEqual(rateLimited, {
    ok: false,
    message: 'busy.test is rate-limiting requests right now.',
  });

  const unknown = await resolveAuthServer(
    'flows.test',
    deps({
      resolveHomeserver: async () => {
        throw new Error('ipc');
      },
    })
  );
  assert.deepEqual(unknown, {
    ok: false,
    message: "Couldn't load sign-in options from flows.test.",
  });
});

test('propagates OAuth 2.0 / MAS metadata even when legacy password login flows are empty', async () => {
  const result = await resolveAuthServer(
    'matrix.org',
    deps({
      resolveHomeserver: async () => ({
        homeserverUrl: 'https://matrix-client.matrix.org',
        specVersions: ['v1.15'],
        loginFlows: { flows: [] },
        nativeSlidingSync: true,
        oauth: {
          issuer: 'https://account.matrix.org/',
          accountManagementUri: 'https://account.matrix.org/account/',
          supportsDynamicRegistration: true,
        },
      }),
    })
  );
  assert.equal(result.ok, true);
  if (!result.ok) return;
  assert.deepEqual(result.resolved.authFlows.loginFlows.flows, []);
  assert.deepEqual(result.resolved.authFlows.oauth, {
    issuer: 'https://account.matrix.org/',
    accountManagementUri: 'https://account.matrix.org/account/',
    supportsDynamicRegistration: true,
  });
});
