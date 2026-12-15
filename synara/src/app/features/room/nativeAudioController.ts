import { useSyncExternalStore } from 'react';
import {
  sessionAutoPlayedVoiceEventIds,
  shouldAutoPlayVoiceMessage,
  type RoomHandsFreeVoiceState,
} from './voiceRoomState';

export const AUDIO_PLAYBACK_SPEEDS = [1, 1.25, 1.5] as const;

const HANDS_FREE_EMPTY_ROOM_GRACE_MS = 30_000;
const MAX_OBSERVED_EVENTS_PER_ROOM = 256;
const MAX_AUTO_PLAYED_IDS = 1_024;

export type AudioPlaybackTarget = {
  handleId: string;
  src: string;
  roomId?: string;
};

export type HandsFreeCandidate = AudioPlaybackTarget & {
  isVoice?: boolean;
  eventId?: string;
  senderId?: string;
  currentUserId?: string;
  originServerTs?: number;
};

export type AudioElementLike = {
  src: string;
  currentTime: number;
  readonly duration: number;
  playbackRate: number;
  readonly paused: boolean;
  readonly ended: boolean;
  play: () => Promise<void>;
  pause: () => void;
  addEventListener: (type: string, listener: () => void) => void;
  removeEventListener: (type: string, listener: () => void) => void;
};

export type NativeAudioControllerSnapshot = {
  activeHandleId?: string;
  activeRoomId?: string;
  playing: boolean;
  currentTimeSec: number;
  loadedDurationByHandle: Readonly<Record<string, number>>;
  speedIndex: number;
  playbackRate: number;
  errorHandleIds: ReadonlySet<string>;
};

export type NativeAudioController = {
  getSnapshot: () => NativeAudioControllerSnapshot;
  subscribe: (listener: () => void) => () => void;
  togglePlay: (target: AudioPlaybackTarget) => void;
  pauseActive: () => void;
  seek: (target: AudioPlaybackTarget, fraction: number, fallbackDurationMs?: number) => void;
  cycleSpeed: () => void;
  setRoomHandsFree: (
    roomId: string,
    enabled: boolean,
    now?: () => number
  ) => RoomHandsFreeVoiceState;
  noteObservedVoiceMessage: (
    roomId: string,
    eventId: string | undefined,
    originServerTs: number | undefined,
    isVoice: boolean | undefined
  ) => void;
  enqueueHandsFreeIfEligible: (
    candidate: HandsFreeCandidate,
    handsFree: RoomHandsFreeVoiceState | undefined
  ) => void;
  clearRoomQueue: (roomId: string) => void;
  getQueuedHandleIds: (roomId: string) => readonly string[];
  resetForTests: () => void;
};

function defaultCreateAudioElement(): AudioElementLike | null {
  if (typeof Audio === 'undefined') return null;
  const element = new Audio();
  element.preload = 'metadata';
  return element;
}

/**
 * Room/app-level audio playback and hands-free auto-play coordinator for
 * desktop, mirroring iOS `RoomVoiceCoordinator`.
 *
 * Owns a single off-DOM `HTMLAudioElement` decoupled from virtualized timeline
 * rows so scrolling a playing voice note out of the virtualizer window never
 * stops playback or wedges the hands-free queue.
 *
 * Queue semantics:
 * - Only natural `ended`, playback `error`, or a rejected `play()` advance the
 *   hands-free queue.
 * - Explicit user `pause` pauses the active clip in place without starting the
 *   next queued clip.
 * - Hands-free eligibility anchors to the room's latest observed homeserver
 *   `origin_server_ts` (and marks currently observed room voice events as seen)
 *   to avoid client/server clock skew.
 */
export function createNativeAudioController(
  createAudio: () => AudioElementLike | null = defaultCreateAudioElement,
  playedEventIds: Set<string> = sessionAutoPlayedVoiceEventIds
): NativeAudioController {
  let audio: AudioElementLike | null = null;
  let activeTarget: AudioPlaybackTarget | undefined;
  let activeIsHandsFree = false;
  let playing = false;
  let currentTimeSec = 0;
  let speedIndex = 0;
  let loadedDurationByHandle: Record<string, number> = {};
  let errorHandleIds = new Set<string>();
  const queueByRoom = new Map<string, AudioPlaybackTarget[]>();
  const latestObservedServerTsByRoom = new Map<string, number>();
  const observedVoiceEventIdsByRoom = new Map<string, Set<string>>();
  const listeners = new Set<() => void>();

  let cachedSnapshot: NativeAudioControllerSnapshot = buildSnapshot();

  function buildSnapshot(): NativeAudioControllerSnapshot {
    return {
      activeHandleId: activeTarget?.handleId,
      activeRoomId: activeTarget?.roomId,
      playing,
      currentTimeSec,
      loadedDurationByHandle,
      speedIndex,
      playbackRate: AUDIO_PLAYBACK_SPEEDS[speedIndex],
      errorHandleIds,
    };
  }

  function emit(): void {
    cachedSnapshot = buildSnapshot();
    listeners.forEach((listener) => listener());
  }

  function recordLoadedDuration(handleId: string, durationSec: number): void {
    if (!Number.isFinite(durationSec) || durationSec <= 0) return;
    if (loadedDurationByHandle[handleId] === durationSec) return;
    loadedDurationByHandle = { ...loadedDurationByHandle, [handleId]: durationSec };
  }

  function clearError(handleId: string): void {
    if (!errorHandleIds.has(handleId)) return;
    const next = new Set(errorHandleIds);
    next.delete(handleId);
    errorHandleIds = next;
  }

  function markError(handleId: string): void {
    if (errorHandleIds.has(handleId)) return;
    const next = new Set(errorHandleIds);
    next.add(handleId);
    errorHandleIds = next;
  }

  function onLoadedMetadata(): void {
    if (!audio || !activeTarget) return;
    recordLoadedDuration(activeTarget.handleId, audio.duration);
    emit();
  }

  function onTimeUpdate(): void {
    if (!audio || !activeTarget) return;
    currentTimeSec = audio.currentTime;
    emit();
  }

  function onPlay(): void {
    if (!activeTarget) return;
    playing = true;
    clearError(activeTarget.handleId);
    emit();
  }

  function onPause(): void {
    // Deliberately does NOT advance the hands-free queue: HTML5 fires `pause`
    // before `ended`, and user pauses should pause in place rather than skip
    // into the next queued voice note.
    if (!playing) return;
    playing = false;
    emit();
  }

  function onEnded(): void {
    const finishedRoomId = activeTarget?.roomId;
    const wasHandsFree = activeIsHandsFree;
    playing = false;
    currentTimeSec = 0;
    activeTarget = undefined;
    activeIsHandsFree = false;
    emit();
    if (wasHandsFree && finishedRoomId) {
      advanceRoomQueue(finishedRoomId);
    }
  }

  function onError(): void {
    const failedTarget = activeTarget;
    const wasHandsFree = activeIsHandsFree;
    playing = false;
    if (failedTarget) {
      markError(failedTarget.handleId);
    }
    activeTarget = undefined;
    activeIsHandsFree = false;
    emit();
    if (wasHandsFree && failedTarget?.roomId) {
      advanceRoomQueue(failedTarget.roomId);
    }
  }

  function ensureAudio(): AudioElementLike | null {
    if (audio) return audio;
    const created = createAudio();
    if (!created) return null;
    created.addEventListener('loadedmetadata', onLoadedMetadata);
    created.addEventListener('timeupdate', onTimeUpdate);
    created.addEventListener('play', onPlay);
    created.addEventListener('pause', onPause);
    created.addEventListener('ended', onEnded);
    created.addEventListener('error', onError);
    audio = created;
    return audio;
  }

  function startTarget(target: AudioPlaybackTarget, isHandsFree: boolean): void {
    const el = ensureAudio();
    if (!el) {
      markError(target.handleId);
      emit();
      return;
    }

    const isSameHandle = activeTarget?.handleId === target.handleId && el.src === target.src;
    if (!isSameHandle) {
      if (!el.paused) {
        el.pause();
      }
      el.src = target.src;
      el.currentTime = 0;
      currentTimeSec = 0;
    }

    activeTarget = target;
    activeIsHandsFree = isHandsFree;
    clearError(target.handleId);
    el.playbackRate = AUDIO_PLAYBACK_SPEEDS[speedIndex];
    emit();

    const startedHandleId = target.handleId;
    void el.play().catch(() => {
      if (activeTarget?.handleId !== startedHandleId) return;
      playing = false;
      markError(startedHandleId);
      const roomId = activeTarget.roomId;
      activeTarget = undefined;
      activeIsHandsFree = false;
      emit();
      if (isHandsFree && roomId) {
        advanceRoomQueue(roomId);
      }
    });
  }

  function advanceRoomQueue(roomId: string): void {
    const queue = queueByRoom.get(roomId);
    if (!queue || queue.length === 0) return;
    const next = queue.shift();
    if (queue.length === 0) {
      queueByRoom.delete(roomId);
    }
    if (!next) return;
    startTarget(next, true);
  }

  return {
    getSnapshot: () => cachedSnapshot,

    subscribe: (listener) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },

    togglePlay: (target) => {
      const el = ensureAudio();
      if (!el) {
        markError(target.handleId);
        emit();
        return;
      }

      if (activeTarget?.handleId === target.handleId) {
        if (playing) {
          // Pause in place; do NOT advance or start the next queued clip.
          activeIsHandsFree = false;
          el.pause();
          playing = false;
          emit();
          return;
        }
        // Resume paused clip.
        startTarget(target, false);
        return;
      }

      // User explicitly chose another clip: drop it from any pending room queue
      // so it isn't played a second time later.
      if (target.roomId) {
        const queue = queueByRoom.get(target.roomId);
        if (queue) {
          const filtered = queue.filter((item) => item.handleId !== target.handleId);
          if (filtered.length === 0) queueByRoom.delete(target.roomId);
          else queueByRoom.set(target.roomId, filtered);
        }
      }
      startTarget(target, false);
    },

    pauseActive: () => {
      if (audio && !audio.paused) {
        activeIsHandsFree = false;
        audio.pause();
        playing = false;
        emit();
      }
    },

    seek: (target, fraction, fallbackDurationMs) => {
      const clamped = Math.min(1, Math.max(0, fraction));
      const el = ensureAudio();
      if (!el) return;

      const knownDurationSec =
        activeTarget?.handleId === target.handleId &&
        Number.isFinite(el.duration) &&
        el.duration > 0
          ? el.duration
          : (loadedDurationByHandle[target.handleId] ??
            (fallbackDurationMs && fallbackDurationMs > 0 ? fallbackDurationMs / 1000 : 0));
      if (knownDurationSec <= 0) return;

      const nextTime = clamped * knownDurationSec;
      if (activeTarget?.handleId !== target.handleId) {
        if (!el.paused) {
          el.pause();
        }
        el.src = target.src;
        activeTarget = target;
        activeIsHandsFree = false;
        playing = false;
      }
      el.currentTime = nextTime;
      currentTimeSec = nextTime;
      emit();
    },

    cycleSpeed: () => {
      speedIndex = (speedIndex + 1) % AUDIO_PLAYBACK_SPEEDS.length;
      if (audio) {
        audio.playbackRate = AUDIO_PLAYBACK_SPEEDS[speedIndex];
      }
      emit();
    },

    noteObservedVoiceMessage: (roomId, eventId, originServerTs, isVoice) => {
      if (originServerTs !== undefined && Number.isFinite(originServerTs)) {
        const previous = latestObservedServerTsByRoom.get(roomId);
        if (previous === undefined || originServerTs > previous) {
          latestObservedServerTsByRoom.set(roomId, originServerTs);
        }
      }
      if (isVoice && eventId) {
        let observed = observedVoiceEventIdsByRoom.get(roomId);
        if (!observed) {
          observed = new Set<string>();
          observedVoiceEventIdsByRoom.set(roomId, observed);
        }
        if (observed.size >= MAX_OBSERVED_EVENTS_PER_ROOM) {
          observed.clear();
        }
        observed.add(eventId);
      }
    },

    setRoomHandsFree: (roomId, enabled, now = Date.now) => {
      if (!enabled) {
        queueByRoom.delete(roomId);
        if (activeIsHandsFree && activeTarget?.roomId === roomId) {
          audio?.pause();
          playing = false;
          activeTarget = undefined;
          activeIsHandsFree = false;
          currentTimeSec = 0;
          emit();
        }
        return { enabled: false, enabledAtMs: now() };
      }

      // Seed every voice event already observed in this room so historical
      // messages never auto-play, and anchor the baseline to the homeserver's
      // timestamp clock (eliminating client/server clock skew).
      const observed = observedVoiceEventIdsByRoom.get(roomId);
      if (observed) {
        observed.forEach((eventId) => playedEventIds.add(eventId));
      }
      const latestServerTs = latestObservedServerTsByRoom.get(roomId);
      if (latestServerTs !== undefined) {
        return {
          enabled: true,
          enabledAtMs: latestServerTs,
          strictAfterBaseline: true,
        };
      }
      return {
        enabled: true,
        enabledAtMs: now() - HANDS_FREE_EMPTY_ROOM_GRACE_MS,
        strictAfterBaseline: false,
      };
    },

    enqueueHandsFreeIfEligible: (candidate, handsFree) => {
      if (!candidate.roomId) return;
      const roomId = candidate.roomId;

      if (candidate.originServerTs !== undefined && Number.isFinite(candidate.originServerTs)) {
        const prev = latestObservedServerTsByRoom.get(roomId);
        if (prev === undefined || candidate.originServerTs > prev) {
          latestObservedServerTsByRoom.set(roomId, candidate.originServerTs);
        }
      }
      if (candidate.isVoice && candidate.eventId) {
        let observed = observedVoiceEventIdsByRoom.get(roomId);
        if (!observed) {
          observed = new Set<string>();
          observedVoiceEventIdsByRoom.set(roomId, observed);
        }
        if (observed.size >= MAX_OBSERVED_EVENTS_PER_ROOM) {
          observed.clear();
        }
        observed.add(candidate.eventId);
      }

      const eligible = shouldAutoPlayVoiceMessage({
        handsFree,
        isVoice: candidate.isVoice,
        eventId: candidate.eventId,
        senderId: candidate.senderId,
        currentUserId: candidate.currentUserId,
        originServerTs: candidate.originServerTs,
        playedEventIds,
      });
      if (!eligible || !candidate.eventId) return;

      if (playedEventIds.size >= MAX_AUTO_PLAYED_IDS) {
        playedEventIds.clear();
      }
      playedEventIds.add(candidate.eventId);

      const target: AudioPlaybackTarget = {
        handleId: candidate.handleId,
        src: candidate.src,
        roomId,
      };
      if (activeTarget?.handleId === target.handleId) return;

      const queue = queueByRoom.get(roomId) ?? [];
      if (queue.some((item) => item.handleId === target.handleId)) return;
      queue.push(target);
      queueByRoom.set(roomId, queue);

      // Start immediately only if nothing is currently playing.
      if (!playing && !activeTarget) {
        advanceRoomQueue(roomId);
      }
    },

    clearRoomQueue: (roomId) => {
      queueByRoom.delete(roomId);
    },

    getQueuedHandleIds: (roomId) => (queueByRoom.get(roomId) ?? []).map((item) => item.handleId),

    resetForTests: () => {
      if (audio) {
        audio.pause();
        audio.removeEventListener('loadedmetadata', onLoadedMetadata);
        audio.removeEventListener('timeupdate', onTimeUpdate);
        audio.removeEventListener('play', onPlay);
        audio.removeEventListener('pause', onPause);
        audio.removeEventListener('ended', onEnded);
        audio.removeEventListener('error', onError);
        audio = null;
      }
      activeTarget = undefined;
      activeIsHandsFree = false;
      playing = false;
      currentTimeSec = 0;
      speedIndex = 0;
      loadedDurationByHandle = {};
      errorHandleIds = new Set<string>();
      queueByRoom.clear();
      latestObservedServerTsByRoom.clear();
      observedVoiceEventIdsByRoom.clear();
      playedEventIds.clear();
      emit();
    },
  };
}

export const nativeAudioController = createNativeAudioController();

export function useNativeAudioController(): NativeAudioControllerSnapshot {
  return useSyncExternalStore(
    nativeAudioController.subscribe,
    nativeAudioController.getSnapshot,
    nativeAudioController.getSnapshot
  );
}
