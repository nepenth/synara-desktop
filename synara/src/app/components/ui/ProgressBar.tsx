import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './ProgressBar.css';

export type { ProgressBarVariants } from './ProgressBar.css';

export type ProgressBarProps = {
  value: number;
  min?: number;
  max?: number;
};

const clampPercent = (min: number, max: number, value: number): number => {
  if (!Number.isFinite(max) || !Number.isFinite(min) || max <= min) return 0;
  const clamped = Math.min(Math.max(value, min), max);
  return ((clamped - min) / (max - min)) * 100;
};

export const ProgressBar = as<'span', ProgressBarProps & css.ProgressBarVariants>(
  (
    {
      as: AsProgressBar = 'span',
      className,
      variant,
      size,
      fill,
      radii,
      outlined,
      value,
      min = 0,
      max,
      ...props
    },
    ref
  ) => (
    <AsProgressBar
      className={classNames(
        css.ProgressBarRecipe({ variant, size, fill, radii, outlined }),
        className
      )}
      role="progressbar"
      aria-valuenow={value}
      aria-valuemin={min}
      aria-valuemax={max}
      {...props}
      ref={ref}
    >
      {typeof max === 'number' ? (
        <span
          className={css.ProgressBarFill}
          style={{ width: `${clampPercent(min, max, value)}%` }}
        />
      ) : (
        <span className={css.ProgressBarPacket} />
      )}
    </AsProgressBar>
  )
);
