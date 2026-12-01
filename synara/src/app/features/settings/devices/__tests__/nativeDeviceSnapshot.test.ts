import assert from 'node:assert/strict';
import test from 'node:test';

import {
  parseNativeDeviceSnapshot,
  nativeDeviceTrustLabel,
  nativeDeviceIsNotVerified,
  nativeDeviceOffersVerification,
  nativeDeviceRowLabel,
  nativeDeviceRowTrust,
  nativeDeviceTrustDetail,
  isNativeDeviceSelectableForLogout,
  type NativeDevice,
  type NativeDeviceSnapshot,
} from '../nativeDevices';

test('device snapshot parser accepts additive trust fields and aliases unsupported', () => {
  const snapshot = parseNativeDeviceSnapshot({
    sessionGeneration: 7,
    ownVerification: 'verified',
    hasDevicesToVerifyAgainst: true,
    devices: [
      {
        deviceId: 'CURRENT',
        displayName: 'This Mac',
        lastSeenIp: '192.0.2.1',
        lastSeenTs: 1,
        trust: 'verified',
        isCurrent: true,
        isCrossSignedByOwner: true,
        firstSeenTs: 1,
        ed25519Fingerprint: 'ABCD EFGH',
      },
      {
        deviceId: 'OLD',
        trust: 'unsupported',
        isCurrent: false,
      },
      {
        deviceId: 'SAS',
        trust: 'verified_locally_only',
        isCurrent: false,
      },
      {
        deviceId: 'CERT',
        trust: 'verified_by_certificate',
        isCurrent: false,
      },
    ],
  });
  assert.ok(snapshot);
  assert.equal(snapshot.devices[0]?.ed25519Fingerprint, 'ABCD EFGH');
  assert.equal(snapshot.devices[0]?.isCrossSignedByOwner, true);
  assert.equal(snapshot.devices[1]?.trust, 'no_encryption');
  assert.equal(snapshot.devices[2]?.trust, 'verified_locally_only');
  assert.equal(snapshot.devices[3]?.trust, 'verified_by_certificate');
});

test('device trust labels distinguish backup devices from unencrypted sessions', () => {
  assert.equal(nativeDeviceTrustLabel('verified'), 'Verified');
  // Verified is cross-signed only; codes matched on one device sign nothing.
  assert.equal(nativeDeviceTrustLabel('verified_locally_only'), 'Not verified');
  assert.equal(nativeDeviceTrustLabel('verified_by_certificate'), 'Verified (certificate)');
  assert.equal(nativeDeviceTrustLabel('unverified'), 'Unverified');
  assert.equal(nativeDeviceTrustLabel('dehydrated'), 'Backup device');
  assert.equal(nativeDeviceTrustLabel('no_encryption'), 'Not encrypted');
});

test('backup devices are excluded from password logout selection', () => {
  assert.equal(
    isNativeDeviceSelectableForLogout({
      deviceId: 'PHONE',
      trust: 'unverified',
      isCurrent: false,
    }),
    true
  );
  assert.equal(
    isNativeDeviceSelectableForLogout({
      deviceId: 'BACKUP',
      trust: 'dehydrated',
      isCurrent: false,
    }),
    false
  );
  assert.equal(
    isNativeDeviceSelectableForLogout({
      deviceId: 'CURRENT',
      trust: 'verified',
      isCurrent: true,
    }),
    false
  );
});

test('device snapshot parser stays tolerant of missing optional fields', () => {
  const snapshot = parseNativeDeviceSnapshot({
    sessionGeneration: 3,
    ownVerification: 'unverified',
    hasDevicesToVerifyAgainst: null,
    devices: [{ deviceId: 'ONLY', trust: 'unverified', isCurrent: true }],
  });
  assert.deepEqual(snapshot, {
    sessionGeneration: 3,
    ownVerification: 'unverified',
    hasDevicesToVerifyAgainst: null,
    devices: [{ deviceId: 'ONLY', trust: 'unverified', isCurrent: true }],
  } satisfies NativeDeviceSnapshot);
});

test('device snapshot parser rejects unbounded and hostile strings', () => {
  assert.equal(
    parseNativeDeviceSnapshot({
      sessionGeneration: 3,
      ownVerification: 'verified',
      hasDevicesToVerifyAgainst: false,
      devices: [{ deviceId: 'X'.repeat(300), trust: 'verified', isCurrent: true }],
    }),
    undefined
  );

  const snapshot = parseNativeDeviceSnapshot({
    sessionGeneration: 3,
    ownVerification: 'unverified',
    hasDevicesToVerifyAgainst: false,
    devices: [
      {
        deviceId: 'ONLY',
        trust: 'unverified',
        isCurrent: true,
        displayName: 'n'.repeat(300),
        lastSeenIp: '1'.repeat(80),
        ed25519Fingerprint: '<script>alert(1)</script>',
      },
    ],
  });
  assert.ok(snapshot);
  assert.equal(snapshot.devices[0]?.displayName, undefined);
  assert.equal(snapshot.devices[0]?.lastSeenIp, undefined);
  assert.equal(snapshot.devices[0]?.ed25519Fingerprint, undefined);
});

test('device snapshot parser rejects malformed trust and missing identity', () => {
  assert.equal(
    parseNativeDeviceSnapshot({
      sessionGeneration: 3,
      ownVerification: 'verified',
      hasDevicesToVerifyAgainst: false,
      devices: [{ deviceId: 'X', trust: 'mystery', isCurrent: false }],
    }),
    undefined
  );
  assert.equal(
    parseNativeDeviceSnapshot({
      sessionGeneration: 3,
      ownVerification: 'verified',
      hasDevicesToVerifyAgainst: false,
      devices: [{ trust: 'verified', isCurrent: true }],
    }),
    undefined
  );
});

test('the current row follows the own verification, never its local self-trust', () => {
  const current: NativeDevice = {
    deviceId: 'PHONE',
    trust: 'verified_locally_only',
    isCurrent: true,
  };
  assert.equal(nativeDeviceRowTrust(current, 'unverified'), 'unverified');
  assert.equal(nativeDeviceRowTrust(current, 'verified'), 'verified');
  assert.equal(nativeDeviceRowTrust(current, 'unknown'), 'unverified');
  assert.equal(nativeDeviceRowTrust({ ...current, trust: 'verified' }, 'unknown'), 'verified');
  assert.equal(
    nativeDeviceTrustDetail(current, nativeDeviceRowTrust(current, 'unverified')),
    undefined
  );
  const other: NativeDevice = { deviceId: 'MAC', trust: 'verified_locally_only', isCurrent: false };
  assert.equal(nativeDeviceRowTrust(other, 'verified'), 'verified_locally_only');
});

test('locally matched and stale sessions read Not verified, count as not verified, and explain why', () => {
  const local: NativeDevice = { deviceId: 'MAC', trust: 'verified_locally_only', isCurrent: false };
  const signed: NativeDevice = {
    deviceId: 'TABLET',
    trust: 'verified',
    isCurrent: false,
    isCrossSignedByOwner: true,
  };
  const stale: NativeDevice = {
    deviceId: 'OLDPHONE',
    trust: 'unverified',
    isCurrent: false,
    staleSignature: true,
  };
  assert.equal(nativeDeviceRowLabel(local, local.trust), 'Not verified');
  assert.equal(
    nativeDeviceTrustDetail(local, local.trust),
    'Codes matched on this device, but this session is not signed by your identity.'
  );
  assert.equal(nativeDeviceRowLabel(signed, signed.trust), 'Verified');
  assert.equal(nativeDeviceTrustDetail(signed, signed.trust), undefined);
  assert.equal(nativeDeviceRowLabel(stale, stale.trust), 'Not verified');
  assert.equal(
    nativeDeviceTrustDetail(stale, stale.trust),
    'Your homeserver holds an outdated signature for this session. Sign it out and sign in again there.'
  );
  assert.equal(
    nativeDeviceTrustDetail({ ...stale, isCurrent: true }, 'unverified'),
    "This session can't be verified. Your homeserver holds an outdated signature for it. Sign out and sign in again to create a new session."
  );
  assert.deepEqual(
    [local, signed, stale].filter(nativeDeviceIsNotVerified).map((device) => device.deviceId),
    ['MAC', 'OLDPHONE']
  );
  // Verify helps a locally matched session; it cannot fix a stale signature.
  assert.equal(nativeDeviceOffersVerification(local), true);
  assert.equal(nativeDeviceOffersVerification({ ...local, trust: 'unverified' }), true);
  assert.equal(nativeDeviceOffersVerification(stale), false);
  assert.equal(nativeDeviceOffersVerification(signed), false);
});

test('device snapshot parser reads the stale-signature fields and drops unknown details', () => {
  const snapshot = parseNativeDeviceSnapshot({
    sessionGeneration: 4,
    ownVerification: 'unverified',
    hasDevicesToVerifyAgainst: true,
    ownVerificationDetail: 'stale_signature',
    devices: [
      { deviceId: 'PHONE', trust: 'verified_locally_only', isCurrent: true, staleSignature: true },
      { deviceId: 'MAC', trust: 'verified', isCurrent: false, staleSignature: false },
    ],
  });
  assert.ok(snapshot);
  assert.equal(snapshot.ownVerificationDetail, 'stale_signature');
  assert.equal(snapshot.devices[0]?.staleSignature, true);
  assert.equal('staleSignature' in (snapshot.devices[1] ?? {}), false);
  const repair = parseNativeDeviceSnapshot({
    sessionGeneration: 4,
    ownVerification: 'unverified',
    hasDevicesToVerifyAgainst: true,
    ownVerificationDetail: 'repair_failed',
    devices: [],
  });
  assert.equal(repair?.ownVerificationDetail, 'repair_failed');
  for (const [ownVerification, detail] of [
    ['unverified', 'none'],
    ['unverified', 'mystery'],
    ['verified', 'stale_signature'],
  ] as const) {
    const parsed = parseNativeDeviceSnapshot({
      sessionGeneration: 4,
      ownVerification,
      hasDevicesToVerifyAgainst: true,
      ownVerificationDetail: detail,
      devices: [],
    });
    assert.ok(parsed);
    assert.equal(parsed.ownVerificationDetail, undefined);
  }
});
