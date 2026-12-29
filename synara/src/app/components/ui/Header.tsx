import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Header.css';

export type { HeaderVariants } from './Header.css';

export const Header = as<'header', css.HeaderVariants>(
  ({ as: AsHeader = 'header', className, variant, size, ...props }, ref) => (
    <AsHeader
      className={classNames(css.HeaderRecipe({ variant, size }), className)}
      {...props}
      ref={ref}
    />
  )
);
