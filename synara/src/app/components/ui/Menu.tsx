import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Menu.css';

export type { MenuVariants } from './Menu.css';

export const Menu = as<'div', css.MenuVariants>(
  ({ as: AsMenu = 'div', className, variant, ...props }, ref) => (
    <AsMenu className={classNames(css.MenuRecipe({ variant }), className)} {...props} ref={ref} />
  )
);
