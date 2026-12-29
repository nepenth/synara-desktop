import React, { FormEventHandler, ReactNode, useCallback, useState } from 'react';
import { Icon, Icons, Box, Button, Spinner, Text } from './ui';
import { config } from '../theme';
import { PasswordInput } from './password-input';
import { InlineMessage } from './inline-message';
import { ConfirmDialog } from './confirm-dialog';
import { showToast } from './toast';
import { copyToClipboard } from '../utils/dom';
import { AsyncStatus, useAsyncCallback } from '../hooks/useAsyncCallback';
import { useNativeSecretStorage } from '../hooks/useNativeSecretStorage';
import {
  announceNativeSecretStorageChanged,
  bootstrapNativeSecretStorage,
  NativeSecretStorageSetup,
  NativeSecretStorageStatus,
  resetNativeSecretStorage,
  unlockNativeSecretStorage,
} from '../features/secret-storage/nativeSecretStorage';
import { InfoCard } from './info-card';
import { composerErrorMessage } from '../features/room/composerSendError';

function RecoveryKeyReveal({ recoveryKey, onDone }: { recoveryKey: string; onDone: () => void }) {
  const [copied, setCopied] = useState(false);
  const [revealed, setRevealed] = useState(false);

  const handleCopy = () => {
    void copyToClipboard(recoveryKey).then((ok) => {
      if (ok) {
        setCopied(true);
        showToast('Recovery key copied.', { tone: 'success' });
      } else {
        showToast('Could not copy recovery key. Select it above and copy manually.', {
          tone: 'critical',
        });
      }
    });
  };

  const handleDownload = () => {
    const blob = new Blob([`${recoveryKey}\n`], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = 'synara-recovery-key.txt';
    link.style.display = 'none';
    document.body.append(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 10_000);
    showToast('Recovery key download started.', { tone: 'success' });
  };

  return (
    <Box direction="Column" gap="200">
      <InlineMessage tone="success">
        Recovery is ready. Copy or save this recovery key now — it will not be shown again once you
        continue.
      </InlineMessage>
      <Box
        alignItems="Center"
        justifyContent="SpaceBetween"
        gap="200"
        style={{
          padding: config.space.S300,
          borderRadius: config.radii.R300,
          backgroundColor: 'var(--synara-well-background, transparent)',
          border: `1px solid var(--synara-control-outline, currentColor)`,
          userSelect: revealed ? 'all' : 'none',
        }}
      >
        <Text size="T200" style={{ fontFamily: 'var(--font-mono)', wordBreak: 'break-all' }}>
          {revealed ? recoveryKey : '•••• •••• •••• •••• •••• •••• •••• ••••'}
        </Text>
        <Button
          type="button"
          size="300"
          radii="300"
          variant="Secondary"
          fill="Soft"
          outlined
          before={<Icon size="100" src={revealed ? Icons.EyeBlind : Icons.Eye} />}
          onClick={() => setRevealed((prev) => !prev)}
        >
          <Text size="B300">{revealed ? 'Hide' : 'Reveal'}</Text>
        </Button>
      </Box>
      <Box gap="200" wrap="Wrap">
        <Button
          type="button"
          size="300"
          radii="300"
          variant="Primary"
          fill="Solid"
          before={<Icon size="100" src={copied ? Icons.Check : Icons.Link} />}
          onClick={handleCopy}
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
          before={<Icon size="100" src={Icons.Download} />}
          onClick={handleDownload}
        >
          <Text size="B300">Save key file</Text>
        </Button>
        <Button
          type="button"
          size="300"
          radii="300"
          variant="Secondary"
          fill="Soft"
          outlined
          onClick={onDone}
        >
          <Text size="B300">I’ve saved my recovery key</Text>
        </Button>
      </Box>
    </Box>
  );
}

type NativeSecretStorageActionProps = {
  status?: NativeSecretStorageStatus;
  onComplete?: (result: NativeSecretStorageSetup) => void;
  onPendingKeyChange?: (pending: boolean) => void;
  allowReset?: boolean;
};

export function NativeSecretStorageAction({
  status,
  onComplete,
  onPendingKeyChange,
  allowReset = false,
}: NativeSecretStorageActionProps) {
  const [resetting, setResetting] = useState(false);
  const [confirmReplace, setConfirmReplace] = useState(false);
  const [pendingKeyResult, setPendingKeyResult] = useState<NativeSecretStorageSetup | null>(null);
  const action = resetting ? 'reset' : (status?.action ?? 'none');
  const [operationState, runOperation] = useAsyncCallback<
    NativeSecretStorageSetup,
    Error,
    [string]
  >(
    useCallback(
      async (value) => {
        if (action === 'bootstrap_required') {
          return bootstrapNativeSecretStorage(value, { deferAnnounce: true });
        }
        if (action === 'unlock_required') return unlockNativeSecretStorage(value);
        return resetNativeSecretStorage(value, { deferAnnounce: true });
      },
      [action]
    )
  );
  const working = operationState.status === AsyncStatus.Loading;
  const setup = action === 'bootstrap_required' || action === 'reset';

  const handleSubmit: FormEventHandler<HTMLFormElement> = (event) => {
    event.preventDefault();
    if (working) return;
    const form = event.currentTarget;
    const input = form.elements.namedItem('secretStorageInput') as HTMLInputElement | null;
    const confirm = form.elements.namedItem('confirmSecretStorageInput') as HTMLInputElement | null;
    if (!input?.value) return;
    if (confirm && input.value !== confirm.value) {
      confirm.setCustomValidity('Recovery passphrases do not match.');
      confirm.reportValidity();
      return;
    }
    confirm?.setCustomValidity('');
    runOperation(input.value)
      .then((result) => {
        input.value = '';
        if (confirm) confirm.value = '';
        if (result.recoveryKey) {
          setPendingKeyResult(result);
          onPendingKeyChange?.(true);
        } else {
          if (action !== 'unlock_required') {
            announceNativeSecretStorageChanged();
          }
          setResetting(false);
          onComplete?.(result);
        }
      })
      .catch(() => undefined);
  };

  if (pendingKeyResult?.recoveryKey) {
    return (
      <RecoveryKeyReveal
        recoveryKey={pendingKeyResult.recoveryKey}
        onDone={() => {
          const completed = pendingKeyResult;
          setPendingKeyResult(null);
          onPendingKeyChange?.(false);
          setResetting(false);
          announceNativeSecretStorageChanged();
          onComplete?.(completed);
        }}
      />
    );
  }

  if (!status) {
    return null;
  }

  if (action === 'none' && !resetting) {
    return allowReset ? (
      <>
        <Button
          size="300"
          radii="300"
          fill="Soft"
          outlined
          variant="Warning"
          onClick={() => setConfirmReplace(true)}
        >
          <Text size="B300">Replace recovery key</Text>
        </Button>
        {confirmReplace && (
          <ConfirmDialog
            title="Replace recovery key?"
            description="Creating a new recovery key replaces the previous backup key on this account. Save the new recovery key safely so you do not lose access to encrypted message history."
            confirmLabel="Replace recovery key"
            tone="critical"
            onConfirm={() => {
              setConfirmReplace(false);
              setResetting(true);
            }}
            onCancel={() => setConfirmReplace(false)}
          />
        )}
      </>
    ) : null;
  }

  return (
    <Box as="form" onSubmit={handleSubmit} direction="Column" gap="200">
      <Text size="T200">
        {action === 'unlock_required'
          ? 'Enter your recovery key or recovery passphrase to import encrypted account secrets into this device.'
          : 'Choose a recovery passphrase. Synara will display your one-time recovery key next so you can copy or save it safely.'}
      </Text>
      <Box direction="Column" gap="100">
        <Text as="label" htmlFor="secret-storage-passphrase" size="L400">
          {action === 'unlock_required' ? 'Recovery Key or Passphrase' : 'Recovery Passphrase'}
        </Text>
        <PasswordInput
          id="secret-storage-passphrase"
          name="secretStorageInput"
          size="400"
          variant="Secondary"
          radii="300"
          required
          autoFocus
          readOnly={working}
        />
      </Box>
      {setup && (
        <Box direction="Column" gap="100">
          <Text as="label" htmlFor="secret-storage-confirm-passphrase" size="L400">
            Confirm Recovery Passphrase
          </Text>
          <PasswordInput
            id="secret-storage-confirm-passphrase"
            name="confirmSecretStorageInput"
            size="400"
            variant="Secondary"
            radii="300"
            required
            readOnly={working}
            onChange={(event) => event.currentTarget.setCustomValidity('')}
          />
        </Box>
      )}
      <Box gap="200">
        <Button
          type="submit"
          variant={action === 'reset' ? 'Critical' : 'Primary'}
          fill={action === 'reset' ? 'Soft' : 'Solid'}
          outlined={action === 'reset'}
          disabled={working}
          before={working && <Spinner size="200" variant="Secondary" fill="Soft" />}
        >
          <Text size="B400">
            {action === 'unlock_required'
              ? 'Unlock & Import'
              : action === 'reset'
                ? 'Replace Recovery Key'
                : 'Set Up Recovery'}
          </Text>
        </Button>
        {action === 'reset' && (
          <Button
            type="button"
            variant="Secondary"
            fill="Soft"
            outlined
            radii="300"
            disabled={working}
            onClick={() => setResetting(false)}
          >
            <Text size="B400">Cancel</Text>
          </Button>
        )}
      </Box>
      {operationState.status === AsyncStatus.Error && (
        <InlineMessage tone="critical">
          {composerErrorMessage(
            operationState.error,
            'Synara could not update secret storage. Try again.'
          )}
        </InlineMessage>
      )}
    </Box>
  );
}

export function NativeSecretStorageTile() {
  const { status, loading, error, refresh } = useNativeSecretStorage();
  const [holdingKey, setHoldingKey] = useState(false);

  return (
    <InfoCard
      variant="Surface"
      title="Secure Backup & Recovery"
      settingRow
      description={
        status?.unlocked
          ? 'Secret storage is unlocked and account recovery secrets are available on this device.'
          : 'Set up or unlock secret storage to recover verification and encryption backup.'
      }
      after={
        loading ? (
          <Spinner size="100" variant="Secondary" fill="Soft" />
        ) : (
          <Text size="L400">{status?.unlocked ? 'Ready' : 'Action Required'}</Text>
        )
      }
    >
      {status && (
        <>
          <Text size="T200">
            Default key: {status.defaultKeySet ? 'configured' : 'not configured'} · Passphrase:{' '}
            {status.passphraseConfigured ? 'configured' : 'not configured'}
          </Text>
          {status.missingSecrets.length > 0 && (
            <Text size="T200">
              Missing protected data: {status.missingSecrets.length} required item
              {status.missingSecrets.length === 1 ? '' : 's'}.
            </Text>
          )}
        </>
      )}
      {status?.action === 'bootstrap_required' && !status.bootstrapReady && !holdingKey ? (
        <Text size="T200">
          Set up device verification first so its identity can be protected by secret storage.
        </Text>
      ) : status || holdingKey ? (
        <NativeSecretStorageAction
          status={status}
          allowReset
          onPendingKeyChange={setHoldingKey}
          onComplete={() => {
            setHoldingKey(false);
            refresh();
          }}
        />
      ) : null}
      {error && !holdingKey && <InlineMessage tone="critical">{error}</InlineMessage>}
    </InfoCard>
  );
}

export function NativeSecretStorageGate({
  children,
}: {
  children: (refresh: () => void) => ReactNode;
}) {
  const { status, loading, error, refresh } = useNativeSecretStorage();
  const [holdingKey, setHoldingKey] = useState(false);

  if (loading && !holdingKey) return <Spinner size="200" variant="Secondary" />;
  if ((error || !status) && !holdingKey) {
    return (
      <Box direction="Column" gap="200" alignItems="Start">
        <InlineMessage tone="critical">Couldn’t check recovery status. Try again.</InlineMessage>
        <Button size="300" radii="300" variant="Secondary" fill="Soft" outlined onClick={refresh}>
          <Text size="B300">Retry</Text>
        </Button>
      </Box>
    );
  }
  if ((status && !status.unlocked) || holdingKey) {
    return (
      <NativeSecretStorageAction
        status={status}
        onPendingKeyChange={setHoldingKey}
        onComplete={() => {
          setHoldingKey(false);
          refresh();
        }}
      />
    );
  }
  return <>{children(refresh)}</>;
}
