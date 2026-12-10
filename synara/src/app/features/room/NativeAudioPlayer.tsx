import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useAtom, useAtomValue } from 'jotai';
import { Icon, IconButton, Icons, Text } from 'folds';
import type { NativeTimelineMediaHandle } from './nativeTimelineView';
import {
  startNativeTimelineFileSave,
  useNativeTimelineFileSave,
  useNativeTimelineFileSaveProgressVisible,
} from './nativeTimelineFileSaveState';
import {
  NativeTimelineFileSaveProgress,
  NativeTimelineFileSaveResult,
} from './NativeTimelineFileSaveStatus';
import { getSafeMyUserId } from '../../state/nativeIdentity';
import {
  defaultAudioDownloadFilename,
  formatVoiceDurationMs,
  normalizeWaveformForDisplay,
} from './voiceRecorder';
import {
  activeAudioPlayerHandleAtom,
  handsFreeVoiceByRoomAtom,
  sessionAutoPlayedVoiceEventIds,
  shouldAutoPlayVoiceMessage,
  voiceAutoPlayQueueByRoomAtom,
} from './voiceRoomState';
import * as css from './NativeAudioPlayer.css';

const PLAYBACK_SPEEDS = [1, 1.25, 1.5] as const;
const WAVEFORM_BARS = 40;
const FALLBACK_VOICE_WAVEFORM = [
  0.22, 0.36, 0.54, 0.42, 0.68, 0.82, 0.61, 0.45, 0.74, 0.58, 0.33, 0.48, 0.79, 0.66, 0.41, 0.52,
  0.86, 0.62, 0.39, 0.47, 0.72, 0.55, 0.34, 0.63, 0.77, 0.51, 0.29, 0.44, 0.69, 0.57, 0.38, 0.64,
  0.49, 0.31, 0.56, 0.71, 0.43, 0.35, 0.27, 0.2,
];

export type NativeAudioPlayerProps = {
  src: string;
  media: NativeTimelineMediaHandle;
  preload?: 'none';
  filename?: string;
  roomId?: string;
  eventId?: string;
  senderId?: string;
  originServerTs?: number;
};

export function NativeAudioPlayer({
  src,
  media,
  preload,
  filename,
  roomId,
  eventId,
  senderId,
  originServerTs,
}: NativeAudioPlayerProps) {
  const audioRef = useRef<HTMLAudioElement>(null);
  const autoPlayTriggeredRef = useRef(false);
  const [playing, setPlaying] = useState(false);
  const [currentTimeSec, setCurrentTimeSec] = useState(0);
  const [loadedDurationSec, setLoadedDurationSec] = useState<number>();
  const [speedIndex, setSpeedIndex] = useState(0);
  const [playbackError, setPlaybackError] = useState(false);

  const [activeHandle, setActiveHandle] = useAtom(activeAudioPlayerHandleAtom);
  const handsFreeByRoom = useAtomValue(handsFreeVoiceByRoomAtom);
  const [autoPlayQueueByRoom, setAutoPlayQueueByRoom] = useAtom(voiceAutoPlayQueueByRoomAtom);

  const save = useNativeTimelineFileSave(media.handleId);
  const saveBusy = save?.kind === 'downloading' || save?.kind === 'finishing';
  const saveProgressVisible = useNativeTimelineFileSaveProgressVisible(save);

  const playbackRate = PLAYBACK_SPEEDS[speedIndex];
  const playbackRateRef = useRef(playbackRate);
  playbackRateRef.current = playbackRate;
  const isVoice = Boolean(media.isVoice);
  const totalDurationMs =
    loadedDurationSec !== undefined && Number.isFinite(loadedDurationSec) && loadedDurationSec > 0
      ? Math.round(loadedDurationSec * 1000)
      : media.durationMs;
  const currentTimeMs = Math.round(currentTimeSec * 1000);
  const progress =
    totalDurationMs && totalDurationMs > 0
      ? Math.min(1, Math.max(0, currentTimeMs / totalDurationMs))
      : 0;

  const waveformBars = useMemo(() => {
    const normalized = normalizeWaveformForDisplay(media.waveform, WAVEFORM_BARS);
    if (normalized.length > 0) return normalized;
    return isVoice ? FALLBACK_VOICE_WAVEFORM : undefined;
  }, [media.waveform, isVoice]);

  // Keep playback rate synced with the audio element.
  useEffect(() => {
    if (audioRef.current) {
      audioRef.current.playbackRate = playbackRate;
    }
  }, [playbackRate]);

  const popFromAutoPlayQueue = useCallback(() => {
    if (!roomId) return;
    setAutoPlayQueueByRoom((current) => {
      const queue = current[roomId];
      if (!queue || !queue.includes(media.handleId)) return current;
      const next = queue.filter((id) => id !== media.handleId);
      return { ...current, [roomId]: next };
    });
  }, [media.handleId, roomId, setAutoPlayQueueByRoom]);

  // Pause this player if another timeline audio player became active.
  useEffect(() => {
    if (activeHandle && activeHandle !== media.handleId && playing) {
      audioRef.current?.pause();
      popFromAutoPlayQueue();
    }
  }, [activeHandle, media.handleId, playing, popFromAutoPlayQueue]);

  // Clear queued auto-play items when hands-free is turned off for this room.
  const roomHandsFree = roomId ? handsFreeByRoom[roomId] : undefined;
  useEffect(() => {
    if (!roomId || roomHandsFree?.enabled) return;
    setAutoPlayQueueByRoom((current) => {
      if (!current[roomId]?.length) return current;
      return { ...current, [roomId]: [] };
    });
  }, [roomId, roomHandsFree?.enabled, setAutoPlayQueueByRoom]);

  // Enqueue newly arrived live non-self voice messages when hands-free is on.
  useEffect(() => {
    if (!roomId) return;
    const shouldQueue = shouldAutoPlayVoiceMessage({
      handsFree: roomHandsFree,
      isVoice: media.isVoice,
      eventId,
      senderId,
      currentUserId: getSafeMyUserId(),
      originServerTs,
      playedEventIds: sessionAutoPlayedVoiceEventIds,
    });
    if (!shouldQueue || !eventId) return;
    sessionAutoPlayedVoiceEventIds.add(eventId);
    setAutoPlayQueueByRoom((current) => {
      const existing = current[roomId] ?? [];
      if (existing.includes(media.handleId)) return current;
      return { ...current, [roomId]: [...existing, media.handleId] };
    });
  }, [
    eventId,
    media.handleId,
    media.isVoice,
    originServerTs,
    roomHandsFree,
    roomId,
    senderId,
    setAutoPlayQueueByRoom,
  ]);

  // Start playback automatically at most once when this player reaches the head
  // of the room's hands-free queue. Deliberately excludes `playing` from deps:
  // HTML5 `<audio>` fires `pause` before `ended`, so re-triggering on `playing`
  // becoming `false` would restart the finished clip in an infinite loop.
  const isAutoPlayHead = Boolean(
    roomId && roomHandsFree?.enabled && autoPlayQueueByRoom[roomId]?.[0] === media.handleId
  );
  useEffect(() => {
    if (!isAutoPlayHead) {
      autoPlayTriggeredRef.current = false;
      return;
    }
    if (autoPlayTriggeredRef.current) return;
    const audio = audioRef.current;
    if (!audio) return;
    autoPlayTriggeredRef.current = true;
    setPlaybackError(false);
    setActiveHandle(media.handleId);
    audio.playbackRate = playbackRateRef.current;
    void audio.play().catch(() => {
      popFromAutoPlayQueue();
    });
  }, [isAutoPlayHead, media.handleId, popFromAutoPlayQueue, setActiveHandle]);

  const togglePlay = useCallback(() => {
    const audio = audioRef.current;
    if (!audio) return;
    if (playing) {
      audio.pause();
      popFromAutoPlayQueue();
      return;
    }
    setPlaybackError(false);
    setActiveHandle(media.handleId);
    audio.playbackRate = playbackRate;
    void audio.play().catch(() => {
      setPlaybackError(true);
    });
  }, [media.handleId, playbackRate, playing, popFromAutoPlayQueue, setActiveHandle]);

  const seekToFraction = useCallback(
    (fraction: number) => {
      const audio = audioRef.current;
      const clamped = Math.min(1, Math.max(0, fraction));
      const durationSec =
        audio && Number.isFinite(audio.duration) && audio.duration > 0
          ? audio.duration
          : totalDurationMs
            ? totalDurationMs / 1000
            : 0;
      if (!audio || durationSec <= 0) return;
      const nextTime = clamped * durationSec;
      audio.currentTime = nextTime;
      setCurrentTimeSec(nextTime);
    },
    [totalDurationMs]
  );

  const handleScrubClick = useCallback(
    (event: React.MouseEvent<HTMLDivElement>) => {
      const rect = event.currentTarget.getBoundingClientRect();
      if (rect.width <= 0) return;
      seekToFraction((event.clientX - rect.left) / rect.width);
    },
    [seekToFraction]
  );

  const handleScrubKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      if (event.key === 'ArrowRight' || event.key === 'ArrowUp') {
        event.preventDefault();
        seekToFraction(progress + 0.05);
      } else if (event.key === 'ArrowLeft' || event.key === 'ArrowDown') {
        event.preventDefault();
        seekToFraction(progress - 0.05);
      } else if (event.key === 'Home') {
        event.preventDefault();
        seekToFraction(0);
      } else if (event.key === 'End') {
        event.preventDefault();
        seekToFraction(1);
      }
    },
    [progress, seekToFraction]
  );

  const cycleSpeed = useCallback(() => {
    setSpeedIndex((index) => (index + 1) % PLAYBACK_SPEEDS.length);
  }, []);

  const downloadFilename = defaultAudioDownloadFilename(filename, media.mimeType, isVoice);
  const handleDownload = useCallback(() => {
    void startNativeTimelineFileSave({
      handleId: media.handleId,
      filename: downloadFilename,
      mimeType: media.mimeType,
    });
  }, [downloadFilename, media.handleId, media.mimeType]);

  const displayName = !isVoice ? filename?.trim() : undefined;
  const elapsedLabel = formatVoiceDurationMs(currentTimeMs);
  const totalLabel = totalDurationMs ? formatVoiceDurationMs(totalDurationMs) : undefined;
  const timeLabel =
    playing || currentTimeMs > 0
      ? totalLabel
        ? `${elapsedLabel} / ${totalLabel}`
        : elapsedLabel
      : (totalLabel ?? '0:00');

  return (
    <div className={css.AudioPlayerWrapper}>
      <div
        className={css.AudioPlayer}
        data-native-audio-player="true"
        data-voice-message={isVoice ? 'true' : undefined}
        {...(media.durationMs ? { 'data-duration-ms': String(media.durationMs) } : {})}
      >
        {/* Matrix media metadata does not provide a captions track. */}
        {/* eslint-disable-next-line jsx-a11y/media-has-caption */}
        <audio
          ref={audioRef}
          src={src}
          preload={preload}
          onLoadedMetadata={(event) => {
            const duration = event.currentTarget.duration;
            if (Number.isFinite(duration) && duration > 0) {
              setLoadedDurationSec(duration);
            }
          }}
          onTimeUpdate={(event) => {
            setCurrentTimeSec(event.currentTarget.currentTime);
          }}
          onPlay={() => {
            setPlaying(true);
            setPlaybackError(false);
          }}
          onPause={() => {
            setPlaying(false);
            if (autoPlayTriggeredRef.current) {
              popFromAutoPlayQueue();
            }
          }}
          onEnded={() => {
            setPlaying(false);
            setCurrentTimeSec(0);
            if (activeHandle === media.handleId) {
              setActiveHandle(undefined);
            }
            popFromAutoPlayQueue();
          }}
          onError={() => {
            setPlaying(false);
            setPlaybackError(true);
            popFromAutoPlayQueue();
          }}
        />
        <div className={css.AudioRow}>
          <IconButton
            size="300"
            radii="Pill"
            variant="Primary"
            fill="Soft"
            onClick={togglePlay}
            aria-label={
              playing
                ? isVoice
                  ? 'Pause voice message'
                  : 'Pause audio'
                : isVoice
                  ? 'Play voice message'
                  : 'Play audio'
            }
          >
            <Icon src={playing ? Icons.Pause : Icons.Play} size="100" filled={playing} />
          </IconButton>

          <div className={css.AudioTrackColumn}>
            {displayName ? (
              <div className={css.AudioMetaRow}>
                <Text size="T200" className={css.AudioFilename}>
                  {displayName}
                </Text>
                <Text size="T200" className={css.AudioDuration}>
                  {timeLabel}
                </Text>
              </div>
            ) : null}

            {waveformBars ? (
              <div
                className={css.WaveformScrubber}
                role="slider"
                tabIndex={0}
                aria-label={isVoice ? 'Voice message timeline' : 'Audio timeline'}
                aria-valuemin={0}
                aria-valuemax={totalDurationMs ?? 100}
                aria-valuenow={totalDurationMs ? Math.min(currentTimeMs, totalDurationMs) : 0}
                aria-valuetext={timeLabel}
                onClick={handleScrubClick}
                onKeyDown={handleScrubKeyDown}
              >
                {waveformBars.map((amp, index) => {
                  const played = progress > 0 && index / waveformBars.length <= progress;
                  const heightPx = Math.max(4, Math.round(amp * 22));
                  return (
                    <span
                      // eslint-disable-next-line react/no-array-index-key
                      key={index}
                      className={
                        played ? `${css.WaveformBar} ${css.WaveformBarPlayed}` : css.WaveformBar
                      }
                      style={{ height: `${heightPx}px` }}
                    />
                  );
                })}
              </div>
            ) : (
              <div
                className={css.ProgressScrubber}
                role="slider"
                tabIndex={0}
                aria-label="Audio timeline"
                aria-valuemin={0}
                aria-valuemax={totalDurationMs ?? 100}
                aria-valuenow={totalDurationMs ? Math.min(currentTimeMs, totalDurationMs) : 0}
                aria-valuetext={timeLabel}
                onClick={handleScrubClick}
                onKeyDown={handleScrubKeyDown}
              >
                <div className={css.ProgressTrack}>
                  <div
                    className={css.ProgressFill}
                    style={{ width: `${Math.round(progress * 100)}%` }}
                  />
                </div>
              </div>
            )}

            {!displayName ? (
              <div className={css.AudioMetaRow}>
                <Text size="T200" className={css.AudioDuration}>
                  {playbackError ? 'Could not play audio' : timeLabel}
                </Text>
              </div>
            ) : playbackError ? (
              <Text size="T200" className={css.AudioDuration}>
                Could not play audio
              </Text>
            ) : null}
          </div>

          <button
            type="button"
            className={css.SpeedButton}
            onClick={cycleSpeed}
            aria-label={`Playback speed ${playbackRate}x`}
          >
            <Text size="T200">{playbackRate}×</Text>
          </button>

          <IconButton
            size="300"
            radii="300"
            variant="Surface"
            fill="None"
            disabled={saveBusy}
            aria-busy={saveBusy ? true : undefined}
            data-native-timeline-file-download="true"
            onClick={handleDownload}
            aria-label={`Download ${filename?.trim() || (isVoice ? 'voice message' : 'audio')}`}
          >
            <Icon src={Icons.Download} size="100" />
          </IconButton>
        </div>
      </div>
      {saveBusy && saveProgressVisible ? (
        <NativeTimelineFileSaveProgress state={save} label={downloadFilename} />
      ) : null}
      <NativeTimelineFileSaveResult
        handleId={media.handleId}
        state={save}
        onRetry={handleDownload}
      />
    </div>
  );
}
