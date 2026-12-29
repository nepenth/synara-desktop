import React, { useCallback, useEffect, useState } from 'react';
import { Box, Button, Icon, Icons, Text } from 'folds';
import { useAutoDiscoveryInfo } from '../../../hooks/useAutoDiscoveryInfo';
import { useAuthServer } from '../../../hooks/useAuthServer';
import {
  NATIVE_SESSION_HANDOFF_FAILED_COPY,
  type NativeLoginResponse,
  useLoginComplete,
} from './loginUtil';
import type { OAuthServerSummaryDto } from './nativeLoginFlows';
import { OAuthLoginError, cancelOAuthLoginNative, loginWithOAuthNative } from './oauthLogin';
import { useAuthServerReady, usePickedAuthServer } from '../authServerResolution';
import { FieldError } from '../FiledError';
import { composerErrorMessage } from '../../../features/room/composerSendError';
import { Spinner } from '../../../components/ui';

type OAuthLoginSectionProps = {
  oauth: OAuthServerSummaryDto;
};

export function OAuthLoginSection({ oauth }: OAuthLoginSectionProps) {
  const server = useAuthServer();
  const pickedServer = usePickedAuthServer(server);
  const serverReady = useAuthServerReady();
  const autoDiscoveryInfo = useAutoDiscoveryInfo();
  const homeserverUrl = autoDiscoveryInfo['m.homeserver']?.base_url ?? '';

  const [inFlight, setInFlight] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string>();
  const [completed, setCompleted] = useState<NativeLoginResponse>();
  const { handoffFailed, retryHandoff } = useLoginComplete(completed);

  // Cancel any in-flight browser wait if the user leaves the login screen.
  useEffect(
    () => () => {
      void cancelOAuthLoginNative();
    },
    []
  );

  // Clear stale error when the user switches servers.
  useEffect(() => {
    setErrorMessage(undefined);
  }, [homeserverUrl, oauth.issuer]);

  const handleContinue = useCallback(async () => {
    if (!homeserverUrl || inFlight || completed) return;
    setErrorMessage(undefined);
    setInFlight(true);
    try {
      const response = await loginWithOAuthNative(homeserverUrl);
      setCompleted(response);
    } catch (error) {
      if (error instanceof OAuthLoginError && error.cancelled) {
        setErrorMessage(undefined);
      } else {
        setErrorMessage(
          composerErrorMessage(error, 'Could not complete browser sign-in. Try again.')
        );
      }
    } finally {
      setInFlight(false);
    }
  }, [homeserverUrl, inFlight, completed]);

  const handleCancel = useCallback(async () => {
    await cancelOAuthLoginNative();
    setInFlight(false);
  }, []);

  if (handoffFailed) {
    return (
      <Box direction="Column" gap="300">
        <FieldError message={NATIVE_SESSION_HANDOFF_FAILED_COPY} />
        <Button type="button" variant="Primary" onClick={retryHandoff}>
          <Text size="B400">Retry</Text>
        </Button>
      </Box>
    );
  }

  return (
    <Box direction="Column" gap="300">
      <Button
        type="button"
        variant="Primary"
        disabled={!serverReady || !homeserverUrl || inFlight || !!completed}
        onClick={handleContinue}
        before={inFlight ? <Spinner variant="Primary" fill="Solid" size="200" /> : undefined}
        after={!inFlight ? <Icon size="100" src={Icons.ArrowRight} /> : undefined}
      >
        <Text size="B400">
          {inFlight ? 'Waiting for browser sign-in…' : `Continue with ${pickedServer}`}
        </Text>
      </Button>
      {inFlight && (
        <Box direction="Row" alignItems="Center" justifyContent="SpaceBetween" gap="200">
          <Text size="T200" priority="300">
            Complete sign-in in your browser, then return to Synara.
          </Text>
          <Button type="button" variant="Secondary" fill="Soft" size="300" onClick={handleCancel}>
            <Text size="B300">Cancel</Text>
          </Button>
        </Box>
      )}
      {!inFlight && (
        <Text size="T200" priority="300">
          Opens {pickedServer}&rsquo;s sign-in page in your default browser.
        </Text>
      )}
      {errorMessage && <FieldError message={errorMessage} />}
    </Box>
  );
}
