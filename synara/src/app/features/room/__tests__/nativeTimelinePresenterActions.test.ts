import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

import {
  NATIVE_LOCAL_ECHO_ALREADY_SENT,
  NATIVE_LOCAL_ECHO_DISCARD_FAILED,
  NATIVE_LOCAL_ECHO_RETRY_FAILED,
  NativeLocalEchoActionGuard,
  nativeLocalEchoDiscardOutcome,
  nativeTimelineUnsentDelivery,
  runNativeLocalEchoDiscard,
  runNativeLocalEchoRetry,
  type NativeLocalEchoDiscardOutcome,
} from '../nativeTimelineView';

const presenter = readFileSync('src/app/features/room/NativeTimelinePresenter.tsx', 'utf8');
const htmlCss = readFileSync('src/app/features/room/nativeTimelineHtml.css.ts', 'utf8');

const hexChannel = (hex: string, index: number): number => {
  const value = parseInt(hex.slice(1 + index * 2, 3 + index * 2), 16) / 255;
  return value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
};

const relativeLuminance = (hex: string): number =>
  0.2126 * hexChannel(hex, 0) + 0.7152 * hexChannel(hex, 1) + 0.0722 * hexChannel(hex, 2);

const contrastRatio = (foreground: string, background: string): number => {
  const [higher, lower] = [relativeLuminance(foreground), relativeLuminance(background)].sort(
    (left, right) => right - left
  );
  return (higher + 0.05) / (lower + 0.05);
};

test('native timeline rows show timestamps and formatted HTML without the legacy event graph', () => {
  assert.match(presenter, /rowOriginServerTs/);
  assert.match(presenter, /<Time\s/);
  assert.match(presenter, /NativeFormattedBody/);
  assert.match(presenter, /htmlCss\.MessageBody/);
  assert.match(presenter, /NativeTimelineSenderAvatar/);
  assert.match(presenter, /followingLiveRef/);
  assert.match(presenter, /estimateNativeTimelineRowSize/);
  assert.match(presenter, /scrollEl\.scrollTop = nextTop/);
  assert.match(presenter, /applyingStickRef/);
  assert.match(presenter, /CSS.escape\(parkedEventId\)/);
  assert.match(presenter, /parkedVisualTopRef/);
  assert.match(presenter, /visualTopPx/);
  assert.match(presenter, /unreadAnchorIsMissing/);
  assert.match(presenter, /parkedResizeObserverRef/);
  assert.match(
    presenter,
    /if \(performance.now\(\) < programmaticScrollUntilRef.current\) return;/
  );
  assert.match(presenter, /if \(visualTop !== undefined\) parkedVisualTopRef.current = visualTop/);
  assert.match(presenter, /schedule\(3\)/);
  assert.doesNotMatch(presenter, /dangerouslySetInnerHTML/);
  assert.doesNotMatch(presenter, /scrollEl\.scrollTop \+= offsetPx/);
});

test('native timeline rows retain hover/focus action access without restoring the legacy owner', () => {
  assert.match(presenter, /NativeTimelineRowActionSurface/);
  assert.match(presenter, /useHover\(\{ onHoverChange: setHovered \}\)/);
  assert.match(presenter, /useFocusWithin\(\{ onFocusWithinChange: setFocusWithin \}\)/);
  assert.match(presenter, /Icons\.SmilePlus/);
  assert.match(presenter, /Icons\.VerticalDots/);
  assert.match(presenter, /EmojiBoard/);
  assert.match(presenter, /aria-label="Add reaction"/);
  assert.match(presenter, /addToRecentEmoji=\{false\}/);
  assert.match(presenter, /onEmojiSelect/);
  assert.match(presenter, /onCustomEmojiSelect/);
  assert.match(presenter, /aria-label="More message actions"/);
  assert.match(presenter, /aria-haspopup="menu"/);
  assert.match(presenter, /data-native-timeline-action-menu="true"/);

  assert.match(presenter, /copyRichTextToClipboard/);
  assert.match(presenter, /prepareNativeFormattedBody\(formattedBody\)/);
  assert.doesNotMatch(presenter, /sanitizeCustomHtml\(formattedBody\)/);

  for (const action of [
    'Copy Message',
    'Reply',
    'Reply in thread',
    'Edit',
    'Forward',
    'Redact',
    'Report',
    'Pin',
    'Save for later',
    'View Reactions',
  ]) {
    assert.equal(presenter.includes(action), true, `missing ${action} action`);
  }

  for (const nativeOwner of [
    'toggleReactionWithNativeOwner',
    'setNativeComposerReplyDraft',
    'NativeTimelineMessageEditor',
    'forwardTextWithNativeTimelineAction',
    'redactWithNativeTimelineAction',
    'reportWithNativeTimelineAction',
    'pinWithNativeTimelineAction',
    'upsertLaterWithNativeOwner',
    'ReactionViewer',
  ]) {
    assert.match(presenter, new RegExp(nativeOwner));
  }

  assert.doesNotMatch(presenter, /matrix-js-sdk/);
  assert.doesNotMatch(presenter, /from ['"][^'"]*message\/Message['"]/);
  assert.doesNotMatch(presenter, /from ['"][^'"]*RoomTimeline['"]/);
});

test('message, poll, and sticker rows share Core relation and reaction presentation', () => {
  for (const [start, end] of [
    ["case 'message'", "case 'membership'"],
    ["case 'poll'", "case 'call'"],
    ["case 'sticker'", "case 'pagination'"],
  ]) {
    const branch = presenter.slice(presenter.indexOf(start), presenter.indexOf(end));
    assert.match(branch, /NativeTimelineReplySurface reply=\{row\.reply\}/);
    assert.match(branch, /threadRoot=\{row\.threadRoot\}/);
    assert.match(branch, /thread=\{row\.thread\}/);
    assert.match(branch, /NativeTimelineReactionPills/);
    assert.match(branch, /reactions=\{row\.reactions\}/);
  }
  assert.match(presenter, /const latestEventId = nativeThreadFocusEventId\(thread\)/);
  assert.match(presenter, /onClick=\{\(\) => onOpenThread\(rootEventId, latestEventId\)\}/);
  assert.match(presenter, /onOpenThread\?\.\(threadRoot \?\? eventId\)/);
  assert.doesNotMatch(presenter, /onFocusEvent\(latestEventId \?\? rootEventId\)/);
  assert.doesNotMatch(presenter, /nativeThreadFocusEventId\(thread\) \?\? threadRoot/);
  // Your reactions carry the accent; every pill is a real, pressable button.
  assert.match(presenter, /reaction\.own \? ` \$\{htmlCss\.ReactionPillOwn\}` : ''/);
  assert.match(presenter, /aria-pressed=\{reaction\.own\}/);
  assert.match(presenter, /data-native-timeline-add-reaction="true"/);
  assert.match(presenter, /onViewReactions=\{openReactionViewer\}/);
  assert.match(presenter, /nativeReactionViewFromEventReadback/);
  assert.match(presenter, /canRedactOwn=\{Boolean\(snapshot\.capabilities\.canRedactOwn\)\}/);
  assert.match(presenter, /canRedactOther=\{Boolean\(snapshot\.capabilities\.canRedactOther\)\}/);
});

test('reaction viewer remove stays gated on recovered annotation id and redact authority', () => {
  const viewer = readFileSync('src/app/features/room/reaction-viewer/ReactionViewer.tsx', 'utf8');
  assert.match(viewer, /Boolean\(reactionEventId\)/);
  assert.match(viewer, /canRedactOwn \?\? canRedact/);
  assert.match(viewer, /canRedactOther \?\? canRedact/);
  assert.match(viewer, /redactReactionWithNativeOwner/);
  assert.doesNotMatch(viewer, /matrix-js-sdk/);
});

test('poll and call actions consume Core capabilities with accessible pending controls', () => {
  assert.match(presenter, /NativeTimelinePollAnswers/);
  assert.match(presenter, /maximumSelections=\{Math\.max\(0, row\.maxSelections \?\? 1\)\}/);
  assert.match(presenter, /nativePollSubmission/);
  assert.match(presenter, /toggleNativePollSelection/);
  assert.match(presenter, /aria-pressed=\{selected\}/);
  assert.match(presenter, /disabled=\{!canVote \|\| closed \|\| submitting\}/);
  assert.match(presenter, /disabled=\{declinePending\}/);
  assert.match(presenter, /callDeclineWithNativeTimelineOwner/);
  assert.match(presenter, /incomingCallLabel\(row\.callKind\)/);
  assert.doesNotMatch(presenter, /sendEvent\(['"]m\.poll\.response/);
  assert.doesNotMatch(presenter, /sendEvent\(['"]m\.rtc/);
});

test('report and forward await exact native readback and expose safe accessible controls', () => {
  assert.match(presenter, /aria-label="Optional report reason"/);
  assert.match(presenter, /homeserver administrators/);
  assert.match(presenter, /autoFocus/);
  assert.match(presenter, /pendingProductAction/);
  assert.match(presenter, /The forwarded copy will not be protected by room encryption/);
  assert.match(presenter, /disabled=\{pendingProductAction !== undefined\}/);
  assert.match(presenter, /await reportWithNativeTimelineAction/);
  assert.match(presenter, /await forwardTextWithNativeTimelineAction/);
  assert.match(presenter, /await forwardMediaWithNativeTimelineAction/);
  assert.match(presenter, /nativeForwardEncryptionDecision/);
  assert.match(presenter, /sendForward\(forwardConfirm\.roomId, true\)/);
  assert.match(presenter, /confirmedEncryptionDowngrade/);
  assert.match(presenter, /Room encryption status is unavailable\. Forwarding was not started\./);
  assert.match(presenter, /maxLength=\{512\}/);
});

test('transient action surfaces use persistent locks and preserve editable arrow keys', () => {
  assert.match(presenter, /const nativeTimelineActionsInFlight = new Set<string>\(\)/);
  assert.match(
    presenter,
    // One flight per emoji: the key is folded, so picking "❤" while the
    // "❤️" pill is toggling is the same flight.
    /nativeTimelineActionFlightKey\(\s*sessionGeneration,\s*roomId,\s*eventId,\s*(?:\/\/[^\n]*\s*)?`reaction:\$\{foldReactionKey\(key\)\}`/
  );
  assert.match(presenter, /nativePollFlights\.prepare\(actionKey, answerIds\)/);
  assert.match(presenter, /nativePollFlights\.settleDispatch\(actionKey, true\)/);
  assert.match(presenter, /nativePollFlights\.observeProjection/);
  assert.match(presenter, /That reaction is already in progress/);
  assert.match(presenter, /target\.isContentEditable/);
  assert.match(presenter, /target\.tagName === 'INPUT'/);
  assert.match(presenter, /target\.tagName === 'TEXTAREA'/);
  assert.match(presenter, /!isTimelineActionEditableTarget\(event\.target\)/);
});

test('redacted and undecryptable rows retain Core-projected event actions', () => {
  for (const [start, end] of [
    ["case 'redacted'", "case 'encrypted_unavailable'"],
    ["case 'encrypted_unavailable'", "case 'other'"],
  ]) {
    const branch = presenter.slice(presenter.indexOf(start), presenter.indexOf(end));
    assert.match(branch, /NativeTimelineRowActionSurface/);
    assert.match(branch, /capabilities/);
    assert.match(branch, /eventId/);
  }
});

test('Core-classified approval prompts cannot use the generic desktop reaction route', () => {
  assert.match(
    presenter,
    /approvalOwnsReactionActions = row\.kind === 'message' && Boolean\(row\.isAgentApproval\)/
  );
  assert.match(
    presenter,
    /approvalOwnsReactionActions && capabilities \? \{ \.\.\.capabilities, react: false \} : capabilities/
  );
  assert.match(presenter, /if \(!eventId \|\| !genericReactionCapabilities\?\.react\) return/);
  assert.match(presenter, /capabilities: genericReactionCapabilities/);
  assert.match(presenter, /enabled=\{Boolean\(genericReactionCapabilities\?\.react\)\}/);
  assert.match(presenter, /disabled=\{!enabled\}/);
});

test('native timeline navigation uses contextual controls and edge pagination', () => {
  assert.match(presenter, /scrollEl\.scrollTop <= 96/);
  assert.match(presenter, /distanceFromBottom <= 96/);
  assert.match(presenter, /aria-label="Jump to latest"/);
  assert.match(presenter, /Icons\.ChevronBottom/);
  assert.match(
    presenter,
    /shouldShowJumpToLatest\(readyState\.selectedPosition\.kind, atLiveBottom\)/
  );
  assert.match(presenter, /const jumpToLatest = useCallback\(\(\) =>/);
  assert.match(presenter, /followingLiveRef\.current = true/);
  assert.match(presenter, /onClick=\{jumpToLatest\}/);
  assert.doesNotMatch(presenter, /snapshot\.position\.kind !== 'live_bottom'/);
  const historyStatus = readFileSync(
    'src/app/features/room/NativeTimelineHistoryStatus.tsx',
    'utf8'
  );
  assert.match(presenter, /NativeTimelineHistoryStatus/);
  assert.match(presenter, /requestPagination\('backwards'\)/);
  assert.match(presenter, /event instanceof WheelEvent/);
  assert.match(presenter, /shouldPaginateOnWheel/);
  assert.match(presenter, /followingLive: followingLiveRef\.current/);
  assert.match(presenter, /overscrollBehavior: 'contain'/);
  assert.match(historyStatus, /Loading older messages/);
  assert.match(historyStatus, /Loading newer messages/);
  assert.match(historyStatus, /edge === 'backward'/);
  assert.match(historyStatus, /LOADING_CHROME_DELAY_MS/);
  assert.match(historyStatus, /edge === 'forward'/);
  assert.match(historyStatus, /setLoadingVisible\(false\)/);
  assert.match(historyStatus, /role="alert"/);
  assert.match(historyStatus, /Could not load older messages/);
  assert.match(historyStatus, /htmlCss\.HistoryStatusCardError/);
  assert.match(
    htmlCss,
    /export const HistoryStatusCard = style\(\{[\s\S]*?backgroundColor: color\.SurfaceVariant\.Container,/
  );
  assert.match(
    htmlCss,
    /export const HistoryStatusCard = style\(\{[\s\S]*?color: color\.SurfaceVariant\.OnContainer,/
  );
  assert.match(
    htmlCss,
    /export const HistoryStatusCardError = style\(\{[\s\S]*?backgroundColor: color\.Critical\.Container,/
  );
  assert.match(presenter, /canPaginateTimelineForward/);
  assert.doesNotMatch(presenter, /mx\.timestampToEvent/);
  assert.match(historyStatus, /htmlCss\.HistoryStatusDateChip/);
  assert.match(historyStatus, /htmlCss\.HistoryStatusDateChipCard/);
  assert.match(historyStatus, /kind === 'hidden';/);
  // A standard, always-visible scrollbar: no custom date rail over the timeline.
  assert.match(presenter, /id="native-timeline-history"[\s\S]*?visibility="Always"/);
  assert.doesNotMatch(presenter, /DateRail|reserveRail|sevenDayRailAxis|needsSevenDayHistoryFill/);
  assert.doesNotMatch(htmlCss, /DateRail/);
  assert.match(presenter, /formatTimelineDayLabel\(visibleStartTimestamp\)/);
  assert.match(htmlCss, /export const HistoryStatusDateChip = style\(/);
  assert.match(htmlCss, /export const HistoryStatusDateChipCard = style\(/);
  assert.doesNotMatch(
    htmlCss.slice(
      htmlCss.indexOf('export const HistoryStatusDateChip'),
      htmlCss.indexOf('export const HistoryStatusHitTarget')
    ),
    /linear-gradient/
  );
  assert.doesNotMatch(
    htmlCss.slice(
      htmlCss.indexOf('export const HistoryStatusDateChipCard'),
      htmlCss.indexOf('export const HistoryStatusHitTarget')
    ),
    /raisedShadow/
  );

  assert.match(htmlCss, /export const HistoryStatusHitTarget = style\(/);
  assert.doesNotMatch(historyStatus, /pointerEvents: 'auto'/);
  assert.match(historyStatus, /htmlCss\.HistoryStatusHitTarget/);
  assert.match(presenter, /hasSparseLoadButton \? \(/);
  assert.match(presenter, /<Box shrink="No"/);
  assert.doesNotMatch(
    presenter,
    /position: 'absolute', left: config\.space\.S400, top: config\.space\.S300/
  );

  assert.doesNotMatch(presenter, />\s*Mark read\s*</);
  assert.doesNotMatch(presenter, />\s*Mark unread\s*</);
});

test('thread chip and reply-in-thread open a dedicated thread timeline with Back to live', () => {
  assert.match(presenter, /kind: 'thread', rootEventId: threadRootId/);
  assert.match(presenter, /const openThread = useCallback/);
  assert.match(presenter, /if \(threadRootId\) return;/);
  assert.match(presenter, /selectedPosition\.kind === 'thread'/);
  assert.match(presenter, /aria-label="Back to room"/);
  assert.match(presenter, /Icons\.ArrowLeft/);
  assert.match(presenter, /onClick=\{closeThread\}/);
  // Rows reach `openThread` through a stable forwarder (memoised rows).
  assert.match(presenter, /onOpenThread=\{rowOnOpenThread\}/);
  assert.match(presenter, /activeThreadRoot=\{threadRootId\}/);
  assert.match(presenter, /setPreferLiveBottom\(true\)/);
  assert.match(presenter, /publishNativeThreadRoot\(roomId, threadRootId\)/);
  assert.match(presenter, /threadRootEventId/);
  assert.match(presenter, /onOpenThreadRoute\?\.\(rootEventId\)/);
  assert.match(presenter, /onCloseThreadRoute\?\.\(\)/);
  assert.match(presenter, /if \(threadRootEventId \|\| eventId\) \{/);
  assert.doesNotMatch(presenter, /hide_threaded_events:\s*true/);
});

test('native live tail marks the open stream read through the native owner', () => {
  assert.match(presenter, /action: 'mark_read'/);
  assert.match(presenter, /intent: 'automatic_visibility'/);
  assert.match(presenter, /observedLiveTailEventId: liveTailReadTarget/);
  assert.match(
    readFileSync('src/app/features/room/nativeTimelineViewportPolicy.ts', 'utf8'),
    /positionKind !== 'live_bottom' && positionKind !== 'thread'/
  );
  assert.match(presenter, /capabilities\.markRead/);
  assert.doesNotMatch(presenter, /markAsReadInBackground/);
  assert.doesNotMatch(presenter, /sendReadReceipt/);
  assert.doesNotMatch(presenter, /setRoomReadMarkers/);
});

test('native live-tail receipts persist until event-driven painted-bottom proof and cancel cleanly', () => {
  assert.match(presenter, /requestAnimationFrame\(markPaintedTailRead\)/);
  assert.match(
    presenter,
    /scrollEl\.scrollHeight - scrollEl\.scrollTop - scrollEl\.clientHeight <= 8/
  );
  assert.match(presenter, /document\.visibilityState === 'visible'/);
  assert.match(presenter, /document\.hasFocus\(\)/);
  assert.match(presenter, /cancelAnimationFrame\(animationFrame\)/);
  assert.match(presenter, /liveTailMarkGenerationRef\.current !== generation/);
  assert.match(presenter, /observeNativeTimelineBottom/);
  assert.match(presenter, /if \(!atLiveBottom \|\| !documentActive\) return undefined/);
  assert.doesNotMatch(presenter, /paintAttempts|paintAttempts < \d/);
  assert.doesNotMatch(presenter, /attributes: true/);
  assert.doesNotMatch(presenter, /new MutationObserver\(\(\) =>/);
});

test('read target comes from the unfiltered native snapshot while paint uses the filtered UI', () => {
  assert.match(
    presenter,
    /latestNativeReadEventId\(readyState\?\.snapshot\.rows\.map\(rowEventId\) \?\? \[\]\)/
  );
  assert.match(presenter, /const rows = useMemo\(\(\) => \{/);
  assert.match(presenter, /raw\.filter\(\(row\) => isNativeTimelineRowVisible\(row, settings\)\)/);
});

test('blur before paint can reattach while blur after submission cannot duplicate the receipt', () => {
  const effectStart = presenter.indexOf('if (!liveTailMarkReadKey)');
  const paintProof = presenter.indexOf('if (!paintedAtBottom) return;', effectStart);
  const submittedKeyWrite = presenter.indexOf(
    'liveTailSubmittedKeyRef.current = liveTailMarkReadKey',
    effectStart
  );
  assert.ok(effectStart >= 0);
  assert.ok(paintProof > effectStart);
  assert.ok(submittedKeyWrite > paintProof);
  assert.match(presenter, /if \(liveTailSubmittedKeyRef\.current === liveTailMarkReadKey\) return/);
  assert.match(presenter, /window\.addEventListener\('focus', updateDocumentActive\)/);
  assert.doesNotMatch(
    presenter.slice(effectStart, paintProof),
    /SubmittedKeyRef\.current = liveTailMarkReadKey/
  );
});

test('room read state stays a single contextual overflow action', () => {
  const header = readFileSync('src/app/features/room/RoomViewHeader.tsx', 'utf8');

  assert.match(header, /aria-label="More Options"/);
  assert.match(header, /unread \? 'Mark as read' : 'Mark as unread'/);
  assert.match(header, /unread \? Icons\.CheckTwice : Icons\.MessageUnread/);
});

test('room overflow Invite is a quiet surface option, not an accent-selected Primary item', () => {
  const header = readFileSync('src/app/features/room/RoomViewHeader.tsx', 'utf8');
  const inviteStart = header.indexOf('onClick={handleInvite}');
  const invite = header.slice(inviteStart, header.indexOf('onClick={handleCopyLink}', inviteStart));

  assert.match(invite, /quietInteractiveSurface/);
  assert.match(invite, /disabled=\{!canInvite\}/);
  assert.doesNotMatch(invite, /variant="Primary"/);
  assert.match(invite, /fill="None"/);
  assert.match(invite, /variant="Surface"/);
});

test('native timeline file attachments save through download+save, not protocol href', () => {
  const mediaFn = presenter.slice(
    presenter.indexOf('const NativeTimelineMedia'),
    presenter.indexOf('const NativeTimelineSenderAvatar')
  );
  const fileBranch = mediaFn.indexOf("if (messageType === 'file')");
  const missingSrc = mediaFn.indexOf('if (!mediaSrc)');
  assert.ok(fileBranch >= 0, 'file attachments must have a dedicated branch');
  assert.ok(fileBranch < missingSrc, 'file chips must not depend on protocol mediaSrc');
  // The chip starts the shared save (one per handle, kept across remounts),
  // which saves through Rust; failures stay on the file, not in the banner.
  assert.match(presenter, /startNativeTimelineFileSave\(\{ handleId, filename, mimeType \}\)/);
  const saveState = readFileSync('src/app/features/room/nativeTimelineFileSaveState.ts', 'utf8');
  assert.match(saveState, /save = saveNativeTimelineFileAttachment/);
  assert.match(presenter, /<NativeTimelineFileSaveResult handleId=\{handleId\}/);
  assert.doesNotMatch(presenter, /TIMELINE_ACTION_FAILED\.download/);
  assert.match(presenter, /isNativeTimelineMarkdownAttachment/);
  assert.match(presenter, /NativeTimelineMarkdownPreview/);
  assert.match(presenter, /data-native-timeline-file-download/);
  assert.match(presenter, /data-native-timeline-file-open/);
  assert.match(htmlCss, /export const FileDownload = style\(/);
  assert.match(htmlCss, /export const FilePreviewModal = style\(/);
  const previewUi = readFileSync('src/app/features/room/NativeTimelineMarkdownPreview.tsx', 'utf8');
  assert.match(previewUi, /variant="Surface"/);
  assert.doesNotMatch(presenter, /<a href=\{mediaSrc\} download/);
  assert.doesNotMatch(presenter, /href=\{mediaSrc\}/);
  assert.doesNotMatch(presenter, /text\/markdown/);
  assert.doesNotMatch(presenter, /FileHeader|FileDownloadButton/);
  assert.doesNotMatch(mediaFn, /if \([^)]*mimeType[^)]*markdown/i);
});

test('native timeline honors message filters, private reading, and message spacing', () => {
  assert.match(
    presenter,
    /const settings = \{ hideMembershipEvents, hideNickAvatarEvents, showHiddenEvents \}/
  );
  // Hiding receipts no longer stops reading: Core only sends private markers.
  assert.doesNotMatch(presenter, /hideActivity/);
  assert.match(presenter, /nativeLiveReadTarget/);
  assert.match(presenter, /messageSpacing !== '0'/);
  assert.match(presenter, /paddingBottom: spacingToken/);
});

test('native timeline message rows sit on chat chrome and highlight on hover', () => {
  const messageRowCss = htmlCss.slice(
    htmlCss.indexOf('export const MessageRow'),
    htmlCss.indexOf('export const MessageBody')
  );
  const messageBodyCss = htmlCss.slice(
    htmlCss.indexOf('export const MessageBody'),
    htmlCss.indexOf('export const FormattedBody')
  );

  assert.match(messageRowCss, /export const MessageRow = recipe\(/);
  assert.match(messageRowCss, /backgroundColor: messageHoverTint/);
  assert.match(messageRowCss, /borderRadius: config\.radii\.R400/);
  assert.match(messageRowCss, /MessageActionSurface\}:hover/);
  // Hover must not pull the eye: a steady tint only, no lift, border, shadow or fade.
  assert.match(
    htmlCss,
    /const messageHoverTint = `color-mix\(in srgb, \$\{color\.SurfaceVariant\.ContainerHover\} 35%, transparent\)`/
  );
  const hoverRule = messageRowCss.slice(messageRowCss.indexOf(':hover &'));
  assert.doesNotMatch(
    hoverRule.slice(0, hoverRule.indexOf('}')),
    /boxShadow|borderColor|transform/
  );
  assert.match(messageRowCss, /transition: 'none'/);
  assert.match(messageBodyCss, /background: 'transparent'/);
  assert.match(messageBodyCss, /color: 'var\(--synara-message-foreground\)'/);

  assert.match(presenter, /htmlCss\.MessageRow\(\{/);
  assert.match(presenter, /hasMessageSurface/);
  assert.match(presenter, /groupsNext/);
  assert.match(presenter, /htmlCss\.MessageActionSurface/);
  assert.match(
    readFileSync('src/app/features/room/NativeTimelinePresenter.tsx', 'utf8'),
    /showActionRail = hasActionMenu && actionsActive/
  );
  assert.doesNotMatch(presenter, /htmlCss\.MessageBody[\s\S]{0,80}backgroundColor/);
});

test('message surface stays readable against OnContainer in light and dark', () => {
  const lightChat = '#FFFFFF';
  const lightPanel = '#F2F3F5';
  const lightHover = '#E8EAED';
  const lightOn = '#060607';
  const darkChat = '#313338';
  const darkPanel = '#383A40';
  const darkHover = '#404249';
  const darkOn = '#F2F3F5';
  const colors = readFileSync('src/colors.css.ts', 'utf8');

  assert.match(colors, /ContainerHover: '#F2F3F5'/);
  assert.match(colors, /ContainerHover: '#383A40'/);
  assert.ok(relativeLuminance(lightPanel) < relativeLuminance(lightChat));
  assert.ok(relativeLuminance(darkPanel) > relativeLuminance(darkChat));
  assert.ok(contrastRatio(lightOn, lightPanel) >= 7);
  assert.ok(contrastRatio(lightOn, lightHover) >= 7);
  assert.ok(contrastRatio(darkOn, darkPanel) >= 7);
  assert.ok(contrastRatio(darkOn, darkHover) >= 7);
});

test('formatted messages use the available timeline measure, body size, and layered tables', () => {
  const messageBodyCss = htmlCss.slice(
    htmlCss.indexOf('export const MessageBody'),
    htmlCss.indexOf('export const CodePanel')
  );

  assert.match(messageBodyCss, /maxWidth: '100%'/);
  assert.match(messageBodyCss, /width: '100%'/);
  assert.match(messageBodyCss, /fontSize: toRem\(15\)/);
  assert.match(messageBodyCss, /lineHeight: 1\.47/);
  assert.match(htmlCss, /export const ReplySurface = style\(\{[\s\S]*?maxWidth: '100%'/);
  assert.doesNotMatch(htmlCss, /maxWidth: toRem\(672\)/);
  assert.match(htmlCss, /borderCollapse: 'separate'/);
  assert.match(htmlCss, /background: 'var\(--synara-rich-text-table-even\)'/);
  assert.match(htmlCss, /background: 'var\(--synara-rich-text-table-odd\)'/);
  assert.match(htmlCss, /background: 'var\(--synara-rich-text-table-header\)'/);
  assert.match(htmlCss, /tbody tr:nth-child\(even\) td/);
});

test('native timeline row action menu items use quiet dimensionality', () => {
  const start = presenter.indexOf('const NativeTimelineRowActions');
  const end = presenter.indexOf('const NativeTimelineRowActionSurface');
  assert.ok(start >= 0 && end > start);
  const actions = presenter.slice(start, end);
  const items = actions.match(/<MenuItem\b/g) ?? [];
  const quiet = actions.match(/className=\{depthCss\.quietInteractiveSurface\}/g) ?? [];
  assert.ok(items.length >= 8, `expected row action MenuItems, found ${items.length}`);
  assert.ok(
    quiet.length >= items.length,
    `row actions have ${items.length} MenuItems but only ${quiet.length} quiet-depth classes`
  );
  assert.match(actions, /variant="Surface"/);
  assert.match(actions, /variant="Critical"/);
});

test('unsent rows are visibly not sent and discard does not require an event id', () => {
  const sending = nativeTimelineUnsentDelivery({
    localEchoState: 'sending',
    transactionId: 'txn-sending',
    candidate: true,
  });
  const failed = nativeTimelineUnsentDelivery({
    localEchoState: 'failed',
    transactionId: 'txn-failed',
    candidate: true,
  });
  const wedged = nativeTimelineUnsentDelivery({
    localEchoState: 'wedged',
    transactionId: 'txn-wedged',
    candidate: true,
  });
  const missing = nativeTimelineUnsentDelivery({ candidate: true, transactionId: 'txn-missing' });
  const sent = nativeTimelineUnsentDelivery({
    eventId: '$sent:example.org',
    localEchoState: 'sent',
    candidate: true,
  });
  const remote = nativeTimelineUnsentDelivery({
    eventId: '$remote:example.org',
    candidate: true,
  });

  assert.equal(sending?.status, 'sending');
  assert.equal(sending?.accessibleName, 'Sending');
  assert.equal(failed?.status, 'failed');
  assert.equal(failed?.accessibleName, 'Failed to send');
  assert.equal(failed?.wedged, false);
  assert.equal(wedged?.status, 'failed');
  assert.equal(wedged?.wedged, true);
  assert.equal(wedged?.accessibleName, 'Failed to send');
  assert.equal(missing?.status, 'unsent');
  assert.equal(missing?.accessibleName, 'Not sent');
  assert.equal(sent, undefined);
  assert.equal(remote, undefined);
  assert.equal(nativeTimelineUnsentDelivery({}), undefined);
  assert.equal(failed?.retryable, true, 'an unknown cause keeps Retry');
  assert.equal(wedged?.retryable, true);
  assert.equal(sending?.retryable, false);

  // D70: a 413 or a forbidden send is refused again; only Discard remains.
  const tooLarge = nativeTimelineUnsentDelivery({
    localEchoState: 'wedged',
    transactionId: 'txn-too-large',
    sendFailureRetryable: false,
    candidate: true,
  });
  assert.equal(tooLarge?.status, 'failed');
  assert.equal(tooLarge?.retryable, false);
  const identity = nativeTimelineUnsentDelivery({
    localEchoState: 'wedged',
    transactionId: 'txn-identity',
    sendFailureRetryable: true,
    candidate: true,
  });
  assert.equal(identity?.retryable, true);

  const chromeStart = presenter.indexOf('const NativeTimelineUnsentChrome');
  const chromeEnd = presenter.indexOf('type NativeTimelineRowActionSurfaceProps');
  assert.ok(chromeStart >= 0 && chromeEnd > chromeStart);
  const chrome = presenter.slice(chromeStart, chromeEnd);
  assert.match(chrome, /aria-label=\{unsent\.accessibleName\}/);
  assert.match(chrome, /\{unsent\.accessibleName\}/);
  assert.match(chrome, /aria-label="Discard unsent message"/);
  assert.match(chrome, /aria-label="Retry unsent message"/);
  assert.match(chrome, /unsent\.status === 'failed' && unsent\.retryable/);
  assert.match(chrome, /data-native-timeline-unsent="true"/);
  assert.doesNotMatch(chrome, /eventId/);
  assert.doesNotMatch(chrome, /matrix_send_text/);
  assert.doesNotMatch(chrome, /matrix_timeline_redact/);
  assert.match(chrome, /disabled=\{pending\}/);
  assert.match(
    presenter,
    /runNativeLocalEchoDiscard\(nativeLocalEchoActions, roomId, transactionId\)/
  );
  assert.match(
    presenter,
    /runNativeLocalEchoRetry\(nativeLocalEchoActions, roomId, transactionId\)/
  );
  assert.doesNotMatch(presenter, /matrix_send_text/);
  assert.match(presenter, /hasActionMenu = Boolean\(eventId && capabilities\)/);
  assert.match(presenter, /aria-label="More message actions"/);
  assert.match(presenter, /showActionRail = hasActionMenu && actionsActive/);

  const view = readFileSync('src/app/features/room/nativeTimelineView.ts', 'utf8');
  const discard = view.slice(
    view.indexOf('export async function discardNativeLocalEcho'),
    view.indexOf('export async function retryNativeLocalEcho')
  );
  const retry = view.slice(
    view.indexOf('export async function retryNativeLocalEcho'),
    view.indexOf('export type NativeTimelineReplyPreview')
  );
  assert.match(discard, /matrix_local_echo_discard/);
  assert.match(discard, /transactionId/);
  assert.doesNotMatch(discard, /matrix_send_text/);
  assert.match(retry, /matrix_local_echo_retry/);
  assert.match(retry, /transactionId/);
  assert.doesNotMatch(retry, /matrix_send_text/);
});

test('discard readback distinguishes a dropped echo from one that was already sent', () => {
  assert.equal(nativeLocalEchoDiscardOutcome(true), 'discarded');
  assert.equal(nativeLocalEchoDiscardOutcome(false), 'already_sent');
  assert.throws(() => nativeLocalEchoDiscardOutcome(undefined));
  assert.throws(() => nativeLocalEchoDiscardOutcome('true'));
});

test('discard reports an already-sent message instead of claiming it was discarded', async () => {
  const guard = new NativeLocalEchoActionGuard();
  const calls: string[] = [];
  const discard = async (
    roomId: string,
    transactionId: string
  ): Promise<NativeLocalEchoDiscardOutcome> => {
    calls.push(`${roomId}/${transactionId}`);
    return transactionId === 'txn-sent' ? 'already_sent' : 'discarded';
  };
  assert.deepEqual(await runNativeLocalEchoDiscard(guard, '!room:x', 'txn-unsent', discard), {
    status: 'done',
  });
  assert.deepEqual(await runNativeLocalEchoDiscard(guard, '!room:x', 'txn-sent', discard), {
    status: 'error',
    message: NATIVE_LOCAL_ECHO_ALREADY_SENT,
  });
  assert.deepEqual(
    await runNativeLocalEchoDiscard(guard, '!room:x', 'txn-throws', async () => {
      throw new Error('native command rejected');
    }),
    { status: 'error', message: NATIVE_LOCAL_ECHO_DISCARD_FAILED }
  );
  assert.deepEqual(calls, ['!room:x/txn-unsent', '!room:x/txn-sent']);
});

test('a second discard or retry press while the first is in flight is ignored', async () => {
  const guard = new NativeLocalEchoActionGuard();
  let release: (outcome: NativeLocalEchoDiscardOutcome) => void = () => undefined;
  let discardCalls = 0;
  const slowDiscard = () => {
    discardCalls += 1;
    return new Promise<NativeLocalEchoDiscardOutcome>((resolve) => {
      release = resolve;
    });
  };
  const first = runNativeLocalEchoDiscard(guard, '!room:x', 'txn-a', slowDiscard);
  assert.equal(guard.isPending('!room:x', 'txn-a'), true);
  assert.deepEqual(await runNativeLocalEchoDiscard(guard, '!room:x', 'txn-a', slowDiscard), {
    status: 'ignored',
  });
  let retried = false;
  assert.deepEqual(
    await runNativeLocalEchoRetry(guard, '!room:x', 'txn-a', async () => {
      retried = true;
    }),
    { status: 'ignored' }
  );
  assert.equal(retried, false);
  // Another transaction in the same room is independent.
  assert.equal(guard.isPending('!room:x', 'txn-b'), false);
  release('discarded');
  assert.deepEqual(await first, { status: 'done' });
  assert.equal(discardCalls, 1);
  assert.equal(guard.isPending('!room:x', 'txn-a'), false);
  assert.deepEqual(
    await runNativeLocalEchoRetry(guard, '!room:x', 'txn-a', async () => {
      throw new Error('native command rejected');
    }),
    { status: 'error', message: NATIVE_LOCAL_ECHO_RETRY_FAILED }
  );
  assert.equal(guard.isPending('!room:x', 'txn-a'), false);
});
