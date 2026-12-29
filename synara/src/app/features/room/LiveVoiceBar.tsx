import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Box, Icon, Icons, Text } from 'folds';
import { isSynaraDesktop } from '../../utils/desktop';
import { showToast } from '../../components/toast';
import { SynaraSegmentedControl, Tooltip, TooltipProvider } from '../../components/ui';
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
  openGeneralLiveVoice,
  registerMountedRoomVoiceBar,
  setLiveVoiceActiveThreadRoot,
  updateLiveVoiceStatusSnapshot,
  useGeneralLiveVoiceOpen,
  useIsLiveVoiceConfigured,
  useLiveVoiceSnapshot,
} from './LiveVoiceController';
import { getNativeRoom } from '../../native/nativeSession';
import { portalOpen } from '../desktop-keyboard/appShortcutHandlers';
import { composerErrorMessage } from './composerSendError';
import * as css from './LiveVoiceBar.css';

type LiveVoiceBarProps = {
  roomId: string;
  threadRootEventId?: string;
};

function isSpaceShortcutBlockedByFocus(): boolean {
  const el = document.activeElement as HTMLElement | null;
  if (!el) return false;
  if (el.dataset.liveVoicePtt === 'true') return false;
  const tag = el.tagName;
  if (
    tag === 'INPUT' ||
    tag === 'TEXTAREA' ||
    tag === 'SELECT' ||
    tag === 'BUTTON' ||
    tag === 'A'
  ) {
    return true;
  }
  if (el.isContentEditable) return true;
  const role = el.getAttribute('role');
  return role === 'button' || role === 'switch' || role === 'menuitem' || role === 'checkbox';
}

/** Crisp 5-bar Live Voice waveform glyph (used in header button & hover rail). */
export function LiveVoiceWaveformGlyph({ size = 15 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      aria-hidden="true"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <rect x="1.5" y="7" width="2" height="4" rx="1" fill="currentColor" />
      <rect x="4.8" y="4" width="2" height="10" rx="1" fill="currentColor" />
      <rect x="8.1" y="2" width="2" height="14" rx="1" fill="currentColor" />
      <rect x="11.4" y="4.5" width="2" height="9" rx="1" fill="currentColor" />
      <rect x="14.7" y="6.5" width="2" height="5" rx="1" fill="currentColor" />
    </svg>
  );
}

const BAR_WEIGHTS = [0.45, 0.85, 1, 0.8, 0.5];

function ReactiveWaveformOrb({ level, animated }: { level: number; animated: boolean }) {
  return (
    <span className={css.OrbWrap} aria-hidden="true">
      <span className={css.WaveBars}>
        {BAR_WEIGHTS.map((weight, idx) => {
          const scale = animated
            ? undefined
            : Math.max(0.22, Math.min(1, 0.24 + level * weight * 1.15));
          return (
            <span
              // eslint-disable-next-line react/no-array-index-key
              key={idx}
              className={animated ? `${css.WaveBar} ${css.WaveBarAnimated}` : css.WaveBar}
              style={
                animated
                  ? { animationDelay: `${idx * 120}ms` }
                  : { transform: `scaleY(${scale?.toFixed(2)})` }
              }
            />
          );
        })}
      </span>
    </span>
  );
}

/**
 * Compact room header entry point for Live Voice.
 * Visible ONLY when a Live Voice endpoint is configured (or a call is active).
 * Keeps idle rooms completely free of any persistent top bar.
 */
export function LiveVoiceHeaderButton({ roomId }: { roomId: string }) {
  const configured = useIsLiveVoiceConfigured();
  const { status } = useLiveVoiceSnapshot();
  const [busy, setBusy] = useState(false);

  const isLiveHere =
    (status?.state === 'live' || status?.state === 'connecting') && status.activeRoomId === roomId;
  const isLiveElsewhere =
    (status?.state === 'live' || status?.state === 'connecting') &&
    ((status.activeMode === 'general' && !status.activeRoomId) ||
      (Boolean(status.activeRoomId) && status.activeRoomId !== roomId));

  const handleClick = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    try {
      if (isLiveHere) {
        const next = await stopLiveVoice();
        if (next) updateLiveVoiceStatusSnapshot(next);
      } else {
        const next = await startLiveVoice({ roomId, mode: 'delegation' });
        if (next) updateLiveVoiceStatusSnapshot(next);
      }
    } catch (err) {
      showToast(composerErrorMessage(err, 'Could not toggle Live Voice. Try again.'), {
        tone: 'critical',
      });
    } finally {
      setBusy(false);
    }
  }, [busy, isLiveHere, roomId]);

  if (!isSynaraDesktop() || (!configured && !isLiveHere && !isLiveElsewhere)) {
    return null;
  }

  const tooltipText = isLiveHere
    ? 'End Live Voice'
    : isLiveElsewhere
      ? 'Move Live Voice to this room'
      : 'Start Live Voice';

  return (
    <TooltipProvider
      position="Bottom"
      offset={4}
      tooltip={
        <Tooltip>
          <Text>{tooltipText}</Text>
        </Tooltip>
      }
    >
      {(triggerRef) => (
        <button
          ref={triggerRef}
          type="button"
          className={css.HeaderEntryButton}
          data-live={isLiveHere ? 'here' : isLiveElsewhere ? 'elsewhere' : 'idle'}
          data-testid="room-header-live-voice-button"
          aria-label={tooltipText}
          aria-pressed={isLiveHere}
          disabled={busy}
          onClick={() => void handleClick()}
        >
          <LiveVoiceWaveformGlyph size={14} />
          {isLiveHere ? <span>Live</span> : null}
        </button>
      )}
    </TooltipProvider>
  );
}

/**
 * Floating active-only Live Voice HUD (OpenAI Realtime & Gemini Live).
 *
 * Returns `null` when idle so unengaged rooms have zero persistent chrome.
 * Surfaces automatically while connecting, live, reading a Voice Summary,
 * active elsewhere (when minimized), or displaying a room-scoped voice error.
 */
export function LiveVoiceBar({ roomId, threadRootEventId }: LiveVoiceBarProps) {
  const { status, level, playbackActive } = useLiveVoiceSnapshot();
  const isGeneralModalOpen = useGeneralLiveVoiceOpen();
  const [caption, setCaption] = useState('');
  const [busy, setBusy] = useState(false);
  const pttHeldRef = useRef(false);
  const captionTurnCompleteRef = useRef(false);

  // Let GeneralLiveVoiceModal know a Room LiveVoiceBar is mounted so it hides
  // its bottom-right FloatingPill and never overlaps the room composer.
  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    return registerMountedRoomVoiceBar();
  }, []);

  useEffect(() => {
    setLiveVoiceActiveThreadRoot(roomId, threadRootEventId);
    return () => {
      setLiveVoiceActiveThreadRoot(roomId, undefined);
    };
  }, [roomId, threadRootEventId]);

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let disposed = false;
    let unlisten: (() => void) | undefined;

    void listenLiveVoiceTranscript((evt) => {
      if (disposed || evt.roomId !== roomId) return;
      if (evt.done) {
        captionTurnCompleteRef.current = true;
        setCaption((prev) => {
          const trimmed = prev.trim();
          if (trimmed) return trimmed;
          return evt.finalText ? trimCaptionAtWordBoundary(evt.finalText.trim(), 240) : '';
        });
      } else if (evt.delta) {
        setCaption((prev) => {
          const base = captionTurnCompleteRef.current ? '' : prev;
          captionTurnCompleteRef.current = false;
          return trimCaptionAtWordBoundary(`${base}${evt.delta}`, 240);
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
  }, [roomId]);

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

  const isStandaloneGeneral =
    (status?.state === 'live' || status?.state === 'connecting') &&
    status.activeMode === 'general' &&
    !status.activeRoomId;
  const isLiveHere =
    status?.state === 'live' && status.activeRoomId === roomId && status.activeMode !== 'general';
  const isLiveElsewhere =
    (status?.state === 'live' || status?.state === 'connecting') &&
    (isStandaloneGeneral || (Boolean(status.activeRoomId) && status.activeRoomId !== roomId));
  const isConnectingHere =
    status?.state === 'connecting' &&
    status.activeMode !== 'general' &&
    status.activeRoomId === roomId;
  // Scope errors so Direct Live Voice errors never bleed into room HUDs.
  const isRoomError =
    status?.state === 'error' &&
    Boolean(status.lastError) &&
    status.lastErrorMode !== 'general' &&
    (!status.lastErrorRoomId || status.lastErrorRoomId === roomId);
  const pttEnabled = Boolean(status?.pttMode);
  const pttModeLocked = Boolean(status?.pttModeLocked);
  const muted = Boolean(status?.muted);
  const isSummarySession = status?.activeMode === 'qa';

  // Release Push-to-talk safely on window blur, global pointerup, or Spacebar shortcut.
  useEffect(() => {
    if (!isLiveHere || !pttEnabled || isSummarySession) {
      releasePtt();
      return undefined;
    }
    const onBlur = () => releasePtt();
    const onPointerUp = () => releasePtt();
    const onKeyDown = (evt: KeyboardEvent) => {
      if (evt.code !== 'Space' || evt.repeat || evt.metaKey || evt.ctrlKey || evt.altKey) return;
      if (portalOpen() || isSpaceShortcutBlockedByFocus()) return;
      evt.preventDefault();
      pressPtt();
    };
    const onKeyUp = (evt: KeyboardEvent) => {
      if (evt.code !== 'Space') return;
      releasePtt();
    };
    window.addEventListener('blur', onBlur);
    window.addEventListener('pointerup', onPointerUp);
    window.addEventListener('keydown', onKeyDown);
    window.addEventListener('keyup', onKeyUp);
    return () => {
      window.removeEventListener('blur', onBlur);
      window.removeEventListener('pointerup', onPointerUp);
      window.removeEventListener('keydown', onKeyDown);
      window.removeEventListener('keyup', onKeyUp);
      releasePtt();
    };
  }, [isLiveHere, pttEnabled, isSummarySession, pressPtt, releasePtt]);

  const handleStartHere = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    setCaption('');
    captionTurnCompleteRef.current = false;
    try {
      const next = await startLiveVoice({ roomId, mode: 'delegation' });
      if (next) updateLiveVoiceStatusSnapshot(next);
    } catch (err) {
      showToast(composerErrorMessage(err, 'Could not start Live Voice. Try again.'), {
        tone: 'critical',
      });
    } finally {
      setBusy(false);
    }
  }, [busy, roomId]);

  const handleStop = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    releasePtt();
    try {
      const next = await stopLiveVoice();
      if (next) updateLiveVoiceStatusSnapshot(next);
      setCaption('');
    } catch {
      showToast('Failed to stop Live Voice session.', { tone: 'critical' });
    } finally {
      setBusy(false);
    }
  }, [busy, releasePtt]);

  const handleUpdateModeOrAutoSpeak = useCallback(
    async (updates: { pttMode?: boolean; autoSpeakAgentReplies?: boolean }) => {
      if (!status) return;
      if (updates.pttMode !== undefined && pttModeLocked) return;
      const nextPtt = updates.pttMode ?? status.pttMode;
      const nextAutoSpeak = updates.autoSpeakAgentReplies ?? status.autoSpeakAgentReplies;
      try {
        const protocol = normalizeLiveVoiceProtocol(status.protocol);
        const voice = normalizeVoiceId(status.voice);
        const next = await configureLiveVoice({
          protocol,
          endpointUrl: status.endpointUrl,
          model: status.model,
          voice,
          pttMode: nextPtt,
          autoSpeakAgentReplies: nextAutoSpeak,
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
          autoSpeakAgentReplies: nextAutoSpeak,
          roomReplyDetail: status.roomReplyDetail,
          roomInstructions: status.roomInstructions,
        }).catch(() => {});
      } catch {
        showToast('Could not update Live Voice option.', { tone: 'critical' });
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

  // Do not show a redundant Direct Live Voice banner behind the open Direct modal.
  if (isGeneralModalOpen && isStandaloneGeneral) {
    return null;
  }

  // Active-only HUD: zero persistent chrome when idle.
  if (
    !isSynaraDesktop() ||
    (!isLiveHere && !isLiveElsewhere && !isConnectingHere && !isRoomError)
  ) {
    return null;
  }

  const effectivePlayback = playbackActive || Boolean(status?.playbackActive);

  const tone = isRoomError
    ? 'error'
    : isLiveElsewhere
      ? 'elsewhere'
      : isSummarySession
        ? 'summary'
        : effectivePlayback
          ? 'speaking'
          : !pttEnabled && muted
            ? 'muted'
            : 'listening';

  const activeRoomName = status?.activeRoomId
    ? getNativeRoom(status.activeRoomId)?.name?.trim()
    : undefined;
  const currentRoomName = getNativeRoom(roomId)?.name?.trim();

  const statusLabel = isRoomError
    ? 'Live Voice error'
    : isStandaloneGeneral
      ? 'Live Voice · Direct active'
      : isLiveElsewhere
        ? activeRoomName
          ? `Live Voice active in ${activeRoomName}`
          : 'Live Voice active in another room'
        : isConnectingHere
          ? 'Connecting…'
          : isSummarySession
            ? effectivePlayback
              ? 'Reading Voice Summary'
              : 'Summarizing…'
            : effectivePlayback
              ? currentRoomName
                ? `Speaking · ${currentRoomName}`
                : 'Speaking'
              : pttEnabled
                ? status?.pttActive
                  ? currentRoomName
                    ? `Delegating · ${currentRoomName}`
                    : 'Listening'
                  : currentRoomName
                    ? `Ready · ${currentRoomName}`
                    : 'Ready'
                : muted
                  ? 'Microphone muted'
                  : currentRoomName
                    ? `Delegating · ${currentRoomName}`
                    : 'Listening';

  const replyDetailLabel =
    status?.roomReplyDetail === 'brief'
      ? 'Brief'
      : status?.roomReplyDetail === 'detailed'
        ? 'Detailed'
        : 'Balanced';

  const animateOrb = isConnectingHere || effectivePlayback || isSummarySession;
  const isTwoRowRoomControls = isLiveHere && !isSummarySession;

  const endOrDismissButton = (
    <button
      type="button"
      className={css.ActionPill}
      data-variant="danger"
      disabled={busy}
      onClick={() => void handleStop()}
    >
      {isRoomError ? 'Dismiss' : 'End'}
    </button>
  );

  const statusBlock = (
    <Box alignItems="Center" gap="300" style={{ minWidth: 160, flex: '1 1 200px' }}>
      <ReactiveWaveformOrb level={muted ? 0 : level} animated={animateOrb} />
      <div className={css.StatusStack}>
        <div className={css.StatusHeaderRow}>
          {isRoomError && <Icon size="100" src={Icons.Warning} />}
          <span className={css.StatusLabel}>{statusLabel}</span>
          {isLiveHere && !isSummarySession && status?.autoSpeakAgentReplies && (
            <span className={css.RolePill} data-kind="subtle">
              {replyDetailLabel}
            </span>
          )}
        </div>
        {caption ? (
          <div className={css.CaptionText}>{caption}</div>
        ) : isRoomError && status?.lastError ? (
          <div className={css.CaptionText} role="alert">
            {composerErrorMessage(status.lastError, 'Live Voice encountered a connection error.')}
          </div>
        ) : null}
      </div>
    </Box>
  );

  return (
    <div className={css.HudContainer} data-testid="live-voice-bar">
      <div
        className={css.HudSurface}
        data-layout={isTwoRowRoomControls ? 'stacked' : 'inline'}
        data-tone={tone}
        role="region"
        aria-label="Live Voice"
      >
        {isTwoRowRoomControls ? (
          <div className={css.HudTopRow}>
            {statusBlock}
            {endOrDismissButton}
          </div>
        ) : (
          statusBlock
        )}

        <div className={css.ControlsRow}>
          {isTwoRowRoomControls && (
            <>
              <Box alignItems="Center" gap="200" wrap="Wrap">
                <SynaraSegmentedControl
                  label="Microphone mode"
                  value={pttEnabled ? 'ptt' : 'handsfree'}
                  disabled={pttModeLocked}
                  onChange={(next) => void handleUpdateModeOrAutoSpeak({ pttMode: next === 'ptt' })}
                  options={[
                    { value: 'ptt', label: 'Push-to-talk' },
                    { value: 'handsfree', label: 'Hands-free' },
                  ]}
                />
                {pttModeLocked && (
                  <Text size="T200" priority="300">
                    Reconnect to switch mode
                  </Text>
                )}
              </Box>

              {pttEnabled ? (
                <button
                  type="button"
                  className={css.ActionPill}
                  data-variant="talk"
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
                  <Icon size="50" src={Icons.Mic} />
                  <span>{status?.pttActive ? 'Speaking' : 'Hold to speak'}</span>
                  <span className={css.KeyHint}>Space</span>
                </button>
              ) : (
                <button
                  type="button"
                  className={css.ActionPill}
                  data-variant="muted"
                  data-active={muted}
                  aria-pressed={muted}
                  onClick={() => void handleToggleMute()}
                >
                  <Icon size="50" src={Icons.Mic} />
                  <span>{muted ? 'Muted' : 'Mute'}</span>
                </button>
              )}

              <TooltipProvider
                position="Bottom"
                offset={4}
                tooltip={
                  <Tooltip>
                    <Text>Speak new agent replies in this room while Live Voice is active</Text>
                  </Tooltip>
                }
              >
                {(triggerRef) => (
                  <button
                    ref={triggerRef}
                    type="button"
                    className={css.ActionPill}
                    data-active={Boolean(status?.autoSpeakAgentReplies)}
                    aria-pressed={Boolean(status?.autoSpeakAgentReplies)}
                    onClick={() =>
                      void handleUpdateModeOrAutoSpeak({
                        autoSpeakAgentReplies: !status?.autoSpeakAgentReplies,
                      })
                    }
                  >
                    <Icon
                      size="50"
                      src={status?.autoSpeakAgentReplies ? Icons.VolumeHigh : Icons.VolumeMute}
                    />
                    <span>Read replies</span>
                  </button>
                )}
              </TooltipProvider>
            </>
          )}

          {isStandaloneGeneral && (
            <button type="button" className={css.ActionPill} onClick={() => openGeneralLiveVoice()}>
              Open
            </button>
          )}

          {isLiveElsewhere && (
            <button
              type="button"
              className={css.ActionPill}
              data-variant="talk"
              disabled={busy}
              onClick={() => void handleStartHere()}
            >
              Move here
            </button>
          )}

          {isRoomError && (
            <button
              type="button"
              className={css.ActionPill}
              data-variant="talk"
              disabled={busy}
              onClick={() => void handleStartHere()}
            >
              Retry
            </button>
          )}

          {!isTwoRowRoomControls && endOrDismissButton}
        </div>
      </div>
    </div>
  );
}
