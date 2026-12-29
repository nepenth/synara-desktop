import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Badge.css';

export type { BadgeVariants } from './Badge.css';

export const Badge = as<'span', css.BadgeVariants>(
  ({ as: AsBadge = 'span', className, size, variant, fill, radii, outlined, ...props }, ref) => (
    <AsBadge
      className={classNames(css.BadgeRecipe({ size, variant, fill, radii, outlined }), className)}
      {...props}
      ref={ref}
    />
  )
);
