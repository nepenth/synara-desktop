import { Icon, Icons, Box, Button, Input, Spinner, Switch, Text } from '../../components/ui';
import { color, config } from '../../theme';
import React, { FormEventHandler, useCallback, useState } from 'react';
import type { MatrixError } from '../../utils/matrix';
import { useNavigate } from 'react-router-dom';
import { SettingTile } from '../../components/setting-tile';
import { SequenceCard } from '../../components/sequence-card';
import { isUserId } from '../../utils/matrix';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { useAlive } from '../../hooks/useAlive';
import { getDirectRoomPath } from '../../pages/pathUtils';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { createDirectChat } from './directChat';
import { composerErrorMessage } from '../room/composerSendError';

type CreateChatProps = {
  defaultUserId?: string;
  onCancel?: () => void;
};
export function CreateChat({ defaultUserId, onCancel }: CreateChatProps) {
  const alive = useAlive();
  const navigate = useNavigate();

  const [encryption, setEncryption] = useState(true);
  const [encryptStateEvents, setEncryptStateEvents] = useState(true);
  const [encryptedStateEventsSetting] = useSetting(settingsAtom, 'encryptedStateEvents');
  const [invalidUserId, setInvalidUserId] = useState(false);

  const [createState, create] = useAsyncCallback<
    string,
    Error | MatrixError,
    [string, boolean, boolean]
  >(
    useCallback(
      (userId, encrypted, encryptState) => createDirectChat(userId, encrypted, encryptState),
      []
    )
  );
  const loading = createState.status === AsyncStatus.Loading;
  const error = createState.status === AsyncStatus.Error ? createState.error : undefined;
  const disabled = createState.status === AsyncStatus.Loading;

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    setInvalidUserId(false);

    const target = evt.target as HTMLFormElement | undefined;
    const userIdInput = target?.userIdInput as HTMLInputElement | undefined;
    const userId = userIdInput?.value.trim();

    if (!userIdInput || !userId) return;
    if (!isUserId(userId)) {
      setInvalidUserId(true);
      return;
    }

    create(userId, encryption, encryptedStateEventsSetting && encryptStateEvents).then((roomId) => {
      if (alive()) {
        userIdInput.value = '';
        navigate(getDirectRoomPath(roomId));
      }
    });
  };

  return (
    <Box as="form" onSubmit={handleSubmit} grow="Yes" direction="Column" gap="500">
      <Box direction="Column" gap="100">
        <Text as="label" htmlFor="create-chat-user-id" size="L400">
          User ID
        </Text>
        <Input
          id="create-chat-user-id"
          defaultValue={defaultUserId}
          placeholder="@username:server"
          name="userIdInput"
          variant="SurfaceVariant"
          outlined
          size="500"
          radii="400"
          required
          autoFocus
          autoComplete="off"
          disabled={disabled}
        />
        {invalidUserId && (
          <Box role="alert" style={{ color: color.Critical.Main }} alignItems="Center" gap="100">
            <Icon src={Icons.Warning} filled size="50" />
            <Text size="T200" style={{ color: color.Critical.Main }}>
              <b>Please enter a valid User ID.</b>
            </Text>
          </Box>
        )}
      </Box>
      <Box shrink="No" direction="Column" gap="100">
        <Text size="L400">Options</Text>
        <SequenceCard
          style={{ padding: config.space.S300 }}
          variant="SurfaceVariant"
          direction="Column"
          gap="500"
        >
          <SettingTile
            title="End-to-End Encryption"
            description="Once this feature is enabled, it can't be disabled after the room is created."
            after={
              <Switch
                variant="Primary"
                value={encryption}
                onChange={setEncryption}
                disabled={disabled}
              />
            }
          />
          {encryptedStateEventsSetting && encryption && (
            <SettingTile
              title="Encrypt state events"
              description="Experimental. Older clients will not see this chat's name or avatar. Cannot be turned off later."
              after={
                <Switch
                  variant="Primary"
                  value={encryptStateEvents}
                  onChange={setEncryptStateEvents}
                  disabled={disabled}
                />
              }
            />
          )}
        </SequenceCard>
      </Box>
      {error && (
        <Box style={{ color: color.Critical.Main }} alignItems="Center" gap="200">
          <Icon src={Icons.Warning} filled size="100" />
          <Text size="T300" style={{ color: color.Critical.Main }}>
            <b>{composerErrorMessage(error, 'Synara could not create the chat. Try again.')}</b>
          </Text>
        </Box>
      )}
      <Box shrink="No" gap="200" justifyContent="End" wrap="Wrap">
        {onCancel && (
          <Button
            type="button"
            size="500"
            variant="Secondary"
            fill="Soft"
            outlined
            radii="400"
            disabled={disabled}
            onClick={onCancel}
          >
            <Text size="B500">Cancel</Text>
          </Button>
        )}
        <Button
          type="submit"
          size="500"
          variant="Primary"
          radii="400"
          disabled={disabled}
          before={loading && <Spinner variant="Primary" fill="Solid" size="200" />}
        >
          <Text size="B500">Create</Text>
        </Button>
      </Box>
    </Box>
  );
}
