// Production Synara desktop app shell driven by deterministic, synthetic
// fixtures so README screenshots for macOS and Linux can be regenerated
// without a live Matrix account or personal room history.
import '../settings-harness/seedWhatsNew';
import React from 'react';
import { createRoot } from 'react-dom/client';
import { enableMapSet } from 'immer';
import { configClass, varsClass } from 'folds';
import 'folds/dist/style.css';
import '../../src/index.css';
import { darkTheme, synaraLightTheme } from '../../src/colors.css';
import App from '../../src/app/pages/App';
import '../../src/app/i18n';
import { setSessionBootstrapResult } from '../../src/app/state/sessionBootstrap';
import { applyPlatformFontFlag } from '../../src/app/utils/user-agent';
import type { RoomSummary } from '../../src/app/features/matrix-dto/room';
import type {
  NativeTimelineViewRow,
  NativeTimelineViewSnapshot,
} from '../../src/app/features/room/nativeTimelineView';
import type { ApprovalInboxItem } from '../../src/app/features/approvals/nativeApprovalInbox';
import {
  presentationFor,
  withFolderIds,
  type FixtureRoomFolder,
} from '../room-list-harness/presentation';

enableMapSet();

const query = new URLSearchParams(location.search);
const targetOs = query.get('os') === 'macos' ? 'macos' : 'linux';
const windowEnvironment = query.get('env') === 'tiling' ? 'tiling' : 'floating';
const showMacChrome = targetOs === 'macos' && query.get('chrome') !== '0';

const NOW = Date.now();
const MIN = 60_000;

const DESIGN_ROOM_ID = '!design-studio:matrix.example';
const AGENT_OPS_ROOM_ID = '!agent-ops:matrix.example';
const RELEASE_ROOM_ID = '!release-planning:matrix.example';
const DESKTOP_ROOM_ID = '!desktop-polish:matrix.example';
const RUST_CORE_ROOM_ID = '!rust-core:matrix.example';
const ANNOUNCEMENTS_ROOM_ID = '!announcements:matrix.example';
const MATRIX_SDK_ROOM_ID = '!matrix-sdk:matrix.example';
const DM_ADA_ID = '!dm-ada:matrix.example';
const DM_BEN_ID = '!dm-ben:matrix.example';
const DM_HERMES_ID = '!dm-hermes:matrix.example';
const SPACE_STUDIO_ID = '!space-studio:matrix.example';

const identity = {
  userId: '@maya:matrix.example',
  deviceId: 'SYNARA01',
  homeserverUrl: `${location.origin}/mock-homeserver`,
  sessionGeneration: 1,
};

const AVATARS = {
  maya: 'mxc://matrix.example/avatar-maya',
  ada: 'mxc://matrix.example/avatar-ada',
  ben: 'mxc://matrix.example/avatar-ben',
  hermes: 'mxc://matrix.example/avatar-hermes',
  elena: 'mxc://matrix.example/avatar-elena',
};

const folders: FixtureRoomFolder[] = [
  {
    id: 'folder-product',
    name: 'Product',
    rooms: [RELEASE_ROOM_ID, DESKTOP_ROOM_ID, RUST_CORE_ROOM_ID],
  },
  {
    id: 'folder-community',
    name: 'Community',
    rooms: [ANNOUNCEMENTS_ROOM_ID, MATRIX_SDK_ROOM_ID],
  },
];

const baseRoom: Omit<RoomSummary, 'roomId' | 'name'> = {
  membership: 'join',
  isDirect: false,
  isSpace: false,
  isEncrypted: true,
  encryptionStatus: 'encrypted',
  joinRule: 'invite',
  unreadCount: 0,
  highlightCount: 0,
  markedUnread: false,
  lastMessageIsAgentApproval: false,
  lastActivityTs: NOW - 10 * MIN,
};

const rawRooms: RoomSummary[] = [
  {
    ...baseRoom,
    roomId: DESIGN_ROOM_ID,
    name: 'Design Studio',
    canonicalAlias: '#design-studio:matrix.example',
    isFavorite: true,
    lastActivityTs: NOW - 2 * MIN,
  },
  {
    ...baseRoom,
    roomId: AGENT_OPS_ROOM_ID,
    name: 'Agent Ops',
    canonicalAlias: '#agent-ops:matrix.example',
    isFavorite: true,
    unreadCount: 1,
    highlightCount: 1,
    lastMessageIsAgentApproval: true,
    lastActivityTs: NOW - MIN,
  },
  {
    ...baseRoom,
    roomId: RELEASE_ROOM_ID,
    name: 'Release Planning',
    canonicalAlias: '#release-planning:matrix.example',
    unreadCount: 3,
    lastActivityTs: NOW - 8 * MIN,
  },
  {
    ...baseRoom,
    roomId: DESKTOP_ROOM_ID,
    name: 'Desktop Polish',
    canonicalAlias: '#desktop-polish:matrix.example',
    lastActivityTs: NOW - 19 * MIN,
  },
  {
    ...baseRoom,
    roomId: RUST_CORE_ROOM_ID,
    name: 'Rust Core',
    canonicalAlias: '#rust-core:matrix.example',
    unreadCount: 1,
    lastActivityTs: NOW - 34 * MIN,
  },
  {
    ...baseRoom,
    roomId: ANNOUNCEMENTS_ROOM_ID,
    name: 'Announcements',
    canonicalAlias: '#announcements:matrix.example',
    isEncrypted: false,
    encryptionStatus: 'not_encrypted',
    lastActivityTs: NOW - 95 * MIN,
  },
  {
    ...baseRoom,
    roomId: MATRIX_SDK_ROOM_ID,
    name: 'Matrix SDK',
    canonicalAlias: '#matrix-sdk:matrix.example',
    unreadCount: 2,
    lastActivityTs: NOW - 48 * MIN,
  },
  {
    ...baseRoom,
    roomId: DM_ADA_ID,
    name: 'Ada Lovelace',
    isDirect: true,
    directUserId: '@ada:matrix.example',
    avatarUrl: AVATARS.ada,
    lastActivityTs: NOW - 5 * MIN,
  },
  {
    ...baseRoom,
    roomId: DM_BEN_ID,
    name: 'Ben Carter',
    isDirect: true,
    directUserId: '@ben:matrix.example',
    avatarUrl: AVATARS.ben,
    lastActivityTs: NOW - 27 * MIN,
  },
  {
    ...baseRoom,
    roomId: DM_HERMES_ID,
    name: 'Hermes Agent',
    isDirect: true,
    directUserId: '@hermes:matrix.example',
    avatarUrl: AVATARS.hermes,
    unreadCount: 1,
    lastActivityTs: NOW - 3 * MIN,
  },
  {
    ...baseRoom,
    roomId: SPACE_STUDIO_ID,
    name: 'Studio',
    canonicalAlias: '#studio:matrix.example',
    isSpace: true,
    isEncrypted: false,
    encryptionStatus: 'not_encrypted',
  },
];

const listedRooms = withFolderIds(rawRooms, folders);
const roomPresentation = presentationFor(listedRooms, folders);

const ROW_CAPABILITIES = {
  react: true,
  reply: true,
  edit: false,
  redact: false,
  report: true,
  pin: true,
  forward: true,
  vote: false,
  declineCall: false,
};

const OWN_ROW_CAPABILITIES = {
  ...ROW_CAPABILITIES,
  edit: true,
  redact: true,
};

const APPROVAL_BODY = [
  '⚠️ Dangerous command requires approval',
  '```sh',
  'rm -rf ./dist/staging && ./scripts/publish-apt-repo.sh --verify',
  '```',
  'Reason: Clear stale staging packages before verifying signed APT repository metadata.',
  '',
  'Reply !approve to execute, !approve always to approve permanently, or !deny to cancel.',
].join('\n');

const APPROVAL_CREATED_TS = NOW - 45_000;
const APPROVAL_EXPIRES_TS = APPROVAL_CREATED_TS + 300_000;

const approvalItems: ApprovalInboxItem[] = [
  {
    roomId: AGENT_OPS_ROOM_ID,
    eventId: '$approval-apt-verify',
    sender: '@hermes:matrix.example',
    body: APPROVAL_BODY,
    originServerTs: APPROVAL_CREATED_TS,
    expiresAt: APPROVAL_EXPIRES_TS,
    status: 'pending',
    canSendReaction: true,
    bodyTruncated: false,
  },
];

const FILE_NOTES_HANDLE = `timeline-media-${'ab'.repeat(32)}`;

const designStudioRows: NativeTimelineViewRow[] = [
  {
    kind: 'dateDivider',
    itemId: 'date-today',
    timestamp: NOW - 42 * MIN,
  },
  {
    kind: 'message',
    itemId: '$ds-1',
    eventId: '$ds-1',
    senderId: '@ada:matrix.example',
    senderName: 'Ada Lovelace',
    senderAvatarUrl: AVATARS.ada,
    originServerTs: NOW - 38 * MIN,
    body: 'Morning everyone! I wrapped up the unified header alignment pass for macOS overlay traffic lights and borderless Linux.',
    formattedBody:
      '<p>Morning everyone! I wrapped up the unified header alignment pass for <strong>macOS overlay traffic lights</strong> and <strong>borderless Linux</strong>.</p>',
    edited: false,
    forwardTransport: 'text',
    reactions: [
      { key: '🔥', count: 3, own: true },
      { key: '🎉', count: 2, own: false },
    ],
    capabilities: ROW_CAPABILITIES,
  },
  {
    kind: 'message',
    itemId: '$ds-2',
    eventId: '$ds-2',
    senderId: '@ben:matrix.example',
    senderName: 'Ben Carter',
    senderAvatarUrl: AVATARS.ben,
    originServerTs: NOW - 31 * MIN,
    body: 'Looks super crisp on Wayland too — tiling mode drops the window buttons automatically when Hyprland owns the frame.',
    reply: {
      eventId: '$ds-1',
      senderId: '@ada:matrix.example',
      senderName: 'Ada Lovelace',
      body: 'Morning everyone! I wrapped up the unified header alignment pass for macOS overlay traffic lights and borderless Linux.',
    },
    edited: false,
    forwardTransport: 'text',
    thread: {
      rootEventId: '$ds-2',
      replyCount: 3,
      latestEventId: '$ds-2-t3',
    },
    reactions: [{ key: '👍', count: 2, own: true }],
    capabilities: ROW_CAPABILITIES,
  },
  {
    kind: 'message',
    itemId: '$ds-3',
    eventId: '$ds-3',
    senderId: '@ben:matrix.example',
    senderName: 'Ben Carter',
    senderAvatarUrl: AVATARS.ben,
    originServerTs: NOW - 29 * MIN,
    body: 'v3.12-desktop-polish-notes.md',
    messageType: 'file',
    mediaFilename: 'v3.12-desktop-polish-notes.md',
    media: {
      handleId: FILE_NOTES_HANDLE,
      mimeType: 'text/markdown',
    },
    edited: false,
    forwardTransport: 'media',
    capabilities: ROW_CAPABILITIES,
  },
  {
    kind: 'message',
    itemId: '$ds-4',
    eventId: '$ds-4',
    senderId: identity.userId,
    senderName: 'Maya Lin',
    senderAvatarUrl: AVATARS.maya,
    originServerTs: NOW - 14 * MIN,
    body: 'Confirmed on Apple Silicon — sliding sync reconnect and room folder drag-and-drop both feel instant. Ready to cut `v3.12.2` once Agent Ops finishes the repo check.',
    formattedBody:
      '<p>Confirmed on Apple Silicon — sliding sync reconnect and room folder drag-and-drop both feel instant. Ready to cut <code>v3.12.2</code> once Agent Ops finishes the repo check.</p>',
    edited: false,
    forwardTransport: 'text',
    reactions: [{ key: '🚀', count: 4, own: false }],
    capabilities: OWN_ROW_CAPABILITIES,
  },
  {
    kind: 'message',
    itemId: '$ds-5',
    eventId: '$ds-5',
    senderId: '@ada:matrix.example',
    senderName: 'Ada Lovelace',
    senderAvatarUrl: AVATARS.ada,
    originServerTs: NOW - 2 * MIN,
    body: 'Hermes just posted an approval prompt in #agent-ops for the staging cleanup — I will hold the tag until you sign off.',
    edited: false,
    forwardTransport: 'text',
    capabilities: ROW_CAPABILITIES,
  },
];

const agentOpsRows: NativeTimelineViewRow[] = [
  {
    kind: 'dateDivider',
    itemId: 'date-agent-today',
    timestamp: NOW - 18 * MIN,
  },
  {
    kind: 'message',
    itemId: '$ao-1',
    eventId: '$ao-1',
    senderId: identity.userId,
    senderName: 'Maya Lin',
    senderAvatarUrl: AVATARS.maya,
    originServerTs: NOW - 12 * MIN,
    body: '@hermes rebuild the Debian APT metadata for v3.12.2 and verify the detached Release signature before publishing.',
    edited: false,
    forwardTransport: 'text',
    capabilities: OWN_ROW_CAPABILITIES,
  },
  {
    kind: 'message',
    itemId: '$ao-2',
    eventId: '$ao-2',
    senderId: '@hermes:matrix.example',
    senderName: 'Hermes Agent',
    senderAvatarUrl: AVATARS.hermes,
    originServerTs: NOW - 6 * MIN,
    body: 'Checked `synara_3.12.2_amd64.deb` checksums and validated the package manifest. Found stale artifacts in `./dist/staging` that need removal before regenerating `Packages.gz` and `InRelease`.',
    formattedBody:
      '<p>Checked <code>synara_3.12.2_amd64.deb</code> checksums and validated the package manifest. Found stale artifacts in <code>./dist/staging</code> that need removal before regenerating <code>Packages.gz</code> and <code>InRelease</code>.</p>',
    edited: false,
    forwardTransport: 'text',
    capabilities: ROW_CAPABILITIES,
  },
  {
    kind: 'message',
    itemId: '$approval-apt-verify',
    eventId: '$approval-apt-verify',
    senderId: '@hermes:matrix.example',
    senderName: 'Hermes Agent',
    senderAvatarUrl: AVATARS.hermes,
    originServerTs: APPROVAL_CREATED_TS,
    body: APPROVAL_BODY,
    isAgentApproval: true,
    edited: false,
    forwardTransport: 'text',
    capabilities: ROW_CAPABILITIES,
  },
];

const timelineRowsByRoom: Record<string, NativeTimelineViewRow[]> = {
  [DESIGN_ROOM_ID]: designStudioRows,
  [AGENT_OPS_ROOM_ID]: agentOpsRows,
};

const COMPOSER_CAPABILITIES = {
  ownPowerLevel: 100,
  isCreator: true,
  canSendMessage: true,
  canReact: true,
  canRedactOwn: true,
  canRedactOthers: true,
  canInvite: true,
  canKick: true,
  canBan: true,
  canNotifyRoom: true,
  canChangeName: true,
  canChangeTopic: true,
  canChangeAvatar: true,
  canChangeCanonicalAlias: true,
  canChangeHistoryVisibility: true,
  canChangeJoinRules: true,
  canEnableEncryption: true,
  canChangePowerLevels: true,
  canChangePinnedEvents: true,
  canUpgradeRoom: true,
  canManageSpaceChildren: true,
  eventsDefaultAllowed: true,
  stateDefaultAllowed: true,
  eventAllowed: {},
};

const requestedRoom = (args?: Record<string, unknown>): string => {
  const request = (args?.request ?? args) as Record<string, unknown> | undefined;
  const roomId = request?.roomId ?? request?.room_id;
  return typeof roomId === 'string' ? roomId : DESIGN_ROOM_ID;
};

const roomState = (eventType: string, content: unknown) => (args?: Record<string, unknown>) => ({
  status: 'ok',
  roomId: requestedRoom(args),
  eventType,
  stateKey: '',
  sessionGeneration: 1,
  content,
});

const membersForRoom = (roomId: string) => [
  {
    roomId,
    userId: identity.userId,
    displayName: 'Maya Lin',
    avatarUrl: AVATARS.maya,
    membership: 'join',
    powerLevel: 100,
    isNameAmbiguous: false,
  },
  {
    roomId,
    userId: '@ada:matrix.example',
    displayName: 'Ada Lovelace',
    avatarUrl: AVATARS.ada,
    membership: 'join',
    powerLevel: 50,
    isNameAmbiguous: false,
  },
  {
    roomId,
    userId: '@ben:matrix.example',
    displayName: 'Ben Carter',
    avatarUrl: AVATARS.ben,
    membership: 'join',
    powerLevel: 50,
    isNameAmbiguous: false,
  },
  {
    roomId,
    userId: '@hermes:matrix.example',
    displayName: 'Hermes Agent',
    avatarUrl: AVATARS.hermes,
    membership: 'join',
    powerLevel: 0,
    isNameAmbiguous: false,
  },
];

let streamSeq = 0;
const openSnapshots = new Map<string, NativeTimelineViewSnapshot>();

const buildTimelineSnapshot = (roomId: string): NativeTimelineViewSnapshot => {
  const rows = timelineRowsByRoom[roomId] ?? designStudioRows;
  const lastEventRow = [...rows].reverse().find((row) => 'eventId' in row && row.eventId);
  const tailId = lastEventRow && 'eventId' in lastEventRow ? lastEventRow.eventId : undefined;
  return {
    schemaVersion: 1,
    sessionGeneration: 1,
    roomId,
    revision: 0,
    position: { kind: 'live_bottom' },
    rows,
    pagination: { backward: 'exhausted', forward: 'exhausted' },
    readState: {
      visibleTailEventId: tailId,
      receiptTailEventId: tailId,
      ownReadEventId: tailId,
      unreadAnchorEventId: undefined,
      isMarkedUnread: false,
    },
    capabilities: {
      markRead: true,
      markUnread: true,
      paginateBackward: false,
      paginateForward: false,
      canRedactOwn: true,
      canRedactOther: false,
    },
  };
};

type Fixture = unknown | ((args?: Record<string, unknown>) => unknown);

const fixtures: Record<string, Fixture> = {
  matrix_restore_session: identity,
  matrix_session_snapshot: {
    status: 'logged_in',
    user_id: identity.userId,
    device_id: identity.deviceId,
    homeserver_url: identity.homeserverUrl,
    sessionGeneration: identity.sessionGeneration,
  },
  matrix_sync_status: {
    readiness: 'running',
    sessionGeneration: 1,
    offlineModeEnabled: true,
    failureDiagnosticId: null,
    slidingSyncCapable: true,
    commandGate: 'open',
  },
  matrix_room_list_snapshot: {
    sessionGeneration: 1,
    orderedRoomIds: listedRooms.map((listed) => listed.roomId),
    rooms: listedRooms,
    presentation: roomPresentation,
  },
  matrix_room_list_snapshot_since: {
    revision: 0,
    snapshot: {
      sessionGeneration: 1,
      orderedRoomIds: listedRooms.map((listed) => listed.roomId),
      rooms: listedRooms,
      presentation: roomPresentation,
    },
  },
  matrix_room_power_levels_snapshot: (args?: Record<string, unknown>) => ({
    ...roomState('m.room.power_levels', {
      users_default: 0,
      users: { [identity.userId]: 100 },
      events_default: 0,
      state_default: 50,
      invite: 0,
    })(args),
    capabilities: COMPOSER_CAPABILITIES,
  }),
  matrix_room_power_level_tags_snapshot: roomState('in.synara.room.power_level_tags', {}),
  matrix_room_creators_snapshot: (args?: Record<string, unknown>) => ({
    status: 'ok',
    roomId: requestedRoom(args),
    eventType: 'm.room.create',
    stateKey: '',
    sessionGeneration: 1,
    creators: [identity.userId],
  }),
  matrix_room_members_snapshot: (args?: Record<string, unknown>) => {
    const roomId = requestedRoom(args);
    return {
      sessionGeneration: 1,
      roomId,
      members: membersForRoom(roomId),
    };
  },
  matrix_room_pinned_events_snapshot: (args?: Record<string, unknown>) => ({
    status: 'ok',
    roomId: requestedRoom(args),
    eventType: 'm.room.pinned_events',
    stateKey: '',
    sessionGeneration: 1,
    content: { pinned: [] },
  }),
  matrix_room_topic_snapshot: (args?: Record<string, unknown>) => {
    const roomId = requestedRoom(args);
    const topic =
      roomId === AGENT_OPS_ROOM_ID
        ? 'Release automation, package verification, and interactive agent approvals.'
        : 'Desktop & iOS design review, layout polish, and Matrix client craft.';
    return {
      status: 'ok',
      roomId,
      eventType: 'm.room.topic',
      stateKey: '',
      sessionGeneration: 1,
      content: { topic },
    };
  },
  matrix_account_data_get: (args?: Record<string, unknown>) => {
    const eventType = String(args?.eventType ?? '');
    if (eventType === 'in.synara.room_folders') {
      return {
        status: 'ok',
        sessionGeneration: 1,
        eventType,
        content: {
          version: 1,
          folders,
        },
      };
    }
    return {
      status: 'missing',
      sessionGeneration: 1,
      eventType,
      content: null,
    };
  },
  matrix_account_data_types: {
    sessionGeneration: 1,
    eventTypes: ['in.synara.room_folders'],
  },
  matrix_room_identity_warnings: (args?: Record<string, unknown>) => ({
    roomId: requestedRoom(args),
    warnings: [],
  }),
  matrix_timeline_open: (args?: Record<string, unknown>) => {
    const roomId = requestedRoom(args);
    const streamId = `screenshot-stream-${++streamSeq}`;
    const snap = buildTimelineSnapshot(roomId);
    openSnapshots.set(streamId, snap);
    return {
      schemaVersion: 1,
      streamId,
      position: snap.position,
      snapshot: snap,
    };
  },
  matrix_timeline_snapshot: (args?: Record<string, unknown>) => {
    const streamId = String(args?.streamId ?? '');
    return openSnapshots.get(streamId);
  },
  matrix_timeline_follow_live: (args?: Record<string, unknown>) => {
    const streamId = String(args?.streamId ?? '');
    return openSnapshots.get(streamId);
  },
  matrix_timeline_set_read_state: (args?: Record<string, unknown>) => {
    const streamId = String(args?.streamId ?? '');
    return openSnapshots.get(streamId);
  },
  matrix_timeline_close: () => true,
  desktop_timeline_subscribe: () => ++streamSeq,
  desktop_timeline_unsubscribe: () => true,
  matrix_agent_approvals_list: () => ({
    sessionGeneration: 1,
    coverageWindowMs: 300_000,
    coverage: 'discovery',
    items: approvalItems.map((item) => ({ ...item })),
    loading: false,
    incomplete: false,
  }),
  matrix_get_own_profile: {
    userId: identity.userId,
    displayName: 'Maya Lin',
    avatarUrl: AVATARS.maya,
  },
  matrix_presence_snapshot: (args?: Record<string, unknown>) => ({
    status: 'ready',
    sessionGeneration: 1,
    userId: String(args?.userId ?? identity.userId),
    snapshot: {
      userId: String(args?.userId ?? identity.userId),
      state: 'online',
      currentlyActive: true,
    },
  }),
  matrix_user_status_snapshot: (args?: Record<string, unknown>) => ({
    sessionGeneration: 1,
    userId: String(args?.userId ?? identity.userId),
  }),
  matrix_cross_signing_status: {
    sessionGeneration: 1,
    readiness: 'ready',
    masterSigning: 'published',
    selfSigning: 'published',
    userSigning: 'published',
    privateIdentity: 'available',
    ownIdentityVerification: 'verified',
    bootstrap: 'not_needed',
  },
  matrix_secret_storage_status: {
    sessionGeneration: 1,
    readiness: 'ready',
    keyStorage: 'configured',
    backup: 'enabled',
  },
  matrix_device_snapshot: {
    sessionGeneration: 1,
    ownVerification: 'verified',
    hasDevicesToVerifyAgainst: true,
    devices: [
      {
        deviceId: identity.deviceId,
        displayName: targetOs === 'macos' ? 'Synara macOS' : 'Synara Linux',
        trust: 'verified',
        isCurrent: true,
        isCrossSignedByOwner: true,
      },
      {
        deviceId: 'SYNARA02',
        displayName: 'Synara iOS',
        trust: 'verified',
        isCurrent: false,
        isCrossSignedByOwner: true,
      },
    ],
  },
  matrix_device_verification_prompt: { sessionGeneration: 1, show: false },
  matrix_message_search: { highlights: [], groups: [] },
  desktop_get_performance_capabilities: { platform: targetOs },
  desktop_append_log: true,
  desktop_set_badge_count: true,
  desktop_set_shortcuts: true,
  desktop_dismiss_notifications: true,
  desktop_spellcheck_enable: true,
  matrix_notification_focus_set: true,
  'plugin:window|is_maximized': false,
  'plugin:window|is_fullscreen': false,
};

const unknownCommands = new Set<string>();
let callbackId = 0;

Object.assign(window, {
  __SYNARA_DESKTOP__: {
    platform: 'tauri',
    os: targetOs,
    windowEnvironment,
    supportsUpdater: targetOs === 'macos',
    supportsSecureSecretStore: true,
  },
  __TAURI_INTERNALS__: {
    metadata: {
      currentWindow: { label: 'main' },
      currentWebview: { label: 'main', windowLabel: 'main' },
    },
    convertFileSrc: (handle: string) =>
      `${location.origin}/__synara-media/${encodeURIComponent(handle)}`,
    transformCallback: () => {
      callbackId += 1;
      return callbackId;
    },
    invoke: async (command: string, args?: Record<string, unknown>) => {
      if (command in fixtures) {
        const fixture = fixtures[command];
        return typeof fixture === 'function' ? fixture(args) : fixture;
      }
      if (command.startsWith('plugin:event|')) return ++callbackId;
      unknownCommands.add(command);
      throw new Error(`screenshot-fixture: ${command} unavailable`);
    },
  },
  __TAURI_EVENT_PLUGIN_INTERNALS__: { unregisterListener: () => undefined },
  synaraScreenshotUnknownCommands: unknownCommands,
});

setSessionBootstrapResult({
  source: 'native',
  session: {
    userId: identity.userId,
    deviceId: identity.deviceId,
    baseUrl: identity.homeserverUrl,
    sessionGeneration: String(identity.sessionGeneration),
  },
});

const theme = query.get('theme') === 'light' ? [synaraLightTheme] : [darkTheme, 'dark-theme'];
document.body.classList.add(configClass, varsClass, ...theme);
applyPlatformFontFlag(document.documentElement);

/**
 * Renders native-metric macOS overlay traffic lights inside the 78px safe zone
 * reserved by `PageNavHeader` (matching `src-tauri/src/desktop_traffic_lights.rs`:
 * INSET_X = 14px, vertically centred inside the 46px unified header row).
 */
function MacOsTrafficLightsOverlay() {
  return (
    <div
      aria-hidden="true"
      data-testid="macos-traffic-lights-overlay"
      style={{
        position: 'fixed',
        left: 14,
        top: 17,
        zIndex: 99999,
        pointerEvents: 'none',
        display: 'flex',
        alignItems: 'center',
      }}
    >
      <svg width="52" height="12" viewBox="0 0 52 12" fill="none">
        <circle cx="6" cy="6" r="5.5" fill="#FF5F57" stroke="#E0443E" strokeWidth="0.75" />
        <circle cx="26" cy="6" r="5.5" fill="#FEBC2E" stroke="#DEA123" strokeWidth="0.75" />
        <circle cx="46" cy="6" r="5.5" fill="#28C840" stroke="#1AAB29" strokeWidth="0.75" />
      </svg>
    </div>
  );
}

createRoot(document.getElementById('root')!).render(
  <>
    <App />
    {showMacChrome && <MacOsTrafficLightsOverlay />}
  </>
);
