import React, { useState } from 'react';
import { Box, Text } from 'folds';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle, SettingsTonalButton } from '../styles.css';
import { InlineMessage } from '../../../components/inline-message';
import { SettingTile } from '../../../components/setting-tile';
import { InfoCard } from '../../../components/info-card';
import { useDeviceList, useSplitCurrentDevice } from '../../../hooks/useDeviceList';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import { pushExcludeUnverifiedDevicesSetting } from '../excludeUnverifiedDevices';
import { LocalBackup } from './LocalBackup';
import { DeviceLogoutBtn, DeviceTile, DeviceTilePlaceholder } from './DeviceTile';
import { OtherDevices } from './OtherDevices';
import { NATIVE_DEVICE_TRUST_COPY, nativeDeviceIsNotVerified } from './nativeDevices';
import {
  canStartCurrentDeviceVerification,
  resolveDeviceVerificationStatus,
} from './deviceVerificationStatus';
import {
  EnableVerification,
  VerificationStatusBadge,
  VerifyCurrentDeviceTile,
} from './Verification';
import { useCrossSigning } from '../../../hooks/useCrossSigning';
import { BackupRestoreTile } from '../../../components/BackupRestore';
import { isNativeMatrixSession } from '../../verification/nativeVerification';
import { canOfferNativeDeviceVerification } from '../../cross-signing/nativeCrossSigning';
import { NativeSecretStorageTile } from '../../../components/SecretStorage';
import { X509IdentityCard } from './X509IdentityCard';
import { SettingsPage, SettingsSection } from '../../../components/settings-layout';
import { IdentityResetButton } from '../../cross-signing/IdentityReset';
import { IDENTITY_RESET_COPY } from '../../cross-signing/nativeIdentityReset';
import { Button, Spinner, Switch } from '../../../components/ui';

function DevicesPlaceholder() {
  return (
    <Box direction="Column" gap="100">
      <DeviceTilePlaceholder />
      <DeviceTilePlaceholder />
    </Box>
  );
}

type DevicesProps = {
  requestClose: () => void;
};

const useDeviceSnapshotState = () => {
  const crossSigning = useCrossSigning();
  const [deviceSnapshot, refreshDeviceList, deviceLoadState] = useDeviceList();
  const [currentDevice, otherDevices] = useSplitCurrentDevice(deviceSnapshot?.devices);
  const verificationStatus = resolveDeviceVerificationStatus(deviceSnapshot);
  // The verification prompt needs an authoritative snapshot; before the first
  // one lands we show the loading placeholder rather than a false "could not
  // check" failure, and a rejected snapshot gets its own retryable card.
  const snapshotFailed = deviceSnapshot === undefined && deviceLoadState.error !== undefined;
  const snapshotPending = deviceSnapshot === undefined && !snapshotFailed;
  return {
    crossSigning,
    deviceSnapshot,
    refreshDeviceList,
    deviceLoadState,
    currentDevice,
    otherDevices,
    verificationStatus,
    snapshotFailed,
    snapshotPending,
  };
};

function ExcludeUnverifiedDevicesTile() {
  const [excludeUnverifiedDevices, setExcludeUnverifiedDevices] = useSetting(
    settingsAtom,
    'excludeUnverifiedDevices'
  );
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string>();

  const handleToggle = (next: boolean) => {
    if (saving) return;
    const previous = excludeUnverifiedDevices;
    setError(undefined);
    setExcludeUnverifiedDevices(next);
    setSaving(true);
    void pushExcludeUnverifiedDevicesSetting(next)
      .catch(() => {
        setExcludeUnverifiedDevices(previous);
        setError('Could not update encrypted room-key sharing right now. Please try again.');
      })
      .finally(() => {
        setSaving(false);
      });
  };

  return (
    <SettingTile
      title="Exclude unverified devices"
      description="Only send new encrypted room keys to devices verified by their owner. Bots and accounts without cross-signing will not be able to read new encrypted messages while this is on."
      after={
        <Switch
          variant="Primary"
          value={excludeUnverifiedDevices}
          onChange={handleToggle}
          disabled={saving}
        />
      }
    >
      {error && <InlineMessage tone="critical">{error}</InlineMessage>}
    </SettingTile>
  );
}

/** Security & recovery: verification of this session, key backup, recovery, identity. */
export function SecurityRecovery({ requestClose }: DevicesProps) {
  const nativeSession = isNativeMatrixSession();
  const {
    crossSigning,
    deviceSnapshot,
    refreshDeviceList,
    deviceLoadState,
    otherDevices,
    verificationStatus,
    snapshotFailed,
  } = useDeviceSnapshotState();
  const crossSigningActive = crossSigning.active;
  const unverifiedDeviceCount = otherDevices?.filter(nativeDeviceIsNotVerified).length ?? 0;
  const ownDetail = deviceSnapshot?.ownVerificationDetail;
  const offerCurrentVerification =
    deviceSnapshot !== undefined &&
    canOfferNativeDeviceVerification(crossSigning.nativeStatus) &&
    verificationStatus !== 'verified';
  const canStartCurrentVerification = canStartCurrentDeviceVerification(deviceSnapshot);

  return (
    <SettingsPage
      title="Security & recovery"
      description="Verification and key backup protect your encrypted history."
      requestClose={requestClose}
    >
      <SettingsSection title="Verification">
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          <SettingTile
            title="Verify this session"
            description="Verify this session so other devices trust it and it can read your encrypted history."
            after={
              <>
                <EnableVerification
                  visible={!crossSigningActive}
                  nativeStatus={crossSigning.nativeStatus}
                  loading={crossSigning.loading}
                  error={crossSigning.error}
                  onRetry={crossSigning.refresh}
                />
                {crossSigningActive && (
                  <Box gap="200" alignItems="Center">
                    <VerificationStatusBadge
                      verificationStatus={verificationStatus}
                      otherUnverifiedCount={unverifiedDeviceCount}
                    />
                  </Box>
                )}
              </>
            }
          />
          {snapshotFailed && (
            <InfoCard
              variant="Critical"
              title="Device list unavailable"
              description={deviceLoadState.error}
              after={
                <Button
                  className={SettingsTonalButton}
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  disabled={deviceLoadState.fetching}
                  before={
                    deviceLoadState.fetching ? (
                      <Spinner size="100" variant="Secondary" fill="Soft" />
                    ) : undefined
                  }
                  onClick={() => void refreshDeviceList()}
                >
                  <Text as="span" size="B300">
                    Retry
                  </Text>
                </Button>
              }
            />
          )}
          {ownDetail === 'stale_signature' && (
            // Verifying again cannot help; only a new session does.
            <InfoCard
              variant="Warning"
              title={NATIVE_DEVICE_TRUST_COPY.ownStaleSignatureTitle}
              description={NATIVE_DEVICE_TRUST_COPY.ownStaleSignature}
            />
          )}
          {ownDetail === 'repair_failed' && (
            <Text size="T200" priority="300">
              {NATIVE_DEVICE_TRUST_COPY.ownRepairFailed}
            </Text>
          )}
          {offerCurrentVerification && ownDetail !== 'stale_signature' && (
            <VerifyCurrentDeviceTile
              hasDevicesToVerifyAgainst={deviceSnapshot.hasDevicesToVerifyAgainst}
              canStart={canStartCurrentVerification}
              refreshing={deviceLoadState.fetching}
              onRetry={() => void refreshDeviceList()}
              onVerified={() => void refreshDeviceList()}
            />
          )}
        </SequenceCard>
        {nativeSession && (
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <SettingTile
              title="Message history for new sessions"
              description="New sessions read older encrypted messages from your key backup. Sessions don't hand room keys to each other, because a forwarded key can't prove who sent the message. Keep key backup on and verify new logins."
            />
            <ExcludeUnverifiedDevicesTile />
          </SequenceCard>
        )}
      </SettingsSection>
      {nativeSession && (
        <SettingsSection
          title="Recovery"
          description="Key backup and a recovery key let a new session read your history."
        >
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <NativeSecretStorageTile />
            <BackupRestoreTile />
          </SequenceCard>
        </SettingsSection>
      )}
      {nativeSession && (
        <SettingsSection title="Certificate identities">
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <X509IdentityCard />
          </SequenceCard>
        </SettingsSection>
      )}
      {nativeSession && crossSigningActive && (
        <SettingsSection
          title="Danger zone"
          description="Changes here cannot be undone."
          tone="critical"
        >
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <SettingTile
              title={IDENTITY_RESET_COPY.title}
              description={IDENTITY_RESET_COPY.settingsDescription}
              after={<IdentityResetButton />}
            />
          </SequenceCard>
        </SettingsSection>
      )}
    </SettingsPage>
  );
}

/** Sessions: this session, the account's other sessions, and key export/import. */
export function Devices({ requestClose }: DevicesProps) {
  const {
    deviceSnapshot,
    currentDevice,
    otherDevices,
    refreshDeviceList,
    verificationStatus,
    snapshotFailed,
    snapshotPending,
  } = useDeviceSnapshotState();

  return (
    <SettingsPage
      title="Sessions"
      description="Every login to your account. Log out a session to revoke it on the homeserver."
      requestClose={requestClose}
    >
      <SettingsSection title="This session">
        {currentDevice ? (
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <DeviceTile
              device={currentDevice}
              ownVerification={deviceSnapshot?.ownVerification}
              refreshDeviceList={refreshDeviceList}
              options={<DeviceLogoutBtn />}
            ></DeviceTile>
          </SequenceCard>
        ) : snapshotFailed ? (
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="300"
          >
            <InlineMessage tone="critical">
              Couldn’t load your active sessions. Check your connection and try again.
            </InlineMessage>
            <Box>
              <Button
                type="button"
                size="300"
                radii="300"
                variant="Secondary"
                fill="Soft"
                outlined
                onClick={() => void refreshDeviceList()}
              >
                <Text size="B300">Retry</Text>
              </Button>
            </Box>
          </SequenceCard>
        ) : (
          <DeviceTilePlaceholder />
        )}
      </SettingsSection>
      {snapshotPending && <DevicesPlaceholder />}
      {otherDevices && otherDevices.length > 0 && (
        <OtherDevices
          devices={otherDevices}
          refreshDeviceList={refreshDeviceList}
          showVerification={verificationStatus === 'verified'}
        />
      )}
      {otherDevices && otherDevices.length === 0 && (
        <SettingsSection title="Other sessions">
          <SequenceCard className={SequenceCardStyle} variant="SurfaceVariant" direction="Column">
            <Text size="T300" priority="300">
              No other active sessions on this account.
            </Text>
          </SequenceCard>
        </SettingsSection>
      )}
      <LocalBackup />
    </SettingsPage>
  );
}
