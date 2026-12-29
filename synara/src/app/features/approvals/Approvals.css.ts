import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';
import { raisedShadow } from '../../styles/Depth.css';

export const Content = style({
  width: '100%',
  maxWidth: toRem(1000),
  margin: '0 auto',
  padding: config.space.S500,
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S500,
  minWidth: 0,
  '@media': { '(max-width: 600px)': { padding: config.space.S400 } },
});
export const Toolbar = style({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: config.space.S300,
});
/** The search field grows to fill the toolbar beside the filters. */
export const Search = style({
  minWidth: toRem(160),
  flex: 1,
});
export const List = style({
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S400,
});
export const Card = style({
  border: `1px solid var(--synara-card-border, ${color.Surface.ContainerLine})`,
  borderRadius: toRem(12),
  backgroundColor: `var(--synara-card-background, ${color.Surface.Container})`,
  boxShadow: raisedShadow,
  overflow: 'hidden',
  '@media': {
    '(prefers-contrast: more)': { boxShadow: 'none', borderColor: color.Surface.OnContainer },
  },
});
export const CardHeader = style({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: config.space.S300,
  padding: `${config.space.S300} ${config.space.S400}`,
  borderBottom: `1px solid var(--synara-well-border, ${color.Surface.ContainerLine})`,
});
export const Empty = style({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: config.space.S300,
  textAlign: 'center',
  padding: `${config.space.S700} ${config.space.S400}`,
  border: `1px solid var(--synara-well-border, ${color.Surface.ContainerLine})`,
  borderRadius: toRem(12),
  backgroundColor: `var(--synara-well-background, ${color.Surface.Container})`,
});
export const Notice = style({
  padding: config.space.S300,
  border: `1px solid ${color.Surface.ContainerLine}`,
  borderRadius: config.radii.R400,
  backgroundColor: color.SurfaceVariant.Container,
});
export const Status = style({
  fontVariantNumeric: 'tabular-nums',
  whiteSpace: 'nowrap',
});
export const Sender = style({
  fontWeight: config.fontWeight.W600,
  minWidth: 0,
});
