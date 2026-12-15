import assert from 'node:assert/strict';
import test from 'node:test';

import { createNativeAudioController, type AudioElementLike } from '../nativeAudioController';

class FakeAudioElement implements AudioElementLike {
  src = '';

  currentTime = 0;

  duration = 5;

  playbackRate = 1;

  paused = true;

  ended = false;

  playCount = 0;

  rejectNextPlay = false;

  private listeners = new Map<string, Set<() => void>>();

  play(): Promise<void> {
    this.playCount += 1;
    if (this.rejectNextPlay) {
      this.rejectNextPlay = false;
      return Promise.reject(new Error('Playback failed'));
    }
    this.paused = false;
    this.ended = false;
    this.dispatch('play');
    return Promise.resolve();
  }

  pause(): void {
    if (this.paused) return;
    this.paused = true;
    this.dispatch('pause');
  }

  finishNaturally(): void {
    this.paused = true;
    this.ended = true;
    this.dispatch('pause');
    this.dispatch('ended');
  }

  failPlayback(): void {
    this.paused = true;
    this.dispatch('error');
  }

  addEventListener(type: string, listener: () => void): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(listener);
  }

  removeEventListener(type: string, listener: () => void): void {
    this.listeners.get(type)?.delete(listener);
  }

  private dispatch(type: string): void {
    this.listeners.get(type)?.forEach((listener) => listener());
  }
}

test('nativeAudioController plays, pauses, seeks, cycles speed, and clears on natural end', async () => {
  const audio = new FakeAudioElement();
  const controller = createNativeAudioController(() => audio);

  controller.togglePlay({ handleId: 'h1', src: 'synara-media://h1', roomId: '!room:example.org' });
  await Promise.resolve();

  assert.equal(audio.playCount, 1);
  assert.equal(controller.getSnapshot().playing, true);
  assert.equal(controller.getSnapshot().activeHandleId, 'h1');

  controller.cycleSpeed();
  assert.equal(controller.getSnapshot().playbackRate, 1.25);
  assert.equal(audio.playbackRate, 1.25);

  controller.seek({ handleId: 'h1', src: 'synara-media://h1', roomId: '!room:example.org' }, 0.5);
  assert.equal(audio.currentTime, 2.5);

  controller.pauseActive();
  assert.equal(controller.getSnapshot().playing, false);

  audio.finishNaturally();
  assert.equal(controller.getSnapshot().activeHandleId, undefined);
});

test('nativeAudioController records error state when playback rejects', async () => {
  const audio = new FakeAudioElement();
  audio.rejectNextPlay = true;
  const controller = createNativeAudioController(() => audio);

  controller.togglePlay({ handleId: 'h1', src: 'synara-media://h1', roomId: '!room:example.org' });
  await Promise.resolve();
  await Promise.resolve();

  assert.equal(controller.getSnapshot().playing, false);
  assert.equal(controller.getSnapshot().errorHandleIds.has('h1'), true);
});
