import React, { useMemo } from 'react';
import { color } from '../../../theme';
import * as css from '../styles.css';
import { usePickedAuthServer } from '../authServerResolution';
import { Link, useSearchParams } from 'react-router-dom';
import { useAuthFlows } from '../../../hooks/useAuthFlows';
import { useAuthServer } from '../../../hooks/useAuthServer';
import { useParsedLoginFlows } from '../../../hooks/useParsedLoginFlows';
import { PasswordLoginForm } from './PasswordLoginForm';
import { OAuthLoginSection } from './OAuthLoginSection';
import { getRegisterPath } from '../../pathUtils';
import { LoginPathSearchParams } from '../../paths';
import { Box, Text } from '../../../components/ui';

const useLoginSearchParams = (searchParams: URLSearchParams): LoginPathSearchParams =>
  useMemo(
    () => ({
      username: searchParams.get('username') ?? undefined,
      email: searchParams.get('email') ?? undefined,
    }),
    [searchParams]
  );

export function Login() {
  const server = useAuthServer();
  const pickedServer = usePickedAuthServer(server);
  const { loginFlows, oauth } = useAuthFlows();
  const [searchParams] = useSearchParams();
  const loginSearchParams = useLoginSearchParams(searchParams);
  const parsedFlows = useParsedLoginFlows(loginFlows.flows);

  return (
    <Box direction="Column" gap="500">
      <div className={css.AuthHeading}>
        <Text as="h2" size="H3" priority="400">
          Welcome back
        </Text>
        <Text size="T300" priority="300">
          Sign in to your account on {pickedServer}.
        </Text>
      </div>
      {oauth && (
        <>
          <OAuthLoginSection oauth={oauth} />
          <span data-spacing-node />
        </>
      )}
      {parsedFlows.password && (
        <>
          <PasswordLoginForm
            defaultUsername={loginSearchParams.username}
            defaultEmail={loginSearchParams.email}
          />
          <span data-spacing-node />
        </>
      )}
      {!oauth && !parsedFlows.password && (
        <>
          <Text style={{ color: color.Critical.Main }}>
            {`This client does not support login on "${server}" homeserver. Neither OAuth nor password based login method was found.`}
          </Text>
          <span data-spacing-node />
        </>
      )}
      {(!oauth || parsedFlows.password) && (
        <Text align="Center">
          New to {pickedServer}? <Link to={getRegisterPath(server)}>Create an account</Link>
        </Text>
      )}
    </Box>
  );
}
