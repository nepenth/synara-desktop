import React, { useCallback, useEffect, useMemo } from 'react';
import { useAtomValue } from 'jotai';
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
import { handsFreeVoiceByRoomAtom } from './voiceRoomState';
import { nativeAudioController, useNativeAudioController } from './nativeAudioController';
import * as css from './NativeAudioPlayer.css';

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

/**
 * Pure presentation row for timeline audio and MSC3245 voice messages.
 *
 * Audio playback and hands-free auto-play queueing live in the room/app-level
 * `nativeAudioController` (mirroring iOS `RoomVoiceCoordinator`), so scrolling
 * a playing row out of the virtualized timeline never interrupts playback or
 * wedges the hands-free queue.
 */
export function NativeAudioPlayer({
  src,
  media,
  filename,
  roomId,
  eventId,
  senderId,
  originServerTs,
}: NativeAudioPlayerProps) {
  const controller = useNativeAudioController();
  const handsFreeByRoom = useAtomValue(handsFreeVoiceByRoomAtom);

  const save = useNativeTimelineFileSave(media.handleId);
  const saveBusy = save?.kind === 'downloading' || save?.kind === 'finishing';
  const saveProgressVisible = useNativeTimelineFileSaveProgressVisible(save);

  const isActive = controller.activeHandleId === media.handleId;
  const playing = isActive && controller.playing;
  const currentTimeSec = isActive ? controller.currentTimeSec : 0;
  const loadedDurationSec = controller.loadedDurationByHandle[media.handleId];
  const playbackRate = controller.playbackRate;
  const playbackError = controller.errorHandleIds.has(media.handleId);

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

  const roomHandsFree = roomId ? handsFreeByRoom[roomId] : undefined;

  // Report observed voice rows and enqueue newly arrived live non-self voice
  // messages when hands-free is active in this room.
  useEffect(() => {
    if (!roomId) return;
    nativeAudioController.enqueueHandsFreeIfEligible(
      {
        handleId: media.handleId,
        src,
        roomId,
        isVoice: media.isVoice,
        eventId,
        senderId,
        currentUserId: getSafeMyUserId(),
        originServerTs,
      },
      roomHandsFree
    );
  }, [
    eventId,
    media.handleId,
    media.isVoice,
    originServerTs,
    roomHandsFree,
    roomId,
    senderId,
    src,
  ]);

  const togglePlay = useCallback(() => {
    nativeAudioController.togglePlay({
      handleId: media.handleId,
      src,
      roomId,
    });
  }, [media.handleId, roomId, src]);

  const seekToFraction = useCallback(
    (fraction: number) => {
      nativeAudioController.seek(
        {
          handleId: media.handleId,
          src,
          roomId,
        },
        fraction,
        totalDurationMs
      );
    },
    [media.handleId, roomId, src, totalDurationMs]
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
    nativeAudioController.cycleSpeed();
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
