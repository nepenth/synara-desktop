import { ReactNode, useCallback, useMemo } from 'react';
import type { Capabilities } from '../hooks/useCapabilities';

/** Structural subset of the js-sdk ValidatedAuthMetadata used by Synara. */
export type ValidatedAuthMetadata = {
  issuer?: string;
  account_management_uri?: string;
  homeserver_url?: string;
};
import { AsyncStatus, useAsyncCallbackValue } from '../hooks/useAsyncCallback';
import { MediaConfig } from '../hooks/useMediaConfig';

import { getNativeMediaConfig } from '../native/nativeCommands';
import { getSessionAuthInfoNative } from '../pages/auth/login/oauthLogin';
export type ServerConfigs = {
  capabilities?: Capabilities;
  mediaConfig?: MediaConfig;
  authMetadata?: ValidatedAuthMetadata;
};

type ServerConfigsLoaderProps = {
  children: (configs: ServerConfigs) => ReactNode;
};
export function ServerConfigsLoader({ children }: ServerConfigsLoaderProps) {
  const fallbackConfigs = useMemo(() => ({}), []);

  const [configsState] = useAsyncCallbackValue<ServerConfigs, unknown>(
    useCallback(async () => {
      const [mediaConfig, authInfo] = await Promise.allSettled([
        getNativeMediaConfig(),
        getSessionAuthInfoNative(),
      ]);
      const authMetadata: ValidatedAuthMetadata | undefined =
        authInfo.status === 'fulfilled' &&
        authInfo.value.authKind === 'oauth' &&
        authInfo.value.accountManagementUrl
          ? {
              account_management_uri: authInfo.value.accountManagementUrl,
            }
          : undefined;
      return {
        capabilities: {},
        mediaConfig: mediaConfig.status === 'fulfilled' ? mediaConfig.value : undefined,
        authMetadata,
      };
    }, [])
  );

  const configs: ServerConfigs =
    configsState.status === AsyncStatus.Success ? configsState.data : fallbackConfigs;

  return children(configs);
}
