import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';

/**
 * Compact Linux floating window controls docked at the trailing edge of the
 * unified 46px header row, separated from page tools by a hairline divider.
 */
export const ControlsCluster = style({
  display: 'inline-flex',
  alignItems: 'center',
  gap: toRem(2),
  flexShrink: 0,
  marginLeft: config.space.S200,
  paddingLeft: config.space.S200,
  borderLeft: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  userSelect: 'none',
});

/** Transparent top drag strip used only on non-client routes (Auth / Login) on Linux Floating. */
export const AuthStrip = style({
  position: 'fixed',
  top: 0,
  left: 0,
  right: 0,
  height: toRem(46),
  padding: `0 ${config.space.S300}`,
  display: 'flex',
  alignItems: 'center',
  zIndex: 40,
  pointerEvents: 'none',
  userSelect: 'none',
});

export const AuthDragRegion = style({
  flexGrow: 1,
  minWidth: 0,
  height: '100%',
  pointerEvents: 'auto',
});

export const AuthControlsWrap = style({
  pointerEvents: 'auto',
});
