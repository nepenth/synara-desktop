import { Text } from 'folds';
import React, { useCallback, useState } from 'react';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { InlineMessage } from '../../../components/inline-message';
import { composerErrorMessage } from '../../room/composerSendError';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle } from '../../room-settings/styles.css';
import { SettingsTonalButton } from '../../settings/styles.css';
import { SettingTile } from '../../../components/setting-tile';
import { StateEvent } from '../../../../types/matrix/room';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { useRoom } from '../../../hooks/useRoom';
import { useStateEvent } from '../../../hooks/useStateEvent';
import { RoomPermissionsAPI } from '../../../hooks/useRoomPermissions';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom, getSharedSettings } from '../../../state/settings';
import { useNativeRoomSummary } from '../../../state/room-list/roomList';
import {
  desktopUsesNativeStateEventOwner,
  enableRoomEncryptedStateWithNativeOwner,
} from '../../../components/nativeStateEventOwner';
import { pushEncryptedStateEventsSetting } from '../../settings/encryptedStateEvents';

import { sendNativeStateEvent } from '../../../native/nativeCommands';
import { Badge, Button, Spinner } from '../../../components/ui';
const ROOM_ENC_ALGO = 'm.megolm.v1.aes-sha2';

const encryptionContentRequestsState = (content?: {
  algorithm?: string;
  encrypt_state_events?: boolean;
  'io.element.msc4362.encrypt_state_events'?: boolean;
}): boolean =>
  content?.encrypt_state_events === true ||
  content?.['io.element.msc4362.encrypt_state_events'] === true;

type RoomEncryptionProps = {
  permissions: RoomPermissionsAPI;
};
export function RoomEncryption({ permissions }: RoomEncryptionProps) {
  const room = useRoom();
  const [encryptedStateEventsSetting] = useSetting(settingsAtom, 'encryptedStateEvents');
  const nativeSummary = useNativeRoomSummary(room.roomId);

  const canEnable = permissions.stateEvent(StateEvent.RoomEncryption);
  const content = useStateEvent(room, StateEvent.RoomEncryption)?.getContent<{
    algorithm: string;
    encrypt_state_events?: boolean;
    'io.element.msc4362.encrypt_state_events'?: boolean;
  }>();
  const enabled =
    content?.algorithm === ROOM_ENC_ALGO || nativeSummary?.encryptionStatus === 'encrypted';
  const stateEncrypted =
    encryptionContentRequestsState(content) || nativeSummary?.stateEncrypted === true;
  const isCallRoom = nativeSummary?.isCall === true;
  const showStateOptIn = enabled && !stateEncrypted && encryptedStateEventsSetting && !isCallRoom;

  const [enableState, enable] = useAsyncCallback(
    useCallback(async () => {
      await pushEncryptedStateEventsSetting(getSharedSettings().encryptedStateEvents);
      if (desktopUsesNativeStateEventOwner()) {
        await enableRoomEncryptedStateWithNativeOwner(room.roomId, false);
        return;
      }
      await sendNativeStateEvent(room.roomId, StateEvent.RoomEncryption as any, {
        algorithm: ROOM_ENC_ALGO,
      });
    }, [room.roomId])
  );

  const [optInState, optIn] = useAsyncCallback(
    useCallback(async () => {
      await pushEncryptedStateEventsSetting(getSharedSettings().encryptedStateEvents);
      if (desktopUsesNativeStateEventOwner()) {
        await enableRoomEncryptedStateWithNativeOwner(room.roomId, true);
        return;
      }
      await sendNativeStateEvent(room.roomId, StateEvent.RoomEncryption as any, {
        algorithm: ROOM_ENC_ALGO,
        encrypt_state_events: true,
        'io.element.msc4362.encrypt_state_events': true,
      });
    }, [room.roomId])
  );

  const enabling = enableState.status === AsyncStatus.Loading;
  const optingIn = optInState.status === AsyncStatus.Loading;

  const [prompt, setPrompt] = useState(false);
  const [optInPrompt, setOptInPrompt] = useState(false);

  const handleEnable = () => {
    enable()
      .then(() => setPrompt(false))
      .catch(() => undefined);
  };

  const handleOptIn = () => {
    optIn()
      .then(() => setOptInPrompt(false))
      .catch(() => undefined);
  };

  return (
    <SequenceCard
      className={SequenceCardStyle}
      variant="SurfaceVariant"
      direction="Column"
      gap="400"
    >
      <SettingTile
        title="Room Encryption"
        description={
          enabled
            ? 'Messages in this room are protected by end-to-end encryption.'
            : 'Once enabled, encryption cannot be disabled!'
        }
        after={
          enabled ? (
            <Badge size="500" variant="Success" fill="Solid" radii="300">
              <Text size="L400">Enabled</Text>
            </Badge>
          ) : (
            <Button
              size="300"
              variant="Primary"
              fill="Solid"
              radii="300"
              disabled={!canEnable}
              onClick={() => setPrompt(true)}
              before={enabling && <Spinner size="100" variant="Primary" fill="Solid" />}
            >
              <Text size="B300">Enable</Text>
            </Button>
          )
        }
      >
        {enableState.status === AsyncStatus.Error && (
          <InlineMessage tone="critical">
            {composerErrorMessage(
              enableState.error,
              'Could not enable room encryption. Try again.'
            )}
          </InlineMessage>
        )}
        {prompt && (
          <ConfirmDialog
            title="Enable room encryption?"
            description="Once enabled, end-to-end encryption cannot be disabled for this room."
            confirmLabel="Enable E2E Encryption"
            busyLabel="Enabling…"
            tone="primary"
            busy={enabling}
            error={
              enableState.status === AsyncStatus.Error
                ? composerErrorMessage(
                    enableState.error,
                    'Could not enable room encryption. Try again.'
                  )
                : undefined
            }
            onConfirm={handleEnable}
            onCancel={() => setPrompt(false)}
          />
        )}
      </SettingTile>
      {stateEncrypted && (
        <SettingTile
          title="Encrypted state events"
          description="This room encrypts eligible state (name, topic, avatar, pins). Older clients will not see that chrome. This cannot be turned off."
          after={
            <Badge size="500" variant="Success" fill="Solid" radii="300">
              <Text size="L400">Enabled</Text>
            </Badge>
          }
        />
      )}
      {showStateOptIn && (
        <SettingTile
          title="Encrypt state events"
          description="Experimental. Older clients will not see this room's name, topic, or avatar. Cannot be disabled after opt-in. This device will still decrypt rooms that already have the flag if you turn the account setting off."
          after={
            <Button
              className={SettingsTonalButton}
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              disabled={!canEnable || optingIn}
              onClick={() => setOptInPrompt(true)}
              before={optingIn && <Spinner size="100" variant="Secondary" fill="Solid" />}
            >
              <Text size="B300">Encrypt state events</Text>
            </Button>
          }
        >
          {optInState.status === AsyncStatus.Error && (
            <InlineMessage tone="critical">
              {composerErrorMessage(
                optInState.error,
                'Could not enable encrypted state events. Try again.'
              )}
            </InlineMessage>
          )}
          {optInPrompt && (
            <ConfirmDialog
              title="Encrypt state events?"
              description="Eligible state events will be encrypted. Older clients will lose room name, topic, and avatar. This cannot be turned off."
              confirmLabel="Encrypt state events"
              busyLabel="Enabling…"
              tone="primary"
              busy={optingIn}
              error={
                optInState.status === AsyncStatus.Error
                  ? composerErrorMessage(
                      optInState.error,
                      'Could not enable encrypted state events. Try again.'
                    )
                  : undefined
              }
              onConfirm={handleOptIn}
              onCancel={() => setOptInPrompt(false)}
            />
          )}
        </SettingTile>
      )}
    </SequenceCard>
  );
}
