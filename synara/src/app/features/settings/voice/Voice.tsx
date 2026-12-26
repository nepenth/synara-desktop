import React, { useEffect, useId, useRef, useState } from 'react';
import { Badge, Box, Button, Input, Switch, Text } from 'folds';
import { SequenceCard } from '../../../components/sequence-card';
import { SettingTile } from '../../../components/setting-tile';
import { SettingsPage, SettingsSection } from '../../../components/settings-layout';
import { isSynaraDesktop } from '../../../utils/desktop';
import { SequenceCardStyle, SettingsQuietControl } from '../styles.css';
import {
  configureLiveVoice,
  DEFAULT_LIVE_VOICE_PROTOCOL,
  DEFAULT_LIVE_VOICE_REPLY_DETAIL,
  GEMINI_LIVE_DEFAULT_ENDPOINT,
  getLiveVoiceStatus,
  isValidLiveVoiceEndpointUrl,
  LIVE_VOICE_ROOM_INSTRUCTIONS_MAX_CHARS,
  loadSyncedLiveVoiceSettings,
  normalizeLiveVoiceProtocol,
  normalizeRoomInstructions,
  normalizeRoomReplyDetail,
  normalizeVoiceId,
  normalizeVoiceModel,
  probeLiveVoiceCapabilities,
  saveSyncedLiveVoiceSettings,
  syncLiveVoiceToken,
  type LiveVoiceCapabilities,
  type LiveVoiceProtocol,
  type LiveVoiceReplyDetail,
  type LiveVoiceTokenSyncState,
} from '../../room/liveVoiceBridge';
import {
  openGeneralLiveVoice,
  updateLiveVoiceStatusSnapshot,
} from '../../room/LiveVoiceController';
import { LiveVoiceWaveformGlyph } from '../../room/LiveVoiceBar';
import * as css from './Voice.css';

function tokenSyncBadgeCopy(state: LiveVoiceTokenSyncState, hasToken: boolean): string {
  if (!hasToken) return 'Not set';
  if (state === 'synced') return 'Synced via E2EE Recovery';
  return 'Saved on this device';
}

function protocolEndpointPlaceholder(protocol: LiveVoiceProtocol): string {
  return protocol === 'gemini_live'
    ? GEMINI_LIVE_DEFAULT_ENDPOINT
    : 'wss://api.openai.com/v1/realtime';
}

function protocolModelPlaceholder(protocol: LiveVoiceProtocol): string {
  return protocol === 'gemini_live'
    ? 'gemini-2.5-flash-native-audio-preview'
    : 'gpt-realtime (or leave blank for server default)';
}

function protocolVoicePlaceholder(protocol: LiveVoiceProtocol): string {
  return protocol === 'gemini_live'
    ? 'Server default (e.g. Puck, Kore, Aoede)'
    : 'Server default (e.g. alloy, marin, cedar)';
}

function LiveVoiceConnectionSection({ requestClose }: { requestClose: () => void }) {
  const endpointId = useId();
  const modelId = useId();
  const tokenId = useId();
  const voiceInputId = useId();
  const roomInstructionsId = useId();

  const [protocol, setProtocol] = useState<LiveVoiceProtocol>(DEFAULT_LIVE_VOICE_PROTOCOL);
  const [endpointUrl, setEndpointUrl] = useState('');
  const [model, setModel] = useState('');
  const [bearerToken, setBearerToken] = useState('');
  const [hasToken, setHasToken] = useState(false);
  const [tokenSyncState, setTokenSyncState] = useState<LiveVoiceTokenSyncState>('none');
  const [voice, setVoice] = useState('');
  const [showCustomVoiceInput, setShowCustomVoiceInput] = useState(false);
  const [pttMode, setPttMode] = useState(true);
  const [autoSpeakAgentReplies, setAutoSpeakAgentReplies] = useState(false);
  const [roomReplyDetail, setRoomReplyDetail] = useState<LiveVoiceReplyDetail>(
    DEFAULT_LIVE_VOICE_REPLY_DETAIL
  );
  const [roomInstructions, setRoomInstructions] = useState('');
  const [capabilities, setCapabilities] = useState<LiveVoiceCapabilities | null>(null);
  const [probeMessage, setProbeMessage] = useState<string | null>(null);
  const [probing, setProbing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [savedNotice, setSavedNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const probeGenRef = useRef(0);

  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let cancelled = false;
    void Promise.all([
      loadSyncedLiveVoiceSettings().catch(() => null),
      syncLiveVoiceToken().catch(() => getLiveVoiceStatus().catch(() => null)),
    ]).then(([synced, status]) => {
      if (cancelled) return;
      if (synced) {
        setProtocol(synced.protocol);
        setEndpointUrl(synced.endpointUrl);
        setModel(synced.model);
        setVoice(synced.voice);
        setPttMode(synced.pttMode);
        setAutoSpeakAgentReplies(synced.autoSpeakAgentReplies);
        setRoomReplyDetail(synced.roomReplyDetail);
        setRoomInstructions(synced.roomInstructions);
      } else if (status) {
        setProtocol(normalizeLiveVoiceProtocol(status.protocol));
        setEndpointUrl(status.endpointUrl);
        setModel(normalizeVoiceModel(status.model));
        setVoice(normalizeVoiceId(status.voice));
        setPttMode(status.pttMode);
        setAutoSpeakAgentReplies(status.autoSpeakAgentReplies);
        setRoomReplyDetail(normalizeRoomReplyDetail(status.roomReplyDetail));
        setRoomInstructions(normalizeRoomInstructions(status.roomInstructions));
      }
      if (status) {
        setHasToken(status.hasToken);
        setTokenSyncState(status.tokenSyncState);
        if (status.discoveredCapabilities) {
          setCapabilities(status.discoveredCapabilities);
        }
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
  const trimmedModel = model.trim();
  const modelValid = !trimmedModel || normalizeVoiceModel(trimmedModel) === trimmedModel;
  const trimmedVoice = voice.trim();
  const voiceValid = !trimmedVoice || normalizeVoiceId(trimmedVoice) === trimmedVoice;
  const discoveredVoices = capabilities?.voices ?? [];
  const voiceIsCustom =
    trimmedVoice.length > 0 && !discoveredVoices.some((opt) => opt.id === trimmedVoice);
  const displayCustomVoiceInput =
    discoveredVoices.length === 0 || showCustomVoiceInput || voiceIsCustom;

  const handleProtocolSwitch = (nextProtocol: LiveVoiceProtocol) => {
    if (nextProtocol === protocol) return;
    probeGenRef.current += 1;
    setProbing(false);
    setProtocol(nextProtocol);
    setVoice('');
    setShowCustomVoiceInput(false);
    setCapabilities(null);
    setProbeMessage(null);
    setSavedNotice(null);
    setError(null);
    if (nextProtocol === 'gemini_live' && !trimmedUrl) {
      setEndpointUrl(GEMINI_LIVE_DEFAULT_ENDPOINT);
    } else if (nextProtocol === 'openai_realtime' && trimmedUrl === GEMINI_LIVE_DEFAULT_ENDPOINT) {
      setEndpointUrl('');
    }
  };

  const runProbe = async (overrides?: {
    protocol: LiveVoiceProtocol;
    endpointUrl: string;
    model: string;
    bearerToken?: string;
  }) => {
    const targetProtocol = overrides?.protocol ?? protocol;
    const targetUrl = (overrides?.endpointUrl ?? trimmedUrl).trim();
    const targetModel = (overrides?.model ?? trimmedModel).trim();
    const targetToken = overrides?.bearerToken ?? (bearerToken.trim() || undefined);
    if (!targetUrl || !isValidLiveVoiceEndpointUrl(targetUrl)) {
      return;
    }
    const gen = ++probeGenRef.current;
    setProbing(true);
    setError(null);
    try {
      const result = await probeLiveVoiceCapabilities({
        protocol: targetProtocol,
        endpointUrl: targetUrl,
        model: targetModel,
        bearerToken: targetToken,
      });
      if (probeGenRef.current !== gen) return;
      if (result) {
        setCapabilities(result.capabilities);
        setProbeMessage(result.message);
      }
    } catch (err: unknown) {
      if (probeGenRef.current !== gen) return;
      const msg = err instanceof Error ? err.message : String(err);
      setProbeMessage(null);
      setError(msg || 'Could not reach voice endpoint.');
    } finally {
      if (probeGenRef.current === gen) {
        setProbing(false);
      }
    }
  };

  const handleSave = async (
    clearToken = false,
    options?: { skipAutoProbe?: boolean }
  ): Promise<boolean> => {
    setError(null);
    setProbeMessage(null);
    setSavedNotice(null);
    if (clearToken) {
      probeGenRef.current += 1;
      setProbing(false);
      setSaving(true);
      try {
        const next = await configureLiveVoice({
          protocol,
          endpointUrl: trimmedUrl,
          model: normalizeVoiceModel(trimmedModel),
          bearerToken: undefined,
          clearToken: true,
          voice: normalizeVoiceId(trimmedVoice),
          pttMode,
          autoSpeakAgentReplies,
          roomReplyDetail,
          roomInstructions: normalizeRoomInstructions(roomInstructions),
        });
        if (next) {
          setHasToken(next.hasToken);
          setTokenSyncState(next.tokenSyncState);
          updateLiveVoiceStatusSnapshot(next);
        } else {
          setHasToken(false);
          setTokenSyncState('none');
        }
        setBearerToken('');
        setSavedNotice('Token cleared');
        return true;
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : String(err);
        setError(msg || 'Failed to clear Live Voice token');
        return false;
      } finally {
        setSaving(false);
      }
    }
    if (!urlValid) {
      setError(
        'Endpoint must use wss:// (or ws:// on localhost / 127.0.0.1 / [::1]) with no credentials or query tokens.'
      );
      return false;
    }
    if (!modelValid) {
      setError(
        'Model ID may contain letters, numbers, dots, underscores, colons, slashes, and hyphens only.'
      );
      return false;
    }
    if (!voiceValid) {
      setError(
        'Voice ID may contain letters, numbers, dots, underscores, colons, and hyphens only.'
      );
      return false;
    }
    setSaving(true);
    try {
      const normalizedModel = normalizeVoiceModel(trimmedModel);
      const normalizedVoice = normalizeVoiceId(trimmedVoice);
      const normalizedRoomInstructions = normalizeRoomInstructions(roomInstructions);
      const next = await configureLiveVoice({
        protocol,
        endpointUrl: trimmedUrl,
        model: normalizedModel,
        bearerToken: bearerToken.trim() || undefined,
        clearToken: false,
        voice: normalizedVoice,
        pttMode,
        autoSpeakAgentReplies,
        roomReplyDetail,
        roomInstructions: normalizedRoomInstructions,
      });
      await saveSyncedLiveVoiceSettings({
        protocol,
        endpointUrl: trimmedUrl,
        model: normalizedModel,
        voice: normalizedVoice,
        pttMode,
        autoSpeakAgentReplies,
        roomReplyDetail,
        roomInstructions: normalizedRoomInstructions,
      });
      setRoomInstructions(normalizedRoomInstructions);
      const tokenPresentAfter = next?.hasToken ?? (hasToken || Boolean(bearerToken.trim()));
      if (next) {
        setHasToken(next.hasToken);
        setTokenSyncState(next.tokenSyncState);
        setCapabilities(next.discoveredCapabilities ?? null);
        updateLiveVoiceStatusSnapshot(next);
      }
      setBearerToken('');
      setSavedNotice('Voice settings saved');
      if (!options?.skipAutoProbe && trimmedUrl && tokenPresentAfter) {
        void runProbe({
          protocol,
          endpointUrl: trimmedUrl,
          model: normalizedModel,
        });
      }
      return true;
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : String(err);
      setError(msg || 'Failed to save Live Voice settings');
      return false;
    } finally {
      setSaving(false);
    }
  };

  // Auto-save valid edits, close the Settings overlay, then launch Live Voice in front.
  const handleStartLiveVoice = async () => {
    if (saving || !trimmedUrl || !urlValid || !modelValid || !voiceValid) return;
    const ok = await handleSave(false, { skipAutoProbe: true });
    if (!ok) return;
    requestClose();
    window.setTimeout(() => {
      openGeneralLiveVoice();
    }, 0);
  };

  return (
    <SettingsSection
      title="Live Voice"
      description="Connect any OpenAI Realtime or Gemini Live endpoint for direct conversation, room voice delegation, and one-click Voice Summary."
    >
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="300"
      >
        <SettingTile
          title="Direct Live Voice"
          description="Talk directly with your configured voice endpoint outside any Matrix room, or start a room session from any room's header."
          after={
            <Button
              className={SettingsQuietControl}
              size="300"
              variant="Primary"
              fill="Solid"
              disabled={saving || !trimmedUrl || !urlValid || !modelValid || !voiceValid}
              onClick={() => void handleStartLiveVoice()}
              data-testid="settings-start-live-voice-button"
            >
              <Box alignItems="Center" gap="200">
                <LiveVoiceWaveformGlyph size={14} />
                <Text size="B300">Start Live Voice</Text>
              </Box>
            </Button>
          }
        />
      </SequenceCard>

      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Voice endpoint"
          description="Protocol, endpoint URL, model, and preferences sync across your Synara devices via Matrix account data. Your API key is encrypted with Matrix Secret Storage (Recovery) and falls back to the local OS keyring if Recovery is locked."
          after={
            <Badge variant="Secondary" fill="Soft" radii="Pill" outlined>
              <Text as="span" size="L400">
                Beta
              </Text>
            </Badge>
          }
        />

        <SettingTile
          title="Protocol"
          description="OpenAI Realtime works with OpenAI, xAI Grok Voice, vLLM, LiteLLM, and self-hosted Realtime gateways. Gemini Live connects directly to Google's BidiGenerateContent API."
          after={
            <div className={css.SegmentedControl} role="group" aria-label="Voice protocol">
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={protocol === 'openai_realtime'}
                onClick={() => handleProtocolSwitch('openai_realtime')}
              >
                OpenAI Realtime
              </button>
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={protocol === 'gemini_live'}
                onClick={() => handleProtocolSwitch('gemini_live')}
              >
                Gemini Live
              </button>
            </div>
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
              placeholder={protocolEndpointPlaceholder(protocol)}
              value={endpointUrl}
              onChange={(evt) => {
                probeGenRef.current += 1;
                setProbing(false);
                setCapabilities(null);
                setProbeMessage(null);
                setSavedNotice(null);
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
            <Text as="label" size="L400" priority="300" htmlFor={modelId}>
              Model (optional)
            </Text>
            <Input
              id={modelId}
              variant="Background"
              size="400"
              placeholder={protocolModelPlaceholder(protocol)}
              value={model}
              onChange={(evt) => {
                setModel(evt.currentTarget.value);
                setSavedNotice(null);
                setError(null);
              }}
            />
            <Text size="T200" priority="300">
              {protocol === 'gemini_live'
                ? 'Sent in the Gemini Live setup message (models/ is added automatically if omitted).'
                : 'Appended as ?model= when connecting. Leave blank for single-model local servers.'}
            </Text>
          </Box>

          <Box direction="Column" gap="100">
            <Box justifyContent="SpaceBetween" alignItems="Center" gap="200">
              <Text as="label" size="L400" priority="300" htmlFor={tokenId}>
                {protocol === 'gemini_live' ? 'API key / Access token' : 'Access token / API key'}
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
                hasToken
                  ? 'Enter a new key or token to replace stored secret'
                  : 'Paste API key or bearer token'
              }
              value={bearerToken}
              onChange={(evt) => {
                setBearerToken(evt.currentTarget.value);
                setSavedNotice(null);
              }}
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
          title="Voice"
          description="Use the endpoint's default voice, pick a voice discovered from your server, or enter a custom voice ID."
          after={
            <button
              type="button"
              className={css.SecondaryActionButton}
              disabled={probing || !trimmedUrl || !urlValid}
              onClick={() => void runProbe()}
              data-testid="settings-probe-voices-button"
            >
              {probing ? 'Checking…' : 'Test & refresh voices'}
            </button>
          }
        />

        {discoveredVoices.length > 0 && (
          <div className={css.PresetRow} role="group" aria-label="Discovered voices">
            <button
              type="button"
              className={css.PresetChip}
              aria-pressed={trimmedVoice === ''}
              onClick={() => {
                setVoice('');
                setShowCustomVoiceInput(false);
                setSavedNotice(null);
              }}
            >
              <span className={css.PresetDot} aria-hidden="true" />
              Server default
            </button>
            {discoveredVoices.map((opt) => (
              <button
                key={opt.id}
                type="button"
                className={css.PresetChip}
                aria-pressed={trimmedVoice === opt.id}
                title={opt.description ?? opt.id}
                onClick={() => {
                  setVoice(opt.id);
                  setShowCustomVoiceInput(false);
                  setSavedNotice(null);
                }}
              >
                <span className={css.PresetDot} aria-hidden="true" />
                {opt.label}
              </button>
            ))}
          </div>
        )}

        {discoveredVoices.length > 0 && !displayCustomVoiceInput ? (
          <button
            type="button"
            className={css.TextLinkButton}
            onClick={() => setShowCustomVoiceInput(true)}
          >
            Enter custom voice ID
          </button>
        ) : (
          <Box direction="Column" gap="100">
            <Text as="label" size="L400" priority="300" htmlFor={voiceInputId}>
              Custom voice ID (leave blank for server default)
            </Text>
            <Input
              id={voiceInputId}
              variant="Background"
              size="400"
              placeholder={protocolVoicePlaceholder(protocol)}
              value={voice}
              onChange={(evt) => {
                setVoice(evt.currentTarget.value);
                setSavedNotice(null);
                setError(null);
              }}
            />
          </Box>
        )}

        {probeMessage && (
          <Text size="T200" priority="300">
            {probeMessage}
          </Text>
        )}
      </SequenceCard>

      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title="Microphone mode"
          description="Choose Push-to-talk (hold the Talk button or Spacebar) or Hands-free (mic stays open and auto-mutes while the assistant speaks)."
          after={
            <div className={css.SegmentedControl} role="group" aria-label="Microphone mode">
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={pttMode}
                onClick={() => {
                  setPttMode(true);
                  setSavedNotice(null);
                }}
              >
                Push-to-talk
              </button>
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={!pttMode}
                onClick={() => {
                  setPttMode(false);
                  setSavedNotice(null);
                }}
              >
                Hands-free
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
              onChange={(next) => {
                setAutoSpeakAgentReplies(next);
                setSavedNotice(null);
              }}
            />
          }
        />

        <SettingTile
          title="Room reply summary depth"
          description="Control how thoroughly Live Voice summarizes incoming room agent replies (Brief: 1–3 sentence headline; Balanced: scales naturally with technical depth; Detailed: thorough walkthrough)."
          after={
            <div
              className={css.SegmentedControl}
              role="group"
              aria-label="Room reply summary depth"
            >
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={roomReplyDetail === 'brief'}
                onClick={() => {
                  setRoomReplyDetail('brief');
                  setSavedNotice(null);
                }}
              >
                Brief
              </button>
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={roomReplyDetail === 'balanced'}
                onClick={() => {
                  setRoomReplyDetail('balanced');
                  setSavedNotice(null);
                }}
              >
                Balanced
              </button>
              <button
                type="button"
                className={css.SegmentButton}
                aria-pressed={roomReplyDetail === 'detailed'}
                onClick={() => {
                  setRoomReplyDetail('detailed');
                  setSavedNotice(null);
                }}
              >
                Detailed
              </button>
            </div>
          }
        />

        <Box direction="Column" gap="100">
          <Box justifyContent="SpaceBetween" alignItems="Center" gap="200">
            <Text as="label" size="L400" priority="300" htmlFor={roomInstructionsId}>
              Room instructions (optional)
            </Text>
            <Text size="T200" priority="300">
              {Array.from(roomInstructions).length}/{LIVE_VOICE_ROOM_INSTRUCTIONS_MAX_CHARS}
            </Text>
          </Box>
          <textarea
            id={roomInstructionsId}
            className={css.InstructionsTextarea}
            maxLength={LIVE_VOICE_ROOM_INSTRUCTIONS_MAX_CHARS}
            placeholder="Optional extra guidance appended to Synara's room voice prompt (e.g. 'My rooms run Hermes agents; call out build results, metrics, PR numbers, and open decisions before asking how to respond'). Leave blank for the default."
            value={roomInstructions}
            onChange={(evt) => {
              setRoomInstructions(evt.currentTarget.value);
              setSavedNotice(null);
              setError(null);
            }}
          />
          <Text size="T200" priority="300">
            Synced across devices. Appended to Synara&apos;s built-in room voice instructions
            without altering delegation safety rules.
          </Text>
        </Box>

        {error && (
          <div className={css.ErrorText} role="alert">
            {error}
          </div>
        )}

        <Box gap="200" alignItems="Center" wrap="Wrap">
          <Button
            className={SettingsQuietControl}
            size="300"
            variant="Primary"
            fill="Solid"
            disabled={saving || !urlValid || !modelValid || !voiceValid}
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
          {savedNotice && (
            <span
              className={css.SavedBadge}
              role="status"
              data-testid="voice-settings-saved-notice"
            >
              ✓ {savedNotice}
            </span>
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
      <LiveVoiceConnectionSection requestClose={requestClose} />
    </SettingsPage>
  );
}
