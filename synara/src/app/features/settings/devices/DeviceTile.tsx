import React, { FormEventHandler, ReactNode, useCallback, useEffect, useId, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Chip,
  IconButton,
  Input,
  Spinner,
  Text,
} from '../../../components/ui';
import { toRem } from '../../../theme';
import { SettingTile } from '../../../components/setting-tile';
import { timeDayMonYear, timeHourMinute, today, yesterday } from '../../../utils/time';
import { BreakWord } from '../../../styles/Text.css';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { SequenceCard } from '../../../components/sequence-card';
import {
  SequenceCardStyle,
  SettingsDestructiveButton,
  SettingsQuietControl,
  SettingsTonalButton,
} from '../styles.css';
import { LogoutDialog } from '../../../components/LogoutDialog';
import { InlineMessage } from '../../../components/inline-message';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import {
  NATIVE_DEVICE_TRUST_COPY,
  NativeDevice,
  NativeOwnDeviceVerification,
  nativeDeviceRowLabel,
  nativeDeviceRowTrust,
  nativeDeviceTrustDetail,
  renameNativeDevice,
} from './nativeDevices';
import { RefreshDeviceList } from '../../../hooks/useDeviceList';
import { composerErrorMessage } from '../../room/composerSendError';

export function DeviceTilePlaceholder() {
  return (
    <SequenceCard
      className={SequenceCardStyle}
      style={{ height: toRem(64) }}
      variant="SurfaceVariant"
      direction="Column"
      gap="400"
    />
  );
}

function DeviceTimestamp({ label, ts }: { label: string; ts: number }) {
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');

  return (
    <Text className={BreakWord} size="T200">
      <Text size="Inherit" as="span" priority="300">
        {label}
      </Text>
      <>
        {today(ts) && 'Today'}
        {yesterday(ts) && 'Yesterday'}
        {!today(ts) && !yesterday(ts) && timeDayMonYear(ts, dateFormatString)}{' '}
        {timeHourMinute(ts, hour24Clock)}
      </>
    </Text>
  );
}

function DeviceActiveTime({ ts }: { ts: number }) {
  return <DeviceTimestamp label="Last activity: " ts={ts} />;
}

// Green only for cross-signed sessions (and certificate trust).
function deviceTrustChip(
  device: NativeDevice,
  trust: NativeDevice['trust']
): {
  variant: 'Success' | 'Critical' | 'Secondary';
  label: string;
} {
  const label = nativeDeviceRowLabel(device, trust);
  if (device.staleSignature === true) return { variant: 'Critical', label };
  if (trust === 'verified' || trust === 'verified_by_certificate') {
    return { variant: 'Success', label };
  }
  if (trust === 'unverified' || trust === 'verified_locally_only') {
    return { variant: 'Critical', label };
  }
  return { variant: 'Secondary', label };
}

function DeviceTrustChip({
  device,
  trust,
}: {
  device: NativeDevice;
  trust: NativeDevice['trust'];
}) {
  const { variant, label } = deviceTrustChip(device, trust);
  return (
    <Chip as="span" variant={variant} radii="Pill" outlined>
      <Text size="B300">{label}</Text>
    </Chip>
  );
}

function DeviceDetails({
  device,
  signedByIdentity,
}: {
  device: NativeDevice;
  signedByIdentity: boolean;
}) {
  const firstSeenTs = device.firstSeenTs;
  const lastSeenTs = device.lastSeenTs;
  return (
    <>
      {signedByIdentity && (
        <Text className={BreakWord} size="T200" priority="300">
          {NATIVE_DEVICE_TRUST_COPY.signedByIdentity}
        </Text>
      )}
      {typeof device.deviceId === 'string' && (
        <Text className={BreakWord} size="T200" priority="300">
          Session ID:{' '}
          <code style={{ userSelect: 'all', fontFamily: 'var(--font-mono)' }}>
            {device.deviceId}
          </code>
        </Text>
      )}
      {typeof device.ed25519Fingerprint === 'string' && (
        <Text className={BreakWord} size="T200" priority="300">
          Identity key:{' '}
          <code
            style={{
              userSelect: 'all',
              fontFamily: 'var(--font-mono)',
              fontStyle: 'normal',
            }}
          >
            {device.ed25519Fingerprint}
          </code>
        </Text>
      )}
      {typeof firstSeenTs === 'number' && <DeviceTimestamp label="First seen: " ts={firstSeenTs} />}
      {typeof lastSeenTs === 'number' && <DeviceActiveTime ts={lastSeenTs} />}
      {typeof device.lastSeenIp === 'string' && (
        <Text className={BreakWord} size="T200" priority="300">
          IP address:{' '}
          <code style={{ userSelect: 'all', fontFamily: 'var(--font-mono)' }}>
            {device.lastSeenIp}
          </code>
        </Text>
      )}
    </>
  );
}

type DeviceRenameProps = {
  device: NativeDevice;
  onCancel: () => void;
  onRename: () => void;
  refreshDeviceList: RefreshDeviceList;
};
function DeviceRename({ device, onCancel, onRename, refreshDeviceList }: DeviceRenameProps) {
  const [renameState, rename] = useAsyncCallback<void, Error, [string]>(
    useCallback(
      async (name: string) => {
        const snapshot = await renameNativeDevice(device.deviceId, name);
        await refreshDeviceList(snapshot);
      },
      [device.deviceId, refreshDeviceList]
    )
  );

  const renaming = renameState.status === AsyncStatus.Loading;
  const nameId = useId();

  useEffect(() => {
    if (renameState.status === AsyncStatus.Success) {
      onRename();
    }
  }, [renameState, onRename]);

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (renaming) return;

    const target = evt.target as HTMLFormElement | undefined;
    const nameInput = target?.nameInput as HTMLInputElement | undefined;
    if (!nameInput) return;
    const deviceName = nameInput.value.trim();
    if (!deviceName || deviceName === device.displayName) return;

    rename(deviceName);
  };

  return (
    <Box as="form" onSubmit={handleSubmit} direction="Column" gap="100">
      <Text as="label" size="L400" priority="300" htmlFor={nameId}>
        Session name
      </Text>
      <Box gap="200">
        <Box grow="Yes" direction="Column">
          <Input
            id={nameId}
            name="nameInput"
            size="300"
            variant="Secondary"
            outlined
            radii="300"
            defaultValue={device.displayName}
            autoFocus
            required
            readOnly={renaming}
          />
        </Box>
        <Box shrink="No" gap="200">
          <Button
            type="submit"
            size="300"
            variant="Success"
            radii="300"
            fill="Solid"
            disabled={renaming}
            before={renaming && <Spinner size="100" variant="Success" fill="Solid" />}
          >
            <Text size="B300">Save</Text>
          </Button>
          <Button
            className={SettingsTonalButton}
            type="button"
            size="300"
            variant="Secondary"
            radii="300"
            fill="Soft"
            outlined
            onClick={onCancel}
            disabled={renaming}
          >
            <Text size="B300">Cancel</Text>
          </Button>
        </Box>
      </Box>
      {renameState.status === AsyncStatus.Error ? (
        <InlineMessage tone="critical">
          {composerErrorMessage(
            renameState.error,
            'Synara could not rename this session. Try again.'
          )}
        </InlineMessage>
      ) : (
        <Text size="T200" priority="300">
          Session names are visible to other users.
        </Text>
      )}
    </Box>
  );
}

export function DeviceLogoutBtn() {
  const [prompt, setPrompt] = useState(false);

  const handleClose = () => setPrompt(false);

  return (
    <>
      <Button
        className={SettingsTonalButton}
        size="300"
        variant="Secondary"
        fill="Soft"
        outlined
        radii="300"
        before={<Icon size="100" src={Icons.Power} />}
        onClick={() => setPrompt(true)}
      >
        <Text size="B300">Log out</Text>
      </Button>
      {prompt && <LogoutDialog onClose={handleClose} />}
    </>
  );
}

type DeviceDeleteBtnProps = {
  deviceId: string;
  deleted: boolean;
  onDeleteToggle: (deviceId: string) => void;
  disabled?: boolean;
};
export function DeviceDeleteBtn({
  deviceId,
  deleted,
  onDeleteToggle,
  disabled,
}: DeviceDeleteBtnProps) {
  return deleted ? (
    <Button
      className={SettingsDestructiveButton}
      size="300"
      variant="Critical"
      fill="Soft"
      outlined
      radii="300"
      onClick={() => onDeleteToggle(deviceId)}
      disabled={disabled}
    >
      <Text size="B300">Undo</Text>
    </Button>
  ) : (
    <IconButton
      className={SettingsDestructiveButton}
      size="300"
      variant="Critical"
      fill="Soft"
      outlined
      radii="300"
      onClick={() => onDeleteToggle(deviceId)}
      disabled={disabled}
      aria-label="Log out session"
    >
      <Icon size="100" src={Icons.Delete} />
    </IconButton>
  );
}

type DeviceTileProps = {
  device: NativeDevice;
  /** For the current row: the snapshot's own verification, which its label follows. */
  ownVerification?: NativeOwnDeviceVerification;
  deleted?: boolean;
  refreshDeviceList: RefreshDeviceList;
  disabled?: boolean;
  options?: ReactNode;
  children?: ReactNode;
};
export function DeviceTile({
  device,
  ownVerification,
  deleted,
  refreshDeviceList,
  disabled,
  options,
  children,
}: DeviceTileProps) {
  const activeTs = device.lastSeenTs;
  const trust = nativeDeviceRowTrust(device, ownVerification);
  const trustDetail = nativeDeviceTrustDetail(device, trust);
  const [details, setDetails] = useState(false);
  const [edit, setEdit] = useState(false);

  const handleRename = useCallback(() => {
    setEdit(false);
  }, []);

  return (
    <>
      <SettingTile
        before={
          <IconButton
            className={SettingsQuietControl}
            variant={deleted ? 'Critical' : 'Secondary'}
            fill="None"
            outlined={deleted}
            radii="300"
            onClick={() => setDetails(!details)}
            aria-expanded={details}
            aria-label={details ? 'Hide session details' : 'Show session details'}
          >
            <Icon size="50" src={details ? Icons.ChevronBottom : Icons.ChevronRight} />
          </IconButton>
        }
        after={
          !edit && (
            <Box shrink="No" alignItems="Center" gap="200">
              {options}
              {!deleted && (
                <Button
                  className={SettingsTonalButton}
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  before={<Icon size="100" src={Icons.Pencil} />}
                  onClick={() => setEdit(true)}
                  disabled={disabled}
                >
                  <Text size="B300">Edit</Text>
                </Button>
              )}
            </Box>
          )
        }
      >
        <Box alignItems="Center" gap="200" wrap="Wrap" style={{ minWidth: 0 }}>
          <Text size="T300" truncate style={{ minWidth: 0, flex: '1 1 8rem' }}>
            {device.displayName ?? device.deviceId}
          </Text>
          {device.isCurrent && (
            <Chip as="span" variant="Secondary" radii="Pill" outlined>
              <Text size="B300">This session</Text>
            </Chip>
          )}
          <DeviceTrustChip device={device} trust={trust} />
        </Box>
        <Box direction="Column">
          {trustDetail && (
            <Text className={BreakWord} size="T200" priority="300">
              {trustDetail}
            </Text>
          )}
          {typeof activeTs === 'number' && !details && <DeviceActiveTime ts={activeTs} />}
          {details && (
            <>
              <DeviceDetails
                device={device}
                signedByIdentity={device.isCrossSignedByOwner === true && trust === 'verified'}
              />
              {children}
            </>
          )}
        </Box>
      </SettingTile>
      {edit && (
        <DeviceRename
          device={device}
          onCancel={() => setEdit(false)}
          onRename={handleRename}
          refreshDeviceList={refreshDeviceList}
        />
      )}
    </>
  );
}
