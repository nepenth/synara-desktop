import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useAtom } from 'jotai';
import { readRoomMembersWithNativeOwner } from '../../hooks/nativeRoomMembersOwner';
import { getMxIdLocalPart } from '../../utils/matrix';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { getSafeMyUserId } from '../../state/nativeIdentity';
import { MsgType } from '../../utils/messageContent';
import {
  loadAgentNotificationPreferences,
  subscribeAgentNotificationPreferences,
} from '../settings/notifications/nativeAgentNotificationPreferences';
import { requestRoomLatestAfterSend } from './nativeTimelineNavigation';
import { sendComposerAttachmentWithNativeOwner } from './nativeSendAttachment';
import { sendPlainTextWithNativeOwner } from './nativeSendText';
import {
  getRoomAgentUserIds,
  resolveVoiceMentionUserIds,
  startVoiceRecording,
  voiceRecordingSupported,
  type ActiveVoiceRecorder,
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
  // auto-mention the room's active agent on outbound voice notes.
  useEffect(() => {
    if (!isSynaraDesktop() || isDirect || configuredAgents.length === 0) {
      setJoinedMembers([]);
      return undefined;
    }
    let cancelled = false;
    void readRoomMembersWithNativeOwner(roomId, true)
      .then((members) => {
        if (cancelled || !members) return;
        setJoinedMembers(
          members
            .filter((member) => member.membership === 'join' || member.membership === 'invite')
            .map((member) => ({
              userId: member.userId,
              displayName: member.displayName ?? null,
            }))
        );
      })
      .catch(() => {
        if (!cancelled) setJoinedMembers([]);
      });
    return () => {
      cancelled = true;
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
      setHandsFreeByRoom((current) => ({
        ...current,
        [roomId]: {
          enabled,
          enabledAtMs: enabled ? Date.now() : (current[roomId]?.enabledAtMs ?? Date.now()),
        },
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
      const clip = await active.stopAndFinalize();
      const transactionId = `synara-voice-${crypto.randomUUID()}`;
      const owner = await sendComposerAttachmentWithNativeOwner({
        roomId,
        file: {
          filename: clip.filename,
          mimeType: clip.mimeType,
          bytes: clip.bytes,
        },
        transactionId,
        mentionUserIds: voiceMentionUserIds.length > 0 ? voiceMentionUserIds : undefined,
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
    onError,
    replyRelation.draftRevision,
    replyRelation.replyTo,
    replyRelation.threadRoot,
    roomId,
    sendingVoice,
    voiceMentionUserIds,
  ]);

  const sendRecordingRef = useRef(sendRecording);
  sendRecordingRef.current = sendRecording;

  const startRecording = useCallback(async () => {
    if (recording || sendingVoice) return;
    if (!nativeReady) {
      onError('Voice messages require an active desktop session.');
      return;
    }
    if (!voiceRecordingSupported()) {
      onError('Microphone recording is not available on this platform.');
      return;
    }
    onError(undefined);
    try {
      if (isSynaraDesktop()) {
        const perm = await invokeDesktopWithAvailability<string>(
          'desktop_request_microphone_permission'
        );
        if (perm.available && perm.value === 'denied') {
          onError(
            'Microphone access is denied. Allow Synara in System Settings → Privacy & Security → Microphone.'
          );
          return;
        }
      }
      const active = await startVoiceRecording({
        onLevel: (level, ms) => {
          setElapsedMs(ms);
          setLevels((prev) => {
            const next = prev.length >= 24 ? prev.slice(prev.length - 23) : prev;
            return [...next, level];
          });
        },
        onMaxDuration: () => {
          void sendRecordingRef.current();
        },
      });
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
