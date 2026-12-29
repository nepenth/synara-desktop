import React, { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Icon, Icons } from 'folds';
import FocusTrap from '../../components/FocusTrap';
import { isSynaraDesktop } from '../../utils/desktop';
import { showToast } from '../../components/toast';
import { SynaraSegmentedControl, Text } from '../../components/ui';
import {
  configureLiveVoice,
  listenLiveVoiceTranscript,
  normalizeLiveVoiceProtocol,
  normalizeVoiceId,
  saveSyncedLiveVoiceSettings,
  setLiveVoiceMuted,
  setLiveVoicePtt,
  startLiveVoice,
  stopLiveVoice,
  trimCaptionAtWordBoundary,
} from './liveVoiceBridge';
import {
  closeGeneralLiveVoice,
  openGeneralLiveVoice,
  updateLiveVoiceStatusSnapshot,
  useGeneralLiveVoiceOpen,
  useHasMountedRoomVoiceBar,
  useLiveVoiceSnapshot,
} from './LiveVoiceController';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { getNativeRoom } from '../../native/nativeSession';
import { LiveVoiceWaveformGlyph } from './LiveVoiceBar';
import { composerErrorMessage } from './composerSendError';
import * as css from './GeneralLiveVoiceModal.css';

const ORB_BAR_WEIGHTS = [0.38, 0.72, 1.0, 0.86, 0.62, 0.9, 0.44];

function hostFromUrl(raw: string): string {
  try {
    const parsed = new URL(raw);
    return parsed.host || raw;
  } catch {
    return raw;
  }
}

function isSpaceBlocked(): boolean {
  const el = document.activeElement as HTMLElement | null;
  if (!el) return false;
  if (el.dataset.liveVoicePtt === 'true') return false;
  const tag = el.tagName;
  return (
    tag === 'INPUT' ||
    tag === 'TEXTAREA' ||
    tag === 'SELECT' ||
    tag === 'BUTTON' ||
    tag === 'A' ||
    el.isContentEditable
  );
}

/**
 * Standalone Direct Live Voice dialog + minimized floating pill for Desktop
 * (macOS and Linux). Renders via a top-level body portal so it always appears
 * above Settings overlays, pins primary controls to a non-clipping footer dock,
 * and suppresses its floating pill whenever a Room LiveVoiceBar is visible.
 */
export function GeneralLiveVoiceModal() {
  const isOpen = useGeneralLiveVoiceOpen();
  const hasMountedRoomBar = useHasMountedRoomVoiceBar();
  const { navigateRoom } = useRoomNavigate();
  const { status, level, playbackActive } = useLiveVoiceSnapshot();
  const [caption, setCaption] = useState('');
  const [busy, setBusy] = useState(false);
  const pttHeldRef = useRef(false);
  const captionTurnCompleteRef = useRef(false);
  const autoConnectForOpenRef = useRef(false);

  const isGeneralConnecting =
    status?.state === 'connecting' &&
    !status.activeRoomId &&
    (status.activeMode === 'general' || status.activeMode === null);
  const isGeneralLive =
    status?.state === 'live' && status.activeMode === 'general' && !status.activeRoomId;
  const isGeneralSession = isGeneralLive || isGeneralConnecting;
  const activeRoomId = status?.activeRoomId ?? null;
  const isRoomConnecting = status?.state === 'connecting' && Boolean(activeRoomId);
  const isRoomLive = status?.state === 'live' && Boolean(activeRoomId);
  const isRoomSession = isRoomLive || isRoomConnecting;
  const activeRoomName = activeRoomId
    ? getNativeRoom(activeRoomId)?.name?.trim() || 'Active room'
    : undefined;
  const isGeneralError =
    status?.state === 'error' &&
    Boolean(status.lastError) &&
    (!status.lastErrorMode || status.lastErrorMode === 'general');
  const configured = Boolean(status?.configured);
  const pttEnabled = Boolean(status?.pttMode);
  const pttModeLocked = Boolean(status?.pttModeLocked);
  const muted = Boolean(status?.muted);
  const effectivePlayback = playbackActive || Boolean(status?.playbackActive);

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let disposed = false;
    let unlisten: (() => void) | undefined;
    void listenLiveVoiceTranscript((evt) => {
      if (disposed || evt.roomId !== '') return;
      if (evt.done) {
        captionTurnCompleteRef.current = true;
        setCaption((prev) => {
          const trimmed = prev.trim();
          if (trimmed) return trimmed;
          return evt.finalText ? trimCaptionAtWordBoundary(evt.finalText.trim(), 480) : '';
        });
      } else if (evt.delta) {
        setCaption((prev) => {
          const base = captionTurnCompleteRef.current ? '' : prev;
          captionTurnCompleteRef.current = false;
          return trimCaptionAtWordBoundary(`${base}${evt.delta}`, 480);
        });
      }
    }).then((fn) => {
      if (disposed) fn();
      else unlisten = fn;
    });
    return () => {
      disposed = true;
      unlisten?.();
    };
  }, []);

  const releasePtt = useCallback(() => {
    if (!pttHeldRef.current) return;
    pttHeldRef.current = false;
    void setLiveVoicePtt(false).catch(() => {});
  }, []);

  const pressPtt = useCallback(() => {
    if (pttHeldRef.current) return;
    pttHeldRef.current = true;
    void setLiveVoicePtt(true).catch(() => {});
  }, []);

  const handleDismiss = useCallback(() => {
    releasePtt();
    closeGeneralLiveVoice();
    // Clear Direct Live Voice error state on Done so it never bleeds elsewhere.
    if (isGeneralError) {
      void stopLiveVoice()
        .then((next) => {
          if (next) updateLiveVoiceStatusSnapshot(next);
        })
        .catch(() => {});
    }
  }, [isGeneralError, releasePtt]);

  const handleStart = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    setCaption('');
    captionTurnCompleteRef.current = false;
    try {
      const next = await startLiveVoice({ mode: 'general' });
      if (next) updateLiveVoiceStatusSnapshot(next);
    } catch (err) {
      showToast(composerErrorMessage(err, 'Could not start Live Voice. Try again.'), {
        tone: 'critical',
      });
    } finally {
      setBusy(false);
    }
  }, [busy]);

  // Auto-connect once when opening the modal if configured and not already in a direct call.
  useEffect(() => {
    if (!isOpen) {
      autoConnectForOpenRef.current = false;
      releasePtt();
      return;
    }
    if (autoConnectForOpenRef.current) return;
    autoConnectForOpenRef.current = true;
    if (configured && !isGeneralSession && !busy) {
      void handleStart();
    }
  }, [isOpen, configured, isGeneralSession, busy, handleStart, releasePtt]);

  // Keyboard shortcuts: Escape minimizes/dismisses, Spacebar triggers Push-to-talk.
  useEffect(() => {
    if (!isOpen) return undefined;
    const onKeyDown = (evt: KeyboardEvent) => {
      if (evt.key === 'Escape') {
        evt.preventDefault();
        handleDismiss();
        return;
      }
      if (
        isGeneralLive &&
        pttEnabled &&
        evt.code === 'Space' &&
        !evt.repeat &&
        !evt.metaKey &&
        !evt.ctrlKey &&
        !evt.altKey &&
        !isSpaceBlocked()
      ) {
        evt.preventDefault();
        pressPtt();
      }
    };
    const onKeyUp = (evt: KeyboardEvent) => {
      if (evt.code === 'Space') releasePtt();
    };
    const onBlur = () => releasePtt();
    const onPointerUp = () => releasePtt();
    window.addEventListener('keydown', onKeyDown);
    window.addEventListener('keyup', onKeyUp);
    window.addEventListener('blur', onBlur);
    window.addEventListener('pointerup', onPointerUp);
    return () => {
      window.removeEventListener('keydown', onKeyDown);
      window.removeEventListener('keyup', onKeyUp);
      window.removeEventListener('blur', onBlur);
      window.removeEventListener('pointerup', onPointerUp);
      releasePtt();
    };
  }, [isOpen, isGeneralLive, pttEnabled, handleDismiss, pressPtt, releasePtt]);

  const handleEnd = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    releasePtt();
    try {
      const next = await stopLiveVoice();
      if (next) updateLiveVoiceStatusSnapshot(next);
      setCaption('');
      closeGeneralLiveVoice();
    } catch {
      showToast('Failed to stop Live Voice.', { tone: 'critical' });
    } finally {
      setBusy(false);
    }
  }, [busy, releasePtt]);

  const handleSetPttMode = useCallback(
    async (nextPtt: boolean) => {
      if (!status || pttModeLocked) return;
      try {
        const protocol = normalizeLiveVoiceProtocol(status.protocol);
        const voice = normalizeVoiceId(status.voice);
        const next = await configureLiveVoice({
          protocol,
          endpointUrl: status.endpointUrl,
          model: status.model,
          voice,
          pttMode: nextPtt,
          autoSpeakAgentReplies: status.autoSpeakAgentReplies,
          roomReplyDetail: status.roomReplyDetail,
          roomInstructions: status.roomInstructions,
        });
        if (next) updateLiveVoiceStatusSnapshot(next);
        void saveSyncedLiveVoiceSettings({
          protocol,
          endpointUrl: status.endpointUrl,
          model: status.model,
          voice,
          pttMode: nextPtt,
          autoSpeakAgentReplies: status.autoSpeakAgentReplies,
          roomReplyDetail: status.roomReplyDetail,
          roomInstructions: status.roomInstructions,
        }).catch(() => {});
      } catch {
        showToast('Could not switch microphone mode.', { tone: 'critical' });
      }
    },
    [status, pttModeLocked]
  );

  const handleToggleMute = useCallback(async () => {
    try {
      const next = await setLiveVoiceMuted(!muted);
      if (next) updateLiveVoiceStatusSnapshot(next);
    } catch {
      showToast('Could not toggle microphone mute.', { tone: 'critical' });
    }
  }, [muted]);

  if (!isSynaraDesktop()) return null;

  // Minimized floating pill: show whenever ANY Live Voice session (Direct OR
  // room delegation) is live/connecting and no room LiveVoiceBar is mounted so
  // an active microphone is never invisible.
  if (!isOpen) {
    if ((!isGeneralSession && !isRoomSession) || hasMountedRoomBar) return null;
    const isConnecting = isGeneralConnecting || isRoomConnecting;
    const scopeLabel = isRoomSession ? (activeRoomName ?? 'Active room') : 'Direct';
    const pillSubtitle = isConnecting
      ? `Connecting · ${scopeLabel}`
      : effectivePlayback
        ? `Speaking · ${scopeLabel}`
        : !pttEnabled && muted
          ? `Muted · ${scopeLabel}`
          : isRoomSession
            ? `${scopeLabel} · Return to room`
            : 'Direct · Click to open';

    return createPortal(
      <div
        className={css.FloatingPill}
        role="region"
        aria-label={
          isRoomSession
            ? `Active Live Voice session in ${scopeLabel}`
            : 'Active Live Voice conversation'
        }
        data-testid="general-live-voice-pill"
      >
        <button
          type="button"
          className={css.FloatingPillOpen}
          onClick={() => {
            if (isRoomSession && activeRoomId) {
              navigateRoom(activeRoomId);
            } else {
              openGeneralLiveVoice();
            }
          }}
        >
          <span className={css.FloatingPillGlyph} aria-hidden="true">
            <LiveVoiceWaveformGlyph size={15} />
          </span>
          <div>
            <Text size="T300" style={{ fontWeight: 600 }}>
              Live Voice
            </Text>
            <Text size="T200" priority="300">
              {pillSubtitle}
            </Text>
          </div>
        </button>
        {!pttEnabled && !isConnecting && (
          <button
            type="button"
            className={css.HeaderButton}
            data-active={muted}
            aria-pressed={muted}
            onClick={() => void handleToggleMute()}
          >
            {muted ? 'Unmute' : 'Mute'}
          </button>
        )}
        <button
          type="button"
          className={css.FloatingPillEnd}
          disabled={busy}
          onClick={() => void handleEnd()}
        >
          End
        </button>
      </div>,
      document.body
    );
  }

  const tone = isGeneralError
    ? 'error'
    : effectivePlayback
      ? 'speaking'
      : !pttEnabled && muted
        ? 'muted'
        : 'listening';

  const statusHeadline = !configured
    ? 'Voice endpoint not configured'
    : isGeneralConnecting
      ? 'Connecting…'
      : isGeneralLive
        ? effectivePlayback
          ? 'Speaking'
          : pttEnabled
            ? status?.pttActive
              ? 'Listening'
              : 'Ready to speak'
            : muted
              ? 'Microphone muted'
              : 'Listening'
        : isGeneralError
          ? 'Connection error'
          : 'Ready to connect';

  const protocolLabel = status?.protocol === 'gemini_live' ? 'Gemini Live' : 'OpenAI Realtime';
  const endpointHost = status?.endpointUrl ? hostFromUrl(status.endpointUrl) : '';
  const connectionMeta = endpointHost ? `${protocolLabel} · ${endpointHost}` : protocolLabel;
  const animateOrb = isGeneralConnecting || effectivePlayback;
  const effectiveLevel = muted ? 0 : Math.min(1, Math.max(0, level));

  return createPortal(
    <FocusTrap
      focusTrapOptions={{
        returnFocusOnDeactivate: true,
        clickOutsideDeactivates: false,
        escapeDeactivates: false,
      }}
    >
      <div
        className={css.Backdrop}
        role="presentation"
        onClick={(evt) => {
          if (evt.target === evt.currentTarget) handleDismiss();
        }}
      >
        <div
          className={css.DialogSurface}
          data-tone={tone}
          role="dialog"
          aria-modal="true"
          aria-label="Live Voice"
          data-testid="general-live-voice-modal"
        >
          <header className={css.Header}>
            <div className={css.HeaderMeta}>
              <span className={css.Title}>Live Voice</span>
              <span className={css.MetaPill}>Direct</span>
            </div>
            <button type="button" className={css.HeaderButton} onClick={handleDismiss}>
              {isGeneralSession ? 'Minimize' : 'Done'}
            </button>
          </header>

          <div className={css.StageScroll}>
            <div className={css.StageContent}>
              <div className={css.OrbStage} aria-hidden="true">
                <span
                  className={css.OrbAurora}
                  style={
                    !animateOrb && effectiveLevel > 0.02
                      ? { transform: `scale(${(0.96 + effectiveLevel * 0.24).toFixed(2)})` }
                      : undefined
                  }
                />
                <span className={css.OrbRing} />
                <span className={css.OrbCore}>
                  <span className={css.EqBars}>
                    {ORB_BAR_WEIGHTS.map((weight, idx) => {
                      const scale = animateOrb
                        ? undefined
                        : Math.max(0.2, Math.min(1, 0.22 + effectiveLevel * weight * 1.15));
                      return (
                        <span
                          // eslint-disable-next-line react/no-array-index-key
                          key={idx}
                          className={animateOrb ? `${css.EqBar} ${css.EqBarAnimated}` : css.EqBar}
                          style={
                            animateOrb
                              ? { animationDelay: `${idx * 95}ms` }
                              : { transform: `scaleY(${scale?.toFixed(2)})` }
                          }
                        />
                      );
                    })}
                  </span>
                </span>
              </div>

              <div className={css.StatusBlock}>
                <div className={css.StatusHeadline}>{statusHeadline}</div>
                <div className={css.StatusSubtle}>{connectionMeta}</div>
              </div>

              {caption ? (
                <div className={css.TranscriptCard} data-testid="general-live-voice-caption">
                  {caption}
                </div>
              ) : null}

              {isGeneralError && status?.lastError ? (
                <div className={css.ErrorCard} role="alert">
                  <Icon size="100" src={Icons.Warning} />
                  <span>
                    {composerErrorMessage(
                      status.lastError,
                      'Live Voice encountered a connection error.'
                    )}
                  </span>
                </div>
              ) : null}

              {!configured ? (
                <Text size="T200" priority="300" style={{ textAlign: 'center' }}>
                  Configure a Live Voice endpoint in Settings → Voice to start a direct
                  conversation.
                </Text>
              ) : null}
            </div>
          </div>

          <footer className={css.FooterDock}>
            {isGeneralConnecting ? (
              <div className={css.PrimaryActionRow}>
                <button type="button" className={css.PrimaryButton} disabled>
                  <LiveVoiceWaveformGlyph size={16} />
                  <span>Connecting…</span>
                </button>
                <button
                  type="button"
                  className={css.EndCallButton}
                  disabled={busy}
                  onClick={() => void handleEnd()}
                >
                  Cancel
                </button>
              </div>
            ) : isGeneralLive ? (
              <>
                <div
                  title={
                    pttModeLocked
                      ? 'Reconnect to switch microphone mode for Gemini Live'
                      : undefined
                  }
                >
                  <SynaraSegmentedControl
                    label="Microphone mode"
                    value={pttEnabled ? 'ptt' : 'handsfree'}
                    disabled={pttModeLocked}
                    onChange={(next) => void handleSetPttMode(next === 'ptt')}
                    options={[
                      { value: 'ptt', label: 'Push-to-talk' },
                      { value: 'handsfree', label: 'Hands-free' },
                    ]}
                  />
                </div>
                {pttModeLocked ? (
                  <div className={css.ModeLockHint}>
                    Reconnect to switch microphone mode on Gemini Live.
                  </div>
                ) : null}

                <div className={css.PrimaryActionRow}>
                  {pttEnabled ? (
                    <button
                      type="button"
                      className={css.PrimaryButton}
                      data-live-voice-ptt="true"
                      data-active={Boolean(status?.pttActive)}
                      onPointerDown={(evt) => {
                        evt.currentTarget.setPointerCapture?.(evt.pointerId);
                        pressPtt();
                      }}
                      onPointerUp={releasePtt}
                      onPointerCancel={releasePtt}
                      onLostPointerCapture={releasePtt}
                      onKeyDown={(evt) => {
                        if (evt.key === ' ' || evt.key === 'Enter') {
                          evt.preventDefault();
                          pressPtt();
                        }
                      }}
                      onKeyUp={(evt) => {
                        if (evt.key === ' ' || evt.key === 'Enter') {
                          evt.preventDefault();
                          releasePtt();
                        }
                      }}
                    >
                      <Icon size="100" src={Icons.Mic} />
                      <span>{status?.pttActive ? 'Speaking…' : 'Hold to speak (Space)'}</span>
                    </button>
                  ) : (
                    <button
                      type="button"
                      className={css.PrimaryButton}
                      data-variant="muted"
                      data-active={muted}
                      aria-pressed={muted}
                      onClick={() => void handleToggleMute()}
                    >
                      <Icon size="100" src={Icons.Mic} />
                      <span>{muted ? 'Muted — Click to Unmute' : 'Mute Microphone'}</span>
                    </button>
                  )}

                  <button
                    type="button"
                    className={css.EndCallButton}
                    disabled={busy}
                    onClick={() => void handleEnd()}
                  >
                    End
                  </button>
                </div>
              </>
            ) : configured ? (
              <button
                type="button"
                className={css.PrimaryButton}
                data-variant="solid"
                disabled={busy}
                onClick={() => void handleStart()}
              >
                <LiveVoiceWaveformGlyph size={16} />
                <span>{isGeneralError ? 'Try Again' : 'Start Live Voice'}</span>
              </button>
            ) : null}
          </footer>
        </div>
      </div>
    </FocusTrap>,
    document.body
  );
}
