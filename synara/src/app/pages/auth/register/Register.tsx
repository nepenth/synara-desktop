import React, { useCallback, useEffect, useMemo } from 'react';
import { Box, Text } from 'folds';
import { Link, useSearchParams } from 'react-router-dom';
import { InlineMessage } from '../../../components/inline-message';
import { composerErrorMessage } from '../../../features/room/composerSendError';
import { useAuthServer } from '../../../hooks/useAuthServer';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { useAutoDiscoveryInfo } from '../../../hooks/useAutoDiscoveryInfo';
import { PasswordRegisterForm, SUPPORTED_REGISTER_STAGES } from './PasswordRegisterForm';
import { SupportedUIAFlowsLoader } from '../../../components/SupportedUIAFlowsLoader';
import { getLoginPath } from '../../pathUtils';
import { RegisterPathSearchParams } from '../../paths';
import * as css from '../styles.css';
import {
  probeRegisterFlows,
  uiaAuthDataFromProbe,
  type NativeRegisterFlowsProbe,
} from './nativeRegister';
import { Button } from '../../../components/ui';

const useRegisterSearchParams = (searchParams: URLSearchParams): RegisterPathSearchParams =>
  useMemo(
    () => ({
      username: searchParams.get('username') ?? undefined,
      email: searchParams.get('email') ?? undefined,
      token: searchParams.get('token') ?? undefined,
    }),
    [searchParams]
  );

export function Register() {
  const server = useAuthServer();
  const serverDiscovery = useAutoDiscoveryInfo();
  const baseUrl = serverDiscovery['m.homeserver'].base_url;
  const [searchParams] = useSearchParams();
  const registerSearchParams = useRegisterSearchParams(searchParams);

  const [flowsState, loadFlows] = useAsyncCallback<NativeRegisterFlowsProbe, Error, []>(
    useCallback(async () => probeRegisterFlows(baseUrl), [baseUrl])
  );

  useEffect(() => {
    loadFlows();
  }, [loadFlows]);

  if (flowsState.status === AsyncStatus.Idle || flowsState.status === AsyncStatus.Loading) {
    return (
      <Box direction="Column" gap="500">
        <Text size="H2" priority="400">
          Register
        </Text>
        <Text size="T300">Loading registration options…</Text>
      </Box>
    );
  }

  if (flowsState.status === AsyncStatus.Error) {
    return (
      <Box direction="Column" gap="400">
        <Text size="H2" priority="400">
          Register
        </Text>
        <InlineMessage tone="critical" role="alert">
          {composerErrorMessage(
            flowsState.error,
            'Could not load registration options from this homeserver. Try again.'
          )}
        </InlineMessage>
        <Box gap="200">
          <Button
            type="button"
            variant="Secondary"
            fill="Soft"
            outlined
            radii="300"
            size="300"
            onClick={() => loadFlows()}
          >
            <Text size="B300">Retry</Text>
          </Button>
        </Box>
        <Text align="Center">
          Already have an account? <Link to={getLoginPath(server)}>Sign in</Link>
        </Text>
      </Box>
    );
  }

  const registerFlows = flowsState.data;

  return (
    <Box direction="Column" gap="500">
      <div className={css.AuthHeading}>
        <Text as="h2" size="H3" priority="400">
          Create your account
        </Text>
        <Text size="T300" priority="300">
          Join {server} to start messaging.
        </Text>
      </div>
      {registerFlows.status === 'registration_disabled' && (
        <InlineMessage tone="critical" role="alert">
          Registration is disabled on this homeserver.
        </InlineMessage>
      )}
      {registerFlows.status === 'rate_limited' && (
        <InlineMessage tone="critical" role="alert">
          Too many registration attempts. Wait a moment and try again.
        </InlineMessage>
      )}
      {registerFlows.status === 'invalid_request' && (
        <InlineMessage tone="critical" role="alert">
          Could not load registration options from this homeserver. Try again.
        </InlineMessage>
      )}
      {registerFlows.status === 'flow_required' && (
        <>
          <SupportedUIAFlowsLoader
            flows={registerFlows.flows ?? []}
            supportedStages={[...SUPPORTED_REGISTER_STAGES]}
          >
            {(supportedFlows) =>
              supportedFlows.length === 0 ? (
                <InlineMessage tone="critical" role="alert">
                  Synara does not support registration on this homeserver.
                </InlineMessage>
              ) : (
                <PasswordRegisterForm
                  authData={uiaAuthDataFromProbe(registerFlows)}
                  uiaFlows={supportedFlows}
                  defaultUsername={registerSearchParams.username}
                  defaultEmail={registerSearchParams.email}
                  defaultRegisterToken={registerSearchParams.token}
                />
              )
            }
          </SupportedUIAFlowsLoader>
          <span data-spacing-node />
        </>
      )}
      <Text align="Center">
        Already have an account? <Link to={getLoginPath(server)}>Sign in</Link>
      </Text>
    </Box>
  );
}
