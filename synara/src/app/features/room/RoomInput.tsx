import React, {
  ClipboardEventHandler,
  ChangeEventHandler,
  KeyboardEventHandler,
  forwardRef,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react';
import { useAtom, useAtomValue, useStore } from 'jotai';
import { isKeyHotkey } from 'is-hotkey';
import type { EventedRoomReading } from '../../utils/roomEvents';
import { MsgType } from '../../utils/messageContent';
import { useTranslation } from 'react-i18next';
import { Descendant, Transforms, Editor } from 'slate';
import { ReactEditor } from 'slate-react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Dialog,
  IconButton,
  Input,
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
} from '../../components/ui';
import { config, toRem } from '../../theme';
import FocusTrap from '../../components/FocusTrap';
import { InlineMessage } from '../../components/inline-message';
import { showToast } from '../../components/toast';

import { requestRoomLatestAfterSend } from './nativeTimelineNavigation';
import { useComposerTimelineSelection } from './useComposerTimelineSelection';
import * as depthCss from '../../styles/Depth.css';
import {
  EditorChangeHandler,
  Toolbar,
  toMatrixCustomHTML,
  toPlainText,
  AUTOCOMPLETE_PREFIXES,
  AutocompletePrefix,
  AutocompleteQuery,
  getAutocompleteQuery,
  getPrevWorldRange,
  resetEditor,
  RoomMentionAutocomplete,
  UserMentionAutocomplete,
  EmoticonAutocomplete,
  createEmoticonElement,
  createMentionElement,
  moveCursor,
  resetEditorHistory,
  customHtmlEqualsPlainText,
  trimCustomHtml,
  isEmptyEditor,
  exitFormatting,
  getBeginCommand,
  trimCommand,
  getContentMentions,
  shouldPreventDefaultForClipboardInsert,
  insertClipboardData,
  type AutocompleteSelectFirstRef,
  focusEditorAfterRender,
} from '../../components/editor';
import { EmojiBoard } from '../../components/emoji-board';
import { TUploadContent, getMxIdLocalPart } from '../../utils/matrix';
import { useTypingStatusUpdater } from '../../hooks/useTypingStatusUpdater';
import { useFilePicker } from '../../hooks/useFilePicker';
import {
  FILE_DROP_REGION_ATTRIBUTE,
  useFileDropZone,
  windowPasteTargetsComposer,
} from '../../hooks/useFileDrop';
import {
  TUploadItem,
  TUploadMetadata,
  roomIdToMsgDraftAtomFamily,
  roomIdToUploadItemsAtomFamily,
  roomUploadAtomFamily,
} from '../../state/room/roomInputDrafts';
import { composerMentionInsertAtom } from '../../state/composerMentionInsert';
import { composerFocusRequestAtom } from '../../state/composerFocusRequest';
import { UploadCardRenderer } from '../../components/upload-card';
import {
  UploadBoard,
  UploadBoardContent,
  UploadBoardHeader,
  UploadSendOptions,
} from '../../components/upload-board';
import { Upload, UploadStatus, createUploadFamilyObserverAtom } from '../../state/upload';
import {
  editableActiveElement,
  getDataTransferFiles,
  shouldProbeNativeClipboardImage,
  snapshotClipboardText,
} from '../../utils/dom';
import { safeFile } from '../../utils/mimeTypes';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { getMemberDisplayName, trimReplyFromBody } from '../../utils/room';
import { isImeKeyEvent, stopPropagation } from '../../utils/keyboard';
import { CommandAutocomplete } from './CommandAutocomplete';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { useOpenUserRoomProfile } from '../../state/hooks/userRoomProfile';
import { useSpaceOptionally } from '../../hooks/useSpace';
import { readRoomMembersWithNativeOwner } from '../../hooks/nativeRoomMembersOwner';
import type { CommandSuggestion, ComposerMessage } from '../matrix-dto/generated';
import { resolveTypedMentions, runComposerCommand } from './nativeComposerCommands';
import { applyTypedMentions, typedMentionSource } from './typedMentions';
import { CommandConfirmDialog, CommandHelpDialog } from './ComposerCommandDialogs';
import { mobileOrTablet } from '../../utils/user-agent';
import { ReplyQuote, ThreadIndicator } from '../../components/message';
import { roomToParentsAtom } from '../../state/room/roomToParents';
import { useImagePackRooms } from '../../hooks/useImagePackRooms';
import { usePowerLevelsContext } from '../../hooks/usePowerLevels';
import colorMXID from '../../../util/colorMXID';
import { useIsDirectRoom } from '../../hooks/useRoom';
import { useAccessiblePowerTagColors, useGetMemberPowerTag } from '../../hooks/useMemberPowerTag';
import { useRoomCreators } from '../../hooks/useRoomCreators';
import { useTheme } from '../../hooks/useTheme';
import { useRoomCreatorsTag } from '../../hooks/useRoomCreatorsTag';
import { usePowerLevelTags } from '../../hooks/usePowerLevelTags';
import { useComposingCheck } from '../../hooks/useComposingCheck';
import { useClientConfig } from '../../hooks/useClientConfig';
import { isDesktopPlatform, readPlatformClipboardImage } from '../../platform';
import { gifPickerEnabled, gifSearchAvailable, gifSendsAsLink } from '../../utils/gifProvider';
import type { GifResult } from '../../utils/gifProvider';
import { GifPicker } from './gif/GifPicker';
import { typedCommandName } from './typedGifCommand';
import { GIF_SEARCH_SETTING } from '../settings/settingsPages';
import { useOpenAppSettings } from '../../state/appSettings';
import {
  clearRoomDraft,
  loadRoomDraft,
  loadRoomDraftUpdatedAt,
  saveRoomDraft,
} from '../../utils/drafts';
import { draftMarkdownOf, useSyncedRoomDraft } from './useSyncedRoomDraft';
import { draftSlotFor } from './nativeDraftSync';
import { createCoalescingScheduler } from './coalescingScheduler';
import { BEFORE_QUIT_EVENT } from '../../utils/beforeQuit';
import { createComposerDraftPersistence, type DraftTarget } from './composerDraftPersistence';
import type { ComposerRestore } from './composerSafetyNetPolicy';
import {
  DEFAULT_POLL_SELECTIONS,
  MAX_POLL_SELECTIONS,
  normalizePollParts,
  type ParsedPoll,
} from '../../utils/polls';
import { RoomComposer } from './RoomComposer';
import * as css from './RoomComposer.css';
import { VoiceRecorderBar } from './VoiceComposerControls';
import { useRoomVoiceComposer } from './useRoomVoiceComposer';
import {
  fileToNativeAttachmentBytes,
  nativeComposerAttachmentReady,
  sendComposerAttachmentWithNativeOwner,
} from './nativeSendAttachment';
import { sendComposerGifWithNativeOwner } from './nativeSendGif';
import {
  sendPollCommandWithNativeDesktopOwner,
  sendPollWithNativeDesktopOwner,
} from './nativePoll';
import { sendPlainTextWithNativeOwner } from './nativeSendText';
import {
  clearNativeComposerReplyDraft,
  nativeComposerSendRelation,
  setNativeComposerReplyDraft,
  useNativeComposerReplyDraft,
} from './nativeComposerDraft';
import {
  COMPOSER_UNFURL_DEBOUNCE_MS,
  fetchDeviceLinkPreview,
  linkPreviewsEnabled,
  trailingComposerPreviewUrl,
  type NativeLinkPreview,
} from './nativeLinkUnfurl';
import { NativeLinkUnfurlCard } from './nativeLinkUnfurlCard';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { useNativeThreadRoot } from './nativeThreadViewContext';
import type { AttachmentSendPlan } from './attachmentSendPlan';
import {
  completeAttachmentSendStep,
  hasTrailingAttachmentText,
  makeOrReuseAttachmentSendPlan,
} from './attachmentSendPlan';
import { renderComposerHtml } from '../../components/editor/composerMarkdown';
import { getMyUserId, getSafeMyUserId } from '../../state/nativeIdentity';
import {
  ComposerSendQueue,
  cloneComposerContent,
  composerContentIsEmpty,
  mergeRestoredComposerContent,
  restoreComposerContent,
  stashComposerSendError,
  takeComposerSendError,
} from './composerSendQueue';
import {
  COMPOSER_NOT_SIGNED_IN,
  ComposerUserError,
  composerCommandErrorMessage,
  composerErrorMessage,
  composerSendErrorMessage,
} from './composerSendError';
import type { NativeUploadSendState } from '../../components/upload-card/UploadCardRenderer';
import { useMediaConfig } from '../../hooks/useMediaConfig';
import {
  attachmentTooLargeMessage,
  effectiveNativeAttachmentLimit,
  mediaConfigUploadLimit,
} from '../../utils/nativeMediaLimits';

/** The composer opens its GIF picker for /gif itself; Core runs every other command. */
const GIF_COMMAND = 'gif';

/** How long a command confirmation banner stays visible before auto-dismissing. */
const COMMAND_NOTICE_AUTO_DISMISS_MS = 5000;

const WIRE_MSGTYPE = {
  text: MsgType.Text,
  emote: MsgType.Emote,
  notice: MsgType.Notice,
} as const;

/** A command Core is asked to run, kept so a confirmation can run it again. */
type ComposerCommandRun = {
  draftKey: string;
  content: Descendant[];
  commandName: string;
  /** The whole composer text, command included. */
  text: string;
  /** The reply draft shown when the command was sent. */
  reply?: NativeComposerReplyDraftLike;
};

type NativeComposerReplyDraftLike = Parameters<typeof nativeComposerSendRelation>[0];

/** One queued composer send, with what goes back to the composer if it fails. */
type ComposerSendItem = {
  draftKey: string;
  content: Descendant[];
  /** Set for an action command such as /invite, for its error copy. */
  commandName?: string;
  /** Composer files this send owns. */
  transactionIds: string[];
  /** The Core reply draft this send consumes. */
  replyRevision?: number;
};

interface RoomInputProps {
  editor: Editor;
  roomId: string;
  room: EventedRoomReading;
  /**
   * The side-pane thread composer sends into this root. It keeps its own
   * draft and uploads; after a send only the view showing this thread moves.
   * Without it the composer follows the room's open thread view.
   */
  threadRootOverride?: string;
  /**
   * Set when the composer safety net remounts this composer after an error:
   * the draft to start with, in place of the stored one. `empty` (Start
   * fresh) erases the stored draft the way erasing the text does.
   */
  restore?: ComposerRestore;
}

/** The local draft key: the room, or `room#thread:root` for a thread pane. */
export const roomInputDraftKey = (roomId: string, threadRootOverride?: string): string =>
  threadRootOverride ? `${roomId}#thread:${threadRootOverride}` : roomId;

/**
 * The safety net's draft keeper for one room composer: writes the draft it
 * holds where RoomInput reads it on mount (the draft atom and localStorage).
 */
export const useKeepRoomInputDraft = (roomId: string, threadRootOverride?: string) => {
  const store = useStore();
  const draftKey = roomInputDraftKey(roomId, threadRootOverride);
  return useCallback(
    (restore: ComposerRestore) => {
      if (restore.mode === 'empty') return;
      saveRoomDraft(window.localStorage, getSafeMyUserId(), draftKey, restore.nodes);
      store.set(
        roomIdToMsgDraftAtomFamily(draftKey),
        JSON.parse(JSON.stringify(restore.nodes)) as Descendant[]
      );
    },
    [draftKey, store]
  );
};

export const RoomInput = forwardRef<HTMLDivElement, RoomInputProps>(
  ({ editor, roomId, room, threadRootOverride, restore }, ref) => {
    const draftKey = roomInputDraftKey(roomId, threadRootOverride);
    const clientConfig = useClientConfig();
    const [enterForNewline] = useSetting(settingsAtom, 'enterForNewline');
    const [isMarkdown] = useSetting(settingsAtom, 'isMarkdown');
    const [hideActivity] = useSetting(settingsAtom, 'hideActivity');
    const [legacyUsernameColor] = useSetting(settingsAtom, 'legacyUsernameColor');
    const [gifSearchEnabled, setGifSearchEnabled] = useSetting(settingsAtom, 'gifSearchEnabled');
    const [gifOnboardingDismissed, setGifOnboardingDismissed] = useSetting(
      settingsAtom,
      'gifOnboardingDismissed'
    );
    const { t } = useTranslation();
    const direct = useIsDirectRoom();
    const composerToolsBtnRef = useRef<HTMLButtonElement>(null);
    const roomToParents = useAtomValue(roomToParentsAtom);
    const powerLevels = usePowerLevelsContext();
    const creators = useRoomCreators(room);

    const [msgDraft, setMsgDraft] = useAtom(roomIdToMsgDraftAtomFamily(draftKey));
    const [mentionInsert, setMentionInsert] = useAtom(composerMentionInsertAtom);
    useEffect(() => {
      if (!mentionInsert || mentionInsert.roomId !== roomId) return;
      const mentionEl = createMentionElement(
        mentionInsert.userId,
        mentionInsert.name.startsWith('@') ? mentionInsert.name : `@${mentionInsert.name}`,
        getMyUserId() === mentionInsert.userId
      );
      Transforms.insertNodes(editor, mentionEl);
      moveCursor(editor, true);
      focusEditorAfterRender(editor);
      setMentionInsert(undefined);
    }, [mentionInsert, roomId, editor, setMentionInsert]);
    // A notification's Reply opens this room ready to type.
    const [focusRequest, setFocusRequest] = useAtom(composerFocusRequestAtom);
    useEffect(() => {
      if (!focusRequest || focusRequest.roomId !== roomId || threadRootOverride) return;
      focusEditorAfterRender(editor);
      setFocusRequest(undefined);
    }, [focusRequest, roomId, threadRootOverride, editor, setFocusRequest]);
    const roomThreadRootEventId = useNativeThreadRoot(roomId);
    const threadRootEventId = threadRootOverride ?? roomThreadRootEventId;
    // "Message #room" in a channel and "Message Name" in a DM, as on iOS.
    const composerRoomName = room?.name?.trim();
    const composerPlaceholder = threadRootEventId
      ? t('composer.thread_placeholder', 'Reply in thread')
      : !composerRoomName
        ? t('composer.placeholder', 'Send a message...')
        : direct
          ? t('composer.direct_placeholder', {
              name: composerRoomName,
              defaultValue: 'Message {{name}}',
            })
          : t('composer.room_placeholder', {
              room: composerRoomName,
              defaultValue: 'Message #{{room}}',
            });
    const coreReplyDraft = useNativeComposerReplyDraft(roomId, threadRootEventId);
    // A queued send owns the reply it was written as. The preview hides until
    // the send clears it (or fails and gives it back), so the next message is
    // not sent as a second reply.
    const [claimedReplyRevisions, setClaimedReplyRevisions] = useState<ReadonlySet<number>>(
      () => new Set()
    );
    const replyDraft =
      coreReplyDraft && !claimedReplyRevisions.has(coreReplyDraft.draftRevision)
        ? coreReplyDraft
        : undefined;
    const clearReplyDraft = useCallback(
      async (expectedDraftRevision: number) => {
        const result = await clearNativeComposerReplyDraft({
          roomId,
          expectedDraftRevision,
          threadRootEventId,
        });
        if (result === 'unavailable') {
          throw new Error('Native reply draft clear is unavailable.');
        }
      },
      [roomId, threadRootEventId]
    );
    const clearReplyDraftAfterSend = useCallback(
      async (expectedDraftRevision: number | undefined, onFailure: () => void) => {
        if (expectedDraftRevision === undefined) return;
        try {
          await clearReplyDraft(expectedDraftRevision);
        } catch {
          // The send already completed. Preserve the visible Core-backed draft
          // and report cleanup separately so retry cannot duplicate the message.
          onFailure();
        }
      },
      [clearReplyDraft]
    );
    const replyUserID = replyDraft?.senderId;

    const [syncDrafts] = useSetting(settingsAtom, 'syncDrafts');
    // What the composer opens with: the same choice the restore effect makes.
    const openingDraft = msgDraft.length > 0 ? msgDraft : undefined;
    const storedMarkdown = useMemo(() => {
      const nodes = openingDraft ?? loadRoomDraft(window.localStorage, getSafeMyUserId(), draftKey);
      return nodes ? draftMarkdownOf(nodes, isMarkdown) : '';
    }, [draftKey, isMarkdown, openingDraft]);
    // Read once per draft, not on every render (it parses the stored draft).
    const storedUpdatedAt = useMemo(
      () => loadRoomDraftUpdatedAt(window.localStorage, getSafeMyUserId(), draftKey),
      [draftKey]
    );
    const syncedDraft = useSyncedRoomDraft({
      editor,
      roomId,
      threadRootOverride,
      isMarkdown,
      enabled: syncDrafts,
      replyToEventId: replyDraft?.eventId,
      storedUpdatedAt,
      storedMarkdown,
      applyReplyTo: (eventId) => {
        // A thread pane's replies stay in its thread; only the room composer
        // takes a peer's reply target.
        if (!threadRootOverride) void setNativeComposerReplyDraft({ roomId, eventId });
      },
    });

    const powerLevelTags = usePowerLevelTags(room, powerLevels);
    const creatorsTag = useRoomCreatorsTag();
    const getMemberPowerTag = useGetMemberPowerTag(room, creators, powerLevels);
    const theme = useTheme();
    const accessibleTagColors = useAccessiblePowerTagColors(
      theme.kind,
      creatorsTag,
      powerLevelTags
    );

    const replyPowerTag = replyUserID ? getMemberPowerTag(replyUserID) : undefined;
    const replyPowerColor = replyPowerTag?.color
      ? accessibleTagColors.get(replyPowerTag.color)
      : undefined;
    const replyUsernameColor =
      legacyUsernameColor || direct ? colorMXID(replyUserID ?? '') : replyPowerColor;

    const [uploadBoard, setUploadBoard] = useState(true);
    const [selectedFiles, setSelectedFiles] = useAtom(roomIdToUploadItemsAtomFamily(draftKey));
    const [nativeComposerSend, setNativeComposerSend] = useState<boolean | undefined>(undefined);
    const uploadFamilyObserverAtom = createUploadFamilyObserverAtom(
      roomUploadAtomFamily,
      selectedFiles.map((f) => f.file)
    );
    const attachmentSendPlan = useRef<AttachmentSendPlan | undefined>(undefined);
    // Files owned by a queued send, and the one Core is uploading now.
    const [claimedTransactionIds, setClaimedTransactionIds] = useState<ReadonlySet<string>>(
      () => new Set()
    );
    const [uploadingTransactionId, setUploadingTransactionId] = useState<string>();
    const claimedTransactionIdsRef = useRef<ReadonlySet<string>>(claimedTransactionIds);
    const claimedReplyRevisionsRef = useRef<ReadonlySet<number>>(claimedReplyRevisions);
    const store = useStore();
    const mediaConfig = useMediaConfig();
    const attachmentLimit = effectiveNativeAttachmentLimit(mediaConfigUploadLimit(mediaConfig));
    const autocompleteSelectFirst: AutocompleteSelectFirstRef = useRef(undefined);

    useEffect(() => {
      let cancelled = false;
      void nativeComposerAttachmentReady().then((ready) => {
        if (!cancelled) setNativeComposerSend(ready);
      });
      return () => {
        cancelled = true;
      };
    }, [roomId]);

    const imagePackRooms: string[] = useImagePackRooms(roomId, roomToParents);

    const [toolbar, setToolbar] = useSetting(settingsAtom, 'editorToolbar');
    // Send is the dominant control only while there is something to send.
    const [draftHasText, setDraftHasText] = useState(() => !isEmptyEditor(editor));
    const canSend = draftHasText || selectedFiles.length > 0;
    const [composerToolsAnchor, setComposerToolsAnchor] = useState<RectCords>();
    useEffect(() => {
      if (!composerToolsAnchor) return undefined;
      const onPointerDown = (event: PointerEvent) => {
        const target = event.target;
        if (!(target instanceof Node)) {
          setComposerToolsAnchor(undefined);
          return;
        }
        if (composerToolsBtnRef.current?.contains(target)) return;
        const menu = document.querySelector('[data-composer-tools-menu="true"]');
        if (menu?.contains(target)) return;
        setComposerToolsAnchor(undefined);
      };
      document.addEventListener('pointerdown', onPointerDown, true);
      return () => document.removeEventListener('pointerdown', onPointerDown, true);
    }, [composerToolsAnchor]);
    const [emojiBoardOpen, setEmojiBoardOpen] = useState(false);
    const [autocompleteQuery, setAutocompleteQuery] =
      useState<AutocompleteQuery<AutocompletePrefix>>();
    const [gifPickerAnchor, setGifPickerAnchor] = useState<RectCords>();
    const gifPickerEscapeCloseRef = useRef(false);
    const [gifSending, setGifSending] = useState(false);
    const [gifSendError, setGifSendError] = useState<string>();
    // Search the picker opens with, from `/gif <query>`; bumping the key
    // remounts the picker so a new command starts a fresh search.
    const [gifPickerQuery, setGifPickerQuery] = useState({ query: '', key: 0 });
    const [sendError, setSendError] = useState<string>();
    const [composerPreviewUrl, setComposerPreviewUrl] = useState<string>();
    const [composerPreview, setComposerPreview] = useState<NativeLinkPreview | null>(null);
    const [composerPreviewDismissed, setComposerPreviewDismissed] = useState<string>();
    const [linkPreviews] = useSetting(settingsAtom, 'linkPreviews');
    const [pollAnchor, setPollAnchor] = useState<RectCords>();
    const [pollQuestion, setPollQuestion] = useState('');
    const [pollAnswers, setPollAnswers] = useState(['', '']);
    const [pollMaxSelections, setPollMaxSelections] = useState(DEFAULT_POLL_SELECTIONS);
    const [pollError, setPollError] = useState<string>();
    const [pollSending, setPollSending] = useState(false);
    const gifProviderAvailable = gifPickerEnabled(clientConfig.gifPicker);
    const gifPickerAvailable = gifSearchAvailable(clientConfig.gifPicker, gifSearchEnabled);
    const gifOnboardingVisible =
      gifProviderAvailable && !gifSearchEnabled && !gifOnboardingDismissed;
    // With a provider but GIF search off (also after "Not now"), the "+" menu
    // keeps its GIF item and opens the "Enable GIFs?" prompt, so GIFs stay
    // findable. Without a provider there is nothing to turn on: no item.
    const gifPromptAvailable = gifProviderAvailable && !gifSearchEnabled;
    const gifCommandDisabledMessage = t(
      'modernization.gif.command_disabled',
      'Turn on GIF search in Settings → Media & links to use /gif.'
    );
    const openAppSettings = useOpenAppSettings();

    const sendTypingStatus = useTypingStatusUpdater(roomId);

    const voiceReplyRelation = useMemo(
      () => nativeComposerSendRelation(replyDraft, threadRootEventId),
      [replyDraft, threadRootEventId]
    );
    const voiceComposer = useRoomVoiceComposer({
      roomId,
      isDirect: direct,
      nativeReady: Boolean(nativeComposerSend),
      replyRelation: voiceReplyRelation,
      clearReplyDraftAfterSend,
      onError: setSendError,
    });

    const sendSlashPoll = useCallback(
      async (poll: ParsedPoll) => {
        // Snapshot both fields from the one visible Core draft before the
        // asynchronous send begins; no Jotai/local relation may diverge.
        const sendRelation = nativeComposerSendRelation(replyDraft, threadRootEventId);
        const owner = await sendPollCommandWithNativeDesktopOwner(
          {
            roomId,
            question: poll.question,
            answers: poll.answers.map((answer) => answer.text),
            maxSelections: poll.maxSelections,
            threadRoot: sendRelation.threadRoot,
            replyTo: sendRelation.replyTo,
          },
          () =>
            clearReplyDraftAfterSend(sendRelation.draftRevision, () => {
              setSendError(
                t(
                  'composer.reply_clear_after_send_failed',
                  'Poll sent, but the reply state could not be cleared.'
                )
              );
            })
        );
        if (owner === 'legacy') throw new ComposerUserError(COMPOSER_NOT_SIGNED_IN);
      },
      [clearReplyDraftAfterSend, replyDraft, roomId, t, threadRootEventId]
    );
    const { navigateRoom } = useRoomNavigate();
    const openUserProfile = useOpenUserRoomProfile();
    const space = useSpaceOptionally();
    const [commandNotice, setCommandNotice] = useState<{ id: number; message: string }>();
    const [commandNoticePaused, setCommandNoticePaused] = useState(false);
    const commandNoticeIdRef = useRef(0);
    const showCommandNotice = useCallback((message: string) => {
      commandNoticeIdRef.current += 1;
      setCommandNoticePaused(false);
      setCommandNotice({ id: commandNoticeIdRef.current, message });
    }, []);
    const clearCommandNotice = useCallback(() => {
      setCommandNotice(undefined);
      setCommandNoticePaused(false);
    }, []);
    useEffect(() => {
      if (!commandNotice || commandNoticePaused) return undefined;
      const timer = window.setTimeout(() => {
        setCommandNotice((current) => (current?.id === commandNotice.id ? undefined : current));
      }, COMMAND_NOTICE_AUTO_DISMISS_MS);
      return () => window.clearTimeout(timer);
    }, [commandNotice, commandNoticePaused]);
    const [commandConfirmation, setCommandConfirmation] = useState<
      ComposerCommandRun & { title: string; message: string; confirmLabel: string }
    >();
    const [commandHelp, setCommandHelp] = useState<CommandSuggestion[]>();

    /**
     * `content` with "@Name" typed as text turned into mention pills when
     * Core finds exactly one member by that name. A failed member read sends
     * the text as typed.
     */
    const withTypedMentions = useCallback(
      async (content: Descendant[]): Promise<Descendant[]> => {
        const source = typedMentionSource(content);
        if (!source.includes('@')) return content;
        try {
          const members = (await readRoomMembersWithNativeOwner(roomId, isSynaraDesktop())) ?? [];
          const candidates = members
            .filter((member) => member.membership === 'join' || member.membership === 'invite')
            .map((member) => ({ userId: member.userId, displayName: member.displayName ?? null }));
          const mentions = await resolveTypedMentions(source, candidates, getMyUserId() ?? '');
          return applyTypedMentions(content, mentions);
        } catch {
          return content;
        }
      },
      [roomId]
    );

    const handleFiles = useCallback(
      async (files: File[]) => {
        setUploadBoard(true);
        const safeFiles = files.map(safeFile);
        const fileItems: TUploadItem[] = [];
        // Native Rust encrypts in e2e rooms. JS encrypt is retired.
        const nativeReady = await nativeComposerAttachmentReady().catch(() => false);
        setNativeComposerSend(nativeReady);
        if (!nativeReady) {
          // Callers (drop, paste, picker) do not await; report here.
          setSendError(
            'Synara is not signed in to your Matrix account, so files can not be attached. Sign in again, then attach them.'
          );
          return;
        }
        safeFiles.forEach((f) =>
          fileItems.push({
            transactionId: `synara-attachment-${crypto.randomUUID()}`,
            file: f,
            originalFile: f,
            encInfo: undefined,
            metadata: {
              markedAsSpoiler: false,
            },
          })
        );
        setSelectedFiles({
          type: 'PUT',
          item: fileItems,
        });
      },
      [setSelectedFiles]
    );
    const pickFile = useFilePicker(handleFiles, true);
    const handleNativeClipboardImage = useCallback(async () => {
      // A failed probe falls back to pasting the clipboard's text.
      const file = await readPlatformClipboardImage().catch(() => undefined);
      if (file) {
        void handleFiles([file]);
        return true;
      }
      return false;
    }, [handleFiles]);
    const handlePaste: ClipboardEventHandler = useCallback(
      (evt) => {
        const files = getDataTransferFiles(evt.clipboardData);
        if (files) {
          evt.preventDefault();
          void handleFiles(files);
          return;
        }

        if (isDesktopPlatform() && shouldProbeNativeClipboardImage(evt.clipboardData)) {
          evt.preventDefault();
          // The clipboard is unreadable once this handler returns; keep its
          // text for the fallback that runs after the native image probe.
          const clipboardText = snapshotClipboardText(evt.clipboardData);
          void handleNativeClipboardImage().then((handled) => {
            if (!handled) {
              insertClipboardData(editor, clipboardText);
            }
          });
          return;
        }

        const insertion = insertClipboardData(editor, evt.clipboardData);
        if (shouldPreventDefaultForClipboardInsert(insertion)) {
          evt.preventDefault();
        }
      },
      [editor, handleFiles, handleNativeClipboardImage]
    );
    const dropAnchorRef = useRef<HTMLDivElement | null>(null);
    const setRootRef = useCallback(
      (node: HTMLDivElement | null) => {
        dropAnchorRef.current = node;
        if (typeof ref === 'function') ref(node);
        else if (ref) ref.current = node;
      },
      [ref]
    );
    useEffect(() => {
      const handleWindowPaste = (evt: ClipboardEvent) => {
        if (editableActiveElement()) return;
        const portalContainer = document.getElementById('portalContainer');
        if (portalContainer && portalContainer.children.length > 0) return;
        if (!evt.clipboardData) return;
        // With the thread pane open both composers hear this; only one takes it.
        const ownRegion = dropAnchorRef.current?.closest(`[${FILE_DROP_REGION_ATTRIBUTE}]`);
        if (!windowPasteTargetsComposer(ownRegion, document.activeElement, !threadRootOverride)) {
          return;
        }

        const files = getDataTransferFiles(evt.clipboardData);
        if (!files) {
          if (!isDesktopPlatform() || !shouldProbeNativeClipboardImage(evt.clipboardData)) return;
          evt.preventDefault();
          void handleNativeClipboardImage();
          return;
        }

        evt.preventDefault();
        void handleFiles(files);
      };

      window.addEventListener('paste', handleWindowPaste);
      return () => {
        window.removeEventListener('paste', handleWindowPaste);
      };
    }, [handleFiles, handleNativeClipboardImage, threadRootOverride]);
    const handleDroppedTooLarge = useCallback(
      (rejected: { name: string; size: number }[]) => {
        setSendError(
          rejected
            .map((file) => attachmentTooLargeMessage(file.name, file.size, attachmentLimit))
            .join(' ')
        );
      },
      [attachmentLimit]
    );
    // The thread pane's composer takes drops on the pane; the room composer
    // takes the rest. Files over the upload limit are never read.
    const dropZoneVisible = useFileDropZone(handleFiles, {
      anchorRef: dropAnchorRef,
      primary: !threadRootOverride,
      maxFileBytes: attachmentLimit,
      onTooLarge: handleDroppedTooLarge,
    });

    const isComposing = useComposingCheck();

    // The draft this composer shows now; undefined once it has closed. A send
    // that fails after its composer closed restores into the stored draft.
    const mountedDraftKey = useRef<string | undefined>(draftKey);
    useEffect(() => {
      mountedDraftKey.current = draftKey;
      clearCommandNotice();
      const stashedError = takeComposerSendError(draftKey);
      if (stashedError) setSendError(stashedError);
      return () => {
        mountedDraftKey.current = undefined;
      };
    }, [clearCommandNotice, draftKey]);

    // A safety-net remount brings the draft it held, for this draft only.
    const restoreRef = useRef(restore ? { draftKey, restore } : undefined);
    const restoredKeyRef = useRef<string | undefined>(undefined);
    useEffect(() => {
      const override = restoreRef.current;
      if (override) {
        restoreRef.current = undefined;
        if (override.draftKey === draftKey) {
          restoredKeyRef.current = draftKey;
          if (override.restore.nodes.length > 0) {
            Transforms.insertFragment(editor, override.restore.nodes);
          }
          setDraftHasText(!isEmptyEditor(editor));
          return;
        }
      }
      // The failed composer's cleanup stores the same draft as it closes;
      // it is already in the editor.
      if (restoredKeyRef.current === draftKey) {
        setDraftHasText(!isEmptyEditor(editor));
        return;
      }
      restoredKeyRef.current = undefined;
      const storedDraft = loadRoomDraft(window.localStorage, getSafeMyUserId(), draftKey);
      const draft = msgDraft.length > 0 ? msgDraft : storedDraft;
      // A blank draft (an empty list older builds kept) is dropped rather than
      // shown as a stray bullet beside the placeholder.
      if (draft && !composerContentIsEmpty(draft)) {
        Transforms.insertFragment(editor, draft);
      }
      setDraftHasText(!isEmptyEditor(editor));
    }, [roomId, draftKey, editor, msgDraft]);

    // Draft writes (localStorage and the synced mirror) are coalesced while
    // typing and made at once when the draft is emptied or left: never one
    // serialization, storage write or IPC per keystroke.
    const draftSlot = draftSlotFor(threadRootOverride);
    const syncedDraftRef = useRef(syncedDraft);
    syncedDraftRef.current = syncedDraft;
    const draftPersistence = useMemo(
      () =>
        createComposerDraftPersistence<Descendant[]>({
          writer: {
            save: (target, value, urgent) => {
              saveRoomDraft(window.localStorage, getSafeMyUserId(), target.draftKey, value);
              syncedDraftRef.current.persist(target, value, urgent);
            },
            clear: (target) => {
              clearRoomDraft(window.localStorage, getSafeMyUserId(), target.draftKey);
              syncedDraftRef.current.persist(target, undefined, true);
            },
          },
        }),
      []
    );
    // Start fresh after a composer failure: the stored and synced draft are
    // cleared the way erasing the text clears them.
    const startFreshRef = useRef(restore?.mode === 'empty');
    useEffect(() => {
      if (!startFreshRef.current) return;
      startFreshRef.current = false;
      syncedDraft.noteChange();
      draftPersistence.change({ draftKey, roomId, slot: draftSlot }, undefined);
      setMsgDraft([]);
      // Once, for the draft this composer opened with.
      // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);

    useEffect(() => {
      const flush = () => draftPersistence.flush();
      const onVisibility = () => {
        if (document.visibilityState === 'hidden') flush();
      };
      window.addEventListener('blur', flush);
      window.addEventListener('pagehide', flush);
      window.addEventListener('beforeunload', flush);
      window.addEventListener(BEFORE_QUIT_EVENT, flush);
      document.addEventListener('visibilitychange', onVisibility);
      return () => {
        window.removeEventListener('blur', flush);
        window.removeEventListener('pagehide', flush);
        window.removeEventListener('beforeunload', flush);
        window.removeEventListener(BEFORE_QUIT_EVENT, flush);
        document.removeEventListener('visibilitychange', onVisibility);
      };
    }, [draftPersistence]);

    // The link preview needs the whole text: look for its URL once typing pauses.
    const isMarkdownRef = useRef(isMarkdown);
    isMarkdownRef.current = isMarkdown;
    const previewUrlScheduler = useMemo(
      () =>
        createCoalescingScheduler<Descendant[]>({
          delayMs: COMPOSER_UNFURL_DEBOUNCE_MS,
          write: (_key, value) => {
            const nextUrl = trailingComposerPreviewUrl(toPlainText(value, isMarkdownRef.current));
            setComposerPreviewUrl(nextUrl);
            if (!nextUrl) setComposerPreview(null);
          },
        }),
      []
    );

    useEffect(
      () => () => {
        // Leaving this draft (room or thread switch, unmount): write it now,
        // to its own key, before the editor is emptied for the next one.
        const empty = isEmptyEditor(editor);
        const target: DraftTarget = { draftKey, roomId, slot: draftSlot };
        draftPersistence.leave(target, empty ? undefined : editor.children);
        previewUrlScheduler.cancel(draftKey);
        setMsgDraft(empty ? [] : JSON.parse(JSON.stringify(editor.children)));
        resetEditor(editor);
        resetEditorHistory(editor);
      },
      [roomId, draftKey, draftSlot, draftPersistence, previewUrlScheduler, editor, setMsgDraft]
    );

    const handleEditorChange = useCallback(
      (value: Parameters<EditorChangeHandler>[0]) => {
        // A cursor move or selection is not an edit.
        if (editor.operations.every((op) => op.type === 'set_selection')) return;
        const empty = isEmptyEditor(editor);
        setDraftHasText(!empty);
        syncedDraft.noteChange();
        const target: DraftTarget = { draftKey, roomId, slot: draftSlot };
        if (empty) {
          // Sent or erased: cleared at once, and a pending save is dropped.
          draftPersistence.change(target, undefined);
          previewUrlScheduler.cancel(draftKey);
          setComposerPreviewUrl(undefined);
          setComposerPreview(null);
          return;
        }
        // Held by reference: Slate replaces the tree on every edit.
        draftPersistence.change(target, value);
        previewUrlScheduler.schedule(draftKey, value);
      },
      [draftKey, draftPersistence, draftSlot, editor, previewUrlScheduler, roomId, syncedDraft]
    );

    useEffect(() => {
      if (!composerPreviewUrl) {
        setComposerPreviewDismissed(undefined);
        setComposerPreview(null);
        return undefined;
      }
      const previewsAllowed = linkPreviewsEnabled(linkPreviews);
      if (composerPreviewUrl === composerPreviewDismissed || !previewsAllowed) {
        if (composerPreviewUrl !== composerPreviewDismissed) {
          setComposerPreview(null);
        }
        return undefined;
      }
      // The URL is found only once typing pauses, so it is fetched at once.
      let cancelled = false;
      void fetchDeviceLinkPreview({
        url: composerPreviewUrl,
        enabled: previewsAllowed,
        desktopAvailable: isSynaraDesktop(),
        invoke: invokeDesktopWithAvailability,
      }).then((preview) => {
        if (!cancelled) setComposerPreview(preview);
      });
      return () => {
        cancelled = true;
      };
    }, [composerPreviewDismissed, composerPreviewUrl, linkPreviews]);

    const handleFileMetadata = useCallback(
      (fileItem: TUploadItem, metadata: TUploadMetadata) => {
        setSelectedFiles({
          type: 'REPLACE',
          item: fileItem,
          replacement: { ...fileItem, metadata },
        });
      },
      [setSelectedFiles]
    );

    const handleRemoveUpload = useCallback(
      (upload: TUploadContent | TUploadContent[]) => {
        const uploads = Array.isArray(upload) ? upload : [upload];
        setSelectedFiles({
          type: 'DELETE',
          item: selectedFiles.filter((f) => uploads.find((u) => u === f.file)),
        });
        uploads.forEach((u) => roomUploadAtomFamily.remove(u));
      },
      [setSelectedFiles, selectedFiles]
    );

    // Removing a file a queued send owns, before Core starts on it, keeps it
    // from being sent. The file Core is uploading has no remove control.
    const handleCancelUpload = (uploads: Upload[]) => {
      handleRemoveUpload(uploads.map((upload) => upload.file));
    };

    const claimTransactionIds = useCallback((ids: string[], claimed: boolean) => {
      if (ids.length === 0) return;
      const next = new Set(claimedTransactionIdsRef.current);
      ids.forEach((id) => (claimed ? next.add(id) : next.delete(id)));
      claimedTransactionIdsRef.current = next;
      setClaimedTransactionIds(next);
    }, []);

    const claimReplyRevision = useCallback((revision: number | undefined, claimed: boolean) => {
      if (revision === undefined) return;
      const next = new Set(claimedReplyRevisionsRef.current);
      if (claimed) next.add(revision);
      else next.delete(revision);
      claimedReplyRevisionsRef.current = next;
      setClaimedReplyRevisions(next);
    }, []);

    /** Drop one composer file by transaction id, reading the current list. */
    const removeUploadItem = useCallback(
      (key: string, transactionId: string) => {
        const listAtom = roomIdToUploadItemsAtomFamily(key);
        const item = store.get(listAtom).find((f) => f.transactionId === transactionId);
        if (!item) return;
        store.set(listAtom, { type: 'DELETE', item });
        roomUploadAtomFamily.remove(item.file);
      },
      [store]
    );

    /**
     * Send composer files one by one. A file removed from the board before
     * its turn is skipped; each sent file leaves the board as it is sent, so
     * a failure keeps exactly the unsent ones.
     */
    const sendAttachments = useCallback(
      async (
        key: string,
        files: TUploadItem[],
        options: UploadSendOptions,
        relation: { replyTo?: string; threadRoot?: string }
      ) => {
        for (const fileItem of files) {
          const { transactionId } = fileItem;
          const stillListed = store
            .get(roomIdToUploadItemsAtomFamily(key))
            .some((f) => f.transactionId === transactionId);
          if (!stillListed) {
            claimTransactionIds([transactionId], false);
            // eslint-disable-next-line no-continue
            continue;
          }
          const source = fileItem.originalFile;
          setUploadingTransactionId(transactionId);
          try {
            // One file at a time: only the file being sent is held as bytes.
            // eslint-disable-next-line no-await-in-loop
            const bytes = await fileToNativeAttachmentBytes(source);
            // eslint-disable-next-line no-await-in-loop
            const owner = await sendComposerAttachmentWithNativeOwner({
              roomId,
              transactionId,
              file: {
                filename: source.name || 'attachment',
                mimeType: source.type || 'application/octet-stream',
                bytes,
              },
              caption: files.length === 1 ? options.caption : undefined,
              formattedCaption: files.length === 1 ? options.formattedCaption : undefined,
              mentionUserIds: files.length === 1 ? options.mentionUserIds : undefined,
              mentionRoom: files.length === 1 ? options.mentionRoom : undefined,
              replyTo: relation.replyTo,
              threadRoot: relation.threadRoot,
            });
            if (owner !== 'native') throw new ComposerUserError(COMPOSER_NOT_SIGNED_IN);
          } finally {
            setUploadingTransactionId(undefined);
          }
          if (attachmentSendPlan.current) {
            attachmentSendPlan.current = completeAttachmentSendStep(
              attachmentSendPlan.current,
              transactionId
            );
          }
          removeUploadItem(key, transactionId);
          claimTransactionIds([transactionId], false);
        }
      },
      [claimTransactionIds, removeUploadItem, roomId, store]
    );

    /**
     * A queued send failed: it and every send queued behind it go back into
     * the composer they came from, oldest first, above anything typed since.
     */
    const handleSendFailure = (
      error: unknown,
      failed: ComposerSendItem,
      skipped: ComposerSendItem[]
    ) => {
      const items = [failed, ...skipped];
      items.forEach((item) => {
        claimTransactionIds(item.transactionIds, false);
        claimReplyRevision(item.replyRevision, false);
      });
      const restored = items.flatMap((item) => item.content);
      const message = failed.commandName
        ? composerCommandErrorMessage(failed.commandName, error)
        : composerSendErrorMessage(error);
      if (mountedDraftKey.current === failed.draftKey) {
        restoreComposerContent(editor, restored);
        setSendError(message);
        return;
      }
      // The composer closed (room or thread pane left): keep the text as its
      // draft and show the error when it opens again.
      const draftAtom = roomIdToMsgDraftAtomFamily(failed.draftKey);
      const inMemory = store.get(draftAtom);
      const existing =
        inMemory.length > 0
          ? inMemory
          : loadRoomDraft(window.localStorage, getSafeMyUserId(), failed.draftKey);
      const merged = mergeRestoredComposerContent(restored, existing);
      store.set(draftAtom, merged);
      saveRoomDraft(window.localStorage, getSafeMyUserId(), failed.draftKey, merged);
      stashComposerSendError(failed.draftKey, message);
    };
    const sendFailureHandler = useRef(handleSendFailure);
    sendFailureHandler.current = handleSendFailure;
    const [waitingSends, setWaitingSends] = useState(0);
    const [sendQueue] = useState(
      () =>
        new ComposerSendQueue<ComposerSendItem>(
          (error, failed, skipped) => sendFailureHandler.current(error, failed, skipped),
          setWaitingSends
        )
    );

    /**
     * Files ready to go with the next send, or user copy for why they are
     * not. Files a queued send already owns are left to that send.
     */
    const takeSendableFiles = useCallback((): TUploadItem[] | string => {
      const files = store
        .get(roomIdToUploadItemsAtomFamily(draftKey))
        .filter((f) => !claimedTransactionIdsRef.current.has(f.transactionId));
      for (const fileItem of files) {
        const upload = store.get(roomUploadAtomFamily(fileItem.file));
        if (upload.status === UploadStatus.Error) {
          return composerErrorMessage(
            upload.error,
            'An attachment could not be uploaded. Remove it or try again.'
          );
        }
        if (fileItem.originalFile.size > attachmentLimit) {
          return attachmentTooLargeMessage(
            fileItem.originalFile.name,
            fileItem.originalFile.size,
            attachmentLimit
          );
        }
        if (upload.status !== UploadStatus.Success) {
          return 'Attachments are still being prepared. Try again in a moment.';
        }
      }
      return files;
    }, [attachmentLimit, draftKey, store]);

    /**
     * Queue what the composer holds and clear it at once, so the user can
     * write the next message while Core waits for the server. A failed send
     * puts its text back (see `handleSendFailure`); nothing typed is lost,
     * and a second press can never send the same content twice.
     */
    /**
     * Send a message a command produced (/me, /shrug, /spoiler, …) with the
     * reply and thread it was written in. Core gives the body and msgtype;
     * the HTML comes from the composer content unless Core built it.
     */
    const sendCommandMessage = useCallback(
      async (run: ComposerCommandRun, message: ComposerMessage) => {
        const sendRelation = nativeComposerSendRelation(run.reply, threadRootEventId);
        let formattedBody = message.formattedBody ?? undefined;
        let mentionData = { room: false, users: new Set<string>() };
        if (!formattedBody && message.allowFormatting) {
          const content = await withTypedMentions(run.content);
          mentionData = getContentMentions(content);
          const html = trimCommand(
            run.commandName,
            trimCustomHtml(
              isMarkdown
                ? await renderComposerHtml(content)
                : toMatrixCustomHTML(content, { allowTextFormatting: true })
            )
          );
          const withPrefix = message.prefix ? `${message.prefix} ${html}`.trim() : html;
          if (!customHtmlEqualsPlainText(withPrefix, message.body)) formattedBody = withPrefix;
        }
        if (run.reply && run.reply.senderId !== getMyUserId()) {
          mentionData.users.add(run.reply.senderId);
        }
        const nativeOwner = await sendPlainTextWithNativeOwner({
          roomId,
          body: message.body,
          msgType: WIRE_MSGTYPE[message.msgtype],
          formattedBody,
          mentionUserIds: Array.from(mentionData.users),
          mentionRoom: mentionData.room,
          replyTo: sendRelation.replyTo,
          threadRoot: sendRelation.threadRoot,
        });
        if (nativeOwner === 'legacy') throw new ComposerUserError(COMPOSER_NOT_SIGNED_IN);
        requestRoomLatestAfterSend(roomId, sendRelation.threadRoot);
        await clearReplyDraftAfterSend(sendRelation.draftRevision, () => {
          setSendError(
            t(
              'composer.reply_clear_after_send_failed',
              'Message sent, but the reply state could not be cleared.'
            )
          );
        });
      },
      [clearReplyDraftAfterSend, isMarkdown, roomId, t, threadRootEventId, withTypedMentions]
    );

    /**
     * Ask Core to run a command and do what it says. A refusal throws with
     * user copy, so the queue puts the text back and shows it.
     */
    const runCommand = useCallback(
      async (run: ComposerCommandRun, confirmed: boolean) => {
        const outcome = await runComposerCommand(roomId, run.text, confirmed);
        switch (outcome.kind) {
          case 'done':
            showCommandNotice(outcome.message);
            return;
          case 'needs_confirmation':
            setCommandConfirmation({
              ...run,
              title: outcome.title,
              message: outcome.message,
              confirmLabel: outcome.confirm_label,
            });
            return;
          case 'send_message':
            await sendCommandMessage(run, outcome.message);
            return;
          case 'send_poll':
            await sendSlashPoll({
              question: outcome.poll.question,
              answers: outcome.poll.answers.map((text, index) => ({ id: `a${index + 1}`, text })),
              maxSelections: outcome.poll.maxSelections,
            });
            return;
          case 'open_gif_picker':
            Transforms.deselect(editor);
            if (ReactEditor.isFocused(editor)) ReactEditor.blur(editor);
            setGifPickerQuery((current) => ({ query: outcome.query, key: current.key + 1 }));
            setGifPickerAnchor(
              (composerToolsBtnRef.current ?? dropAnchorRef.current)?.getBoundingClientRect()
            );
            return;
          case 'navigate':
            navigateRoom(outcome.room_id, outcome.event_id ?? undefined);
            return;
          case 'open_profile': {
            const anchor = dropAnchorRef.current?.getBoundingClientRect();
            if (anchor) openUserProfile(roomId, space?.roomId, outcome.user_id, anchor);
            return;
          }
          case 'help':
            setCommandHelp(outcome.commands);
            break;
          default:
        }
      },
      [
        editor,
        navigateRoom,
        openUserProfile,
        roomId,
        sendCommandMessage,
        sendSlashPoll,
        showCommandNotice,
        space,
      ]
    );

    /** Queue `run`; a failure puts its text back in the composer with Core's copy. */
    const enqueueCommand = useCallback(
      (run: ComposerCommandRun, confirmed: boolean) => {
        sendQueue.enqueue(
          {
            draftKey: run.draftKey,
            content: run.content,
            commandName: run.commandName,
            transactionIds: [],
          },
          () => runCommand(run, confirmed)
        );
      },
      [runCommand, sendQueue]
    );

    /**
     * Queue what the composer holds and clear it at once, so the user can
     * write the next message while Core waits for the server. A failed send
     * puts its text back (see `handleSendFailure`); nothing typed is lost,
     * and a second press can never send the same content twice.
     */
    const submit = useCallback(
      (options: { filesOnly?: boolean } = {}) => {
        const { filesOnly = false } = options;
        const content = filesOnly ? [] : cloneComposerContent(editor.children);
        const fullText = filesOnly ? '' : toPlainText(content, isMarkdown).trim();
        // A command typed out (`/kick @a:b`), not picked from the command list,
        // runs too; Core refuses an unknown one instead of sending it as text.
        const commandName = filesOnly
          ? undefined
          : (getBeginCommand(editor) ?? typedCommandName(fullText));
        clearCommandNotice();

        if (commandName === GIF_COMMAND) {
          if (!gifPickerAvailable && !gifOnboardingVisible) {
            setSendError(
              gifProviderAvailable
                ? gifCommandDisabledMessage
                : t(
                    'modernization.gif.command_unconfigured',
                    'GIF search is not set up for this app.'
                  )
            );
            return;
          }
          resetEditor(editor);
          resetEditorHistory(editor);
          Transforms.deselect(editor);
          if (ReactEditor.isFocused(editor)) ReactEditor.blur(editor);
          sendTypingStatus(false);
          setSendError(undefined);
          setGifSendError(undefined);
          setGifPickerQuery((current) => ({
            query: trimCommand(commandName, fullText),
            key: current.key + 1,
          }));
          setGifPickerAnchor(
            (composerToolsBtnRef.current ?? dropAnchorRef.current)?.getBoundingClientRect()
          );
          return;
        }

        if (commandName) {
          resetEditor(editor);
          resetEditorHistory(editor);
          sendTypingStatus(false);
          setSendError(undefined);
          const reply =
            coreReplyDraft && !claimedReplyRevisionsRef.current.has(coreReplyDraft.draftRevision)
              ? coreReplyDraft
              : undefined;
          enqueueCommand({ draftKey, content, commandName, text: fullText, reply }, false);
          return;
        }

        const files = takeSendableFiles();
        if (typeof files === 'string') {
          setSendError(files);
          return;
        }

        if (fullText === '' && files.length === 0) return;

        // A reply already claimed by a queued send is not reused.
        const sendReply =
          coreReplyDraft && !claimedReplyRevisionsRef.current.has(coreReplyDraft.draftRevision)
            ? coreReplyDraft
            : undefined;
        const sendRelation = nativeComposerSendRelation(sendReply, threadRootEventId);
        const transactionIds = files.map((file) => file.transactionId);
        const sendDraftKey = draftKey;

        claimTransactionIds(transactionIds, true);
        claimReplyRevision(sendRelation.draftRevision, true);
        if (!filesOnly) {
          resetEditor(editor);
          resetEditorHistory(editor);
          sendTypingStatus(false);
        }
        setSendError(undefined);

        const afterSent = async () => {
          requestRoomLatestAfterSend(roomId, sendRelation.threadRoot);
          await clearReplyDraftAfterSend(sendRelation.draftRevision, () => {
            setSendError(
              t(
                'composer.reply_clear_after_send_failed',
                'Message sent, but the reply state could not be cleared.'
              )
            );
          });
          claimReplyRevision(sendRelation.draftRevision, false);
        };

        sendQueue.enqueue(
          {
            draftKey: sendDraftKey,
            content,
            transactionIds,
            replyRevision: sendReply?.draftRevision,
          },
          async () => {
            // "@Name" typed out becomes a pill before the HTML and m.mentions
            // are built, as if it had been picked from the list.
            const sendContent = await withTypedMentions(content);
            const body =
              sendContent === content ? fullText : toPlainText(sendContent, isMarkdown).trim();
            const mentionData = getContentMentions(sendContent);
            if (sendReply && sendReply.senderId !== getMyUserId()) {
              mentionData.users.add(sendReply.senderId);
            }
            const mentionUserIds = Array.from(mentionData.users);
            const formattedBody = trimCustomHtml(
              isMarkdown
                ? await renderComposerHtml(sendContent)
                : toMatrixCustomHTML(sendContent, { allowTextFormatting: true })
            );
            const htmlDiffers = !customHtmlEqualsPlainText(formattedBody, body);

            if (files.length > 0) {
              const plan = makeOrReuseAttachmentSendPlan(
                attachmentSendPlan.current,
                transactionIds,
                body
              );
              attachmentSendPlan.current = plan;
              const caption = plan.textRole === 'caption' ? body : undefined;
              await sendAttachments(
                sendDraftKey,
                files,
                {
                  caption,
                  formattedCaption: caption && htmlDiffers ? formattedBody : undefined,
                  mentionUserIds: caption ? mentionUserIds : undefined,
                  mentionRoom: caption ? mentionData.room : undefined,
                },
                sendRelation
              );
              if (!hasTrailingAttachmentText(plan)) {
                attachmentSendPlan.current = undefined;
                await afterSent();
                return;
              }
              attachmentSendPlan.current = undefined;
            }

            const nativeOwner = await sendPlainTextWithNativeOwner({
              roomId,
              body,
              msgType: MsgType.Text,
              formattedBody: sendReply || htmlDiffers ? formattedBody : undefined,
              mentionUserIds,
              mentionRoom: mentionData.room,
              replyTo: sendRelation.replyTo,
              threadRoot: sendRelation.threadRoot,
            });
            // Without a native session there is nothing that can send this; the
            // retired web fallback dropped reply and thread relations.
            if (nativeOwner === 'legacy') throw new ComposerUserError(COMPOSER_NOT_SIGNED_IN);
            await afterSent();
          }
        );
      },
      [
        roomId,
        draftKey,
        editor,
        coreReplyDraft,
        sendTypingStatus,
        clearReplyDraftAfterSend,
        clearCommandNotice,
        isMarkdown,
        enqueueCommand,
        sendQueue,
        takeSendableFiles,
        claimTransactionIds,
        claimReplyRevision,
        sendAttachments,
        t,
        threadRootEventId,
        gifPickerAvailable,
        gifOnboardingVisible,
        gifProviderAvailable,
        gifCommandDisabledMessage,
        withTypedMentions,
      ]
    );

    const handleSendUpload = () => submit({ filesOnly: true });
    const uploadSendState = (transactionId: string): NativeUploadSendState | undefined => {
      if (uploadingTransactionId === transactionId) return 'uploading';
      return claimedTransactionIds.has(transactionId) ? 'waiting' : undefined;
    };

    const handlePollAnswerChange: ChangeEventHandler<HTMLInputElement> = (evt) => {
      const index = Number(evt.currentTarget.getAttribute('data-answer-index'));
      const { value } = evt.currentTarget;
      setPollAnswers((current) =>
        current.map((answer, answerIndex) => (answerIndex === index ? value : answer))
      );
    };

    const handlePollMaxSelectionsChange: ChangeEventHandler<HTMLInputElement> = (evt) => {
      const parsed = Number.parseInt(evt.currentTarget.value, 10);
      const safeValue = Number.isFinite(parsed) ? parsed : DEFAULT_POLL_SELECTIONS;
      const maxSelectable = Math.max(
        1,
        Math.min(MAX_POLL_SELECTIONS, pollAnswers.length, safeValue)
      );
      setPollMaxSelections(maxSelectable);
    };

    useEffect(() => {
      setPollMaxSelections((current) =>
        Math.max(1, Math.min(current, pollAnswers.length, MAX_POLL_SELECTIONS))
      );
    }, [pollAnswers]);

    const handleSendPoll = async () => {
      if (pollSending) return;
      setPollError(undefined);
      const poll = normalizePollParts(pollQuestion, pollAnswers, pollMaxSelections);
      if (!poll) {
        setPollError(
          t('modernization.poll.invalid', 'Add a question and at least two answer options.')
        );
        return;
      }
      setPollSending(true);
      try {
        const sendRelation = nativeComposerSendRelation(replyDraft, threadRootEventId);
        const owner = await sendPollWithNativeDesktopOwner({
          roomId,
          question: poll.question,
          answers: poll.answers.map((answer) => answer.text),
          maxSelections: poll.maxSelections,
          threadRoot: sendRelation.threadRoot,
          replyTo: sendRelation.replyTo,
        });
        if (owner === 'legacy') {
          setPollError(
            t(
              'modernization.poll.native_required',
              'Sign in to your Matrix account in Synara to send polls.'
            )
          );
          return;
        }
        setPollQuestion('');
        setPollAnswers(['', '']);
        setPollMaxSelections(DEFAULT_POLL_SELECTIONS);
        setPollAnchor(undefined);
        await clearReplyDraftAfterSend(sendRelation.draftRevision, () => {
          showToast(
            t(
              'composer.reply_clear_after_send_failed',
              'Poll sent, but the reply state could not be cleared.'
            ),
            { tone: 'warning' }
          );
        });
      } catch (error) {
        setPollError(
          composerErrorMessage(
            error,
            t('modernization.poll.send_failed', 'Could not send poll. Try again.')
          )
        );
      } finally {
        setPollSending(false);
      }
    };

    // Up in an empty box selects my last message in this room or thread.
    const arrowUpToTimeline = useComposerTimelineSelection(editor, roomId, threadRootEventId);

    const handleKeyDown: KeyboardEventHandler = useCallback(
      (evt) => {
        if (arrowUpToTimeline(evt, Boolean(autocompleteQuery))) return;
        if (
          (isKeyHotkey('mod+enter', evt) || (!enterForNewline && isKeyHotkey('enter', evt))) &&
          !isComposing(evt)
        ) {
          evt.preventDefault();
          // Enter picks the open suggestion, as Tab does; Mod+Enter always
          // sends. Short emoticon queries (":D", ":P") stay plain text.
          // A fully typed `/gif` opens the picker rather than becoming a chip.
          const pickSuggestion =
            autocompleteQuery &&
            !isKeyHotkey('mod+enter', evt) &&
            !(
              autocompleteQuery.prefix === AutocompletePrefix.Emoticon &&
              autocompleteQuery.text.length < 2
            ) &&
            !(
              autocompleteQuery.prefix === AutocompletePrefix.Command &&
              autocompleteQuery.text === GIF_COMMAND
            );
          if (pickSuggestion && autocompleteSelectFirst.current?.()) return;
          submit();
          return;
        }
        // Escape stays in the composer (an open thread pane must not close)
        // and does one thing per press: close suggestions, cancel the reply,
        // then leave formatting.
        if (isKeyHotkey('escape', evt)) {
          evt.preventDefault();
          if (autocompleteQuery) {
            setAutocompleteQuery(undefined);
            return;
          }
          if (replyDraft) {
            void clearReplyDraft(replyDraft.draftRevision).catch(() => {
              setSendError(t('composer.reply_clear_failed', 'Could not cancel reply.'));
            });
            return;
          }
          exitFormatting(editor);
        }
      },
      [
        arrowUpToTimeline,
        submit,
        clearReplyDraft,
        enterForNewline,
        autocompleteQuery,
        isComposing,
        replyDraft,
        t,
        editor,
      ]
    );

    const handleKeyUp: KeyboardEventHandler = useCallback(
      (evt) => {
        if (isKeyHotkey('escape', evt)) {
          evt.preventDefault();
          return;
        }

        if (!hideActivity) {
          sendTypingStatus(!isEmptyEditor(editor));
        }

        const prevWordRange = getPrevWorldRange(editor);
        const query = prevWordRange
          ? getAutocompleteQuery<AutocompletePrefix>(editor, prevWordRange, AUTOCOMPLETE_PREFIXES)
          : undefined;
        setAutocompleteQuery(query);
      },
      [editor, sendTypingStatus, hideActivity]
    );

    // Leaving the composer (or the window) ends the typing notice now, not
    // after the idle stop.
    const handleEditorBlur = useCallback(() => sendTypingStatus(false), [sendTypingStatus]);

    const handleCloseAutocomplete = useCallback(() => {
      setAutocompleteQuery(undefined);
      focusEditorAfterRender(editor);
    }, [editor]);

    const handleEmoticonSelect = (key: string, shortcode: string) => {
      editor.insertNode(createEmoticonElement(key, shortcode));
      moveCursor(editor);
    };

    const handleGifSelect = async (gif: GifResult) => {
      setGifSending(true);
      setGifSendError(undefined);
      const { draftRevision, replyTo, threadRoot } = nativeComposerSendRelation(
        replyDraft,
        threadRootEventId
      );
      try {
        if (gifSendsAsLink(gif.provider)) {
          const owner = await sendPlainTextWithNativeOwner({
            roomId,
            body: gif.url,
            msgType: MsgType.Text,
            replyTo,
            threadRoot,
          });
          if (owner === 'legacy') throw new ComposerUserError(COMPOSER_NOT_SIGNED_IN);
          requestRoomLatestAfterSend(roomId, threadRoot);
        } else {
          await sendComposerGifWithNativeOwner(roomId, gif, replyTo, threadRoot);
        }
        await clearReplyDraftAfterSend(draftRevision, () => {
          setGifSendError(
            t(
              'composer.reply_clear_after_send_failed',
              'GIF sent, but the reply state could not be cleared.'
            )
          );
        });
        setGifPickerAnchor(undefined);
      } catch (err) {
        setGifSendError(composerErrorMessage(err, 'Synara could not send the GIF. Try again.'));
      } finally {
        setGifSending(false);
      }
    };

    return (
      <div ref={setRootRef}>
        {selectedFiles.length > 0 && (
          <UploadBoard
            header={
              <UploadBoardHeader
                open={uploadBoard}
                onToggle={() => setUploadBoard(!uploadBoard)}
                uploadFamilyObserverAtom={uploadFamilyObserverAtom}
                onSend={handleSendUpload}
                sending={selectedFiles.some((f) => claimedTransactionIds.has(f.transactionId))}
                onCancel={handleCancelUpload}
              />
            }
          >
            {uploadBoard && (
              <Scroll size="300" hideTrack visibility="Hover">
                <UploadBoardContent>
                  {Array.from(selectedFiles)
                    .reverse()
                    .map((fileItem) => (
                      <UploadCardRenderer
                        key={fileItem.transactionId}
                        isEncrypted={!!fileItem.encInfo}
                        nativeComposerSend={nativeComposerSend}
                        sendState={uploadSendState(fileItem.transactionId)}
                        fileItem={fileItem}
                        setMetadata={handleFileMetadata}
                        onRemove={handleRemoveUpload}
                      />
                    ))}
                </UploadBoardContent>
              </Scroll>
            )}
          </UploadBoard>
        )}
        <Overlay
          open={dropZoneVisible}
          backdrop={<OverlayBackdrop />}
          style={{ pointerEvents: 'none' }}
        >
          <OverlayCenter>
            <Dialog variant="Primary">
              <Box
                direction="Column"
                justifyContent="Center"
                alignItems="Center"
                gap="500"
                style={{ padding: toRem(60) }}
              >
                <Icon size="600" src={Icons.File} />
                <Text size="H4" align="Center">
                  {`Drop Files in "${room?.name || 'Room'}"`}
                </Text>
                <Text align="Center">Drag and drop files here or click for selection dialog</Text>
              </Box>
            </Dialog>
          </OverlayCenter>
        </Overlay>
        {sendError && (
          <Box className={css.ComposerError} gap="200" alignItems="Center" role="alert">
            <Icon src={Icons.Warning} size="100" />
            <Box grow="Yes">
              <Text size="T200">{sendError}</Text>
            </Box>
            {sendError === gifCommandDisabledMessage && (
              <Button
                size="300"
                variant="Secondary"
                fill="Soft"
                radii="300"
                onClick={() => {
                  setSendError(undefined);
                  openAppSettings(GIF_SEARCH_SETTING);
                }}
              >
                <Text size="B300">{t('modernization.gif.open_settings', 'Open settings')}</Text>
              </Button>
            )}
            <IconButton
              onClick={() => setSendError(undefined)}
              variant="Critical"
              fill="Soft"
              size="300"
              radii="300"
              aria-label="Dismiss send error"
            >
              <Icon src={Icons.Cross} size="50" />
            </IconButton>
          </Box>
        )}
        {commandNotice && (
          <Box
            className={css.ComposerNotice}
            gap="200"
            alignItems="Center"
            role="status"
            aria-live="polite"
            data-testid="composer-command-notice"
            onMouseEnter={() => setCommandNoticePaused(true)}
            onMouseLeave={() => setCommandNoticePaused(false)}
            onFocus={() => setCommandNoticePaused(true)}
            onBlur={(evt: React.FocusEvent<Element>) => {
              if (!evt.currentTarget.contains(evt.relatedTarget as Node | null)) {
                setCommandNoticePaused(false);
              }
            }}
          >
            <span className={css.ComposerNoticeIcon} aria-hidden="true">
              <Icon src={Icons.Check} size="50" />
            </span>
            <Box grow="Yes" className={css.ComposerNoticeText}>
              <Text size="T200">{commandNotice.message}</Text>
            </Box>
            <IconButton
              className={css.ComposerAction}
              onClick={clearCommandNotice}
              variant="Surface"
              fill="None"
              size="300"
              radii="300"
              aria-label="Dismiss"
            >
              <Icon src={Icons.Cross} size="50" />
            </IconButton>
          </Box>
        )}
        {commandConfirmation && (
          <CommandConfirmDialog
            title={commandConfirmation.title}
            message={commandConfirmation.message}
            confirmLabel={commandConfirmation.confirmLabel}
            onConfirm={() => {
              const {
                draftKey: runDraftKey,
                content,
                commandName,
                text,
                reply,
              } = commandConfirmation;
              setCommandConfirmation(undefined);
              enqueueCommand({ draftKey: runDraftKey, content, commandName, text, reply }, true);
            }}
            onCancel={() => {
              // Not run: the command goes back into the composer it came from.
              if (mountedDraftKey.current === commandConfirmation.draftKey) {
                restoreComposerContent(editor, commandConfirmation.content);
              }
              setCommandConfirmation(undefined);
            }}
          />
        )}
        {commandHelp && (
          <CommandHelpDialog commands={commandHelp} onClose={() => setCommandHelp(undefined)} />
        )}
        {syncedDraft.prompt && (
          <Box
            direction="Column"
            gap="100"
            role="status"
            style={{ padding: `0 ${config.space.S300} ${config.space.S200}` }}
          >
            <Box gap="200" alignItems="Center" wrap="Wrap">
              <Box grow="Yes" direction="Column" gap="100">
                <Text size="T200" priority="300">
                  {syncedDraft.prompt.truncated
                    ? t(
                        'composer.synced_draft.prompt_truncated',
                        'Draft updated on another device (too long to sync in full).'
                      )
                    : t('composer.synced_draft.prompt', 'Draft updated on another device.')}
                </Text>
                {syncedDraft.prompt.markdown && syncedDraft.prompt.markdown.trim().length > 0 && (
                  <Text size="T200" priority="400" truncate>
                    “{syncedDraft.prompt.markdown.trim().slice(0, 140)}”
                  </Text>
                )}
              </Box>
              <Box gap="100" alignItems="Center">
                <Button
                  type="button"
                  size="300"
                  radii="300"
                  variant="Primary"
                  fill="Soft"
                  outlined
                  onClick={syncedDraft.takeRemote}
                >
                  <Text size="B300">{t('composer.synced_draft.use', 'Use it')}</Text>
                </Button>
                <Button
                  type="button"
                  size="300"
                  radii="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  onClick={syncedDraft.keepLocal}
                >
                  <Text size="B300">{t('composer.synced_draft.keep', 'Keep mine')}</Text>
                </Button>
                <Button
                  type="button"
                  size="300"
                  radii="300"
                  variant="Critical"
                  fill="Soft"
                  outlined
                  onClick={syncedDraft.discardLocal}
                >
                  <Text size="B300">{t('composer.synced_draft.discard', 'Discard draft')}</Text>
                </Button>
              </Box>
            </Box>
          </Box>
        )}
        {waitingSends > 0 && (
          // Queued messages reach the timeline only once the one before is
          // accepted, so say where they are meanwhile.
          <Box
            gap="200"
            alignItems="Center"
            role="status"
            style={{ padding: `0 ${config.space.S300} ${config.space.S200}` }}
          >
            <Spinner variant="Secondary" size="100" />
            <Text size="T200" priority="300">
              {waitingSends === 1
                ? '1 more message waiting to send…'
                : `${waitingSends} more messages waiting to send…`}
            </Text>
          </Box>
        )}
        {autocompleteQuery?.prefix === AutocompletePrefix.RoomMention && (
          <RoomMentionAutocomplete
            roomId={roomId}
            editor={editor}
            query={autocompleteQuery}
            requestClose={handleCloseAutocomplete}
            selectFirstRef={autocompleteSelectFirst}
          />
        )}
        {autocompleteQuery?.prefix === AutocompletePrefix.UserMention && (
          <UserMentionAutocomplete
            room={room}
            editor={editor}
            query={autocompleteQuery}
            requestClose={handleCloseAutocomplete}
            selectFirstRef={autocompleteSelectFirst}
          />
        )}
        {autocompleteQuery?.prefix === AutocompletePrefix.Emoticon && (
          <EmoticonAutocomplete
            imagePackRooms={imagePackRooms}
            editor={editor}
            query={autocompleteQuery}
            requestClose={handleCloseAutocomplete}
            selectFirstRef={autocompleteSelectFirst}
          />
        )}
        {autocompleteQuery?.prefix === AutocompletePrefix.Command && (
          <CommandAutocomplete
            room={room}
            editor={editor}
            query={autocompleteQuery}
            requestClose={handleCloseAutocomplete}
            selectFirstRef={autocompleteSelectFirst}
          />
        )}
        {voiceComposer.recording && (
          <VoiceRecorderBar
            elapsedMs={voiceComposer.elapsedMs}
            levels={voiceComposer.levels}
            sending={voiceComposer.sendingVoice}
            mentionTargetLabel={voiceComposer.mentionTargetLabel}
            onCancel={voiceComposer.cancelRecording}
            onSend={() => {
              void voiceComposer.sendRecording();
            }}
          />
        )}
        <RoomComposer
          editableName="RoomInput"
          editor={editor}
          markdown={!!isMarkdown}
          placeholder={composerPlaceholder}
          ariaLabel={
            threadRootEventId
              ? t('composer.thread_aria_label', 'Reply in thread')
              : t('composer.room_aria_label', {
                  room: room?.name || roomId,
                  defaultValue: 'Message {{room}}',
                })
          }
          onKeyDown={handleKeyDown}
          onKeyUp={handleKeyUp}
          onBlur={handleEditorBlur}
          onPaste={handlePaste}
          replyPreview={
            replyDraft && (
              <div>
                <Box
                  alignItems="Center"
                  gap="300"
                  style={{ padding: `${config.space.S200} ${config.space.S300} 0` }}
                >
                  <IconButton
                    onClick={() => {
                      void clearReplyDraft(replyDraft.draftRevision).catch(() => {
                        setSendError(t('composer.reply_clear_failed', 'Could not cancel reply.'));
                      });
                    }}
                    variant="SurfaceVariant"
                    size="300"
                    radii="300"
                    aria-label={t('composer.reply.cancel_aria_label', 'Cancel reply')}
                  >
                    <Icon src={Icons.Cross} size="50" />
                  </IconButton>
                  <Box direction="Row" gap="200" alignItems="Center" style={{ minWidth: 0 }}>
                    {replyDraft.threadRootEventId && <ThreadIndicator />}
                    <ReplyQuote
                      style={
                        replyUsernameColor ? { borderLeftColor: replyUsernameColor } : undefined
                      }
                      senderName={
                        getMemberDisplayName(room, replyDraft.senderId) ??
                        getMxIdLocalPart(replyDraft.senderId) ??
                        replyDraft.senderId
                      }
                      body={trimReplyFromBody(replyDraft.body)}
                    />
                  </Box>
                </Box>
              </div>
            )
          }
          linkPreview={
            composerPreview &&
            composerPreview.url === composerPreviewUrl &&
            composerPreview.url !== composerPreviewDismissed ? (
              <div style={{ padding: `0 ${config.space.S300} ${config.space.S200}` }}>
                <NativeLinkUnfurlCard
                  preview={composerPreview}
                  onDismiss={() => {
                    setComposerPreviewDismissed(composerPreview.url);
                    setComposerPreview(null);
                  }}
                />
              </div>
            ) : undefined
          }
          leadingAction={
            <PopOut
              anchor={composerToolsAnchor}
              position="Top"
              align="Start"
              offset={12}
              content={
                <FocusTrap
                  focusTrapOptions={{
                    initialFocus: false,
                    onDeactivate: () => setComposerToolsAnchor(undefined),
                    clickOutsideDeactivates: true,
                    isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
                    isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
                    escapeDeactivates: stopPropagation,
                    returnFocusOnDeactivate: false,
                  }}
                >
                  <Menu
                    className={depthCss.floatingSurface}
                    style={{ width: toRem(196) }}
                    data-composer-tools-menu="true"
                  >
                    <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
                      <MenuItem
                        className={depthCss.quietInteractiveSurface}
                        size="300"
                        radii="300"
                        after={<Icon src={Icons.File} size="100" />}
                        onClick={() => {
                          setComposerToolsAnchor(undefined);
                          pickFile('*');
                        }}
                      >
                        <Text size="T300">Attach file</Text>
                      </MenuItem>
                      <MenuItem
                        className={depthCss.quietInteractiveSurface}
                        size="300"
                        radii="300"
                        after={<Icon src={Icons.Smile} size="100" />}
                        onClick={() => {
                          setComposerToolsAnchor(undefined);
                          setEmojiBoardOpen(true);
                        }}
                      >
                        <Text size="T300">Emoji</Text>
                      </MenuItem>
                      {(gifPickerAvailable || gifPromptAvailable) && (
                        <MenuItem
                          className={depthCss.quietInteractiveSurface}
                          size="300"
                          radii="300"
                          after={<Icon src={Icons.Photo} size="100" />}
                          onClick={() => {
                            const anchor = composerToolsBtnRef.current?.getBoundingClientRect();
                            setComposerToolsAnchor(undefined);
                            setGifPickerQuery((current) =>
                              current.query ? { query: '', key: current.key + 1 } : current
                            );
                            setGifPickerAnchor(anchor);
                          }}
                        >
                          <Text size="T300">GIF</Text>
                        </MenuItem>
                      )}
                      <MenuItem
                        className={depthCss.quietInteractiveSurface}
                        size="300"
                        radii="300"
                        after={<Icon src={Icons.Message} size="100" />}
                        onClick={() => {
                          const anchor = composerToolsBtnRef.current?.getBoundingClientRect();
                          setComposerToolsAnchor(undefined);
                          setPollAnchor(anchor);
                        }}
                      >
                        <Text size="T300">Poll</Text>
                      </MenuItem>
                    </Box>
                  </Menu>
                </FocusTrap>
              }
            >
              <IconButton
                className={css.ComposerAction}
                fill="None"
                ref={composerToolsBtnRef}
                onClick={(event) =>
                  setComposerToolsAnchor(
                    composerToolsAnchor ? undefined : event.currentTarget.getBoundingClientRect()
                  )
                }
                variant="Surface"
                size="300"
                radii="Pill"
                aria-label="More message actions"
                aria-expanded={!!composerToolsAnchor}
              >
                <Icon src={Icons.Plus} size="100" />
              </IconButton>
            </PopOut>
          }
          floatingActions={
            <>
              <IconButton
                className={css.ComposerAction}
                fill="None"
                variant="Surface"
                size="300"
                radii="300"
                onClick={() => setToolbar(!toolbar)}
                aria-label={
                  toolbar
                    ? t('composer.formatting.hide_aria_label', 'Hide formatting toolbar')
                    : t('composer.formatting.show_aria_label', 'Show formatting toolbar')
                }
                aria-pressed={toolbar}
                aria-expanded={toolbar}
              >
                <Icon src={toolbar ? Icons.AlphabetUnderline : Icons.Alphabet} />
              </IconButton>
              <PopOut
                offset={12}
                position="Top"
                align="Start"
                anchor={
                  !emojiBoardOpen
                    ? undefined
                    : (composerToolsBtnRef.current?.getBoundingClientRect() ?? undefined)
                }
                content={
                  <EmojiBoard
                    imagePackRooms={imagePackRooms}
                    returnFocusOnDeactivate={false}
                    onEmojiSelect={handleEmoticonSelect}
                    onCustomEmojiSelect={handleEmoticonSelect}
                    requestClose={() => {
                      // A pick has just inserted the emoji, and the board's focus
                      // trap also calls this while it unmounts, mid-commit.
                      if (emojiBoardOpen && !mobileOrTablet()) focusEditorAfterRender(editor);
                      setEmojiBoardOpen(false);
                    }}
                  />
                }
              >
                {null}
              </PopOut>
              {(gifPickerAvailable || gifPromptAvailable) && (
                <PopOut
                  offset={16}
                  alignOffset={-44}
                  position="Top"
                  align="End"
                  anchor={gifPickerAnchor}
                  content={
                    <FocusTrap
                      focusTrapOptions={{
                        initialFocus: () =>
                          document.querySelector<HTMLInputElement>(
                            '[data-gif-picker-search="true"]'
                          ) ?? false,
                        onDeactivate: () => {
                          const returnToEditor = gifPickerEscapeCloseRef.current;
                          gifPickerEscapeCloseRef.current = false;
                          setGifPickerAnchor(undefined);
                          if (returnToEditor && !mobileOrTablet()) {
                            focusEditorAfterRender(editor);
                          }
                        },
                        clickOutsideDeactivates: true,
                        // Escape cancels even when the search input is focused.
                        escapeDeactivates: (evt) => {
                          if (isImeKeyEvent(evt)) return false;
                          gifPickerEscapeCloseRef.current = true;
                          evt.stopPropagation();
                          return true;
                        },
                        returnFocusOnDeactivate: false,
                      }}
                    >
                      <div>
                        {gifPickerAvailable ? (
                          <GifPicker
                            key={gifPickerQuery.key}
                            initialQuery={gifPickerQuery.query}
                            config={clientConfig.gifPicker}
                            disabled={gifSending}
                            error={gifSendError}
                            onSelect={handleGifSelect}
                          />
                        ) : (
                          <Box
                            className={depthCss.floatingSurface}
                            direction="Column"
                            gap="300"
                            style={{
                              padding: config.space.S400,
                              width: toRem(320),
                              borderRadius: config.radii.R400,
                            }}
                            data-testid="gif-enable-prompt"
                          >
                            <Text size="H5">
                              {t('modernization.gif.onboarding.title', 'Enable GIFs?')}
                            </Text>
                            <Text size="T300" priority="300">
                              {gifSendsAsLink(clientConfig.gifPicker?.provider)
                                ? t(
                                    'modernization.gif.onboarding.description_link',
                                    'GIF search contacts the GIF provider from this device, so it can see your IP address. GIFs you send are links that Synara plays inline.'
                                  )
                                : t(
                                    'modernization.gif.onboarding.description',
                                    'GIF search downloads your selected GIF privately, uploads it to Matrix media, then sends an mxc:// attachment.'
                                  )}
                            </Text>
                            <Box justifyContent="End" alignItems="Center" gap="200">
                              <Button
                                size="300"
                                variant="Secondary"
                                fill="Soft"
                                outlined
                                radii="300"
                                style={{ marginRight: 'auto' }}
                                onClick={() => {
                                  setGifPickerAnchor(undefined);
                                  openAppSettings(GIF_SEARCH_SETTING);
                                }}
                              >
                                <Text size="B300">
                                  {t('modernization.gif.open_settings', 'Open settings')}
                                </Text>
                              </Button>
                              <Button
                                size="300"
                                variant="Secondary"
                                fill="Soft"
                                outlined
                                radii="300"
                                onClick={() => {
                                  setGifOnboardingDismissed(true);
                                  setGifPickerAnchor(undefined);
                                }}
                              >
                                <Text size="B300">
                                  {t('modernization.gif.onboarding.not_now', 'Not now')}
                                </Text>
                              </Button>
                              <Button
                                size="300"
                                variant="Primary"
                                radii="300"
                                onClick={() => {
                                  setGifSearchEnabled(true);
                                  setGifOnboardingDismissed(true);
                                  setGifPickerAnchor(
                                    composerToolsBtnRef.current?.getBoundingClientRect()
                                  );
                                }}
                              >
                                <Text size="B300">
                                  {t('modernization.gif.onboarding.enable', 'Enable GIFs')}
                                </Text>
                              </Button>
                            </Box>
                          </Box>
                        )}
                      </div>
                    </FocusTrap>
                  }
                >
                  {null}
                </PopOut>
              )}
              <Overlay open={Boolean(pollAnchor)} backdrop={<OverlayBackdrop />}>
                <OverlayCenter>
                  <FocusTrap
                    focusTrapOptions={{
                      initialFocus: false,
                      onDeactivate: () => {
                        if (!pollSending) setPollAnchor(undefined);
                      },
                      clickOutsideDeactivates: !pollSending,
                      escapeDeactivates: (evt) => {
                        if (pollSending) return false;
                        return stopPropagation(evt);
                      },
                    }}
                  >
                    <Dialog
                      variant="Surface"
                      style={{ width: `min(${toRem(420)}, calc(100vw - ${toRem(32)}))` }}
                      aria-label={t('modernization.poll.create_aria_label', 'Create poll')}
                    >
                      <Box
                        as="form"
                        onSubmit={(evt) => {
                          evt.preventDefault();
                          void handleSendPoll();
                        }}
                        direction="Column"
                        gap="300"
                        style={{ padding: config.space.S400 }}
                      >
                        <Text as="h3" size="H4">
                          {t('modernization.poll.create_title', 'Create poll')}
                        </Text>
                        <Input
                          size="300"
                          radii="300"
                          variant="Background"
                          outlined
                          autoFocus
                          disabled={pollSending}
                          value={pollQuestion}
                          onChange={(evt) => setPollQuestion(evt.currentTarget.value)}
                          placeholder={t('modernization.poll.question_placeholder', 'Question')}
                          aria-label={t('modernization.poll.question_aria_label', 'Poll question')}
                        />
                        <Input
                          size="300"
                          radii="300"
                          variant="Background"
                          outlined
                          disabled={pollSending}
                          type="number"
                          min={DEFAULT_POLL_SELECTIONS}
                          max={Math.min(MAX_POLL_SELECTIONS, pollAnswers.length)}
                          value={pollMaxSelections}
                          onChange={handlePollMaxSelectionsChange}
                          placeholder={t('modernization.poll.max_aria_label', 'Max selections')}
                          aria-label={t('modernization.poll.max_aria_label', 'Max selections')}
                        />
                        <Text size="T200" priority="300">
                          {t('modernization.poll.max_description', {
                            count: pollMaxSelections,
                            defaultValue: 'Participants can choose up to {{count}} option(s).',
                          })}
                        </Text>
                        {pollAnswers.map((answer, index) => (
                          <Input
                            // eslint-disable-next-line react/no-array-index-key
                            key={index}
                            size="300"
                            radii="300"
                            variant="Background"
                            outlined
                            disabled={pollSending}
                            data-answer-index={index}
                            value={answer}
                            onChange={handlePollAnswerChange}
                            placeholder={t('modernization.poll.answer_placeholder', {
                              count: index + 1,
                              defaultValue: 'Option {{count}}',
                            })}
                            aria-label={t('modernization.poll.answer_aria_label', {
                              count: index + 1,
                              defaultValue: 'Poll option {{count}}',
                            })}
                          />
                        ))}
                        <Box gap="200">
                          <Button
                            type="button"
                            size="300"
                            variant="Secondary"
                            fill="Soft"
                            outlined
                            radii="300"
                            disabled={pollSending}
                            onClick={() => setPollAnswers((current) => [...current, ''])}
                          >
                            <Text size="B300">
                              {t('modernization.poll.add_option', 'Add option')}
                            </Text>
                          </Button>
                          {pollAnswers.length > 2 && (
                            <Button
                              type="button"
                              size="300"
                              variant="Secondary"
                              fill="Soft"
                              outlined
                              radii="300"
                              disabled={pollSending}
                              onClick={() => setPollAnswers((current) => current.slice(0, -1))}
                            >
                              <Text size="B300">
                                {t('modernization.poll.remove_option', 'Remove option')}
                              </Text>
                            </Button>
                          )}
                        </Box>
                        {pollError && <InlineMessage tone="critical">{pollError}</InlineMessage>}
                        <Box justifyContent="End" gap="200">
                          <Button
                            type="button"
                            size="300"
                            variant="Secondary"
                            fill="Soft"
                            outlined
                            radii="300"
                            disabled={pollSending}
                            onClick={() => setPollAnchor(undefined)}
                          >
                            <Text size="B300">{t('modernization.poll.cancel', 'Cancel')}</Text>
                          </Button>
                          <Button
                            type="submit"
                            size="300"
                            variant="Primary"
                            radii="300"
                            disabled={pollSending}
                            before={
                              pollSending && <Spinner size="100" variant="Primary" fill="Solid" />
                            }
                          >
                            <Text size="B300">
                              {pollSending
                                ? t('modernization.poll.sending', 'Sending…')
                                : t('modernization.poll.send', 'Send poll')}
                            </Text>
                          </Button>
                        </Box>
                      </Box>
                    </Dialog>
                  </FocusTrap>
                </OverlayCenter>
              </Overlay>
              {canSend || voiceComposer.recording ? (
                <IconButton
                  className={css.ComposerSendReady}
                  fill="None"
                  disabled={voiceComposer.sendingVoice}
                  onClick={() => {
                    if (voiceComposer.recording) {
                      void voiceComposer.sendRecording();
                    } else {
                      submit();
                    }
                  }}
                  variant="Primary"
                  size="300"
                  radii="300"
                  data-composer-send-ready="true"
                  aria-label={
                    voiceComposer.recording
                      ? 'Send voice message'
                      : t('composer.send_aria_label', 'Send message')
                  }
                >
                  <Icon src={Icons.Send} />
                </IconButton>
              ) : (
                <IconButton
                  className={css.ComposerAction}
                  fill="None"
                  disabled={voiceComposer.sendingVoice}
                  onClick={() => {
                    void voiceComposer.startRecording();
                  }}
                  variant="Surface"
                  size="300"
                  radii="300"
                  aria-label="Record voice message"
                >
                  <Icon src={Icons.Mic} />
                </IconButton>
              )}
            </>
          }
          onChange={handleEditorChange}
          toolbarVisible={toolbar}
          toolbar={<Toolbar />}
        />
      </div>
    );
  }
);
