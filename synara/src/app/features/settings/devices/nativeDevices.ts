import { invokeDesktopWithAvailability, listen } from '../../../utils/desktop';
import type {
  NativeDeviceDeleteChallenge,
  NativeDeviceTrust,
  NativeOwnDeviceVerification,
  NativeOwnVerificationDetail,
} from '../../matrix-dto/generated';
export type {
  NativeDeviceDeleteAuthentication,
  NativeDeviceDeleteChallenge,
  NativeDeviceTrust,
  NativeOwnDeviceVerification,
  NativeOwnVerificationDetail,
} from '../../matrix-dto/generated';

// Minimum spacing between refreshes one subscriber runs for device signals.
export const NATIVE_DEVICE_UPDATE_COALESCE_MS = 1000;

// The shared native owner observes device lists, verification, recovery and
// backup state. Signals invalidate status reads; they never carry secrets.
// Each subscriber hears the first signal at once; further signals within
// NATIVE_DEVICE_UPDATE_COALESCE_MS collapse into one trailing call, so a
// burst (or a status read that re-triggers the owner) costs at most one read
// per window. A new session generation is always delivered at once.
export const subscribeNativeDeviceUpdates = (
  onUpdate: (sessionGeneration: number) => void,
  coalesceMs: number = NATIVE_DEVICE_UPDATE_COALESCE_MS
): (() => void) => {
  let disposed = false;
  let unlisten: (() => void | Promise<void>) | undefined;
  let lastDeliveredAt = Number.NEGATIVE_INFINITY;
  let lastGeneration: number | undefined;
  let pendingGeneration: number | undefined;
  let trailing: ReturnType<typeof setTimeout> | undefined;
  const deliver = (sessionGeneration: number) => {
    lastDeliveredAt = Date.now();
    lastGeneration = sessionGeneration;
    onUpdate(sessionGeneration);
  };
  const receive = (sessionGeneration: number) => {
    const wait = lastDeliveredAt + coalesceMs - Date.now();
    if (sessionGeneration !== lastGeneration || (wait <= 0 && trailing === undefined)) {
      if (trailing !== undefined) clearTimeout(trailing);
      trailing = undefined;
      pendingGeneration = undefined;
      deliver(sessionGeneration);
      return;
    }
    pendingGeneration = sessionGeneration;
    trailing ??= setTimeout(
      () => {
        trailing = undefined;
        const generation = pendingGeneration;
        pendingGeneration = undefined;
        if (!disposed && generation !== undefined) deliver(generation);
      },
      Math.max(wait, 0)
    );
  };
  void listen<{ sessionGeneration: number }>('matrix-device-list-updated', (event) => {
    if (!disposed) receive(event.payload.sessionGeneration);
  })
    .then((cleanup) => {
      if (disposed) void cleanup?.();
      else unlisten = cleanup;
    })
    .catch(() => undefined);
  return () => {
    disposed = true;
    if (trailing !== undefined) clearTimeout(trailing);
    trailing = undefined;
    void unlisten?.();
  };
};

export type VerificationStatus = NativeOwnDeviceVerification;

export type NativeDevice = {
  deviceId: string;
  displayName?: string;
  lastSeenIp?: string;
  lastSeenTs?: number;
  trust: NativeDeviceTrust;
  isCurrent: boolean;
  isCrossSignedByOwner?: boolean;
  firstSeenTs?: number;
  ed25519Fingerprint?: string;
  /** Set only when true: the homeserver holds a signature on this session that
   * does not verify and cannot be replaced. */
  staleSignature?: boolean;
};

export type NativeDeviceSnapshot = {
  sessionGeneration: number;
  ownVerification: NativeOwnDeviceVerification;
  hasDevicesToVerifyAgainst: boolean | null;
  /** Set only when there is something to say (absent means `none`). */
  ownVerificationDetail?: Exclude<NativeOwnVerificationDetail, 'none'>;
  devices: NativeDevice[];
};

export type NativeDeviceDeleteResult =
  | { outcome: 'complete'; snapshot: NativeDeviceSnapshot }
  | { outcome: 'authentication_required'; challenge: NativeDeviceDeleteChallenge };

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

const isSafeCounter = (value: unknown): value is number =>
  typeof value === 'number' && Number.isSafeInteger(value) && value > 0;

const MAX_DEVICE_ID_CHARS = 255;
const MAX_DISPLAY_NAME_CHARS = 256;
const MAX_LAST_SEEN_IP_CHARS = 64;
const MAX_FINGERPRINT_CHARS = 64;

const optionalBoundedString = (value: unknown, maxChars: number): string | undefined => {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'string') return undefined;
  const trimmed = value.trim();
  if (trimmed.length === 0 || [...trimmed].length > maxChars) return undefined;
  return trimmed;
};

const optionalTimestamp = (value: unknown): number | undefined => {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) return undefined;
  return value;
};

const parseTrust = (value: unknown): NativeDeviceTrust | undefined => {
  if (value === 'verified' || value === 'unverified' || value === 'dehydrated') return value;
  if (value === 'verified_locally_only' || value === 'verified_by_certificate') return value;
  if (value === 'no_encryption' || value === 'unsupported') return 'no_encryption';
  return undefined;
};

// Verified means cross-signed: the account identity signed the session, so
// every device can rely on it (the SDK's meaning). Codes compared on this
// device alone (`verified_locally_only`) sign nothing and nobody else sees it.
export const nativeDeviceTrustLabel = (trust: NativeDeviceTrust): string => {
  if (trust === 'verified') return 'Verified';
  if (trust === 'verified_by_certificate') return 'Verified (certificate)';
  if (trust === 'verified_locally_only') return 'Not verified';
  if (trust === 'unverified') return 'Unverified';
  if (trust === 'dehydrated') return 'Backup device';
  return 'Not encrypted';
};

export const NATIVE_DEVICE_TRUST_COPY = {
  notVerified: 'Not verified',
  signedByIdentity: 'Signed by your identity',
  verifiedLocallyOnly:
    'Codes matched on this device, but this session is not signed by your identity.',
  otherStaleSignature:
    'Your homeserver holds an outdated signature for this session. Sign it out and sign in again there.',
  ownStaleSignatureTitle: "This session can't be verified",
  ownStaleSignature:
    'Your homeserver holds an outdated signature for it. Sign out and sign in again to create a new session.',
  ownRepairFailed:
    "This session holds your account's keys but could not finish verifying itself. It will try again; check your connection.",
} as const;

/** The full stale-signature sentence for this session, as one line. */
export const ownStaleSignatureMessage = (): string =>
  `${NATIVE_DEVICE_TRUST_COPY.ownStaleSignatureTitle}. ${NATIVE_DEVICE_TRUST_COPY.ownStaleSignature}`;

/**
 * The trust a row shows. A device always trusts itself locally, so the current
 * row follows the snapshot's own verification (what Security shows), never
 * its local trust.
 */
export const nativeDeviceRowTrust = (
  device: NativeDevice,
  ownVerification?: NativeOwnDeviceVerification
): NativeDeviceTrust => {
  if (!device.isCurrent) return device.trust;
  if (device.trust === 'no_encryption' || device.trust === 'dehydrated') return device.trust;
  if (ownVerification === 'verified') return 'verified';
  if (ownVerification === 'unverified') return 'unverified';
  return device.trust === 'verified' ? 'verified' : 'unverified';
};

/** Not verified for counts and warnings: unverified, matched only locally, or stale. */
export const nativeDeviceIsNotVerified = (device: NativeDevice): boolean =>
  device.staleSignature === true ||
  device.trust === 'unverified' ||
  device.trust === 'verified_locally_only';

/** Another session the Verify action can help. A stale one cannot be fixed by verifying. */
export const nativeDeviceOffersVerification = (device: NativeDevice): boolean =>
  !device.isCurrent && device.staleSignature !== true && nativeDeviceIsNotVerified(device);

/** Chip label for a row; a stale signature reads "Not verified". */
export const nativeDeviceRowLabel = (device: NativeDevice, trust: NativeDeviceTrust): string =>
  device.staleSignature === true
    ? NATIVE_DEVICE_TRUST_COPY.notVerified
    : nativeDeviceTrustLabel(trust);

/** The line under a row's label that explains "Not verified", if any. */
export const nativeDeviceTrustDetail = (
  device: NativeDevice,
  trust: NativeDeviceTrust
): string | undefined => {
  if (device.staleSignature === true) {
    return device.isCurrent
      ? ownStaleSignatureMessage()
      : NATIVE_DEVICE_TRUST_COPY.otherStaleSignature;
  }
  if (trust === 'verified_locally_only') return NATIVE_DEVICE_TRUST_COPY.verifiedLocallyOnly;
  return undefined;
};

export const isNativeDeviceSelectableForLogout = (device: NativeDevice): boolean =>
  !device.isCurrent && device.trust !== 'dehydrated';

const parseOwnVerification = (value: unknown): NativeOwnDeviceVerification | undefined => {
  if (value === 'unknown' || value === 'unverified' || value === 'verified') return value;
  return undefined;
};

// Additive: older hosts omit it, and an unknown value says nothing.
const parseOwnVerificationDetail = (
  value: unknown
): NativeDeviceSnapshot['ownVerificationDetail'] => {
  if (value === 'stale_signature' || value === 'repair_failed') return value;
  return undefined;
};

const parseDevice = (value: unknown): NativeDevice | undefined => {
  if (!isRecord(value)) return undefined;
  const deviceId = optionalBoundedString(value.deviceId, MAX_DEVICE_ID_CHARS);
  const trust = parseTrust(value.trust);
  if (!deviceId || !trust) return undefined;
  const isCurrent = value.isCurrent === true;
  const device: NativeDevice = {
    deviceId,
    trust,
    isCurrent,
  };
  const displayName = optionalBoundedString(value.displayName, MAX_DISPLAY_NAME_CHARS);
  if (displayName) device.displayName = displayName;
  const lastSeenIp = optionalBoundedString(value.lastSeenIp, MAX_LAST_SEEN_IP_CHARS);
  if (lastSeenIp) device.lastSeenIp = lastSeenIp;
  const lastSeenTs = optionalTimestamp(value.lastSeenTs);
  if (lastSeenTs !== undefined) device.lastSeenTs = lastSeenTs;
  if (typeof value.isCrossSignedByOwner === 'boolean') {
    device.isCrossSignedByOwner = value.isCrossSignedByOwner;
  }
  const firstSeenTs = optionalTimestamp(value.firstSeenTs);
  if (firstSeenTs !== undefined) device.firstSeenTs = firstSeenTs;
  const fingerprint = optionalBoundedString(value.ed25519Fingerprint, MAX_FINGERPRINT_CHARS);
  if (fingerprint && /^[A-Za-z0-9+/ ]+$/.test(fingerprint)) {
    device.ed25519Fingerprint = fingerprint;
  }
  if (value.staleSignature === true) device.staleSignature = true;
  return device;
};

export const parseNativeDeviceSnapshot = (value: unknown): NativeDeviceSnapshot | undefined => {
  if (!isRecord(value)) return undefined;
  if (!isSafeCounter(value.sessionGeneration)) return undefined;
  const ownVerification = parseOwnVerification(value.ownVerification);
  if (!ownVerification) return undefined;
  if (
    value.hasDevicesToVerifyAgainst !== null &&
    typeof value.hasDevicesToVerifyAgainst !== 'boolean'
  ) {
    return undefined;
  }
  if (!Array.isArray(value.devices)) return undefined;
  const devices: NativeDevice[] = [];
  for (const device of value.devices) {
    const parsed = parseDevice(device);
    if (!parsed) return undefined;
    devices.push(parsed);
  }
  const snapshot: NativeDeviceSnapshot = {
    sessionGeneration: value.sessionGeneration,
    ownVerification,
    hasDevicesToVerifyAgainst: value.hasDevicesToVerifyAgainst,
    devices,
  };
  // Verified has nothing more to explain.
  const detail = parseOwnVerificationDetail(value.ownVerificationDetail);
  if (detail && ownVerification !== 'verified') snapshot.ownVerificationDetail = detail;
  return snapshot;
};

const parseNativeDeviceDeleteResult = (value: unknown): NativeDeviceDeleteResult | undefined => {
  if (!isRecord(value)) return undefined;
  if (value.outcome === 'complete') {
    const snapshot = parseNativeDeviceSnapshot(value.snapshot);
    if (!snapshot) return undefined;
    return { outcome: 'complete', snapshot };
  }
  if (value.outcome === 'authentication_required' && isRecord(value.challenge)) {
    const { operationId, sessionGeneration, authentication, authenticationFailed } =
      value.challenge;
    if (
      !isSafeCounter(operationId) ||
      !isSafeCounter(sessionGeneration) ||
      authentication !== 'password' ||
      typeof authenticationFailed !== 'boolean'
    ) {
      return undefined;
    }
    return {
      outcome: 'authentication_required',
      challenge: { operationId, sessionGeneration, authentication, authenticationFailed },
    };
  }
  return undefined;
};

const invokeNativeDevices = async <T>(
  command: string,
  args?: Record<string, unknown>
): Promise<T> => {
  const result = await invokeDesktopWithAvailability<T>(command, args);
  if (!result.available || result.value === undefined) {
    throw new Error('Native Matrix device management is unavailable.');
  }
  return result.value;
};

const requireSnapshot = (value: unknown): NativeDeviceSnapshot => {
  const snapshot = parseNativeDeviceSnapshot(value);
  if (!snapshot) {
    throw new Error('Native Matrix device management is unavailable.');
  }
  return snapshot;
};

const requireDeleteResult = (value: unknown): NativeDeviceDeleteResult => {
  const result = parseNativeDeviceDeleteResult(value);
  if (!result) {
    throw new Error('Native Matrix device management is unavailable.');
  }
  return result;
};

export const getNativeDeviceSnapshot = async (): Promise<NativeDeviceSnapshot> =>
  requireSnapshot(await invokeNativeDevices('matrix_device_snapshot'));

export const renameNativeDevice = async (
  deviceId: string,
  displayName: string
): Promise<NativeDeviceSnapshot> =>
  requireSnapshot(await invokeNativeDevices('matrix_device_rename', { deviceId, displayName }));

export const startNativeDeviceDelete = async (
  deviceIds: string[]
): Promise<NativeDeviceDeleteResult> =>
  requireDeleteResult(await invokeNativeDevices('matrix_device_delete_start', { deviceIds }));

export const authenticateNativeDeviceDeletePassword = async (
  operationId: number,
  sessionGeneration: number,
  password: string
): Promise<NativeDeviceDeleteResult> =>
  requireDeleteResult(
    await invokeNativeDevices('matrix_device_delete_password', {
      operationId,
      sessionGeneration,
      password,
    })
  );

export const cancelNativeDeviceDelete = (
  operationId: number,
  sessionGeneration: number
): Promise<void> =>
  invokeNativeDevices('matrix_device_delete_cancel', { operationId, sessionGeneration });
