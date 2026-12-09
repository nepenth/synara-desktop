import { createContext, useCallback, useContext, useEffect, useState } from 'react';
import { AutoDiscoveryInfo, SpecVersions } from '../../cs-api';
import type { AuthFlows } from '../../hooks/useAuthFlows';
import { RegisterFlowStatus } from '../../hooks/useAuthFlows';
import { NativeLoginFlowsError, resolveHomeserverNative } from './login/nativeLoginFlows';

/** Everything the auth pages need from one homeserver. */
export type ResolvedAuthServer = {
  serverName: string;
  autoDiscoveryInfo: AutoDiscoveryInfo;
  specVersions: SpecVersions;
  authFlows: AuthFlows;
};

export type AuthServerResolution =
  { ok: true; resolved: ResolvedAuthServer } | { ok: false; message: string };

export type AuthServerResolutionDeps = {
  resolveHomeserver: typeof resolveHomeserverNative;
};

const defaultDeps = (): AuthServerResolutionDeps => ({
  resolveHomeserver: resolveHomeserverNative,
});

/**
 * Discovery, spec versions and login flows as one native Core step, so the
 * auth pages swap servers once when the new server is fully usable and the
 * webview never sends direct homeserver HTTP requests.
 */
export const resolveAuthServer = async (
  serverName: string,
  deps: AuthServerResolutionDeps = defaultDeps()
): Promise<AuthServerResolution> => {
  try {
    const resolved = await deps.resolveHomeserver(serverName);
    return {
      ok: true,
      resolved: {
        serverName,
        autoDiscoveryInfo: {
          'm.homeserver': {
            base_url: resolved.homeserverUrl,
          },
        },
        specVersions: {
          versions: resolved.specVersions,
        },
        authFlows: {
          loginFlows: resolved.loginFlows,
          // Registration flows are probed natively by the Register page.
          registerFlows: { status: RegisterFlowStatus.InvalidRequest },
          oauth: resolved.oauth ?? null,
        },
      },
    };
  } catch (error) {
    if (error instanceof NativeLoginFlowsError) {
      if (error.code === 'InvalidRequest') {
        return { ok: false, message: `${serverName} has an invalid homeserver address.` };
      }
      if (error.code === 'InvalidServer') {
        return { ok: false, message: `${serverName} isn't responding right now.` };
      }
      if (error.code === 'RateLimited') {
        return { ok: false, message: `${serverName} is rate-limiting requests right now.` };
      }
    }
    return { ok: false, message: `Couldn't load sign-in options from ${serverName}.` };
  }
};

export type AuthServerStatus = {
  /** The server the user picked; may differ from `resolved` while pending. */
  serverName: string;
  pending: boolean;
  error?: string;
  /** The last server that resolved; kept while another one loads. */
  resolved?: ResolvedAuthServer;
  /** True only when `resolved` is the picked server and nothing is pending. */
  ready: boolean;
};

type ResolutionState = {
  attempt: { serverName: string; seq: number };
  pending: boolean;
  error?: string;
  resolved?: ResolvedAuthServer;
};

/**
 * Keeps the last resolved server mounted while a new one resolves, so the
 * form below the server field never unmounts (and never loses typed input)
 * when the server changes.
 */
export const useAuthServerResolution = (
  serverName: string,
  resolve: (serverName: string) => Promise<AuthServerResolution> = resolveAuthServer
): [AuthServerStatus, () => void] => {
  const [state, setState] = useState<ResolutionState>({
    attempt: { serverName, seq: 0 },
    pending: true,
  });
  const [seq, setSeq] = useState(0);

  useEffect(() => {
    if (!serverName) return undefined;
    let cancelled = false;
    setState((prev) => ({
      ...prev,
      attempt: { serverName, seq },
      pending: true,
      error: undefined,
    }));
    resolve(serverName).then(
      (result) => {
        if (cancelled) return;
        setState((prev) =>
          result.ok
            ? { attempt: prev.attempt, pending: false, resolved: result.resolved }
            : { ...prev, pending: false, error: result.message }
        );
      },
      () => {
        if (cancelled) return;
        setState((prev) => ({
          ...prev,
          pending: false,
          error: `Couldn't connect to ${serverName}.`,
        }));
      }
    );
    return () => {
      cancelled = true;
    };
  }, [resolve, serverName, seq]);

  const retry = useCallback(() => setSeq((value) => value + 1), []);

  // Until the effect for a new server runs, this render is already stale.
  const current = state.attempt.serverName === serverName;
  const pending = !current || state.pending;
  const error = current ? state.error : undefined;
  return [
    {
      serverName,
      pending,
      error,
      resolved: state.resolved,
      ready: !pending && !error && state.resolved?.serverName === serverName,
    },
    retry,
  ];
};

const AuthServerStatusContext = createContext<AuthServerStatus | null>(null);

export const AuthServerStatusProvider = AuthServerStatusContext.Provider;

/** Submit buttons stay disabled until the picked server is ready. */
export const useAuthServerReady = (): boolean => useContext(AuthServerStatusContext)?.ready ?? true;

/** The server the user picked, even while it is still resolving. */
export const usePickedAuthServer = (fallback: string): string =>
  useContext(AuthServerStatusContext)?.serverName ?? fallback;

export const useAuthServerPending = (): boolean =>
  useContext(AuthServerStatusContext)?.pending ?? false;
