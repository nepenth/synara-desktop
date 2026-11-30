import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { DesktopInvokeResult } from '../../utils/desktop';
import {
  getCachedAccountData,
  loadAllNativeAccountData,
  loadNativeAccountData,
  refreshTrackedAccountData,
  setNativeAccountData,
  setNativeAccountDataInvokeForTests,
  watchRoomAccountData,
} from '../nativeAccountData';
import { getAccountData } from '../../utils/room';
import { AccountDataEvent } from '../../../types/matrix/accountData';
import { nextRecentEmoji } from '../../plugins/recent-emoji';
import { makeSynaraSpacesContent } from '../../hooks/useSidebarItems';

const ok = (value: unknown): DesktopInvokeResult<unknown> => ({ available: true, value });

const store = () => {
  const data = new Map<string, Record<string, unknown>>();
  const writes: Array<Record<string, unknown> | undefined> = [];
  const reads: string[] = [];
  setNativeAccountDataInvokeForTests(async (command, args) => {
    const key = `${(args?.roomId as string) ?? ''}|${args?.eventType as string}`;
    if (command === 'matrix_account_data_get') {
      reads.push(key);
      return ok({ eventType: args?.eventType, content: data.get(key) ?? null });
    }
    if (command === 'matrix_account_data_set') {
      writes.push(args);
      data.set(key, args?.content as Record<string, unknown>);
      return ok({ eventType: args?.eventType, content: args?.content });
    }
    if (command === 'matrix_account_data_types') {
      const prefix = `${(args?.roomId as string) ?? ''}|`;
      return ok({
        types: [...data.keys()]
          .filter((k) => k.startsWith(prefix))
          .map((k) => k.slice(prefix.length)),
      });
    }
    return { available: false };
  });
  return { data, writes, reads };
};

/** One account-data wake: every tracked type is re-read; returns the reads it made. */
const wake = async (reads: string[]): Promise<string[]> => {
  const before = reads.length;
  refreshTrackedAccountData();
  await new Promise((resolve) => {
    setTimeout(resolve, 0);
  });
  return reads.slice(before).sort();
};

test('getAccountData starts a load, then returns cached content as an event reading', async () => {
  const { data } = store();
  data.set('|in.synara.spaces', { sidebar: ['!s:x'] });
  assert.equal(getAccountData(AccountDataEvent.SynaraSpaces), undefined);
  await loadNativeAccountData(AccountDataEvent.SynaraSpaces);
  const reading = getAccountData(AccountDataEvent.SynaraSpaces);
  assert.equal(reading?.getType(), 'in.synara.spaces');
  assert.deepEqual(reading?.getContent(), { sidebar: ['!s:x'] });
});

test('writes update the cache at once and keep unrelated keys of the object', async () => {
  const { writes } = store();
  await setNativeAccountData(AccountDataEvent.SynaraSpaces, { shortcut: ['!old:x'], extra: 1 });
  const content = makeSynaraSpacesContent(['!a:x']);
  assert.deepEqual(content, { shortcut: ['!old:x'], extra: 1, sidebar: ['!a:x'] });
  await setNativeAccountData(AccountDataEvent.SynaraSpaces, content);
  assert.deepEqual(getCachedAccountData(AccountDataEvent.SynaraSpaces), content);
  assert.equal(writes.length, 2);
});

test('room account data is listed and loaded per room', async () => {
  const { data } = store();
  data.set('!r:x|org.example.pref', { color: 'blue' });
  data.set('|org.example.global', { on: true });
  const roomData = await loadAllNativeAccountData('!r:x');
  assert.deepEqual([...roomData.entries()], [['org.example.pref', { color: 'blue' }]]);
});

test('recent emoji moves a used emoji to the front, counts it and drops malformed entries', () => {
  assert.deepEqual(nextRecentEmoji(undefined, '😀'), [['😀', 1]]);
  assert.deepEqual(nextRecentEmoji([['👍', 3], ['😀', 2], ['bad']], '😀'), [
    ['😀', 3],
    ['👍', 3],
  ]);
  const many = Array.from({ length: 120 }, (_, i) => [`e${i}`, 1]);
  assert.equal(nextRecentEmoji(many, 'new').length, 100);
  // U+2764 U+FE0F stored (emojibase 17), bare U+2764 used (emojibase 18):
  // one entry, stored spelling kept.
  assert.deepEqual(
    nextRecentEmoji(
      [
        ['👍', 5],
        ['\u2764\uFE0F', 2],
      ],
      '\u2764'
    ),
    [
      ['\u2764\uFE0F', 3],
      ['👍', 5],
    ]
  );
});

test('a wake re-reads global types for good, and a room only while it is watched', async () => {
  const { data, reads } = store();
  data.set('|in.synara.spaces', { sidebar: [] });
  data.set('!r:x|org.example.pref', { color: 'blue' });
  data.set('!r:x|org.example.other', { on: true });
  data.set('!q:x|org.example.pref', { color: 'red' });
  await loadNativeAccountData(AccountDataEvent.SynaraSpaces);

  // Developer Tools open on !r:x: its types are read on every wake.
  const release = watchRoomAccountData('!r:x');
  await loadAllNativeAccountData('!r:x');
  assert.deepEqual(await wake(reads), [
    '!r:x|org.example.other',
    '!r:x|org.example.pref',
    '|in.synara.spaces',
  ]);

  // A second view of the same room, then the first closes: still watched.
  const releaseSecond = watchRoomAccountData('!r:x');
  release();
  release();
  assert.equal((await wake(reads)).length, 3);

  // Closed: the room's types are no longer read; the global type still is.
  releaseSecond();
  assert.deepEqual(await wake(reads), ['|in.synara.spaces']);
  // The last content stays readable.
  assert.deepEqual(getCachedAccountData('org.example.pref', '!r:x'), { color: 'blue' });

  // A room nothing watches is read when asked for and not again on wakes.
  await loadAllNativeAccountData('!q:x');
  await setNativeAccountData('org.example.pref', { color: 'green' }, '!q:x');
  assert.deepEqual(await wake(reads), ['|in.synara.spaces']);

  // Opening it again reads it afresh and tracks it again.
  const reopened = watchRoomAccountData('!r:x');
  data.set('!r:x|org.example.pref', { color: 'teal' });
  const reloaded = await loadAllNativeAccountData('!r:x');
  assert.deepEqual(reloaded.get('org.example.pref'), { color: 'teal' });
  assert.equal((await wake(reads)).length, 3);
  reopened();
});
