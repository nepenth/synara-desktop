import {
  Icon,
  Icons,
  Box,
  Button,
  Dialog,
  IconButton,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Spinner,
  Text,
} from '../../components/ui';
import { color, config } from '../../theme';
/** The installed native session, as `initClient` returns it. */
type ClientMatrix = Awaited<ReturnType<typeof initClient>>;
import FocusTrap from '../../components/FocusTrap';
import { listen } from '@tauri-apps/api/event';
import { recordSessionExpiry } from '../../utils/sessionExpiry';
import React, {
  MouseEventHandler,
  ReactNode,
  useCallback,
  useEffect,
  useRef,
  useState,
} from 'react';
import {
  reloadApplication,
  initClient,
  performLogout,
  startClient,
} from '../../../client/initMatrix';
import {
  canRetryCryptoStoreContinuityFailure,
  CryptoStoreContinuityError,
} from '../../../client/cryptoStoreContinuity';
import { SplashScreen } from '../../components/splash-screen';
import { LogoutDialog } from '../../components/LogoutDialog';
import { InlineMessage } from '../../components/inline-message';
import { ContainerColor } from '../../styles/ContainerColor.css';
import { takeSignInNotice } from '../../state/signInNotice';
import { SynaraMark } from '../auth/SynaraMark';
import { ServerConfigsLoader } from '../../components/ServerConfigsLoader';
import { CapabilitiesProvider } from '../../hooks/useCapabilities';
import { MediaConfigProvider } from '../../hooks/useMediaConfig';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { useSyncState } from '../../hooks/useSyncState';
import { stopPropagation } from '../../utils/keyboard';
import { SyncStatus } from './SyncStatus';
import { AuthMetadataProvider } from '../../hooks/useAuthMetadata';
import { getActiveSession, getSessionBootstrapResult } from '../../state/sessionBootstrap';
import {
  consumeHiddenDurationMs,
  shouldRecoverSyncOnWake,
  SYNC_WAKE_RECOVER_COOLDOWN_MS,
  type SyncWakeReason,
} from '../../utils/syncLifecycle';
import {
  formatSyncSplashStatus,
  logSyncStateTransition,
  selectSyncSplashView,
  SYNC_PREPARED_TIMEOUT_MS,
} from '../../utils/syncSplashRecovery';
import { recordClientDiagnostic } from '../../utils/clientDiagnostics';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { getSettings } from '../../state/settings';

import { nativeSession } from '../../native/nativeSession';
import { useOpenAppSettings } from '../../state/appSettings';
import { SettingsPages } from '../../features/settings/settingsPages';
import { composerErrorMessage } from '../../features/room/composerSendError';
import { LiveVoiceController } from '../../features/room/LiveVoiceController';
function ClientRootLoading({ status }: { status: string }) {
  return (
    <SplashScreen>
      <Box direction="Column" grow="Yes" alignItems="Center" justifyContent="Center" gap="500">
        <SynaraMark size={88} />
        <Box direction="Column" alignItems="Center" gap="200">
          <Spinner variant="Secondary" size="200" />
          <Text>Heating up</Text>
          <Text size="T300" priority="400">
            {status}
          </Text>
        </Box>
      </Box>
    </SplashScreen>
  );
}

function ClientRootOptions({
  loadedSession,
  requestLogout,
  logoutError,
  loggingOut,
}: {
  loadedSession?: ClientMatrix;
  /** Opens LogoutDialog; logging out deletes local data, so it always asks. */
  requestLogout: () => void;
  logoutError?: string;
  loggingOut: boolean;
}) {
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();

  const handleToggle: MouseEventHandler<HTMLButtonElement> = (evt) => {
    const cords = evt.currentTarget.getBoundingClientRect();
    setMenuAnchor((currentState) => {
      if (currentState) return undefined;
      return cords;
    });
  };

  return (
    <IconButton
      style={{
        position: 'absolute',
        top: config.space.S100,
        right: config.space.S100,
      }}
      variant="Background"
      fill="None"
      onClick={handleToggle}
      aria-label="More options"
    >
      <Icon size="200" src={Icons.VerticalDots} />
      <PopOut
        anchor={menuAnchor}
        position="Bottom"
        align="End"
        offset={6}
        content={
          <FocusTrap
            focusTrapOptions={{
              initialFocus: false,
              onDeactivate: () => setMenuAnchor(undefined),
              clickOutsideDeactivates: true,
              isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
              isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
              escapeDeactivates: stopPropagation,
            }}
          >
            <Menu>
              <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
                {loadedSession && (
                  <MenuItem onClick={() => reloadApplication()} size="300" radii="300">
                    <Text as="span" size="T300" truncate>
                      Reload Application
                    </Text>
                  </MenuItem>
                )}
                <MenuItem
                  onClick={() => {
                    setMenuAnchor(undefined);
                    requestLogout();
                  }}
                  disabled={loggingOut}
                  size="300"
                  radii="300"
                  variant="Critical"
                  fill="None"
                >
                  <Text as="span" size="T300" truncate>
                    Log Out
                  </Text>
                </MenuItem>
                {logoutError && (
                  <Text role="alert" size="T300">
                    {logoutError}
                  </Text>
                )}
              </Box>
            </Menu>
          </FocusTrap>
        }
      />
    </IconButton>
  );
}

/** How long the one-time sign-in notice stays before it leaves on its own. */
export const SIGN_IN_NOTICE_MS = 12_000;

/**
 * Once, after a sign-in that replaced an earlier session's local data: an
 * info status line (not an error) that leaves on its own.
 */
function SignInNotice() {
  const [notice, setNotice] = useState<string>();
  useEffect(() => {
    // Taken in an effect: a repeated mount (StrictMode) finds nothing left
    // and keeps what the first run set.
    const pending = takeSignInNotice();
    if (pending) setNotice(pending);
  }, []);
  useEffect(() => {
    if (!notice) return undefined;
    const timer = window.setTimeout(() => setNotice(undefined), SIGN_IN_NOTICE_MS);
    return () => window.clearTimeout(timer);
  }, [notice]);
  if (!notice) return null;
  return <InlineMessage tone="info">{notice}</InlineMessage>;
}

/**
 * Native reported the session logged out (the homeserver ended it, or another
 * window logged out). Finish the renderer clean-up without wiping: no user
 * asked to delete local data here.
 */
const useLogoutListener = (
  session: ClientMatrix | undefined,
  finishLoggedOut: () => Promise<void>
) => {
  useEffect(
    () =>
      session?.subscribe('loggedOut', () => {
        void finishLoggedOut();
      }),
    [session, finishLoggedOut]
  );
};

const useSyncResumeRetry = (loadedSession?: ClientMatrix) => {
  useEffect(() => {
    if (!loadedSession) return undefined;

    let retryTimer: number | undefined;
    let hiddenAtMs: number | null = document.visibilityState === 'hidden' ? Date.now() : null;
    let lastRecoverAtMs = 0;

    const retrySyncIfNeeded = (reason: SyncWakeReason, persisted?: boolean) => {
      retryTimer = undefined;
      if (document.visibilityState === 'hidden') return;
      const now = Date.now();
      const consumed = consumeHiddenDurationMs(hiddenAtMs, now);
      hiddenAtMs = consumed.hiddenAtMs;
      if (now - lastRecoverAtMs < SYNC_WAKE_RECOVER_COOLDOWN_MS) return;
      const state = nativeSession().getSyncState();
      if (
        !shouldRecoverSyncOnWake({
          reason,
          syncState: state,
          hiddenDurationMs: consumed.hiddenDurationMs,
          persisted,
        })
      ) {
        return;
      }
      lastRecoverAtMs = now;
      recordClientDiagnostic('session', 'sync.resume-retry', {
        source: 'resume',
        reason,
        syncState: String(state ?? 'null'),
        documentVisible: document.visibilityState === 'visible',
        online: navigator.onLine,
      });
      void nativeSession()
        .retrySyncNow()
        .catch(() => {
          // The native status poll owns connection state after a failed wake.
        });
    };

    const scheduleRetry = (reason: SyncWakeReason, persisted?: boolean) => {
      if (retryTimer !== undefined) {
        window.clearTimeout(retryTimer);
      }
      retryTimer = window.setTimeout(() => retrySyncIfNeeded(reason, persisted), 0);
    };

    const onVisibilityChange = () => {
      if (document.visibilityState === 'hidden') {
        hiddenAtMs = Date.now();
        return;
      }
      scheduleRetry('visibilitychange');
    };

    const onFocus = () => scheduleRetry('focus');
    const onOnline = () => scheduleRetry('online');
    const onPageShow = (event: PageTransitionEvent) => {
      scheduleRetry('pageshow', event.persisted);
    };

    document.addEventListener('visibilitychange', onVisibilityChange);
    window.addEventListener('focus', onFocus);
    window.addEventListener('online', onOnline);
    window.addEventListener('pageshow', onPageShow);

    return () => {
      if (retryTimer !== undefined) {
        window.clearTimeout(retryTimer);
      }
      document.removeEventListener('visibilitychange', onVisibilityChange);
      window.removeEventListener('focus', onFocus);
      window.removeEventListener('online', onOnline);
      window.removeEventListener('pageshow', onPageShow);
    };
  }, [loadedSession]);
};

type ClientRootProps = {
  children: ReactNode;
};
export function ClientRoot({ children }: ClientRootProps) {
  const [loading, setLoading] = useState(true);
  const [syncTimedOut, setSyncTimedOut] = useState(false);
  const [syncState, setSyncState] = useState<string | null>(null);
  const syncStateRef = useRef<string | null>(syncState);
  syncStateRef.current = syncState;
  const syncRetryInFlightRef = useRef(false);
  const [syncRetryPending, setSyncRetryPending] = useState(false);
  const [syncRecoveryError, setSyncRecoveryError] = useState<string>();

  const [loadState, loadMatrix] = useAsyncCallback<ClientMatrix, Error, []>(
    useCallback(() => {
      const session = getActiveSession();
      if (!session) {
        throw new Error('No session Found!');
      }
      return (async () => {
        if (isSynaraDesktop() && getSessionBootstrapResult().source === 'native') {
          const restored = await invokeDesktopWithAvailability('matrix_restore_session', {
            indexedMessageSearch: getSettings().indexedMessageSearch,
            excludeUnverifiedDevices: getSettings().excludeUnverifiedDevices,
          });
          if (!restored.available || !restored.value) {
            throw new Error('Native Matrix session is unavailable.');
          }
        }
        const client = await initClient(session);
        return client;
      })();
    }, [])
  );
  const loadedSession = loadState.status === AsyncStatus.Success ? loadState.data : undefined;
  const [logoutError, setLogoutError] = useState<string>();
  const [loggingOut, setLoggingOut] = useState(false);
  const [sessionSaveFailed, setSessionSaveFailed] = useState(false);
  const openAppSettings = useOpenAppSettings();
  // Every Log Out button opens the confirmation; only LogoutDialog's confirm
  // deletes local data.
  const [logoutDialogOpen, setLogoutDialogOpen] = useState(false);
  const requestLogout = useCallback(() => setLogoutDialogOpen(true), []);
  // Clean-up after native already reported the session logged out. It never
  // asks native to delete local data.
  const finishLoggedOut = useCallback(async () => {
    if (loggingOut) return;
    setLoggingOut(true);
    setLogoutError(undefined);
    try {
      await performLogout(loadedSession);
    } catch {
      setLogoutError('Local log out did not complete. Retry to finish local cleanup.');
    } finally {
      setLoggingOut(false);
    }
  }, [loadedSession, loggingOut]);

  const [startState, startMatrix] = useAsyncCallback<void, Error, [ClientMatrix]>(
    useCallback((m) => startClient(m), [])
  );

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let disposed = false;
    let unlisten: (() => void) | undefined;
    void listen<number>('matrix-session-expired', ({ payload }) => {
      if (Number.isSafeInteger(payload) && payload === nativeSession().getSessionGeneration()) {
        recordSessionExpiry();
      }
    })
      .then((stop) => {
        if (disposed) stop();
        else unlisten = stop;
      })
      .catch(() => {});
    return () => {
      disposed = true;
      unlisten?.();
    };
  }, [loadedSession]);

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let disposed = false;
    let unlisten: (() => void) | undefined;
    void listen<{ sessionGeneration: number; saved: boolean }>(
      'matrix-session-persistence',
      ({ payload }) => {
        if (
          payload?.sessionGeneration === nativeSession().getSessionGeneration() &&
          typeof payload?.saved === 'boolean'
        ) {
          setSessionSaveFailed(!payload.saved);
        }
      }
    )
      .then((stop) => {
        if (disposed) stop();
        else unlisten = stop;
      })
      .catch(() => {});
    return () => {
      disposed = true;
      unlisten?.();
    };
  }, [loadedSession]);

  useLogoutListener(loadedSession, finishLoggedOut);
  useSyncResumeRetry(loadedSession);

  // One ClientRoot owns the facade's readiness poll. Other consumers only
  // subscribe to sync events, avoiding duplicate timers per mounted widget.
  useEffect(() => {
    if (!loadedSession) return undefined;
    return nativeSession().watchSync();
  }, [loadedSession]);

  useEffect(() => {
    if (loadState.status === AsyncStatus.Idle) {
      void loadMatrix().catch(() => {
        // useAsyncCallback exposes restore errors without losing the session.
      });
    }
  }, [loadState, loadMatrix]);

  const retryLoadMatrix = useCallback(() => {
    void loadMatrix().catch(() => {
      // The error splash owns a rejected restore, including a manual retry.
    });
  }, [loadMatrix]);

  useEffect(() => {
    if (loadedSession && !nativeSession().isSyncRunning()) {
      void startMatrix(loadedSession).catch(() => {
        // useAsyncCallback exposes the startup error in the splash screen.
      });
    }
  }, [loadedSession, startMatrix]);

  useSyncState(
    loadedSession,
    useCallback((state, previous) => {
      setSyncState(state);
      logSyncStateTransition(state, previous);
      recordClientDiagnostic('session', 'sync.transition', {
        syncState: String(state ?? 'null'),
        previousSyncState: String(previous ?? 'null'),
      });
      if (state === 'PREPARED') {
        setLoading(false);
        setSyncTimedOut(false);
      }
    }, [])
  );

  useEffect(() => {
    if (!loadedSession) setSyncState(null);
  }, [loadedSession]);

  useEffect(() => {
    if (!loading || !loadedSession) {
      setSyncTimedOut(false);
      return undefined;
    }

    const timer = window.setTimeout(() => {
      setSyncTimedOut(true);
      recordClientDiagnostic('session', 'sync.prepared-timeout', {
        timedOut: true,
        syncState: String(syncStateRef.current ?? 'null'),
        documentVisible: document.visibilityState === 'visible',
        online: navigator.onLine,
      });
    }, SYNC_PREPARED_TIMEOUT_MS);

    return () => {
      window.clearTimeout(timer);
    };
  }, [loading, loadedSession]);

  const handleSyncRecoveryRetry = useCallback(async () => {
    if (!loadedSession || syncRetryInFlightRef.current) return;
    syncRetryInFlightRef.current = true;
    setSyncRetryPending(true);
    setSyncRecoveryError(undefined);
    recordClientDiagnostic('session', 'sync.recovery-requested', {
      source: 'user',
      syncState: String(syncState ?? 'null'),
    });

    try {
      // startClient only hydrates renderer reads. Every explicit sync Retry
      // must reach the native owner, including offline/failed/stopped states.
      await nativeSession().retrySyncNow();
      if (startState.status === AsyncStatus.Error) await startMatrix(loadedSession);
      // Only observed PREPARED readiness completes recovery. A successful
      // command can still leave the SDK starting or offline.
    } catch {
      setSyncRecoveryError('Could not restart sync. You can retry or reload the application.');
    } finally {
      syncRetryInFlightRef.current = false;
      setSyncRetryPending(false);
    }
  }, [loadedSession, startMatrix, startState.status, syncState]);

  const splashStatus = formatSyncSplashStatus(
    syncState as Parameters<typeof formatSyncSplashStatus>[0],
    Boolean(loadedSession)
  );
  const splashView = selectSyncSplashView({
    hasError: loadState.status === AsyncStatus.Error || startState.status === AsyncStatus.Error,
    hasClient: Boolean(loadedSession),
    loading,
    syncTimedOut,
  });
  const continuityError =
    (loadState.status === AsyncStatus.Error &&
      loadState.error instanceof CryptoStoreContinuityError &&
      loadState.error) ||
    (startState.status === AsyncStatus.Error &&
      startState.error instanceof CryptoStoreContinuityError &&
      startState.error) ||
    undefined;

  return (
    // Core owns server discovery and capabilities after login; the renderer
    // fetches neither /.well-known nor /versions itself (D83).
    <>
      {loadedSession && <SyncStatus session={loadedSession} />}
      {splashView === 'client' && <SignInNotice />}
      {sessionSaveFailed && (
        <Box
          className={ContainerColor({ variant: 'Critical' })}
          alignItems="Center"
          justifyContent="SpaceBetween"
          gap="300"
          wrap="Wrap"
          style={{
            padding: `${config.space.S200} ${config.space.S400}`,
            borderBottom: `${config.borderWidth.B300} solid ${color.Critical.ContainerLine}`,
          }}
        >
          <InlineMessage tone="critical">
            Your refreshed session could not be saved. Check free disk space and unlock your system
            keychain. Keep Synara open until this warning clears.
          </InlineMessage>
          <Box gap="200" shrink="No">
            <Button
              type="button"
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              onClick={() => openAppSettings({ page: SettingsPages.DiagnosticsPage })}
            >
              <Text size="B300">Open Diagnostics</Text>
            </Button>
          </Box>
        </Box>
      )}
      {loading && (
        <ClientRootOptions
          loadedSession={loadedSession}
          requestLogout={requestLogout}
          logoutError={logoutError}
          loggingOut={loggingOut}
        />
      )}
      {logoutDialogOpen && <LogoutDialog onClose={() => setLogoutDialogOpen(false)} />}
      {splashView === 'error' && (
        <SplashScreen>
          <Box direction="Column" grow="Yes" alignItems="Center" justifyContent="Center" gap="400">
            <Dialog>
              <Box direction="Column" gap="400" style={{ padding: config.space.S500 }}>
                <Text as="h2" size="H4">
                  {continuityError ? 'Account Safety Check Failed' : 'Could Not Start Session'}
                </Text>
                {loadState.status === AsyncStatus.Error && (
                  <Text>
                    {composerErrorMessage(
                      loadState.error,
                      'Synara could not load your account. Try again.'
                    )}
                  </Text>
                )}
                {startState.status === AsyncStatus.Error && (
                  <Text>
                    {composerErrorMessage(
                      startState.error,
                      'Synara could not start your session. Try again.'
                    )}
                  </Text>
                )}
                {logoutError && <Text role="alert">{logoutError}</Text>}
                {continuityError ? (
                  <>
                    <Text size="T300" priority="400">
                      Synara stopped before changing any encryption keys. Nothing has been deleted
                      yet.
                    </Text>
                    <Text size="T300" priority="400">
                      Before logging out, confirm that another verified client can decrypt your
                      history or that you have tested your recovery key/key backup. Logging out
                      deletes this account&apos;s message keys and other local data from this
                      device.
                    </Text>
                    {canRetryCryptoStoreContinuityFailure(continuityError) && (
                      <Button variant="Primary" onClick={retryLoadMatrix}>
                        <Text as="span" size="B400">
                          Retry Safety Check
                        </Text>
                      </Button>
                    )}
                    <Button
                      variant="Critical"
                      fill="Soft"
                      outlined
                      onClick={requestLogout}
                      disabled={loggingOut}
                    >
                      <Text as="span" size="B400">
                        Log Out and Delete Local Encryption Data
                      </Text>
                    </Button>
                  </>
                ) : (
                  <>
                    {syncRecoveryError && <Text role="alert">{syncRecoveryError}</Text>}
                    <Button
                      variant="Primary"
                      disabled={syncRetryPending}
                      onClick={
                        loadedSession ? () => void handleSyncRecoveryRetry() : retryLoadMatrix
                      }
                    >
                      <Text as="span" size="B400">
                        Retry
                      </Text>
                    </Button>
                  </>
                )}
              </Box>
            </Dialog>
          </Box>
        </SplashScreen>
      )}
      {splashView === 'recovery' && (
        <SplashScreen>
          <Box direction="Column" grow="Yes" alignItems="Center" justifyContent="Center" gap="400">
            <Dialog>
              <Box direction="Column" gap="400" style={{ padding: config.space.S500 }}>
                <Text as="h2" size="H4">
                  Sync is taking longer than expected.
                </Text>
                {logoutError && <Text role="alert">{logoutError}</Text>}
                {syncRecoveryError && <Text role="alert">{syncRecoveryError}</Text>}
                <Text size="T300" priority="400">
                  {splashStatus}
                </Text>
                <Text size="T300" priority="400">
                  You can retry, reload the application, or log out.
                </Text>
                <Button
                  variant="Primary"
                  disabled={syncRetryPending}
                  onClick={() => void handleSyncRecoveryRetry()}
                >
                  <Text as="span" size="B400">
                    Retry
                  </Text>
                </Button>
                {loadedSession && (
                  <Button
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    onClick={() => void reloadApplication()}
                  >
                    <Text as="span" size="B400">
                      Reload Application
                    </Text>
                  </Button>
                )}
                <Button
                  variant="Critical"
                  fill="Soft"
                  outlined
                  onClick={requestLogout}
                  disabled={loggingOut}
                >
                  <Text as="span" size="B400">
                    Log Out
                  </Text>
                </Button>
              </Box>
            </Dialog>
          </Box>
        </SplashScreen>
      )}
      {splashView === 'loading' && <ClientRootLoading status={splashStatus} />}
      {splashView === 'client' && loadedSession && (
        <ServerConfigsLoader>
          {(serverConfigs) => (
            <CapabilitiesProvider value={serverConfigs.capabilities ?? {}}>
              <MediaConfigProvider value={serverConfigs.mediaConfig ?? {}}>
                <AuthMetadataProvider value={serverConfigs.authMetadata}>
                  <LiveVoiceController />
                  {children}
                </AuthMetadataProvider>
              </MediaConfigProvider>
            </CapabilitiesProvider>
          )}
        </ServerConfigsLoader>
      )}
    </>
  );
}
