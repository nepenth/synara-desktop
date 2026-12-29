import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Header,
  IconButton,
  Overlay,
  OverlayBackdrop,
  OverlayCenter,
  Spinner,
  Text,
} from '../../components/ui';
import { config } from '../../theme';
import { Dialog } from '../../components/modal-dialog';
import FocusTrap from '../../components/FocusTrap';
import { ContainerColor } from '../../styles/ContainerColor.css';
import { InlineMessage } from '../../components/inline-message';
import { stopPropagation } from '../../utils/keyboard';
import { VERIFY_DEVICE_PROMPT_COPY } from '../cross-signing/nativeIdentityReset';
import { NATIVE_CROSS_SIGNING_CHANGED } from '../cross-signing/nativeCrossSigning';
import {
  acceptNativeVerification,
  beginNativeVerificationSas,
  cancelNativeVerification,
  confirmNativeVerification,
  dismissNativeVerification,
  listNativeVerificationRequests,
  mismatchNativeVerification,
  nativeVerificationErrorMessage,
  NativeVerificationRequest,
  QR_SCANNED_CONFIRMATION_PROMPT,
  selectNativeVerificationRequest,
  startNativeVerification,
  subscribeNativeVerificationUpdates,
  verificationRequestAwaitsQrConfirmation,
  verificationRequestCanFallbackToSas,
  verificationRequestHasQr,
  verificationRequestHasSasCodes,
  verificationRequestNeedsSasStart,
  VERIFICATION_CLOSE_FAILED_COPY,
} from './nativeVerification';
import { useBlockWhatsNew } from '../../state/whatsNew';
import {
  getNativeDeviceSnapshot,
  NATIVE_DEVICE_TRUST_COPY,
  NativeDeviceSnapshot,
  ownStaleSignatureMessage,
  subscribeNativeDeviceUpdates,
} from '../settings/devices/nativeDevices';

const POLL_INTERVAL_MS = 500;

/**
 * The finished state. Matching codes do not by themselves sign this session:
 * when the core knows why it is still not verified, say that instead.
 */
function VerificationDoneMessage() {
  const [detail, setDetail] = useState<NativeDeviceSnapshot['ownVerificationDetail']>();
  useEffect(() => {
    let disposed = false;
    const read = () => {
      getNativeDeviceSnapshot()
        .then((snapshot) => {
          if (!disposed) setDetail(snapshot.ownVerificationDetail);
        })
        .catch(() => undefined);
    };
    read();
    // The session signs itself after the shared keys arrive; the owner wakes
    // device readers when that settles.
    const unsubscribe = subscribeNativeDeviceUpdates(read);
    return () => {
      disposed = true;
      unsubscribe();
    };
  }, []);
  if (detail === 'stale_signature') return <Text>{ownStaleSignatureMessage()}</Text>;
  if (detail === 'repair_failed') {
    return <Text priority="300">{NATIVE_DEVICE_TRUST_COPY.ownRepairFailed}</Text>;
  }
  return <Text>Your device is verified.</Text>;
}

function Waiting({ children }: { children: string }) {
  return (
    <Box alignItems="Center" gap="200">
      <Spinner variant="Secondary" size="200" />
      <Text size="T300">{children}</Text>
    </Box>
  );
}

function NativeQr({
  request,
  update,
  fail,
}: {
  request: NativeVerificationRequest;
  update: (request: NativeVerificationRequest) => void;
  fail: () => void;
}) {
  const [submitting, setSubmitting] = useState(false);
  const imageDataUrl = request.qr?.imageDataUrl;
  if (!imageDataUrl) return null;
  const fallback = verificationRequestCanFallbackToSas(request);
  return (
    <Box direction="Column" gap="400">
      <Text>
        Scan this QR code with Element or another verified Synara session. You can still compare
        emoji or number codes if the other device cannot scan.
      </Text>
      <Box justifyContent="Center">
        <img
          src={imageDataUrl}
          alt="Device verification QR code"
          width={220}
          height={220}
          style={{ imageRendering: 'pixelated', background: 'white', borderRadius: 8 }}
        />
      </Box>
      {request.qr?.scanned ? (
        <Waiting>QR code scanned. Waiting for your confirmation…</Waiting>
      ) : (
        <Waiting>Waiting for the other device to scan…</Waiting>
      )}
      {fallback && (
        <Button
          variant="Secondary"
          fill="Soft"
          outlined
          disabled={submitting}
          onClick={() => {
            setSubmitting(true);
            void beginNativeVerificationSas(request.flowId)
              .then(update)
              .catch(fail)
              .finally(() => setSubmitting(false));
          }}
        >
          <Text size="B400">Use emoji codes instead</Text>
        </Button>
      )}
    </Box>
  );
}

function NativeQrScanned({
  request,
  update,
  fail,
}: {
  request: NativeVerificationRequest;
  update: (request: NativeVerificationRequest) => void;
  fail: () => void;
}) {
  const [submitting, setSubmitting] = useState(false);
  const act = async (
    action: (flowId: string) => Promise<NativeVerificationRequest>
  ): Promise<void> => {
    setSubmitting(true);
    try {
      update(await action(request.flowId));
    } catch {
      fail();
    } finally {
      setSubmitting(false);
    }
  };
  return (
    <Box direction="Column" gap="400">
      <Text>{QR_SCANNED_CONFIRMATION_PROMPT}</Text>
      <Box gap="200" wrap="Wrap">
        <Button
          variant="Critical"
          fill="None"
          outlined
          disabled={submitting}
          onClick={() => void act(mismatchNativeVerification)}
        >
          <Text size="B400">It doesn&apos;t match</Text>
        </Button>
        <Button
          variant="Primary"
          disabled={submitting}
          onClick={() => void act(confirmNativeVerification)}
        >
          <Text size="B400">Confirm</Text>
        </Button>
      </Box>
    </Box>
  );
}

function NativeSas({
  request,
  update,
  fail,
}: {
  request: NativeVerificationRequest;
  update: (request: NativeVerificationRequest) => void;
  fail: () => void;
}) {
  const [submitting, setSubmitting] = useState(false);
  const act = async (
    action: (flowId: string) => Promise<NativeVerificationRequest>
  ): Promise<void> => {
    setSubmitting(true);
    try {
      update(await action(request.flowId));
    } catch {
      fail();
    } finally {
      setSubmitting(false);
    }
  };
  const emoji = request.sas?.emoji;
  const decimals = request.sas?.decimals;
  const hasCodes = verificationRequestHasSasCodes(request);
  if (!hasCodes) {
    return (
      <Box direction="Column" gap="200">
        <Text>
          Comparison codes are not ready. Do not confirm this session until both devices show the
          same emoji or numbers.
        </Text>
      </Box>
    );
  }

  return (
    <Box direction="Column" gap="400">
      <Text>Confirm the codes below are displayed on both devices in the same order.</Text>
      {emoji && emoji.length > 0 && (
        <Box
          className={ContainerColor({ variant: 'SurfaceVariant' })}
          style={{ borderRadius: config.radii.R400, padding: config.space.S500 }}
          gap="700"
          wrap="Wrap"
          justifyContent="Center"
        >
          {emoji.map((item, index) => (
            <Box
              key={`${item.symbol}-${item.description}-${index}`}
              direction="Column"
              gap="100"
              justifyContent="Center"
              alignItems="Center"
            >
              <Text size="H1">{item.symbol}</Text>
              <Text size="T200">{item.description}</Text>
            </Box>
          ))}
        </Box>
      )}
      {(!emoji || emoji.length === 0) && decimals && (
        <Box
          className={ContainerColor({ variant: 'SurfaceVariant' })}
          style={{ borderRadius: config.radii.R400, padding: config.space.S500 }}
          gap="500"
          justifyContent="Center"
        >
          {decimals.map((decimal) => (
            <Text
              key={decimal}
              size="H3"
              style={{ fontFamily: 'var(--font-mono)', fontVariantNumeric: 'tabular-nums' }}
            >
              {decimal}
            </Text>
          ))}
        </Box>
      )}
      <Box gap="200" wrap="Wrap">
        <Button
          variant="Critical"
          fill="Soft"
          outlined
          disabled={submitting || !hasCodes}
          onClick={() => void act(mismatchNativeVerification)}
        >
          <Text size="B400">They don&apos;t match</Text>
        </Button>
        <Button
          variant="Primary"
          disabled={submitting || !hasCodes}
          onClick={() => void act(confirmNativeVerification)}
        >
          <Text size="B400">They match</Text>
        </Button>
      </Box>
    </Box>
  );
}

export function NativeDeviceVerification({
  initialRequest,
  onExit,
  onCloseAnyway,
}: {
  initialRequest: NativeVerificationRequest;
  onExit: () => void;
  /** Close locally when Core cannot cancel or dismiss the flow. */
  onCloseAnyway?: (flowId: string) => void;
}) {
  const [request, setRequest] = useState(initialRequest);
  const [error, setError] = useState(false);
  const [closeFailed, setCloseFailed] = useState(false);
  const [working, setWorking] = useState(false);
  const [sasAttempt, setSasAttempt] = useState(0);
  const shouldBeginSas = verificationRequestNeedsSasStart(request);
  const requestFlowId = request.flowId;

  useEffect(() => setRequest(initialRequest), [initialRequest]);

  useEffect(() => {
    if (request.phase !== 'done') return;
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new Event(NATIVE_CROSS_SIGNING_CHANGED));
    }
  }, [request.phase]);

  useEffect(() => {
    let disposed = false;
    const poll = async () => {
      try {
        const inbox = await listNativeVerificationRequests();
        if (disposed) return;
        const refreshed = inbox.requests.find((item) => item.flowId === requestFlowId);
        if (refreshed) setRequest(refreshed);
      } catch {
        if (!disposed) setError(true);
      }
    };
    void poll();
    const interval = window.setInterval(() => void poll(), POLL_INTERVAL_MS);
    const unsubscribe = subscribeNativeVerificationUpdates(() => {
      void poll();
    });
    return () => {
      disposed = true;
      window.clearInterval(interval);
      unsubscribe();
    };
  }, [requestFlowId]);

  useEffect(() => {
    if (!shouldBeginSas) return;
    let disposed = false;
    setWorking(true);
    beginNativeVerificationSas(requestFlowId)
      .then((next) => {
        if (!disposed) setRequest(next);
      })
      .catch(() => {
        if (!disposed) setError(true);
      })
      .finally(() => {
        if (!disposed) setWorking(false);
      });
    return () => {
      disposed = true;
    };
  }, [requestFlowId, sasAttempt, shouldBeginSas]);

  const accept = async () => {
    setWorking(true);
    try {
      setRequest(await acceptNativeVerification(request.flowId));
    } catch {
      setError(true);
    } finally {
      setWorking(false);
    }
  };

  // Set once the flow is leaving so the trap's deactivation on unmount does
  // not ask Core to cancel a second time.
  const exiting = useRef(false);
  const close = useCallback(async () => {
    if (exiting.current) return;
    setWorking(true);
    setCloseFailed(false);
    try {
      if (
        request.phase === 'done' ||
        request.phase === 'mismatched' ||
        request.phase === 'cancelled' ||
        request.phase === 'failed'
      ) {
        await dismissNativeVerification(request.flowId);
      } else {
        await cancelNativeVerification(request.flowId);
      }
      exiting.current = true;
      onExit();
    } catch {
      // Never trap the user in the dialog: offer a local close instead.
      setCloseFailed(true);
    } finally {
      setWorking(false);
    }
  }, [onExit, request]);

  const closeAnyway = () => {
    exiting.current = true;
    if (onCloseAnyway) onCloseAnyway(request.flowId);
    else onExit();
  };

  return (
    <Overlay open backdrop={<OverlayBackdrop />}>
      <OverlayCenter>
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            // Escape behaves like the close X (cancel or dismiss), never while
            // a step is running. Clicking outside stays inert: the other device
            // is waiting on this flow.
            onDeactivate: () => void close(),
            clickOutsideDeactivates: false,
            escapeDeactivates: (evt) => (working ? false : stopPropagation(evt)),
          }}
        >
          <Dialog variant="Surface">
            <Header
              style={{
                padding: `0 ${config.space.S200} 0 ${config.space.S400}`,
                borderBottomWidth: config.borderWidth.B300,
              }}
              variant="Surface"
              size="500"
            >
              <Box grow="Yes">
                <Text as="h2" size="H4">
                  Device verification
                </Text>
              </Box>
              <IconButton
                size="300"
                radii="300"
                disabled={working}
                aria-label="Close verification"
                onClick={() => void close()}
              >
                <Icon src={Icons.Cross} />
              </IconButton>
            </Header>
            <Box style={{ padding: config.space.S400 }} direction="Column" gap="400">
              {request.phase === 'requested' &&
                (request.direction === 'incoming' ? (
                  <>
                    <Box direction="Column" gap="200">
                      <Text>
                        Accept this verification request to compare security codes with the
                        requesting device.
                      </Text>
                      {(request.otherUserId || request.otherDeviceId) && (
                        <Box direction="Column" gap="100">
                          {request.otherUserId && (
                            <Text size="T200" priority="300">
                              Account:{' '}
                              <Text
                                as="span"
                                size="T200"
                                style={{ fontFamily: 'var(--font-mono)' }}
                              >
                                {request.otherUserId}
                              </Text>
                            </Text>
                          )}
                          {request.otherDeviceId && (
                            <Text size="T200" priority="300">
                              Device ID:{' '}
                              <Text
                                as="span"
                                size="T200"
                                style={{ fontFamily: 'var(--font-mono)' }}
                              >
                                {request.otherDeviceId}
                              </Text>
                            </Text>
                          )}
                        </Box>
                      )}
                    </Box>
                    <Button variant="Primary" disabled={working} onClick={() => void accept()}>
                      <Text size="B400">Accept</Text>
                    </Button>
                  </>
                ) : (
                  <Waiting>Waiting for another device to accept…</Waiting>
                ))}
              {request.phase === 'ready' &&
                (verificationRequestHasQr(request) ? (
                  <NativeQr request={request} update={setRequest} fail={() => setError(true)} />
                ) : request.direction === 'incoming' ? (
                  <Waiting>Waiting for the other device to start comparison…</Waiting>
                ) : (
                  <Waiting>Starting secure comparison…</Waiting>
                ))}
              {(request.phase === 'started' || request.phase === 'keys_exchanging') &&
                (verificationRequestHasQr(request) ? (
                  <NativeQr request={request} update={setRequest} fail={() => setError(true)} />
                ) : (
                  <Waiting>Preparing comparison codes…</Waiting>
                ))}
              {request.phase === 'sas_ready' && (
                <Box direction="Column" gap="400">
                  {verificationRequestHasQr(request) && (
                    <NativeQr request={request} update={setRequest} fail={() => setError(true)} />
                  )}
                  <NativeSas request={request} update={setRequest} fail={() => setError(true)} />
                </Box>
              )}
              {verificationRequestAwaitsQrConfirmation(request) && (
                <NativeQrScanned
                  request={request}
                  update={setRequest}
                  fail={() => setError(true)}
                />
              )}
              {request.phase === 'confirmed' && (
                <Waiting>Waiting for the other device to finish…</Waiting>
              )}
              {request.phase === 'done' && (
                <>
                  <VerificationDoneMessage />
                  <Button variant="Primary" onClick={() => void close()}>
                    <Text size="B400">Done</Text>
                  </Button>
                </>
              )}
              {request.phase === 'cancelled' && (
                <>
                  <Text>Verification has been canceled.</Text>
                  <Button variant="Secondary" fill="Soft" onClick={() => void close()}>
                    <Text size="B400">Close</Text>
                  </Button>
                </>
              )}
              {request.phase === 'mismatched' && (
                <>
                  <Text>The security codes did not match. Verification was canceled safely.</Text>
                  <Button variant="Secondary" fill="Soft" onClick={() => void close()}>
                    <Text size="B400">Close</Text>
                  </Button>
                </>
              )}
              {request.phase === 'failed' && (
                <>
                  <Text>
                    Verification stopped because the secure comparison could not be accepted.
                  </Text>
                  <Button variant="Secondary" fill="Soft" onClick={() => void close()}>
                    <Text size="B400">Close</Text>
                  </Button>
                </>
              )}
              {closeFailed && (
                <>
                  <InlineMessage tone="critical">{VERIFICATION_CLOSE_FAILED_COPY}</InlineMessage>
                  <Button variant="Secondary" fill="Soft" disabled={working} onClick={closeAnyway}>
                    <Text size="B400">Close anyway</Text>
                  </Button>
                </>
              )}
              {error && (
                <>
                  <InlineMessage tone="critical">{nativeVerificationErrorMessage()}</InlineMessage>
                  {shouldBeginSas && (
                    <Button
                      variant="Secondary"
                      fill="Soft"
                      disabled={working}
                      onClick={() => {
                        setError(false);
                        setSasAttempt((attempt) => attempt + 1);
                      }}
                    >
                      <Text size="B400">Retry</Text>
                    </Button>
                  )}
                </>
              )}
            </Box>
          </Dialog>
        </FocusTrap>
      </OverlayCenter>
    </Overlay>
  );
}

export function NativeVerificationInboxRenderer() {
  const [request, setRequest] = useState<NativeVerificationRequest>();
  const [unavailable, setUnavailable] = useState(false);
  // Flows closed locally after a failed cancel; the poll must not reopen them.
  const hiddenFlowIds = useRef(new Set<string>());
  const handleExit = useCallback(() => setRequest(undefined), []);
  const handleCloseAnyway = useCallback((flowId: string) => {
    hiddenFlowIds.current.add(flowId);
    setRequest(undefined);
  }, []);

  useEffect(() => {
    let disposed = false;
    const poll = async () => {
      try {
        const inbox = await listNativeVerificationRequests();
        if (disposed) return;
        setRequest((current) =>
          selectNativeVerificationRequest(inbox.requests, current?.flowId, hiddenFlowIds.current)
        );
        setUnavailable(false);
      } catch {
        if (!disposed) setUnavailable(true);
      }
    };
    void poll();
    const interval = window.setInterval(() => void poll(), POLL_INTERVAL_MS);
    const unsubscribe = subscribeNativeVerificationUpdates(() => {
      void poll();
    });
    return () => {
      disposed = true;
      window.clearInterval(interval);
      unsubscribe();
    };
  }, []);

  // A verification request needs an answer before "What's new".
  useBlockWhatsNew(!unavailable && !!request);

  if (unavailable) return null;
  if (!request) return null;
  return (
    <NativeDeviceVerification
      initialRequest={request}
      onExit={handleExit}
      onCloseAnyway={handleCloseAnyway}
    />
  );
}

export function NativeStartVerification({
  deviceId,
  onExit,
}: {
  deviceId?: string;
  onExit: () => void;
}) {
  const [starting, setStarting] = useState(false);
  const [error, setError] = useState(false);

  const start = async () => {
    setStarting(true);
    setError(false);
    try {
      await startNativeVerification(deviceId);
      // The app-chrome inbox presents the live flow so it survives Settings.
      onExit();
    } catch {
      setError(true);
    } finally {
      setStarting(false);
    }
  };

  return (
    <Box direction="Column" gap="200" alignItems="Start">
      <Button
        variant="Primary"
        size="300"
        radii="300"
        disabled={starting}
        before={starting ? <Spinner size="100" variant="Primary" fill="Solid" /> : undefined}
        onClick={() => void start()}
      >
        <Text size="B300">{deviceId ? 'Verify' : VERIFY_DEVICE_PROMPT_COPY.verifyWithDevice}</Text>
      </Button>
      {error && (
        <InlineMessage tone="critical">
          Could not start verification. Log in on Element or another Synara session, keep that
          client online, then try again.
        </InlineMessage>
      )}
    </Box>
  );
}
