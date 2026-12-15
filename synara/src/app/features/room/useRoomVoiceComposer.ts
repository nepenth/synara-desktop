import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useAtom } from 'jotai';
import { readRoomMembersWithNativeOwner } from '../../hooks/nativeRoomMembersOwner';
import { getMxIdLocalPart } from '../../utils/matrix';
import { invokeDesktopWithAvailability, isSynaraDesktop, listen } from '../../utils/desktop';
import { getSafeMyUserId } from '../../state/nativeIdentity';
import { MsgType } from '../../utils/messageContent';
import {
  loadAgentNotificationPreferences,
  subscribeAgentNotificationPreferences,
} from '../settings/notifications/nativeAgentNotificationPreferences';
import { requestRoomLatestAfterSend } from './nativeTimelineNavigation';
import { sendComposerAttachmentWithNativeOwner } from './nativeSendAttachment';
import { sendPlainTextWithNativeOwner } from './nativeSendText';
import { nativeAudioController } from './nativeAudioController';
import { setLiveVoiceSelectedAgent } from './LiveVoiceController';
import {
  getRoomAgentUserIds,
  resolveVoiceMentionUserIds,
  startVoiceRecording,
  voiceRecordingSupported,
  type ActiveVoiceRecorder,
  type RecordedVoiceClip,
} from './voiceRecorder';
import {
  handsFreeVoiceByRoomAtom,
  hermesVoiceModeCommand,
  selectedVoiceAgentByRoomAtom,
  type HermesVoiceMode,
} from './voiceRoomState';

export type RoomVoiceAgent = {
  userId: string;
  label: string;
};

type DesktopVoiceLevelEvent = {
  level: number;
  elapsedMs: number;
};

type DesktopVoiceClipPayload = {
  audioBase64: string;
  mimeType: string;
  filename: string;
  durationMs: number;
  waveform: number[];
};

function decodeBase64Bytes(base64: string): Uint8Array {
  const binary = window.atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

async function startNativeDesktopVoiceRecording(callbacks: {
  onLevel: (level: number, elapsedMs: number) => void;
  onMaxDuration?: () => void;
}): Promise<ActiveVoiceRecorder> {
  const unlistenLevel = await listen<DesktopVoiceLevelEvent>(
    'synara://voice-record-level',
    (event) => {
      const payload = event.payload;
      if (payload && Number.isFinite(payload.level) && Number.isFinite(payload.elapsedMs)) {
        callbacks.onLevel(payload.level, payload.elapsedMs);
      }
    }
  );
  const unlistenMax = await listen<unknown>('synara://voice-record-max-duration', () => {
    callbacks.onMaxDuration?.();
  });

  const cleanupListeners = () => {
    void unlistenLevel?.();
    void unlistenMax?.();
  };

  try {
    const startResult = await invokeDesktopWithAvailability<{ sampleRate: number }>(
      'desktop_voice_record_start'
    );
    if (!startResult.available) {
      cleanupListeners();
      throw new Error('Native desktop voice recording is unavailable.');
    }
  } catch (error) {
    cleanupListeners();
    throw error;
  }

  let finished = false;
  return {
    stopAndFinalize: async (): Promise<RecordedVoiceClip> => {
      if (finished) {
        throw new Error('Recording was already stopped.');
      }
      finished = true;
      cleanupListeners();
      const stopResult = await invokeDesktopWithAvailability<DesktopVoiceClipPayload>(
        'desktop_voice_record_stop'
      );
      if (!stopResult.available || !stopResult.value) {
        throw new Error('Could not finalize the voice recording.');
      }
      const clip = stopResult.value;
      return {
        bytes: decodeBase64Bytes(clip.audioBase64),
        mimeType: clip.mimeType || 'audio/ogg',
        filename: clip.filename || 'voice-message.ogg',
        durationMs: clip.durationMs,
        waveform: clip.waveform,
      };
    },
    cancel: () => {
      if (finished) return;
      finished = true;
      cleanupListeners();
      void invokeDesktopWithAvailability('desktop_voice_record_cancel').catch(() => undefined);
    },
  };
}

type UseRoomVoiceComposerInput = {
  roomId: string;
  isDirect: boolean;
  nativeReady: boolean;
  replyRelation: {
    replyTo?: string;
    threadRoot?: string;
    draftRevision?: number;
  };
  clearReplyDraftAfterSend: (
    draftRevision: number | undefined,
    onFailure: () => void
  ) => Promise<void>;
  onError: (message: string | undefined) => void;
};

export function useRoomVoiceComposer({
  roomId,
  isDirect,
  nativeReady,
  replyRelation,
  clearReplyDraftAfterSend,
  onError,
}: UseRoomVoiceComposerInput) {
  const [handsFreeByRoom, setHandsFreeByRoom] = useAtom(handsFreeVoiceByRoomAtom);
  const [selectedAgentByRoom, setSelectedAgentByRoom] = useAtom(selectedVoiceAgentByRoomAtom);
  const [configuredAgents, setConfiguredAgents] = useState<string[]>([]);
  const [joinedMembers, setJoinedMembers] = useState<
    Array<{ userId: string; displayName?: string | null }>
  >([]);
  const joinedMembersRef = useRef(joinedMembers);
  joinedMembersRef.current = joinedMembers;
  const membersLoadPromiseRef = useRef<Promise<string[]> | null>(null);

  const recorderRef = useRef<ActiveVoiceRecorder | null>(null);
  const [recording, setRecording] = useState(false);
  const [sendingVoice, setSendingVoice] = useState(false);
  const [elapsedMs, setElapsedMs] = useState(0);
  const [levels, setLevels] = useState<number[]>([]);
  const [sendingMode, setSendingMode] = useState<HermesVoiceMode>();

  // Load configured agent MXIDs from native settings (used for group-room auto-mentions).
  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let cancelled = false;
    const refresh = () => {
      void loadAgentNotificationPreferences()
        .then((prefs) => {
          if (!cancelled) setConfiguredAgents(prefs.agentUserIds);
        })
        .catch(() => undefined);
    };
    refresh();
    let unlisten: (() => void) | undefined;
    void subscribeAgentNotificationPreferences(refresh).then((cleanup) => {
      if (cancelled) {
        cleanup();
      } else {
        unlisten = cleanup;
      }
    });
    return () => {
      cancelled = true;
      unlisten?.();
    };
  }, []);

  // Load joined members in group rooms when configured agents exist so we can
  // auto-mention the room's active agent on outbound voice notes. Strictly
  // excludes `invite` members so an unjoined bot never steals `m.mentions`.
  useEffect(() => {
    if (!isSynaraDesktop() || isDirect || configuredAgents.length === 0) {
      setJoinedMembers([]);
      membersLoadPromiseRef.current = null;
      return undefined;
    }
    let cancelled = false;
    const loadPromise = readRoomMembersWithNativeOwner(roomId, true)
      .then((members) => {
        const joined = (members ?? [])
          .filter((member) => member.membership === 'join')
          .map((member) => ({
            userId: member.userId,
            displayName: member.displayName ?? null,
          }));
        if (!cancelled) {
          setJoinedMembers(joined);
        }
        return joined.map((member) => member.userId);
      })
      .catch(() => {
        if (!cancelled) setJoinedMembers([]);
        return [] as string[];
      });
    membersLoadPromiseRef.current = loadPromise;
    return () => {
      cancelled = true;
      if (membersLoadPromiseRef.current === loadPromise) {
        membersLoadPromiseRef.current = null;
      }
    };
  }, [roomId, isDirect, configuredAgents.length]);

  const currentUserId = getSafeMyUserId();
  const roomMemberIds = useMemo(
    () => joinedMembers.map((member) => member.userId),
    [joinedMembers]
  );
  const roomAgents: RoomVoiceAgent[] = useMemo(() => {
    const ids = getRoomAgentUserIds({
      roomMemberIds,
      agentUserIds: configuredAgents,
      currentUserId,
    });
    const byId = new Map(joinedMembers.map((member) => [member.userId, member.displayName]));
    return ids.map((userId) => ({
      userId,
      label: byId.get(userId)?.trim() || getMxIdLocalPart(userId) || userId,
    }));
  }, [roomMemberIds, configuredAgents, currentUserId, joinedMembers]);

  const selectedAgentId = selectedAgentByRoom[roomId];
  useEffect(() => {
    setLiveVoiceSelectedAgent(roomId, selectedAgentId);
  }, [roomId, selectedAgentId]);
  const voiceMentionUserIds = useMemo(
    () =>
      resolveVoiceMentionUserIds({
        isDirect,
        roomMemberIds,
        agentUserIds: configuredAgents,
        currentUserId,
        selectedAgentId,
      }),
    [isDirect, roomMemberIds, configuredAgents, currentUserId, selectedAgentId]
  );

  const mentionTargetLabel = useMemo(() => {
    const targetId = voiceMentionUserIds[0];
    if (!targetId) return undefined;
    return (
      roomAgents.find((agent) => agent.userId === targetId)?.label ??
      getMxIdLocalPart(targetId) ??
      targetId
    );
  }, [voiceMentionUserIds, roomAgents]);

  const handsFreeEnabled = Boolean(handsFreeByRoom[roomId]?.enabled);

  const toggleHandsFree = useCallback(
    (enabled: boolean) => {
      const nextState = nativeAudioController.setRoomHandsFree(roomId, enabled);
      setHandsFreeByRoom((current) => ({
        ...current,
        [roomId]: nextState,
      }));
    },
    [roomId, setHandsFreeByRoom]
  );

  const selectVoiceAgent = useCallback(
    (userId: string) => {
      setSelectedAgentByRoom((current) => ({
        ...current,
        [roomId]: userId,
      }));
    },
    [roomId, setSelectedAgentByRoom]
  );

  const cancelRecording = useCallback(() => {
    recorderRef.current?.cancel();
    recorderRef.current = null;
    setRecording(false);
    setSendingVoice(false);
    setElapsedMs(0);
    setLevels([]);
  }, []);

  // Cancel any in-progress recording when switching rooms or unmounting.
  useEffect(() => () => cancelRecording(), [roomId, cancelRecording]);

  const sendRecording = useCallback(async () => {
    const active = recorderRef.current;
    if (!active || sendingVoice) return;
    recorderRef.current = null;
    setSendingVoice(true);
    onError(undefined);
    try {
      const [clip, resolvedMemberIds] = await Promise.all([
        active.stopAndFinalize(),
        !isDirect && configuredAgents.length > 0 && membersLoadPromiseRef.current
          ? membersLoadPromiseRef.current
          : Promise.resolve(joinedMembersRef.current.map((member) => member.userId)),
      ]);
      const mentionUserIds = resolveVoiceMentionUserIds({
        isDirect,
        roomMemberIds: resolvedMemberIds,
        agentUserIds: configuredAgents,
        currentUserId,
        selectedAgentId,
      });
      const transactionId = `synara-voice-${crypto.randomUUID()}`;
      const owner = await sendComposerAttachmentWithNativeOwner({
        roomId,
        file: {
          filename: clip.filename,
          mimeType: clip.mimeType,
          bytes: clip.bytes,
        },
        transactionId,
        mentionUserIds: mentionUserIds.length > 0 ? mentionUserIds : undefined,
        replyTo: replyRelation.replyTo,
        threadRoot: replyRelation.threadRoot,
        voice: {
          durationMs: clip.durationMs,
          waveform: clip.waveform,
        },
      });
      if (owner === 'legacy') {
        throw new Error('Sign in with a native desktop session to send voice messages.');
      }
      requestRoomLatestAfterSend(roomId, replyRelation.threadRoot);
      await clearReplyDraftAfterSend(replyRelation.draftRevision, () => {
        onError('Voice message sent, but the reply state could not be cleared.');
      });
    } catch (error) {
      const message =
        error instanceof Error && error.message
          ? error.message
          : typeof error === 'string' && error
            ? error
            : 'Could not send the voice message.';
      onError(message);
    } finally {
      setRecording(false);
      setSendingVoice(false);
      setElapsedMs(0);
      setLevels([]);
    }
  }, [
    clearReplyDraftAfterSend,
    configuredAgents,
    currentUserId,
    isDirect,
    onError,
    replyRelation.draftRevision,
    replyRelation.replyTo,
    replyRelation.threadRoot,
    roomId,
    selectedAgentId,
    sendingVoice,
  ]);

  const sendRecordingRef = useRef(sendRecording);
  sendRecordingRef.current = sendRecording;

  const startRecording = useCallback(async () => {
    if (recording || sendingVoice) return;
    if (!nativeReady) {
      onError('Voice messages require an active desktop session.');
      return;
    }
    const desktop = isSynaraDesktop();
    if (!desktop && !voiceRecordingSupported()) {
      onError('Microphone recording is not available on this platform.');
      return;
    }
    onError(undefined);
    try {
      const callbacks = {
        onLevel: (level: number, ms: number) => {
          setElapsedMs(ms);
          setLevels((prev) => {
            const next = prev.length >= 24 ? prev.slice(prev.length - 23) : prev;
            return [...next, level];
          });
        },
        onMaxDuration: () => {
          void sendRecordingRef.current();
        },
      };
      const active = desktop
        ? await startNativeDesktopVoiceRecording(callbacks)
        : await startVoiceRecording(callbacks);
      recorderRef.current = active;
      setElapsedMs(0);
      setLevels([]);
      setRecording(true);
    } catch (error) {
      const message =
        error instanceof Error && error.name === 'NotAllowedError'
          ? 'Microphone access was denied. Check your system audio permissions.'
          : error instanceof Error && error.message
            ? error.message
            : typeof error === 'string' && error
              ? error
              : 'Could not start microphone recording.';
      onError(message);
    }
  }, [nativeReady, onError, recording, sendingVoice]);

  // Escape discards an active recording cleanly.
  useEffect(() => {
    if (!recording) return undefined;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !sendingVoice) {
        event.preventDefault();
        cancelRecording();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [recording, sendingVoice, cancelRecording]);

  const sendVoiceModeCommand = useCallback(
    async (mode: HermesVoiceMode) => {
      if (sendingMode) return;
      setSendingMode(mode);
      onError(undefined);
      try {
        const owner = await sendPlainTextWithNativeOwner({
          roomId,
          body: hermesVoiceModeCommand(mode),
          msgType: MsgType.Text,
          mentionUserIds: voiceMentionUserIds.length > 0 ? voiceMentionUserIds : undefined,
        });
        if (owner === 'legacy') {
          throw new Error('Sign in with a native desktop session to change voice mode.');
        }
        requestRoomLatestAfterSend(roomId);
      } catch (error) {
        onError(
          error instanceof Error && error.message
            ? error.message
            : 'Could not send voice mode command.'
        );
      } finally {
        setSendingMode(undefined);
      }
    },
    [onError, roomId, sendingMode, voiceMentionUserIds]
  );

  return {
    recording,
    sendingVoice,
    elapsedMs,
    levels,
    mentionTargetLabel,
    handsFreeEnabled,
    toggleHandsFree,
    roomAgents,
    selectedAgentId,
    selectVoiceAgent,
    sendingMode,
    startRecording,
    cancelRecording,
    sendRecording,
    sendVoiceModeCommand,
  };
}
