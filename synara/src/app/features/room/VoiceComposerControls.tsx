import React from 'react';
import { Icon, Icons, Text } from 'folds';
import * as composerCss from './RoomComposer.css';
import { formatVoiceDurationMs } from './voiceRecorder';
import * as css from './VoiceComposerControls.css';
import { IconButton, Spinner } from '../../components/ui';

const LEVEL_BAR_SLOTS = 24;

export type VoiceRecorderBarProps = {
  elapsedMs: number;
  levels: readonly number[];
  sending: boolean;
  mentionTargetLabel?: string;
  onCancel: () => void;
  onSend: () => void;
};

export function VoiceRecorderBar({
  elapsedMs,
  levels,
  sending,
  mentionTargetLabel,
  onCancel,
  onSend,
}: VoiceRecorderBarProps) {
  const paddedLevels =
    levels.length >= LEVEL_BAR_SLOTS
      ? levels.slice(levels.length - LEVEL_BAR_SLOTS)
      : [...new Array<number>(LEVEL_BAR_SLOTS - levels.length).fill(0.08), ...levels];

  return (
    <div
      className={css.RecordingBar}
      role="region"
      aria-label="Voice message recording"
      data-testid="voice-recorder-bar"
    >
      <span className={css.RecordingDot} aria-hidden="true" />
      <Text size="T300" className={css.RecordingTimer}>
        {formatVoiceDurationMs(elapsedMs)}
      </Text>
      <div className={css.LevelMeter} aria-hidden="true">
        {paddedLevels.map((level, index) => {
          const clamped = Math.max(0.12, Math.min(1, level));
          return (
            <span
              // eslint-disable-next-line react/no-array-index-key
              key={index}
              className={css.LevelBar}
              style={{ height: `${Math.round(clamped * 22)}px` }}
            />
          );
        })}
      </div>
      {mentionTargetLabel ? (
        <Text size="T200" className={css.MentionHint} title={`Will mention ${mentionTargetLabel}`}>
          @{mentionTargetLabel}
        </Text>
      ) : null}
      <IconButton
        size="300"
        radii="300"
        variant="Surface"
        fill="None"
        disabled={sending}
        onClick={onCancel}
        aria-label="Discard voice message"
      >
        <Icon src={Icons.Delete} size="100" />
      </IconButton>
      <IconButton
        className={composerCss.ComposerSendReady}
        size="300"
        radii="300"
        variant="Primary"
        fill="None"
        disabled={sending}
        onClick={onSend}
        aria-label="Send voice message"
      >
        {sending ? <Spinner size="100" variant="Primary" /> : <Icon src={Icons.Send} size="100" />}
      </IconButton>
    </div>
  );
}
