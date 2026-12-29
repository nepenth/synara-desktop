import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Box, Text } from 'folds';
import { SettingTile } from '../../../components/setting-tile';
import { composerErrorMessage } from '../../room/composerSendError';
import {
  getNativeX509IdentityStatus,
  importNativeX509Ca,
  importNativeX509Signer,
  reloadNativeSession,
  removeNativeX509Ca,
  setNativeX509IdentityEnabled,
  type NativeX509IdentityStatus,
} from './nativeX509Identity';
import { InlineMessage } from '../../../components/inline-message';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { SettingsDestructiveButton, SettingsTonalButton } from '../styles.css';
import { Button, Spinner, Switch } from '../../../components/ui';

const EMPTY_STATUS: NativeX509IdentityStatus = {
  enabled: false,
  hasCa: false,
  cas: [],
  signerImported: false,
  verifierConfigured: false,
  reloadRequired: false,
  certificateVerifiedIdentities: [],
};

export function X509IdentityCard() {
  const [confirmRemoveCa, setConfirmRemoveCa] = useState<{
    label: string;
    fingerprint: string;
  } | null>(null);
  const [confirmReloadSession, setConfirmReloadSession] = useState(false);
  const [status, setStatus] = useState<NativeX509IdentityStatus>(EMPTY_STATUS);
  const [busy, setBusy] = useState(false);
  const [removingCa, setRemovingCa] = useState(false);
  const [error, setError] = useState<string>();
  const requestIdRef = useRef(0);

  const runAction = useCallback(
    async (
      fn: () => Promise<NativeX509IdentityStatus>,
      fallbackError: string,
      options?: { isRemove?: boolean; onSuccess?: () => void }
    ) => {
      const requestId = ++requestIdRef.current;
      setBusy(true);
      if (options?.isRemove) setRemovingCa(true);
      setError(undefined);
      try {
        const next = await fn();
        if (requestId === requestIdRef.current) {
          setStatus(next);
          options?.onSuccess?.();
        }
      } catch (err) {
        if (requestId === requestIdRef.current) {
          setError(composerErrorMessage(err, fallbackError));
        }
      } finally {
        if (requestId === requestIdRef.current) {
          setBusy(false);
          if (options?.isRemove) setRemovingCa(false);
        }
      }
    },
    []
  );

  const loadStatus = useCallback(
    () => runAction(() => getNativeX509IdentityStatus(), 'Could not load X.509 identity status.'),
    [runAction]
  );
  const setEnabled = useCallback(
    (enabled: boolean) =>
      runAction(
        () => setNativeX509IdentityEnabled(enabled),
        'Could not update X.509 identity setting.'
      ),
    [runAction]
  );
  const importCa = useCallback(
    () => runAction(() => importNativeX509Ca(), 'Could not import certificate authority.'),
    [runAction]
  );
  const removeCa = useCallback(
    (fingerprint: string) =>
      runAction(() => removeNativeX509Ca(fingerprint), 'Could not remove certificate authority.', {
        isRemove: true,
        onSuccess: () => setConfirmRemoveCa(null),
      }),
    [runAction]
  );
  const importSigner = useCallback(
    () => runAction(() => importNativeX509Signer(), 'Could not import signing certificate.'),
    [runAction]
  );

  useEffect(() => {
    void loadStatus();
  }, [loadStatus]);

  const enableHint = !status.hasCa
    ? 'Import a certificate authority first. Turning this on without a CA does nothing.'
    : undefined;

  return (
    <Box direction="Column" gap="400">
      <SettingTile
        title="X.509 identity (experimental)"
        description="Sit beside emoji verification. Trusts whoever the imported CA issued a Matrix ID for — including bots — via matrix:u/… or email SAN. Enabling this shares encrypted room keys with those users’ devices without an emoji prompt. A CA-re-signed identity reset is accepted without the usual pin warning; that is not the same as comparing emoji. Changes apply after a session reload."
        after={
          <Switch
            variant="Primary"
            value={status.enabled}
            onChange={(enabled) => void setEnabled(enabled)}
            disabled={busy}
          />
        }
      />
      {enableHint && (
        <Text size="T200" priority="300">
          {enableHint}
        </Text>
      )}
      <Box gap="200" wrap="Wrap">
        <Button
          className={SettingsTonalButton}
          size="300"
          radii="300"
          variant="Secondary"
          fill="Soft"
          outlined
          disabled={busy}
          onClick={() => void importCa()}
        >
          <Text size="B300">Import CA</Text>
        </Button>
        <Button
          className={SettingsTonalButton}
          size="300"
          radii="300"
          variant="Secondary"
          fill="Soft"
          outlined
          disabled={busy}
          onClick={() => void importSigner()}
        >
          <Text size="B300">{status.signerImported ? 'Replace signer' : 'Import signer'}</Text>
        </Button>
        {status.reloadRequired && (
          <Button
            size="300"
            radii="300"
            variant="Primary"
            onClick={() => setConfirmReloadSession(true)}
          >
            <Text size="B300">Reload session</Text>
          </Button>
        )}
        {busy && <Spinner size="200" variant="Secondary" />}
      </Box>
      {status.cas.length > 0 && (
        <Box direction="Column" gap="200">
          <Text size="L400">Imported certificate authorities</Text>
          {status.cas.map((ca) => (
            <Box key={ca.fingerprint} gap="200" alignItems="Center" wrap="Wrap">
              <Text size="T200" style={{ minWidth: 0, flex: '1 1 12rem' }}>
                {ca.label}
                <Text as="span" size="Inherit" priority="300">
                  {' '}
                  {ca.fingerprint}
                </Text>
              </Text>
              <Button
                className={SettingsDestructiveButton}
                size="300"
                variant="Critical"
                fill="Soft"
                outlined
                radii="300"
                onClick={() => setConfirmRemoveCa({ label: ca.label, fingerprint: ca.fingerprint })}
                disabled={busy}
                aria-label={`Remove certificate authority ${ca.label}`}
              >
                <Text size="B300">Remove</Text>
              </Button>
            </Box>
          ))}
        </Box>
      )}
      <SettingTile title="Certificate-verified identities">
        {status.certificateVerifiedIdentities.length === 0 ? (
          <Text size="T200" priority="300">
            None while this is off, or no CA-signed users are in joined rooms yet.
          </Text>
        ) : (
          status.certificateVerifiedIdentities.map((userId) => (
            <Text key={userId} size="T200">
              {userId}
            </Text>
          ))
        )}
      </SettingTile>
      {status.verifierConfigured && (
        <Text size="T200" priority="300">
          This session is currently using the imported CA for identity trust.
        </Text>
      )}
      {error && <InlineMessage tone="critical">{error}</InlineMessage>}
      {confirmReloadSession && (
        <ConfirmDialog
          title="Reload session?"
          description="Reloading applies your X.509 certificate settings and briefly reconnects Synara."
          confirmLabel="Reload session"
          tone="primary"
          onConfirm={() => {
            setConfirmReloadSession(false);
            reloadNativeSession();
          }}
          onCancel={() => setConfirmReloadSession(false)}
        />
      )}
      {confirmRemoveCa && (
        <ConfirmDialog
          title={`Remove certificate authority "${confirmRemoveCa.label}"?`}
          description="Users verified solely through this certificate authority will no longer be trusted automatically after the next session reload."
          confirmLabel="Remove CA"
          busyLabel="Removing…"
          tone="critical"
          busy={removingCa}
          error={removingCa ? undefined : error}
          onConfirm={() => void removeCa(confirmRemoveCa.fingerprint)}
          onCancel={() => setConfirmRemoveCa(null)}
        />
      )}
    </Box>
  );
}
