import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';

export const RoomChannelGlyph = style({
  color: 'var(--synara-content-secondary)',
  fontSize: toRem(22),
  fontWeight: 500,
  lineHeight: 1,
});

/** A DM's peer in the `#` slot, at the glyph's size. */
export const RoomPersonGlyph = style({
  width: toRem(22),
  height: toRem(22),
  fontSize: toRem(13),
});

export const RoomTitle = style({
  color: 'var(--synara-content-heading)',
  fontWeight: 700,
  letterSpacing: '-0.01em',
});

export const HeaderTopic = style({
  ':hover': {
    cursor: 'pointer',
    opacity: config.opacity.P500,
    textDecoration: 'underline',
  },
});

const TOOL_MOTION = '160ms cubic-bezier(0.2, 0, 0, 1)';

/**
 * One header tool. Every tool stays mounted; a hidden one (unpinned, or no
 * room for it) is collapsed to nothing, so pinning, unpinning and resizing
 * slide the buttons instead of jumping. The 3px of padding, taken back by the
 * margin, keeps a button's focus ring inside the clipping box.
 */
export const HeaderTool = style({
  display: 'inline-flex',
  flexShrink: 0,
  overflow: 'hidden',
  boxSizing: 'content-box',
  width: toRem(40),
  padding: toRem(3),
  margin: toRem(-3),
  opacity: 1,
  transition: `width ${TOOL_MOTION}, padding ${TOOL_MOTION}, margin ${TOOL_MOTION}, opacity ${TOOL_MOTION}, visibility 0s`,
  selectors: {
    '&[data-shown="false"]': {
      width: 0,
      paddingLeft: 0,
      paddingRight: 0,
      marginLeft: 0,
      marginRight: 0,
      opacity: 0,
      // Out of the tab order and the accessibility tree once collapsed.
      visibility: 'hidden',
      transition: `width ${TOOL_MOTION}, padding ${TOOL_MOTION}, margin ${TOOL_MOTION}, opacity ${TOOL_MOTION}, visibility 0s linear 160ms`,
    },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      transition: 'none',
      selectors: {
        '&[data-shown="false"]': {
          transition: 'none',
        },
      },
    },
  },
});

/** More options, with a dot while a tool that is not in the header is open. */
export const HeaderMore = style({
  position: 'relative',
  display: 'inline-flex',
});

export const HeaderMoreDot = style({
  position: 'absolute',
  top: toRem(7),
  right: toRem(7),
  width: toRem(8),
  height: toRem(8),
  borderRadius: config.radii.Pill,
  backgroundColor: color.Primary.Main,
  boxShadow: `0 0 0 ${toRem(2)} ${color.SurfaceVariant.Container}`,
  pointerEvents: 'none',
});

/** A tool's row in More options: the tool, then its pin. */
export const MenuToolRow = style({
  display: 'flex',
  alignItems: 'center',
  gap: config.space.S100,
  minWidth: 0,
});

export const MenuToolPin = style({
  flexShrink: 0,
  color: 'var(--synara-content-tertiary)',
  selectors: {
    '&[aria-pressed="true"]': {
      color: color.Primary.Main,
    },
  },
});
