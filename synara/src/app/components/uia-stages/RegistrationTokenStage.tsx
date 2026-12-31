import React, { useEffect, useCallback, FormEventHandler } from 'react';
import { config } from '../../theme';
import { Dialog } from '../modal-dialog';
import { AuthStageType } from '../../utils/matrix-uia';
import { StageComponentProps } from './types';
import { Box, Button, Input, Text } from '../ui';

function RegistrationTokenErrorDialog({
  title,
  message,
  defaultToken,
  onRetry,
  onCancel,
}: {
  title: string;
  message: string;
  defaultToken?: string;
  onRetry: (token: string) => void;
  onCancel: () => void;
}) {
  const handleFormSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    const { retryTokenInput } = evt.target as HTMLFormElement & {
      retryTokenInput: HTMLInputElement;
    };
    const t = retryTokenInput.value;
    onRetry(t);
  };

  return (
    <Dialog>
      <Box
        as="form"
        onSubmit={handleFormSubmit}
        style={{ padding: config.space.S400 }}
        direction="Column"
        gap="400"
      >
        <Box direction="Column" gap="100">
          <Text as="h2" size="H4">
            {title}
          </Text>
          <Text>{message}</Text>
          <Text
            as="label"
            htmlFor="uia-retry-token-input"
            size="L400"
            style={{ paddingTop: config.space.S400 }}
          >
            Registration Token
          </Text>
          <Input
            id="uia-retry-token-input"
            name="retryTokenInput"
            variant="Background"
            size="500"
            outlined
            defaultValue={defaultToken}
            required
          />
        </Box>
        <Button variant="Primary" type="submit">
          <Text as="span" size="B400">
            Retry
          </Text>
        </Button>
        <Button variant="Secondary" fill="Soft" outlined type="button" onClick={onCancel}>
          <Text as="span" size="B400">
            Cancel
          </Text>
        </Button>
      </Box>
    </Dialog>
  );
}

export function RegistrationTokenStageDialog({
  token,
  stageData,
  submitAuthDict,
  onCancel,
}: StageComponentProps & {
  token?: string;
}) {
  const { errorCode, error, session } = stageData;

  const handleSubmit = useCallback(
    (t: string) => {
      submitAuthDict({
        type: AuthStageType.RegistrationToken,
        token: t,
        session,
      });
    },
    [session, submitAuthDict]
  );

  useEffect(() => {
    if (token && !errorCode) handleSubmit(token);
  }, [handleSubmit, token, errorCode]);

  if (errorCode) {
    return (
      <RegistrationTokenErrorDialog
        defaultToken={token}
        title="Registration token not accepted"
        message={
          error && !/^M_[A-Z0-9_]+/.test(error)
            ? error
            : 'That registration token was not accepted. Check it and try again.'
        }
        onRetry={handleSubmit}
        onCancel={onCancel}
      />
    );
  }

  if (!token) {
    return (
      <RegistrationTokenErrorDialog
        defaultToken={token}
        title="Registration token"
        message="Enter the registration token provided by your homeserver administrator."
        onRetry={handleSubmit}
        onCancel={onCancel}
      />
    );
  }

  return null;
}
