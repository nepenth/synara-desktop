import { style } from '@vanilla-extract/css';
import { DefaultReset, color, config, toRem } from '../../theme';

/**
 * The list column's frame: the title (space switcher) on top and the bottom
 * bar below. Type follows review-2: 15/600 pane title, 13 rows in menus, 11
 * bar labels; selected rows use Primary.Container with Primary.OnContainer at
 * 600 (wave 3).
 */

const focusRing = {
  outline: `${config.borderWidth.B600} solid ${color.Primary.Main}`,
  outlineOffset: `calc(-1 * ${config.borderWidth.B600})`,
};

/* ---------- Header: the switcher trigger ---------- */

export const SwitcherTrigger = style([
  DefaultReset,
  {
    flex: '0 1 auto',
    minWidth: 0,
    display: 'inline-flex',
    alignItems: 'center',
    gap: config.space.S100,
    height: toRem(32),
    padding: `0 ${config.space.S100}`,
    marginLeft: `calc(-1 * ${config.space.S100})`,
    border: 0,
    borderRadius: config.radii.R300,
    background: 'transparent',
    color: 'inherit',
    cursor: 'pointer',
    selectors: {
      '&:hover, &[aria-expanded=true]': {
        backgroundColor: color.Surface.ContainerHover,
      },
      '&:focus-visible': focusRing,
    },
  },
]);

/** The leading mark: Synara logo for Home, the space's avatar in a space. */
export const TriggerMark = style({
  // folds' avatar fallback is absolutely positioned: keep it in the mark.
  position: 'relative',
  flex: 'none',
  display: 'inline-flex',
  width: toRem(22),
  height: toRem(22),
  borderRadius: toRem(6),
  overflow: 'hidden',
  // With the trigger's gap, 8px between the mark and the title.
  marginRight: config.space.S100,
});

export const TriggerChevron = style({
  position: 'relative',
  flex: 'none',
  display: 'inline-flex',
  color: 'var(--synara-content-secondary)',
});

/** Another space has unread: a dot on the chevron (red for attention). */
export const TriggerDot = style({
  position: 'absolute',
  top: toRem(-3),
  right: toRem(-4),
  display: 'inline-flex',
  pointerEvents: 'none',
});

/** The rest of the header row drags the window, as the header itself does. */
export const HeaderDragSpace = style({
  // No minimum of its own: the gaps either side of it already drag, and the
  // title needs the width.
  flexGrow: 1,
  alignSelf: 'stretch',
  minWidth: 0,
});

/**
 * Full-width workspace switcher & pane-actions row rendered directly beneath
 * the 46px traffic-light top band on macOS windowed overlay mode so Home and
 * space names never crowd or truncate against the traffic lights.
 */
export const SubHeaderRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S100,
  height: toRem(40),
  minHeight: toRem(40),
  padding: `${config.space.S100} ${config.space.S200} 0 ${config.space.S300}`,
  flexShrink: 0,
  backgroundColor: color.Surface.Container,
});

export const SubHeaderSpacer = style({
  flexGrow: 1,
  minWidth: 0,
});

export const HeaderVoiceButton = style([
  DefaultReset,
  {
    position: 'relative',
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    width: toRem(32),
    height: toRem(32),
    border: 0,
    borderRadius: config.radii.R300,
    background: 'transparent',
    color: 'var(--synara-content-secondary)',
    cursor: 'pointer',
    flexShrink: 0,
    selectors: {
      '&:hover': {
        backgroundColor: color.Surface.ContainerHover,
        color: 'var(--synara-content-primary)',
      },
      '&:focus-visible': focusRing,
      '&[data-live="true"]': {
        backgroundColor: color.Primary.Container,
        color: color.Primary.OnContainer,
      },
    },
  },
]);

export const HeaderVoiceDot = style({
  position: 'absolute',
  top: toRem(5),
  right: toRem(5),
  width: toRem(7),
  height: toRem(7),
  borderRadius: '50%',
  backgroundColor: color.Primary.Main,
  boxShadow: `0 0 0 ${toRem(1.5)} ${color.Surface.Container}`,
  pointerEvents: 'none',
});

/* ---------- Switcher menu ---------- */

export const SwitcherMenu = style({
  width: toRem(288),
  maxWidth: 'calc(100vw - 16px)',
  display: 'flex',
  flexDirection: 'column',
  maxHeight: 'min(70vh, 560px)',
});

export const SwitcherFilter = style({
  padding: `${config.space.S200} ${config.space.S200} 0`,
});

export const SwitcherList = style([
  DefaultReset,
  {
    listStyle: 'none',
    margin: 0,
    padding: config.space.S100,
    overflowY: 'auto',
    minHeight: 0,
    flexShrink: 1,
  },
]);

export const SwitcherItem = style({
  position: 'relative',
  selectors: {
    '&[data-drop-above=true]::after, &[data-drop-below=true]::after': {
      content: '',
      position: 'absolute',
      left: config.space.S100,
      right: config.space.S100,
      height: config.borderWidth.B700,
      borderRadius: config.radii.Pill,
      backgroundColor: color.Primary.Main,
      pointerEvents: 'none',
    },
    '&[data-drop-above=true]::after': { top: toRem(-1) },
    '&[data-drop-below=true]::after': { bottom: toRem(-1) },
    '&[data-dragging=true]': { opacity: 0.5 },
  },
});

export const SwitcherRow = style([
  DefaultReset,
  {
    width: '100%',
    display: 'flex',
    alignItems: 'center',
    gap: config.space.S200,
    minHeight: toRem(36),
    padding: `0 ${config.space.S200}`,
    border: 0,
    borderRadius: config.radii.R300,
    background: 'transparent',
    color: 'var(--synara-content-primary)',
    fontSize: toRem(13),
    lineHeight: toRem(18),
    textAlign: 'start',
    cursor: 'pointer',
    selectors: {
      '&:hover, &:focus-visible': {
        backgroundColor: color.Surface.ContainerHover,
      },
      '&:focus-visible': focusRing,
      '&[aria-current=page]': {
        backgroundColor: color.Primary.Container,
        color: color.Primary.OnContainer,
        fontWeight: config.fontWeight.W600,
      },
      '&[data-depth="1"]': {
        paddingLeft: toRem(28),
      },
    },
  },
]);

/** Space rows leave room on the right for the hover options button. */
export const SwitcherRowWithOptions = style({
  paddingRight: toRem(36),
});

export const SwitcherRowName = style({
  flexGrow: 1,
  minWidth: 0,
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
});

export const SwitcherRowUnread = style({
  fontWeight: config.fontWeight.W600,
});

export const SwitcherAvatar = style({
  flex: 'none',
  width: toRem(24),
  height: toRem(24),
});

export const SwitcherFolderChevron = style({
  flex: 'none',
  display: 'inline-flex',
  color: 'var(--synara-content-secondary)',
  transition: 'transform 120ms ease-out',
  selectors: {
    '[aria-expanded=false] > &': {
      transform: 'rotate(-90deg)',
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
    },
  },
});

export const SwitcherOptions = style({
  position: 'absolute',
  top: '50%',
  right: config.space.S100,
  transform: 'translateY(-50%)',
  opacity: 0,
  selectors: {
    [`${SwitcherItem}:hover &, ${SwitcherItem}:focus-within &, &[aria-expanded=true]`]: {
      opacity: 1,
    },
  },
});

export const SwitcherSeparator = style({
  height: config.borderWidth.B300,
  margin: `${config.space.S100} ${config.space.S200}`,
  backgroundColor: color.Surface.ContainerLine,
});

export const SwitcherEmpty = style({
  padding: `${config.space.S200} ${config.space.S300}`,
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(13),
});

export const SwitcherError = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S200,
  margin: `0 ${config.space.S100}`,
  padding: config.space.S200,
  borderRadius: config.radii.R300,
  color: color.Critical.OnContainer,
  backgroundColor: color.Critical.Container,
  fontSize: toRem(13),
});

export const SwitcherFooter = style({
  borderTop: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
  padding: config.space.S100,
});

/* ---------- Bottom bar ---------- */

export const Bar = style([
  DefaultReset,
  {
    boxSizing: 'border-box',
    flexShrink: 0,
    display: 'flex',
    alignItems: 'stretch',
    gap: config.space.S100,
    // Matches the 64px footer band on the right (52px single-line composer +
    // 12px bottom strip) when the formatting toolbar is hidden. The 44px items
    // are centred in the band itself: 1px border + 9px above, 10px beneath.
    // Lined up with the composer's text instead (3px above, 16px beneath) they
    // read as pushed against the top edge.
    minHeight: toRem(64),
    padding: `${toRem(9)} ${config.space.S200} ${toRem(10)}`,
    borderTop: `${config.borderWidth.B300} solid ${color.Surface.ContainerLine}`,
    backgroundColor: color.Surface.Container,
  },
]);

export const BarItem = style([
  DefaultReset,
  {
    position: 'relative',
    flex: '1 1 0',
    minWidth: 0,
    display: 'flex',
    flexDirection: 'column',
    alignItems: 'center',
    justifyContent: 'center',
    gap: toRem(2),
    // A fixed height: an icon with its label (24 + 2 + 14) fits inside it, so
    // the bar is 64px with and without labels.
    height: toRem(44),
    padding: 0,
    border: 0,
    borderRadius: config.radii.R300,
    background: 'transparent',
    color: 'var(--synara-content-secondary)',
    cursor: 'pointer',
    selectors: {
      '&:hover': {
        backgroundColor: color.Surface.ContainerHover,
        color: 'var(--synara-content-primary)',
      },
      '&:focus-visible': focusRing,
      '&[aria-current=page]': {
        backgroundColor: `color-mix(in srgb, ${color.Primary.Main} 14%, transparent)`,
        color: color.Primary.Main,
      },
      '&[aria-expanded=true]': {
        backgroundColor: color.Surface.ContainerActive,
      },
    },
  },
]);

/** The icon (or avatar) with its badge pinned to the top-right corner. */
export const BarIcon = style({
  position: 'relative',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  width: toRem(24),
  height: toRem(24),
});

export const BarBadge = style({
  position: 'absolute',
  top: toRem(-4),
  left: '60%',
  display: 'inline-flex',
  pointerEvents: 'none',
  // Keeps the pill legible over the icon on any surface.
  borderRadius: config.radii.Pill,
  boxShadow: `0 0 0 ${toRem(2)} ${color.Surface.Container}`,
});

export const BarLabel = style({
  maxWidth: '100%',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
  fontSize: toRem(11),
  lineHeight: toRem(14),
  fontWeight: config.fontWeight.W500,
  selectors: {
    '[aria-current=page] > &': {
      fontWeight: config.fontWeight.W600,
    },
  },
});

/** The account avatar: 28px on its own, 24px above a label. */
export const BarAvatar = style({
  position: 'relative',
  display: 'inline-flex',
  // Wider than the 24px icon slot it is centred in.
  flexShrink: 0,
  width: toRem(28),
  height: toRem(28),
  selectors: {
    '[data-bar-labels="true"] &': {
      width: toRem(24),
      height: toRem(24),
    },
  },
});

/**
 * The user's own presence, on the avatar's bottom-right corner. The same dot
 * as a direct message's, plus Away; "Appear offline" is a hollow ring.
 */
export const PresenceDot = style({
  position: 'absolute',
  right: toRem(-3),
  bottom: toRem(-3),
  boxSizing: 'border-box',
  width: toRem(10),
  height: toRem(10),
  borderRadius: config.radii.Pill,
  boxShadow: `0 0 0 ${toRem(2)} ${color.Surface.Container}`,
  pointerEvents: 'none',
  selectors: {
    '&[data-presence=online]': {
      backgroundColor: color.Success.Main,
    },
    '&[data-presence=unavailable]': {
      backgroundColor: color.Warning.Main,
    },
    '&[data-presence=offline]': {
      backgroundColor: color.Surface.Container,
      border: `${toRem(2)} solid var(--synara-content-tertiary)`,
    },
  },
});

/* ---------- Account menu ---------- */

export const AccountMenu = style({
  width: `min(${toRem(288)}, calc(100vw - ${toRem(16)}))`,
  maxHeight: `calc(100vh - ${toRem(16)})`,
  overflowY: 'auto',
});

export const AccountMenuHeader = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S300,
  padding: `${config.space.S200} ${config.space.S200} ${config.space.S100}`,
  minWidth: 0,
});

export const AccountMenuAvatar = style({
  position: 'relative',
  display: 'inline-flex',
  flexShrink: 0,
  width: toRem(36),
  height: toRem(36),
});

export const AccountMenuIdentity = style({
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
});

export const AccountMenuSecondary = style({
  color: 'var(--synara-content-secondary)',
});

/** The dot in a presence row; same colours as `PresenceDot`, no ring. */
export const AccountMenuPresenceMark = style([
  PresenceDot,
  {
    position: 'static',
    flexShrink: 0,
    boxShadow: 'none',
    selectors: {
      '&[data-presence=offline]': {
        backgroundColor: 'transparent',
      },
    },
  },
]);

export const AccountMenuStatusForm = style({
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S200,
  padding: `${config.space.S100} ${config.space.S100} ${config.space.S200}`,
});

/* ---------- Manage spaces ---------- */

export const ManageList = style([
  DefaultReset,
  {
    listStyle: 'none',
    margin: 0,
    padding: 0,
    display: 'flex',
    flexDirection: 'column',
    gap: config.space.S100,
  },
]);

export const ManageRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S200,
  minHeight: toRem(36),
  padding: `0 ${config.space.S100}`,
  borderRadius: config.radii.R300,
  fontSize: toRem(13),
  selectors: {
    '&[data-depth="1"]': {
      paddingLeft: toRem(28),
    },
    '&:hover, &:focus-within': {
      backgroundColor: color.Surface.ContainerHover,
    },
  },
});

export const ManageSelect = style({
  height: toRem(36),
  padding: `0 ${config.space.S300}`,
  borderRadius: 'var(--synara-radius-md, 8px)',
  border: `${config.borderWidth.B300} solid var(--synara-control-outline, ${color.Background.ContainerLine})`,
  backgroundColor: 'var(--synara-control-field-bg, var(--synara-well-background))',
  color: 'var(--synara-content-heading)',
  fontSize: toRem(13),
  selectors: {
    '&:hover:not(:disabled)': {
      borderColor: 'var(--synara-control-outline-hover, var(--synara-control-outline))',
    },
    '&:focus-visible': focusRing,
  },
});

export const ManageFolder = style({
  backgroundColor: color.SurfaceVariant.Container,
});
