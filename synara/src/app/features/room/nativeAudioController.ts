import { useSyncExternalStore } from 'react';

export const AUDIO_PLAYBACK_SPEEDS = [1, 1.25, 1.5] as const;

export type AudioPlaybackTarget = {
  handleId: string;
  src: string;
  roomId?: string;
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
  resetForTests: () => void;
};

function defaultCreateAudioElement(): AudioElementLike | null {
  if (typeof Audio === 'undefined') return null;
  const element = new Audio();
  element.preload = 'metadata';
  return element;
}

/**
 * Room/app-level audio playback coordinator for desktop, mirroring iOS
 * `RoomVoiceCoordinator`.
 *
 * Owns a single off-DOM `HTMLAudioElement` decoupled from virtualized timeline
 * rows so scrolling a playing voice note out of the virtualizer window never
 * stops playback.
 */
export function createNativeAudioController(
  createAudio: () => AudioElementLike | null = defaultCreateAudioElement
): NativeAudioController {
  let audio: AudioElementLike | null = null;
  let activeTarget: AudioPlaybackTarget | undefined;
  let playing = false;
  let currentTimeSec = 0;
  let speedIndex = 0;
  let loadedDurationByHandle: Record<string, number> = {};
  let errorHandleIds = new Set<string>();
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
      playbackRate: AUDIO_PLAYBACK_SPEEDS[speedIndex] ?? 1,
      errorHandleIds,
    };
  }

  function emit(): void {
    cachedSnapshot = buildSnapshot();
    listeners.forEach((listener) => listener());
  }

  function ensureAudioElement(): AudioElementLike | null {
    if (audio) return audio;
    const created = createAudio();
    if (!created) return null;
    audio = created;

    created.addEventListener('loadedmetadata', () => {
      const handleId = activeTarget?.handleId;
      if (handleId && Number.isFinite(created.duration) && created.duration > 0) {
        loadedDurationByHandle = {
          ...loadedDurationByHandle,
          [handleId]: created.duration,
        };
        emit();
      }
    });

    created.addEventListener('timeupdate', () => {
      if (!activeTarget) return;
      currentTimeSec = created.currentTime || 0;
      emit();
    });

    created.addEventListener('play', () => {
      playing = true;
      emit();
    });

    created.addEventListener('pause', () => {
      playing = false;
      emit();
    });

    created.addEventListener('ended', () => {
      playing = false;
      currentTimeSec = 0;
      activeTarget = undefined;
      emit();
    });

    created.addEventListener('error', () => {
      const failedTarget = activeTarget;
      playing = false;
      if (failedTarget) {
        errorHandleIds = new Set(errorHandleIds);
        errorHandleIds.add(failedTarget.handleId);
      }
      activeTarget = undefined;
      emit();
    });

    return created;
  }

  function startTarget(target: AudioPlaybackTarget): void {
    const el = ensureAudioElement();
    if (!el) return;
    const prevHandleId = activeTarget?.handleId;
    if (prevHandleId && prevHandleId !== target.handleId && !el.paused) {
      el.pause();
    }
    activeTarget = target;
    if (errorHandleIds.has(target.handleId)) {
      errorHandleIds = new Set(errorHandleIds);
      errorHandleIds.delete(target.handleId);
    }
    if (el.src !== target.src) {
      el.src = target.src;
      currentTimeSec = 0;
    }
    el.playbackRate = AUDIO_PLAYBACK_SPEEDS[speedIndex] ?? 1;
    emit();
    const playPromise = el.play();
    if (playPromise && typeof playPromise.catch === 'function') {
      playPromise.catch(() => {
        if (activeTarget?.handleId !== target.handleId) return;
        playing = false;
        errorHandleIds = new Set(errorHandleIds);
        errorHandleIds.add(target.handleId);
        activeTarget = undefined;
        emit();
      });
    }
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
      const el = ensureAudioElement();
      if (!el) return;
      if (activeTarget?.handleId === target.handleId) {
        if (!el.paused) {
          el.pause();
          playing = false;
          emit();
          return;
        }
        el.playbackRate = AUDIO_PLAYBACK_SPEEDS[speedIndex] ?? 1;
        const playPromise = el.play();
        if (playPromise && typeof playPromise.catch === 'function') {
          playPromise.catch(() => {
            if (activeTarget?.handleId !== target.handleId) return;
            playing = false;
            errorHandleIds = new Set(errorHandleIds);
            errorHandleIds.add(target.handleId);
            emit();
          });
        }
        return;
      }
      startTarget(target);
    },

    pauseActive: () => {
      if (audio && !audio.paused) {
        audio.pause();
      }
      if (playing) {
        playing = false;
        emit();
      }
    },

    seek: (target, fraction, fallbackDurationMs) => {
      const el = ensureAudioElement();
      if (!el) return;
      const clamped = Math.min(1, Math.max(0, fraction));
      const knownDurationSec =
        (activeTarget?.handleId === target.handleId &&
        Number.isFinite(el.duration) &&
        el.duration > 0
          ? el.duration
          : loadedDurationByHandle[target.handleId]) ??
        (fallbackDurationMs && fallbackDurationMs > 0 ? fallbackDurationMs / 1000 : 0);
      if (!(knownDurationSec > 0)) return;
      if (activeTarget?.handleId !== target.handleId) {
        if (!el.paused) el.pause();
        activeTarget = target;
        if (el.src !== target.src) {
          el.src = target.src;
        }
        playing = false;
      }
      const nextTime = clamped * knownDurationSec;
      el.currentTime = nextTime;
      currentTimeSec = nextTime;
      emit();
    },

    cycleSpeed: () => {
      speedIndex = (speedIndex + 1) % AUDIO_PLAYBACK_SPEEDS.length;
      if (audio) {
        audio.playbackRate = AUDIO_PLAYBACK_SPEEDS[speedIndex] ?? 1;
      }
      emit();
    },

    resetForTests: () => {
      if (audio && !audio.paused) audio.pause();
      audio = null;
      activeTarget = undefined;
      playing = false;
      currentTimeSec = 0;
      speedIndex = 0;
      loadedDurationByHandle = {};
      errorHandleIds = new Set<string>();
      emit();
    },
  };
}

export const nativeAudioController: NativeAudioController = createNativeAudioController();

export function useNativeAudioController(): NativeAudioControllerSnapshot {
  return useSyncExternalStore(
    nativeAudioController.subscribe,
    nativeAudioController.getSnapshot,
    nativeAudioController.getSnapshot
  );
}
