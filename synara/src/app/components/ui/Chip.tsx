import React, { type ReactNode } from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Chip.css';

export type { ChipVariants } from './Chip.css';

export type ChipProps = {
  before?: ReactNode;
  after?: ReactNode;
};

export const Chip = as<'button', ChipProps & css.ChipVariants>(
  (
    {
      as: AsChip = 'button',
      className,
      variant,
      fill,
      size,
      outlined,
      radii,
      before,
      after,
      children,
      ...props
    },
    ref
  ) => (
    <AsChip
      className={classNames(
        css.ChipRecipe({
          variant,
          fill,
          size,
          outlined,
          radii,
        }),
        className
      )}
      data-ui-before={before ? true : undefined}
      data-ui-after={after ? true : undefined}
      {...props}
      ref={ref}
    >
      {before}
      {children}
      {after}
    </AsChip>
  )
);
