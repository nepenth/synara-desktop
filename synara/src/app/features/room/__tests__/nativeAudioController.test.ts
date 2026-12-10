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
      return Promise.reject(new Error('Autoplay blocked'));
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
    // HTML5 `<audio>` fires `pause` right before `ended`.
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

test('nativeAudioController never loops when HTML5 audio fires pause before ended', async () => {
  const audio = new FakeAudioElement();
  const controller = createNativeAudioController(() => audio, new Set());
  const handsFree = controller.setRoomHandsFree('!room:example.org', true, () => 100_000);

  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'h1',
      src: 'synara-media://h1',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$e1:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 100_500,
    },
    handsFree
  );
  await Promise.resolve();

  assert.equal(audio.playCount, 1);
  assert.equal(controller.getSnapshot().playing, true);
  assert.equal(controller.getSnapshot().activeHandleId, 'h1');

  audio.finishNaturally();
  await Promise.resolve();

  assert.equal(audio.playCount, 1, 'finished voice clip must never restart on pause-before-ended');
  assert.equal(controller.getSnapshot().playing, false);
  assert.equal(controller.getSnapshot().activeHandleId, undefined);
});

test('nativeAudioController pauses in place without advancing to the next queued clip', async () => {
  const audio = new FakeAudioElement();
  const controller = createNativeAudioController(() => audio, new Set());
  const handsFree = controller.setRoomHandsFree('!room:example.org', true, () => 100_000);

  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'h1',
      src: 'synara-media://h1',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$e1:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 100_100,
    },
    handsFree
  );
  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'h2',
      src: 'synara-media://h2',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$e2:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 100_200,
    },
    handsFree
  );
  await Promise.resolve();

  assert.equal(controller.getSnapshot().activeHandleId, 'h1');
  assert.deepEqual(controller.getQueuedHandleIds('!room:example.org'), ['h2']);

  // User clicks Pause on h1 -> stays paused on h1 and does NOT start h2.
  controller.togglePlay({ handleId: 'h1', src: 'synara-media://h1', roomId: '!room:example.org' });
  await Promise.resolve();

  assert.equal(controller.getSnapshot().playing, false);
  assert.equal(controller.getSnapshot().activeHandleId, 'h1');
  assert.equal(audio.playCount, 1);
  assert.deepEqual(controller.getQueuedHandleIds('!room:example.org'), ['h2']);

  // Clicking Play resumes h1 cleanly.
  controller.togglePlay({ handleId: 'h1', src: 'synara-media://h1', roomId: '!room:example.org' });
  await Promise.resolve();
  assert.equal(controller.getSnapshot().playing, true);
  assert.equal(controller.getSnapshot().activeHandleId, 'h1');
  assert.equal(audio.playCount, 2);
});

test('nativeAudioController advances queue sequentially on natural end and surfaces autoplay rejection', async () => {
  const audio = new FakeAudioElement();
  const controller = createNativeAudioController(() => audio, new Set());
  const handsFree = controller.setRoomHandsFree('!room:example.org', true, () => 100_000);

  audio.rejectNextPlay = true;
  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'h1',
      src: 'synara-media://h1',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$e1:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 100_100,
    },
    handsFree
  );
  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'h2',
      src: 'synara-media://h2',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$e2:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 100_200,
    },
    handsFree
  );

  // Flush rejected promise microtask -> h1 records playbackError and advances to h2.
  await Promise.resolve();
  await Promise.resolve();

  assert.equal(controller.getSnapshot().errorHandleIds.has('h1'), true);
  assert.equal(controller.getSnapshot().activeHandleId, 'h2');
  assert.equal(controller.getSnapshot().playing, true);

  audio.finishNaturally();
  await Promise.resolve();
  assert.equal(controller.getSnapshot().activeHandleId, undefined);
  assert.equal(controller.getSnapshot().playing, false);
});

test('nativeAudioController anchors hands-free to observed server timestamps so client clock skew does not drop live replies', async () => {
  const audio = new FakeAudioElement();
  const controller = createNativeAudioController(() => audio, new Set());

  // Existing history observed while hands-free is OFF (homeserver clock = 50_000).
  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'old',
      src: 'synara-media://old',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$old:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 50_000,
    },
    undefined
  );

  // Client wall clock is 25 seconds ahead of the homeserver (75_000 vs 50_000).
  const handsFree = controller.setRoomHandsFree('!room:example.org', true, () => 75_000);
  assert.equal(handsFree.enabled, true);
  assert.equal(handsFree.enabledAtMs, 50_000);
  assert.equal(handsFree.strictAfterBaseline, true);

  // Re-evaluating the historical message never plays it.
  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'old',
      src: 'synara-media://old',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$old:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 50_000,
    },
    handsFree
  );
  assert.equal(audio.playCount, 0);

  // A live reply arrives at homeserver ts 52_000 (still 23s behind client Date.now()!) -> MUST auto-play.
  controller.enqueueHandsFreeIfEligible(
    {
      handleId: 'live',
      src: 'synara-media://live',
      roomId: '!room:example.org',
      isVoice: true,
      eventId: '$live:example.org',
      senderId: '@bot:example.org',
      currentUserId: '@me:example.org',
      originServerTs: 52_000,
    },
    handsFree
  );
  await Promise.resolve();
  assert.equal(audio.playCount, 1);
  assert.equal(controller.getSnapshot().activeHandleId, 'live');
});
