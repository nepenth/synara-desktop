import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

import {
  estimateNativeTimelineRowSize,
  NATIVE_TIMELINE_DEFAULT_ROW_ESTIMATE_PX,
  NATIVE_TIMELINE_REACTION_STRIP_ESTIMATE_PX,
  NATIVE_TIMELINE_MEASURED_SIZE_CACHE_LIMIT,
  NATIVE_TIMELINE_VIEWPORT_RESTORE_TTL_MS,
  nativeFollowLiveAttemptKey,
  nativeFollowLiveTarget,
  nativeLiveReadAttemptKey,
  nativeLiveReadTarget,
  nativeTimelineMeasuredSize,
  nativeTimelineMeasuredSizeIdentity,
  nativeTimelineMeasuredSizeKey,
  nativeVisibleReadFrontier,
  latestNativeReadEventId,
  rememberNativeTimelineMeasuredSize,
  reservedNativeTimelineMediaSize,
  shouldRestoreNativeTimelineViewport,
  shouldShowJumpToLastRead,
  shouldShowJumpToLatest,
  liveTailRange,
} from '../nativeTimelineViewportPolicy';

test('restores at-bottom when the room has no unread', () => {
  assert.equal(
    shouldRestoreNativeTimelineViewport(
      { atBottom: true, liveTailEventId: '$tail:example.org' },
      { hasUnread: false, nowMs: 10_000 }
    ),
    true
  );
});

test('restores historical anchors only inside the TTL window', () => {
  const nowMs = 10_000 + NATIVE_TIMELINE_VIEWPORT_RESTORE_TTL_MS;
  assert.equal(
    shouldRestoreNativeTimelineViewport(
      {
        restoredAnchorEventId: '$anchor:example.org',
        updatedAtMs: nowMs - NATIVE_TIMELINE_VIEWPORT_RESTORE_TTL_MS,
      },
      { hasUnread: false, nowMs }
    ),
    true
  );
  assert.equal(
    shouldRestoreNativeTimelineViewport(
      {
        restoredAnchorEventId: '$anchor:example.org',
        updatedAtMs: nowMs - NATIVE_TIMELINE_VIEWPORT_RESTORE_TTL_MS - 1,
      },
      { hasUnread: false, nowMs }
    ),
    false
  );
});

test('unread blocks historical restore unless live-tail at-bottom still matches', () => {
  assert.equal(
    shouldRestoreNativeTimelineViewport(
      {
        restoredAnchorEventId: '$anchor:example.org',
        updatedAtMs: 10_000,
      },
      { hasUnread: true, nowMs: 10_000, currentLiveTailEventId: '$tail:example.org' }
    ),
    false
  );
  assert.equal(
    shouldRestoreNativeTimelineViewport(
      {
        atBottom: true,
        liveTailEventId: '$tail:example.org',
      },
      { hasUnread: true, nowMs: 10_000, currentLiveTailEventId: '$tail:example.org' }
    ),
    true
  );
});

test('jump to latest stays available until the live tail is the loaded window', () => {
  assert.equal(shouldShowJumpToLatest('unread', true), true);
  assert.equal(shouldShowJumpToLatest('focused', true), true);
  assert.equal(shouldShowJumpToLatest('restored', true), true);
  assert.equal(shouldShowJumpToLatest('thread', true), true);
  assert.equal(shouldShowJumpToLatest('live_bottom', false), true);
  assert.equal(shouldShowJumpToLatest('live_bottom', true), false);
  assert.equal(shouldShowJumpToLatest(undefined, false), true);
  assert.equal(shouldShowJumpToLatest(undefined, true), false);
});

test('jump-to-last-read is owned solely by the unplaced pending frontier', () => {
  assert.equal(shouldShowJumpToLastRead(undefined), false);
  assert.equal(shouldShowJumpToLastRead('$old:example.org'), true);
  // Malformed hints never render a control.
  assert.equal(shouldShowJumpToLastRead('not-an-event'), false);
});

test('jump-to-last-read visibility is not re-derived from receipts or the loaded window', () => {
  // The presenter owns the pending marker: Core reports it only when the room
  // has unread relative to the frontier, and the presenter clears it on
  // placement, explicit Jump to latest, or room change. Consulting receipt
  // state or loaded rows here regressed two guarded behaviours: the live-tail
  // auto receipt hid the action before the user saw the gap, and rows loading
  // off-screen were treated as "already there".
  const presenter = readFileSync(
    join(process.cwd(), 'src/app/features/room/NativeTimelinePresenter.tsx'),
    'utf8'
  );
  assert.match(presenter, /shouldShowJumpToLastRead\(pendingLastRead\)/);
  assert.doesNotMatch(presenter, /shouldShowJumpToLastRead\(\{/);
  assert.match(presenter, /setPendingLastRead\(undefined\)/);
  assert.match(
    presenter,
    /if \(missingLastRead\) setPendingLastRead\(selectedPosition\.anchor_event_id\)/
  );
});

const liveReadInput = {
  selectedRoomId: '!room:example.org',
  snapshotRoomId: '!room:example.org',
  documentActive: true,
  atLiveBottom: true,
  positionKind: 'live_bottom' as const,
  canMarkRead: true,
  latestVisibleEventId: '$tail:example.org',
  ownReadEventId: '$previous:example.org',
  isMarkedUnread: false,
};

test('live-tail read target keys work by visible event rather than snapshot revision', () => {
  assert.equal(nativeLiveReadTarget(liveReadInput), '$tail:example.org');
  assert.equal(nativeLiveReadTarget({ ...liveReadInput }), '$tail:example.org');
  assert.equal(
    nativeLiveReadTarget({ ...liveReadInput, ownReadEventId: '$tail:example.org' }),
    undefined
  );
});

test('live-tail read target rejects background, stale-room, and non-live views', () => {
  assert.equal(nativeLiveReadTarget({ ...liveReadInput, documentActive: false }), undefined);
  assert.equal(
    nativeLiveReadTarget({ ...liveReadInput, snapshotRoomId: '!old:example.org' }),
    undefined
  );
  assert.equal(nativeLiveReadTarget({ ...liveReadInput, atLiveBottom: false }), undefined);
  assert.equal(nativeLiveReadTarget({ ...liveReadInput, positionKind: 'focused' }), undefined);
  assert.equal(
    nativeLiveReadTarget({ ...liveReadInput, positionKind: 'thread' }),
    '$tail:example.org'
  );
});

test('hiding typing and read receipts still marks the visible tail read privately', () => {
  // The policy has no hide-activity input: Core sends only the fully-read
  // marker and a private receipt, so unread badges clear without telling
  // anyone else what was read (review D18).
  assert.equal(
    nativeLiveReadTarget({ ...liveReadInput, hideActivity: true } as typeof liveReadInput),
    '$tail:example.org'
  );
  const policy = readFileSync(
    join(process.cwd(), 'src/app/features/room/nativeTimelineViewportPolicy.ts'),
    'utf8'
  );
  assert.doesNotMatch(policy, /hideActivity/);
  const live = readFileSync(
    join(process.cwd(), '../crates/synara-core/src/app/timeline/live.rs'),
    'utf8'
  );
  // Hidden receipts are private; otherwise Core sends public `m.read` (S11).
  assert.match(
    live,
    /Receipts::new\(\)\.fully_read_marker\(Some\(event_id\.clone\(\)\)\);\s*if public_receipt \{\s*receipts\.public_read_receipt\(Some\(event_id\)\)\s*\} else \{\s*receipts\.private_read_receipt\(Some\(event_id\)\)/
  );
  const view = readFileSync(
    join(process.cwd(), 'src/app/features/room/nativeTimelineView.ts'),
    'utf8'
  );
  assert.match(view, /publicReceipt: readReceiptsArePublic\(\)/);
  const general = readFileSync(
    join(process.cwd(), 'src/app/features/settings/privacy/Privacy.tsx'),
    'utf8'
  );
  assert.match(general, /still marks rooms as read privately/);
});

test('explicit marked-unread state is cleared even when the receipt already covers the tail', () => {
  assert.equal(
    nativeLiveReadTarget({
      ...liveReadInput,
      ownReadEventId: '$tail:example.org',
      isMarkedUnread: true,
    }),
    '$tail:example.org'
  );
});

test('manual unread creates a new attempt identity on an already-covered tail', () => {
  assert.notEqual(
    nativeLiveReadAttemptKey('!room:example.org', '$tail:example.org', false),
    nativeLiveReadAttemptKey('!room:example.org', '$tail:example.org', true)
  );
});

test('hidden SDK-projected events still advance the exact read target', () => {
  const visibleMessage = '$message:example.org';
  const hiddenMembershipTail = '$membership:example.org';
  assert.equal(
    latestNativeReadEventId([visibleMessage, undefined, hiddenMembershipTail]),
    hiddenMembershipTail
  );
});

test('follow-live targets only painted tails on non-live positions', () => {
  const base = {
    roomId: '!room:example.org',
    atLiveBottom: true,
    positionKind: 'unread' as const,
    latestVisibleEventId: '$tail:example.org',
  };
  assert.equal(nativeFollowLiveTarget(base), '$tail:example.org');
  assert.equal(nativeFollowLiveTarget({ ...base, positionKind: 'restored' }), '$tail:example.org');
  assert.equal(nativeFollowLiveTarget({ ...base, positionKind: 'focused' }), '$tail:example.org');
  // Already live: the receipt path owns the tail, never follow.
  assert.equal(nativeFollowLiveTarget({ ...base, positionKind: 'live_bottom' }), undefined);
  assert.equal(nativeFollowLiveTarget({ ...base, positionKind: 'thread' }), undefined);
  // Not at the visual bottom, or no painted tail: no transition.
  assert.equal(nativeFollowLiveTarget({ ...base, atLiveBottom: false }), undefined);
  assert.equal(nativeFollowLiveTarget({ ...base, latestVisibleEventId: undefined }), undefined);
  assert.equal(
    nativeFollowLiveTarget({ ...base, latestVisibleEventId: 'not-an-event' }),
    undefined
  );
});

test('follow-live attempts are keyed per painted tail', () => {
  assert.equal(
    nativeFollowLiveAttemptKey('!room:example.org', '$a:example.org'),
    '!room:example.org:$a:example.org:follow-live'
  );
  assert.notEqual(
    nativeFollowLiveAttemptKey('!room:example.org', '$a:example.org'),
    nativeFollowLiveAttemptKey('!room:example.org', '$b:example.org')
  );
});

test('a folded edit after acknowledgement advances the receipt identity on the same row', () => {
  const row = '$message:example.org';
  const first = nativeVisibleReadFrontier(row, {
    visibleTailEventId: row,
    receiptTailEventId: row,
  });
  const edited = nativeVisibleReadFrontier(row, {
    visibleTailEventId: row,
    receiptTailEventId: '$edit:example.org',
  });
  const reacted = nativeVisibleReadFrontier(row, {
    visibleTailEventId: row,
    receiptTailEventId: '$reaction:example.org',
  });
  assert.equal(first, row);
  assert.equal(edited, '$edit:example.org');
  assert.equal(reacted, '$reaction:example.org');
  assert.notEqual(
    nativeLiveReadAttemptKey('!room:example.org', first!, false),
    nativeLiveReadAttemptKey('!room:example.org', edited!, false)
  );
  assert.notEqual(
    nativeLiveReadAttemptKey('!room:example.org', edited!, false),
    nativeLiveReadAttemptKey('!room:example.org', reacted!, false)
  );
});

test('frontier metadata ahead of displayed rows cannot acknowledge an unseen new message', () => {
  assert.equal(
    nativeVisibleReadFrontier('$old:example.org', {
      visibleTailEventId: '$new:example.org',
      receiptTailEventId: '$new:example.org',
    }),
    undefined
  );
  assert.equal(
    nativeVisibleReadFrontier(undefined, {
      visibleTailEventId: '$new:example.org',
      receiptTailEventId: '$new:example.org',
    }),
    undefined
  );
  assert.equal(nativeVisibleReadFrontier('$old:example.org', undefined), undefined);
});

test('reserves intrinsic media boxes from Matrix info dimensions', () => {
  assert.deepEqual(reservedNativeTimelineMediaSize(800, 400, 480, 480), {
    width: 480,
    height: 240,
  });
  assert.deepEqual(reservedNativeTimelineMediaSize(100, 50, 480, 480), {
    width: 100,
    height: 50,
  });
  assert.equal(reservedNativeTimelineMediaSize(undefined, 50, 480, 480), undefined);
  assert.equal(reservedNativeTimelineMediaSize(0, 50, 480, 480), undefined);
});

test('kind-aware row estimates keep grouped continuations and dividers smaller than media', () => {
  const groupedText = estimateNativeTimelineRowSize({
    kind: 'message',
    grouped: true,
    bodyLineCount: 1,
  });
  const ungroupedText = estimateNativeTimelineRowSize({
    kind: 'message',
    grouped: false,
    bodyLineCount: 1,
  });
  const divider = estimateNativeTimelineRowSize({ kind: 'date_separator', grouped: false });
  const image = estimateNativeTimelineRowSize({
    kind: 'message',
    grouped: false,
    messageType: 'image',
    mediaWidth: 800,
    mediaHeight: 600,
  });
  assert.ok(groupedText < ungroupedText);
  assert.ok(divider < groupedText);
  assert.ok(image > ungroupedText);
  assert.equal(
    estimateNativeTimelineRowSize({
      kind: 'message',
      grouped: false,
      bodyLineCount: 1,
      reactionCount: 1,
    }) - ungroupedText,
    NATIVE_TIMELINE_REACTION_STRIP_ESTIMATE_PX
  );
  assert.equal(
    estimateNativeTimelineRowSize({ kind: 'unknown', grouped: false }),
    NATIVE_TIMELINE_DEFAULT_ROW_ESTIMATE_PX
  );
});

test('measured row sizes are remembered by room and row key', () => {
  const key = nativeTimelineMeasuredSizeKey('!room:example.org', '$event');
  rememberNativeTimelineMeasuredSize(key, 128.4);
  assert.equal(nativeTimelineMeasuredSize(key), 128);
});

test('measured size keys isolate rooms, edits, grouping, and reactions', () => {
  const roomA = '!a:example.org';
  const roomB = '!b:example.org';
  const short = nativeTimelineMeasuredSizeIdentity({
    kind: 'message',
    grouped: true,
    bodyLineCount: 1,
    bodyLength: 5,
    reactionCount: 0,
  });
  const grown = nativeTimelineMeasuredSizeIdentity({
    kind: 'message',
    grouped: true,
    bodyLineCount: 8,
    bodyLength: 200,
    reactionCount: 0,
  });
  const ungrouped = nativeTimelineMeasuredSizeIdentity({
    kind: 'message',
    grouped: false,
    bodyLineCount: 1,
    bodyLength: 5,
    reactionCount: 0,
  });
  const reacted = nativeTimelineMeasuredSizeIdentity({
    kind: 'message',
    grouped: true,
    bodyLineCount: 1,
    bodyLength: 5,
    reactionCount: 2,
  });
  assert.notEqual(short, grown);
  assert.notEqual(short, ungrouped);
  assert.notEqual(short, reacted);
  const keyA = nativeTimelineMeasuredSizeKey(roomA, '$same-item', short);
  const keyB = nativeTimelineMeasuredSizeKey(roomB, '$same-item', short);
  const keyGrown = nativeTimelineMeasuredSizeKey(roomA, '$same-item', grown);
  rememberNativeTimelineMeasuredSize(keyA, 80);
  rememberNativeTimelineMeasuredSize(keyB, 240);
  rememberNativeTimelineMeasuredSize(keyGrown, 220);
  assert.equal(nativeTimelineMeasuredSize(keyA), 80);
  assert.equal(nativeTimelineMeasuredSize(keyB), 240);
  assert.equal(nativeTimelineMeasuredSize(keyGrown), 220);
  assert.notEqual(keyA, keyB);
  assert.notEqual(keyA, keyGrown);
});

test('measured size cache evicts the least-recently used entry at the cap', () => {
  const sentinel = nativeTimelineMeasuredSizeKey('!lru:example.org', '$sentinel', 's');
  rememberNativeTimelineMeasuredSize(sentinel, 50);
  for (let index = 0; index < NATIVE_TIMELINE_MEASURED_SIZE_CACHE_LIMIT; index += 1) {
    rememberNativeTimelineMeasuredSize(
      nativeTimelineMeasuredSizeKey('!lru:example.org', `$fill-${index}`, 's'),
      60
    );
  }
  assert.equal(nativeTimelineMeasuredSize(sentinel), undefined);
});

test('presenter honors the 250ms placement lock, skips in-flight viewport saves, and maps measures by row key', () => {
  const presenter = readFileSync(
    join(process.cwd(), 'src/app/features/room/NativeTimelinePresenter.tsx'),
    'utf8'
  );
  assert.match(presenter, /performance.now\(\) \+ 250/);
  assert.match(
    presenter,
    /Math.max\(\s*programmaticScrollUntilRef.current,\s*performance.now\(\) \+ 48/
  );
  assert.match(presenter, /if \(!locked\) saveViewport\(\)/);
  assert.match(presenter, /addEventListener\('focusin', onUserInput\)/);
  assert.match(presenter, /event.key === 'Home'/);
  assert.match(presenter, /data-native-timeline-row-key=\{rowKey\(row\)\}/);
  assert.match(presenter, /keyed !== undefined && fromKey === undefined/);
  assert.match(presenter, /rowsRef.current/);
  assert.match(presenter, /measuredSizeKeyForRow/);
  assert.match(presenter, /lastDistanceFromBottomRef.current <= 8/);
  assert.match(presenter, /applyingStickRef/);
  assert.match(presenter, /CSS.escape\(parkedEventId\)/);
  assert.match(presenter, /parkedVisualTopRef/);
  assert.match(presenter, /visualTopPx/);
  assert.match(presenter, /unreadAnchorIsMissing/);
  assert.match(presenter, /parkedResizeObserverRef/);
  assert.match(presenter, /stickToLiveTail/);
  assert.match(
    presenter,
    /if \(performance.now\(\) < programmaticScrollUntilRef.current\) return;/
  );
  assert.match(presenter, /if \(visualTop !== undefined\) parkedVisualTopRef.current = visualTop/);
  assert.match(presenter, /schedule\(3\)/);
  assert.doesNotMatch(presenter, /scrollEl\.scrollTop \+= offsetPx/);
});

const span = (start: number, end: number) =>
  Array.from({ length: end - start + 1 }, (_, index) => start + index);

test('a range that reaches the end of the list is returned as it is', () => {
  const range = { count: 63, overscan: 16 };
  const atTail = span(41, 62);
  assert.equal(liveTailRange(range, atTail, true), atTail);
  // Not following the live tail: the virtualizer's range is never touched.
  const inHistory = span(20, 53);
  assert.equal(liveTailRange(range, inHistory, false), inHistory);
  assert.equal(liveTailRange({ count: 0, overscan: 16 }, [], true).length, 0);
});

test('following the live tail keeps the last rows when the range falls short of them', () => {
  // What virtual-core 3.19 chose at 200% zoom while its offset was a frame
  // behind: rows 20 to 53 of 63, with rows 57 to 62 on screen.
  const stale = span(20, 53);
  const kept = liveTailRange({ count: 63, overscan: 16 }, stale, true);
  assert.deepEqual(kept, [...stale, ...span(54, 62)]);
  for (const onScreen of span(57, 62)) assert.ok(kept.includes(onScreen));

  // Farther behind: the range, a gap, then one overscan of rows at the tail.
  const far = liveTailRange({ count: 200, overscan: 16 }, span(10, 40), true);
  assert.deepEqual(far, [...span(10, 40), ...span(183, 199)]);
  // Ascending, no repeats.
  assert.ok(far.every((index, at) => at === 0 || index > far[at - 1]));

  // Nothing mounted yet (the first range of a new list).
  assert.deepEqual(liveTailRange({ count: 5, overscan: 16 }, [], true), span(0, 4));
});

test('the timeline virtualizer renders through the live-tail range', () => {
  const presenter = readFileSync('src/app/features/room/NativeTimelinePresenter.tsx', 'utf8');
  assert.match(
    presenter,
    /liveTailRange\(range, defaultRangeExtractor\(range\), followingLiveRef\.current\)/
  );
  assert.match(presenter, /rangeExtractor: followTailRange/);
});
