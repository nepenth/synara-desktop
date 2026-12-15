import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Badge, Box, Button, Icon, Icons, Text, config } from 'folds';
import { isSynaraDesktop } from '../../utils/desktop';
import { showToast } from '../../components/toast';
import {
  listenLiveVoiceTranscript,
  setLiveVoicePtt,
  startLiveVoice,
  stopLiveVoice,
} from './liveVoiceBridge';
import {
  setLiveVoiceActiveThreadRoot,
  updateLiveVoiceStatusSnapshot,
  useLiveVoiceSnapshot,
} from './LiveVoiceController';

type LiveVoiceBarProps = {
  roomId: string;
  threadRootEventId?: string;
};

function isEditableElementFocused(): boolean {
  const el = document.activeElement as HTMLElement | null;
  if (!el) return false;
  const tag = el.tagName;
  if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return true;
  return Boolean(el.isContentEditable);
}

/**
 * Compact docked bar for native full-duplex Live Voice sessions (AmphionLive).
 *
 * Shown only on desktop once a Live Voice endpoint is configured in
 * Settings -> Advanced (or while an active call is running).
 *
 * - Reads `playbackActive` from both state & level updates so the UI never wedges.
 * - Uses pointer capture + window blur/pointerup safety release + Spacebar PTT
 *   so Push-to-Talk can never stick active.
 * - Displays an active-in-another-room banner with Move Here / End Voice controls.
 */
export function LiveVoiceBar({ roomId, threadRootEventId }: LiveVoiceBarProps) {
  const { status, level, playbackActive } = useLiveVoiceSnapshot();
  const [caption, setCaption] = useState('');
  const [busy, setBusy] = useState(false);
  const pttHeldRef = useRef(false);
  const captionTurnCompleteRef = useRef(false);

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
          return evt.finalText?.trim().slice(-240) ?? '';
        });
      } else if (evt.delta) {
        setCaption((prev) => {
          const base = captionTurnCompleteRef.current ? '' : prev;
          captionTurnCompleteRef.current = false;
          return `${base}${evt.delta}`.slice(-240);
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

  const hasActiveSession = Boolean(status?.activeRoomId);
  const isLiveHere = status?.state === 'live' && status.activeRoomId === roomId;
  const isLiveElsewhere =
    status?.state === 'live' && Boolean(status.activeRoomId) && status.activeRoomId !== roomId;
  const isConnecting = status?.state === 'connecting';
  const pttEnabled = Boolean(status?.pttMode);

  // Release PTT safely on window blur, global pointerup, or Spacebar PTT shortcut.
  useEffect(() => {
    if (!isLiveHere || !pttEnabled) {
      releasePtt();
      return undefined;
    }
    const onBlur = () => releasePtt();
    const onPointerUp = () => releasePtt();
    const onKeyDown = (evt: KeyboardEvent) => {
      if (evt.code !== 'Space' || evt.repeat || evt.metaKey || evt.ctrlKey || evt.altKey) return;
      if (isEditableElementFocused()) return;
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
  }, [isLiveHere, pttEnabled, pressPtt, releasePtt]);

  const handleStart = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    setCaption('');
    captionTurnCompleteRef.current = false;
    try {
      const next = await startLiveVoice({ roomId, mode: 'delegation' });
      if (next) updateLiveVoiceStatusSnapshot(next);
    } catch (err) {
      const message = err instanceof Error ? err.message : 'Could not start live voice.';
      showToast(message);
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
      showToast('Failed to stop live voice session.');
    } finally {
      setBusy(false);
    }
  }, [busy, releasePtt]);

  if (!isSynaraDesktop() || (!status?.configured && !isLiveHere && !isLiveElsewhere)) {
    return null;
  }

  const effectivePlayback = playbackActive || Boolean(status?.playbackActive);
  const statusLabel = isLiveHere
    ? effectivePlayback
      ? 'Speaking (mic muted)'
      : status?.activeMode === 'qa'
        ? 'Voice summary'
        : pttEnabled && !status?.pttActive
          ? 'Live (hold to talk)'
          : 'Listening'
    : isLiveElsewhere
      ? 'Live in another room'
      : isConnecting
        ? 'Connecting...'
        : status?.state === 'error'
          ? 'Voice error'
          : 'Live voice ready';

  return (
    <Box
      alignItems="Center"
      justifyContent="SpaceBetween"
      gap="200"
      style={{
        padding: `${config.space.S100} ${config.space.S400}`,
        borderBottom: '1px solid var(--bg-surface-border)',
      }}
      data-testid="live-voice-bar"
    >
      <Box alignItems="Center" gap="200" style={{ minWidth: 0, flexGrow: 1 }}>
        <Badge
          variant={
            isLiveHere || isLiveElsewhere
              ? 'Success'
              : status?.state === 'error'
                ? 'Critical'
                : 'Secondary'
          }
          fill="Soft"
          radii="Pill"
        >
          <Text as="span" size="L400">
            {statusLabel}
          </Text>
        </Badge>
        {isLiveHere && (
          <div
            aria-label="Microphone level"
            style={{
              width: 48,
              height: 6,
              borderRadius: 999,
              background: 'var(--bg-surface-hover)',
              overflow: 'hidden',
              flexShrink: 0,
            }}
          >
            <div
              style={{
                width: `${Math.round(level * 100)}%`,
                height: '100%',
                background: 'var(--bg-primary)',
                transition: 'width 60ms linear',
              }}
            />
          </div>
        )}
        {caption ? (
          <Text size="T200" priority="300" truncate>
            {caption}
          </Text>
        ) : status?.lastError ? (
          <Text size="T200" priority="300" truncate>
            {status.lastError}
          </Text>
        ) : null}
      </Box>

      <Box alignItems="Center" gap="200" shrink="No">
        {isLiveHere && pttEnabled && status?.activeMode !== 'qa' && (
          <Button
            size="300"
            radii="300"
            variant={status?.pttActive && !effectivePlayback ? 'Primary' : 'Secondary'}
            fill={status?.pttActive && !effectivePlayback ? 'Solid' : 'Soft'}
            onPointerDown={(evt) => {
              try {
                evt.currentTarget.setPointerCapture(evt.pointerId);
              } catch {
                // Ignore if synthetic event has no active pointer.
              }
              pressPtt();
            }}
            onPointerUp={releasePtt}
            onPointerCancel={releasePtt}
            onLostPointerCapture={releasePtt}
          >
            <Text size="B300">
              {effectivePlayback
                ? 'Speaking...'
                : status?.pttActive
                  ? 'Release to mute'
                  : 'Hold to talk (Space)'}
            </Text>
          </Button>
        )}
        {isLiveElsewhere && (
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            disabled={busy || isConnecting}
            onClick={handleStart}
          >
            <Text size="B300">Move here</Text>
          </Button>
        )}
        {isLiveHere || isLiveElsewhere || hasActiveSession ? (
          <Button
            size="300"
            radii="300"
            variant="Critical"
            fill="Soft"
            disabled={busy}
            onClick={handleStop}
          >
            <Text size="B300">End voice</Text>
          </Button>
        ) : (
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            disabled={busy || isConnecting}
            before={<Icon size="100" src={Icons.Mic} />}
            onClick={handleStart}
          >
            <Text size="B300">{isConnecting ? 'Connecting...' : 'Start live voice'}</Text>
          </Button>
        )}
      </Box>
    </Box>
  );
}
