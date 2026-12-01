import React, { useCallback } from 'react';
import { ConfirmDialog } from './confirm-dialog';
import { InlineMessage } from './inline-message';
import { AsyncStatus, useAsyncCallback } from '../hooks/useAsyncCallback';
import {
  attemptLogout,
  LOGOUT_RETRY_COPY,
  type LogoutAttemptOutcome,
} from '../../client/initMatrix';
import { useCrossSigningActive } from '../hooks/useCrossSigning';
import { InfoCard } from './info-card';
import { useDeviceList } from '../hooks/useDeviceList';
import {
  isLastSignedInDevice,
  LAST_DEVICE_LOGOUT_TITLE,
  LAST_DEVICE_LOGOUT_WARNING,
  LOGOUT_LOCAL_DATA_DESCRIPTION,
} from './logoutLastDevice';

import { getNativeRooms, nativeSession } from '../native/nativeSession';

type LogoutDialogProps = {
  onClose: () => void;
};

/** "Log out of Synara?" with the key-safety advisories, on the shared confirm pattern. */
export function LogoutDialog({ onClose }: LogoutDialogProps) {
  const hasEncryptedRoom = !!getNativeRooms().find((room) => room.hasEncryptionStateEvent());
  const crossSigningActive = useCrossSigningActive();
  const [deviceSnapshot] = useDeviceList();
  const lastSignedInDevice = isLastSignedInDevice(deviceSnapshot) === true;

  const [logoutState, logout] = useAsyncCallback<LogoutAttemptOutcome, Error, []>(
    // The user confirmed this dialog: the only path that deletes local data.
    useCallback(() => attemptLogout(nativeSession(), { wipeLocalData: true }), [])
  );

  const ongoingLogout = logoutState.status === AsyncStatus.Loading;
  // attemptLogout resolves `retry` for a rejected or incomplete native
  // logout; an unexpected throw is treated the same way.
  const logoutNeedsRetry =
    (logoutState.status === AsyncStatus.Success && logoutState.data === 'retry') ||
    logoutState.status === AsyncStatus.Error;

  return (
    <ConfirmDialog
      title="Log out of Synara?"
      description={LOGOUT_LOCAL_DATA_DESCRIPTION}
      confirmLabel={logoutNeedsRetry ? 'Retry log out' : 'Log out'}
      busyLabel="Logging out…"
      tone="critical"
      busy={ongoingLogout}
      onConfirm={() => {
        // The outcome lands in logoutState; `retry` renders LOGOUT_RETRY_COPY.
        void logout();
      }}
      onCancel={onClose}
    >
      {hasEncryptedRoom &&
        (crossSigningActive ? (
          deviceSnapshot?.ownVerification === 'unverified' &&
          (deviceSnapshot.ownVerificationDetail === 'stale_signature' ? (
            // Verifying cannot fix a stale signature; a new session can.
            <InfoCard
              variant="Warning"
              title="This device was never verified"
              description="Messages it decrypted may not be in your key backup, so you may not be able to read them again. It can't be verified as it is; logging in again creates a new session that can."
            />
          ) : (
            <InfoCard
              variant="Warning"
              title="Verify this device before logging out"
              description="Messages this unverified device decrypted may not be in your key backup. After logging out you may not be able to read them again."
            />
          ))
        ) : (
          <InfoCard
            variant="Warning"
            title="Back up your keys before logging out"
            description="Set up device verification or export your encrypted data from Settings so you keep access to your messages."
          />
        ))}
      {lastSignedInDevice && (
        <InfoCard
          variant="Warning"
          title={LAST_DEVICE_LOGOUT_TITLE}
          description={LAST_DEVICE_LOGOUT_WARNING}
        />
      )}
      {logoutNeedsRetry && <InlineMessage tone="critical">{LOGOUT_RETRY_COPY}</InlineMessage>}
    </ConfirmDialog>
  );
}
