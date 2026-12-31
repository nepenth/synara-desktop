import React, { useEffect, useId, useRef, useState } from 'react';
import {
  Icon,
  Icons,
  Badge,
  Box,
  Button,
  Input,
  Switch,
  SynaraSegmentedControl,
  Text,
} from '../../../components/ui';
import { SequenceCard } from '../../../components/sequence-card';
import { SettingTile } from '../../../components/setting-tile';
import {
  SettingsPage,
  SettingsSection,
  useSettingsDirty,
} from '../../../components/settings-layout';
import { PasswordInput } from '../../../components/password-input';
import { InlineMessage } from '../../../components/inline-message';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { isSynaraDesktop } from '../../../utils/desktop';
import { SequenceCardStyle, SettingsDestructiveButton, SettingsTonalButton } from '../styles.css';
import { SettingsPages } from '../settingsPages';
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
import { composerErrorMessage } from '../../room/composerSendError';
import * as css from './Voice.css';

const OPENAI_REALTIME_DEFAULT_ENDPOINT = 'wss://api.openai.com/v1/realtime';

type ProviderPreset = 'openai' | 'gemini' | 'custom';

const PROVIDER_PRESET_OPTIONS: Array<{ value: ProviderPreset; label: string }> = [
  { value: 'openai', label: 'OpenAI' },
  { value: 'gemini', label: 'Gemini Live' },
  { value: 'custom', label: 'Custom' },
];

function deriveProviderPreset(protocol: LiveVoiceProtocol, endpointUrl: string): ProviderPreset {
  const trimmed = endpointUrl.trim();
  if (protocol === 'gemini_live' && (!trimmed || trimmed === GEMINI_LIVE_DEFAULT_ENDPOINT)) {
    return 'gemini';
  }
  if (protocol === 'openai_realtime' && trimmed === OPENAI_REALTIME_DEFAULT_ENDPOINT) {
    return 'openai';
  }
  if (!trimmed) return 'openai';
  return 'custom';
}

function tokenSyncBadgeCopy(state: LiveVoiceTokenSyncState, hasToken: boolean): string {
  if (!hasToken) return 'Not set';
  if (state === 'synced') return 'Synced via Recovery';
  return 'Saved on this device';
}

function protocolEndpointPlaceholder(protocol: LiveVoiceProtocol): string {
  return protocol === 'gemini_live'
    ? GEMINI_LIVE_DEFAULT_ENDPOINT
    : OPENAI_REALTIME_DEFAULT_ENDPOINT;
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

type VoiceFormSnapshot = {
  protocol: LiveVoiceProtocol;
  endpointUrl: string;
  model: string;
  voice: string;
  pttMode: boolean;
  autoSpeakAgentReplies: boolean;
  roomReplyDetail: LiveVoiceReplyDetail;
  roomInstructions: string;
};

const DEFAULT_VOICE_SNAPSHOT: VoiceFormSnapshot = {
  protocol: DEFAULT_LIVE_VOICE_PROTOCOL,
  endpointUrl: '',
  model: '',
  voice: '',
  pttMode: true,
  autoSpeakAgentReplies: false,
  roomReplyDetail: DEFAULT_LIVE_VOICE_REPLY_DETAIL,
  roomInstructions: '',
};

const VOICE_PROTOCOL_OPTIONS: Array<{ value: LiveVoiceProtocol; label: string }> = [
  { value: 'openai_realtime', label: 'OpenAI Realtime' },
  { value: 'gemini_live', label: 'Gemini Live' },
];

const MICROPHONE_MODE_OPTIONS: Array<{ value: 'ptt' | 'hands_free'; label: string }> = [
  { value: 'ptt', label: 'Push-to-talk' },
  { value: 'hands_free', label: 'Hands-free' },
];

const ROOM_REPLY_DETAIL_OPTIONS: Array<{ value: LiveVoiceReplyDetail; label: string }> = [
  { value: 'brief', label: 'Brief' },
  { value: 'balanced', label: 'Balanced' },
  { value: 'detailed', label: 'Detailed' },
];

type VoiceAssistantContentProps = {
  requestClose: () => void;
  onSelectPage?: (page: SettingsPages) => void;
};

function VoiceAssistantContent({ requestClose, onSelectPage }: VoiceAssistantContentProps) {
  const endpointId = useId();
  const modelId = useId();
  const tokenId = useId();
  const voiceInputId = useId();
  const roomInstructionsId = useId();

  const [protocol, setProtocol] = useState<LiveVoiceProtocol>(DEFAULT_LIVE_VOICE_PROTOCOL);
  const [providerPreset, setProviderPreset] = useState<ProviderPreset>('openai');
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
  const [savedSnapshot, setSavedSnapshot] = useState<VoiceFormSnapshot>(DEFAULT_VOICE_SNAPSHOT);
  const [confirmClearToken, setConfirmClearToken] = useState(false);
  const [capabilities, setCapabilities] = useState<LiveVoiceCapabilities | null>(null);
  const [probeMessage, setProbeMessage] = useState<string | null>(null);
  const [probing, setProbing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [connectionSavedNotice, setConnectionSavedNotice] = useState<string | null>(null);
  const [connectionError, setConnectionError] = useState<string | null>(null);
  const [voiceNotice, setVoiceNotice] = useState<string | null>(null);
  const [voiceError, setVoiceError] = useState<string | null>(null);
  const [roomNotice, setRoomNotice] = useState<string | null>(null);
  const [roomError, setRoomError] = useState<string | null>(null);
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
        setProviderPreset(deriveProviderPreset(synced.protocol, synced.endpointUrl));
        setEndpointUrl(synced.endpointUrl);
        setModel(synced.model);
        setVoice(synced.voice);
        setPttMode(synced.pttMode);
        setAutoSpeakAgentReplies(synced.autoSpeakAgentReplies);
        setRoomReplyDetail(synced.roomReplyDetail);
        setRoomInstructions(synced.roomInstructions);
        setSavedSnapshot({
          protocol: synced.protocol,
          endpointUrl: synced.endpointUrl,
          model: synced.model,
          voice: synced.voice,
          pttMode: synced.pttMode,
          autoSpeakAgentReplies: synced.autoSpeakAgentReplies,
          roomReplyDetail: synced.roomReplyDetail,
          roomInstructions: synced.roomInstructions,
        });
      } else if (status) {
        const nextSnapshot: VoiceFormSnapshot = {
          protocol: normalizeLiveVoiceProtocol(status.protocol),
          endpointUrl: status.endpointUrl,
          model: normalizeVoiceModel(status.model),
          voice: normalizeVoiceId(status.voice),
          pttMode: status.pttMode,
          autoSpeakAgentReplies: status.autoSpeakAgentReplies,
          roomReplyDetail: normalizeRoomReplyDetail(status.roomReplyDetail),
          roomInstructions: normalizeRoomInstructions(status.roomInstructions),
        };
        setProtocol(nextSnapshot.protocol);
        setProviderPreset(deriveProviderPreset(nextSnapshot.protocol, nextSnapshot.endpointUrl));
        setEndpointUrl(nextSnapshot.endpointUrl);
        setModel(nextSnapshot.model);
        setVoice(nextSnapshot.voice);
        setPttMode(nextSnapshot.pttMode);
        setAutoSpeakAgentReplies(nextSnapshot.autoSpeakAgentReplies);
        setRoomReplyDetail(nextSnapshot.roomReplyDetail);
        setRoomInstructions(nextSnapshot.roomInstructions);
        setSavedSnapshot(nextSnapshot);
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

  const trimmedUrl = endpointUrl.trim();
  const urlValid = isValidLiveVoiceEndpointUrl(trimmedUrl);
  const trimmedModel = model.trim();
  const modelValid = !trimmedModel || normalizeVoiceModel(trimmedModel) === trimmedModel;
  const trimmedVoice = voice.trim();
  const voiceValid = !trimmedVoice || normalizeVoiceId(trimmedVoice) === trimmedVoice;
  const hasValidEndpoint = trimmedUrl.length > 0 && urlValid;

  const isConnectionDirty =
    bearerToken.trim().length > 0 ||
    protocol !== savedSnapshot.protocol ||
    trimmedUrl !== savedSnapshot.endpointUrl ||
    trimmedModel !== savedSnapshot.model;
  const isInstructionsDirty = roomInstructions !== savedSnapshot.roomInstructions;
  const isDirty = isConnectionDirty || isInstructionsDirty || trimmedVoice !== savedSnapshot.voice;

  useSettingsDirty('voice', isSynaraDesktop() && isDirty);

  if (!isSynaraDesktop()) return null;

  const discoveredVoices = capabilities?.voices ?? [];
  const voiceIsCustom =
    trimmedVoice.length > 0 && !discoveredVoices.some((opt) => opt.id === trimmedVoice);
  const displayCustomVoiceInput =
    discoveredVoices.length === 0 || showCustomVoiceInput || voiceIsCustom;

  const persistSnapshot = async (
    nextSnapshot: VoiceFormSnapshot,
    options?: { bearerToken?: string; clearToken?: boolean }
  ) => {
    const normalizedModel = normalizeVoiceModel(nextSnapshot.model);
    const normalizedVoice = normalizeVoiceId(nextSnapshot.voice);
    const normalizedRoomInstructions = normalizeRoomInstructions(nextSnapshot.roomInstructions);
    const next = await configureLiveVoice({
      protocol: nextSnapshot.protocol,
      endpointUrl: nextSnapshot.endpointUrl.trim(),
      model: normalizedModel,
      bearerToken: options?.bearerToken,
      clearToken: options?.clearToken ?? false,
      voice: normalizedVoice,
      pttMode: nextSnapshot.pttMode,
      autoSpeakAgentReplies: nextSnapshot.autoSpeakAgentReplies,
      roomReplyDetail: nextSnapshot.roomReplyDetail,
      roomInstructions: normalizedRoomInstructions,
    });
    await saveSyncedLiveVoiceSettings({
      protocol: nextSnapshot.protocol,
      endpointUrl: nextSnapshot.endpointUrl.trim(),
      model: normalizedModel,
      voice: normalizedVoice,
      pttMode: nextSnapshot.pttMode,
      autoSpeakAgentReplies: nextSnapshot.autoSpeakAgentReplies,
      roomReplyDetail: nextSnapshot.roomReplyDetail,
      roomInstructions: normalizedRoomInstructions,
    });
    const resolved: VoiceFormSnapshot = {
      protocol: nextSnapshot.protocol,
      endpointUrl: nextSnapshot.endpointUrl.trim(),
      model: normalizedModel,
      voice: normalizedVoice,
      pttMode: nextSnapshot.pttMode,
      autoSpeakAgentReplies: nextSnapshot.autoSpeakAgentReplies,
      roomReplyDetail: nextSnapshot.roomReplyDetail,
      roomInstructions: normalizedRoomInstructions,
    };
    setSavedSnapshot(resolved);
    if (next) {
      setHasToken(next.hasToken);
      setTokenSyncState(next.tokenSyncState);
      setCapabilities(next.discoveredCapabilities ?? null);
      updateLiveVoiceStatusSnapshot(next);
    }
    return { next, resolved };
  };

  const handleProviderPresetSwitch = (nextPreset: ProviderPreset) => {
    setProviderPreset(nextPreset);
    setConnectionSavedNotice(null);
    setConnectionError(null);
    if (nextPreset === 'custom') return;
    probeGenRef.current += 1;
    setProbing(false);
    setVoice('');
    setShowCustomVoiceInput(false);
    setCapabilities(null);
    setProbeMessage(null);
    if (nextPreset === 'openai') {
      setProtocol('openai_realtime');
      setEndpointUrl(OPENAI_REALTIME_DEFAULT_ENDPOINT);
      if (model.trim().startsWith('gemini')) setModel('');
    } else if (nextPreset === 'gemini') {
      setProtocol('gemini_live');
      setEndpointUrl(GEMINI_LIVE_DEFAULT_ENDPOINT);
      if (model.trim().startsWith('gpt')) setModel('');
    }
  };

  const handleProtocolSwitch = (nextProtocol: LiveVoiceProtocol) => {
    if (nextProtocol === protocol) return;
    probeGenRef.current += 1;
    setProbing(false);
    setProtocol(nextProtocol);
    setVoice('');
    setShowCustomVoiceInput(false);
    setCapabilities(null);
    setProbeMessage(null);
    setConnectionSavedNotice(null);
    setConnectionError(null);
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
    setVoiceError(null);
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
      setProbeMessage(null);
      setVoiceError(
        composerErrorMessage(
          err,
          'Could not reach the voice endpoint. Check the URL and try again.'
        )
      );
    } finally {
      if (probeGenRef.current === gen) {
        setProbing(false);
      }
    }
  };

  const applyImmediatePreference = async (
    patch: Partial<VoiceFormSnapshot>,
    target: 'voice' | 'room'
  ) => {
    const previous = savedSnapshot;
    const nextSnapshot: VoiceFormSnapshot = { ...savedSnapshot, ...patch };
    if (target === 'voice') {
      setVoiceError(null);
      setVoiceNotice(null);
    } else {
      setRoomError(null);
      setRoomNotice(null);
    }
    if (patch.voice !== undefined) setVoice(patch.voice);
    if (patch.pttMode !== undefined) setPttMode(patch.pttMode);
    if (patch.autoSpeakAgentReplies !== undefined) {
      setAutoSpeakAgentReplies(patch.autoSpeakAgentReplies);
    }
    if (patch.roomReplyDetail !== undefined) setRoomReplyDetail(patch.roomReplyDetail);
    if (patch.roomInstructions !== undefined) setRoomInstructions(patch.roomInstructions);

    // If no valid endpoint is saved yet, hold the choice in local state until Save.
    if (!previous.endpointUrl || !isValidLiveVoiceEndpointUrl(previous.endpointUrl)) {
      return;
    }

    try {
      await persistSnapshot(nextSnapshot);
      if (target === 'room' && patch.roomInstructions !== undefined) {
        setRoomNotice('Instructions saved');
      }
    } catch (err: unknown) {
      setVoice(previous.voice);
      setPttMode(previous.pttMode);
      setAutoSpeakAgentReplies(previous.autoSpeakAgentReplies);
      setRoomReplyDetail(previous.roomReplyDetail);
      setRoomInstructions(previous.roomInstructions);
      const fallback = 'Could not save this voice preference. Try again.';
      if (target === 'voice') setVoiceError(composerErrorMessage(err, fallback));
      else setRoomError(composerErrorMessage(err, fallback));
    }
  };

  const handleSaveConnection = async (
    clearToken = false,
    options?: { skipAutoProbe?: boolean }
  ): Promise<boolean> => {
    setConnectionError(null);
    setProbeMessage(null);
    setConnectionSavedNotice(null);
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
        setConfirmClearToken(false);
        setConnectionSavedNotice('Token cleared');
        return true;
      } catch (err: unknown) {
        setConnectionError(
          composerErrorMessage(err, 'Could not clear the Voice assistant token. Try again.')
        );
        return false;
      } finally {
        setSaving(false);
      }
    }
    if (!urlValid) {
      setConnectionError(
        'Endpoint must use wss:// (or ws:// on localhost / 127.0.0.1 / [::1]) with no credentials or query tokens.'
      );
      return false;
    }
    if (!modelValid) {
      setConnectionError(
        'Model ID may contain letters, numbers, dots, underscores, colons, slashes, and hyphens only.'
      );
      return false;
    }
    if (!voiceValid) {
      setVoiceError(
        'Voice ID may contain letters, numbers, dots, underscores, colons, and hyphens only.'
      );
      return false;
    }
    setSaving(true);
    try {
      const { next, resolved } = await persistSnapshot(
        {
          protocol,
          endpointUrl: trimmedUrl,
          model: trimmedModel,
          voice: trimmedVoice,
          pttMode,
          autoSpeakAgentReplies,
          roomReplyDetail,
          roomInstructions,
        },
        { bearerToken: bearerToken.trim() || undefined, clearToken: false }
      );
      setRoomInstructions(resolved.roomInstructions);
      const tokenPresentAfter = next?.hasToken ?? (hasToken || Boolean(bearerToken.trim()));
      setBearerToken('');
      setConnectionSavedNotice('Connection saved');
      if (!options?.skipAutoProbe && trimmedUrl && tokenPresentAfter) {
        void runProbe({
          protocol,
          endpointUrl: trimmedUrl,
          model: resolved.model,
        });
      }
      return true;
    } catch (err: unknown) {
      setConnectionError(
        composerErrorMessage(err, 'Could not save Voice assistant settings. Try again.')
      );
      return false;
    } finally {
      setSaving(false);
    }
  };

  // Auto-save valid edits, close the Settings overlay, then launch Live Voice in front.
  const handleStartLiveVoice = async () => {
    if (saving || !trimmedUrl || !urlValid || !modelValid || !voiceValid) return;
    if (isDirty) {
      const ok = await handleSaveConnection(false, { skipAutoProbe: true });
      if (!ok) return;
    }
    requestClose();
    window.setTimeout(() => {
      openGeneralLiveVoice();
    }, 0);
  };

  return (
    <>
      <SettingsSection
        title="Provider & connection"
        description="Configure your voice API provider. Connection preferences sync via Matrix account data; your API key is encrypted with Recovery (or saved in your local OS keyring if Recovery is locked)."
      >
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          <SettingTile
            title="Voice endpoint"
            description="Choose a provider preset or connect any OpenAI Realtime or Gemini Live compatible WebSocket endpoint."
            after={
              <Badge as="span" variant="Secondary" fill="Soft" radii="Pill" outlined>
                <Text as="span" size="L400">
                  Beta
                </Text>
              </Badge>
            }
          />

          <SettingTile
            title="Provider preset"
            description="Quickly pre-fill standard endpoints, or choose Custom for self-hosted gateways like vLLM or LiteLLM."
            after={
              <SynaraSegmentedControl
                label="Provider preset"
                value={providerPreset}
                options={PROVIDER_PRESET_OPTIONS}
                onChange={handleProviderPresetSwitch}
              />
            }
          />

          {providerPreset === 'custom' && (
            <SettingTile
              title="Protocol"
              description="OpenAI Realtime works with OpenAI, xAI Grok Voice, vLLM, LiteLLM, and self-hosted Realtime gateways. Gemini Live connects directly to Google’s Gemini Live API."
              after={
                <SynaraSegmentedControl
                  label="Voice protocol"
                  value={protocol}
                  options={VOICE_PROTOCOL_OPTIONS}
                  onChange={handleProtocolSwitch}
                />
              }
            />
          )}

          <Box direction="Column" gap="300">
            <Box direction="Column" gap="100">
              <Text as="label" size="L400" priority="300" htmlFor={endpointId}>
                WebSocket endpoint
              </Text>
              <Input
                id={endpointId}
                variant="Secondary"
                size="400"
                radii="300"
                outlined
                placeholder={protocolEndpointPlaceholder(protocol)}
                value={endpointUrl}
                onChange={(evt) => {
                  const nextUrl = evt.currentTarget.value;
                  probeGenRef.current += 1;
                  setProbing(false);
                  setCapabilities(null);
                  setProbeMessage(null);
                  setConnectionSavedNotice(null);
                  setEndpointUrl(nextUrl);
                  setProviderPreset(deriveProviderPreset(protocol, nextUrl));
                  setConnectionError(null);
                }}
              />
              <Text size="T200" priority="300">
                Use a secure wss:// address (ws://localhost is allowed for local servers). Leave
                blank to hide Voice assistant controls across rooms.
              </Text>
            </Box>

            <Box direction="Column" gap="100">
              <Text as="label" size="L400" priority="300" htmlFor={modelId}>
                Model (optional)
              </Text>
              <Input
                id={modelId}
                variant="Secondary"
                size="400"
                radii="300"
                outlined
                placeholder={protocolModelPlaceholder(protocol)}
                value={model}
                onChange={(evt) => {
                  setModel(evt.currentTarget.value);
                  setConnectionSavedNotice(null);
                  setConnectionError(null);
                }}
              />
              <Text size="T200" priority="300">
                Optional model ID to request from your provider. Leave blank to use the server
                default.
              </Text>
            </Box>

            <Box direction="Column" gap="100">
              <Box justifyContent="SpaceBetween" alignItems="Center" gap="200">
                <Text as="label" size="L400" priority="300" htmlFor={tokenId}>
                  API key / Access token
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
              <PasswordInput
                id={tokenId}
                variant="Secondary"
                size="400"
                radii="300"
                outlined
                autoComplete="off"
                placeholder={
                  hasToken
                    ? 'Enter a new key or token to replace stored secret'
                    : 'Paste API key or bearer token'
                }
                value={bearerToken}
                onChange={(evt) => {
                  setBearerToken(evt.currentTarget.value);
                  setConnectionSavedNotice(null);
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

          {connectionError && <InlineMessage tone="critical">{connectionError}</InlineMessage>}

          <Box gap="200" alignItems="Center" wrap="Wrap">
            <Button
              size="300"
              variant="Primary"
              fill="Solid"
              radii="300"
              disabled={saving || !isConnectionDirty || !urlValid || !modelValid || !voiceValid}
              onClick={() => void handleSaveConnection(false)}
            >
              <Text size="B300">{saving ? 'Saving…' : 'Save connection'}</Text>
            </Button>
            {hasToken && (
              <Button
                className={SettingsDestructiveButton}
                size="300"
                variant="Critical"
                fill="Soft"
                outlined
                radii="300"
                before={<Icon size="100" src={Icons.Delete} />}
                disabled={saving}
                onClick={() => setConfirmClearToken(true)}
              >
                <Text size="B300">Clear token</Text>
              </Button>
            )}
            {isConnectionDirty && !saving && !connectionSavedNotice && (
              <Text size="T200" priority="300" role="status">
                Unsaved changes
              </Text>
            )}
            {connectionSavedNotice && (
              <div data-testid="voice-settings-saved-notice">
                <InlineMessage tone="success">{connectionSavedNotice}</InlineMessage>
              </div>
            )}
          </Box>
        </SequenceCard>
      </SettingsSection>

      <SettingsSection title="Direct conversation">
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="300"
        >
          <SettingTile
            title="Direct Live Voice"
            description={
              hasValidEndpoint
                ? 'Talk directly with your configured voice provider outside any Matrix room, or start a room session from any room’s header.'
                : 'Connect a voice provider above to start a direct conversation outside any Matrix room.'
            }
            after={
              <Button
                size="300"
                variant="Primary"
                fill="Solid"
                radii="300"
                disabled={saving || !hasValidEndpoint || !modelValid || !voiceValid}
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
      </SettingsSection>

      <SettingsSection title="Voice & microphone">
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          <SettingTile
            title="Voice"
            description="Use the provider’s default voice, pick a voice discovered from your server, or enter a custom voice ID."
            after={
              <Button
                type="button"
                className={SettingsTonalButton}
                size="300"
                variant="Secondary"
                fill="Soft"
                outlined
                radii="300"
                before={<Icon size="100" src={Icons.Reload} />}
                disabled={probing || !hasValidEndpoint}
                onClick={() => void runProbe()}
                data-testid="settings-probe-voices-button"
              >
                <Text size="B300">{probing ? 'Checking…' : 'Test & refresh voices'}</Text>
              </Button>
            }
          />

          {discoveredVoices.length > 0 && (
            <div className={css.PresetRow} role="group" aria-label="Discovered voices">
              <button
                type="button"
                className={css.PresetChip}
                aria-pressed={trimmedVoice === ''}
                onClick={() => {
                  setShowCustomVoiceInput(false);
                  void applyImmediatePreference({ voice: '' }, 'voice');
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
                    setShowCustomVoiceInput(false);
                    void applyImmediatePreference({ voice: opt.id }, 'voice');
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
                variant="Secondary"
                size="400"
                radii="300"
                outlined
                placeholder={protocolVoicePlaceholder(protocol)}
                value={voice}
                onChange={(evt) => {
                  setVoice(evt.currentTarget.value);
                  setVoiceNotice(null);
                  setVoiceError(null);
                }}
                onBlur={() => {
                  if (trimmedVoice !== savedSnapshot.voice && voiceValid) {
                    void applyImmediatePreference({ voice: trimmedVoice }, 'voice');
                  }
                }}
                onKeyDown={(evt) => {
                  if (evt.key === 'Enter' && trimmedVoice !== savedSnapshot.voice && voiceValid) {
                    void applyImmediatePreference({ voice: trimmedVoice }, 'voice');
                  }
                }}
              />
            </Box>
          )}

          {probeMessage && (
            <Text size="T200" priority="300">
              {probeMessage}
            </Text>
          )}

          <SettingTile
            title="Microphone mode"
            description="Choose Push-to-talk (hold the Talk button or Spacebar) or Hands-free (keep the mic open; you can interrupt while the assistant speaks)."
            after={
              <SynaraSegmentedControl
                label="Microphone mode"
                value={pttMode ? 'ptt' : 'hands_free'}
                options={MICROPHONE_MODE_OPTIONS}
                onChange={(mode) => {
                  void applyImmediatePreference({ pttMode: mode === 'ptt' }, 'voice');
                }}
              />
            }
          />

          {voiceError && <InlineMessage tone="critical">{voiceError}</InlineMessage>}
          {voiceNotice && <InlineMessage tone="success">{voiceNotice}</InlineMessage>}
        </SequenceCard>
      </SettingsSection>

      <SettingsSection title="Room assistant">
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          <SettingTile
            title="Read agent replies aloud"
            description="While a Voice assistant call is active in a room, automatically speak new replies and approval prompts from your configured agent accounts."
            after={
              <Switch
                variant="Primary"
                aria-label="Read agent replies aloud"
                value={autoSpeakAgentReplies}
                onChange={(next) => {
                  void applyImmediatePreference({ autoSpeakAgentReplies: next }, 'room');
                }}
              />
            }
          >
            {onSelectPage && (
              <Box>
                <Button
                  type="button"
                  className={SettingsTonalButton}
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  onClick={() => onSelectPage(SettingsPages.AgentsPage)}
                >
                  <Text size="B300">Manage agent accounts</Text>
                </Button>
              </Box>
            )}
          </SettingTile>

          <SettingTile
            title="Room reply summary depth"
            description="Choose how detailed spoken summaries of incoming room replies should be (Brief: 1–3 sentence headline; Balanced: scales with technical depth; Detailed: thorough walkthrough)."
            after={
              <SynaraSegmentedControl
                label="Room reply summary depth"
                value={roomReplyDetail}
                options={ROOM_REPLY_DETAIL_OPTIONS}
                onChange={(detail) => {
                  void applyImmediatePreference({ roomReplyDetail: detail }, 'room');
                }}
              />
            }
          />

          <Box direction="Column" gap="100" data-setting-title="Room instructions">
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
              placeholder="Optional extra guidance for room voice sessions (e.g. 'Keep summaries concise and highlight decisions or action items'). Leave blank for the default."
              value={roomInstructions}
              onChange={(evt) => {
                setRoomInstructions(evt.currentTarget.value);
                setRoomNotice(null);
                setRoomError(null);
              }}
            />
            <Text size="T200" priority="300">
              Synced across devices. Appended to Synara&apos;s built-in room voice instructions
              without changing confirmation or safety rules.
            </Text>
            {isInstructionsDirty && (
              <Box gap="200" alignItems="Center">
                <Button
                  type="button"
                  size="300"
                  variant="Primary"
                  fill="Solid"
                  radii="300"
                  disabled={saving || !hasValidEndpoint}
                  onClick={() => void applyImmediatePreference({ roomInstructions }, 'room')}
                >
                  <Text size="B300">Save instructions</Text>
                </Button>
                <Text size="T200" priority="300" role="status">
                  Unsaved changes
                </Text>
              </Box>
            )}
          </Box>

          {roomError && <InlineMessage tone="critical">{roomError}</InlineMessage>}
          {roomNotice && <InlineMessage tone="success">{roomNotice}</InlineMessage>}
        </SequenceCard>
      </SettingsSection>

      {confirmClearToken && (
        <ConfirmDialog
          title="Clear stored Voice assistant token?"
          description="Synara will remove your saved Voice assistant API key or access token from this device and Recovery sync."
          confirmLabel="Clear token"
          busyLabel="Clearing…"
          tone="critical"
          busy={saving}
          onConfirm={() => void handleSaveConnection(true)}
          onCancel={() => setConfirmClearToken(false)}
        />
      )}
    </>
  );
}

type VoiceProps = {
  requestClose: () => void;
  onSelectPage?: (page: SettingsPages) => void;
};

export function Voice({ requestClose, onSelectPage }: VoiceProps) {
  return (
    <SettingsPage
      title="Voice assistant"
      description="Connect an OpenAI Realtime, Gemini Live, or compatible voice API for hands-free conversations, voice summaries, and room assistance."
      requestClose={requestClose}
    >
      <VoiceAssistantContent requestClose={requestClose} onSelectPage={onSelectPage} />
    </SettingsPage>
  );
}
