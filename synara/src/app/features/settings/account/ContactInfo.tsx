import React, { FormEventHandler, useCallback, useEffect, useId, useState } from 'react';
import { Box, Text, Chip, Button, Input, Icon, Icons } from 'folds';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle, SettingsInputChip, SettingsTonalButton } from '../styles.css';
import { SettingTile } from '../../../components/setting-tile';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import {
  nativeThreepidAddEmail,
  nativeThreepidAddEmailPassword,
  nativeThreepidDelete,
  nativeThreepidRequestEmailToken,
  nativeThreepidSnapshot,
} from './nativeThreepid';
import { SettingsSection } from '../../../components/settings-layout';
import { InlineMessage } from '../../../components/inline-message';
import { PasswordInput } from '../../../components/password-input';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { composerErrorMessage } from '../../room/composerSendError';
import { Spinner } from '../../../components/ui';

export function ContactInformation() {
  return <NativeContactInformation />;
}

function NativeContactInformation() {
  const [emails, setEmails] = useState<string[]>([]);
  const [loadingEmails, setLoadingEmails] = useState(true);
  const [loadFailed, setLoadFailed] = useState(false);
  const [emailDraft, setEmailDraft] = useState('');
  const [password, setPassword] = useState('');
  const [needsPassword, setNeedsPassword] = useState(false);
  const [confirmRemoveEmail, setConfirmRemoveEmail] = useState<string | null>(null);
  const [removeError, setRemoveError] = useState<string>();
  const [message, setMessage] = useState<{ tone: 'info' | 'success' | 'critical'; text: string }>();
  const emailId = useId();
  const passwordId = useId();

  const refresh = useCallback(async () => {
    setLoadingEmails(true);
    setLoadFailed(false);
    try {
      setEmails(await nativeThreepidSnapshot());
    } catch {
      setLoadFailed(true);
      setMessage({ tone: 'critical', text: 'Contact addresses could not be loaded.' });
    } finally {
      setLoadingEmails(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const [deleteState, remove] = useAsyncCallback(
    useCallback(
      async (address: string) => {
        setRemoveError(undefined);
        try {
          await nativeThreepidDelete(address);
          setConfirmRemoveEmail(null);
          setMessage({ tone: 'success', text: 'Email removed.' });
          await refresh();
        } catch (err) {
          setRemoveError(
            composerErrorMessage(err, 'Could not remove this email address. Try again.')
          );
        }
      },
      [refresh]
    )
  );

  const [addState, addEmail] = useAsyncCallback(
    useCallback(async () => {
      const email = emailDraft.trim();
      if (!email) return;
      setMessage(undefined);
      try {
        await nativeThreepidRequestEmailToken(email);
        const add = await nativeThreepidAddEmail();
        if (add.status === 'authenticationRequired') {
          setNeedsPassword(true);
          setMessage({
            tone: 'info',
            text: 'Enter your account password to confirm this email.',
          });
          return;
        }
        setEmailDraft('');
        setNeedsPassword(false);
        setMessage({ tone: 'success', text: 'Email attached.' });
        await refresh();
      } catch (err) {
        setMessage({
          tone: 'critical',
          text: composerErrorMessage(
            err,
            'Could not add this email address. Check the address and try again.'
          ),
        });
      }
    }, [emailDraft, refresh])
  );

  const [passwordState, confirmPassword] = useAsyncCallback(
    useCallback(async () => {
      setMessage(undefined);
      try {
        const add = await nativeThreepidAddEmailPassword(password);
        if (add.status !== 'ok') {
          setMessage({
            tone: 'critical',
            text: 'Could not confirm this email. Check your password and try again.',
          });
          return;
        }
        setPassword('');
        setEmailDraft('');
        setNeedsPassword(false);
        setMessage({ tone: 'success', text: 'Email attached.' });
        await refresh();
      } catch (err) {
        setMessage({
          tone: 'critical',
          text: composerErrorMessage(
            err,
            'Could not confirm this email. Check your password and try again.'
          ),
        });
      }
    }, [password, refresh])
  );

  const busy =
    deleteState.status === AsyncStatus.Loading ||
    addState.status === AsyncStatus.Loading ||
    passwordState.status === AsyncStatus.Loading;

  const handleAddSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (!busy && emailDraft.trim()) void addEmail();
  };

  const handlePasswordSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (!busy && password) void confirmPassword();
  };

  return (
    <SettingsSection title="Contact">
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile title="Email" description="Email addresses attached to your account.">
          <Box direction="Column" gap="300">
            {loadingEmails && emails.length === 0 ? (
              <Box alignItems="Center" gap="200">
                <Spinner variant="Secondary" size="200" />
                <Text size="T200" priority="300">
                  Loading email addresses…
                </Text>
              </Box>
            ) : emails.length === 0 && !loadFailed ? (
              <Text size="T200" priority="300">
                No email addresses attached yet.
              </Text>
            ) : (
              <Box wrap="Wrap" gap="200">
                {emails.map((address) => (
                  <Chip
                    className={SettingsInputChip}
                    key={address}
                    as="button"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    radii="Pill"
                    after={<Icon src={Icons.Cross} size="100" />}
                    onClick={() => {
                      setRemoveError(undefined);
                      setConfirmRemoveEmail(address);
                    }}
                    disabled={busy}
                    aria-label={`Remove email ${address}`}
                  >
                    <Text size="T200">{address}</Text>
                  </Chip>
                ))}
              </Box>
            )}
            <Box as="form" onSubmit={handleAddSubmit} gap="200" alignItems="End">
              <Box grow="Yes" direction="Column" gap="100">
                <Text as="label" size="L400" priority="300" htmlFor={emailId}>
                  Add an email
                </Text>
                <Input
                  id={emailId}
                  type="email"
                  value={emailDraft}
                  onChange={(evt) => setEmailDraft(evt.currentTarget.value)}
                  variant="Secondary"
                  outlined
                  radii="300"
                  placeholder="you@example.org"
                  readOnly={busy}
                />
              </Box>
              <Button
                className={SettingsTonalButton}
                type="submit"
                size="400"
                variant="Secondary"
                fill="Soft"
                outlined
                radii="300"
                before={<Icon size="100" src={Icons.Plus} />}
                disabled={busy || !emailDraft.trim()}
              >
                {addState.status === AsyncStatus.Loading && (
                  <Spinner variant="Secondary" size="300" />
                )}
                <Text size="B400">Add</Text>
              </Button>
            </Box>
            {needsPassword && (
              <Box as="form" onSubmit={handlePasswordSubmit} gap="200" alignItems="End">
                <Box grow="Yes" direction="Column" gap="100">
                  <Text as="label" size="L400" priority="300" htmlFor={passwordId}>
                    Account password
                  </Text>
                  <PasswordInput
                    id={passwordId}
                    size="400"
                    value={password}
                    onChange={(evt) => setPassword(evt.currentTarget.value)}
                    variant="Secondary"
                    outlined
                    radii="300"
                    autoComplete="current-password"
                    readOnly={busy}
                  />
                </Box>
                <Button
                  className={SettingsTonalButton}
                  type="submit"
                  size="400"
                  variant="Primary"
                  fill="Solid"
                  radii="300"
                  disabled={busy || !password}
                >
                  {passwordState.status === AsyncStatus.Loading && (
                    <Spinner variant="Primary" fill="Solid" size="300" />
                  )}
                  <Text size="B400">Confirm email</Text>
                </Button>
              </Box>
            )}
            {message && (
              <Box alignItems="Center" gap="200" wrap="Wrap">
                <InlineMessage tone={message.tone}>{message.text}</InlineMessage>
                {loadFailed && (
                  <Button
                    className={SettingsTonalButton}
                    type="button"
                    size="300"
                    radii="300"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    onClick={() => void refresh()}
                  >
                    <Text size="B300">Retry</Text>
                  </Button>
                )}
              </Box>
            )}
          </Box>
        </SettingTile>
      </SequenceCard>
      {confirmRemoveEmail && (
        <ConfirmDialog
          title={`Remove ${confirmRemoveEmail}?`}
          description="You will no longer be able to use this email address to recover or identify your account."
          confirmLabel="Remove email"
          busyLabel="Removing…"
          tone="critical"
          busy={deleteState.status === AsyncStatus.Loading}
          error={removeError}
          onConfirm={() => void remove(confirmRemoveEmail)}
          onCancel={() => {
            setRemoveError(undefined);
            setConfirmRemoveEmail(null);
          }}
        />
      )}
    </SettingsSection>
  );
}
