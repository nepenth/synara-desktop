import { style } from '@vanilla-extract/css';
import { color, config, toRem } from '../../theme';
import { elevatedCard } from '../../styles/Depth.css';

/**
 * A question is a request for input, not a risk: it rests on the Whisper
 * elevated card plane, edged with a subtle primary hairline.
 */
export const QuestionCard = style([
  elevatedCard,
  {
    border: `${config.borderWidth.B300} solid color-mix(in srgb, ${color.Primary.Main} 35%, var(--synara-card-border, ${color.Surface.ContainerLine}))`,
    borderRadius: toRem(12),
    overflow: 'hidden',
  },
]);

export const QuestionText = style({
  fontWeight: config.fontWeight.W600,
  color: 'var(--synara-content-heading)',
  whiteSpace: 'pre-wrap',
  overflowWrap: 'anywhere',
});

export const RecommendedChoice = style({
  borderColor: `color-mix(in srgb, ${color.Primary.Main} 42%, var(--synara-card-border))`,
});

export const RecommendedBadge = style({
  display: 'inline-flex',
  alignItems: 'center',
  padding: `0 ${toRem(6)}`,
  height: toRem(18),
  borderRadius: config.radii.Pill,
  fontSize: toRem(11),
  fontWeight: config.fontWeight.W600,
  backgroundColor: color.Primary.Container,
  color: color.Primary.OnContainer,
});

/** Read-only choices on another requester's card. */
export const ChoiceList = style({
  margin: 0,
  paddingLeft: config.space.S500,
});

export const OtherRow = style({
  display: 'flex',
  gap: config.space.S200,
  alignItems: 'center',
});

export const ActionSpacer = style({
  flexGrow: 1,
});
