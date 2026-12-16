import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  isRoomListHidden,
  roomListFocusTarget,
  roomListShortcut,
  roomListToggleBadge,
  roomListToggleLabel,
} from '../roomListPane';

test('the toggle badge follows the rail rule, only while the list is hidden', () => {
  assert.deepEqual(roomListToggleBadge(false, true, 3), { kind: 'none' });
  assert.deepEqual(roomListToggleBadge(true, false, 0), { kind: 'none' });
  assert.deepEqual(roomListToggleBadge(true, true, 0), { kind: 'dot' });
  assert.deepEqual(roomListToggleBadge(true, true, 4), { kind: 'count', count: 4 });
});

test('the toggle names its action, the hidden unread and its shortcut', () => {
  assert.equal(roomListToggleLabel(false, { kind: 'none' }), 'Hide room list');
  assert.equal(roomListToggleLabel(true, { kind: 'none' }), 'Show room list');
  assert.equal(roomListToggleLabel(true, { kind: 'dot' }), 'Show room list, unread messages');
  assert.equal(
    roomListToggleLabel(true, { kind: 'count', count: 1 }),
    'Show room list, 1 mention or direct message'
  );
  assert.equal(
    roomListToggleLabel(true, { kind: 'count', count: 5 }),
    'Show room list, 5 mentions and direct messages'
  );
  assert.deepEqual(roomListShortcut(true), { label: '⌘⇧D', ariaKeyShortcuts: 'Meta+Shift+D' });
  assert.deepEqual(roomListShortcut(false), {
    label: 'Ctrl+Shift+D',
    ariaKeyShortcuts: 'Control+Shift+D',
  });
});

test('revealing the list focuses the open room, else the search field', () => {
  const pane = (matches: Record<string, string>) =>
    ({
      querySelector: (selector: string) => matches[selector] ?? null,
    }) as unknown as ParentNode;
  const room = 'a[aria-current="page"]';
  const search = '[data-testid="nav-search-field"]';
  assert.equal(roomListFocusTarget(pane({ [room]: 'room', [search]: 'search' })), 'room');
  assert.equal(roomListFocusTarget(pane({ [search]: 'search' })), 'search');
  assert.equal(roomListFocusTarget(pane({})), null);
});

test('every client pane can collapse; the list header hides it, page headers show it', () => {
  const router = readFileSync('src/app/pages/Router.tsx', 'utf8');
  // Home, Space, Explore, Activity, and the Home list borrowed by Approvals and Create.
  assert.equal(router.match(/<PageRoot\s+collapsibleNav/g)?.length, 6);
  for (const path of [
    'src/app/pages/client/home/Home.tsx',
    'src/app/pages/client/space/Space.tsx',
    'src/app/pages/client/explore/Explore.tsx',
    'src/app/pages/client/inbox/Inbox.tsx',
  ]) {
    assert.match(readFileSync(path, 'utf8'), /<HideRoomListButton \/>/, path);
  }
  for (const path of [
    'src/app/features/room/RoomViewHeader.tsx',
    'src/app/features/lobby/LobbyHeader.tsx',
    'src/app/features/approvals/Approvals.tsx',
    'src/app/pages/client/inbox/Notifications.tsx',
    'src/app/pages/client/inbox/Invites.tsx',
    'src/app/pages/client/inbox/Later.tsx',
  ]) {
    assert.match(readFileSync(path, 'utf8'), /<ShowRoomListButton \/>/, path);
  }
  for (const path of [
    'src/app/pages/client/WelcomePage.tsx',
    'src/app/pages/client/explore/Featured.tsx',
    'src/app/pages/client/create/Create.tsx',
  ]) {
    assert.match(readFileSync(path, 'utf8'), /<ShowRoomListHeader \/>/, path);
  }
  const toggle = readFileSync('src/app/features/room-list-pane/RoomListToggleButton.tsx', 'utf8');
  // Only the show button carries the focus-restore id; it reveals focus in the list.
  assert.equal(toggle.match(/id=\{ROOM_LIST_TOGGLE_ID\}/g)?.length, 1);
  assert.match(toggle, /toggleRoomList\(\{ revealFocus: true \}\)/);
  const shortcuts = readFileSync(
    'src/app/features/desktop-keyboard/DesktopAppShortcuts.tsx',
    'utf8'
  );
  assert.ok(shortcuts.includes("case 'toggle-room-list':"));
});

test('narrow windows auto-hide the room list independently of the saved desktop preference', () => {
  // Desktop / Tablet: saved preference and Tablet thread auto-hide govern visibility.
  assert.equal(
    isRoomListHidden({
      savedCollapsed: false,
      autoHidden: false,
      narrow: false,
      narrowHidden: true,
    }),
    false
  );
  assert.equal(
    isRoomListHidden({
      savedCollapsed: true,
      autoHidden: false,
      narrow: false,
      narrowHidden: false,
    }),
    true
  );
  assert.equal(
    isRoomListHidden({
      savedCollapsed: false,
      autoHidden: true,
      narrow: false,
      narrowHidden: false,
    }),
    true
  );

  // Narrow (<= 750px): starts hidden, toggles via the ephemeral overlay state without
  // overwriting savedCollapsed.
  assert.equal(
    isRoomListHidden({
      savedCollapsed: false,
      autoHidden: false,
      narrow: true,
      narrowHidden: true,
    }),
    true
  );
  assert.equal(
    isRoomListHidden({
      savedCollapsed: false,
      autoHidden: false,
      narrow: true,
      narrowHidden: false,
    }),
    false
  );
  assert.equal(
    isRoomListHidden({
      savedCollapsed: true,
      autoHidden: false,
      narrow: true,
      narrowHidden: false,
    }),
    false
  );
});

test('narrow collapsible windows show the room-list toggle instead of a Mobile back arrow', () => {
  const page = readFileSync('src/app/components/page/Page.tsx', 'utf8');
  const roomHeader = readFileSync('src/app/features/room/RoomViewHeader.tsx', 'utf8');
  const mobileFriendly = readFileSync('src/app/pages/MobileFriendly.tsx', 'utf8');

  assert.match(page, /export const useHasCollapsibleRoomList/);
  assert.match(page, /const collapsed = collapsibleNav \? roomListCollapsed : undefined;/);
  assert.match(page, /data-overlay=\{overlay \? 'true' : undefined\}/);
  assert.match(page, /data-testid="room-list-backdrop"/);
  assert.match(mobileFriendly, /if \(collapsed !== undefined\)/);
  assert.match(roomHeader, /const hasCollapsibleRoomList = useHasCollapsibleRoomList\(\);/);
  assert.match(
    roomHeader,
    /const showMobileBack = screenSize === ScreenSize\.Mobile && !hasCollapsibleRoomList;/
  );
  assert.match(roomHeader, /\{showMobileBack && \(\s*<BackRouteHandler>/);
});
