import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../../theme';

export const Controls = style({
  padding: `${config.space.S300} ${config.space.S400}`,
});

export const List = style({
  padding: `${config.space.S200} ${config.space.S200} ${config.space.S400}`,
});

export const Row = style({
  padding: `${config.space.S200} ${config.space.S300}`,
  borderRadius: config.radii.R400,
  minWidth: 0,
  selectors: {
    '&:hover, &:focus-within': {
      backgroundColor: color.SurfaceVariant.Container,
    },
  },
});

export const LinkLine = style({
  minWidth: 0,
});

export const Link = style({
  display: 'block',
  minWidth: 0,
  flexGrow: 1,
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
  color: 'inherit',
  textDecoration: 'none',
  lineHeight: toRem(20),
  selectors: {
    '&:hover, &:focus-visible': {
      textDecoration: 'underline',
    },
  },
});

export const LinkHost = style({
  fontWeight: config.fontWeight.W600,
  color: color.Primary.Main,
});

export const LinkRest = style({
  color: 'var(--synara-content-secondary)',
});

export const Context = style({
  display: '-webkit-box',
  WebkitLineClamp: 3,
  WebkitBoxOrient: 'vertical',
  overflow: 'hidden',
  overflowWrap: 'anywhere',
  color: 'var(--synara-content-secondary)',
});

export const Status = style({
  padding: `${config.space.S300} ${config.space.S300}`,
  color: 'var(--synara-content-secondary)',
});

export const Attachment = style({
  minWidth: 0,
});

export const Preview = style({
  flexShrink: 0,
  width: toRem(48),
  height: toRem(48),
  borderRadius: config.radii.R300,
  overflow: 'hidden',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  backgroundColor: color.SurfaceVariant.Container,
  border: `${config.borderWidth.B300} solid ${color.SurfaceVariant.ContainerLine}`,
  color: 'var(--synara-content-secondary)',
});

export const PreviewImage = style({
  width: '100%',
  height: '100%',
  objectFit: 'cover',
  display: 'block',
});

export const Meta = style({
  color: 'var(--synara-content-secondary)',
});

export const KindCount = style({
  color: 'var(--synara-content-secondary)',
  fontVariantNumeric: 'tabular-nums',
});
