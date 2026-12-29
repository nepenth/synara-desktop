import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Line.css';

export type { LineVariants } from './Line.css';

export const Line = as<'div', css.LineVariants>(
  ({ as: AsLine = 'div', className, variant, direction, size, ...props }, ref) => (
    <AsLine
      className={classNames(css.LineRecipe({ variant, direction, size }), className)}
      {...props}
      ref={ref}
    />
  )
);
