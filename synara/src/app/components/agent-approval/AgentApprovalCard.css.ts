import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';
import { criticalSurface, recessedWell } from '../../styles/Depth.css';

/**
 * A pending approval sits on the critical plane with a softened red hairline;
 * recessed command well + flat-crisp buttons keep high-stakes decisions calm
 * and immediately scannable.
 */
export const ApprovalCard = style([
  criticalSurface,
  {
    border: `${config.borderWidth.B300} solid color-mix(in srgb, ${color.Critical.Main} 42%, var(--synara-card-border, ${color.Surface.ContainerLine}))`,
    borderRadius: toRem(12),
    backgroundColor: `var(--synara-card-background, ${color.Surface.Container})`,
    overflow: 'hidden',
  },
]);

export const InboxApprovalCard = style({
  borderRadius: toRem(12),
  backgroundColor: `var(--synara-card-background, ${color.Surface.Container})`,
  overflow: 'hidden',
});

export const CommandWell = style([
  recessedWell,
  {
    maxWidth: toRem(720),
    maxHeight: toRem(220),
    overflow: 'auto',
    whiteSpace: 'pre-wrap',
    wordBreak: 'break-word',
    margin: 0,
    padding: config.space.S300,
    borderRadius: toRem(8),
    fontFamily: 'var(--font-mono)',
    fontSize: toRem(12),
    lineHeight: 1.48,
    color: 'var(--synara-content-heading)',
  },
]);

export const PromptTitle = style({
  fontWeight: config.fontWeight.W600,
  color: 'var(--synara-content-heading)',
});

/** Keeps Deny apart from the two approvals on the right. */
export const ActionSpacer = style({
  flexGrow: 1,
});

/** "Approve always" confirmation: a caution, not a failure, so Warning tone. */
export const ConfirmAlways = style({
  border: `${config.borderWidth.B300} solid ${color.Warning.ContainerLine}`,
  borderRadius: toRem(8),
  padding: config.space.S300,
  backgroundColor: color.Warning.Container,
  color: color.Warning.OnContainer,
});

export const MoreWays = style({
  display: 'flex',
  flexDirection: 'column',
  gap: config.space.S100,
});

export const MoreWaysSummary = style({
  cursor: 'pointer',
  listStyle: 'none',
  width: 'fit-content',
  selectors: {
    '&::-webkit-details-marker': { display: 'none' },
    '&:focus-visible': {
      outline: `${config.borderWidth.B500} solid ${color.Primary.Main}`,
      outlineOffset: 2,
      borderRadius: config.radii.R300,
    },
  },
});
