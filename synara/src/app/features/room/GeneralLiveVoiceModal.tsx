import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Icon, Icons, Text } from 'folds';
import { isSynaraDesktop } from '../../utils/desktop';
import { showToast } from '../../components/toast';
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
} from './liveVoiceBridge';
import {
  closeGeneralLiveVoice,
  openGeneralLiveVoice,
  updateLiveVoiceStatusSnapshot,
  useGeneralLiveVoiceOpen,
  useLiveVoiceSnapshot,
} from './LiveVoiceController';
import { LiveVoiceWaveformGlyph } from './LiveVoiceBar';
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
 * Standalone Direct Omni Voice dialog + minimized floating pill for Desktop
 * (macOS and Linux). Always pins primary controls to a non-clipping footer dock
 * while letting the orb + transcript stage scroll cleanly at any window height.
 */
export function GeneralLiveVoiceModal() {
  const isOpen = useGeneralLiveVoiceOpen();
  const { status, level, playbackActive } = useLiveVoiceSnapshot();
  const [caption, setCaption] = useState('');
  const [busy, setBusy] = useState(false);
  const pttHeldRef = useRef(false);
  const captionTurnCompleteRef = useRef(false);
  const autoConnectForOpenRef = useRef(false);

  const isGeneralSession =
    (status?.state === 'live' || status?.state === 'connecting') &&
    status.activeMode === 'general' &&
    !status.activeRoomId;
  const isConnecting = status?.state === 'connecting' && status.activeMode === 'general';
  const isError = status?.state === 'error' && Boolean(status.lastError);
  const configured = Boolean(status?.configured);
  const pttEnabled = Boolean(status?.pttMode);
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
          return evt.finalText?.trim().slice(-480) ?? '';
        });
      } else if (evt.delta) {
        setCaption((prev) => {
          const base = captionTurnCompleteRef.current ? '' : prev;
          captionTurnCompleteRef.current = false;
          return `${base}${evt.delta}`.slice(-480);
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

  const handleStart = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    setCaption('');
    captionTurnCompleteRef.current = false;
    try {
      const next = await startLiveVoice({ mode: 'general' });
      if (next) updateLiveVoiceStatusSnapshot(next);
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Could not start Omni Voice.');
    } finally {
      setBusy(false);
    }
  }, [busy]);

  // Auto-connect once when opening the modal if configured and not already in a general call.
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

  // Keyboard shortcuts: Escape minimizes, Spacebar triggers Push-to-Talk.
  useEffect(() => {
    if (!isOpen) return undefined;
    const onKeyDown = (evt: KeyboardEvent) => {
      if (evt.key === 'Escape') {
        evt.preventDefault();
        releasePtt();
        closeGeneralLiveVoice();
        return;
      }
      if (
        isGeneralSession &&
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
  }, [isOpen, isGeneralSession, pttEnabled, pressPtt, releasePtt]);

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
      showToast('Failed to stop Omni Voice.');
    } finally {
      setBusy(false);
    }
  }, [busy, releasePtt]);

  const handleSetPttMode = useCallback(
    async (nextPtt: boolean) => {
      if (!status) return;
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
        showToast('Could not switch microphone mode.');
      }
    },
    [status]
  );

  const handleToggleMute = useCallback(async () => {
    try {
      const next = await setLiveVoiceMuted(!muted);
      if (next) updateLiveVoiceStatusSnapshot(next);
    } catch {
      showToast('Could not toggle microphone mute.');
    }
  }, [muted]);

  if (!isSynaraDesktop()) return null;

  // Minimized floating Omni Voice pill while a direct conversation is active.
  if (!isOpen) {
    if (!isGeneralSession) return null;
    return (
      <div
        className={css.FloatingPill}
        role="region"
        aria-label="Active Omni Voice conversation"
        data-testid="general-live-voice-pill"
      >
        <button
          type="button"
          className={css.FloatingPillOpen}
          onClick={() => openGeneralLiveVoice()}
        >
          <LiveVoiceWaveformGlyph size={16} />
          <div>
            <Text size="T300" style={{ fontWeight: 650 }}>
              Omni Voice
            </Text>
            <Text size="T200" priority="300">
              {isConnecting ? 'Connecting…' : effectivePlayback ? 'Speaking' : 'Tap to reopen'}
            </Text>
          </div>
        </button>
        <button
          type="button"
          className={css.FloatingPillEnd}
          disabled={busy}
          onClick={() => void handleEnd()}
        >
          End
        </button>
      </div>
    );
  }

  const tone = isError
    ? 'error'
    : effectivePlayback
      ? 'speaking'
      : !pttEnabled && muted
        ? 'muted'
        : 'listening';

  const statusHeadline = !configured
    ? 'Voice endpoint not configured'
    : isConnecting
      ? 'Connecting…'
      : isGeneralSession
        ? effectivePlayback
          ? 'Speaking'
          : pttEnabled
            ? status?.pttActive
              ? 'Listening'
              : 'Ready — hold to talk'
            : muted
              ? 'Microphone muted'
              : 'Listening'
        : isError
          ? 'Connection error'
          : 'Ready to talk';

  const protocolLabel = status?.protocol === 'gemini_live' ? 'Gemini Live' : 'OpenAI Realtime';
  const endpointHost = status?.endpointUrl ? hostFromUrl(status.endpointUrl) : protocolLabel;
  const animateOrb = isConnecting || effectivePlayback;
  const effectiveLevel = muted ? 0 : Math.min(1, Math.max(0, level));

  return (
    <div
      className={css.Backdrop}
      role="presentation"
      onClick={(evt) => {
        if (evt.target === evt.currentTarget) closeGeneralLiveVoice();
      }}
    >
      <div
        className={css.DialogSurface}
        data-tone={tone}
        role="dialog"
        aria-modal="true"
        aria-label="Direct Omni Voice"
        data-testid="general-live-voice-modal"
      >
        <header className={css.Header}>
          <div className={css.HeaderMeta}>
            <div className={css.TitleRow}>
              <span className={css.Title}>Omni Voice</span>
              <span className={css.MetaPill}>Direct</span>
              <span className={css.MetaPill} data-kind="tools">
                Tools enabled
              </span>
            </div>
            <div className={css.BadgeRow}>
              <span className={css.MetaPill} data-kind="subtle">
                {protocolLabel}
              </span>
            </div>
          </div>
          <button
            type="button"
            className={css.HeaderButton}
            onClick={() => closeGeneralLiveVoice()}
          >
            {isGeneralSession ? 'Minimize' : 'Done'}
          </button>
        </header>

        <div className={css.StageScroll}>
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
            <div className={css.StatusSubtle}>{endpointHost}</div>
          </div>

          {caption ? (
            <div className={css.TranscriptCard} data-testid="general-live-voice-caption">
              {caption}
            </div>
          ) : null}

          {isError && status?.lastError ? (
            <div className={css.ErrorCard} role="alert">
              {status.lastError}
            </div>
          ) : null}

          {!configured ? (
            <Text size="T200" priority="300" style={{ textAlign: 'center' }}>
              Configure a Live Voice endpoint in Settings → Voice to start a direct conversation.
            </Text>
          ) : null}
        </div>

        <footer className={css.FooterDock}>
          {isGeneralSession ? (
            <>
              <div className={css.ModeSegmented} role="group" aria-label="Microphone mode">
                <button
                  type="button"
                  className={css.ModeSegmentBtn}
                  aria-pressed={pttEnabled}
                  onClick={() => void handleSetPttMode(true)}
                >
                  Hold to talk
                </button>
                <button
                  type="button"
                  className={css.ModeSegmentBtn}
                  aria-pressed={!pttEnabled}
                  onClick={() => void handleSetPttMode(false)}
                >
                  Open mic
                </button>
              </div>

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
                    <span>{status?.pttActive ? 'Talking…' : 'Hold to Talk (Space)'}</span>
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
              <span>{isError ? 'Try Again' : 'Start Conversation'}</span>
            </button>
          ) : null}
        </footer>
      </div>
    </div>
  );
}
