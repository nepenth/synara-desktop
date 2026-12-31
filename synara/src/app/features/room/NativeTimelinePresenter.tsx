import { observeRoomLatestAfterSend } from './nativeTimelineNavigation';
import React, {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useReducer,
  useRef,
  useState,
} from 'react';
import { flushSync } from 'react-dom';
import { defaultRangeExtractor, useVirtualizer, type Range } from '@tanstack/react-virtual';
import { useFocusWithin, useHover } from 'react-aria';
import { useTranslation } from 'react-i18next';
import FocusTrap, { returnFocusOrFallback } from '../../components/FocusTrap';
import { Modal } from '../../components/modal-dialog';
import { ErrorBoundary } from 'react-error-boundary';
import {
  Icon,
  Icons,
  Avatar,
  Box,
  Button,
  Checkbox,
  IconButton,
  Input,
  Line,
  Menu,
  MenuItem,
  Overlay,
  OverlayBackdrop,
  OverlayCenter,
  PopOut,
  RectCords,
  Scroll,
  Spinner,
  Text,
  TextArea,
  Tooltip,
  TooltipProvider,
} from '../../components/ui';
import { config, toRem } from '../../theme';
import { EmojiBoard } from '../../components/emoji-board';
import { AgentApprovalCard } from '../../components/agent-approval/AgentApprovalCard';
import { AgentQuestionCard } from '../../components/agent-question/AgentQuestionCard';
import { ownAgentQuestionReplies } from '../../utils/agentQuestions';
import { setNativeComposerReplyDraft } from './nativeComposerDraft';
import { publishNativeThreadRoot } from './nativeThreadViewContext';
import { createLaterItemFromIds, upsertLaterWithNativeOwner } from './nativeLaterOwner';
import {
  nativeReactionViewFromEventReadback,
  nativeReactionsForViewer,
  toggleReactionWithNativeOwner,
  type NativeReactionReadback,
} from './nativeReactionOwner';
import { ReactionViewer } from './reaction-viewer';
import { observeNativeTimelineBottom } from './nativeTimelineVisibility';
import { useLatestRef } from '../../hooks/useLatestRef';
import {
  forwardMediaWithNativeTimelineAction,
  forwardTextWithNativeTimelineAction,
  pinWithNativeTimelineAction,
  pollVoteWithNativeTimelineAction,
  redactWithNativeTimelineAction,
  reportWithNativeTimelineAction,
  unpinWithNativeTimelineAction,
} from './nativeTimelineAction';
import {
  callDeclineWithNativeTimelineOwner,
  isNativeTimelineForwardMedia,
  isNativeTimelineForwardTransport,
  NativePollFlightCoordinator,
  NativeReactionFlightCoordinator,
  nativePollSubmission,
  selectNativeTimelinePinAction,
  toggleNativePollSelection,
} from './nativeTimelineActions';
import {
  noteNativeTimelineFileSaveRoom,
  startNativeTimelineFileSave,
  useNativeTimelineFileSave,
  useNativeTimelineFileSaveProgressVisible,
} from './nativeTimelineFileSaveState';
import {
  NativeTimelineFileSaveProgress,
  NativeTimelineFileSaveResult,
} from './NativeTimelineFileSaveStatus';
import { NativeTimelineMarkdownPreview } from './NativeTimelineMarkdownPreview';
import {
  isNativeTimelineMarkdownAttachment,
  type NativeTimelineFilePreviewTarget,
} from './nativeTimelineFilePreview';
import {
  filterNativeForwardTargets,
  isNativeTimelineEventPinned,
  nativeTimelineEchoFields,
  nativeTimelineRowShield,
  nativeTimelineUnsentDelivery,
  NativeLocalEchoActionGuard,
  runNativeLocalEchoDiscard,
  runNativeLocalEchoRetry,
  nativeForwardEncryptionDecision,
  nativeThreadFocusEventId,
  nativeTimelineInlineImageSrc,
  nativeTimelineMediaSrc,
  parseNativeTimelineAgentCard,
  type NativeLocalEchoActionResult,
  type NativeTimelineMediaHandle,
  type NativeTimelinePollAnswer,
  type NativeTimelineReaction,
  type NativeTimelineReplyPreview,
  type NativeTimelineRowCapabilities,
  type NativeTimelineThreadSummary,
  type NativeTimelineUnsentDelivery,
  type NativeTimelineViewRow,
  LastReadUnavailableError,
  shouldPlaceLatestLocally,
  useNativeTimelineView,
} from './nativeTimelineView';
import {
  nativeTimelineShieldPresentation,
  type NativeTimelineShieldPresentation,
} from './nativeTimelineShield';
import { NativeAudioPlayer } from './NativeAudioPlayer';
import { summarizeMessageWithLiveVoice } from './liveVoiceBridge';
import { useIsLiveVoiceConfigured } from './LiveVoiceController';
import { LiveVoiceWaveformGlyph } from './LiveVoiceBar';
import { useLiveVoiceAutoSpeak } from './useLiveVoiceAutoSpeak';
import type { RoomEncryptionStatus } from '../matrix-dto/room';
import { incomingCallLabel } from '../matrix-rtc/liveCallChrome';
import { useNativeRoomListSnapshot, useNativeRoomSummary } from '../../state/room-list/roomList';
import { ReplyQuote, Time } from '../../components/message';
import { UserAvatar } from '../../components/user-avatar';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { getMxIdLocalPart } from '../../utils/matrix';
import { findReactionByKey, foldReactionKey } from '../../utils/reactionKey';
import { timeFull } from '../../utils/time';
import colorMXID from '../../../util/colorMXID';
import { nameInitials } from '../../utils/common';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { stopPropagation } from '../../utils/keyboard';
import { formatCoreAgentApprovalPrompt } from '../../utils/agentApprovals';
import { composerErrorMessage } from './composerSendError';
import { NativeFormattedBody, useNativePermalink } from './nativeTimelineFormattedBody';
import { NativePlainMessageBody, NativeTimelineLinkUnfurl } from './nativeLinkUnfurlCard';
import {
  NativeFacebookVideoEmbed,
  NativeInlineGif,
  NativeXPostEmbed,
} from './nativeRichLinkEmbeds';
import { messageInlineGif } from '../../utils/gifLinks';
import { facebookVideoUrl } from '../../utils/facebookEmbed';
import { xStatusId } from '../../utils/xEmbed';
import { firstTimelinePreviewUrl, shouldSkipMessageUnfurl } from './nativeLinkUnfurl';
import { copyRichTextToClipboard } from '../../utils/dom';
import { showToast } from '../../components/toast';
import { useOpenAppSettings } from '../../state/appSettings';
import { verificationSettingsLocation } from '../settings/settingsPages';
import { prepareNativeFormattedBody } from './nativeTimelineRichText';

function NativeTimelineUtdRecoveryButton() {
  const openAppSettings = useOpenAppSettings();
  return (
    <Button
      size="300"
      radii="300"
      variant="Secondary"
      fill="Soft"
      outlined
      onClick={() => openAppSettings(verificationSettingsLocation('this-device'))}
    >
      <Text size="B300">Verify device</Text>
    </Button>
  );
}
import {
  estimateNativeTimelineRowSize,
  NATIVE_TIMELINE_DEFAULT_ROW_ESTIMATE_PX,
  NATIVE_TIMELINE_MEDIA_MAX_PX,
  NATIVE_TIMELINE_STICKER_MAX_PX,
  nativeFollowLiveAttemptKey,
  nativeFollowLiveTarget,
  nativeLiveReadAttemptKey,
  nativeLiveReadTarget,
  nativeTimelineMeasuredSize,
  nativeTimelineMeasuredSizeIdentity,
  nativeTimelineMeasuredSizeKey,
  nativeVisibleReadFrontier,
  latestNativeReadEventId,
  liveTailRange,
  rememberNativeTimelineMeasuredSize,
  reservedNativeTimelineMediaSize,
  shouldShowJumpToLastRead,
  shouldShowJumpToLatest,
  type NativeTimelineRowSizeHint,
} from './nativeTimelineViewportPolicy';
import { shouldGroupNativeTimelineRows } from './nativeTimelineGrouping';
import { NativeTimelineHistoryStatus } from './NativeTimelineHistoryStatus';
import { NativeTimelineNotice, type NativeTimelineNoticeState } from './NativeTimelineNotice';
import {
  NativeTimelineMediaViewer,
  type NativeTimelineMediaViewerTarget,
} from './NativeTimelineMediaViewer';
import {
  formatTimelineDayHeading,
  formatTimelineDayLabel,
  rowTimestampMs,
} from '../../utils/timelineDateMarks';
import {
  canPaginateTimelineForward,
  clearTimelinePaginationError,
  resolveTimelineHistoryOverlay,
  setTimelinePaginationError,
  shouldPaginateOnWheel,
  type TimelinePaginationErrors,
} from '../../utils/timelinePagination';
import * as htmlCss from './nativeTimelineHtml.css';
import * as depthCss from '../../styles/Depth.css';
import {
  NativeInlineThread,
  NativeThreadDisplayProvider,
  useInlineThreadExpansion,
  useNativeThreadDisplay,
  type NativeThreadDisplay,
} from './NativeInlineThread';
import type { ThreadDisplayMode } from '../../utils/threadDisplay';
import { getMyUserId } from '../../state/nativeIdentity';
import { useRoomMembers } from '../../hooks/useRoomMembers';
import {
  ReactionSenderNamesContext,
  reactionSenderNamesFromMembers,
  reactionSendersSummary,
  useReactionSenderNames,
} from './reactionSenders';
import { resolveNativeFocusRouteAction } from './nativeFocusRoute';
import { isNativeTimelineRowVisible } from './nativeTimelineRowFilter';
import { preferredScrollBehavior } from '../../utils/motion';
import { nativeTimelineArrivals } from './nativeTimelineAnnouncements';
import { NativeTimelineMessageEditor } from './NativeTimelineMessageEditor';
import { NativeTimelineRedactConfirm } from './NativeTimelineRedactConfirm';
import {
  NativeTimelineRedactConfirmation,
  type NativeTimelineRedactDecision,
} from './nativeTimelineRedact';
import { isNativeTextEditable } from './nativeTimelineEdit';
import {
  adjacentSelectableRow,
  focusTimelineComposer,
  lastOwnMessageTarget,
  registerTimelineLastOwnMessageFocus,
  timelineMessageLabel,
  timelineSelectionKey,
  type TimelineSelectionRow,
} from './nativeTimelineKeyboardSelection';
import {
  nativeTimelineActionErrorMessage,
  nativeTimelineLoadErrorMessage,
  TIMELINE_ACTION_FAILED,
} from './nativeTimelineErrorCopy';

const HermesAgentCard = React.lazy(() =>
  import('../../components/hermes/HermesAgentCard').then((module) => ({
    default: module.HermesAgentCard,
  }))
);

type NativeTimelinePresenterProps = {
  roomId: string;
  eventId?: string;
  threadRootEventId?: string;
  onOpenThreadRoute?: (rootEventId: string) => void;
  onCloseThreadRoute?: () => void;
  /**
   * Thread presentation for the room timeline. `full` (the default) swaps
   * this presenter into the thread; `side` and `inline` keep the room here.
   */
  threadDisplay?: ThreadDisplayMode;
  /**
   * Opens a thread outside this presenter (the side pane). When set, a room
   * presenter never switches itself into a thread. `focusEventId` is a routed
   * reply (notification or link) the pane scrolls to.
   */
  onOpenThreadPane?: (rootEventId: string, latestEventId?: string, focusEventId?: string) => void;
  /**
   * The thread the side pane shows. Its inline copy in this room presenter
   * keeps its expansion but does not stream while the pane does.
   */
  threadPaneRootEventId?: string;
  /** A thread presenter's routed reply to scroll to when it opens. */
  threadFocusEventId?: string;
  /**
   * Publish the open thread root for the room composer. A side-pane
   * presenter turns this off: its own composer carries the root explicitly.
   */
  publishThreadRoot?: boolean;
  /** The thread's Back control. The side pane has its own close instead. */
  showThreadBack?: boolean;
};

type NativeTimelineViewport = {
  atBottom: boolean;
  anchor?: {
    itemId: string;
    eventId?: string;
    offsetPx: number;
    visualTopPx?: number;
  };
};

/**
 * One request for older history pages again while it has added fewer than
 * this many visible rows, up to {@link BACKFILL_MAX_PAGES} pages in all.
 */
export const BACKFILL_MIN_VISIBLE_ROWS = 12;
export const BACKFILL_MAX_PAGES = 5;

/** How long the initial load runs before the view says it is slow. */
export const SLOW_TIMELINE_LOAD_MS = 8000;

/**
 * True once `active` has stayed on for {@link SLOW_TIMELINE_LOAD_MS} within
 * the same navigation, so a stalled open says so and offers a retry instead
 * of spinning silently.
 */
const useSlowLoading = (active: boolean, navigation: unknown): boolean => {
  const [slowFor, setSlowFor] = useState<unknown>();
  useEffect(() => {
    if (!active) return undefined;
    const timer = window.setTimeout(() => setSlowFor(() => navigation), SLOW_TIMELINE_LOAD_MS);
    return () => {
      window.clearTimeout(timer);
      setSlowFor(undefined);
    };
  }, [active, navigation]);
  return active && slowFor !== undefined && slowFor === navigation;
};

const NATIVE_TIMELINE_VIEWPORT_LIMIT = 100;
const NATIVE_TIMELINE_OVERSCAN = 16;
const nativeTimelineViewports = new Map<string, NativeTimelineViewport>();

const setNativeTimelineViewport = (roomId: string, viewport: NativeTimelineViewport) => {
  nativeTimelineViewports.delete(roomId);
  nativeTimelineViewports.set(roomId, viewport);
  if (nativeTimelineViewports.size > NATIVE_TIMELINE_VIEWPORT_LIMIT) {
    const oldestRoomId = nativeTimelineViewports.keys().next().value;
    if (oldestRoomId) nativeTimelineViewports.delete(oldestRoomId);
  }
};

const rowKey = (row: NativeTimelineViewRow): string => {
  if (row.kind === 'sticker') return row.event.itemId;
  return row.itemId;
};

const rowEventId = (row: NativeTimelineViewRow): string | undefined => {
  if (row.kind === 'sticker') return row.event.eventId;
  if ('eventId' in row) return row.eventId;
  return undefined;
};

// Only message/sticker/poll rows carry `NativeTimelineRelationPresentation`;
// other row kinds never set `threadRoot`. `'threadRoot' in row` narrows those
// kinds to `T & Record<'threadRoot', unknown>`, so the cast keeps this typed
// as the real wire shape without weakening the accessor for rows that do
// declare the field.
const rowThreadRoot = (row: NativeTimelineViewRow): string | undefined =>
  'threadRoot' in row ? (row.threadRoot as string | undefined) : undefined;

const findAnchorIndex = (
  rows: NativeTimelineViewRow[],
  anchor: Pick<NonNullable<NativeTimelineViewport['anchor']>, 'itemId' | 'eventId'>
): number =>
  rows.findIndex(
    (row) => rowKey(row) === anchor.itemId || (anchor.eventId && rowEventId(row) === anchor.eventId)
  );

const parkedNodeVisualTop = (scrollEl: HTMLElement, eventId: string): number | undefined => {
  const node = scrollEl.querySelector(`[data-native-timeline-event-id="${CSS.escape(eventId)}"]`);
  if (!(node instanceof HTMLElement)) return undefined;
  return node.getBoundingClientRect().top - scrollEl.getBoundingClientRect().top;
};

const unreadAnchorIsMissing = (
  selectedPosition: { kind: string; anchor_event_id?: string } | undefined,
  rows: NativeTimelineViewRow[]
): boolean =>
  selectedPosition?.kind === 'unread' &&
  Boolean(selectedPosition.anchor_event_id) &&
  findAnchorIndex(rows, {
    itemId: selectedPosition.anchor_event_id ?? '',
    eventId: selectedPosition.anchor_event_id,
  }) < 0;

const rowCapabilities = (row: NativeTimelineViewRow): NativeTimelineRowCapabilities | undefined => {
  if (row.kind === 'sticker') return row.event.capabilities;
  if (row.kind === 'other') return row.event?.capabilities;
  if ('capabilities' in row) return row.capabilities;
  return undefined;
};

const rowOriginServerTs = (row: NativeTimelineViewRow): number | undefined => {
  if (row.kind === 'sticker') return row.event.originServerTs;
  if (row.kind === 'other') return row.event?.originServerTs;
  if ('originServerTs' in row && typeof row.originServerTs === 'number') return row.originServerTs;
  return undefined;
};

const rowSenderId = (row: NativeTimelineViewRow | undefined): string | undefined => {
  if (!row) return undefined;
  if (row.kind === 'sticker') return row.event.senderId;
  if (row.kind === 'other') return row.event?.senderId;
  if ('senderId' in row) return row.senderId;
  return undefined;
};

/** How keyboard selection sees a row: whether it takes focus, and whether it is mine. */
const rowKeyboardSelection = (
  row: NativeTimelineViewRow,
  ownUserId: string | undefined
): TimelineSelectionRow => ({
  selectable: Boolean(rowEventId(row) && rowCapabilities(row)),
  ownMessage:
    (row.kind === 'message' || row.kind === 'sticker' || row.kind === 'poll') &&
    ownUserId !== undefined &&
    rowSenderId(row) === ownUserId,
  sending: nativeTimelineUnsentDelivery(nativeTimelineEchoFields(row))?.status === 'sending',
});

/**
 * Messages from other people after the read position (the unread divider when
 * present, else the own read receipt). Only meaningful while the loaded window
 * holds the live tail.
 */
export const countNativeTimelineNewMessages = (
  rows: readonly NativeTimelineViewRow[],
  ownReadEventId: string | undefined,
  ownUserId: string | undefined
): number => {
  let start = rows.findIndex((row) => row.kind === 'unread_marker');
  if (start < 0 && ownReadEventId) {
    start = rows.findIndex((row) => rowEventId(row) === ownReadEventId);
  }
  if (start < 0) return 0;
  let count = 0;
  for (let index = start + 1; index < rows.length; index += 1) {
    const row = rows[index];
    if (!row) continue;
    if (row.kind !== 'message' && row.kind !== 'sticker' && row.kind !== 'poll') continue;
    if (!rowEventId(row)) continue;
    if (ownUserId && rowSenderId(row) === ownUserId) continue;
    count += 1;
  }
  return count;
};

const rowSenderName = (row: NativeTimelineViewRow): string => {
  if (row.kind === 'sticker') return row.event.senderName;
  if (row.kind === 'other') return row.event?.senderName ?? rowSenderId(row) ?? '';
  if ('senderName' in row) return row.senderName;
  return rowSenderId(row) ?? '';
};

const rowSenderAvatarUrl = (row: NativeTimelineViewRow): string | undefined => {
  if (row.kind === 'sticker') return row.event.senderAvatarUrl;
  if (row.kind === 'other') return row.event?.senderAvatarUrl;
  if ('senderAvatarUrl' in row) return row.senderAvatarUrl;
  return undefined;
};

const displayNameForRow = (row: NativeTimelineViewRow): string => {
  const name = rowSenderName(row).trim();
  const senderId = rowSenderId(row) ?? '';
  if (name && name !== senderId) return name;
  return getMxIdLocalPart(senderId) ?? name ?? senderId;
};

const isGroupedWithPrevious = (
  previous: NativeTimelineViewRow | undefined,
  row: NativeTimelineViewRow | undefined
): boolean =>
  shouldGroupNativeTimelineRows(
    previous
      ? {
          kind: previous.kind,
          senderId: rowSenderId(previous),
          originServerTs: rowOriginServerTs(previous),
        }
      : undefined,
    row
      ? { kind: row.kind, senderId: rowSenderId(row), originServerTs: rowOriginServerTs(row) }
      : undefined
  );

const mediaStyle = (
  media?: NativeTimelineMediaHandle,
  maxBox = NATIVE_TIMELINE_MEDIA_MAX_PX
): React.CSSProperties => {
  const maxWidth = media?.width ? Math.min(media.width, maxBox) : maxBox;
  const maxHeight = media?.height ? Math.min(media.height, maxBox) : maxBox;
  const reserved = reservedNativeTimelineMediaSize(
    media?.width,
    media?.height,
    maxWidth,
    maxHeight
  );
  if (reserved && media?.width && media?.height) {
    return {
      width: reserved.width,
      height: reserved.height,
      maxWidth,
      maxHeight,
      aspectRatio: `${media.width} / ${media.height}`,
      objectFit: 'contain',
      display: 'block',
    };
  }
  return { maxWidth, maxHeight, width: 'auto', height: 'auto' };
};

const rowReactionCount = (row: NativeTimelineViewRow): number => {
  if (row.kind === 'sticker') return row.reactions?.length ?? 0;
  if ('reactions' in row) return row.reactions?.length ?? 0;
  return 0;
};

const nativeTimelineRowSizeHint = (
  row: NativeTimelineViewRow,
  grouped: boolean
): NativeTimelineRowSizeHint => ({
  kind: row.kind,
  grouped,
  bodyLineCount: row.kind === 'message' ? Math.max(1, row.body.split('\n').length) : undefined,
  bodyLength: row.kind === 'message' ? row.body.length : undefined,
  hasFormattedCode:
    row.kind === 'message' && Boolean(row.formattedBody && row.formattedBody.includes('<pre')),
  messageType: row.kind === 'message' ? row.messageType : undefined,
  mediaWidth:
    row.kind === 'sticker'
      ? row.media.width
      : row.kind === 'message'
        ? row.media?.width
        : undefined,
  mediaHeight:
    row.kind === 'sticker'
      ? row.media.height
      : row.kind === 'message'
        ? row.media?.height
        : undefined,
  reactionCount: rowReactionCount(row),
});

const measuredSizeKeyForRow = (
  roomId: string,
  rows: readonly NativeTimelineViewRow[],
  index: number,
  messageSpacing: string
): string | undefined => {
  const row = rows[index];
  if (!row) return undefined;
  return nativeTimelineMeasuredSizeKey(
    roomId,
    rowKey(row),
    `${messageSpacing}:${nativeTimelineMeasuredSizeIdentity(
      nativeTimelineRowSizeHint(row, isGroupedWithPrevious(rows[index - 1], row))
    )}`
  );
};

const hasMessageSurface = (kind: NativeTimelineViewRow['kind']): boolean =>
  kind === 'message' ||
  kind === 'sticker' ||
  kind === 'poll' ||
  kind === 'redacted' ||
  kind === 'encrypted_unavailable';

type NativeTimelineRowProps = {
  row: NativeTimelineViewRow;
  grouped: boolean;
  groupsNext: boolean;
  roomId: string;
  sessionGeneration: number;
  pinnedEventIds?: string[];
  sourceEncryptionStatus?: RoomEncryptionStatus;
  roomIsDirect?: boolean;
  roomJoinRule?: string | null;
  onActionError: (message: string) => void;
  onFocusEvent: (eventId: string) => void;
  onViewReactions: (request: {
    eventId: string;
    initialKey?: string;
    reactions: NativeReactionReadback[];
  }) => void;
  onOpenThread: (rootEventId: string, latestEventId?: string) => void;
  activeThreadRoot?: string;
  onOpenMarkdownPreview: (file: NativeTimelineFilePreviewTarget) => void;
  onOpenMediaViewer: (target: NativeTimelineMediaViewerTarget) => void;
  /** This row's message is open in the in-place editor. */
  editing: boolean;
  /** Open the editor for an event, or close it with `undefined`. */
  onEditingChange: (eventId: string | undefined) => void;
  /** After an edit opened with E: focus the message box. True when it did. */
  restoreFocusAfterEdit: () => boolean;
  /** This account's latest loaded reply to this row's question card. */
  ownQuestionReply?: string;
};

// Popout menus can unmount while a Core write is still running. Keep the
// event/action lock outside transient presenter state so reopening the menu
// cannot dispatch the same server mutation twice.
const nativeTimelineActionsInFlight = new Set<string>();
// Shared across row remounts so a virtualized row cannot re-run a discard
// or retry that is still in flight.
const nativeLocalEchoActions = new NativeLocalEchoActionGuard();
const nativePollFlights = new NativePollFlightCoordinator();
const nativeReactionFlights = new NativeReactionFlightCoordinator();
let nativeTimelineActionSessionGeneration: number | undefined;
const bindNativeTimelineActionSession = (sessionGeneration: number) => {
  if (nativeTimelineActionSessionGeneration === sessionGeneration) return;
  nativeTimelineActionSessionGeneration = sessionGeneration;
  nativeTimelineActionsInFlight.clear();
  nativePollFlights.bindSession(sessionGeneration);
  nativeReactionFlights.bindSession(sessionGeneration);
};
const nativeTimelineActionFlightKey = (
  sessionGeneration: number,
  roomId: string,
  eventId: string,
  action: string
) => `${sessionGeneration}\u0000${roomId}\u0000${eventId}\u0000${action}`;
const canonicalPollSelection = (answerIds: readonly string[]) =>
  [...answerIds].sort().join('\u0000');

const beginNativeTimelineAction = (sessionGeneration: number, key: string): boolean => {
  bindNativeTimelineActionSession(sessionGeneration);
  if (nativeTimelineActionsInFlight.has(key)) return false;
  nativeTimelineActionsInFlight.add(key);
  return true;
};

const isTimelineActionEditableTarget = (target: EventTarget | null): boolean => {
  if (!(target instanceof HTMLElement)) return false;
  return (
    target.isContentEditable ||
    target.tagName === 'INPUT' ||
    target.tagName === 'TEXTAREA' ||
    target.tagName === 'SELECT'
  );
};

const runNativeRowAction = (
  action: () => Promise<unknown>,
  onActionError: (message: string) => void,
  failureLabel: string,
  inFlightKey?: string,
  sessionGeneration?: number
) => {
  if (
    inFlightKey &&
    (sessionGeneration === undefined || !beginNativeTimelineAction(sessionGeneration, inFlightKey))
  ) {
    onActionError('That action is already in progress.');
    return;
  }
  void action()
    .catch((error) => {
      onActionError(nativeTimelineActionErrorMessage(error, failureLabel));
    })
    .finally(() => {
      if (inFlightKey) nativeTimelineActionsInFlight.delete(inFlightKey);
    });
};

type NativeRowActionTarget = {
  roomId: string;
  eventId: string;
  onActionError: (message: string) => void;
};

// The hover rail and the overflow menu dispatch the same Core owners; these
// helpers keep one code path per action for both.
const runNativeReplyAction = ({ roomId, eventId, onActionError }: NativeRowActionTarget) =>
  runNativeRowAction(
    async () => {
      const result = await setNativeComposerReplyDraft({ roomId, eventId });
      if (result === 'unavailable') {
        throw new Error(TIMELINE_ACTION_FAILED.reply);
      }
    },
    onActionError,
    TIMELINE_ACTION_FAILED.reply
  );

const runNativeThreadReplyAction = (
  { roomId, eventId, onActionError }: NativeRowActionTarget,
  threadRoot: string | undefined,
  onOpenThread: ((rootEventId: string, latestEventId?: string) => void) | undefined
) =>
  runNativeRowAction(
    async () => {
      const result = await setNativeComposerReplyDraft({
        roomId,
        eventId,
        startThread: true,
      });
      if (result === 'unavailable') {
        throw new Error(TIMELINE_ACTION_FAILED.threadReply);
      }
      onOpenThread?.(threadRoot ?? eventId);
    },
    onActionError,
    TIMELINE_ACTION_FAILED.threadReply
  );

// Later is a room-event affordance for any remote timeline item with an id.
const runNativeSaveForLaterAction = ({ roomId, eventId, onActionError }: NativeRowActionTarget) =>
  runNativeRowAction(
    () => upsertLaterWithNativeOwner(createLaterItemFromIds(roomId, eventId, 'saved')),
    onActionError,
    TIMELINE_ACTION_FAILED.later
  );

type NativeTimelineRowActionsProps = {
  sessionGeneration: number;
  roomId: string;
  eventId?: string;
  body?: string;
  formattedBody?: string;
  senderName?: string;
  forwardTransport?: 'text' | 'media';
  capabilities?: NativeTimelineRowCapabilities;
  pinned?: boolean;
  sourceEncryptionStatus?: RoomEncryptionStatus;
  threadRoot?: string;
  onOpenThread?: (rootEventId: string, latestEventId?: string) => void;
  onActionError: (message: string) => void;
  /** Close the transient row menu after a completed one-shot action. */
  onRequestClose?: () => void;
  /** Ask before redacting; the row surface owns the confirmation. */
  onRequestRedact: () => void;
  onViewReactions?: () => void;
  hasReactions?: boolean;
  /** Edit this message in place; set only for text messages Core lets us edit. */
  onEdit?: () => void;
  /** Open with the forward picker expanded (the rail's Forward button). */
  initialForwarding?: boolean;
};

const NativeTimelineRowActions = ({
  sessionGeneration,
  roomId,
  eventId,
  body,
  formattedBody,
  senderName,
  forwardTransport,
  capabilities,
  pinned,
  sourceEncryptionStatus,
  threadRoot,
  onOpenThread,
  onActionError,
  onRequestClose,
  onRequestRedact,
  onViewReactions,
  hasReactions,
  onEdit,
  initialForwarding = false,
}: NativeTimelineRowActionsProps) => {
  const roomList = useNativeRoomListSnapshot();
  const liveVoiceConfigured = useIsLiveVoiceConfigured();
  const [reporting, setReporting] = useState(false);
  const [reportReason, setReportReason] = useState('');
  const [forwarding, setForwarding] = useState(initialForwarding);
  const [forwardQuery, setForwardQuery] = useState('');
  const [forwardAsQuote, setForwardAsQuote] = useState(false);
  const [forwardConfirm, setForwardConfirm] = useState<{
    roomId: string;
    name?: string;
  } | null>(null);
  const [pendingProductAction, setPendingProductAction] = useState<
    'report' | 'forward' | undefined
  >();
  const pendingProductActionRef = useRef<'report' | 'forward' | undefined>(undefined);
  const actionsMountedRef = useRef(true);

  useEffect(() => {
    actionsMountedRef.current = true;
    return () => {
      actionsMountedRef.current = false;
    };
  }, []);

  const forwardTargets = useMemo(
    () =>
      filterNativeForwardTargets(
        roomList.rooms.map((room) => ({
          roomId: room.roomId,
          name: room.name,
          encryptionStatus: room.encryptionStatus,
          isSpace: room.isSpace,
        })),
        roomId,
        forwardQuery
      ),
    [forwardQuery, roomId, roomList.rooms]
  );

  if (!eventId || !capabilities) return null;
  const buttons: React.ReactNode[] = [];
  const moderationButtons: React.ReactNode[] = [];
  const closeAfterOneShotAction = () => onRequestClose?.();
  if (body) {
    buttons.push(
      <MenuItem
        role="menuitem"
        key="copy"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          copyRichTextToClipboard(
            body,
            formattedBody ? prepareNativeFormattedBody(formattedBody) : undefined
          );
          showToast('Message copied');
          closeAfterOneShotAction();
        }}
      >
        Copy Message
      </MenuItem>
    );
  }
  if (body && liveVoiceConfigured) {
    buttons.push(
      <MenuItem
        role="menuitem"
        key="voice-summary"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          closeAfterOneShotAction();
          void summarizeMessageWithLiveVoice({ roomId, text: body, senderName })
            .then((next) => {
              if (!next) {
                showToast('Configure Voice assistant in Settings → Voice assistant first');
              }
            })
            .catch((err: unknown) => {
              showToast(composerErrorMessage(err, 'Could not start Voice Summary. Try again.'), {
                tone: 'critical',
              });
            });
        }}
      >
        Voice Summary
      </MenuItem>
    );
  }
  if (hasReactions && onViewReactions) {
    buttons.push(
      <MenuItem
        role="menuitem"
        key="view-reactions"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        after={<Icon size="100" src={Icons.Smile} />}
        onClick={() => {
          onViewReactions();
          closeAfterOneShotAction();
        }}
      >
        View Reactions
      </MenuItem>
    );
  }
  if (capabilities.reply) {
    buttons.push(
      <MenuItem
        role="menuitem"
        key="reply"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          runNativeReplyAction({ roomId, eventId, onActionError });
          closeAfterOneShotAction();
        }}
      >
        Reply
      </MenuItem>
    );
    buttons.push(
      <MenuItem
        role="menuitem"
        key="reply-thread"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          runNativeThreadReplyAction({ roomId, eventId, onActionError }, threadRoot, onOpenThread);
          closeAfterOneShotAction();
        }}
      >
        Reply in thread
      </MenuItem>
    );
  }
  if (capabilities.edit && onEdit) {
    buttons.push(
      <MenuItem
        role="menuitem"
        key="edit"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          onEdit();
          closeAfterOneShotAction();
        }}
      >
        Edit
      </MenuItem>
    );
  }
  if (capabilities.forward && isNativeTimelineForwardTransport(forwardTransport)) {
    buttons.push(
      <MenuItem
        role="menuitem"
        key="forward"
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        disabled={pendingProductAction !== undefined}
        aria-expanded={forwarding}
        onClick={() => {
          setReporting(false);
          setForwarding((open) => !open);
          setForwardConfirm(null);
        }}
      >
        {forwarding ? 'Cancel forward' : 'Forward'}
      </MenuItem>
    );
  }
  if (capabilities.redact) {
    moderationButtons.push(
      <MenuItem
        role="menuitem"
        key="redact"
        className={depthCss.quietInteractiveSurface}
        variant="Critical"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          onRequestRedact();
          closeAfterOneShotAction();
        }}
      >
        Redact
      </MenuItem>
    );
  }
  if (capabilities.report) {
    moderationButtons.push(
      <MenuItem
        role="menuitem"
        key="report"
        className={depthCss.quietInteractiveSurface}
        variant="Critical"
        size="300"
        fill="None"
        radii="300"
        disabled={pendingProductAction !== undefined}
        aria-expanded={reporting}
        onClick={() => {
          setForwarding(false);
          setReporting((open) => !open);
        }}
      >
        {reporting ? 'Cancel report' : 'Report'}
      </MenuItem>
    );
  }
  if (capabilities.pin) {
    const pinAction = selectNativeTimelinePinAction(Boolean(pinned));
    buttons.push(
      <MenuItem
        role="menuitem"
        key={pinAction}
        className={depthCss.quietInteractiveSurface}
        variant="Surface"
        size="300"
        fill="None"
        radii="300"
        onClick={() => {
          runNativeRowAction(
            () =>
              pinAction === 'unpin'
                ? unpinWithNativeTimelineAction({ roomId, eventId })
                : pinWithNativeTimelineAction({ roomId, eventId }),
            onActionError,
            pinAction === 'unpin' ? TIMELINE_ACTION_FAILED.unpin : TIMELINE_ACTION_FAILED.pin,
            nativeTimelineActionFlightKey(sessionGeneration, roomId, eventId, pinAction),
            sessionGeneration
          );
          closeAfterOneShotAction();
        }}
      >
        {pinAction === 'unpin' ? 'Unpin' : 'Pin'}
      </MenuItem>
    );
  }
  buttons.push(
    <MenuItem
      role="menuitem"
      key="later"
      className={depthCss.quietInteractiveSurface}
      variant="Surface"
      size="300"
      fill="None"
      radii="300"
      onClick={() => {
        runNativeSaveForLaterAction({ roomId, eventId, onActionError });
        closeAfterOneShotAction();
      }}
    >
      Save for later
    </MenuItem>
  );
  if (buttons.length === 0) return null;

  const submitReport = async () => {
    if (pendingProductActionRef.current !== undefined) return;
    const actionKey = nativeTimelineActionFlightKey(sessionGeneration, roomId, eventId, 'report');
    if (!beginNativeTimelineAction(sessionGeneration, actionKey)) {
      onActionError('That report is already in progress.');
      return;
    }
    pendingProductActionRef.current = 'report';
    setPendingProductAction('report');
    try {
      await reportWithNativeTimelineAction({
        roomId,
        eventId,
        reason: reportReason.trim() || undefined,
      });
      setReporting(false);
      setReportReason('');
      onRequestClose?.();
    } catch (error) {
      onActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.report));
    } finally {
      nativeTimelineActionsInFlight.delete(actionKey);
      pendingProductActionRef.current = undefined;
      if (actionsMountedRef.current) setPendingProductAction(undefined);
    }
  };

  const forwardCanQuote = forwardTransport === 'text';

  const sendForward = async (targetRoomId: string, confirmedEncryptionDowngrade = false) => {
    if (pendingProductActionRef.current !== undefined) return;
    if (!isNativeTimelineForwardTransport(forwardTransport)) {
      onActionError('This message can not be forwarded.');
      return;
    }
    const actionKey = nativeTimelineActionFlightKey(sessionGeneration, roomId, eventId, 'forward');
    if (!beginNativeTimelineAction(sessionGeneration, actionKey)) {
      onActionError('That forward is already in progress.');
      return;
    }
    const useMedia = isNativeTimelineForwardMedia(forwardTransport);
    pendingProductActionRef.current = 'forward';
    setPendingProductAction('forward');
    try {
      if (useMedia) {
        await forwardMediaWithNativeTimelineAction({
          sourceRoomId: roomId,
          eventId,
          targetRoomId,
          confirmedEncryptionDowngrade,
        });
      } else {
        await forwardTextWithNativeTimelineAction({
          sourceRoomId: roomId,
          eventId,
          targetRoomId,
          asQuote: forwardCanQuote && forwardAsQuote,
          confirmedEncryptionDowngrade,
        });
      }
      setForwarding(false);
      setForwardQuery('');
      setForwardAsQuote(false);
      setForwardConfirm(null);
      onRequestClose?.();
    } catch (error) {
      onActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.forward));
    } finally {
      nativeTimelineActionsInFlight.delete(actionKey);
      pendingProductActionRef.current = undefined;
      if (actionsMountedRef.current) setPendingProductAction(undefined);
    }
  };

  const requestForward = (target: {
    roomId: string;
    name?: string;
    encryptionStatus: RoomEncryptionStatus;
  }) => {
    if (pendingProductActionRef.current !== undefined) return;
    const decision = nativeForwardEncryptionDecision(
      sourceEncryptionStatus,
      target.encryptionStatus
    );
    if (decision === 'unavailable') {
      onActionError('Room encryption status is unavailable. Forwarding was not started.');
      return;
    }
    if (decision === 'confirm_downgrade') {
      setForwardConfirm({ roomId: target.roomId, name: target.name });
      return;
    }
    sendForward(target.roomId);
  };

  return (
    <Box direction="Column" gap="100" style={{ minWidth: 240, padding: config.space.S100 }}>
      {/* Arrow keys move between items (the surrounding FocusTrap maps them). */}
      <Box
        direction="Column"
        gap="100"
        role="menu"
        aria-label="Message actions"
        aria-orientation="vertical"
      >
        {buttons}
        {moderationButtons.length > 0 && (
          <>
            <Line size="300" role="separator" className={htmlCss.MessageActionDivider} />
            <Box direction="Column" gap="100" role="group" aria-label="Moderation actions">
              {moderationButtons}
            </Box>
          </>
        )}
      </Box>
      {reporting && (
        <Box direction="Column" gap="200">
          <TextArea
            value={reportReason}
            onChange={(event) => setReportReason(event.target.value)}
            maxLength={512}
            rows={3}
            size="300"
            variant="Secondary"
            radii="300"
            outlined
            style={{ width: '100%', resize: 'vertical' }}
            aria-label="Optional report reason"
            placeholder="Reason (optional)"
            autoFocus
            disabled={pendingProductAction !== undefined}
          />
          <Text size="T200">This report is sent to your homeserver administrators.</Text>
          <Box gap="200" justifyContent="End">
            <Button
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              onClick={() => setReporting(false)}
              disabled={pendingProductAction !== undefined}
            >
              <Text size="B300">Cancel</Text>
            </Button>
            <Button
              size="300"
              variant="Critical"
              fill="Soft"
              outlined
              radii="300"
              onClick={() => void submitReport()}
              disabled={pendingProductAction !== undefined}
            >
              <Text size="B300">
                {pendingProductAction === 'report' ? 'Reporting…' : 'Send report'}
              </Text>
            </Button>
          </Box>
        </Box>
      )}
      {forwarding && (
        <Box direction="Column" gap="200">
          {forwardConfirm ? (
            <Box direction="Column" gap="200">
              <Text size="T200">
                Forward from an encrypted room into {forwardConfirm.name || forwardConfirm.roomId}{' '}
                (not encrypted)? The forwarded copy will not be protected by room encryption.
              </Text>
              <Box gap="200" justifyContent="End">
                <Button
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  autoFocus
                  onClick={() => setForwardConfirm(null)}
                  disabled={pendingProductAction !== undefined}
                >
                  <Text size="B300">Cancel</Text>
                </Button>
                <Button
                  size="300"
                  variant="Critical"
                  fill="Soft"
                  outlined
                  radii="300"
                  onClick={() => void sendForward(forwardConfirm.roomId, true)}
                  disabled={pendingProductAction !== undefined}
                >
                  <Text size="B300">
                    {pendingProductAction === 'forward' ? 'Forwarding…' : 'Forward anyway'}
                  </Text>
                </Button>
              </Box>
            </Box>
          ) : (
            <>
              <Input
                value={forwardQuery}
                onChange={(event) => setForwardQuery(event.target.value)}
                placeholder="Filter rooms by name or id"
                size="300"
                variant="Secondary"
                radii="300"
                outlined
                style={{ width: '100%' }}
                aria-label="Forward target room filter"
                autoFocus
                disabled={pendingProductAction !== undefined}
              />
              {forwardCanQuote && (
                <Box as="label" gap="200" alignItems="Center" style={{ cursor: 'pointer' }}>
                  <Checkbox
                    variant="Primary"
                    size="50"
                    checked={forwardAsQuote}
                    onClick={() => setForwardAsQuote((current) => !current)}
                    disabled={pendingProductAction !== undefined}
                  />
                  <Text size="T200">Forward as quote</Text>
                </Box>
              )}
              <Box direction="Column" gap="100" style={{ maxHeight: 180, overflow: 'auto' }}>
                {forwardTargets.length === 0 ? (
                  <Text size="T200">No matching rooms.</Text>
                ) : (
                  forwardTargets.slice(0, 40).map((target) => (
                    <Button
                      key={target.roomId}
                      size="300"
                      fill="Soft"
                      onClick={() => requestForward(target)}
                      disabled={pendingProductAction !== undefined}
                    >
                      {target.name || target.roomId}
                      {target.encryptionStatus === 'encrypted' ? ' · encrypted' : ''}
                      {target.encryptionStatus === 'unknown' ? ' · encryption unavailable' : ''}
                    </Button>
                  ))
                )}
              </Box>
            </>
          )}
        </Box>
      )}
    </Box>
  );
};

const NativeTimelineUnsentChrome = ({
  unsent,
  pending,
  onDiscard,
  onRetry,
}: {
  unsent: NativeTimelineUnsentDelivery;
  pending: boolean;
  onDiscard: (transactionId: string) => void;
  onRetry: (transactionId: string) => void;
}) => {
  const transactionId = unsent.transactionId;
  return (
    <div
      className={htmlCss.UnsentDelivery}
      data-native-timeline-unsent="true"
      aria-busy={pending || undefined}
    >
      <span
        aria-label={unsent.accessibleName}
        data-native-timeline-delivery={unsent.status}
        data-native-timeline-wedged={unsent.wedged ? 'true' : undefined}
      >
        {unsent.accessibleName}
      </span>
      {transactionId ? (
        <button
          type="button"
          className={htmlCss.UnsentAction}
          aria-label="Discard unsent message"
          data-native-timeline-discard-unsent="true"
          disabled={pending}
          onClick={() => onDiscard(transactionId)}
        >
          Discard
        </button>
      ) : null}
      {unsent.status === 'failed' && unsent.retryable && transactionId ? (
        <button
          type="button"
          className={htmlCss.UnsentAction}
          aria-label="Retry unsent message"
          data-native-timeline-retry-unsent="true"
          disabled={pending}
          onClick={() => onRetry(transactionId)}
        >
          Retry
        </button>
      ) : null}
    </div>
  );
};

type NativeTimelineRowActionSurfaceProps = {
  children: React.ReactNode;
  actionProps: Omit<NativeTimelineRowActionsProps, 'onRequestClose' | 'onRequestRedact'>;
  onReaction: (key: string) => void;
  unsent?: NativeTimelineUnsentDelivery;
  unsentPending?: boolean;
  onDiscardUnsent?: (transactionId: string) => void;
  onRetryUnsent?: (transactionId: string) => void;
  shield?: NativeTimelineShieldPresentation;
  /** What a screen reader says when the row takes focus; a message names its sender and text. */
  label?: string;
};

const NativeTimelineShieldBadge = ({ shield }: { shield: NativeTimelineShieldPresentation }) => (
  <span
    className={htmlCss.EncryptionShield}
    data-native-timeline-shield={shield.tone}
    role="img"
    aria-label={shield.label}
    title={shield.label}
  >
    <Icon src={shield.icon === 'unencrypted' ? Icons.Warning : Icons.Shield} size="50" />
  </span>
);

/**
 * The native presenter owns the action UI as well as the data/actions behind it.
 * Keep the legacy Message component out of this path: it requires the retired
 * Matrix event graph, while these controls consume only native DTO capabilities
 * and native command owners.
 */
const NativeTimelineRowActionSurface = ({
  children,
  actionProps,
  onReaction,
  unsent,
  unsentPending = false,
  onDiscardUnsent,
  onRetryUnsent,
  shield,
  label,
}: NativeTimelineRowActionSurfaceProps) => {
  const { eventId, capabilities } = actionProps;
  const [hovered, setHovered] = useState(false);
  const [focusWithin, setFocusWithin] = useState(false);
  const [emojiBoardAnchor, setEmojiBoardAnchor] = useState<RectCords>();
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  // `closing` is the commit that unmounts the dialog; the rail stays for it so
  // focus can go back to the menu button.
  const [redactConfirm, setRedactConfirm] = useState<'open' | 'closing'>();
  const [redactConfirmation] = useState(() => new NativeTimelineRedactConfirmation());
  const { hoverProps } = useHover({ onHoverChange: setHovered });
  const { focusWithinProps } = useFocusWithin({ onFocusWithinChange: setFocusWithin });
  const hasActionMenu = Boolean(eventId && capabilities);
  // E on the focused row opens the editor (the presenter handles the key).
  const editableByKey = hasActionMenu && Boolean(capabilities?.edit && actionProps.onEdit);
  const menuOpen = Boolean(menuAnchor);
  const emojiBoardOpen = Boolean(emojiBoardAnchor);
  const actionsActive =
    hovered || focusWithin || menuOpen || emojiBoardOpen || redactConfirm !== undefined;
  const showActionRail = hasActionMenu && actionsActive;

  const { t } = useTranslation();
  const liveVoiceConfigured = useIsLiveVoiceConfigured();
  // The rail's Forward opens the overflow menu with the picker expanded.
  const [menuInitialForwarding, setMenuInitialForwarding] = useState(false);
  const closeMenu = () => setMenuAnchor(undefined);
  const openMenu = (event: React.MouseEvent<HTMLButtonElement>, forwarding = false) => {
    setEmojiBoardAnchor(undefined);
    setMenuInitialForwarding(forwarding);
    setMenuAnchor(event.currentTarget.getBoundingClientRect());
  };
  // Left/Right (and Home/End) move between the rail's buttons so a focused
  // row reaches any action without tabbing through the whole bar.
  const onRailKeyDown = (event: React.KeyboardEvent<HTMLDivElement>) => {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return;
    const buttons = Array.from(
      event.currentTarget.querySelectorAll<HTMLButtonElement>('button:not(:disabled)')
    );
    if (buttons.length === 0) return;
    const current = buttons.indexOf(document.activeElement as HTMLButtonElement);
    let next: number;
    if (event.key === 'Home') next = 0;
    else if (event.key === 'End') next = buttons.length - 1;
    else if (event.key === 'ArrowLeft') next = current <= 0 ? buttons.length - 1 : current - 1;
    else next = current < 0 || current >= buttons.length - 1 ? 0 : current + 1;
    event.preventDefault();
    event.stopPropagation();
    buttons[next]?.focus();
  };
  const railTarget: NativeRowActionTarget | undefined = eventId
    ? { roomId: actionProps.roomId, eventId, onActionError: actionProps.onActionError }
    : undefined;
  const openEmojiBoard = (event: React.MouseEvent<HTMLButtonElement>) => {
    setMenuAnchor(undefined);
    const target = event.currentTarget.parentElement?.parentElement ?? event.currentTarget;
    setEmojiBoardAnchor(target.getBoundingClientRect());
  };
  const reactionImagePackRooms = useMemo(() => [actionProps.roomId], [actionProps.roomId]);
  // The rail's buttons unmount once the pointer leaves; focus then returns
  // to the message itself instead of being dropped.
  const surfaceRef = useRef<HTMLDivElement>(null);
  const returnFocusToSurface = useMemo(() => returnFocusOrFallback(() => surfaceRef.current), []);
  const menuButtonRef = useRef<HTMLButtonElement>(null);
  // Redact asks first; the in-flight guard and error copy apply on Remove.
  const requestRedact = () => {
    if (!eventId) return;
    const { sessionGeneration, roomId } = actionProps;
    redactConfirmation.request({ sessionGeneration, roomId, eventId });
    setRedactConfirm('open');
  };
  const settleRedact = (decision: NativeTimelineRedactDecision) => {
    const settled = redactConfirmation.settle(decision, (target) =>
      runNativeRowAction(
        () => redactWithNativeTimelineAction({ roomId: target.roomId, eventId: target.eventId }),
        actionProps.onActionError,
        TIMELINE_ACTION_FAILED.redact,
        nativeTimelineActionFlightKey(
          target.sessionGeneration,
          target.roomId,
          target.eventId,
          'redact'
        ),
        target.sessionGeneration
      )
    );
    if (settled) setRedactConfirm('closing');
  };
  // The row returns focus, not the dialog's trap: the trap would move focus
  // while React commits the unmount, when focus events do not reach React,
  // so the rail would miss it and unmount the button that just took focus.
  useLayoutEffect(() => {
    if (redactConfirm !== 'closing') return;
    (menuButtonRef.current ?? surfaceRef.current)?.focus({ preventScroll: true });
    setRedactConfirm(undefined);
  }, [redactConfirm]);
  // Edit opens the in-place editor as the menu closes; focus belongs there.
  const returnFocusFromMenu = useMemo(
    () => (previous: HTMLElement | SVGElement) =>
      surfaceRef.current?.querySelector<HTMLElement>(
        '[data-native-timeline-editor] [contenteditable="true"]'
      ) ?? returnFocusToSurface(previous),
    [returnFocusToSurface]
  );

  return (
    <div
      ref={surfaceRef}
      data-native-timeline-row-surface={hasActionMenu ? 'true' : undefined}
      {...(hasActionMenu ? hoverProps : {})}
      {...(hasActionMenu ? focusWithinProps : {})}
      tabIndex={hasActionMenu ? 0 : undefined}
      role={hasActionMenu ? 'group' : undefined}
      aria-label={hasActionMenu ? (label ?? 'Message actions') : undefined}
      aria-keyshortcuts={editableByKey ? 'E' : undefined}
      data-native-timeline-editable={editableByKey ? 'true' : undefined}
      className={htmlCss.MessageActionSurface}
    >
      {showActionRail && (
        <div data-native-timeline-action-rail="true" className={htmlCss.MessageActionRail}>
          <Menu variant="SurfaceVariant" style={{ padding: config.space.S100 }}>
            <Box gap="100" role="toolbar" aria-label="Message tools" onKeyDown={onRailKeyDown}>
              {capabilities?.react && (
                <PopOut
                  anchor={emojiBoardAnchor}
                  position="Bottom"
                  align="End"
                  content={
                    <EmojiBoard
                      imagePackRooms={reactionImagePackRooms}
                      setReturnFocus={returnFocusToSurface}
                      addToRecentEmoji={false}
                      onEmojiSelect={(unicode) => {
                        onReaction(unicode);
                        setEmojiBoardAnchor(undefined);
                      }}
                      onCustomEmojiSelect={(mxc) => {
                        onReaction(mxc);
                        setEmojiBoardAnchor(undefined);
                      }}
                      requestClose={() => setEmojiBoardAnchor(undefined)}
                    />
                  }
                >
                  <IconButton
                    variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                    size="300"
                    radii="300"
                    title="Add reaction"
                    aria-label="Add reaction"
                    aria-haspopup="dialog"
                    aria-expanded={emojiBoardOpen}
                    onClick={openEmojiBoard}
                  >
                    <Icon src={Icons.SmilePlus} size="100" />
                  </IconButton>
                </PopOut>
              )}
              {capabilities?.reply && railTarget && (
                <>
                  <IconButton
                    variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                    size="300"
                    radii="300"
                    title={t('modernization.timeline.action_reply', 'Reply')}
                    aria-label={t('modernization.timeline.action_reply', 'Reply')}
                    data-native-timeline-rail-action="reply"
                    onClick={() => runNativeReplyAction(railTarget)}
                  >
                    <Icon src={Icons.ReplyArrow} size="100" />
                  </IconButton>
                  <IconButton
                    variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                    size="300"
                    radii="300"
                    title={t('modernization.timeline.action_reply_thread', 'Reply in thread')}
                    aria-label={t('modernization.timeline.action_reply_thread', 'Reply in thread')}
                    data-native-timeline-rail-action="reply-thread"
                    onClick={() =>
                      runNativeThreadReplyAction(
                        railTarget,
                        actionProps.threadRoot,
                        actionProps.onOpenThread
                      )
                    }
                  >
                    <Icon src={Icons.ThreadReply} size="100" />
                  </IconButton>
                </>
              )}
              {capabilities?.edit && actionProps.onEdit && (
                <IconButton
                  variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                  size="300"
                  radii="300"
                  title={t('modernization.timeline.action_edit', 'Edit')}
                  aria-label={t('modernization.timeline.action_edit', 'Edit')}
                  data-native-timeline-rail-action="edit"
                  onClick={actionProps.onEdit}
                >
                  <Icon src={Icons.Pencil} size="100" />
                </IconButton>
              )}
              {capabilities?.forward &&
                isNativeTimelineForwardTransport(actionProps.forwardTransport) && (
                  <IconButton
                    variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                    size="300"
                    radii="300"
                    title={t('modernization.timeline.action_forward', 'Forward')}
                    aria-label={t('modernization.timeline.action_forward', 'Forward')}
                    aria-haspopup="menu"
                    aria-expanded={menuOpen && menuInitialForwarding}
                    data-native-timeline-rail-action="forward"
                    onClick={(event) => openMenu(event, true)}
                  >
                    <Icon src={Icons.ArrowGoRight} size="100" />
                  </IconButton>
                )}
              {railTarget && (
                <IconButton
                  variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                  size="300"
                  radii="300"
                  title={t('modernization.timeline.action_later', 'Save for later')}
                  aria-label={t('modernization.timeline.action_later', 'Save for later')}
                  data-native-timeline-rail-action="later"
                  onClick={() => runNativeSaveForLaterAction(railTarget)}
                >
                  <Icon src={Icons.Bookmark} size="100" />
                </IconButton>
              )}
              {liveVoiceConfigured && actionProps.body && actionProps.body.trim().length > 200 && (
                <IconButton
                  variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                  size="300"
                  radii="300"
                  title="Voice Summary"
                  aria-label="Voice Summary"
                  data-native-timeline-rail-action="voice-summary"
                  onClick={() => {
                    void summarizeMessageWithLiveVoice({
                      roomId: actionProps.roomId,
                      text: actionProps.body ?? '',
                      senderName: actionProps.senderName,
                    })
                      .then((next) => {
                        if (!next) {
                          showToast(
                            'Configure Voice assistant in Settings → Voice assistant first'
                          );
                        }
                      })
                      .catch((err: unknown) => {
                        showToast(
                          composerErrorMessage(err, 'Could not start Voice Summary. Try again.'),
                          { tone: 'critical' }
                        );
                      });
                  }}
                >
                  <LiveVoiceWaveformGlyph size={14} />
                </IconButton>
              )}
              <PopOut
                anchor={menuAnchor}
                position="Bottom"
                align="End"
                content={
                  <FocusTrap
                    focusTrapOptions={{
                      initialFocus: false,
                      setReturnFocus: returnFocusFromMenu,
                      onDeactivate: closeMenu,
                      clickOutsideDeactivates: true,
                      isKeyForward: (event: KeyboardEvent) =>
                        event.key === 'ArrowDown' && !isTimelineActionEditableTarget(event.target),
                      isKeyBackward: (event: KeyboardEvent) =>
                        event.key === 'ArrowUp' && !isTimelineActionEditableTarget(event.target),
                      escapeDeactivates: stopPropagation,
                    }}
                  >
                    <Menu
                      className={htmlCss.MessageActionMenu}
                      data-native-timeline-action-menu="true"
                    >
                      <NativeTimelineRowActions
                        {...actionProps}
                        initialForwarding={menuInitialForwarding}
                        onRequestClose={closeMenu}
                        onRequestRedact={requestRedact}
                      />
                    </Menu>
                  </FocusTrap>
                }
              >
                <IconButton
                  ref={menuButtonRef}
                  variant={actionsActive ? 'Surface' : 'SurfaceVariant'}
                  size="300"
                  radii="300"
                  title="More message actions"
                  aria-label="More message actions"
                  aria-haspopup="menu"
                  aria-expanded={menuOpen && !menuInitialForwarding}
                  onClick={(event) => openMenu(event)}
                >
                  <Icon src={Icons.VerticalDots} size="100" />
                </IconButton>
              </PopOut>
            </Box>
          </Menu>
        </div>
      )}
      {redactConfirm === 'open' && (
        <NativeTimelineRedactConfirm
          onRemove={() => settleRedact('remove')}
          onCancel={() => settleRedact('cancel')}
        />
      )}
      {unsent && onDiscardUnsent && onRetryUnsent ? (
        <NativeTimelineUnsentChrome
          unsent={unsent}
          pending={unsentPending}
          onDiscard={onDiscardUnsent}
          onRetry={onRetryUnsent}
        />
      ) : null}
      {shield ? <NativeTimelineShieldBadge shield={shield} /> : null}
      {children}
    </div>
  );
};

const FOCUSED_OPEN_FAILED =
  'That message could not be opened. Showing the latest messages instead.';
const STREAM_GAP_FAILED = 'Some new messages could not be loaded.';

/**
 * A file attachment: its name (preview or download), progress once a save
 * takes a while, and the saved or failed line under it. The save lives in
 * `nativeTimelineFileSaveState`, so it survives the row remounting and is the
 * same save the media viewer and markdown preview show.
 */
const NativeTimelineFileChip = ({
  handleId,
  filename,
  mimeType,
  onOpenMarkdownPreview,
}: {
  handleId: string;
  filename?: string;
  mimeType?: string;
  onOpenMarkdownPreview?: (file: NativeTimelineFilePreviewTarget) => void;
}) => {
  const save = useNativeTimelineFileSave(handleId);
  const busy = save?.kind === 'downloading' || save?.kind === 'finishing';
  const progressVisible = useNativeTimelineFileSaveProgressVisible(save);
  const label = filename?.trim() || 'Download file';
  const markdown = isNativeTimelineMarkdownAttachment({ filename, mimeType });
  const download = () => {
    void startNativeTimelineFileSave({ handleId, filename, mimeType });
  };
  return (
    <Box direction="Column" gap="100">
      <Box gap="200" alignItems="Center" wrap="Wrap">
        <button
          type="button"
          className={htmlCss.FileDownload}
          data-native-timeline-file-open={markdown ? 'preview' : 'download'}
          data-native-timeline-file-download={markdown ? undefined : 'true'}
          aria-label={markdown ? `Preview ${label}` : `Download ${label}`}
          aria-busy={!markdown && busy ? true : undefined}
          disabled={!markdown && busy}
          onClick={() => {
            if (markdown) {
              onOpenMarkdownPreview?.({ handleId, filename, mimeType });
              return;
            }
            download();
          }}
        >
          {label}
        </button>
        {markdown ? (
          <button
            type="button"
            className={htmlCss.FileDownload}
            data-native-timeline-file-download="true"
            aria-label={`Download ${label}`}
            aria-busy={busy ? true : undefined}
            disabled={busy}
            onClick={download}
          >
            Download
          </button>
        ) : null}
        {busy && progressVisible ? (
          <NativeTimelineFileSaveProgress state={save} label={label} />
        ) : null}
      </Box>
      <NativeTimelineFileSaveResult handleId={handleId} state={save} onRetry={download} />
    </Box>
  );
};

// Media the user chose to load while auto-loading is off. Rows remount as
// they scroll, so the choice lives outside them for the session.
const nativeTimelineRequestedMediaLoads = new Set<string>();
// Images and videos the webview could not show. A remounted row goes straight
// to the file chip instead of loading, failing and changing height again.
const nativeTimelineFailedMediaLoads = new Set<string>();

/** The placeholder keeps the media's own box so loading it does not shift rows. */
const nativeTimelineDeferredMediaStyle = (
  media: NativeTimelineMediaHandle
): React.CSSProperties => {
  const reserved = reservedNativeTimelineMediaSize(
    media.width,
    media.height,
    media.width
      ? Math.min(media.width, NATIVE_TIMELINE_MEDIA_MAX_PX)
      : NATIVE_TIMELINE_MEDIA_MAX_PX,
    media.height
      ? Math.min(media.height, NATIVE_TIMELINE_MEDIA_MAX_PX)
      : NATIVE_TIMELINE_MEDIA_MAX_PX
  );
  return reserved
    ? { width: reserved.width, height: reserved.height }
    : { width: 240, height: 135 };
};

const NativeTimelineMedia = ({
  media,
  messageType,
  filename,
  caption,
  formattedCaption,
  sticker,
  roomId,
  eventId,
  senderId,
  originServerTs,
  onOpenMarkdownPreview,
  onOpenMediaViewer,
}: {
  media?: NativeTimelineMediaHandle;
  messageType?: string;
  filename?: string;
  caption?: string;
  formattedCaption?: string;
  sticker?: boolean;
  roomId?: string;
  eventId?: string;
  senderId?: string;
  originServerTs?: number;
  onOpenMarkdownPreview?: (file: NativeTimelineFilePreviewTarget) => void;
  onOpenMediaViewer?: (target: NativeTimelineMediaViewerTarget) => void;
}) => {
  const [mediaAutoLoad] = useSetting(settingsAtom, 'mediaAutoLoad');
  const [loadRequested, setLoadRequested] = useState(() =>
    media?.handleId ? nativeTimelineRequestedMediaLoads.has(media.handleId) : false
  );
  const [loadFailed, setLoadFailed] = useState(() =>
    media?.handleId ? nativeTimelineFailedMediaLoads.has(media.handleId) : false
  );
  const markLoadFailed = () => {
    if (media?.handleId) nativeTimelineFailedMediaLoads.add(media.handleId);
    setLoadFailed(true);
  };
  const mediaSrc = media ? nativeTimelineMediaSrc(media) : undefined;
  const reservedBox = sticker ? NATIVE_TIMELINE_STICKER_MAX_PX : NATIVE_TIMELINE_MEDIA_MAX_PX;
  // "Load Media Automatically" off: images and videos wait for a click, and
  // audio downloads only when played.
  const deferVisualMedia =
    !mediaAutoLoad && !loadRequested && (messageType === 'image' || messageType === 'video');
  const captionView = caption ? (
    formattedCaption ? (
      <NativeFormattedBody html={formattedCaption} fallbackBody={caption} />
    ) : (
      <Text size="T300" style={{ whiteSpace: 'pre-wrap', lineHeight: 1.55 }}>
        {caption}
      </Text>
    )
  ) : null;
  if (messageType === 'file') {
    if (!media?.handleId) return captionView;
    return (
      <Box direction="Column" gap="100">
        <NativeTimelineFileChip
          handleId={media.handleId}
          filename={filename}
          mimeType={media.mimeType}
          onOpenMarkdownPreview={onOpenMarkdownPreview}
        />
        {captionView}
        {media.mimeType ? (
          <Text size="T200" className={htmlCss.Metadata}>
            {media.mimeType}
          </Text>
        ) : null}
      </Box>
    );
  }
  if (!mediaSrc) {
    if (sticker) return <Text size="T300">Sticker media is unavailable.</Text>;
    const reserved = reservedNativeTimelineMediaSize(
      media?.width,
      media?.height,
      media?.width ? Math.min(media.width, reservedBox) : reservedBox,
      media?.height ? Math.min(media.height, reservedBox) : reservedBox
    );
    if (reserved && (messageType === 'image' || messageType === 'video')) {
      return <div style={{ width: reserved.width, height: reserved.height }} aria-hidden />;
    }
    return null;
  }
  if (sticker) {
    return <img src={mediaSrc} alt="Sticker" style={mediaStyle(media, reservedBox)} />;
  }
  if (deferVisualMedia && media) {
    const kind = messageType === 'video' ? 'video' : 'image';
    const label = filename?.trim() || caption?.trim() || kind;
    return (
      <Box direction="Column" gap="100">
        <button
          type="button"
          className={htmlCss.MediaLoadPlaceholder}
          style={nativeTimelineDeferredMediaStyle(media)}
          aria-label={`Load ${kind}: ${label}`}
          data-native-timeline-media-deferred={kind}
          onClick={() => {
            nativeTimelineRequestedMediaLoads.add(media.handleId);
            setLoadRequested(true);
          }}
        >
          <Icon src={kind === 'video' ? Icons.Play : Icons.Photo} size="200" />
          <Text as="span" size="B300">
            {kind === 'video' ? 'Load video' : 'Load image'}
          </Text>
        </button>
        {captionView}
      </Box>
    );
  }
  const visualKind =
    messageType === 'image' ? 'image' : messageType === 'video' ? 'video' : undefined;
  const visualLabel =
    caption?.trim() || filename?.trim() || (visualKind === 'video' ? 'Video' : 'Image');
  if (visualKind && media && loadFailed) {
    // The webview could not show it; the file is still there to save.
    return (
      <Box direction="Column" gap="100" data-native-timeline-media-failed={visualKind}>
        <NativeTimelineFileChip
          handleId={media.handleId}
          filename={filename}
          mimeType={media.mimeType}
        />
        {captionView}
        <Text size="T200" className={htmlCss.Metadata}>
          {visualKind === 'video'
            ? 'This video could not be played here.'
            : 'This image could not be shown here.'}
        </Text>
      </Box>
    );
  }
  const openViewer =
    visualKind && media && onOpenMediaViewer
      ? (event: React.MouseEvent<HTMLButtonElement>) =>
          onOpenMediaViewer({
            kind: visualKind,
            handleId: media.handleId,
            label: visualLabel,
            filename,
            mimeType: media.mimeType,
            opener: event.currentTarget,
          })
      : undefined;
  if (messageType === 'image') {
    const inlineSrc = media ? nativeTimelineInlineImageSrc(media, reservedBox) : undefined;
    const image = (
      <img
        src={inlineSrc ?? mediaSrc}
        alt={caption || filename || 'Image'}
        style={mediaStyle(media)}
        onError={markLoadFailed}
      />
    );
    return (
      <Box direction="Column" gap="100">
        {openViewer && media ? (
          <button
            type="button"
            className={htmlCss.MediaOpenButton}
            aria-label={`Open image: ${visualLabel}`}
            data-native-timeline-media-open={media.handleId}
            onClick={openViewer}
          >
            {image}
          </button>
        ) : (
          image
        )}
        {captionView}
      </Box>
    );
  }
  if (messageType === 'audio' && media) {
    return (
      <Box direction="Column" gap="100">
        <NativeAudioPlayer
          src={mediaSrc}
          media={media}
          preload={mediaAutoLoad ? undefined : 'none'}
          filename={filename}
          roomId={roomId}
          eventId={eventId}
          senderId={senderId}
          originServerTs={originServerTs}
        />
        {captionView}
      </Box>
    );
  }
  if (messageType === 'video') {
    // A click on the video belongs to its own controls; the viewer opens from
    // a corner button instead.
    return (
      <Box direction="Column" gap="100">
        <div className={htmlCss.MediaVideoFrame}>
          {/* Matrix media metadata does not provide a captions track. */}
          {/* eslint-disable-next-line jsx-a11y/media-has-caption */}
          <video
            src={mediaSrc}
            controls
            style={mediaStyle(media)}
            onError={markLoadFailed}
            {...(media?.durationMs ? { 'data-duration-ms': String(media.durationMs) } : {})}
          />
          {openViewer && media ? (
            <IconButton
              className={htmlCss.MediaExpandButton}
              variant="SurfaceVariant"
              fill="Soft"
              size="300"
              radii="300"
              aria-label={`Open video: ${visualLabel}`}
              data-native-timeline-media-open={media.handleId}
              onClick={openViewer}
            >
              <Icon src={Icons.Eye} size="100" />
            </IconButton>
          ) : null}
        </div>
        {captionView}
      </Box>
    );
  }
  return null;
};

const NativeTimelineSenderAvatar = ({ row }: { row: NativeTimelineViewRow }) => {
  const senderId = rowSenderId(row) ?? '';
  const displayName = displayNameForRow(row);
  const onPermalink = useNativePermalink();
  const avatar = (
    <Avatar className={htmlCss.TimelineAvatar} size="300" radii="400">
      <UserAvatar
        userId={senderId}
        src={rowSenderAvatarUrl(row)}
        alt={displayName}
        renderFallback={() => (
          <Text as="span" size="T200" style={{ textTransform: 'uppercase' }}>
            {nameInitials(displayName)}
          </Text>
        )}
      />
    </Avatar>
  );
  if (!onPermalink || !senderId) return avatar;
  // A pointer target only: the name beside it is the control keyboard and
  // screen-reader users reach, and it opens the same profile.
  return (
    <button
      type="button"
      className={htmlCss.SenderAvatarButton}
      tabIndex={-1}
      aria-hidden="true"
      data-native-timeline-sender-avatar={senderId}
      onClick={(evt) => onPermalink({ kind: 'user', userId: senderId }, evt.currentTarget)}
    >
      {avatar}
    </button>
  );
};

/**
 * The sender's name above a message. Where the timeline can open profiles
 * (a room or thread, not a bare harness) it is a button that opens the
 * sender's profile, with Message, Mention and the member actions.
 */
const NativeTimelineSenderName = ({
  row,
  name,
  style,
}: {
  row: NativeTimelineViewRow;
  name: string;
  style?: React.CSSProperties;
}) => {
  const senderId = rowSenderId(row);
  const onPermalink = useNativePermalink();
  const label = (
    <Text as="span" size="T300" className={htmlCss.SenderName} style={style}>
      {name}
    </Text>
  );
  if (!onPermalink || !senderId) return label;
  return (
    <button
      type="button"
      className={htmlCss.SenderButton}
      aria-haspopup="dialog"
      data-native-timeline-sender={senderId}
      onClick={(evt) => onPermalink({ kind: 'user', userId: senderId }, evt.currentTarget)}
    >
      {label}
    </button>
  );
};

/**
 * A message's time beside the sender (time only, `2:03 PM`; the day heading
 * carries the date). Hovering the time itself shows the full date and time
 * beside it; the message text never gets a tooltip.
 */
const NativeTimelineTimestamp = ({
  ts,
  hour24Clock,
  dateFormatString,
}: {
  ts: number;
  hour24Clock: boolean;
  dateFormatString: string;
}) => (
  // On the sender's line, growing up from the time's bottom edge, so it never
  // covers message text.
  <TooltipProvider
    position="Right"
    align="End"
    offset={4}
    tooltip={
      <Tooltip>
        <Text size="T200">{timeFull(ts, hour24Clock, dateFormatString)}</Text>
      </Tooltip>
    }
  >
    {(triggerRef) => (
      <Time
        compact
        ref={triggerRef}
        ts={ts}
        hour24Clock={hour24Clock}
        dateFormatString={dateFormatString}
      />
    )}
  </TooltipProvider>
);

/**
 * A grouped row draws no time: the only visible time is the one beside the
 * sender. Screen readers still read each message's full date and time here.
 * Through 3.1.1 a short time was revealed here on hover; restoring it means
 * drawing a time in this gutter cell again (and widening `MessageGutter` to fit).
 */
const NativeTimelineGroupedTime = ({
  ts,
  hour24Clock,
  dateFormatString,
}: {
  ts: number;
  hour24Clock: boolean;
  dateFormatString: string;
}) => (
  <time
    dateTime={new Date(ts).toISOString()}
    className={htmlCss.VisuallyHidden}
    data-native-timeline-grouped-time="true"
  >
    {timeFull(ts, hour24Clock, dateFormatString)}
  </time>
);

const NativeTimelineReplySurface = ({
  reply,
  onFocusEvent,
}: {
  reply?: NativeTimelineReplyPreview;
  onFocusEvent: (eventId: string) => void;
}) =>
  reply ? (
    <ReplyQuote
      as="button"
      type="button"
      onClick={() => onFocusEvent(reply.eventId)}
      className={htmlCss.ReplySurface}
      aria-label={`Open message from ${reply.senderName}`}
      senderName={reply.senderName}
      body={reply.body}
    />
  ) : null;

/**
 * The start of a room's history (and the whole view while a room is empty):
 * what the room is, so the first message has somewhere to land.
 */
const NativeTimelineIntro = ({ roomId }: { roomId: string }) => {
  const { t } = useTranslation();
  const summary = useNativeRoomSummary(roomId);
  const name = summary?.name || summary?.canonicalAlias || undefined;
  const direct = Boolean(summary?.isDirect);
  const heading = name
    ? direct
      ? t('modernization.timeline.intro_direct', {
          name,
          defaultValue: 'This is the start of your conversation with {{name}}',
        })
      : t('modernization.timeline.intro_room', {
          name,
          defaultValue: 'This is the start of #{{name}}',
        })
    : t('modernization.timeline.intro_generic', 'This is the beginning of the conversation');
  return (
    <div className={htmlCss.TimelineIntro} data-native-timeline-intro="true">
      <Avatar size="500" radii="400" className={htmlCss.TimelineIntroGlyph}>
        <Icon src={direct ? Icons.User : Icons.Hash} size="400" />
      </Avatar>
      <Text as="h2" className={htmlCss.TimelineIntroHeading}>
        {heading}
      </Text>
      <Text className={htmlCss.TimelineIntroCaption}>
        {t(
          'modernization.timeline.intro_caption',
          'Messages you send here are the first in its history.'
        )}
      </Text>
    </div>
  );
};

const NativeTimelineThreadSurface = ({
  threadRoot,
  thread,
  activeThreadRoot,
  onOpenThread,
}: {
  threadRoot?: string;
  thread?: NativeTimelineThreadSummary;
  activeThreadRoot?: string;
  onOpenThread: (rootEventId: string, latestEventId?: string) => void;
}) => {
  const display = useNativeThreadDisplay();
  const rootEventId = thread?.rootEventId ?? threadRoot;
  if (!rootEventId) return null;
  if (activeThreadRoot === rootEventId) return null;
  if (display?.mode === 'inline' && thread && !activeThreadRoot) {
    return <NativeInlineThread display={display} thread={thread} />;
  }
  const latestEventId = nativeThreadFocusEventId(thread);
  return (
    <Button size="300" fill="Soft" onClick={() => onOpenThread(rootEventId, latestEventId)}>
      {thread ? (
        <>
          Thread · {thread.replyCount} {thread.replyCount === 1 ? 'reply' : 'replies'}
          {thread.latestEventId ? ' · open latest' : ' · open root'}
        </>
      ) : (
        'Thread reply · open thread'
      )}
    </Button>
  );
};

const NativeTimelineReactionPills = ({
  roomId,
  reactions,
  enabled,
  onReaction,
  onViewReactions,
}: {
  roomId: string;
  reactions?: NativeTimelineReaction[];
  enabled: boolean;
  onReaction: (key: string) => void;
  onViewReactions?: (key: string) => void;
}) => {
  const names = useReactionSenderNames();
  const [emojiBoardAnchor, setEmojiBoardAnchor] = useState<RectCords>();
  const imagePackRooms = useMemo(() => [roomId], [roomId]);
  if (!reactions?.length) return null;
  const ownUserId = getMyUserId() ?? undefined;
  const pick = (key: string) => {
    onReaction(key);
    setEmojiBoardAnchor(undefined);
  };
  return (
    <Box gap="100" wrap="Wrap" alignItems="Center">
      {reactions.map((reaction) => {
        const summary = reactionSendersSummary({
          reactionKey: reaction.key,
          count: reaction.count,
          senderIds: (reaction.senders ?? []).map((sender) => sender.userId),
          names,
          ownUserId,
        });
        // Right-click, Shift+F10 or the context-menu key opens the full list.
        const viewHint = onViewReactions ? ' Open its context menu to see everyone.' : '';
        return (
          <TooltipProvider
            key={reaction.key}
            position="Top"
            offset={4}
            tooltip={
              <Tooltip style={{ maxWidth: toRem(280) }}>
                <Text size="T200">{summary}</Text>
              </Tooltip>
            }
          >
            {(triggerRef) => (
              // A disabled button gets no pointer events, so the tooltip and
              // the right-click list hang off this wrapper instead.
              <span
                ref={triggerRef}
                data-reaction-key={reaction.key}
                onContextMenu={(event) => {
                  if (!onViewReactions) return;
                  event.preventDefault();
                  event.stopPropagation();
                  onViewReactions(reaction.key);
                }}
              >
                <button
                  type="button"
                  className={`${htmlCss.ReactionPill}${reaction.own ? ` ${htmlCss.ReactionPillOwn}` : ''}`}
                  aria-pressed={reaction.own}
                  disabled={!enabled}
                  aria-label={`${summary}.${viewHint}`}
                  onClick={() => enabled && onReaction(reaction.key)}
                  style={enabled ? undefined : { pointerEvents: 'none' }}
                >
                  <span className={htmlCss.ReactionEmoji}>{reaction.key}</span>
                  {reaction.count}
                </button>
              </span>
            )}
          </TooltipProvider>
        );
      })}
      {enabled && (
        <PopOut
          anchor={emojiBoardAnchor}
          position="Top"
          align="Start"
          content={
            <EmojiBoard
              imagePackRooms={imagePackRooms}
              addToRecentEmoji={false}
              onEmojiSelect={pick}
              onCustomEmojiSelect={pick}
              requestClose={() => setEmojiBoardAnchor(undefined)}
            />
          }
        >
          <button
            type="button"
            className={`${htmlCss.ReactionPill} ${htmlCss.AddReactionPill}`}
            title="Add reaction"
            aria-label="Add reaction"
            aria-haspopup="dialog"
            aria-expanded={Boolean(emojiBoardAnchor)}
            data-native-timeline-add-reaction="true"
            onClick={(event) => setEmojiBoardAnchor(event.currentTarget.getBoundingClientRect())}
          >
            <Icon src={Icons.SmilePlus} size="100" />
          </button>
        </PopOut>
      )}
    </Box>
  );
};

const NativeTimelinePollAnswers = ({
  answers,
  maximumSelections,
  canVote,
  closed,
  onVote,
}: {
  answers: NativeTimelinePollAnswer[];
  maximumSelections: number;
  canVote: boolean;
  closed: boolean;
  onVote: (answerIds: string[]) => Promise<boolean>;
}) => {
  const original = useMemo(
    () => new Set(answers.filter((answer) => answer.own).map((answer) => answer.id)),
    [answers]
  );
  const available = useMemo(() => new Set(answers.map((answer) => answer.id)), [answers]);
  const [selection, setSelection] = useState<Set<string>>(original);
  const [submitting, setSubmitting] = useState(false);
  const submittingRef = useRef(false);
  const pendingSelectionRef = useRef<string | undefined>(undefined);
  const pollDispatchSettledRef = useRef(false);
  const pollProjectionObservedRef = useRef(false);
  const pollMountedRef = useRef(true);

  useEffect(() => setSelection(original), [original]);
  useEffect(() => {
    if (
      pendingSelectionRef.current !== undefined &&
      pendingSelectionRef.current === canonicalPollSelection([...original])
    ) {
      pollProjectionObservedRef.current = true;
      if (pollDispatchSettledRef.current) {
        pendingSelectionRef.current = undefined;
        pollDispatchSettledRef.current = false;
        pollProjectionObservedRef.current = false;
        submittingRef.current = false;
        setSubmitting(false);
      }
    }
  }, [original]);
  useEffect(() => {
    pollMountedRef.current = true;
    return () => {
      pollMountedRef.current = false;
    };
  }, []);

  const submit = async (answerIds: string[]) => {
    if (submittingRef.current) return;
    submittingRef.current = true;
    setSubmitting(true);
    pendingSelectionRef.current = canonicalPollSelection(answerIds);
    pollDispatchSettledRef.current = false;
    pollProjectionObservedRef.current = false;
    const accepted = await onVote(answerIds);
    if (accepted) {
      // Action readback proves the send, while the poll projection remains
      // the authority for selected answers. Keep the controls locked until
      // that exact state arrives rather than enabling a stale second vote.
      pollDispatchSettledRef.current = true;
      if (pollProjectionObservedRef.current) {
        pendingSelectionRef.current = undefined;
        pollDispatchSettledRef.current = false;
        pollProjectionObservedRef.current = false;
        submittingRef.current = false;
        if (pollMountedRef.current) setSubmitting(false);
      }
      return;
    }
    pendingSelectionRef.current = undefined;
    pollDispatchSettledRef.current = false;
    pollProjectionObservedRef.current = false;
    submittingRef.current = false;
    if (pollMountedRef.current) setSubmitting(false);
  };
  const submission = nativePollSubmission(
    selection,
    original,
    available,
    maximumSelections,
    canVote,
    closed
  );

  return (
    <Box direction="Column" gap="100">
      {answers.map((answer) => {
        const selected = selection.has(answer.id);
        return (
          <Button
            key={answer.id}
            size="300"
            variant={selected ? 'Primary' : 'Secondary'}
            fill="Soft"
            disabled={!canVote || closed || submitting}
            aria-pressed={selected}
            onClick={() => {
              const next = toggleNativePollSelection(
                selection,
                answer.id,
                available,
                maximumSelections
              );
              setSelection(next);
              if (maximumSelections === 1) {
                const immediate = nativePollSubmission(
                  next,
                  original,
                  available,
                  maximumSelections,
                  canVote,
                  closed
                );
                if (immediate) void submit(immediate);
              }
            }}
          >
            {answer.text} ({answer.voteCount})
          </Button>
        );
      })}
      {maximumSelections > 1 && submission ? (
        <Button
          size="300"
          variant="Primary"
          fill="Solid"
          disabled={submitting}
          onClick={() => void submit(submission)}
        >
          {submission.length === 0 ? 'Clear vote' : 'Submit vote'}
        </Button>
      ) : null}
    </Box>
  );
};

const NativeTimelineRowImpl = ({
  row,
  grouped,
  groupsNext,
  roomId,
  sessionGeneration,
  pinnedEventIds,
  sourceEncryptionStatus,
  roomIsDirect,
  roomJoinRule,
  onActionError,
  onFocusEvent,
  onViewReactions,
  onOpenThread,
  activeThreadRoot,
  onOpenMarkdownPreview,
  onOpenMediaViewer,
  editing,
  onEditingChange,
  restoreFocusAfterEdit,
  ownQuestionReply,
}: NativeTimelineRowProps) => {
  const [declinePending, setDeclinePending] = useState(false);
  const declinePendingRef = useRef(false);
  const rowMountedRef = useRef(true);
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');
  const [legacyUsernameColor] = useSetting(settingsAtom, 'legacyUsernameColor');
  const [inlineGifLinks] = useSetting(settingsAtom, 'inlineGifLinks');
  const [xEmbeds] = useSetting(settingsAtom, 'xEmbeds');
  const [facebookEmbeds] = useSetting(settingsAtom, 'facebookEmbeds');
  const { t } = useTranslation();
  // Lowercase "(edited)" inline after the body, at meta size, as on iOS.
  const editedMarker = (
    <span className={htmlCss.EditedMarker} data-native-timeline-edited="true">
      {t('modernization.timeline.edited', '(edited)')}
    </span>
  );
  // "Legacy Username Color": per-user palette instead of the heading colour.
  const senderNameStyle = legacyUsernameColor
    ? { color: colorMXID(rowSenderId(row) ?? '') }
    : undefined;
  const surface = hasMessageSurface(row.kind);
  const rowClassName = htmlCss.MessageRow({
    surface,
    grouped: surface && grouped,
    groupsNext: surface && groupsNext,
  });
  const capabilities = rowCapabilities(row);
  // Hermes treats its seeded terminal reaction keys as approval decisions.
  // For a Core-classified approval prompt those reactions must therefore flow
  // only through `decideAgentApprovalWithNativeOwner`; the ordinary emoji rail
  // and aggregate pills would otherwise bypass Core eligibility/expiry checks.
  const approvalOwnsReactionActions = row.kind === 'message' && Boolean(row.isAgentApproval);
  const genericReactionCapabilities =
    approvalOwnsReactionActions && capabilities ? { ...capabilities, react: false } : capabilities;
  const eventId = rowEventId(row);
  const originServerTs = rowOriginServerTs(row);
  const pinned = isNativeTimelineEventPinned(pinnedEventIds, eventId);
  useEffect(() => {
    rowMountedRef.current = true;
    return () => {
      rowMountedRef.current = false;
    };
  }, []);
  const runReaction = (key: string) => {
    if (!eventId || !genericReactionCapabilities?.react) return;
    const reactions =
      row.kind === 'sticker'
        ? (row.reactions ?? [])
        : 'reactions' in row
          ? (row.reactions ?? [])
          : [];
    // The emoji board may pick another spelling of a pill already shown
    // ("❤" for "❤️"); core toggles the pill, so read ownership from it.
    const projected = findReactionByKey(reactions, key);
    if (projected !== undefined && projected.own === undefined) {
      onActionError('Reaction ownership is unavailable.');
      return;
    }
    const expectedOwn = !(projected?.own ?? false);
    const actionKey = nativeTimelineActionFlightKey(
      sessionGeneration,
      roomId,
      eventId,
      // One flight per emoji, whichever spelling was picked.
      `reaction:${foldReactionKey(key)}`
    );
    if (!beginNativeTimelineAction(sessionGeneration, actionKey)) {
      onActionError('That reaction is already in progress.');
      return;
    }
    nativeReactionFlights.prepare(actionKey, key, expectedOwn);
    void toggleReactionWithNativeOwner({ roomId, eventId, key, expectedOwn })
      .then(() => {
        if (nativeReactionFlights.settleDispatch(actionKey, true)) {
          nativeTimelineActionsInFlight.delete(actionKey);
        }
      })
      .catch((error) => {
        onActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.reaction));
        nativeReactionFlights.settleDispatch(actionKey, false);
        nativeTimelineActionsInFlight.delete(actionKey);
      });
  };
  const runDecline = async () => {
    if (!eventId || !capabilities?.declineCall || declinePendingRef.current) return;
    const actionKey = nativeTimelineActionFlightKey(
      sessionGeneration,
      roomId,
      eventId,
      'call_decline'
    );
    if (!beginNativeTimelineAction(sessionGeneration, actionKey)) {
      onActionError('That call decline is already in progress.');
      return;
    }
    declinePendingRef.current = true;
    setDeclinePending(true);
    try {
      const result = await callDeclineWithNativeTimelineOwner(
        { roomId, eventId },
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
      if (result === 'unavailable') onActionError(TIMELINE_ACTION_FAILED.callDecline);
    } catch (error) {
      onActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.callDecline));
    } finally {
      nativeTimelineActionsInFlight.delete(actionKey);
      declinePendingRef.current = false;
      if (rowMountedRef.current) setDeclinePending(false);
    }
  };
  const runPollVote = async (answerIds: string[]): Promise<boolean> => {
    if (!eventId || !capabilities?.vote) return false;
    const actionKey = nativeTimelineActionFlightKey(
      sessionGeneration,
      roomId,
      eventId,
      'poll_vote'
    );
    if (!beginNativeTimelineAction(sessionGeneration, actionKey)) {
      onActionError('That poll vote is already in progress.');
      return false;
    }
    nativePollFlights.bindSession(sessionGeneration);
    nativePollFlights.prepare(actionKey, answerIds);
    try {
      await pollVoteWithNativeTimelineAction({ roomId, eventId, answerIds });
      if (nativePollFlights.settleDispatch(actionKey, true)) {
        nativeTimelineActionsInFlight.delete(actionKey);
      }
      return true;
    } catch (error) {
      onActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.pollVote));
      nativePollFlights.settleDispatch(actionKey, false);
      nativeTimelineActionsInFlight.delete(actionKey);
      return false;
    }
  };
  useEffect(() => {
    if (row.kind !== 'poll' || !eventId) return;
    const actionKey = nativeTimelineActionFlightKey(
      sessionGeneration,
      roomId,
      eventId,
      'poll_vote'
    );
    if (
      nativePollFlights.observeProjection(
        actionKey,
        (row.answers ?? []).filter((answer) => answer.own).map((answer) => answer.id)
      )
    ) {
      nativeTimelineActionsInFlight.delete(actionKey);
    }
  }, [eventId, roomId, row, sessionGeneration]);
  useEffect(() => {
    if (!eventId) return;
    const reactions =
      row.kind === 'sticker'
        ? (row.reactions ?? [])
        : 'reactions' in row
          ? (row.reactions ?? [])
          : [];
    const actionPrefix = nativeTimelineActionFlightKey(
      sessionGeneration,
      roomId,
      eventId,
      'reaction:'
    );
    for (const completed of nativeReactionFlights.observeEventProjection(actionPrefix, reactions)) {
      nativeTimelineActionsInFlight.delete(completed);
    }
  }, [eventId, roomId, row, sessionGeneration]);
  const unsentDelivery = nativeTimelineUnsentDelivery(nativeTimelineEchoFields(row));
  const shield = nativeTimelineShieldPresentation(nativeTimelineRowShield(row));
  const [unsentPending, setUnsentPending] = useState(() =>
    unsentDelivery?.transactionId
      ? nativeLocalEchoActions.isPending(roomId, unsentDelivery.transactionId)
      : false
  );
  const runUnsentAction = (
    transactionId: string,
    run: () => Promise<NativeLocalEchoActionResult>
  ) => {
    if (nativeLocalEchoActions.isPending(roomId, transactionId)) return;
    setUnsentPending(true);
    void run().then((result) => {
      // A press ignored by the guard leaves the first press to finish.
      if (result.status === 'ignored') return;
      if (result.status === 'error') onActionError(result.message);
      if (rowMountedRef.current) setUnsentPending(false);
    });
  };
  const discardUnsent = (transactionId: string) =>
    runUnsentAction(transactionId, () =>
      runNativeLocalEchoDiscard(nativeLocalEchoActions, roomId, transactionId)
    );
  const retryUnsent = (transactionId: string) =>
    runUnsentAction(transactionId, () =>
      runNativeLocalEchoRetry(nativeLocalEchoActions, roomId, transactionId)
    );
  const rowViewReactions = nativeReactionsForViewer('reactions' in row ? row.reactions : undefined);
  const openReactionViewer = (initialKey?: string) => {
    if (!eventId) return;
    onViewReactions({
      eventId,
      initialKey,
      reactions: rowViewReactions,
    });
  };

  switch (row.kind) {
    case 'message': {
      const isEmote = row.messageType === 'emote';
      const agentPayload = parseNativeTimelineAgentCard(row.agentCardJson);
      const approvalPrompt = row.isAgentApproval
        ? formatCoreAgentApprovalPrompt(row.body)
        : undefined;
      const agentQuestion = approvalPrompt ? undefined : row.agentQuestion;
      const embedsAllowed =
        !approvalPrompt &&
        !agentQuestion &&
        !agentPayload &&
        !shouldSkipMessageUnfurl({ messageType: row.messageType, hasMedia: Boolean(row.media) });
      const inlineGif =
        embedsAllowed && inlineGifLinks && !row.formattedBody && !isEmote
          ? messageInlineGif(row.body)
          : undefined;
      const embedUrl =
        embedsAllowed && (xEmbeds || facebookEmbeds) && !inlineGif
          ? firstTimelinePreviewUrl(row.body, row.formattedBody)
          : undefined;
      const xPostUrl = embedUrl && xEmbeds && xStatusId(embedUrl) ? embedUrl : undefined;
      const fbVideoUrl =
        embedUrl && !xPostUrl && facebookEmbeds && facebookVideoUrl(embedUrl)
          ? embedUrl
          : undefined;
      const editableInPlace =
        Boolean(eventId) &&
        !row.media &&
        !approvalPrompt &&
        !agentQuestion &&
        !agentPayload &&
        isNativeTextEditable(row.messageType);
      const editingInPlace = editing && editableInPlace && eventId !== undefined;
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            body: row.body,
            formattedBody: row.formattedBody,
            senderName: displayNameForRow(row),
            forwardTransport: row.forwardTransport,
            capabilities: genericReactionCapabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
            onEdit: editableInPlace ? () => onEditingChange(eventId) : undefined,
          }}
          label={timelineMessageLabel(displayNameForRow(row), row.body)}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <div className={htmlCss.MessageSwipeSurface}>
            <Box
              direction="Column"
              gap="100"
              className={`${rowClassName} ${htmlCss.MessageSwipeContent}`}
            >
              <Box gap="300" alignItems="Start">
                <Box
                  direction="Column"
                  alignItems="Center"
                  className={htmlCss.MessageGutter}
                  data-native-timeline-gutter="true"
                >
                  {grouped ? (
                    originServerTs ? (
                      <NativeTimelineGroupedTime
                        ts={originServerTs}
                        hour24Clock={hour24Clock}
                        dateFormatString={dateFormatString}
                      />
                    ) : null
                  ) : (
                    <NativeTimelineSenderAvatar row={row} />
                  )}
                </Box>
                <Box direction="Column" gap="100" grow="Yes" style={{ minWidth: 0 }}>
                  {grouped ? null : (
                    <Box gap="200" alignItems="Baseline" className={htmlCss.Metadata}>
                      <NativeTimelineSenderName
                        row={row}
                        name={displayNameForRow(row)}
                        style={senderNameStyle}
                      />
                      {originServerTs ? (
                        <NativeTimelineTimestamp
                          ts={originServerTs}
                          hour24Clock={hour24Clock}
                          dateFormatString={dateFormatString}
                        />
                      ) : null}
                      {pinned ? (
                        <Text size="T200" className={htmlCss.Metadata}>
                          Pinned
                        </Text>
                      ) : null}
                    </Box>
                  )}
                  <NativeTimelineReplySurface reply={row.reply} onFocusEvent={onFocusEvent} />
                  {approvalPrompt && eventId ? (
                    <AgentApprovalCard
                      prompt={approvalPrompt}
                      target={{
                        roomId,
                        eventId,
                        canSendReaction: capabilities?.react,
                        coreEligible: true,
                        decision: row.agentApprovalDecision,
                        expiresAt: originServerTs
                          ? originServerTs + approvalPrompt.ttlMs
                          : undefined,
                      }}
                    />
                  ) : agentQuestion ? (
                    <AgentQuestionCard
                      question={agentQuestion}
                      target={eventId ? { roomId, eventId } : undefined}
                      ownReplyBody={ownQuestionReply}
                    />
                  ) : agentPayload ? (
                    <ErrorBoundary fallback={<Text size="T300">Agent output unavailable</Text>}>
                      <React.Suspense
                        fallback={<Spinner size="200" aria-label="Loading agent output" />}
                      >
                        <HermesAgentCard payload={agentPayload} />
                      </React.Suspense>
                    </ErrorBoundary>
                  ) : row.media ? null : editingInPlace ? (
                    <NativeTimelineMessageEditor
                      roomId={roomId}
                      eventId={eventId}
                      body={row.body}
                      formattedBody={row.formattedBody}
                      messageType={row.messageType}
                      onClose={() => onEditingChange(undefined)}
                      restoreFocus={restoreFocusAfterEdit}
                    />
                  ) : (
                    <div className={htmlCss.MessageBody}>
                      {inlineGif ? (
                        <NativeInlineGif gif={inlineGif} />
                      ) : row.formattedBody ? (
                        <NativeFormattedBody
                          html={row.formattedBody}
                          fallbackBody={row.body}
                          style={{
                            fontStyle: isEmote ? 'italic' : undefined,
                          }}
                          after={row.edited ? editedMarker : undefined}
                        />
                      ) : (
                        <NativePlainMessageBody
                          body={isEmote ? `* ${row.body}` : row.body}
                          style={{
                            whiteSpace: 'pre-wrap',
                            fontWeight: 400,
                            lineHeight: 1.47,
                            fontStyle: isEmote ? 'italic' : undefined,
                          }}
                          after={row.edited ? editedMarker : undefined}
                        />
                      )}
                      {row.edited && inlineGif ? editedMarker : null}
                    </div>
                  )}
                  {xPostUrl ? <NativeXPostEmbed url={xPostUrl} /> : null}
                  {fbVideoUrl ? <NativeFacebookVideoEmbed url={fbVideoUrl} /> : null}
                  <NativeTimelineLinkUnfurl
                    body={row.body}
                    formattedBody={row.formattedBody}
                    messageType={row.messageType}
                    hasMedia={Boolean(row.media)}
                    isDirect={roomIsDirect}
                    joinRule={roomJoinRule}
                    skip={Boolean(
                      approvalPrompt ||
                      agentQuestion ||
                      agentPayload ||
                      inlineGif ||
                      xPostUrl ||
                      fbVideoUrl
                    )}
                  />
                  <NativeTimelineThreadSurface
                    threadRoot={row.threadRoot}
                    thread={row.thread}
                    activeThreadRoot={activeThreadRoot}
                    onOpenThread={onOpenThread}
                  />
                  <NativeTimelineMedia
                    media={row.media}
                    messageType={row.messageType}
                    filename={row.mediaFilename}
                    caption={row.mediaCaption}
                    formattedCaption={row.formattedBody}
                    roomId={roomId}
                    eventId={row.eventId}
                    senderId={row.senderId}
                    originServerTs={row.originServerTs}
                    onOpenMarkdownPreview={onOpenMarkdownPreview}
                    onOpenMediaViewer={onOpenMediaViewer}
                  />
                  <NativeTimelineReactionPills
                    roomId={roomId}
                    reactions={row.reactions}
                    enabled={Boolean(genericReactionCapabilities?.react)}
                    onReaction={runReaction}
                    onViewReactions={openReactionViewer}
                  />
                </Box>
              </Box>
            </Box>
          </div>
        </NativeTimelineRowActionSurface>
      );
    }
    case 'membership':
    case 'state':
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box className={`${rowClassName} ${htmlCss.SystemRow}`}>
            <Text size="T300">{row.summary}</Text>
          </Box>
        </NativeTimelineRowActionSurface>
      );
    case 'poll':
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box direction="Column" gap="100" className={rowClassName}>
            {originServerTs ? (
              <NativeTimelineTimestamp
                ts={originServerTs}
                hour24Clock={hour24Clock}
                dateFormatString={dateFormatString}
              />
            ) : null}
            <NativeTimelineReplySurface reply={row.reply} onFocusEvent={onFocusEvent} />
            <Text size="L400">{row.question}</Text>
            <Text size="T300">{row.closed ? 'Poll closed' : 'Poll open'}</Text>
            <NativeTimelinePollAnswers
              answers={row.answers ?? []}
              maximumSelections={Math.max(0, row.maxSelections ?? 1)}
              canVote={Boolean(capabilities?.vote)}
              closed={row.closed}
              onVote={runPollVote}
            />
            <NativeTimelineThreadSurface
              threadRoot={row.threadRoot}
              thread={row.thread}
              activeThreadRoot={activeThreadRoot}
              onOpenThread={onOpenThread}
            />
            <NativeTimelineReactionPills
              roomId={roomId}
              reactions={row.reactions}
              enabled={Boolean(genericReactionCapabilities?.react)}
              onReaction={runReaction}
              onViewReactions={openReactionViewer}
            />
          </Box>
        </NativeTimelineRowActionSurface>
      );
    case 'call':
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box className={`${rowClassName} ${htmlCss.SystemRow}`}>
            <Text as="span" size="T300">
              {incomingCallLabel(row.callKind)}
            </Text>
            {capabilities?.declineCall && (
              <Button
                size="300"
                fill="Soft"
                disabled={declinePending}
                onClick={() => void runDecline()}
                aria-label="Decline call"
              >
                {declinePending ? 'Declining…' : 'Decline call'}
              </Button>
            )}
          </Box>
        </NativeTimelineRowActionSurface>
      );
    case 'date_separator':
      return row.timestampMs && Number.isFinite(row.timestampMs) ? (
        <div className={`${rowClassName} ${htmlCss.DayHeader}`}>
          <Text as="h2" className={htmlCss.DayHeaderLabel}>
            {formatTimelineDayHeading(row.timestampMs)}
          </Text>
          <span className={htmlCss.DayHeaderRule} aria-hidden="true" />
        </div>
      ) : null;
    case 'read_marker':
      // The fully-read position duplicates the unread divider's signal; the
      // row stays in the snapshot (anchor maths) but draws nothing.
      return null;
    case 'unread_marker':
      return (
        <Box
          className={`${rowClassName} ${htmlCss.SystemRow} ${htmlCss.UnreadSystemRow}`}
          data-native-timeline-unread-divider="true"
        >
          <span className={htmlCss.SystemRule} aria-hidden="true" />
          <Text size="T300">{t('modernization.timeline.new_messages', 'New messages')}</Text>
        </Box>
      );
    case 'timeline_start':
      return (
        <Box className={rowClassName}>
          <NativeTimelineIntro roomId={roomId} />
        </Box>
      );
    case 'redacted':
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box className={rowClassName}>
            <Box gap="300" alignItems="Start">
              <Box className={htmlCss.MessageGutter} />
              <Box gap="200" alignItems="Center" className={htmlCss.SystemNotice}>
                <Icon src={Icons.Delete} size="50" />
                <Text as="span" size="T300">
                  {row.summary ?? t('modernization.timeline.message_removed', 'Message removed')}
                </Text>
              </Box>
            </Box>
          </Box>
        </NativeTimelineRowActionSurface>
      );
    case 'encrypted_unavailable':
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box className={rowClassName}>
            <Box gap="300" alignItems="Start">
              <Box className={htmlCss.MessageGutter} />
              <Box gap="200" alignItems="Center" wrap="Wrap" className={htmlCss.SystemNotice}>
                <Icon src={Icons.Lock} size="50" />
                <Text as="span" size="T300">
                  {t(
                    'modernization.timeline.encrypted_unavailable',
                    'This encrypted message is not available on this device.'
                  )}
                </Text>
                <NativeTimelineUtdRecoveryButton />
              </Box>
            </Box>
          </Box>
        </NativeTimelineRowActionSurface>
      );
    case 'other':
      return row.summary ? (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            forwardTransport: row.forwardTransport,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box className={`${rowClassName} ${htmlCss.SystemRow}`}>
            <Text as="span" size="T300">
              {row.summary}
            </Text>
          </Box>
        </NativeTimelineRowActionSurface>
      ) : null;
    case 'sticker': {
      return (
        <NativeTimelineRowActionSurface
          actionProps={{
            sessionGeneration,
            roomId,
            eventId,
            forwardTransport: row.forwardTransport,
            capabilities,
            pinned,
            sourceEncryptionStatus,
            onActionError,
            hasReactions: rowViewReactions.length > 0,
            onViewReactions: rowViewReactions.length > 0 ? () => openReactionViewer() : undefined,
            threadRoot: rowThreadRoot(row),
            onOpenThread,
          }}
          onReaction={runReaction}
          unsent={unsentDelivery}
          shield={shield}
          unsentPending={unsentPending}
          onDiscardUnsent={discardUnsent}
          onRetryUnsent={retryUnsent}
        >
          <Box direction="Column" gap="100" className={rowClassName}>
            <Box gap="200" alignItems="Baseline" className={htmlCss.Metadata}>
              <NativeTimelineSenderName
                row={row}
                name={row.event.senderName}
                style={senderNameStyle}
              />
              {originServerTs ? (
                <NativeTimelineTimestamp
                  ts={originServerTs}
                  hour24Clock={hour24Clock}
                  dateFormatString={dateFormatString}
                />
              ) : null}
              {pinned ? (
                <Text size="T200" className={htmlCss.Metadata}>
                  Pinned
                </Text>
              ) : null}
            </Box>
            <NativeTimelineReplySurface reply={row.reply} onFocusEvent={onFocusEvent} />
            <NativeTimelineMedia media={row.media} sticker />
            <NativeTimelineThreadSurface
              threadRoot={row.threadRoot}
              thread={row.thread}
              activeThreadRoot={activeThreadRoot}
              onOpenThread={onOpenThread}
            />
            <NativeTimelineReactionPills
              roomId={roomId}
              reactions={row.reactions}
              enabled={Boolean(genericReactionCapabilities?.react)}
              onReaction={runReaction}
              onViewReactions={openReactionViewer}
            />
          </Box>
        </NativeTimelineRowActionSurface>
      );
    }
    case 'pagination':
      return row.state === 'loading' ? (
        <Box className={rowClassName}>
          <Box justifyContent="Center">
            <Spinner size="200" aria-label="Loading messages" />
          </Box>
        </Box>
      ) : null;
    default:
      return null;
  }
};

/**
 * Deltas keep unchanged row objects, and the presenter passes stable
 * callbacks, so a row re-renders only when its own data changes, not on every
 * scroll-state or notice update of the timeline (D10).
 */
const NativeTimelineRow = React.memo(NativeTimelineRowImpl);

/**
 * SDK-neutral, virtualized presentation of the native timeline DTO.
 * Active owner mounted by RoomView after V-TIMELINE.C1; JS RoomTimeline deleted
 * in V-TIMELINE.C2 (dual_backend false).
 */
export function NativeTimelinePresenter({
  roomId,
  eventId,
  threadRootEventId,
  onOpenThreadRoute,
  onCloseThreadRoute,
  threadDisplay = 'full',
  onOpenThreadPane,
  threadPaneRootEventId,
  threadFocusEventId,
  publishThreadRoot = true,
  showThreadBack = true,
}: NativeTimelinePresenterProps) {
  const { t } = useTranslation();
  const [focusEventId, setFocusEventId] = useState(eventId);
  const [threadRootId, setThreadRootId] = useState<string | undefined>(threadRootEventId);
  const [threadScrollEventId, setThreadScrollEventId] = useState<string | undefined>(
    threadFocusEventId
  );
  const [preferLiveBottom, setPreferLiveBottom] = useState(false);
  useEffect(() => {
    setFocusEventId(eventId);
    setThreadRootId(threadRootEventId);
    if (threadRootEventId || eventId) {
      setPreferLiveBottom(false);
    }
  }, [eventId, roomId, threadRootEventId]);
  useEffect(() => {
    setThreadScrollEventId(threadFocusEventId);
  }, [roomId, threadFocusEventId]);
  useEffect(() => {
    if (publishThreadRoot) publishNativeThreadRoot(roomId, threadRootId);
  }, [publishThreadRoot, roomId, threadRootId]);
  useEffect(
    () => () => {
      if (publishThreadRoot) publishNativeThreadRoot(roomId, undefined);
    },
    [publishThreadRoot, roomId]
  );

  const openingViewport = useMemo(
    () =>
      focusEventId || threadRootId || preferLiveBottom
        ? undefined
        : nativeTimelineViewports.get(roomId),
    [focusEventId, preferLiveBottom, threadRootId, roomId]
  );
  const input = useMemo(
    () => ({
      roomId,
      position: threadRootId
        ? ({ kind: 'thread', rootEventId: threadRootId } as const)
        : preferLiveBottom
          ? ({ kind: 'live_bottom' } as const)
          : focusEventId
            ? ({ kind: 'focused', eventId: focusEventId } as const)
            : ({
                kind: 'normal',
                restoredAnchorEventId: openingViewport?.atBottom
                  ? undefined
                  : openingViewport?.anchor?.eventId,
              } as const),
    }),
    [focusEventId, openingViewport, preferLiveBottom, roomId, threadRootId]
  );
  const controller = useNativeTimelineView(input);
  const {
    setReadState,
    followLive,
    jumpLatest: loadLatest,
    restoreLastRead,
    reload,
    streamGap,
  } = controller;
  const timelineState = controller.state;
  const readyState = timelineState.status === 'ready' ? timelineState : undefined;
  const activeSessionGeneration = readyState?.snapshot.sessionGeneration;
  const [notice, setNotice] = useState<NativeTimelineNoticeState>();
  // Kept here, not in the row, so an edit survives the row scrolling away.
  const [editingEventId, setEditingEventId] = useState<string>();
  useEffect(() => setEditingEventId(undefined), [roomId, threadRootId]);
  // An edit opened with E ends in the message box (Slack's quick edit); one
  // opened from the row's menu or rail returns focus to the message.
  const editReturnsToComposerRef = useRef(false);
  const changeEditing = useCallback((editEventId: string | undefined) => {
    if (editEventId !== undefined) editReturnsToComposerRef.current = false;
    setEditingEventId(editEventId);
  }, []);
  const restoreFocusAfterEdit = useCallback(() => {
    if (!editReturnsToComposerRef.current) return false;
    editReturnsToComposerRef.current = false;
    return focusTimelineComposer(roomId, threadRootId);
  }, [roomId, threadRootId]);
  const showActionError = useCallback(
    (message: string) => setNotice({ tone: 'error', message }),
    []
  );
  const [filePreview, setFilePreview] = useState<NativeTimelineFilePreviewTarget>();
  const [mediaViewer, setMediaViewer] = useState<NativeTimelineMediaViewerTarget>();
  const [atLiveBottom, setAtLiveBottom] = useState(false);
  const [pendingLastRead, setPendingLastRead] = useState<string>();
  // The navigation a Jump to Last Read request is running for. A focused
  // open can take many seconds on a slow server, so the button shows that
  // it is working and ignores repeat clicks, which would supersede it.
  const [lastReadInFlight, setLastReadInFlight] = useState<unknown>();
  const [latestPlacementRequest, setLatestPlacementRequest] = useState(0);
  const appliedLatestPlacementRef = useRef(0);
  const [lastReadPlacementRequest, setLastReadPlacementRequest] = useState(0);
  const appliedLastReadPlacementRef = useRef(0);
  const mountedRoomRef = useRef(roomId);
  mountedRoomRef.current = roomId;
  const mountedNavigationRef = useRef(input);
  mountedNavigationRef.current = input;
  const [documentActive, setDocumentActive] = useState(
    () =>
      typeof document !== 'undefined' &&
      document.visibilityState === 'visible' &&
      document.hasFocus()
  );
  const ownUserId = getMyUserId() ?? undefined;
  useLiveVoiceAutoSpeak({
    roomId,
    rows: readyState?.snapshot.rows,
    ownUserId,
  });
  // Who reacted, by name, for the pill tooltips and the reactions list.
  const memberSnapshot = useRoomMembers(roomId, true);
  const reactionSenderNames = useMemo(
    () => reactionSenderNamesFromMembers(memberSnapshot),
    [memberSnapshot]
  );
  const [reactionViewer, setReactionViewer] = useState<{
    eventId: string;
    initialKey?: string;
    reactions: NativeReactionReadback[];
  } | null>(null);
  const viewReactions = useCallback(
    (request: { eventId: string; initialKey?: string; reactions: NativeReactionReadback[] }) => {
      setReactionViewer(request);
      void nativeReactionViewFromEventReadback({
        roomId,
        eventId: request.eventId,
      }).then((refreshed) => {
        if (!refreshed) return;
        setReactionViewer((current) =>
          current?.eventId === request.eventId ? { ...current, reactions: refreshed } : current
        );
      });
    },
    [roomId]
  );
  // This room only: the whole room list changes on any room's activity.
  const roomSummary = useNativeRoomSummary(roomId);
  const sourceEncryptionStatus = roomSummary?.encryptionStatus;
  const scrollRef = useRef<HTMLDivElement>(null);
  const paginationInFlightRef = useRef<'backwards' | 'forwards' | undefined>(undefined);
  const [paginationInFlight, setPaginationInFlight] = useState<'backwards' | 'forwards'>();
  const [paginationErrors, setPaginationErrors] = useState<TimelinePaginationErrors>({});
  const [atHistoryEdge, setAtHistoryEdge] = useState({ backward: false, forward: false });
  useEffect(() => {
    paginationInFlightRef.current = undefined;
    setPaginationInFlight(undefined);
    setPaginationErrors({});
    setAtHistoryEdge({ backward: false, forward: false });
    setFilePreview(undefined);
    setMediaViewer(undefined);
  }, [eventId, roomId]);
  // Saved and failed file lines stay until dismissed or the room changes.
  useEffect(() => noteNativeTimelineFileSaveRoom(roomId), [roomId]);
  const pendingBackwardGrowRef = useRef(false);
  const lastParkedStartRef = useRef(-1);
  const lastClientHeightRef = useRef(0);
  const userInitiatedScrollRef = useRef(false);
  const followingLiveRef = useRef(false);
  const applyingStickRef = useRef(false);
  const parkedPinFrameRef = useRef(0);
  const parkedPinGenerationRef = useRef(0);
  const parkedVisualTopRef = useRef<number | undefined>(undefined);
  const parkedResizeObserverRef = useRef<ResizeObserver | undefined>(undefined);
  const programmaticScrollUntilRef = useRef(0);
  const lastDistanceFromBottomRef = useRef(Number.POSITIVE_INFINITY);
  const stickToLiveTail = useCallback(() => {
    const scrollEl = scrollRef.current;
    if (!scrollEl || !followingLiveRef.current) return;
    const nextTop = Math.max(0, scrollEl.scrollHeight - scrollEl.clientHeight);
    if (Math.abs(scrollEl.scrollTop - nextTop) <= 0.5) {
      lastDistanceFromBottomRef.current = 0;
      return;
    }
    applyingStickRef.current = true;
    programmaticScrollUntilRef.current = Math.max(
      programmaticScrollUntilRef.current,
      performance.now() + 48
    );
    scrollEl.scrollTop = nextTop;
    applyingStickRef.current = false;
    lastDistanceFromBottomRef.current = 0;
  }, []);
  const smoothScrollActiveRef = useRef(false);
  const lastTotalSizeRef = useRef(0);
  const [hideMembershipEvents] = useSetting(settingsAtom, 'hideMembershipEvents');
  const [hideNickAvatarEvents] = useSetting(settingsAtom, 'hideNickAvatarEvents');
  const [showHiddenEvents] = useSetting(settingsAtom, 'showHiddenEvents');
  const [messageSpacing] = useSetting(settingsAtom, 'messageSpacing');
  const timelineReady = readyState !== undefined;
  useEffect(() => {
    const element = scrollRef.current;
    if (!timelineReady || !element) return undefined;
    return observeNativeTimelineBottom(element, (atBottom) => {
      setAtLiveBottom(atBottom);
      if (atBottom && readyState?.selectedPosition.kind === 'live_bottom') {
        followingLiveRef.current = true;
      }
      const resized =
        lastClientHeightRef.current > 0 && element.clientHeight !== lastClientHeightRef.current;
      lastClientHeightRef.current = element.clientHeight;
      // A follow-live viewport that shrinks would otherwise leave the tail. Do
      // not treat a user scroll (same clientHeight) as a resize.
      if (resized) stickToLiveTail();
    });
  }, [roomId, timelineReady, readyState?.selectedPosition.kind, stickToLiveTail]);
  useEffect(() => {
    if (activeSessionGeneration === undefined) return;
    bindNativeTimelineActionSession(activeSessionGeneration);
  }, [activeSessionGeneration]);
  const rows = useMemo(() => {
    const raw = readyState?.snapshot.rows ?? [];
    const settings = { hideMembershipEvents, hideNickAvatarEvents, showHiddenEvents };
    return raw.filter((row) => isNativeTimelineRowVisible(row, settings));
  }, [hideMembershipEvents, hideNickAvatarEvents, showHiddenEvents, readyState?.snapshot.rows]);
  const latestRemoteTailEventId = useMemo(
    () => latestNativeReadEventId(readyState?.snapshot.rows.map(rowEventId) ?? []),
    [readyState?.snapshot.rows]
  );
  const receiptTailEventId = nativeVisibleReadFrontier(
    latestRemoteTailEventId,
    readyState?.snapshot.readState
  );
  const rowsRef = useRef(rows);
  rowsRef.current = rows;
  // A question card answered by reply shows that reply; only cards present in
  // the window are looked up, so ordinary rooms do no work here.
  const ownQuestionReplies = useMemo(
    () =>
      rows.some((row) => row.kind === 'message' && row.agentQuestion)
        ? ownAgentQuestionReplies(
            rows.flatMap((row) => (row.kind === 'message' ? [row] : [])),
            ownUserId
          )
        : undefined,
    [ownUserId, rows]
  );
  const rowIndexByKey = useMemo(() => {
    const map = new Map<string, number>();
    for (let index = 0; index < rows.length; index += 1) {
      map.set(rowKey(rows[index]), index);
    }
    return map;
  }, [rows]);
  const rowIndexByKeyRef = useRef(rowIndexByKey);
  rowIndexByKeyRef.current = rowIndexByKey;
  const estimateSize = useCallback(
    (index: number) => {
      const current = rowsRef.current;
      const row = current[index];
      if (!row) return NATIVE_TIMELINE_DEFAULT_ROW_ESTIMATE_PX;
      const measuredKey = measuredSizeKeyForRow(roomId, current, index, messageSpacing);
      const measured = measuredKey ? nativeTimelineMeasuredSize(measuredKey) : undefined;
      if (measured) return measured;
      return estimateNativeTimelineRowSize(
        nativeTimelineRowSizeHint(row, isGroupedWithPrevious(current[index - 1], row))
      );
    },
    [roomId, messageSpacing]
  );
  // TanStack reports a size from its ResizeObserver with an asynchronous
  // re-render; only scroll updates flush synchronously. WebKit can paint a
  // frame before that render, so the rows below a row that grew while the list
  // scrolled (a streaming Hermes edit) overlap it for a frame. ResizeObserver
  // runs before paint: commit an observed resize synchronously from there.
  // The layout-effect remeasure below passes no entry and keeps the adapter's
  // own commit-phase guard.
  const observedResizeRef = useRef(false);
  const [, commitObservedResize] = useReducer((count: number) => count + 1, 0);
  const onVirtualizerChange = useCallback((_instance: unknown, sync: boolean) => {
    if (!observedResizeRef.current) return;
    observedResizeRef.current = false;
    if (!sync) flushSync(commitObservedResize);
  }, []);
  const measureElement = useCallback(
    (element: HTMLDivElement, entry?: ResizeObserverEntry) => {
      if (entry) {
        // Set for the resize this observer entry may report; cleared once the
        // observer callback has returned, whether or not the size changed.
        observedResizeRef.current = true;
        queueMicrotask(() => {
          observedResizeRef.current = false;
        });
      }
      const measured = entry?.borderBoxSize?.[0]?.blockSize
        ? Math.round(entry.borderBoxSize[0].blockSize)
        : Math.round(element.getBoundingClientRect().height);
      const current = rowsRef.current;
      const keyed = element.dataset.nativeTimelineRowKey;
      const fromKey = keyed !== undefined ? rowIndexByKeyRef.current.get(keyed) : undefined;
      // A recycled node can fire ResizeObserver after the keyed row left the
      // window. Falling back to dataset.index would cache this height on the
      // row that now occupies that slot.
      if (keyed !== undefined && fromKey === undefined) return measured;
      const index = fromKey ?? Number(element.dataset.index);
      const row = Number.isInteger(index) ? current[index] : undefined;
      if (row && measured > 0) {
        const measuredKey = measuredSizeKeyForRow(roomId, current, index, messageSpacing);
        if (measuredKey) rememberNativeTimelineMeasuredSize(measuredKey, measured);
      }
      return measured;
    },
    [roomId, messageSpacing]
  );
  // While this view follows the live tail, the rows at the tail stay in the
  // rendered range whatever offset the virtualizer last heard of (see
  // `liveTailRange`; @tanstack/virtual-core 3.19 works from an offset a frame
  // old while rows resize, 3.18 kept it in step).
  const followTailRange = useCallback(
    (range: Range) => liveTailRange(range, defaultRangeExtractor(range), followingLiveRef.current),
    []
  );
  const virtualizer = useVirtualizer<HTMLDivElement, HTMLDivElement>({
    count: rows.length,
    getScrollElement: useCallback(() => scrollRef.current, []),
    // TanStack memoizes its measurements on `getItemKey` identity and `count`,
    // so this callback must change whenever `rows` changes: a same-count batch
    // (insert + remove, set) would otherwise keep stale key-to-index mappings.
    getItemKey: useCallback(
      (index: number) => {
        const row = rows[index];
        return row ? rowKey(row) : index;
      },
      [rows]
    ),
    estimateSize,
    measureElement,
    rangeExtractor: followTailRange,
    onChange: onVirtualizerChange,
    overscan: NATIVE_TIMELINE_OVERSCAN,
  });
  useLayoutEffect(() => {
    const viewport = scrollRef.current;
    if (!viewport) return;
    // Edited events keep their keyed DOM node and ref. The body can therefore
    // grow by thousands of pixels while adjacent absolute rows still use the
    // previous height until ResizeObserver runs. Remeasure the bounded mounted
    // window through the React adapter (which guards commit-phase updates).
    // The adapter may defer reads during scrolling; rerun when scrolling ends.
    // Async media/font changes still use the same existing observer.
    for (const element of viewport.querySelectorAll<HTMLDivElement>(
      '[data-native-timeline-row-key]'
    )) {
      const key = element.dataset.nativeTimelineRowKey;
      const index = key === undefined ? undefined : rowIndexByKey.get(key);
      if (index !== undefined) virtualizer.measureElement(element);
    }
  }, [rows, messageSpacing, rowIndexByKey, virtualizer, virtualizer.isScrolling]);

  const initialPlacementRef = useRef<string | undefined>(undefined);
  const saveViewport = useCallback(() => {
    // Thread geometry must not overwrite the parked live room viewport.
    // Back restores that live location; Jump to latest opens live tail.
    if (threadRootId) return;
    // Programmatic prepend/stick/placement must not snapshot in-flight
    // geometry. A rows-change effect used to call this while the parked
    // event was still off the virtual window, which cleared visualTopPx
    // and replaced the user's row with a prepended one.
    if (performance.now() < programmaticScrollUntilRef.current) return;
    const scrollEl = scrollRef.current;
    if (!scrollEl || rows.length === 0) return;
    const atBottom = scrollEl.scrollTop + scrollEl.clientHeight >= scrollEl.scrollHeight - 8;
    if (atBottom) {
      parkedVisualTopRef.current = undefined;
      setNativeTimelineViewport(roomId, { atBottom: true });
      return;
    }
    const visible = virtualizer.getVirtualItems().find((item) => item.end > scrollEl.scrollTop);
    const row = visible ? rows[visible.index] : undefined;
    if (!visible || !row) return;
    lastParkedStartRef.current = visible.start;
    const anchorEventId = rowEventId(row);
    const visualTop = anchorEventId ? parkedNodeVisualTop(scrollEl, anchorEventId) : undefined;
    // Keep the last user-parked visual top when the event has left the
    // virtual window this frame. Assigning undefined here made the next
    // prepend pin to align-start and drop the intra-row offset.
    if (visualTop !== undefined) parkedVisualTopRef.current = visualTop;
    else if (!anchorEventId) parkedVisualTopRef.current = undefined;
    setNativeTimelineViewport(roomId, {
      atBottom: false,
      anchor: {
        itemId: rowKey(row),
        eventId: anchorEventId,
        offsetPx: scrollEl.scrollTop - visible.start,
        visualTopPx: visualTop ?? parkedVisualTopRef.current,
      },
    });
  }, [roomId, rows, threadRootId, virtualizer]);

  const liveTailSubmittedKeyRef = useRef<string | undefined>(undefined);
  const liveTailMarkGenerationRef = useRef(0);
  const followLiveSubmittedKeyRef = useRef<string | undefined>(undefined);
  useEffect(() => {
    const updateDocumentActive = () => {
      setDocumentActive(document.visibilityState === 'visible' && document.hasFocus());
    };
    window.addEventListener('focus', updateDocumentActive);
    window.addEventListener('blur', updateDocumentActive);
    document.addEventListener('visibilitychange', updateDocumentActive);
    updateDocumentActive();
    return () => {
      window.removeEventListener('focus', updateDocumentActive);
      window.removeEventListener('blur', updateDocumentActive);
      document.removeEventListener('visibilitychange', updateDocumentActive);
    };
  }, []);

  useEffect(() => {
    liveTailMarkGenerationRef.current += 1;
    userInitiatedScrollRef.current = false;
    followingLiveRef.current = false;
    programmaticScrollUntilRef.current = 0;
    lastDistanceFromBottomRef.current = Number.POSITIVE_INFINITY;
    smoothScrollActiveRef.current = false;
    initialPlacementRef.current = undefined;
    lastTotalSizeRef.current = 0;
    pendingBackwardGrowRef.current = false;
    lastParkedStartRef.current = -1;
    lastClientHeightRef.current = 0;
    applyingStickRef.current = false;
    parkedPinGenerationRef.current += 1;
    parkedVisualTopRef.current = undefined;
    parkedResizeObserverRef.current?.disconnect();
    parkedResizeObserverRef.current = undefined;
    if (parkedPinFrameRef.current !== 0) {
      window.cancelAnimationFrame(parkedPinFrameRef.current);
      parkedPinFrameRef.current = 0;
    }
    liveTailSubmittedKeyRef.current = undefined;
    followLiveSubmittedKeyRef.current = undefined;
    setPendingLastRead(undefined);
    setAtLiveBottom(false);
  }, [roomId]);

  useEffect(() => {
    followingLiveRef.current = false;
    initialPlacementRef.current = undefined;
    lastParkedStartRef.current = -1;
    parkedVisualTopRef.current = undefined;
  }, [threadRootId]);

  const liveTailReadTarget = readyState
    ? nativeLiveReadTarget({
        selectedRoomId: roomId,
        snapshotRoomId: readyState.snapshot.roomId,
        documentActive,
        atLiveBottom,
        positionKind: readyState.selectedPosition.kind,
        canMarkRead: readyState.snapshot.capabilities.markRead,
        latestVisibleEventId: receiptTailEventId,
        ownReadEventId: readyState.snapshot.readState.ownReadEventId,
        isMarkedUnread: readyState.snapshot.readState.isMarkedUnread,
      })
    : undefined;
  const liveTailMarkReadKey =
    liveTailReadTarget && readyState
      ? nativeLiveReadAttemptKey(
          roomId,
          liveTailReadTarget,
          readyState.snapshot.readState.isMarkedUnread
        )
      : undefined;
  const liveTailAlreadyRead = Boolean(
    readyState &&
    receiptTailEventId &&
    readyState.snapshot.readState.ownReadEventId === receiptTailEventId &&
    !readyState.snapshot.readState.isMarkedUnread
  );
  useEffect(() => {
    if (!liveTailMarkReadKey) {
      if (liveTailAlreadyRead) liveTailSubmittedKeyRef.current = undefined;
      return undefined;
    }
    if (liveTailSubmittedKeyRef.current === liveTailMarkReadKey) return undefined;
    if (!atLiveBottom || !documentActive) return undefined;
    const generation = liveTailMarkGenerationRef.current;
    let cancelled = false;
    let animationFrame = 0;
    let submitted = false;
    const markPaintedTailRead = () => {
      animationFrame = 0;
      if (cancelled || submitted || liveTailMarkGenerationRef.current !== generation) {
        return;
      }
      const scrollEl = scrollRef.current;
      if (!scrollEl) return;
      const paintedAtBottom = Boolean(
        scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight <= 8 &&
        document.visibilityState === 'visible' &&
        document.hasFocus()
      );
      if (!paintedAtBottom) return;
      submitted = true;
      liveTailSubmittedKeyRef.current = liveTailMarkReadKey;
      void setReadState({
        action: 'mark_read',
        intent: 'automatic_visibility',
        observedLiveTailEventId: liveTailReadTarget,
      }).catch(() => {
        if (
          liveTailMarkGenerationRef.current === generation &&
          liveTailSubmittedKeyRef.current === liveTailMarkReadKey
        ) {
          liveTailSubmittedKeyRef.current = undefined;
          submitted = false;
        }
      });
    };
    animationFrame = window.requestAnimationFrame(markPaintedTailRead);
    return () => {
      cancelled = true;
      window.cancelAnimationFrame(animationFrame);
    };
  }, [
    atLiveBottom,
    documentActive,
    liveTailAlreadyRead,
    liveTailMarkReadKey,
    liveTailReadTarget,
    setReadState,
  ]);

  // A room opened at an unread/restored/focused position keeps that position
  // no matter how far the user scrolls: forward pagination never re-anchors
  // the stream, so automatic receipts stay gated off forever. When the painted
  // tail is visually at the bottom, attempt one Core-verified follow-live
  // transition per tail; success flips the snapshot to live_bottom and the
  // receipt effect above fires. A stale tail fails closed (Jump to latest
  // stays visible) and a newer tail retries through a fresh key.
  const followLiveTarget =
    readyState && atLiveBottom
      ? nativeFollowLiveTarget({
          roomId,
          atLiveBottom,
          positionKind: readyState.selectedPosition.kind,
          latestVisibleEventId: receiptTailEventId,
        })
      : undefined;
  const followLiveKey =
    followLiveTarget !== undefined
      ? nativeFollowLiveAttemptKey(roomId, followLiveTarget)
      : undefined;
  useEffect(() => {
    if (!followLiveKey || !followLiveTarget) return undefined;
    if (followLiveSubmittedKeyRef.current === followLiveKey) return undefined;
    if (!atLiveBottom || !documentActive) return undefined;
    let cancelled = false;
    let timer = 0;
    const attemptFollowLive = () => {
      if (cancelled) return;
      const scrollEl = scrollRef.current;
      if (!scrollEl) return;
      const paintedAtBottom = Boolean(
        scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight <= 8 &&
        document.visibilityState === 'visible' &&
        document.hasFocus()
      );
      if (!paintedAtBottom) return;
      followLiveSubmittedKeyRef.current = followLiveKey;
      void followLive({ observedLiveTailEventId: followLiveTarget }).catch(() => {
        // Tail not loaded or superseded: keep the stream and the visible Jump
        // to latest path. A newer tail retries through a fresh key.
        if (followLiveSubmittedKeyRef.current === followLiveKey) {
          followLiveSubmittedKeyRef.current = undefined;
        }
      });
    };
    timer = window.setTimeout(attemptFollowLive, 500);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [atLiveBottom, documentActive, followLiveKey, followLiveTarget, followLive]);

  const scrollHandlersRef = useRef<
    { onScroll: () => void; onUserInput: (event?: Event) => void } | undefined
  >(undefined);
  const paginate = controller.paginate;
  const readyStateRef = useRef(readyState);
  readyStateRef.current = readyState;
  const hasReadyState = readyState !== undefined;
  const atLiveBottomRef = useRef(atLiveBottom);
  atLiveBottomRef.current = atLiveBottom;
  // One request for older history keeps paging until it has shown a
  // screenful of visible messages. A raw page is 30 events; in a room full of
  // joins, bridge state or hidden events it can add almost nothing visible.
  const backfillRef = useRef<
    | {
        navigation: typeof input;
        baseline: number;
        pagesLeft: number;
        /** The revision the last page's rows were published at. */
        pageRevision?: number;
      }
    | undefined
  >(undefined);
  const visibleRowCountRef = useRef(rows.length);
  visibleRowCountRef.current = rows.length;
  const requestPagination = useCallback(
    (direction: 'backwards' | 'forwards', continuation = false) => {
      const current = readyStateRef.current;
      if (!current || paginationInFlightRef.current) return;
      const pageState =
        direction === 'backwards'
          ? current.snapshot.pagination.backward
          : current.snapshot.pagination.forward;
      const permitted =
        direction === 'backwards'
          ? current.snapshot.capabilities.paginateBackward
          : current.snapshot.capabilities.paginateForward;
      if (!permitted || pageState === 'exhausted' || pageState === 'unavailable') return;
      if (pageState === 'loading') return;
      if (
        direction === 'forwards' &&
        !canPaginateTimelineForward({
          atLiveBottom: atLiveBottomRef.current,
          positionKind: current.selectedPosition.kind,
          followingLive: followingLiveRef.current,
        })
      ) {
        return;
      }
      if (direction === 'backwards' && !continuation) {
        backfillRef.current = {
          navigation: mountedNavigationRef.current,
          baseline: visibleRowCountRef.current,
          pagesLeft: BACKFILL_MAX_PAGES - 1,
        };
      }
      paginationInFlightRef.current = direction;
      setPaginationInFlight(direction);
      if (direction === 'backwards') pendingBackwardGrowRef.current = true;
      const errorDirection = direction === 'backwards' ? 'backward' : 'forward';
      setPaginationErrors((errors) => clearTimelinePaginationError(errors, errorDirection));
      void paginate(direction)
        .then((pageRevision) => {
          const backfill = backfillRef.current;
          if (direction !== 'backwards' || !backfill) return;
          if (pageRevision === undefined) backfillRef.current = undefined;
          else backfill.pageRevision = pageRevision;
        })
        .catch((error) => {
          if (direction === 'backwards') backfillRef.current = undefined;
          const message = nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.history);
          setPaginationErrors((errors) =>
            setTimelinePaginationError(errors, errorDirection, new Error(message))
          );
        })
        .finally(() => {
          if (paginationInFlightRef.current === direction) {
            paginationInFlightRef.current = undefined;
            setPaginationInFlight(undefined);
          }
        });
    },
    [paginate]
  );
  const requestPaginationRef = useRef(requestPagination);
  requestPaginationRef.current = requestPagination;
  const backwardPageState = readyState?.snapshot.pagination.backward;
  const snapshotRevision = readyState?.snapshot.revision;
  useEffect(() => {
    const backfill = backfillRef.current;
    if (!backfill || paginationInFlight) return;
    // The page's rows arrive as deltas after its reply. Judge the page only
    // once the view has reached the revision Core published it at.
    if (
      backfill.pageRevision !== undefined &&
      snapshotRevision !== undefined &&
      snapshotRevision < backfill.pageRevision
    ) {
      return;
    }
    const added = rows.length - backfill.baseline;
    if (
      backfill.navigation !== input ||
      backwardPageState !== 'available' ||
      added >= BACKFILL_MIN_VISIBLE_ROWS ||
      backfill.pagesLeft <= 0
    ) {
      backfillRef.current = undefined;
      return;
    }
    backfill.pagesLeft -= 1;
    backfill.pageRevision = undefined;
    requestPagination('backwards', true);
  }, [
    backwardPageState,
    input,
    paginationInFlight,
    requestPagination,
    rows.length,
    snapshotRevision,
  ]);
  useEffect(() => {
    if (!hasReadyState) {
      scrollHandlersRef.current = undefined;
      return undefined;
    }
    const scrollEl = scrollRef.current;
    if (!scrollEl) return undefined;
    const paginateAtEdge = () => {
      const current = readyStateRef.current;
      if (!current || paginationInFlightRef.current || !userInitiatedScrollRef.current) return;
      const { snapshot } = current;
      const distanceFromBottom = scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight;
      const direction =
        scrollEl.scrollTop <= 96 &&
        snapshot.capabilities.paginateBackward &&
        snapshot.pagination.backward === 'available'
          ? 'backwards'
          : distanceFromBottom <= 96 &&
              snapshot.capabilities.paginateForward &&
              snapshot.pagination.forward === 'available' &&
              canPaginateTimelineForward({
                atLiveBottom: atLiveBottomRef.current,
                positionKind: current.selectedPosition.kind,
                followingLive: followingLiveRef.current,
              })
            ? 'forwards'
            : undefined;
      if (!direction) return;
      requestPaginationRef.current(direction);
    };
    const updateHistoryEdge = (distanceFromBottom: number) => {
      const positionKind = readyStateRef.current?.selectedPosition.kind ?? '';
      const next = {
        backward: scrollEl.scrollTop <= 96,
        forward:
          distanceFromBottom <= 96 &&
          canPaginateTimelineForward({
            atLiveBottom: atLiveBottomRef.current || distanceFromBottom <= 8,
            positionKind,
            followingLive: followingLiveRef.current,
          }),
      };
      setAtHistoryEdge((previous) =>
        previous.backward === next.backward && previous.forward === next.forward ? previous : next
      );
    };
    const onScroll = () => {
      const distanceFromBottom = scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight;
      const atBottom = distanceFromBottom <= 8;
      updateHistoryEdge(distanceFromBottom);
      if (applyingStickRef.current) {
        lastDistanceFromBottomRef.current = distanceFromBottom;
        setAtLiveBottom((previous) => (previous === atBottom ? previous : atBottom));
        return;
      }
      const locked = performance.now() < programmaticScrollUntilRef.current;
      // Programmatic prepend/stick scrolls must not overwrite the parked
      // history anchor; the next prepend would then restore the in-flight
      // geometry instead of the user's row.
      if (!locked) saveViewport();
      setAtLiveBottom((previous) => (previous === atBottom ? previous : atBottom));
      if (locked) {
        // Programmatic sticks land within a few pixels of the bottom. A
        // far jump inside the lock is still a real departure. A small move
        // away from a tail we were already stuck to (scrollIntoView, focus)
        // is also a departure — in-flight scrollToIndex starts far from
        // the tail (lastDistance is Infinity until we have been at bottom).
        if (distanceFromBottom > 96) followingLiveRef.current = false;
        else if (
          followingLiveRef.current &&
          lastDistanceFromBottomRef.current <= 8 &&
          distanceFromBottom > 8
        ) {
          followingLiveRef.current = false;
        }
        lastDistanceFromBottomRef.current = distanceFromBottom;
        return;
      }
      lastDistanceFromBottomRef.current = distanceFromBottom;
      // Only leaving the bottom releases follow-live. A scroll that ends at the
      // bottom (the virtualizer re-measuring rows above the viewport after
      // fonts or media load, or a late programmatic placement) keeps the
      // ownership the placement established; a live position re-acquires it.
      followingLiveRef.current =
        atBottom &&
        (readyStateRef.current?.selectedPosition.kind === 'live_bottom' ||
          followingLiveRef.current);
      userInitiatedScrollRef.current = true;
      paginateAtEdge();
    };
    const onUserInput = (event?: Event) => {
      // Keys typed in the in-place editor (Home, End) move its caret, not
      // the timeline.
      if (event instanceof KeyboardEvent && isTimelineActionEditableTarget(event.target)) return;
      userInitiatedScrollRef.current = true;
      // End is an explicit request for the live tail. Stick now and keep the
      // programmatic lock so the following scroll event cannot drop ownership
      // when the virtualizer is still a few dozen pixels short of max.
      if (event instanceof KeyboardEvent && event.key === 'End') {
        followingLiveRef.current = true;
        stickToLiveTail();
        return;
      }
      // Home is an explicit history request. Drop follow-live before the
      // browser scrolls so a same-turn stick cannot leave the viewport only
      // a few dozen pixels off the tail.
      if (event instanceof KeyboardEvent && event.key === 'Home') {
        followingLiveRef.current = false;
      }
      programmaticScrollUntilRef.current = 0;
      if (smoothScrollActiveRef.current) {
        smoothScrollActiveRef.current = false;
        const el = scrollRef.current;
        if (el) el.scrollTo({ top: el.scrollTop, behavior: 'auto' });
      }
      if (
        event instanceof WheelEvent &&
        shouldPaginateOnWheel({
          deltaY: event.deltaY,
          atLiveBottom: atLiveBottomRef.current,
          positionKind: readyStateRef.current?.selectedPosition.kind ?? '',
        })
      ) {
        paginateAtEdge();
      }
      // A click is not a departure from the live tail. Actual scrolling below
      // recomputes ownership from geometry, including during drag/scroll input.
    };
    scrollHandlersRef.current = { onScroll, onUserInput };
    saveViewport();
    // First paint never fires `scroll`. Measure edges so historical loading
    // chrome can show at the top without waiting for a wheel tick.
    updateHistoryEdge(scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight);
    return () => {
      saveViewport();
    };
  }, [hasReadyState, paginate, saveViewport, stickToLiveTail]);

  // The DOM listeners are bound once per mounted viewport and delegate to the
  // latest handlers above. Re-subscribing on every render raced the
  // virtualizer's own scroll listener, which re-renders synchronously at the
  // start of a gesture: that swapped our listener mid-dispatch, and a listener
  // added during dispatch is skipped for the in-flight event. The first scroll
  // of a gesture was lost, `followingLiveRef` stayed true, and the next
  // snapshot snapped a single wheel step back to the live tail.
  useEffect(() => {
    if (!hasReadyState) return undefined;
    const scrollEl = scrollRef.current;
    if (!scrollEl) return undefined;
    const onScroll = () => scrollHandlersRef.current?.onScroll();
    const onUserInput = (event: Event) => scrollHandlersRef.current?.onUserInput(event);
    scrollEl.addEventListener('wheel', onUserInput, { passive: true });
    scrollEl.addEventListener('pointerdown', onUserInput, { passive: true });
    scrollEl.addEventListener('keydown', onUserInput);
    // Focus-induced scrollIntoView does not fire wheel/pointer/key. Treat it
    // as user input so the 48ms stick lock cannot yank the viewport back.
    scrollEl.addEventListener('focusin', onUserInput);
    scrollEl.addEventListener('scroll', onScroll, { passive: true });
    return () => {
      scrollEl.removeEventListener('scroll', onScroll);
      scrollEl.removeEventListener('wheel', onUserInput);
      scrollEl.removeEventListener('pointerdown', onUserInput);
      scrollEl.removeEventListener('keydown', onUserInput);
      scrollEl.removeEventListener('focusin', onUserInput);
    };
  }, [hasReadyState, roomId]);

  const pinParkedHistory = useCallback(
    (index: number, offsetPx: number, parkedEventId?: string) => {
      const scrollEl = scrollRef.current;
      if (!scrollEl || index < 0) return;
      programmaticScrollUntilRef.current = Math.max(
        programmaticScrollUntilRef.current,
        performance.now() + 250
      );
      const applyIndexOffset = () => {
        const item = virtualizer.getVirtualItems().find((row) => row.index === index);
        if (!item) return false;
        const desired = Math.max(0, item.start + offsetPx);
        if (Math.abs(scrollEl.scrollTop - desired) > 0.5) scrollEl.scrollTop = desired;
        lastParkedStartRef.current = item.start;
        return true;
      };
      if (!applyIndexOffset()) {
        // The parked row left the virtual window (typical after a large prepend).
        // scrollToIndex(align start) may not expose the item this turn; the
        // visual-top rAF restores the intra-row offset once it is mounted.
        // Do not add offsetPx to the pre-remap scrollTop — that stacked the
        // saved offset onto stale geometry.
        virtualizer.scrollToIndex(index, { align: 'start', behavior: 'auto' });
        applyIndexOffset();
      }
      if (!parkedEventId) return;
      parkedPinGenerationRef.current += 1;
      const generation = parkedPinGenerationRef.current;
      if (parkedPinFrameRef.current !== 0) {
        window.cancelAnimationFrame(parkedPinFrameRef.current);
        parkedPinFrameRef.current = 0;
      }
      parkedResizeObserverRef.current?.disconnect();
      parkedResizeObserverRef.current = undefined;
      const applyDomPin = () => {
        if (parkedPinGenerationRef.current !== generation || followingLiveRef.current) return;
        const el = scrollRef.current;
        if (!el) return;
        const current = parkedNodeVisualTop(el, parkedEventId);
        if (current === undefined) return;
        const desired = parkedVisualTopRef.current;
        // Only restore a visual top recorded from a user park. Capturing here
        // would freeze pre-offset placement (room reentry applies offsetPx on
        // the next frame) and fight Home/End.
        if (desired !== undefined && Math.abs(current - desired) > 0.5) {
          el.scrollTop += current - desired;
        }
        if (!parkedResizeObserverRef.current) {
          const node = el.querySelector(
            `[data-native-timeline-event-id="${CSS.escape(parkedEventId)}"]`
          );
          if (node instanceof HTMLElement) {
            const observer = new ResizeObserver(() => applyDomPin());
            parkedResizeObserverRef.current = observer;
            observer.observe(node);
          }
        }
      };
      applyDomPin();
      const schedule = (remaining: number) => {
        parkedPinFrameRef.current = window.requestAnimationFrame(() => {
          parkedPinFrameRef.current = 0;
          applyDomPin();
          if (remaining > 0 && parkedPinGenerationRef.current === generation) {
            schedule(remaining - 1);
          }
        });
      };
      // Extra frames cover CI measurement of prepended rows after the item
      // remounts; one frame was enough locally and dropped the intra-row pin.
      schedule(3);
    },
    [virtualizer]
  );

  useLayoutEffect(() => {
    if (!readyState || rows.length === 0) return undefined;
    const { snapshot, selectedPosition } = readyState;
    const selectedAnchor =
      selectedPosition.kind === 'focused'
        ? { eventId: selectedPosition.target_event_id, itemId: selectedPosition.target_event_id }
        : selectedPosition.kind === 'thread'
          ? threadScrollEventId
            ? { eventId: threadScrollEventId, itemId: threadScrollEventId }
            : undefined
          : selectedPosition.kind === 'unread'
            ? {
                eventId: selectedPosition.anchor_event_id,
                itemId: selectedPosition.anchor_event_id,
              }
            : selectedPosition.kind === 'restored' && selectedPosition.anchor_event_id
              ? {
                  eventId: selectedPosition.anchor_event_id,
                  itemId: selectedPosition.anchor_event_id,
                }
              : undefined;
    const placementKey = `${roomId}:${snapshot.sessionGeneration}:${selectedPosition.kind}:${
      selectedAnchor?.eventId ??
      (selectedPosition.kind === 'thread' ? selectedPosition.root_event_id : '')
    }`;
    const initialPlacement = initialPlacementRef.current !== placementKey;
    const savedViewport =
      selectedPosition.kind === 'thread'
        ? undefined
        : initialPlacement
          ? (openingViewport ?? nativeTimelineViewports.get(roomId))
          : nativeTimelineViewports.get(roomId);
    const parkedIndex = savedViewport?.anchor ? findAnchorIndex(rows, savedViewport.anchor) : -1;
    const explicitLatest = latestPlacementRequest !== appliedLatestPlacementRef.current;
    appliedLatestPlacementRef.current = latestPlacementRequest;
    const explicitLastRead = lastReadPlacementRequest !== appliedLastReadPlacementRef.current;
    appliedLastReadPlacementRef.current = lastReadPlacementRequest;
    const totalSize = virtualizer.getTotalSize();
    const previousTotalSize = lastTotalSizeRef.current;
    lastTotalSizeRef.current = totalSize;

    if (initialPlacement || explicitLatest || explicitLastRead) {
      const missingLastRead =
        selectedPosition.kind === 'unread' &&
        selectedAnchor &&
        findAnchorIndex(rows, selectedAnchor) < 0;
      // An unavailable marker is an action target, not a viewport. Retain a
      // saved history location when possible; a new room starts at its live tail.
      const anchor = missingLastRead
        ? savedViewport?.atBottom
          ? undefined
          : savedViewport?.anchor
        : (selectedAnchor ?? savedViewport?.anchor);
      const anchorIndex = anchor ? findAnchorIndex(rows, anchor) : -1;
      if (missingLastRead) setPendingLastRead(selectedPosition.anchor_event_id);
      // Passive live promotion must preserve an unresolved last-read action.
      if (
        selectedPosition.kind === 'live_bottom' ||
        (selectedPosition.kind === 'thread' && anchorIndex < 0) ||
        explicitLatest ||
        (missingLastRead && anchorIndex < 0)
      ) {
        followingLiveRef.current = selectedPosition.kind !== 'thread';
        programmaticScrollUntilRef.current = performance.now() + 250;
        virtualizer.scrollToIndex(rows.length - 1, { align: 'end', behavior: 'auto' });
      } else if (anchorIndex >= 0) {
        followingLiveRef.current = false;
        setAtLiveBottom(false);
        programmaticScrollUntilRef.current = performance.now() + 250;
        virtualizer.scrollToIndex(anchorIndex, { align: 'start', behavior: 'auto' });
        const offsetPx =
          selectedAnchor && !missingLastRead ? 0 : (savedViewport?.anchor?.offsetPx ?? 0);
        if (selectedAnchor && !missingLastRead) {
          parkedVisualTopRef.current = undefined;
          setPendingLastRead((pending) =>
            selectedAnchor.eventId === pending ? undefined : pending
          );
        } else if (savedViewport?.anchor?.visualTopPx !== undefined) {
          parkedVisualTopRef.current = savedViewport.anchor.visualTopPx;
        }
        pinParkedHistory(anchorIndex, offsetPx, savedViewport?.anchor?.eventId);
        // scrollToIndex does not always expose the parked item this turn, and a
        // later totalSize pass used to cancel the offset rAF — dropping 24px on
        // unread reentry. Pin again on the next frame without cleanup-cancel.
        window.requestAnimationFrame(() => {
          pinParkedHistory(anchorIndex, offsetPx, savedViewport?.anchor?.eventId);
        });
        initialPlacementRef.current = placementKey;
        return undefined;
      }
      initialPlacementRef.current = placementKey;
      return undefined;
    }

    if (followingLiveRef.current) {
      stickToLiveTail();
      return undefined;
    }

    // Pin a parked history row by its saved start+offset. Applies to prepends
    // and to later measurements of rows above the anchor. Missing last-read
    // reentry keeps a saved history location, so it must pin too.
    if (
      !followingLiveRef.current &&
      parkedIndex >= 0 &&
      savedViewport?.anchor &&
      (selectedPosition.kind === 'live_bottom' ||
        selectedPosition.kind === 'restored' ||
        unreadAnchorIsMissing(selectedPosition, rows))
    ) {
      if (savedViewport.anchor.visualTopPx !== undefined) {
        parkedVisualTopRef.current = savedViewport.anchor.visualTopPx;
      }
      pinParkedHistory(parkedIndex, savedViewport.anchor.offsetPx, savedViewport.anchor.eventId);
      pendingBackwardGrowRef.current = false;
    } else if (
      pendingBackwardGrowRef.current &&
      previousTotalSize > 0 &&
      totalSize > previousTotalSize
    ) {
      pendingBackwardGrowRef.current = false;
      const scrollEl = scrollRef.current;
      if (scrollEl) scrollEl.scrollTop += totalSize - previousTotalSize;
    }
    return undefined;
  }, [
    readyState,
    roomId,
    rows,
    virtualizer,
    latestPlacementRequest,
    lastReadPlacementRequest,
    openingViewport,
    pinParkedHistory,
    stickToLiveTail,
    threadScrollEventId,
  ]);

  // Sticking to the live tail from the rows effect uses estimated heights for
  // rows `measureElement` has not seen yet. When a measurement then grows the
  // total size (a long message, media with dimensions, late fonts), re-stick in
  // the same layout pass so a following viewport never drifts off the bottom.
  // Parked history uses the same trigger: prepended rows measure after the
  // spacer delta, and only a totalSize-keyed pass can restore the saved offset.
  const totalSize = virtualizer.getTotalSize();
  useLayoutEffect(() => {
    const scrollEl = scrollRef.current;
    if (!scrollEl) return;
    if (followingLiveRef.current) {
      stickToLiveTail();
      return;
    }
    const selectedKind = readyState?.selectedPosition.kind;
    if (
      selectedKind !== 'live_bottom' &&
      selectedKind !== 'restored' &&
      !unreadAnchorIsMissing(readyState?.selectedPosition, rows)
    ) {
      return;
    }
    const saved = nativeTimelineViewports.get(roomId);
    if (!saved?.anchor) return;
    const index = findAnchorIndex(rows, saved.anchor);
    if (index < 0) return;
    if (saved.anchor.visualTopPx !== undefined) {
      parkedVisualTopRef.current = saved.anchor.visualTopPx;
    }
    pinParkedHistory(index, saved.anchor.offsetPx, saved.anchor.eventId);
  }, [totalSize, roomId, rows, virtualizer, pinParkedHistory, stickToLiveTail, readyState]);

  // Keyboard selection: a row's surface takes real focus, so the focus ring,
  // the action rail and the screen reader all follow it. A row outside the
  // rendered window is scrolled to first and focused once it is in the DOM.
  const focusRowSurface = useCallback(
    (index: number, framesLeft = 12) => {
      const rowElement = scrollRef.current?.querySelector<HTMLElement>(`[data-index="${index}"]`);
      const surface = rowElement?.querySelector<HTMLElement>('[data-native-timeline-row-surface]');
      if (surface) {
        surface.focus();
        return;
      }
      if (rowElement || framesLeft <= 0) return;
      if (framesLeft === 12)
        virtualizer.scrollToIndex(index, { align: 'center', behavior: 'auto' });
      window.requestAnimationFrame(() => focusRowSurface(index, framesLeft - 1));
    },
    [virtualizer]
  );
  // Up from this timeline's empty message box.
  const focusLastOwnMessage = useCallback((): boolean => {
    const target = lastOwnMessageTarget(rows.map((row) => rowKeyboardSelection(row, ownUserId)));
    if (target.kind !== 'row') return false;
    focusRowSurface(target.index);
    return true;
  }, [focusRowSurface, ownUserId, rows]);
  const focusLastOwnMessageRef = useRef(focusLastOwnMessage);
  useLayoutEffect(() => {
    focusLastOwnMessageRef.current = focusLastOwnMessage;
  }, [focusLastOwnMessage]);
  useLayoutEffect(
    () =>
      registerTimelineLastOwnMessageFocus(roomId, threadRootId, () =>
        focusLastOwnMessageRef.current()
      ),
    [roomId, threadRootId]
  );
  // Keys on a selected message. Only the row surface itself counts: keys in
  // its buttons, links, menus and the in-place editor keep their own meaning.
  const onSelectionKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      const { target } = event;
      if (
        !(target instanceof HTMLElement) ||
        !target.hasAttribute('data-native-timeline-row-surface') ||
        event.nativeEvent.isComposing
      ) {
        return;
      }
      const action = timelineSelectionKey(event);
      if (!action) return;
      const key = target
        .closest('[data-native-timeline-row-key]')
        ?.getAttribute('data-native-timeline-row-key');
      const index = key ? rowIndexByKeyRef.current.get(key) : undefined;
      const row = index === undefined ? undefined : rows[index];
      if (index === undefined || !row) return;
      // A handled key stops here: Escape must not also close the thread pane,
      // and a letter must not also start typing in the room's message box.
      const handled = () => {
        event.preventDefault();
        event.stopPropagation();
      };
      if (action === 'composer') {
        if (focusTimelineComposer(roomId, threadRootId)) handled();
        return;
      }
      if (action === 'edit') {
        const selectedEventId = rowEventId(row);
        if (
          !selectedEventId ||
          target.dataset.nativeTimelineEditable !== 'true' ||
          !rowKeyboardSelection(row, ownUserId).ownMessage
        ) {
          return;
        }
        handled();
        changeEditing(selectedEventId);
        editReturnsToComposerRef.current = true;
        return;
      }
      const next = adjacentSelectableRow(
        rows.map((candidate) => rowKeyboardSelection(candidate, ownUserId)),
        index,
        action
      );
      if (next !== undefined) {
        handled();
        focusRowSurface(next);
        return;
      }
      // Below the newest message is the message box. Above the oldest loaded
      // one the key scrolls as usual, which loads older messages.
      if (action === 'next' && focusTimelineComposer(roomId, threadRootId)) handled();
    },
    [changeEditing, focusRowSurface, ownUserId, roomId, rows, threadRootId]
  );

  const onFocusEvent = useCallback(
    (targetEventId: string) => {
      const index = findAnchorIndex(rows, { itemId: targetEventId, eventId: targetEventId });
      if (index >= 0) {
        const behavior = preferredScrollBehavior();
        smoothScrollActiveRef.current = behavior === 'smooth';
        virtualizer.scrollToIndex(index, { align: 'center', behavior });
        return;
      }
      // Not in the current window: reopen focused through the native owner.
      setFocusEventId(targetEventId);
    },
    [rows, virtualizer]
  );

  const openThread = useCallback(
    (rootEventId: string, latestEventId?: string, focusEventIdInThread?: string) => {
      if (!rootEventId.startsWith('$') || rootEventId.length <= 1) return;
      // Side pane: the room stays here and the pane owns the thread.
      if (onOpenThreadPane && !threadRootId) {
        onOpenThreadPane(rootEventId, latestEventId, focusEventIdInThread);
        return;
      }
      if (!threadRootId) saveViewport();
      setPreferLiveBottom(false);
      setFocusEventId(undefined);
      setThreadRootId(rootEventId);
      setThreadScrollEventId(focusEventIdInThread ?? latestEventId);
      onOpenThreadRoute?.(rootEventId);
    },
    [onOpenThreadPane, onOpenThreadRoute, saveViewport, threadRootId]
  );

  // Rows are memoised. `onFocusEvent` and `openThread` read the current rows,
  // so their identity changes with every delta; handing them to rows directly
  // re-rendered every mounted row on each edit. Rows get stable forwarders
  // instead, so an edit re-renders only the edited row.
  const rowCallbacksRef = useLatestRef({ onFocusEvent, openThread });
  const rowOnFocusEvent = useCallback(
    (targetEventId: string) => rowCallbacksRef.current.onFocusEvent(targetEventId),
    [rowCallbacksRef]
  );
  const rowOnOpenThread = useCallback(
    (rootEventId: string, latestEventId?: string) =>
      rowCallbacksRef.current.openThread(rootEventId, latestEventId),
    [rowCallbacksRef]
  );

  // Core resolved the routed event of a `focused` open. A thread reply is
  // never in the room stream: open its thread at the reply with the room
  // behind it. A target that cannot be shown leaves the live room usable and
  // says why instead of a generic failure.
  const { focusRoute } = controller;
  const appliedFocusRouteRef = useRef<typeof focusRoute>(undefined);
  useEffect(() => {
    if (!focusRoute || appliedFocusRouteRef.current === focusRoute) return;
    if (focusRoute.eventId !== focusEventId) return;
    appliedFocusRouteRef.current = focusRoute;
    const action = resolveNativeFocusRouteAction(focusRoute.eventId, focusRoute.route);
    if (action.kind === 'open_thread') {
      openThread(action.rootEventId, undefined, action.replyEventId);
    } else if (action.kind === 'notice') {
      setNotice({ tone: 'info', message: action.message });
    }
  }, [focusEventId, focusRoute, openThread]);

  // A focused open that fails (Core error, unreachable event) falls back to
  // the live room with a notice; the room stays usable instead of showing
  // only the error until the user switches rooms.
  const focusedOpenFailed = timelineState.status === 'error' && input.position.kind === 'focused';
  useEffect(() => {
    if (!focusedOpenFailed) return;
    setNotice({ tone: 'info', message: FOCUSED_OPEN_FAILED });
    setFocusEventId(undefined);
    setPreferLiveBottom(true);
  }, [focusedOpenFailed]);

  // New messages from others are read out politely; the virtualized list
  // itself is not live, or every remount and history page would be read.
  const [arrivalAnnouncement, setArrivalAnnouncement] = useState('');
  const announcedTailRef = useRef<string | undefined>(undefined);
  const arrivalPositionKind = readyState?.selectedPosition.kind;
  useEffect(() => {
    announcedTailRef.current = undefined;
    setArrivalAnnouncement('');
  }, [roomId, threadRootId]);
  useEffect(() => {
    if (arrivalPositionKind !== 'live_bottom' && arrivalPositionKind !== 'thread') {
      announcedTailRef.current = undefined;
      return;
    }
    const arrivals = nativeTimelineArrivals(announcedTailRef.current, rows, ownUserId);
    announcedTailRef.current = arrivals.tailEventId;
    if (arrivals.announcement) setArrivalAnnouncement(arrivals.announcement);
  }, [arrivalPositionKind, ownUserId, rows]);

  const inlineExpansion = useInlineThreadExpansion(roomId);
  const inlineHoldFrameRef = useRef(0);
  useEffect(() => () => window.cancelAnimationFrame(inlineHoldFrameRef.current), []);
  // Expanding or collapsing an inline thread is reading, not following the
  // live tail: stop pinning the bottom, and hold the root where it was while
  // its replies load and measure. Any user scroll input ends the hold.
  const toggleInlineThread = useCallback(
    (rootEventId: string) => {
      const scrollEl = scrollRef.current;
      const startTop = scrollEl ? parkedNodeVisualTop(scrollEl, rootEventId) : undefined;
      followingLiveRef.current = false;
      inlineExpansion.toggleExpanded(rootEventId);
      window.cancelAnimationFrame(inlineHoldFrameRef.current);
      if (!scrollEl || startTop === undefined) return;
      const holdUntil = performance.now() + 1200;
      let released = false;
      const release = () => {
        released = true;
      };
      scrollEl.addEventListener('wheel', release, { once: true, passive: true });
      scrollEl.addEventListener('touchstart', release, { once: true, passive: true });
      scrollEl.addEventListener('keydown', release, { once: true });
      const hold = () => {
        if (released) return;
        const currentTop = parkedNodeVisualTop(scrollEl, rootEventId);
        if (currentTop !== undefined && Math.abs(currentTop - startTop) > 0.5) {
          programmaticScrollUntilRef.current = performance.now() + 48;
          scrollEl.scrollTop += currentTop - startTop;
        }
        if (performance.now() < holdUntil) {
          inlineHoldFrameRef.current = window.requestAnimationFrame(hold);
        } else {
          scrollEl.removeEventListener('wheel', release);
          scrollEl.removeEventListener('touchstart', release);
          scrollEl.removeEventListener('keydown', release);
        }
      };
      inlineHoldFrameRef.current = window.requestAnimationFrame(hold);
    },
    [inlineExpansion]
  );
  const threadDisplayValue = useMemo<NativeThreadDisplay>(
    () => ({
      mode: threadDisplay,
      roomId,
      isExpanded: inlineExpansion.isExpanded,
      toggleExpanded: toggleInlineThread,
      openInPane: onOpenThreadPane,
      replyCache: inlineExpansion.replyCache,
      paneRootEventId: threadPaneRootEventId,
    }),
    [
      inlineExpansion,
      onOpenThreadPane,
      roomId,
      threadDisplay,
      threadPaneRootEventId,
      toggleInlineThread,
    ]
  );

  const closeThread = useCallback(() => {
    setThreadRootId(undefined);
    setThreadScrollEventId(undefined);
    setPreferLiveBottom(false);
    onCloseThreadRoute?.();
  }, [onCloseThreadRoute]);

  const jumpToLatest = useCallback(() => {
    setNotice(undefined);
    setPendingLastRead(undefined);
    if (threadRootId) {
      setThreadRootId(undefined);
      setThreadScrollEventId(undefined);
      setPreferLiveBottom(true);
      onCloseThreadRoute?.();
      return;
    }
    // The new provider's layout effect places the tail. Until its geometry
    // confirms the bottom, preserve the control and do not claim visibility.
    const navigation = input;
    void loadLatest()
      .then((accepted) => {
        // A stale native result resolves without adoption. A newer focused
        // navigation in the same room also supersedes this placement intent.
        if (accepted && mountedNavigationRef.current === navigation)
          setLatestPlacementRequest((request) => request + 1);
      })
      .catch((error) => {
        if (mountedNavigationRef.current === navigation)
          showActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.latest));
      });
  }, [input, loadLatest, onCloseThreadRoute, showActionError, threadRootId]);
  // A send into this thread scrolls to the thread's tail; `jumpToLatest`
  // would leave the thread (and close a thread pane).
  const showThreadTail = useCallback(() => setLatestPlacementRequest((request) => request + 1), []);
  // A live stream already carries the sent message as a delta, so a send only
  // needs the tail placed. Asking Core to jump would close and reopen the
  // stream with a full snapshot over IPC (D9).
  const showLatestAfterSend = useCallback(() => {
    if (shouldPlaceLatestLocally(readyStateRef.current?.selectedPosition)) {
      setNotice(undefined);
      setPendingLastRead(undefined);
      setLatestPlacementRequest((request) => request + 1);
      return;
    }
    jumpToLatest();
  }, [jumpToLatest]);
  useEffect(
    () =>
      observeRoomLatestAfterSend(
        roomId,
        threadRootId,
        threadRootId ? showThreadTail : showLatestAfterSend
      ),
    [roomId, threadRootId, showLatestAfterSend, showThreadTail]
  );

  // An event-focused window (a permalink or an unread backlog outside the
  // live window) never follows sync, and Follow live cannot promote it. Once
  // it has paged forward to the room's newest event, the user at its bottom
  // is at the live edge: hand over to the live provider, as iOS does when it
  // reaches the bottom. Only a window that started with newer events to load
  // qualifies; a live-provider stream reports the end from its first frame.
  const forwardPageState = readyState?.snapshot.pagination.forward;
  const [forwardPagesNavigation, setForwardPagesNavigation] = useState<typeof input>();
  useEffect(() => {
    if (forwardPageState === 'available') setForwardPagesNavigation(input);
  }, [forwardPageState, input]);
  const reachedForwardEnd =
    !threadRootId &&
    forwardPageState === 'exhausted' &&
    readyState !== undefined &&
    readyState.selectedPosition.kind !== 'live_bottom' &&
    readyState.selectedPosition.kind !== 'thread' &&
    forwardPagesNavigation === input;
  const forwardEndHandoffRef = useRef<typeof input | undefined>(undefined);
  useEffect(() => {
    if (!reachedForwardEnd || !atLiveBottom || !documentActive) return;
    if (forwardEndHandoffRef.current === input) return;
    forwardEndHandoffRef.current = input;
    jumpToLatest();
  }, [atLiveBottom, documentActive, input, jumpToLatest, reachedForwardEnd]);

  const lastReadPending = lastReadInFlight !== undefined && lastReadInFlight === input;
  const jumpToLastRead = useCallback(() => {
    if (!pendingLastRead || lastReadPending) return;
    const navigation = input;
    setNotice(undefined);
    setLastReadInFlight(navigation);
    void restoreLastRead(pendingLastRead)
      .then((adoptedAnchor) => {
        if (adoptedAnchor !== undefined && mountedNavigationRef.current === navigation) {
          // Core may have resolved the marker to a rendered neighbour; either
          // way the pending frontier is now placed and the action is spent.
          setPendingLastRead(undefined);
          setLastReadPlacementRequest((request) => request + 1);
        }
      })
      .catch((error) => {
        if (mountedNavigationRef.current !== navigation) return;
        // A deleted or hidden marker cannot be reached by retrying.
        if (error instanceof LastReadUnavailableError && error.permanent) {
          setPendingLastRead(undefined);
        }
        showActionError(nativeTimelineActionErrorMessage(error, TIMELINE_ACTION_FAILED.lastRead));
      })
      .finally(() => {
        setLastReadInFlight((current: unknown) => (current === navigation ? undefined : current));
      });
  }, [input, lastReadPending, pendingLastRead, restoreLastRead, showActionError]);

  // From the error view: leave a focused, restored or thread position for
  // the room's live tail. A side-pane thread has its own close instead.
  const canLeaveForLatest = threadRootId
    ? showThreadBack
    : input.position.kind === 'focused' ||
      (input.position.kind === 'normal' && Boolean(input.position.restoredAnchorEventId));
  const leaveForLatest = useCallback(() => {
    setNotice(undefined);
    if (threadRootId) {
      closeThread();
      return;
    }
    setFocusEventId(undefined);
    setPreferLiveBottom(true);
  }, [closeThread, threadRootId]);

  const showingLoading = timelineState.status === 'loading' || focusedOpenFailed;
  const slowLoading = useSlowLoading(showingLoading, input);

  if (timelineState.status === 'unavailable') {
    return (
      <Box
        grow="Yes"
        alignItems="Center"
        justifyContent="Center"
        style={{ padding: config.space.S400 }}
      >
        <Text size="T300">Messages are not available in this window.</Text>
      </Box>
    );
  }
  if (showingLoading) {
    return (
      <Box
        grow="Yes"
        alignItems="Center"
        justifyContent="Center"
        gap="200"
        direction="Column"
        role="status"
        style={{ padding: config.space.S400 }}
      >
        <Box alignItems="Center" gap="200">
          <Spinner variant="Secondary" size="200" />
          <Text size="T300">Loading messages…</Text>
        </Box>
        {slowLoading ? (
          <Box
            direction="Column"
            alignItems="Center"
            gap="200"
            data-native-timeline-slow-loading="true"
          >
            <Text size="T200" priority="300" align="Center">
              This is taking longer than usual. The server may be slow.
            </Text>
            <Button size="300" variant="Secondary" fill="Soft" radii="300" onClick={reload}>
              <Text size="B300">Try again</Text>
            </Button>
          </Box>
        ) : null}
      </Box>
    );
  }
  if (timelineState.status === 'error') {
    return (
      <Box
        grow="Yes"
        direction="Column"
        alignItems="Center"
        justifyContent="Center"
        gap="300"
        style={{ padding: config.space.S400 }}
        data-native-timeline-error="true"
      >
        <Text size="T300" align="Center" role="alert">
          {nativeTimelineLoadErrorMessage(timelineState.error)}
        </Text>
        <Box gap="200" wrap="Wrap" justifyContent="Center">
          <Button size="300" variant="Secondary" fill="Soft" radii="300" onClick={reload}>
            <Text size="B300">Try again</Text>
          </Button>
          {canLeaveForLatest ? (
            <Button size="300" variant="Secondary" fill="Soft" radii="300" onClick={leaveForLatest}>
              <Text size="B300">{threadRootId ? 'Back to room' : 'Go to latest'}</Text>
            </Button>
          ) : null}
        </Box>
      </Box>
    );
  }

  if (!readyState) return null;
  const { snapshot } = readyState;
  const showJumpToLastRead = shouldShowJumpToLastRead(pendingLastRead);
  const showJumpToLatest = shouldShowJumpToLatest(readyState.selectedPosition.kind, atLiveBottom);
  // Scrolled up from the live tail: how many messages from others arrived
  // past the read position. Other windows may not hold the tail, so no count.
  const newMessageCount =
    showJumpToLatest && readyState.selectedPosition.kind === 'live_bottom'
      ? countNativeTimelineNewMessages(rows, snapshot.readState.ownReadEventId, ownUserId)
      : 0;
  const newMessageLabel =
    newMessageCount === 1
      ? t('modernization.timeline.new_message_count_one', '1 new message')
      : t('modernization.timeline.new_message_count_other', {
          count: newMessageCount,
          defaultValue: '{{count}} new messages',
        });
  const eventRowCount = rows.filter((row) => rowEventId(row)).length;
  const hasSparseLoadButton =
    eventRowCount <= 1 &&
    snapshot.pagination.backward === 'available' &&
    paginationInFlight !== 'backwards' &&
    !paginationErrors.backward;
  const backwardOverlay = resolveTimelineHistoryOverlay({
    nativeState: snapshot.pagination.backward,
    inFlight: paginationInFlight === 'backwards',
    error: paginationErrors.backward,
    atEdge: atHistoryEdge.backward,
    canPaginate: snapshot.capabilities.paginateBackward,
    hasSparseLoadButton,
  });
  const forwardOverlay = resolveTimelineHistoryOverlay({
    nativeState: snapshot.pagination.forward,
    inFlight: paginationInFlight === 'forwards',
    error: paginationErrors.forward,
    atEdge: atHistoryEdge.forward,
    canPaginate:
      snapshot.capabilities.paginateForward &&
      canPaginateTimelineForward({
        atLiveBottom,
        positionKind: readyState.selectedPosition.kind,
        followingLive: followingLiveRef.current,
      }),
    hasSparseLoadButton: true,
  });
  // The day of the oldest visible message, shown over the top edge while
  // reading history (not at the live bottom, where it would only say Today).
  const visibleStartRow = rows[virtualizer.getVirtualItems()[0]?.index ?? 0];
  const visibleStartTimestamp = visibleStartRow ? rowTimestampMs(visibleStartRow) : undefined;
  const visibleDateLabel =
    !atLiveBottom && visibleStartTimestamp !== undefined
      ? formatTimelineDayLabel(visibleStartTimestamp)
      : undefined;

  return (
    <NativeThreadDisplayProvider value={threadDisplayValue}>
      <ReactionSenderNamesContext.Provider value={reactionSenderNames}>
        <Box grow="Yes" direction="Column" style={{ minHeight: 0 }}>
          <div role="log" aria-live="polite" className={htmlCss.VisuallyHidden}>
            {arrivalAnnouncement}
          </div>
          {notice ? (
            <NativeTimelineNotice
              tone={notice.tone}
              message={notice.message}
              onDismiss={() => setNotice(undefined)}
            />
          ) : null}
          {streamGap === 'failed' ? (
            <NativeTimelineNotice
              tone="error"
              message={STREAM_GAP_FAILED}
              action={{ label: 'Reload', onClick: reload }}
            />
          ) : null}
          {threadRootId && showThreadBack ? (
            <Box style={{ padding: config.space.S200 }} alignItems="Start">
              <Button
                size="300"
                fill="Soft"
                before={<Icon src={Icons.ArrowLeft} size="100" />}
                onClick={closeThread}
                aria-label="Back to room"
              >
                Back
              </Button>
            </Box>
          ) : null}
          {hasSparseLoadButton ? (
            <Box shrink="No" style={{ padding: `${config.space.S200} ${config.space.S400}` }}>
              <Button onClick={() => requestPagination('backwards')}>
                <Text>Load older messages</Text>
              </Button>
            </Box>
          ) : null}
          <Box grow="Yes" style={{ minHeight: 0, position: 'relative' }}>
            <Scroll
              id="native-timeline-history"
              role="region"
              aria-label={threadRootId ? 'Thread messages' : 'Messages'}
              data-native-timeline-scrolling={virtualizer.isScrolling}
              ref={scrollRef}
              visibility="Always"
              style={{ height: '100%', overscrollBehavior: 'contain' }}
            >
              {rows.length === 0 ? (
                <Box
                  alignItems="End"
                  justifyContent="Start"
                  style={{ minHeight: '100%', padding: config.space.S400 }}
                >
                  {threadRootId ? (
                    <Text size="T300">
                      {t('modernization.timeline.empty_view', 'No messages in this view yet.')}
                    </Text>
                  ) : (
                    <NativeTimelineIntro roomId={roomId} />
                  )}
                </Box>
              ) : null}
              <div
                style={{ height: virtualizer.getTotalSize(), position: 'relative', width: '100%' }}
                // Keys bubble here from the focused message; the box itself is not a control.
                role="presentation"
                onKeyDown={onSelectionKeyDown}
              >
                {virtualizer.getVirtualItems().map((virtualItem) => {
                  const row = rows[virtualItem.index];
                  if (!row) return null;
                  const groupsNext = isGroupedWithPrevious(
                    row,
                    virtualItem.index + 1 < rows.length ? rows[virtualItem.index + 1] : undefined
                  );
                  const spacingToken =
                    row.kind === 'message' && !groupsNext && messageSpacing !== '0'
                      ? config.space[
                          `S${messageSpacing}` as 'S100' | 'S200' | 'S300' | 'S400' | 'S500'
                        ]
                      : undefined;
                  return (
                    <div
                      key={virtualItem.key}
                      ref={virtualizer.measureElement}
                      data-index={virtualItem.index}
                      data-native-timeline-row-key={rowKey(row)}
                      data-native-timeline-row-kind={row.kind}
                      data-native-timeline-event-id={rowEventId(row)}
                      style={{
                        position: 'absolute',
                        top: 0,
                        left: 0,
                        transform: `translateY(${virtualItem.start}px)`,
                        width: '100%',
                        overflowAnchor: 'none',
                        // This padding is part of the measured row box. A margin
                        // on a descendant can escape the box and make adjacent
                        // absolutely positioned rows overlap after measurement.
                        paddingBottom: spacingToken,
                      }}
                    >
                      <NativeTimelineRow
                        row={row}
                        sessionGeneration={snapshot.sessionGeneration}
                        grouped={isGroupedWithPrevious(
                          virtualItem.index > 0 ? rows[virtualItem.index - 1] : undefined,
                          row
                        )}
                        groupsNext={groupsNext}
                        roomId={roomId}
                        pinnedEventIds={snapshot.pinnedEventIds}
                        sourceEncryptionStatus={sourceEncryptionStatus}
                        roomIsDirect={roomSummary?.isDirect}
                        roomJoinRule={roomSummary?.joinRule}
                        onActionError={showActionError}
                        onFocusEvent={rowOnFocusEvent}
                        onViewReactions={viewReactions}
                        onOpenThread={rowOnOpenThread}
                        activeThreadRoot={threadRootId}
                        onOpenMarkdownPreview={setFilePreview}
                        onOpenMediaViewer={setMediaViewer}
                        editing={editingEventId !== undefined && rowEventId(row) === editingEventId}
                        onEditingChange={changeEditing}
                        restoreFocusAfterEdit={restoreFocusAfterEdit}
                        ownQuestionReply={
                          ownQuestionReplies && row.kind === 'message' && row.agentQuestion
                            ? ownQuestionReplies.get(rowEventId(row) ?? '')
                            : undefined
                        }
                      />
                    </div>
                  );
                })}
              </div>
            </Scroll>
            <NativeTimelineHistoryStatus
              edge="backward"
              kind={backwardOverlay.kind}
              errorMessage={backwardOverlay.message}
              visibleDateLabel={visibleDateLabel}
              onRetry={() => requestPagination('backwards')}
              onLoadMore={() => requestPagination('backwards')}
            />
            <NativeTimelineHistoryStatus
              edge="forward"
              kind={forwardOverlay.kind}
              errorMessage={forwardOverlay.message}
              onRetry={() => requestPagination('forwards')}
              onLoadMore={() => requestPagination('forwards')}
            />
            {(showJumpToLastRead || showJumpToLatest) && (
              <Box
                direction="Column"
                gap="200"
                alignItems="End"
                style={{
                  position: 'absolute',
                  right: config.space.S400,
                  bottom: config.space.S300,
                }}
              >
                {showJumpToLastRead && (
                  <Button
                    variant="Secondary"
                    fill="Soft"
                    radii="Pill"
                    outlined
                    size="300"
                    className={depthCss.quietInteractiveSurface}
                    before={
                      lastReadPending ? (
                        <Spinner variant="Secondary" size="50" />
                      ) : (
                        <Icon src={Icons.MessageUnread} size="100" />
                      )
                    }
                    aria-busy={lastReadPending}
                    aria-disabled={lastReadPending}
                    data-native-timeline-last-read-pending={lastReadPending || undefined}
                    onClick={jumpToLastRead}
                  >
                    <Text size="B300">Jump to Last Read</Text>
                  </Button>
                )}
                {showJumpToLatest && newMessageCount > 0 && (
                  <Button
                    variant="Primary"
                    fill="Solid"
                    radii="Pill"
                    size="300"
                    aria-label="Jump to latest"
                    aria-description={newMessageLabel}
                    data-native-timeline-new-count={newMessageCount}
                    after={<Icon src={Icons.ChevronBottom} size="100" />}
                    onClick={jumpToLatest}
                  >
                    <Text size="B300">{newMessageLabel}</Text>
                  </Button>
                )}
                {showJumpToLatest && newMessageCount === 0 && (
                  <TooltipProvider
                    position="Top"
                    offset={4}
                    tooltip={
                      <Tooltip>
                        <Text>Jump to latest</Text>
                      </Tooltip>
                    }
                  >
                    {(triggerRef) => (
                      <IconButton
                        ref={triggerRef}
                        variant="SurfaceVariant"
                        radii="Pill"
                        outlined
                        size="300"
                        className={depthCss.quietInteractiveSurface}
                        aria-label="Jump to latest"
                        onClick={jumpToLatest}
                      >
                        <Icon src={Icons.ChevronBottom} size="300" />
                      </IconButton>
                    )}
                  </TooltipProvider>
                )}
              </Box>
            )}
          </Box>
          <Overlay
            open={Boolean(reactionViewer)}
            backdrop={<OverlayBackdrop />}
            onContextMenu={(event: React.MouseEvent) => event.stopPropagation()}
          >
            <OverlayCenter>
              <FocusTrap
                focusTrapOptions={{
                  initialFocus: false,
                  // The opener (a menu item or pill) may be gone; return to the message.
                  setReturnFocus: returnFocusOrFallback(() =>
                    reactionViewer
                      ? scrollRef.current?.querySelector<HTMLElement>(
                          `[data-native-timeline-event-id="${CSS.escape(
                            reactionViewer.eventId
                          )}"] [role="group"]`
                        )
                      : undefined
                  ),
                  onDeactivate: () => setReactionViewer(null),
                  clickOutsideDeactivates: true,
                  escapeDeactivates: stopPropagation,
                }}
              >
                <Modal variant="Surface" size="300" aria-label="Reactions">
                  {reactionViewer ? (
                    <ReactionViewer
                      roomId={roomId}
                      targetEventId={reactionViewer.eventId}
                      reactions={reactionViewer.reactions}
                      initialKey={reactionViewer.initialKey}
                      ownUserId={ownUserId}
                      canRedactOwn={Boolean(snapshot.capabilities.canRedactOwn)}
                      canRedactOther={Boolean(snapshot.capabilities.canRedactOther)}
                      requestClose={() => setReactionViewer(null)}
                    />
                  ) : null}
                </Modal>
              </FocusTrap>
            </OverlayCenter>
          </Overlay>
          {filePreview ? (
            <NativeTimelineMarkdownPreview
              target={filePreview}
              onClose={() => setFilePreview(undefined)}
            />
          ) : null}
          {mediaViewer ? (
            <NativeTimelineMediaViewer
              target={mediaViewer}
              onClose={() => setMediaViewer(undefined)}
            />
          ) : null}
        </Box>
      </ReactionSenderNamesContext.Provider>
    </NativeThreadDisplayProvider>
  );
}
