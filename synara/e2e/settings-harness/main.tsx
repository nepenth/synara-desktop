// The production app shell (router, ClientRoot, Settings, room header) with
// only native IPC answered by fixtures, so settings layout and menus render
// exactly as they ship.
import './seedWhatsNew';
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
import type { RoomSummary } from '../../src/app/features/matrix-dto/room';
import { presentationFor } from '../room-list-harness/presentation';
import nextReleaseNotes from '../../../release-notes/v3.2.0.json';

enableMapSet();

const query = new URLSearchParams(location.search);
const ROOM_ID = '!review:example.test';
const identity = {
  userId: '@reviewer:example.test',
  deviceId: 'REVIEW',
  homeserverUrl: `${location.origin}/mock-homeserver`,
  sessionGeneration: 1,
};
const room: RoomSummary = {
  roomId: ROOM_ID,
  name: 'Design review',
  canonicalAlias: '#design:example.test',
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
  lastActivityTs: Date.now() - 60000,
};
const SPACE_ID = '!studio:example.test';
const space: RoomSummary = {
  ...room,
  roomId: SPACE_ID,
  name: 'Studio',
  canonicalAlias: '#studio:example.test',
  isSpace: true,
  isEncrypted: false,
  encryptionStatus: 'not_encrypted',
};
// `?rooms=60` fills the list the way a daily account looks: channels, DMs,
// favourites, unread and mentioned rooms, agent approvals, muted rooms, a
// live call, long names and invites, so density and scanning can be judged.
const CHANNELS = [
  'General',
  'Announcements',
  'Design review',
  'Release planning',
  'Infra on-call',
  'Desktop',
  'iOS',
  'Matrix SDK',
  'Hermes agents',
  'Agent approvals',
  'Support',
  'Random',
  'Bug triage',
  'Incident 2026-10-27 sync stall postmortem and follow-ups',
  'Docs',
  'Localization',
  'Accessibility',
  'Security',
  'Crypto & E2EE',
  'Build Mac',
  'CI',
  'Windows',
  'Linux packaging',
  'Community',
  'Off-topic',
  'Book club',
  'Children’s books project',
  'Home assistants',
  'Research assistant runs',
  'Publishing pipeline',
  'Customer feedback',
  'Roadmap Q1',
  'Hiring',
  'Lunch',
  'Weekend hiking crew with a deliberately long channel name for truncation',
];
const PEOPLE = [
  'Ada Lovelace',
  'Grace Hopper',
  'Alan Kay',
  'Barbara Liskov',
  'Ken Thompson',
  'Margaret Hamilton',
  'Linus Torvalds',
  'Radia Perlman',
  'Dennis Ritchie',
  'Frances Allen',
  'Research assistant',
  'Publishing assistant',
  'Home assistant',
  'Leslie Lamport',
  'Hedy Lamarr',
];
const manyRooms = (count: number): RoomSummary[] =>
  Array.from({ length: count }, (_, index) => {
    const direct = index % 4 === 3;
    const name = direct
      ? PEOPLE[Math.floor(index / 4) % PEOPLE.length]
      : CHANNELS[index % CHANNELS.length] + (index >= CHANNELS.length * 1.3 ? ` ${index}` : '');
    const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, '-');
    const unread = index % 5 === 0 ? (index % 3) + 1 : index % 11 === 2 ? 42 : 0;
    return {
      ...room,
      roomId: `!many-${index}:example.test`,
      name,
      canonicalAlias: direct ? undefined : `#${slug}:example.test`,
      membership: index === 9 || index === 31 ? 'invite' : 'join',
      isDirect: direct,
      directUserId: direct ? `@${slug}:example.test` : undefined,
      isFavorite: index < 5 || index === 12,
      isCall: false,
      hasActiveCall: index === 6,
      activeCallParticipantCount: index === 6 ? 3 : 0,
      unreadCount: unread,
      highlightCount: index % 7 === 0 ? 1 : 0,
      markedUnread: index === 17,
      notificationMode: index % 13 === 4 ? 'mute' : undefined,
      lastMessageIsAgentApproval: index % 9 === 8,
      lastActivityTs: Date.now() - index * 7 * 60000,
    } as RoomSummary;
  });
const roomCount = Number(query.get('rooms') ?? 0);
const listedRooms: RoomSummary[] = [
  room,
  ...(query.has('space') ? [space] : []),
  ...(roomCount > 0 ? manyRooms(roomCount) : []),
];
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
type Fixture = unknown | ((args?: Record<string, unknown>) => unknown);
// Room-scoped fixtures answer for whichever room (or space) is asked about.
const requestedRoom = (args?: Record<string, unknown>): string => {
  const request = (args?.request ?? args) as Record<string, unknown> | undefined;
  const roomId = request?.roomId ?? request?.room_id;
  return typeof roomId === 'string' ? roomId : ROOM_ID;
};
const roomState = (eventType: string, content: unknown) => (args?: Record<string, unknown>) => ({
  status: 'ok',
  roomId: requestedRoom(args),
  eventType,
  stateKey: '',
  sessionGeneration: 1,
  content,
});
// The room's Links & Files panel: two batches of history, newest first. The
// second is asked for with the first one's token and ends the walk.
const DAY_MS = 86_400_000;
const sharedListingCalls: Array<Record<string, unknown> | undefined> = [];
const sharedItem = (
  eventId: string,
  sender: string,
  daysAgo: number,
  body: string,
  links: string[],
  attachment?: Record<string, unknown>
) => ({
  rank: 1,
  eventId,
  sender,
  originServerTs: Date.now() - daysAgo * DAY_MS - 3_600_000,
  body,
  roomId: ROOM_ID,
  msgType: attachment ? `m.${attachment.kind}` : 'm.text',
  ...(links.length > 0 ? { links } : {}),
  ...(attachment ? { attachment } : {}),
});
const sharedListing = (args?: Record<string, unknown>) => {
  sharedListingCalls.push(args);
  if (args?.listingKind !== 'shared') return { highlights: [], groups: [] };
  if (!args.nextToken) {
    return {
      nextToken: 'older',
      highlights: [],
      scannedToTs: Date.now() - 4 * DAY_MS,
      groups: [
        {
          roomId: ROOM_ID,
          items: [
            sharedItem(
              '$link-ci',
              '@ada:example.test',
              0,
              'The nightly build is green again: https://ci.example.test/synara/runs/4821?tab=summary',
              ['https://ci.example.test/synara/runs/4821?tab=summary']
            ),
            sharedItem(
              '$photo',
              '@grace:example.test',
              0,
              'Whiteboard from the planning session',
              [],
              {
                kind: 'image',
                filename: 'whiteboard-2026-12-05.jpg',
                size: 1_840_000,
                mimeType: 'image/jpeg',
                previewHandle: `timeline-media-${'ab'.repeat(32)}`,
              }
            ),
            sharedItem(
              '$link-bare',
              '@grace:example.test',
              1,
              'https://www.figma.example/file/Qx91/Room-header',
              ['https://www.figma.example/file/Qx91/Room-header']
            ),
            sharedItem('$pdf', '@linus:example.test', 2, '', [], {
              kind: 'file',
              filename: 'Q4-roadmap-final.pdf',
              size: 482_000,
              mimeType: 'application/pdf',
            }),
            sharedItem(
              '$link-two',
              '@ada:example.test',
              3,
              'Spec and the tracking issue for the links panel, in that order: https://docs.example.test/specs/room-links and https://github.com/example/synara/issues/1320',
              [
                'https://docs.example.test/specs/room-links',
                'https://github.com/example/synara/issues/1320',
              ]
            ),
          ],
        },
      ],
    };
  }
  return {
    highlights: [],
    scannedToTs: Date.now() - 31 * DAY_MS,
    groups: [
      {
        roomId: ROOM_ID,
        items: [
          sharedItem('$video', '@ada:example.test', 9, 'Screen recording of the scroll bug', [], {
            kind: 'video',
            filename: 'scroll-jank.mp4',
            size: 8_600_000,
            mimeType: 'video/mp4',
            durationMs: 61_000,
          }),
          sharedItem(
            '$link-old',
            '@linus:example.test',
            12,
            'Good write-up on sliding sync: https://matrix.example.org/blog/2026/11/sliding-sync-in-practice/',
            ['https://matrix.example.org/blog/2026/11/sliding-sync-in-practice/']
          ),
          sharedItem('$voice', '@grace:example.test', 14, '', [], {
            kind: 'audio',
            filename: 'Voice message.ogg',
            durationMs: 14_000,
          }),
        ],
      },
    ],
  };
};
const fixtures: Record<string, Fixture> = {
  matrix_message_search: sharedListing,
  matrix_room_power_levels_snapshot: (args?: Record<string, unknown>) => ({
    ...roomState('m.room.power_levels', {
      users_default: 0,
      users: { '@reviewer:example.test': 100 },
      events_default: 0,
      state_default: 50,
      invite: 0,
    })(args),
    // `?composer`: Core's capabilities let the reviewer post, so the room
    // shows its composer (otherwise the composer is withheld, as today).
    ...(query.has('composer') ? { capabilities: COMPOSER_CAPABILITIES } : {}),
  }),
  matrix_room_power_level_tags_snapshot: roomState('in.synara.room.power_level_tags', {}),
  matrix_room_creators_snapshot: (args?: Record<string, unknown>) => ({
    status: 'ok',
    roomId: requestedRoom(args),
    eventType: 'm.room.create',
    stateKey: '',
    sessionGeneration: 1,
    creators: ['@reviewer:example.test'],
  }),
  matrix_restore_session: identity,
  // Core's wire shape: snake_case identity plus camelCase sessionGeneration.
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
    presentation: presentationFor(listedRooms),
  },
  matrix_room_list_snapshot_since: {
    revision: 0,
    snapshot: {
      sessionGeneration: 1,
      orderedRoomIds: listedRooms.map((listed) => listed.roomId),
      rooms: listedRooms,
      presentation: presentationFor(listedRooms),
    },
  },
  desktop_append_log: true,
  desktop_set_badge_count: true,
  desktop_set_shortcuts: true,
  desktop_dismiss_notifications: true,
  matrix_notification_focus_set: true,
  'plugin:window|is_maximized': false,
  // `?avatar` gives the account a picture, served by the spec at /__synara-media/.
  matrix_get_own_profile: {
    userId: identity.userId,
    displayName: 'Reviewer',
    avatarUrl: query.has('avatar') ? 'mxc://example.test/reviewer-avatar' : null,
  },
  // `?unverified`: cross-signing is set up and this session is not verified, so
  // the Settings avatar carries the warning and opens Security & recovery.
  // `?staleSignature` adds the stuck state: the homeserver holds an outdated
  // signature for this session and for one other, and a third session only
  // matched codes with this one.
  ...(query.has('unverified') || query.has('staleSignature')
    ? {
        matrix_cross_signing_status: {
          sessionGeneration: 1,
          readiness: 'verification_required',
          masterSigning: 'published',
          selfSigning: 'published',
          userSigning: 'published',
          privateIdentity: 'missing',
          ownIdentityVerification: 'unverified',
          bootstrap: 'not_needed',
        },
        matrix_device_snapshot: query.has('staleSignature')
          ? {
              sessionGeneration: 1,
              ownVerification: 'unverified',
              hasDevicesToVerifyAgainst: true,
              ownVerificationDetail: 'stale_signature',
              devices: [
                {
                  deviceId: 'REVIEW',
                  displayName: 'Synara desktop',
                  trust: 'verified_locally_only',
                  isCurrent: true,
                  staleSignature: true,
                },
                {
                  deviceId: 'PHONE',
                  displayName: 'Synara iOS',
                  trust: 'verified',
                  isCurrent: false,
                  isCrossSignedByOwner: true,
                },
                {
                  deviceId: 'LAPTOP',
                  displayName: 'Element web',
                  trust: 'verified_locally_only',
                  isCurrent: false,
                },
                {
                  deviceId: 'TABLET',
                  displayName: 'Synara iPad',
                  trust: 'unverified',
                  isCurrent: false,
                  staleSignature: true,
                },
              ],
            }
          : {
              sessionGeneration: 1,
              ownVerification: 'unverified',
              hasDevicesToVerifyAgainst: true,
              devices: [
                {
                  deviceId: 'REVIEW',
                  displayName: 'Synara desktop',
                  trust: 'unverified',
                  isCurrent: true,
                },
                {
                  deviceId: 'PHONE',
                  displayName: 'Synara iOS',
                  trust: 'verified',
                  isCurrent: false,
                },
              ],
            },
      }
    : {}),
  // "Verify This Device" after sign-in (`?verifyPrompt`) and Reset Identity.
  matrix_device_verification_prompt: { sessionGeneration: 1, show: query.has('verifyPrompt') },
  matrix_device_verification_prompt_dismiss: { sessionGeneration: 1, show: false },
  matrix_identity_reset_start: {
    sessionGeneration: 1,
    step: 'password_required',
    approvalUrl: null,
  },
  matrix_identity_reset_cancel: true,
  // Account > Password: "wrong" as the current password is rejected.
  matrix_change_own_password: (args?: Record<string, unknown>) => {
    if (args?.currentPassword === 'wrong') {
      throw { code: 'InvalidRequest', diagnosticId: 'v-password.current-wrong' };
    }
    return null;
  },
};
// `?updatePrompt`: a macOS build whose updater finds 3.2.0, with the notes
// the release workflow writes into latest.json (headline, then "• " items).
const UPDATE_NOTES = [
  nextReleaseNotes.headline,
  ...nextReleaseNotes.items
    .filter((item) => item.platforms.includes('desktop'))
    .map((item) => `• ${item.text}`),
].join('\n');
if (query.has('updatePrompt')) {
  Object.assign(fixtures, {
    desktop_get_performance_capabilities: { platform: 'macos' },
    'plugin:updater|check': {
      rid: 1,
      currentVersion: '3.1.1',
      version: nextReleaseNotes.version,
      date: '2026-11-20T00:00:00Z',
      body: UPDATE_NOTES,
      rawJson: {},
    },
  });
}
// The account's own presence and status: live values the account menu and
// Settings › Account read and write. `?noPresence`: nothing native to ask.
const ownAccount: { presence: string; status?: { emoji: string; text: string } } = {
  presence: 'online',
};
if (!query.has('noPresence')) {
  Object.assign(fixtures, {
    matrix_presence_snapshot: (args?: Record<string, unknown>) =>
      args?.userId === identity.userId
        ? {
            status: 'ready',
            sessionGeneration: 1,
            userId: identity.userId,
            snapshot: {
              userId: identity.userId,
              state: ownAccount.presence,
              currentlyActive: true,
            },
          }
        : { status: 'unknown', sessionGeneration: 1, userId: args?.userId },
    matrix_presence_set: (args?: Record<string, unknown>) => {
      ownAccount.presence = String(args?.state);
      return { status: 'ok' };
    },
    matrix_user_status_snapshot: (args?: Record<string, unknown>) => ({
      sessionGeneration: 1,
      userId: args?.userId,
      ...(args?.userId === identity.userId && ownAccount.status
        ? { userStatus: ownAccount.status }
        : {}),
    }),
    matrix_user_status_set: (args?: Record<string, unknown>) => {
      ownAccount.status = { emoji: String(args?.emoji ?? ''), text: String(args?.text ?? '') };
      return { status: 'ok' };
    },
    matrix_user_status_clear: () => {
      ownAccount.status = undefined;
      return { status: 'ok' };
    },
  });
}
const unknown = new Set<string>();
let callbackId = 0;
Object.assign(window, {
  __SYNARA_DESKTOP__: {
    platform: 'tauri',
    os: query.has('updatePrompt') ? 'macos' : 'linux',
    supportsUpdater: query.has('updatePrompt'),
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
      if (command.startsWith('plugin:event|')) return callbackId;
      unknown.add(command);
      throw new Error(`fixture: ${command} unavailable`);
    },
  },
  __TAURI_EVENT_PLUGIN_INTERNALS__: { unregisterListener: () => undefined },
  synaraUnknownCommands: unknown,
  synaraSharedListingCalls: sharedListingCalls,
});
// `?signedOut`: no stored session, as on a fresh install (the sign-in screen).
setSessionBootstrapResult(
  query.has('signedOut')
    ? { source: 'none' }
    : {
        source: 'native',
        session: {
          userId: identity.userId,
          deviceId: identity.deviceId,
          baseUrl: identity.homeserverUrl,
          sessionGeneration: String(identity.sessionGeneration),
        },
      }
);
const theme = query.get('theme') === 'light' ? [synaraLightTheme] : [darkTheme, 'dark-theme'];
document.body.classList.add(configClass, varsClass, ...theme);
createRoot(document.getElementById('root')!).render(<App />);
