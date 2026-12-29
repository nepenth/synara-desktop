import React from 'react';
import { Text } from 'folds';
import { liveCallChipLabel } from '../matrix-rtc/liveCallChrome';
import { Badge } from '../../components/ui';

type LiveCallChipProps = {
  participantCount: number;
};

export function LiveCallChip({ participantCount }: LiveCallChipProps) {
  return (
    <Badge
      size="300"
      variant="Success"
      fill="Soft"
      radii="Pill"
      outlined
      data-testid="live-call-chip"
    >
      <Text size="T200">{liveCallChipLabel(participantCount)}</Text>
    </Badge>
  );
}

export { liveCallChipLabel };
