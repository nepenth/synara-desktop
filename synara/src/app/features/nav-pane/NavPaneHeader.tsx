import React, { ReactNode, useCallback, useMemo, useRef, useState } from 'react';
import { Box, Icon, Icons, Text } from 'folds';
import { useAtomValue } from 'jotai';
import FocusTrap from '../../components/FocusTrap';
import { PageNavHeader, usePageNavCollapsed } from '../../components/page';
import { NavPaneTitle } from '../../components/nav';
import { UnreadBadge } from '../../components/unread-badge';
import { roomToUnreadAtom } from '../../state/room/roomToUnread';
import { useSelectedSpace } from '../../hooks/router/useSelectedSpace';
import { useHomeSelected } from '../../hooks/router/useHomeSelected';
import { useDirectSelected } from '../../hooks/router/useDirectSelected';
import { useSpaceOrder } from './useSpaceOrder';
import { useNavPaneNavigation } from './useNavPaneNavigation';
import { SpaceSwitcherMenu } from './SpaceSwitcher';
import { ManageSpacesDialog } from './ManageSpacesDialog';
import { otherSpacesUnread } from './switcherUnread';
import { portalOpen, useAppShortcutHandler } from '../desktop-keyboard/appShortcutHandlers';
import { appShortcutHint } from '../desktop-keyboard/appShortcuts';
import { useToggleRoomList } from '../room-list-pane/useRoomListPane';
import { ROOM_LIST_PANE_ID } from '../room-list-pane/roomListPane';
import { useMacOsOverlayActive } from '../desktop-titlebar/DesktopTitleBar';
import { isLinuxOS, isMacOS } from '../../utils/user-agent';
import {
  openGeneralLiveVoice,
  useIsLiveVoiceConfigured,
  useLiveVoiceSnapshot,
} from '../room/LiveVoiceController';
import { LiveVoiceWaveformGlyph } from '../room/LiveVoiceBar';
import * as depthCss from '../../styles/Depth.css';
import * as css from './NavPane.css';
import { PopOut, RectCords, Tooltip, TooltipProvider } from '../../components/ui';

/**
 * Direct Live Voice utility trigger in the sidebar header (mirrors iOS
 * RoomListHeader's top-bar waveform button and keeps NavBottomBar strictly
 * for peer navigation destinations).
 */
function NavHeaderLiveVoiceButton() {
  const configured = useIsLiveVoiceConfigured();
  const { status } = useLiveVoiceSnapshot();
  const isDirectLive =
    (status?.state === 'live' || status?.state === 'connecting') &&
    status.activeMode === 'general' &&
    !status.activeRoomId;

  if (!configured && !isDirectLive) return null;

  const label = isDirectLive ? 'Open active Live Voice' : 'Start Live Voice';
  return (
    <TooltipProvider
      position="Bottom"
      offset={6}
      tooltip={
        <Tooltip>
          <Text size="T300">{label}</Text>
        </Tooltip>
      }
    >
      {(triggerRef) => (
        <button
          ref={triggerRef}
          type="button"
          className={`${css.HeaderVoiceButton} ${depthCss.quietInteractiveSurface}`}
          data-live={isDirectLive ? 'true' : undefined}
          aria-label={label}
          aria-haspopup="dialog"
          data-testid="nav-header-live-voice"
          onClick={() => openGeneralLiveVoice()}
        >
          <LiveVoiceWaveformGlyph size={16} />
          {isDirectLive ? <span className={css.HeaderVoiceDot} aria-hidden="true" /> : null}
        </button>
      )}
    </TooltipProvider>
  );
}

type NavPaneHeaderProps = {
  /** The pane's title: "Home", a space, "Activity" or "Explore". */
  title: string;
  /** Leading mark: the Synara logo on Home, the space avatar in a space. */
  mark?: ReactNode;
  /** After the title, e.g. a lock on a private space. */
  titleAfter?: ReactNode;
  /** Window-chrome action (e.g. Hide sidebar): sits in the top traffic-light band on macOS overlay. */
  chromeAction?: ReactNode;
  /** The pane's own buttons and their menus: "+" on Home, ⋮ on Home and spaces. */
  actions?: ReactNode;
};

/**
 * The list column's header (N1): one frame for Home, spaces, Activity and
 * Explore. The title opens the space switcher (N3); a dot on its chevron says
 * another space has unread. The header drags the window where nothing is
 * clickable.
 */
export function NavPaneHeader({
  title,
  mark,
  titleAfter,
  chromeAction,
  actions,
}: NavPaneHeaderProps) {
  const macOsOverlay = useMacOsOverlayActive();
  const triggerRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const [anchor, setAnchor] = useState<RectCords>();
  const [manage, setManage] = useState(false);
  const order = useSpaceOrder();
  const selectedSpaceId = useSelectedSpace();
  const homeSelected = useHomeSelected();
  const directSelected = useDirectSelected();
  const { openHome, openSpace } = useNavPaneNavigation();
  const roomToUnread = useAtomValue(roomToUnreadAtom);

  const elsewhere = useMemo(
    () => otherSpacesUnread(order.items, selectedSpaceId, roomToUnread),
    [order.items, selectedSpaceId, roomToUnread]
  );
  const elsewhereText = elsewhere.unread
    ? elsewhere.attention > 0
      ? ', mentions in other spaces'
      : ', unread in other spaces'
    : '';

  const toggle = () => {
    const rect = triggerRef.current?.getBoundingClientRect();
    setAnchor((current) => (current || !rect ? undefined : rect));
  };

  // ⌘⇧S / Ctrl+Shift+S, from anywhere the list is mounted. A hidden list is
  // shown first; the menu opens once the pane has slid back in, so it anchors
  // to the title where it ends up.
  const collapsed = usePageNavCollapsed();
  const toggleRoomList = useToggleRoomList();
  const shortcut = appShortcutHint('open-space-switcher', {
    macOS: isMacOS(),
    linux: isLinuxOS(),
  });
  useAppShortcutHandler(
    'open-space-switcher',
    useCallback(() => {
      if (anchor) {
        setAnchor(undefined);
        return true;
      }
      if (portalOpen() || !triggerRef.current) return false;
      if (!collapsed) {
        setAnchor(triggerRef.current.getBoundingClientRect());
        return true;
      }
      toggleRoomList();
      // Settled: the pane is shown and has grown to its set width.
      const openWhenSettled = (framesLeft: number) =>
        requestAnimationFrame(() => {
          const trigger = triggerRef.current;
          if (!trigger) return;
          const pane = document.getElementById(ROOM_LIST_PANE_ID);
          const target = pane ? parseFloat(pane.style.width) : NaN;
          const settled =
            !!pane &&
            !pane.hasAttribute('inert') &&
            (!Number.isFinite(target) || pane.getBoundingClientRect().width >= target - 0.5);
          if (settled || framesLeft === 0) setAnchor(trigger.getBoundingClientRect());
          else openWhenSettled(framesLeft - 1);
        });
      openWhenSettled(60);
      return true;
    }, [anchor, collapsed, toggleRoomList])
  );

  const switcherTrigger = (
    <button
      ref={triggerRef}
      type="button"
      className={css.SwitcherTrigger}
      aria-haspopup="dialog"
      aria-expanded={!!anchor}
      aria-label={`${title}, switch space${elsewhereText}`}
      aria-keyshortcuts={shortcut?.ariaKeyShortcuts}
      title={shortcut ? `Switch space (${shortcut.label})` : undefined}
      data-testid="space-switcher-trigger"
      onClick={toggle}
    >
      {mark && <span className={css.TriggerMark}>{mark}</span>}
      <NavPaneTitle text={title} />
      {titleAfter}
      <span className={css.TriggerChevron}>
        <Icon src={Icons.ChevronBottom} size="100" />
        {elsewhere.unread && (
          <span className={css.TriggerDot} data-testid="space-switcher-dot">
            <UnreadBadge highlight={elsewhere.attention > 0} count={0} />
          </span>
        )}
      </span>
    </button>
  );

  return (
    <>
      {macOsOverlay ? (
        <>
          <PageNavHeader data-tauri-drag-region>
            <Box alignItems="Center" grow="Yes" gap="100" data-tauri-drag-region>
              <div className={css.HeaderDragSpace} data-tauri-drag-region data-synara-window-drag />
              {chromeAction && (
                <Box shrink="No" gap="100">
                  {chromeAction}
                </Box>
              )}
            </Box>
          </PageNavHeader>
          <div className={css.SubHeaderRow}>
            {switcherTrigger}
            <div className={css.SubHeaderSpacer} />
            <Box shrink="No" gap="100" alignItems="Center">
              <NavHeaderLiveVoiceButton />
              {actions}
            </Box>
          </div>
        </>
      ) : (
        <PageNavHeader data-tauri-drag-region>
          {/* Tight gaps: at the default list width every pixel here is title. */}
          <Box alignItems="Center" grow="Yes" gap="100" data-tauri-drag-region>
            {switcherTrigger}
            <div className={css.HeaderDragSpace} data-tauri-drag-region data-synara-window-drag />
            <Box shrink="No" gap="100" alignItems="Center">
              {chromeAction}
              <NavHeaderLiveVoiceButton />
              {actions}
            </Box>
          </Box>
        </PageNavHeader>
      )}
      <PopOut
        anchor={anchor}
        position="Bottom"
        align="Start"
        offset={6}
        content={
          <FocusTrap
            focusTrapOptions={{
              // Also used when a space's menu closes and this trap resumes:
              // keep focus on the row it returned to.
              initialFocus: () =>
                (menuRef.current?.contains(document.activeElement)
                  ? (document.activeElement as HTMLElement)
                  : undefined) ??
                menuRef.current?.querySelector<HTMLElement>('[data-switcher-filter]') ??
                menuRef.current?.querySelector<HTMLElement>('[data-switcher-row][tabindex="0"]') ??
                false,
              onDeactivate: () => setAnchor(undefined),
              clickOutsideDeactivates: true,
              // Esc in a filter with text clears it first (the switcher stops
              // that Esc); otherwise it closes, even from the filter.
              escapeDeactivates: (evt: KeyboardEvent) => {
                evt.stopPropagation();
                return true;
              },
            }}
          >
            <SpaceSwitcherMenu
              ref={menuRef}
              order={order}
              selectedSpaceId={selectedSpaceId}
              homeSelected={homeSelected || directSelected}
              onOpenHome={openHome}
              onOpenSpace={openSpace}
              onManage={() => setManage(true)}
              requestClose={() => setAnchor(undefined)}
            />
          </FocusTrap>
        }
      />
      {manage && <ManageSpacesDialog order={order} requestClose={() => setManage(false)} />}
    </>
  );
}
