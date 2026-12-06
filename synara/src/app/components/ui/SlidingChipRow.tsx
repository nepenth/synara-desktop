import React, { ReactNode } from 'react';
import classNames from 'classnames';
import { Box } from 'folds';
import { SelectionIndicator } from './slidingSelection.css';
import { useSlidingSelection } from './slidingSelection';
import * as css from './SlidingChipRow.css';

/**
 * A row of folds `Chip`s of which one is chosen (`role="radio"` with
 * `aria-checked`, or `aria-pressed`). The chosen chip's fill slides to the
 * chip that is picked next instead of jumping. Give the chosen chip
 * `variant="Success"` and `outlined` as before: until the row has been
 * measured the chip draws that look itself.
 */
export function SlidingChipRow<T extends string>({
  value,
  label,
  className,
  children,
}: {
  /** The chosen chip's value: the selection slides when it changes. */
  value: T;
  label: string;
  className?: string;
  children: ReactNode;
}) {
  const { trackRef, active, indicatorProps } = useSlidingSelection<HTMLDivElement, T>(value);
  return (
    <Box
      ref={trackRef}
      className={classNames(css.Row, className)}
      gap="100"
      wrap="Wrap"
      role="radiogroup"
      aria-label={label}
      data-sliding={active}
    >
      <span className={classNames(SelectionIndicator, css.Selection)} {...indicatorProps} />
      {children}
    </Box>
  );
}
