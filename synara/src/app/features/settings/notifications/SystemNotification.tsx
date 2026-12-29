import React, { useEffect, useMemo, useState } from 'react';
import { Text, Button } from 'folds';
import { InlineMessage } from '../../../components/inline-message';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle, SettingsTonalButton } from '../styles.css';
import { isMacOS } from '../../../utils/user-agent';
import { SettingTile } from '../../../components/setting-tile';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import { getNotificationState, usePermissionState } from '../../../hooks/usePermission';
import {
  getPlatformNotificationPermission,
  requestPlatformNotificationPermission,
  supportsPlatformSystemNotifications,
} from '../../../platform';
import type { PlatformNotificationPermission } from '../../../platform';
import { SettingsSection } from '../../../components/settings-layout';
import { Switch } from '../../../components/ui';

export function SystemNotification() {
  const browserNotifPermission = usePermissionState('notifications', getNotificationState());
  const platformNotifications = useMemo(() => supportsPlatformSystemNotifications(), []);
  const [platformNotifPermission, setPlatformNotifPermission] =
    useState<PlatformNotificationPermission>();
  const [showNotifications, setShowNotifications] = useSetting(settingsAtom, 'showNotifications');
  const [isNotificationSounds, setIsNotificationSounds] = useSetting(
    settingsAtom,
    'isNotificationSounds'
  );

  useEffect(() => {
    if (!platformNotifications) return undefined;

    let disposed = false;
    getPlatformNotificationPermission().then((permission) => {
      if (!disposed) setPlatformNotifPermission(permission);
    });

    return () => {
      disposed = true;
    };
  }, [platformNotifications]);

  const notifPermission = platformNotifications
    ? (platformNotifPermission ?? 'prompt')
    : browserNotifPermission;

  const [isRequestingPermission, setIsRequestingPermission] = useState(false);
  const [permissionMessage, setPermissionMessage] = useState<string | null>(null);

  const requestNotificationPermission = async () => {
    if (isRequestingPermission) return;
    setIsRequestingPermission(true);
    setPermissionMessage(null);
    try {
      if (platformNotifications) {
        const permission = await requestPlatformNotificationPermission();
        setPlatformNotifPermission(permission);
        if (permission === 'granted' && notifPermission !== 'granted') setShowNotifications(true);
        setPermissionMessage(
          isMacOS()
            ? 'Notification permission checked. Critical Alerts depend on macOS permission and support in this build.'
            : 'Notification permission checked. Delivery depends on your system notification settings.'
        );
      } else if ('Notification' in window) {
        const permission = await window.Notification.requestPermission();
        if (permission === 'granted') setShowNotifications(true);
      }
    } catch {
      setPermissionMessage(
        'Notification permission could not be requested. Check your system notification settings.'
      );
    } finally {
      setIsRequestingPermission(false);
    }
  };

  return (
    <SettingsSection title="System">
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Desktop notifications"
          description={
            notifPermission === 'denied' ? (
              <InlineMessage tone="critical">
                {platformNotifications
                  ? 'Notification permission is blocked. Allow Synara in your system notification settings.'
                  : 'Notification' in window
                    ? 'Notification permission is blocked. Allow notifications from the browser address bar.'
                    : 'Notifications are not supported by the system.'}
              </InlineMessage>
            ) : (
              <span>
                Show desktop notifications when messages arrive. Approval requests alert even when
                this is off.
              </span>
            )
          }
          after={
            notifPermission === 'prompt' ? (
              <Button
                size="300"
                radii="300"
                variant="Primary"
                fill="Solid"
                disabled={isRequestingPermission}
                onClick={requestNotificationPermission}
              >
                <Text size="B300">Enable</Text>
              </Button>
            ) : (
              <Switch
                variant="Primary"
                aria-label="Desktop notifications"
                disabled={notifPermission !== 'granted'}
                value={showNotifications}
                onChange={setShowNotifications}
              />
            )
          }
        />
        {platformNotifications && notifPermission !== 'prompt' && (
          <SettingTile
            title="Notification permission"
            description={
              isMacOS()
                ? 'On supported macOS builds, requesting permission also lets you opt into Critical Alerts for verified agent approvals. Your macOS notification settings control which alerts can be delivered.'
                : 'Request system notification permission again if alerts are not arriving. Your system notification settings control which alerts can be delivered.'
            }
            after={
              <Button
                className={SettingsTonalButton}
                size="300"
                radii="300"
                variant="Secondary"
                fill="Soft"
                outlined
                disabled={isRequestingPermission}
                onClick={requestNotificationPermission}
              >
                <Text size="B300">{isRequestingPermission ? 'Requesting…' : 'Request again'}</Text>
              </Button>
            }
          />
        )}
        {permissionMessage && <InlineMessage tone="info">{permissionMessage}</InlineMessage>}
      </SequenceCard>
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Notification sound"
          description="Play a sound when a message arrives."
          after={
            <Switch
              variant="Primary"
              value={isNotificationSounds}
              onChange={setIsNotificationSounds}
            />
          }
        />
      </SequenceCard>
    </SettingsSection>
  );
}
