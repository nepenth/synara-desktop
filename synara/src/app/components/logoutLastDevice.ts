import type { NativeDeviceSnapshot } from '../features/settings/devices/nativeDevices';

/**
 * Logging out wipes this account's local store and its key from this device
 * (D-LOGOUT-WIPE in docs/matrix-rust-sdk/migration-ux-decision.md), and the
 * next sign-in is a new device. The copy must not promise that anything stays.
 */
export const LOGOUT_LOCAL_DATA_DESCRIPTION =
  "Logging out deletes this account's message keys and other local data from this device. Your encrypted messages come back after you log in again only if key backup or recovery is set up.";

export const LAST_DEVICE_LOGOUT_TITLE = 'Save your recovery key first';

export const LAST_DEVICE_LOGOUT_WARNING =
  'This is your last signed-in device. Save your recovery key before logging out, or you will lose access to your encrypted messages.';

/**
 * Whether this is the account's only signed-in device, matching the SDK's
 * `Recovery::is_last_device`: a dehydrated device cannot sign back in, so it
 * does not count. `undefined` while the device list is unknown.
 */
export const isLastSignedInDevice = (
  snapshot: Pick<NativeDeviceSnapshot, 'devices'> | null | undefined
): boolean | undefined => {
  if (!snapshot || snapshot.devices.length === 0) return undefined;
  return !snapshot.devices.some((device) => !device.isCurrent && device.trust !== 'dehydrated');
};
