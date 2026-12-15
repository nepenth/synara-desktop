import React, { useEffect, useId, useState } from 'react';
import { Badge, Box, Button, Input, Switch, Text } from 'folds';
import { SequenceCard } from '../../../components/sequence-card';
import { SettingTile } from '../../../components/setting-tile';
import { SettingsPage, SettingsSection } from '../../../components/settings-layout';
import { showToast } from '../../../components/toast';
import { isSynaraDesktop } from '../../../utils/desktop';
import { SequenceCardStyle, SettingsQuietControl } from '../styles.css';
import {
  AMPHION_VOICE_PRESETS,
  configureLiveVoice,
  DEFAULT_LIVE_VOICE_PRESET,
  getLiveVoiceStatus,
  isValidLiveVoiceEndpointUrl,
  loadSyncedLiveVoiceSettings,
  normalizeVoicePreset,
  saveSyncedLiveVoiceSettings,
  syncLiveVoiceToken,
  type AmphionVoicePreset,
  type LiveVoiceTokenSyncState,
} from '../../room/liveVoiceBridge';
import { updateLiveVoiceStatusSnapshot } from '../../room/LiveVoiceController';
import * as css from './Voice.css';

const VOICE_PRESET_LABELS: Record<AmphionVoicePreset, string> = {
  serena: 'Serena',
  vivian: 'Vivian',
  sohee: 'Sohee',
  ono_anna: 'Ono Anna',
  ryan: 'Ryan',
};

function tokenSyncBadgeCopy(state: LiveVoiceTokenSyncState, hasToken: boolean): string {
  if (!hasToken) return 'Not set';
  if (state === 'synced') return 'Synced via E2EE Recovery';
  return 'Saved on this device';
}

function LiveVoiceConnectionSection() {
  const endpointId = useId();
  const tokenId = useId();

  const [endpointUrl, setEndpointUrl] = useState('');
  const [bearerToken, setBearerToken] = useState('');
  const [hasToken, setHasToken] = useState(false);
  const [tokenSyncState, setTokenSyncState] = useState<LiveVoiceTokenSyncState>('none');
  const [voice, setVoice] = useState<AmphionVoicePreset>(DEFAULT_LIVE_VOICE_PRESET);
  const [pttMode, setPttMode] = useState(true);
  const [autoSpeakAgentReplies, setAutoSpeakAgentReplies] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let cancelled = false;
    void Promise.all([
      loadSyncedLiveVoiceSettings().catch(() => null),
      syncLiveVoiceToken().catch(() => getLiveVoiceStatus().catch(() => null)),
    ]).then(([synced, status]) => {
      if (cancelled) return;
      if (synced) {
        setEndpointUrl(synced.endpointUrl);
        setVoice(synced.voice);
        setPttMode(synced.pttMode);
        setAutoSpeakAgentReplies(synced.autoSpeakAgentReplies);
      } else if (status) {
        setEndpointUrl(status.endpointUrl);
        setVoice(normalizeVoicePreset(status.voice));
        setPttMode(status.pttMode);
        setAutoSpeakAgentReplies(status.autoSpeakAgentReplies);
      }
      if (status) {
        setHasToken(status.hasToken);
        setTokenSyncState(status.tokenSyncState);
        updateLiveVoiceStatusSnapshot(status);
      }
    });
    return () => {
      cancelled = true;
    };
  }, []);

  if (!isSynaraDesktop()) return null;

  const trimmedUrl = endpointUrl.trim();
  const urlValid = isValidLiveVoiceEndpointUrl(trimmedUrl);

  const handleSave = async (clearToken = false) => {
    setError(null);
    if (!urlValid) {
      setError(
        'Endpoint must use wss:// (or ws:// on localhost / 127.0.0.1 / [::1]) with no credentials or query tokens.'
      );
      return;
    }
    setSaving(true);
    try {
      const next = await configureLiveVoice({
        endpointUrl: trimmedUrl,
        bearerToken: clearToken ? undefined : bearerToken.trim() || undefined,
        clearToken,
        voice,
        pttMode,
        autoSpeakAgentReplies,
      });
      await saveSyncedLiveVoiceSettings({
        endpointUrl: trimmedUrl,
        voice,
        pttMode,
        autoSpeakAgentReplies,
      });
      if (next) {
        setHasToken(next.hasToken);
        setTokenSyncState(next.tokenSyncState);
        updateLiveVoiceStatusSnapshot(next);
      }
      setBearerToken('');
      showToast(clearToken ? 'Live voice token cleared' : 'Voice settings saved');
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : String(err);
      setError(msg || 'Failed to save Live voice settings');
    } finally {
      setSaving(false);
    }
  };

  return (
    <SettingsSection
      title="Live voice"
      description="Connect an AmphionLive full-duplex voice endpoint for live conversation, room delegation, and one-click Voice Summary."
    >
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Voice endpoint"
          description="Your endpoint URL and preferences sync across your Synara devices via Matrix account data. Your access token is encrypted with Matrix Secret Storage (Recovery) and falls back to the local OS keyring if Recovery is locked."
          after={
            <Badge variant="Secondary" fill="Soft" radii="Pill" outlined>
              <Text as="span" size="L400">
                Beta
              </Text>
            </Badge>
          }
        />

        <Box direction="Column" gap="300">
          <Box direction="Column" gap="100">
            <Text as="label" size="L400" priority="300" htmlFor={endpointId}>
              WebSocket endpoint
            </Text>
            <Input
              id={endpointId}
              variant="Background"
              size="400"
              placeholder="wss://voice.example.com/ws/amphionlive"
              value={endpointUrl}
              onChange={(evt) => {
                setEndpointUrl(evt.currentTarget.value);
                setError(null);
              }}
            />
            <Text size="T200" priority="300">
              Requires trusted wss:// (cleartext ws:// is restricted to localhost). Leave blank to
              hide Live Voice controls across rooms.
            </Text>
          </Box>

          <Box direction="Column" gap="100">
            <Box justifyContent="SpaceBetween" alignItems="Center" gap="200">
              <Text as="label" size="L400" priority="300" htmlFor={tokenId}>
                Access token
              </Text>
              <span
                className={css.SyncStatusPill}
                data-sync={hasToken ? tokenSyncState : 'none'}
                data-testid="live-voice-token-sync-badge"
              >
                <span className={css.SyncDot} aria-hidden="true" />
                {tokenSyncBadgeCopy(tokenSyncState, hasToken)}
              </span>
            </Box>
            <Input
              id={tokenId}
              type="password"
              variant="Background"
              size="400"
              placeholder={
                hasToken ? 'Enter a new token to replace stored token' : 'Paste bearer token'
              }
              value={bearerToken}
              onChange={(evt) => setBearerToken(evt.currentTarget.value)}
            />
            {hasToken && tokenSyncState === 'local_only' && (
              <Text size="T200" priority="300">
                Saved in your OS keyring on this device. Verify this session or unlock Recovery to
                encrypt and sync it across your other devices.
              </Text>
            )}
          </Box>
        </Box>
      </SequenceCard>

      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Voice preset"
          description="Select the packaged reference voice used for live conversation and spoken summaries."
        />
        <div className={css.PresetRow} role="group" aria-label="Voice preset">
          {AMPHION_VOICE_PRESETS.map((preset) => (
            <button
              key={preset}
              type="button"
              className={css.PresetChip}
              aria-pressed={voice === preset}
              onClick={() => setVoice(preset)}
            >
              <span className={css.PresetDot} aria-hidden="true" />
              {VOICE_PRESET_LABELS[preset]}
            </button>
          ))}
        </div>
      </SequenceCard>

      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Microphone mode"
          description="Choose between Hold to talk (hold the Talk button or Spacebar) and Open mic (mic stays open and auto-mutes while the assistant speaks)."
          after={
            <div className={css.SegmentedControl} role="group" aria-label="Microphone mode">
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={pttMode}
                onClick={() => setPttMode(true)}
              >
                Hold to talk
              </button>
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={!pttMode}
                onClick={() => setPttMode(false)}
              >
                Open mic
              </button>
            </div>
          }
        />

        <SettingTile
          title="Read agent replies aloud"
          description="While a Live Voice call is active in a room, automatically speak newly arriving replies and approval prompts from your configured agent accounts."
          after={
            <Switch
              variant="Primary"
              aria-label="Read agent replies aloud"
              value={autoSpeakAgentReplies}
              onChange={setAutoSpeakAgentReplies}
            />
          }
        />

        {error && (
          <Text size="T200" role="alert" style={{ color: 'var(--tc-critical-high)' }}>
            {error}
          </Text>
        )}

        <Box gap="200" alignItems="Center">
          <Button
            className={SettingsQuietControl}
            size="300"
            variant="Primary"
            fill="Solid"
            disabled={saving || !urlValid}
            onClick={() => void handleSave(false)}
          >
            <Text size="B300">{saving ? 'Saving…' : 'Save voice settings'}</Text>
          </Button>
          {hasToken && (
            <Button
              className={SettingsQuietControl}
              size="300"
              variant="Critical"
              fill="Soft"
              disabled={saving}
              onClick={() => void handleSave(true)}
            >
              <Text size="B300">Clear token</Text>
            </Button>
          )}
        </Box>
      </SequenceCard>
    </SettingsSection>
  );
}

type VoiceProps = {
  requestClose: () => void;
};

export function Voice({ requestClose }: VoiceProps) {
  return (
    <SettingsPage title="Voice" requestClose={requestClose}>
      <LiveVoiceConnectionSection />
    </SettingsPage>
  );
}
