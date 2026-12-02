import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { getSharedSettings } from '../../state/settings';

export type ExcludeUnverifiedDevicesResult = {
  enabled: boolean;
  reloaded: boolean;
};

/**
 * Push the opt-in MSC4153 strict E2EE sharing setting to Core. When toggled on
 * an active native session, Core seamlessly reloads the SDK Client in place.
 */
export async function pushExcludeUnverifiedDevicesSetting(
  enabled = getSharedSettings().excludeUnverifiedDevices
): Promise<ExcludeUnverifiedDevicesResult | null> {
  if (!isSynaraDesktop()) return null;
  const result = await invokeDesktopWithAvailability<ExcludeUnverifiedDevicesResult>(
    'matrix_set_exclude_unverified_devices',
    { enabled }
  );
  if (!result.available || !result.value) {
    throw new Error('Could not update encrypted room-key sharing policy.');
  }
  return result.value;
}
