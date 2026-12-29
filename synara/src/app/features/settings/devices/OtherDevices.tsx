import React, { FormEventHandler, useCallback, useEffect, useRef, useState } from 'react';
import { config } from '../../../theme';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle } from '../styles.css';
import { DeviceDeleteBtn, DeviceTile } from './DeviceTile';
import { VerifyOtherDeviceTile } from './Verification';
import { useAuthMetadata } from '../../../hooks/useAuthMetadata';
import { withSearchParam } from '../../../pages/pathUtils';
import { useAccountManagementActions } from '../../../hooks/useAccountManagement';
import { SettingTile } from '../../../components/setting-tile';
import { openExternalUrl } from '../../../utils/appLinks';
import { PasswordInput } from '../../../components/password-input';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import {
  authenticateNativeDeviceDeletePassword,
  cancelNativeDeviceDelete,
  NativeDevice,
  NativeDeviceDeleteChallenge,
  NativeDeviceDeleteResult,
  startNativeDeviceDelete,
  isNativeDeviceSelectableForLogout,
  nativeDeviceOffersVerification,
} from './nativeDevices';
import { RefreshDeviceList } from '../../../hooks/useDeviceList';
import { SettingsSection } from '../../../components/settings-layout';
import { Box, Button, Menu, Spinner, Text } from '../../../components/ui';

type OtherDevicesProps = {
  devices: NativeDevice[];
  refreshDeviceList: RefreshDeviceList;
  showVerification?: boolean;
};

export function OtherDevices({ devices, refreshDeviceList, showVerification }: OtherDevicesProps) {
  const authMetadata = useAuthMetadata();
  const accountManagementActions = useAccountManagementActions();
  const [deleted, setDeleted] = useState<Set<string>>(new Set());
  const [challenge, setChallenge] = useState<NativeDeviceDeleteChallenge>();
  const [working, setWorking] = useState(false);
  const [deleteFailed, setDeleteFailed] = useState(false);
  const pendingOperationRef = useRef<
    { operationId: number; sessionGeneration: number } | undefined
  >(undefined);
  const authentication = challenge?.authentication;

  const handleDashboardOIDC = useCallback(() => {
    const authUrl = authMetadata?.account_management_uri ?? authMetadata?.issuer;
    if (!authUrl) return;
    void openExternalUrl(
      withSearchParam(authUrl, { action: accountManagementActions.sessionsList })
    );
  }, [authMetadata, accountManagementActions]);

  const handleDeleteOIDC = useCallback(
    (deviceId: string) => {
      const authUrl = authMetadata?.account_management_uri ?? authMetadata?.issuer;
      if (!authUrl) return;
      void openExternalUrl(
        withSearchParam(authUrl, {
          action: accountManagementActions.sessionEnd,
          device_id: deviceId,
        })
      );
    },
    [authMetadata, accountManagementActions]
  );

  const handleToggleDelete = useCallback(
    (deviceId: string) => {
      const device = devices.find((item) => item.deviceId === deviceId);
      if (!device || !isNativeDeviceSelectableForLogout(device)) return;
      setDeleted((deviceIds) => {
        const next = new Set(deviceIds);
        if (next.has(deviceId)) next.delete(deviceId);
        else next.add(deviceId);
        return next;
      });
    },
    [devices]
  );

  const applyDeleteResult = useCallback(
    async (result: NativeDeviceDeleteResult) => {
      if (result.outcome === 'authentication_required') {
        pendingOperationRef.current = {
          operationId: result.challenge.operationId,
          sessionGeneration: result.challenge.sessionGeneration,
        };
        setChallenge(result.challenge);
        setDeleteFailed(false);
        return;
      }
      pendingOperationRef.current = undefined;
      setChallenge(undefined);
      setDeleted(new Set());
      setDeleteFailed(false);
      await refreshDeviceList(result.snapshot);
    },
    [refreshDeviceList]
  );

  const startDelete = useCallback(async () => {
    const selected = devices
      .filter((device) => deleted.has(device.deviceId) && isNativeDeviceSelectableForLogout(device))
      .map((device) => device.deviceId);
    if (working || selected.length === 0) return;
    setWorking(true);
    setDeleteFailed(false);
    try {
      await applyDeleteResult(await startNativeDeviceDelete(selected));
    } catch {
      setDeleteFailed(true);
    } finally {
      setWorking(false);
    }
  }, [applyDeleteResult, deleted, devices, working]);

  const submitPassword: FormEventHandler<HTMLFormElement> = async (event) => {
    event.preventDefault();
    if (!challenge || working) return;
    const passwordInput = event.currentTarget.elements.namedItem(
      'password'
    ) as HTMLInputElement | null;
    const password = passwordInput?.value ?? '';
    setWorking(true);
    setDeleteFailed(false);
    try {
      await applyDeleteResult(
        await authenticateNativeDeviceDeletePassword(
          challenge.operationId,
          challenge.sessionGeneration,
          password
        )
      );
    } catch {
      setDeleteFailed(true);
    } finally {
      if (passwordInput) passwordInput.value = '';
      setWorking(false);
    }
  };

  const cancelDelete = useCallback(async () => {
    const pendingOperation = challenge
      ? {
          operationId: challenge.operationId,
          sessionGeneration: challenge.sessionGeneration,
        }
      : undefined;
    pendingOperationRef.current = undefined;
    setChallenge(undefined);
    setDeleted(new Set());
    setDeleteFailed(false);
    if (pendingOperation) {
      await cancelNativeDeviceDelete(
        pendingOperation.operationId,
        pendingOperation.sessionGeneration
      ).catch(() => undefined);
    }
  }, [challenge]);

  useEffect(
    () => () => {
      const pendingOperation = pendingOperationRef.current;
      pendingOperationRef.current = undefined;
      if (pendingOperation) {
        void cancelNativeDeviceDelete(
          pendingOperation.operationId,
          pendingOperation.sessionGeneration
        ).catch(() => undefined);
      }
    },
    []
  );

  const [confirmLogout, setConfirmLogout] = useState(false);

  return devices.length > 0 ? (
    <>
      <SettingsSection title="Other sessions">
        {authMetadata && (
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <SettingTile
              title="Session dashboard"
              description="Manage your sessions on your account page."
              after={
                <Button
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  radii="300"
                  outlined
                  onClick={handleDashboardOIDC}
                >
                  <Text size="B300">Open</Text>
                </Button>
              }
            />
          </SequenceCard>
        )}
        {devices.map((device) => (
          <SequenceCard
            key={device.deviceId}
            className={SequenceCardStyle}
            variant={deleted.has(device.deviceId) ? 'Critical' : 'SurfaceVariant'}
            direction="Column"
            gap="400"
          >
            <DeviceTile
              device={device}
              deleted={deleted.has(device.deviceId)}
              refreshDeviceList={refreshDeviceList}
              disabled={working || challenge !== undefined}
              options={
                isNativeDeviceSelectableForLogout(device) ? (
                  authMetadata ? (
                    <DeviceDeleteBtn
                      deviceId={device.deviceId}
                      deleted={false}
                      onDeleteToggle={handleDeleteOIDC}
                    />
                  ) : (
                    <DeviceDeleteBtn
                      deviceId={device.deviceId}
                      deleted={deleted.has(device.deviceId)}
                      onDeleteToggle={handleToggleDelete}
                      disabled={working || challenge !== undefined}
                    />
                  )
                ) : undefined
              }
            />
            {showVerification && nativeDeviceOffersVerification(device) && (
              <VerifyOtherDeviceTile
                deviceId={device.deviceId}
                onVerified={() => void refreshDeviceList()}
              />
            )}
          </SequenceCard>
        ))}
      </SettingsSection>
      {deleted.size > 0 && !authMetadata && (
        <Menu
          style={{
            position: 'sticky',
            padding: config.space.S200,
            paddingLeft: config.space.S400,
            bottom: config.space.S400,
            left: config.space.S400,
            right: 0,
            zIndex: 1,
          }}
          variant="Critical"
        >
          <Box
            as={authentication === 'password' ? 'form' : undefined}
            onSubmit={authentication === 'password' ? submitPassword : undefined}
            alignItems="Center"
            gap="400"
          >
            <Box grow="Yes" direction="Column" gap="200">
              <Text size="T200">
                <b>
                  Log out {deleted.size} {deleted.size === 1 ? 'session' : 'sessions'}
                </b>
              </Text>
              {deleteFailed && (
                <Text size="T200">Couldn&apos;t log out those sessions. Try again.</Text>
              )}
              {challenge?.authenticationFailed && (
                <Text size="T200">
                  Authentication was not completed. Check your password and try again.
                </Text>
              )}
              {authentication === 'password' && (
                <PasswordInput
                  name="password"
                  size="400"
                  outlined
                  required
                  autoFocus
                  readOnly={working}
                />
              )}
            </Box>
            <Box shrink="No" gap="200">
              <Button
                type="button"
                size="300"
                variant="Critical"
                fill="None"
                radii="300"
                disabled={working}
                onClick={() => void cancelDelete()}
              >
                <Text size="B300">Cancel</Text>
              </Button>
              {authentication === 'password' ? (
                <Button
                  type="submit"
                  size="300"
                  variant="Critical"
                  radii="300"
                  disabled={working}
                  before={working && <Spinner variant="Critical" fill="Solid" size="100" />}
                >
                  <Text size="B300">Continue</Text>
                </Button>
              ) : (
                challenge === undefined && (
                  <Button
                    type="button"
                    size="300"
                    variant="Critical"
                    radii="300"
                    disabled={working}
                    before={working && <Spinner variant="Critical" fill="Solid" size="100" />}
                    onClick={() => setConfirmLogout(true)}
                  >
                    <Text size="B300">Log out</Text>
                  </Button>
                )
              )}
            </Box>
          </Box>
        </Menu>
      )}
      {confirmLogout && (
        <ConfirmDialog
          title={`Log out ${deleted.size} ${deleted.size === 1 ? 'session' : 'sessions'}?`}
          description="Selected sessions will be signed out and will need to sign in again."
          confirmLabel="Log out sessions"
          busyLabel="Logging out…"
          busy={working}
          tone="critical"
          onConfirm={() => {
            setConfirmLogout(false);
            void startDelete();
          }}
          onCancel={() => setConfirmLogout(false)}
        />
      )}
    </>
  ) : null;
}
