import React, { useEffect, useSyncExternalStore } from 'react';
import { isSynaraDesktop } from '../../utils/desktop';
import { GeneralLiveVoiceModal } from './GeneralLiveVoiceModal';
import { showToast } from '../../components/toast';
import { subscribeNativeAccountData, getCachedAccountData } from '../../native/nativeAccountData';
import { readRoomMembersWithNativeOwner } from '../../hooks/nativeRoomMembersOwner';
import { loadAgentNotificationPreferences } from '../settings/notifications/nativeAgentNotificationPreferences';
import { getSafeMyUserId } from '../../state/nativeIdentity';
import { sendPlainTextWithNativeOwner } from './nativeSendText';
import { resolveVoiceMentionUserIds } from './voiceRecorder';
import { nativeAudioController } from './nativeAudioController';
import {
  configureLiveVoice,
  formatDelegationMatrixMessage,
  getLiveVoiceStatus,
  listenLiveVoiceDelegate,
  listenLiveVoiceLevel,
  listenLiveVoiceSettingsUpdated,
  listenLiveVoiceState,
  LIVE_VOICE_ACCOUNT_DATA_TYPE,
  loadSyncedLiveVoiceSettings,
  parseSyncedLiveVoiceSettings,
  syncLiveVoiceToken,
  type DesktopLiveVoiceStatus,
} from './liveVoiceBridge';

type StoreSnapshot = {
  status: DesktopLiveVoiceStatus | null;
  level: number;
  playbackActive: boolean;
};

let snapshot: StoreSnapshot = {
  status: null,
  level: 0,
  playbackActive: false,
};

let generalVoiceOpen = false;
const generalVoiceListeners = new Set<() => void>();

let mountedRoomVoiceBars = 0;
const mountedRoomBarListeners = new Set<() => void>();

export function registerMountedRoomVoiceBar(): () => void {
  mountedRoomVoiceBars += 1;
  mountedRoomBarListeners.forEach((fn) => fn());
  return () => {
    mountedRoomVoiceBars = Math.max(0, mountedRoomVoiceBars - 1);
    mountedRoomBarListeners.forEach((fn) => fn());
  };
}

export function useHasMountedRoomVoiceBar(): boolean {
  return useSyncExternalStore(
    (cb) => {
      mountedRoomBarListeners.add(cb);
      return () => mountedRoomBarListeners.delete(cb);
    },
    () => mountedRoomVoiceBars > 0,
    () => false
  );
}

export function openGeneralLiveVoice(): void {
  if (generalVoiceOpen) return;
  generalVoiceOpen = true;
  generalVoiceListeners.forEach((fn) => fn());
}

export function closeGeneralLiveVoice(): void {
  if (!generalVoiceOpen) return;
  generalVoiceOpen = false;
  generalVoiceListeners.forEach((fn) => fn());
}

export function useGeneralLiveVoiceOpen(): boolean {
  return useSyncExternalStore(
    (cb) => {
      generalVoiceListeners.add(cb);
      return () => generalVoiceListeners.delete(cb);
    },
    () => generalVoiceOpen,
    () => false
  );
}

const activeThreadRootByRoom = new Map<string, string | undefined>();
const selectedAgentByRoom = new Map<string, string | undefined>();
const listeners = new Set<() => void>();

function notify() {
  listeners.forEach((fn) => fn());
}

export function setLiveVoiceActiveThreadRoot(roomId: string, threadRoot: string | undefined): void {
  if (threadRoot) {
    activeThreadRootByRoom.set(roomId, threadRoot);
  } else {
    activeThreadRootByRoom.delete(roomId);
  }
}

export function setLiveVoiceSelectedAgent(roomId: string, agentUserId: string | undefined): void {
  if (agentUserId) {
    selectedAgentByRoom.set(roomId, agentUserId);
  } else {
    selectedAgentByRoom.delete(roomId);
  }
}

export function updateLiveVoiceStatusSnapshot(next: DesktopLiveVoiceStatus | null): void {
  snapshot = {
    ...snapshot,
    status: next,
    playbackActive: next?.playbackActive ?? false,
    level: next?.state === 'live' ? snapshot.level : 0,
  };
  notify();
}

export function useLiveVoiceSnapshot(): StoreSnapshot {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    () => snapshot,
    () => snapshot
  );
}

export function useIsLiveVoiceConfigured(): boolean {
  const { status } = useLiveVoiceSnapshot();
  return Boolean(isSynaraDesktop() && status?.configured);
}

/**
 * App-level Live Voice coordinator mounted once inside `ClientRoot`.
 *
 * - Hydrates native Rust Live Voice config from Matrix account data (`in.synara.live_voice`)
 *   and re-syncs whenever another device updates it (never touching device-local keyring tokens).
 * - Owns the `synara://live-voice-delegate` listener so switching rooms never drops
 *   an in-flight voice delegation.
 * - Resolves group-room agent `@mention`s (e.g. 3-member rooms with a silent alert bot)
 *   and pins delegations to the active thread root when in a thread.
 * - Pauses MSC3245 hands-free audio playback whenever a Live Voice session is live.
 */
export function LiveVoiceController() {
  useEffect(() => {
    if (!isSynaraDesktop()) return undefined;
    let disposed = false;

    const hydrateFromAccountData = async () => {
      try {
        const synced = await loadSyncedLiveVoiceSettings();
        if (disposed) return;
        const next = await configureLiveVoice({
          protocol: synced.protocol,
          endpointUrl: synced.endpointUrl,
          model: synced.model,
          voice: synced.voice,
          pttMode: synced.pttMode,
          autoSpeakAgentReplies: synced.autoSpeakAgentReplies,
          roomReplyDetail: synced.roomReplyDetail,
          roomInstructions: synced.roomInstructions,
        });
        if (!disposed && next) {
          updateLiveVoiceStatusSnapshot(next);
        }
        const afterTokenSync = await syncLiveVoiceToken().catch(() => null);
        if (!disposed && afterTokenSync) {
          updateLiveVoiceStatusSnapshot(afterTokenSync);
        }
      } catch {
        const current = await getLiveVoiceStatus().catch(() => null);
        if (!disposed && current) {
          updateLiveVoiceStatusSnapshot(current);
        }
      }
    };

    void hydrateFromAccountData();

    const unsubAccountData = subscribeNativeAccountData(() => {
      const cached = getCachedAccountData(LIVE_VOICE_ACCOUNT_DATA_TYPE);
      if (cached === undefined) return;
      const synced = parseSyncedLiveVoiceSettings(cached);
      void configureLiveVoice({
        protocol: synced.protocol,
        endpointUrl: synced.endpointUrl,
        model: synced.model,
        voice: synced.voice,
        pttMode: synced.pttMode,
        autoSpeakAgentReplies: synced.autoSpeakAgentReplies,
        roomReplyDetail: synced.roomReplyDetail,
        roomInstructions: synced.roomInstructions,
      })
        .then((next) => {
          if (!disposed && next) {
            updateLiveVoiceStatusSnapshot(next);
          }
        })
        .catch(() => {});
    });

    const cleanups: Array<() => void> = [];
    void Promise.all([
      listenLiveVoiceSettingsUpdated(() => {
        if (!disposed) void hydrateFromAccountData();
      }),
      listenLiveVoiceState((next) => {
        if (disposed) return;
        if (next.state === 'live' || next.state === 'connecting') {
          nativeAudioController.pauseActive();
        }
        updateLiveVoiceStatusSnapshot(next);
      }),
      listenLiveVoiceLevel((evt) => {
        if (disposed) return;
        const clamped = Math.min(1, Math.max(0, evt.level));
        if (
          Math.abs(clamped - snapshot.level) >= 0.01 ||
          evt.playbackActive !== snapshot.playbackActive
        ) {
          snapshot = {
            ...snapshot,
            level: clamped,
            playbackActive: evt.playbackActive,
          };
          notify();
        }
      }),
      listenLiveVoiceDelegate((evt) => {
        if (disposed) return;
        const body = formatDelegationMatrixMessage(evt);
        if (!body) {
          showToast('Blocked unsafe voice command');
          return;
        }
        void (async () => {
          try {
            let mentionUserIds: string[] = [];
            if (evt.kind !== 'cancel') {
              const [prefs, members] = await Promise.all([
                loadAgentNotificationPreferences().catch(() => ({ agentUserIds: [] as string[] })),
                readRoomMembersWithNativeOwner(evt.roomId, true).catch(() => []),
              ]);
              const joinedIds = (members ?? [])
                .filter((m) => m.membership === 'join')
                .map((m) => m.userId);
              const isDirect = joinedIds.length > 0 && joinedIds.length <= 2;
              mentionUserIds = resolveVoiceMentionUserIds({
                isDirect,
                roomMemberIds: joinedIds,
                agentUserIds: prefs.agentUserIds,
                currentUserId: getSafeMyUserId(),
                selectedAgentId: selectedAgentByRoom.get(evt.roomId),
              });
            }
            const threadRoot = activeThreadRootByRoom.get(evt.roomId);
            await sendPlainTextWithNativeOwner({
              roomId: evt.roomId,
              body,
              mentionUserIds: mentionUserIds.length > 0 ? mentionUserIds : undefined,
              threadRoot,
            });
            showToast(
              evt.kind === 'cancel'
                ? 'Sent stop request to room'
                : 'Delegated voice request to room'
            );
          } catch {
            showToast('Failed to send delegated voice request', { tone: 'critical' });
          }
        })();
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
      unsubAccountData();
      cleanups.forEach((fn) => fn());
    };
  }, []);

  return <GeneralLiveVoiceModal />;
}
