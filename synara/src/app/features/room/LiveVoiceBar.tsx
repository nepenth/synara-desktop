import React, { useCallback, useEffect, useState } from 'react';
import { Badge, Box, Button, Icon, Icons, Text, config } from 'folds';
import { isSynaraDesktop } from '../../utils/desktop';
import { showToast } from '../../components/toast';
import { sendPlainTextWithNativeOwner } from './nativeSendText';
import {
  formatDelegationMatrixMessage,
  getLiveVoiceStatus,
  listenLiveVoiceDelegate,
  listenLiveVoiceLevel,
  listenLiveVoiceState,
  listenLiveVoiceTranscript,
  setLiveVoicePtt,
  startLiveVoice,
  stopLiveVoice,
  type DesktopLiveVoiceStatus,
} from './liveVoiceBridge';

type LiveVoiceBarProps = {
  roomId: string;
};

/**
 * Compact docked bar for native full-duplex Live Voice sessions (AmphionLive).
 *
 * Shown only on desktop once a Live Voice endpoint is configured in
 * Settings -> Advanced. Keeps Push-to-Talk + strict playback mic-mute by
 * default and dispatches `delegate` tool calls as native E2EE Matrix messages
 * in the active room.
 */
export function LiveVoiceBar({ roomId }: LiveVoiceBarProps) {
  const [status, setStatus] = useState<DesktopLiveVoiceStatus | null>(null);
  const [level, setLevel] = useState(0);
  const [caption, setCaption] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let disposed = false;

    void getLiveVoiceStatus()
      .then((initial) => {
        if (!disposed) setStatus(initial);
      })
      .catch(() => {});

    const cleanups: Array<() => void> = [];
    void Promise.all([
      listenLiveVoiceState((next) => {
        if (!disposed) setStatus(next);
      }),
      listenLiveVoiceLevel((evt) => {
        if (!disposed) setLevel(Math.min(1, Math.max(0, evt.level)));
      }),
      listenLiveVoiceTranscript((evt) => {
        if (disposed || evt.roomId !== roomId) return;
        if (evt.done) {
          setCaption((prev) => prev.trim());
        } else if (evt.delta) {
          setCaption((prev) => `${prev}${evt.delta}`.slice(-240));
        }
      }),
      listenLiveVoiceDelegate((evt) => {
        if (disposed || evt.roomId !== roomId) return;
        const body = formatDelegationMatrixMessage(evt);
        if (!body) return;
        void sendPlainTextWithNativeOwner({ roomId, body })
          .then(() => {
            showToast('Delegated voice request to room');
          })
          .catch(() => {
            showToast('Failed to send delegated voice request');
          });
      }),
    ]).then((unsubs) => {
      if (disposed) {
        unsubs.forEach((fn) => fn());
      } else {
        cleanups.push(...unsubs);
      }
    });

    return () => {
      disposed = true;
      cleanups.forEach((fn) => fn());
    };
  }, [roomId]);

  const handleStart = useCallback(async () => {
    if (busy) return;
    setBusy(true);
    setCaption('');
    try {
      const next = await startLiveVoice({ roomId });
      if (next) setStatus(next);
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
    try {
      const next = await stopLiveVoice();
      if (next) setStatus(next);
      setCaption('');
      setLevel(0);
    } catch {
      showToast('Failed to stop live voice session.');
    } finally {
      setBusy(false);
    }
  }, [busy]);

  const handlePttChange = useCallback((active: boolean) => {
    void setLiveVoicePtt(active).catch(() => {});
  }, []);

  if (!isSynaraDesktop() || !status?.configured) {
    return null;
  }

  const isLive = status.state === 'live' && status.activeRoomId === roomId;
  const isConnecting = status.state === 'connecting';
  const statusLabel = isLive
    ? status.playbackActive
      ? 'Speaking (mic muted)'
      : status.pttMode && !status.pttActive
        ? 'Live (hold to talk)'
        : 'Listening'
    : isConnecting
      ? 'Connecting...'
      : status.state === 'error'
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
          variant={isLive ? 'Success' : status.state === 'error' ? 'Critical' : 'Secondary'}
          fill="Soft"
          radii="Pill"
        >
          <Text as="span" size="L400">
            {statusLabel}
          </Text>
        </Badge>
        {isLive && (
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
        ) : status.lastError ? (
          <Text size="T200" priority="300" truncate>
            {status.lastError}
          </Text>
        ) : null}
      </Box>

      <Box alignItems="Center" gap="200" shrink="No">
        {isLive && status.pttMode && (
          <Button
            size="300"
            radii="300"
            variant={status.pttActive ? 'Primary' : 'Secondary'}
            fill={status.pttActive ? 'Solid' : 'Soft'}
            disabled={status.playbackActive}
            onPointerDown={() => handlePttChange(true)}
            onPointerUp={() => handlePttChange(false)}
            onPointerLeave={() => handlePttChange(false)}
            onPointerCancel={() => handlePttChange(false)}
          >
            <Text size="B300">{status.pttActive ? 'Release to mute' : 'Hold to talk'}</Text>
          </Button>
        )}
        {isLive ? (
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
