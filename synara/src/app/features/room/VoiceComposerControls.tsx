import React from 'react';
import { Box, Icon, IconButton, Icons, Line, Spinner, Switch, Text } from 'folds';
import * as depthCss from '../../styles/Depth.css';
import * as composerCss from './RoomComposer.css';
import { formatVoiceDurationMs } from './voiceRecorder';
import type { HermesVoiceMode } from './voiceRoomState';
import * as css from './VoiceComposerControls.css';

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

export type VoiceControlsPopoverContentProps = {
  handsFreeEnabled: boolean;
  onToggleHandsFree: (enabled: boolean) => void;
  sendingMode?: HermesVoiceMode;
  onSendVoiceMode: (mode: HermesVoiceMode) => void;
  roomAgents: ReadonlyArray<{ userId: string; label: string }>;
  selectedAgentId?: string;
  onSelectAgentId: (userId: string) => void;
  isDirect: boolean;
};

const VOICE_MODE_OPTIONS: ReadonlyArray<{
  mode: HermesVoiceMode;
  label: string;
  ariaLabel: string;
}> = [
  { mode: 'off', label: 'Off', ariaLabel: 'Set room voice replies to Off' },
  { mode: 'voice_only', label: 'Voice only', ariaLabel: 'Set room voice replies to Voice only' },
  { mode: 'all', label: 'All', ariaLabel: 'Set room voice replies to All' },
  { mode: 'status', label: 'Status', ariaLabel: 'Check room voice reply status' },
];

export function VoiceControlsPopoverContent({
  handsFreeEnabled,
  onToggleHandsFree,
  sendingMode,
  onSendVoiceMode,
  roomAgents,
  selectedAgentId,
  onSelectAgentId,
  isDirect,
}: VoiceControlsPopoverContentProps) {
  return (
    <div
      className={`${depthCss.floatingSurface} ${css.VoiceControlsCard}`}
      role="group"
      aria-label="Voice controls"
      data-testid="voice-controls-popover"
    >
      <Box alignItems="Center" justifyContent="SpaceBetween" gap="300">
        <Box direction="Column" gap="100" style={{ minWidth: 0 }}>
          <Text size="B300">Hands-free playback</Text>
          <Text size="T200" priority="300">
            Auto-play incoming voice replies in this room.
          </Text>
        </Box>
        <Switch
          variant="Primary"
          value={handsFreeEnabled}
          onChange={onToggleHandsFree}
          aria-label="Hands-free voice playback"
        />
      </Box>

      <Line variant="SurfaceVariant" size="300" />

      <Box direction="Column" gap="200">
        <Box direction="Column" gap="100">
          <Text size="B300">Room voice replies</Text>
          <Text size="T200" priority="300">
            Send a /voice mode command to bots in this room.
          </Text>
        </Box>
        <div className={css.VoiceModeRow}>
          {VOICE_MODE_OPTIONS.map(({ mode, label, ariaLabel }) => (
            <button
              key={mode}
              type="button"
              className={css.VoiceModeButton}
              disabled={Boolean(sendingMode)}
              onClick={() => onSendVoiceMode(mode)}
              aria-label={ariaLabel}
            >
              <Text size="T200">{sendingMode === mode ? '…' : label}</Text>
            </button>
          ))}
        </div>
      </Box>

      {!isDirect && roomAgents.length > 1 ? (
        <>
          <Line variant="SurfaceVariant" size="300" />
          <Box direction="Column" gap="200">
            <Text size="B300">Voice mention target</Text>
            <Box direction="Column" gap="100">
              {roomAgents.map((agent) => {
                const active = (selectedAgentId ?? roomAgents[0]?.userId) === agent.userId;
                return (
                  <button
                    key={agent.userId}
                    type="button"
                    className={css.VoiceModeButton}
                    aria-pressed={active}
                    onClick={() => onSelectAgentId(agent.userId)}
                    style={{ justifyContent: 'space-between' }}
                  >
                    <Text size="T200" truncate>
                      {agent.label}
                    </Text>
                    {active ? <Icon src={Icons.Check} size="50" /> : null}
                  </button>
                );
              })}
            </Box>
          </Box>
        </>
      ) : null}
    </div>
  );
}
