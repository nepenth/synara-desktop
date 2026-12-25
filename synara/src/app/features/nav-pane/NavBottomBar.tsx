import classNames from 'classnames';
import React, {
  KeyboardEventHandler,
  MouseEventHandler,
  ReactNode,
  RefCallback,
  forwardRef,
  useEffect,
  useRef,
  useState,
} from 'react';
import { useMatch } from 'react-router-dom';
import {
  Badge,
  Box,
  Icon,
  IconSrc,
  Icons,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Text,
  Tooltip,
  TooltipProvider,
  config,
  toRem,
} from 'folds';
import { useAtomValue } from 'jotai';
import FocusTrap from '../../components/FocusTrap';
import { UnreadBadge } from '../../components/unread-badge';
import { UserAvatar } from '../../components/user-avatar';
import { usePageNavWidth } from '../../components/page';
import { verificationSettingsLocation } from '../settings/settingsPages';
import {
  appSettingsJustClosed,
  useAppSettingsOpen,
  useToggleAppSettings,
} from '../../state/appSettings';
import { useNativeNavigationScope } from '../../state/hooks/navigationUnread';
import { useHomeSelected } from '../../hooks/router/useHomeSelected';
import { useDirectSelected } from '../../hooks/router/useDirectSelected';
import { useInboxSelected } from '../../hooks/router/useInbox';
import { useMarkRoomsAsRead } from '../../hooks/useMarkRoomsAsRead';
import { allInvitesAtom } from '../../state/room-list/inviteList';
import { laterContentAtom } from '../../state/laterList';
import { getLaterDueSummary } from '../../utils/later';
import { useApprovalInboxSummary } from '../approvals/ApprovalInboxProvider';
import { APPROVALS_PATH } from '../../pages/paths';
import { useNavigateToApprovals } from '../../hooks/useNavigateToApprovals';
import { useCrossSigning } from '../../hooks/useCrossSigning';
import { canOfferNativeDeviceVerification } from '../cross-signing/nativeCrossSigning';
import { useDeviceList, useSplitCurrentDevice } from '../../hooks/useDeviceList';
import { nativeDeviceIsNotVerified } from '../settings/devices/nativeDevices';
import { useUserProfile } from '../../hooks/useUserProfile';
import { useMediaAuthentication } from '../../hooks/useMediaAuthentication';
import { resolveMatrixThumbnailUrl } from '../../matrix/media';
import { getSafeMyUserId } from '../../state/nativeIdentity';
import { getMxIdLocalPart } from '../../utils/matrix';
import { nameInitials } from '../../utils/common';
import { stopPropagation } from '../../utils/keyboard';
import { isLinuxOS, isMacOS } from '../../utils/user-agent';
import { type AppShortcutAction, appShortcutHint } from '../desktop-keyboard/appShortcuts';
import {
  BarBadge,
  accountBarState,
  activityBarBadge,
  approvalsBarState,
  barShowsLabels,
  homeBarBadge,
} from './navBarBadges';
import { useNavPaneNavigation } from './useNavPaneNavigation';
import {
  OWN_PRESENCE_OPTIONS,
  formatUserStatus,
  useOwnPresence,
} from '../matrix-presence/ownPresence';
import { AccountMenu, OwnPresenceDot } from './AccountMenu';
import {
  openGeneralLiveVoice,
  useIsLiveVoiceConfigured,
  useLiveVoiceSnapshot,
} from '../room/LiveVoiceController';
import { LiveVoiceWaveformGlyph } from '../room/LiveVoiceBar';
import * as depthCss from '../../styles/Depth.css';
import * as css from './NavPane.css';

const menuTrapOptions = (close: () => void) => ({
  initialFocus: false as const,
  onDeactivate: close,
  clickOutsideDeactivates: true,
  isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
  isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
  escapeDeactivates: stopPropagation,
});

/** A place's key from the shortcut registry (⌃1 on macOS, Alt+1 elsewhere). */
const placeShortcut = (id: AppShortcutAction) =>
  appShortcutHint(id, { macOS: isMacOS(), linux: isLinuxOS() });

/** The badge on an item's icon; hidden from assistive tech, the item's name says it. */
function BarBadgeView({ badge, title }: { badge: BarBadge; title?: string }) {
  if (badge.kind === 'none') return null;
  return (
    <span className={css.BarBadge} aria-hidden="true" title={title || undefined}>
      {badge.kind === 'status' ? (
        <Badge variant={badge.tone} size="400" fill="Solid" radii="Pill" outlined={false}>
          <Text as="span" size="L400">
            {badge.text}
          </Text>
        </Badge>
      ) : (
        <UnreadBadge
          highlight={badge.kind === 'count' && badge.highlight}
          count={badge.kind === 'count' ? badge.count : 0}
        />
      )}
    </span>
  );
}

type BarItemProps = {
  /** Visible label (wide column) and tooltip. */
  label: string;
  /** Accessible name; defaults to `label`. Starts with the label (label in name). */
  name?: string;
  tooltip?: string;
  /** The item's app shortcut: shown in the tooltip and announced. */
  shortcut?: { label: string; ariaKeyShortcuts: string };
  icon: ReactNode;
  badge: BarBadge;
  badgeTitle?: string;
  selected?: boolean;
  showLabel: boolean;
  onClick: MouseEventHandler<HTMLButtonElement>;
  onContextMenu?: MouseEventHandler<HTMLButtonElement>;
  onKeyDown?: KeyboardEventHandler<HTMLButtonElement>;
  'aria-keyshortcuts'?: string;
  'aria-haspopup'?: 'menu' | 'dialog';
  'aria-expanded'?: boolean;
  testId: string;
};

export const BarItem = forwardRef<HTMLButtonElement, BarItemProps>(
  (
    {
      label,
      name,
      tooltip,
      shortcut,
      icon,
      badge,
      badgeTitle,
      selected,
      showLabel,
      onClick,
      onContextMenu,
      testId,
      ...aria
    },
    ref
  ) => {
    const assignRef =
      (triggerRef: RefCallback<HTMLElement | SVGElement>) => (el: HTMLButtonElement | null) => {
        triggerRef(el);
        if (typeof ref === 'function') ref(el);
        else if (ref) ref.current = el;
      };
    const baseTip = tooltip ?? (showLabel && !shortcut ? undefined : label);
    const tip = baseTip && shortcut ? `${baseTip} (${shortcut.label})` : baseTip;
    const ariaKeyShortcuts =
      [shortcut?.ariaKeyShortcuts, aria['aria-keyshortcuts']].filter(Boolean).join(' ') ||
      undefined;
    const render = (triggerRef: RefCallback<HTMLElement | SVGElement>) => (
      <button
        ref={assignRef(triggerRef)}
        type="button"
        className={classNames(css.BarItem, depthCss.quietInteractiveSurface)}
        aria-label={name ?? label}
        aria-current={selected ? 'page' : undefined}
        data-testid={testId}
        onClick={onClick}
        onContextMenu={onContextMenu}
        {...aria}
        aria-keyshortcuts={ariaKeyShortcuts}
      >
        <span className={css.BarIcon}>
          {icon}
          <BarBadgeView badge={badge} title={badgeTitle} />
        </span>
        {showLabel && <span className={css.BarLabel}>{label}</span>}
      </button>
    );
    if (!tip) return render(() => undefined);
    return (
      <TooltipProvider
        delay={400}
        position="Top"
        tooltip={
          <Tooltip style={{ maxWidth: toRem(280) }}>
            <Text size="T300">{tip}</Text>
          </Tooltip>
        }
      >
        {render}
      </TooltipProvider>
    );
  }
);

/** 24px on its own, 20px above a label. */
const barIcon = (src: IconSrc, filled: boolean, showLabel: boolean) => (
  <Icon size={showLabel ? '200' : '400'} src={src} filled={filled} />
);

type HomeMenuProps = { requestClose: () => void };
const HomeMenu = forwardRef<HTMLDivElement, HomeMenuProps>(({ requestClose }, ref) => {
  // One Home list of rooms and DMs (NAV-12): mark both read.
  const { roomIds, unread } = useNativeNavigationScope('merged');
  const { markRead, markingRead, markReadError } = useMarkRoomsAsRead();

  const handleMarkAsRead = async () => {
    if (!unread || markingRead) return;
    if (await markRead(roomIds)) requestClose();
  };

  return (
    <Menu ref={ref} aria-label="Home options" style={{ maxWidth: toRem(200), width: '100vw' }}>
      <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
        <MenuItem
          variant="Surface"
          fill="None"
          onClick={handleMarkAsRead}
          size="300"
          after={<Icon size="100" src={Icons.CheckTwice} />}
          radii="300"
          aria-disabled={!unread}
        >
          <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
            Mark as read
          </Text>
        </MenuItem>
        {markReadError && (
          <Text as="p" size="T200" role="alert" style={{ paddingInline: config.space.S200 }}>
            {markReadError}
          </Text>
        )}
      </Box>
    </Menu>
  );
});

/** Home: the one list of rooms and DMs. Right-click (or Shift+F10) marks it all read. */
export function HomeBarItem({ showLabel }: { showLabel: boolean }) {
  const { openHome } = useNavPaneNavigation();
  const { unread, attention } = useNativeNavigationScope('merged');
  // The Home list also hosts `/direct/` routes; Home stays current there.
  const homeSelected = useHomeSelected();
  const directSelected = useDirectSelected();
  const selected = homeSelected || directSelected;
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  const badge = homeBarBadge(!!unread, attention);

  const openMenu = (target: HTMLElement) => {
    const rect = target.getBoundingClientRect();
    setMenuAnchor((current) => (current ? undefined : rect));
  };

  return (
    <>
      <BarItem
        label="Home"
        name={`Home${
          badge.kind === 'count'
            ? `, ${badge.count} ${badge.count === 1 ? 'mention or direct message' : 'mentions and direct messages'}`
            : badge.kind === 'dot'
              ? ', unread messages'
              : ''
        }`}
        icon={barIcon(Icons.Home, selected, showLabel)}
        badge={badge}
        selected={selected}
        showLabel={showLabel}
        shortcut={placeShortcut('go-home')}
        testId="nav-bar-home"
        onClick={openHome}
        onContextMenu={(evt) => {
          evt.preventDefault();
          openMenu(evt.currentTarget);
        }}
        aria-keyshortcuts="Shift+F10"
        onKeyDown={(evt) => {
          if (evt.key === 'ContextMenu' || (evt.key === 'F10' && evt.shiftKey)) {
            evt.preventDefault();
            openMenu(evt.currentTarget);
          }
        }}
      />
      {menuAnchor && (
        <PopOut
          anchor={menuAnchor}
          position="Top"
          align="Start"
          content={
            <FocusTrap focusTrapOptions={menuTrapOptions(() => setMenuAnchor(undefined))}>
              <HomeMenu requestClose={() => setMenuAnchor(undefined)} />
            </FocusTrap>
          }
        />
      )}
    </>
  );
}

/** Activity: invites and Later; opens the last Activity page, else what is waiting. */
export function ActivityBarItem({ showLabel }: { showLabel: boolean }) {
  const { openActivity } = useNavPaneNavigation();
  const selected = useInboxSelected();
  const inviteCount = useAtomValue(allInvitesAtom).length;
  const later = getLaterDueSummary(useAtomValue(laterContentAtom));
  const badge = activityBarBadge(inviteCount, later);
  const parts = [
    inviteCount > 0 ? `${inviteCount} ${inviteCount === 1 ? 'invite' : 'invites'}` : '',
    later.active > 0 ? `${later.active} in Later` : '',
  ].filter(Boolean);

  return (
    <BarItem
      label="Activity"
      name={`Activity${parts.length ? `, ${parts.join(', ')}` : ''}`}
      icon={barIcon(Icons.Inbox, selected, showLabel)}
      badge={badge}
      selected={selected}
      showLabel={showLabel}
      shortcut={placeShortcut('go-activity')}
      testId="nav-bar-activity"
      onClick={() => openActivity(inviteCount, later.active)}
    />
  );
}

/** Approvals: pending agent approvals and how complete that count is. */
export function ApprovalsBarItem({ showLabel }: { showLabel: boolean }) {
  const navigateToApprovals = useNavigateToApprovals();
  const selected = Boolean(useMatch({ path: APPROVALS_PATH, end: false }));
  const { label, coverageDescription, badge } = approvalsBarState(useApprovalInboxSummary());
  return (
    <BarItem
      label="Approvals"
      name={label}
      tooltip={label}
      icon={barIcon(Icons.Shield, selected, showLabel)}
      badge={badge}
      badgeTitle={coverageDescription}
      selected={selected}
      showLabel={showLabel}
      shortcut={placeShortcut('go-approvals')}
      testId="nav-bar-approvals"
      onClick={navigateToApprovals}
    />
  );
}

function AccountBarItemView({
  showLabel,
  ownUnverified,
  otherUnverifiedCount,
  canOffer,
}: {
  showLabel: boolean;
  ownUnverified: boolean;
  otherUnverifiedCount: number;
  canOffer: boolean;
}) {
  const useAuthentication = useMediaAuthentication();
  const userId = getSafeMyUserId();
  const profile = useUserProfile(userId);
  const own = useOwnPresence(userId);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const settingsOpen = useAppSettingsOpen();
  const toggleSettings = useToggleAppSettings();
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  const { label, badge, verify } = accountBarState(canOffer, ownUnverified, otherUnverifiedCount);

  const displayName = profile.displayName ?? getMxIdLocalPart(userId) ?? userId;
  const avatarUrl = profile.avatarUrl
    ? resolveMatrixThumbnailUrl(profile.avatarUrl, 96, { useAuthentication })
    : undefined;
  const avatar = (
    <UserAvatar
      userId={userId}
      src={avatarUrl}
      renderFallback={() => (
        <Text as="span" size="T200">
          {nameInitials(displayName)}
        </Text>
      )}
    />
  );
  const presenceLabel = OWN_PRESENCE_OPTIONS.find(({ state }) => state === own.presence)?.label;
  const statusLabel = formatUserStatus(own.status);
  const returnFocus = () => triggerRef.current?.focus();
  const openSettings = () =>
    // An unverified session opens where it is fixed; otherwise the last page.
    toggleSettings(verify ? verificationSettingsLocation(verify) : undefined, { returnFocus });

  const toggleMenu = () => {
    const rect = triggerRef.current?.getBoundingClientRect();
    setMenuAnchor((current) => (current || !rect ? undefined : rect));
  };

  return (
    <>
      <BarItem
        ref={triggerRef}
        label="Account"
        name={[label, verify ? undefined : presenceLabel].filter(Boolean).join(', ')}
        tooltip={[displayName, userId, presenceLabel, statusLabel].filter(Boolean).join(' · ')}
        icon={
          <span className={css.BarAvatar}>
            {avatar}
            <OwnPresenceDot presence={own.presence} />
          </span>
        }
        badge={badge}
        selected={false}
        showLabel={showLabel}
        testId="nav-bar-account"
        aria-haspopup="dialog"
        aria-expanded={settingsOpen || !!menuAnchor}
        aria-keyshortcuts="Shift+F10"
        onClick={() => {
          // Open Settings closes on this press; a session to verify opens
          // Settings where that is fixed. Otherwise the account menu.
          if (settingsOpen || verify) {
            setMenuAnchor(undefined);
            openSettings();
            return;
          }
          // The press that just closed Settings from outside it lands here too.
          if (appSettingsJustClosed()) return;
          toggleMenu();
        }}
        // The menu stays reachable while the avatar leads to verification.
        onContextMenu={(evt) => {
          evt.preventDefault();
          toggleMenu();
        }}
        onKeyDown={(evt) => {
          if (evt.key === 'ContextMenu' || (evt.key === 'F10' && evt.shiftKey)) {
            evt.preventDefault();
            toggleMenu();
          }
        }}
      />
      {menuAnchor && (
        <PopOut
          anchor={menuAnchor}
          position="Top"
          align="Start"
          offset={8}
          content={
            <FocusTrap focusTrapOptions={menuTrapOptions(() => setMenuAnchor(undefined))}>
              <AccountMenu
                userId={userId}
                displayName={displayName}
                avatar={avatar}
                settingsShortcut={placeShortcut('go-settings')?.label}
                onOpenSettings={() => toggleSettings(undefined, { returnFocus })}
                requestClose={() => setMenuAnchor(undefined)}
              />
            </FocusTrap>
          }
        />
      )}
    </>
  );
}

type DeviceVerificationState = { ownUnverified: boolean; otherUnverifiedCount: number };

/** Reads the device list (only mounted once verification can be offered, as on the rail). */
function DeviceVerificationProbe({
  onChange,
}: {
  onChange: (state: DeviceVerificationState) => void;
}) {
  const [deviceSnapshot] = useDeviceList();
  const [, otherDevices] = useSplitCurrentDevice(deviceSnapshot?.devices);
  const ownUnverified = deviceSnapshot?.ownVerification === 'unverified';
  const otherUnverifiedCount = otherDevices?.filter(nativeDeviceIsNotVerified).length ?? 0;
  useEffect(() => {
    onChange({ ownUnverified, otherUnverifiedCount });
  }, [onChange, ownUnverified, otherUnverifiedCount]);
  return null;
}

/**
 * The account avatar opens the account menu: who is signed in, status,
 * presence and Settings. Its dot is the user's own presence. With this
 * session unverified, or other sessions to review, it carries a badge and
 * opens Settings where that is fixed (Security & recovery or Sessions); the
 * menu is then on right-click and Shift+F10. While Settings is open, a press
 * closes it. It only reads the device list once cross-signing can offer
 * verification.
 */
export function AccountBarItem({ showLabel }: { showLabel: boolean }) {
  const crossSigning = useCrossSigning();
  const canOffer = canOfferNativeDeviceVerification(crossSigning.nativeStatus);
  const [devices, setDevices] = useState<DeviceVerificationState>({
    ownUnverified: false,
    otherUnverifiedCount: 0,
  });
  return (
    <>
      {canOffer && <DeviceVerificationProbe onChange={setDevices} />}
      <AccountBarItemView
        showLabel={showLabel}
        canOffer={canOffer}
        ownUnverified={canOffer && devices.ownUnverified}
        otherUnverifiedCount={canOffer ? devices.otherUnverifiedCount : 0}
      />
    </>
  );
}

function VoiceBarItem({ showLabel }: { showLabel: boolean }) {
  const configured = useIsLiveVoiceConfigured();
  const { status } = useLiveVoiceSnapshot();
  const isGeneralLive =
    (status?.state === 'live' || status?.state === 'connecting') &&
    status.activeMode === 'general' &&
    !status.activeRoomId;
  if (!configured && !isGeneralLive) return null;
  return (
    <BarItem
      label="Voice"
      tooltip={isGeneralLive ? 'Open active Omni Voice conversation' : 'Start direct Omni Voice'}
      icon={
        <span style={{ color: isGeneralLive ? '#22d3ee' : undefined, display: 'inline-flex' }}>
          <LiveVoiceWaveformGlyph size={showLabel ? 20 : 22} />
        </span>
      }
      badge={isGeneralLive ? { kind: 'status', tone: 'Success', text: 'Live' } : { kind: 'none' }}
      selected={isGeneralLive}
      showLabel={showLabel}
      aria-haspopup="dialog"
      onClick={() => openGeneralLiveVoice()}
      testId="nav-bottom-bar-voice"
    />
  );
}

/**
 * The list column's bottom bar (N2): Home, Activity, Approvals and the
 * account. 24px icons with tooltips; 20px icons above text labels once the
 * column is wider than 300px (and on Mobile, where it fills the window).
 */
export function NavBottomBar({ navWidth }: { navWidth?: number }) {
  const columnWidth = usePageNavWidth();
  // The shell's bar (NavBottomBarSlot) passes its column's width; a bar
  // rendered inside a PageNav (fixtures) reads it from there.
  const showLabel = barShowsLabels(navWidth ?? columnWidth);
  return (
    <nav
      className={css.Bar}
      aria-label="Main"
      data-testid="nav-bottom-bar"
      data-bar-labels={showLabel ? 'true' : undefined}
    >
      <HomeBarItem showLabel={showLabel} />
      <ActivityBarItem showLabel={showLabel} />
      <ApprovalsBarItem showLabel={showLabel} />
      <VoiceBarItem showLabel={showLabel} />
      <AccountBarItem showLabel={showLabel} />
    </nav>
  );
}
