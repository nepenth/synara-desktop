import React, { FormEventHandler, useCallback, useState } from 'react';
import { Badge, Box, Button, color, config, Icon, Icons, Spinner, Text } from 'folds';
import { InlineMessage } from './inline-message';
import { InfoCard } from './info-card';
import { showToast } from './toast';
import { copyToClipboard } from '../utils/dom';
import { composerErrorMessage } from '../features/room/composerSendError';
import { AsyncStatus, useAsyncCallback } from '../hooks/useAsyncCallback';
import { useNativeKeyBackup } from '../hooks/useNativeKeyBackup';
import {
  NativeBackupAction,
  repairNativeBackup,
  restoreNativeBackup,
} from '../features/backup/nativeBackup';
import { bootstrapNativeSecretStorage } from '../features/secret-storage/nativeSecretStorage';
import { PasswordInput } from './password-input';

/**
 * Backup setup enrols through secret-storage bootstrap, the one Core path that
 * returns the generated recovery key, so the user can always save it.
 * Restore and repair keep their backup commands.
 */
export const runNativeBackupAction = async (
  action: NativeBackupAction,
  secret: string
): Promise<string | undefined> => {
  if (action === 'setup_required') {
    const result = await bootstrapNativeSecretStorage(secret);
    return result.recoveryKey;
  }
  if (action === 'restore_required') {
    await restoreNativeBackup(secret);
  } else {
    await repairNativeBackup(secret);
  }
  return undefined;
};

type BackupStatusProps = {
  enabled: boolean;
};
function BackupStatus({ enabled }: BackupStatusProps) {
  return (
    <Box as="span" gap="100" alignItems="Center">
      <Badge variant={enabled ? 'Success' : 'Critical'} fill="Solid" size="200" radii="Pill" />
      <Text
        as="span"
        size="L400"
        style={{ color: enabled ? color.Success.Main : color.Critical.Main }}
      >
        {enabled ? 'Connected' : 'Disconnected'}
      </Text>
    </Box>
  );
}

const nativeBackupActionLabel = (action: NativeBackupAction): string => {
  if (action === 'setup_required') return 'Set Up Backup';
  if (action === 'restore_required') return 'Restore Backup';
  return 'Check & Repair';
};

export function BackupRestoreTile() {
  const { status, loading, error, refresh } = useNativeKeyBackup();
  const action = status?.action ?? 'restore_required';
  const [operationState, runOperation] = useAsyncCallback<string | undefined, Error, [string]>(
    useCallback(
      async (secret) => {
        const recoveryKey = await runNativeBackupAction(action, secret);
        refresh();
        return recoveryKey;
      },
      [action, refresh]
    )
  );
  const working = operationState.status === AsyncStatus.Loading;

  const handleSubmit: FormEventHandler<HTMLFormElement> = (event) => {
    event.preventDefault();
    if (working) return;
    const form = event.currentTarget;
    const input = form.recoveryInput as HTMLInputElement;
    if (!input.value) return;
    const confirmInput = form.confirmRecoveryInput as HTMLInputElement | undefined;
    if (confirmInput && input.value !== confirmInput.value) {
      confirmInput.setCustomValidity('Recovery passphrases do not match.');
      confirmInput.reportValidity();
      return;
    }
    confirmInput?.setCustomValidity('');
    runOperation(input.value)
      .then(() => {
        input.value = '';
        if (confirmInput) confirmInput.value = '';
      })
      .catch(() => undefined);
  };

  return (
    <InfoCard
      variant="Surface"
      title="Encryption Backup"
      settingRow
      description={
        status?.enabled
          ? 'This device is connected to your server-side encryption backup.'
          : 'Connect this device to restore encrypted message history.'
      }
      after={
        loading ? (
          <Spinner size="100" variant="Secondary" fill="Soft" />
        ) : (
          <BackupStatus enabled={status?.enabled ?? false} />
        )
      }
    >
      {status && (
        <Text size="T200">
          Version: {status.version ?? 'None'} · Keys: {status.keyCount ?? 0} · Device:{' '}
          {status.deviceState.replaceAll('_', ' ')}
        </Text>
      )}
      <Box as="form" onSubmit={handleSubmit} direction="Column" gap="100">
        <Text size="L400">
          {action === 'setup_required' ? 'New Recovery Passphrase' : 'Recovery Key or Passphrase'}
        </Text>
        <Box gap="200" alignItems="End">
          <Box grow="Yes">
            <PasswordInput
              name="recoveryInput"
              size="400"
              variant="Secondary"
              radii="300"
              required
              readOnly={working}
            />
          </Box>
          {action === 'setup_required' && (
            <Box grow="Yes">
              <PasswordInput
                name="confirmRecoveryInput"
                aria-label="Confirm recovery passphrase"
                size="400"
                variant="Secondary"
                radii="300"
                required
                readOnly={working}
                onChange={(event) => event.currentTarget.setCustomValidity('')}
              />
            </Box>
          )}
          <Button
            type="submit"
            size="400"
            variant={action === 'repair_required' ? 'Warning' : 'Success'}
            radii="300"
            disabled={working}
            before={working ? <Spinner size="100" variant="Secondary" fill="Soft" /> : undefined}
          >
            <Text size="B300">{nativeBackupActionLabel(action)}</Text>
          </Button>
        </Box>
      </Box>
      {operationState.status === AsyncStatus.Success && operationState.data && (
        <BackupRecoveryKeyBox recoveryKey={operationState.data} />
      )}
      {(error || operationState.status === AsyncStatus.Error) && (
        <InlineMessage tone="critical">
          {operationState.status === AsyncStatus.Error
            ? composerErrorMessage(
                operationState.error,
                'Could not update encryption backup. Try again.'
              )
            : error}
        </InlineMessage>
      )}
    </InfoCard>
  );
}

function BackupRecoveryKeyBox({ recoveryKey }: { recoveryKey: string }) {
  const [copied, setCopied] = useState(false);
  const [revealed, setRevealed] = useState(false);

  return (
    <Box direction="Column" gap="200">
      <InlineMessage tone="success">
        Backup is ready. Copy this recovery key now and keep it somewhere safe.
      </InlineMessage>
      <Box
        style={{
          padding: config.space.S300,
          borderRadius: config.radii.R300,
          backgroundColor: 'var(--synara-well-background, transparent)',
          border: '1px solid var(--synara-control-outline, currentColor)',
          userSelect: revealed ? 'all' : 'none',
        }}
      >
        <Text size="T200" style={{ fontFamily: 'var(--font-mono)', wordBreak: 'break-all' }}>
          {revealed ? recoveryKey : '•••• •••• •••• •••• •••• •••• •••• ••••'}
        </Text>
      </Box>
      <Box gap="200" wrap="Wrap">
        <Button
          type="button"
          size="300"
          radii="300"
          variant="Primary"
          fill="Solid"
          before={<Icon size="100" src={copied ? Icons.Check : Icons.Link} />}
          onClick={() => {
            void copyToClipboard(recoveryKey).then((ok) => {
              if (ok) {
                setCopied(true);
                showToast('Recovery key copied.', { tone: 'success' });
              } else {
                showToast('Could not copy recovery key. Reveal and copy it manually.', {
                  tone: 'critical',
                });
              }
            });
          }}
        >
          <Text size="B300">{copied ? 'Copied' : 'Copy recovery key'}</Text>
        </Button>
        <Button
          type="button"
          size="300"
          radii="300"
          variant="Secondary"
          fill="Soft"
          outlined
          aria-pressed={revealed}
          onClick={() => setRevealed((prev) => !prev)}
        >
          <Text size="B300">{revealed ? 'Hide key' : 'Reveal key'}</Text>
        </Button>
      </Box>
    </Box>
  );
}
