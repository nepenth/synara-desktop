import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Text.css';

export type { TextVariants } from './Text.css';

export const Text = as<'p', css.TextVariants>(
  ({ as: AsText = 'p', className, size, truncate, align, priority, ...props }, ref) => (
    <AsText
      className={classNames(css.TextRecipe({ size, truncate, align, priority }), className)}
      {...props}
      ref={ref}
    />
  )
);
