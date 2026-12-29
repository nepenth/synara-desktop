import React, { type ReactNode } from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './MenuItem.css';

export type { MenuItemVariants } from './MenuItem.css';

export type MenuItemProps = {
  before?: ReactNode;
  after?: ReactNode;
};

export const MenuItem = as<'button', MenuItemProps & css.MenuItemVariants>(
  (
    {
      as: AsMenuItem = 'button',
      className,
      variant,
      fill,
      size,
      radii,
      before,
      after,
      children,
      ...props
    },
    ref
  ) => (
    <AsMenuItem
      className={classNames(css.MenuItemRecipe({ variant, fill, size, radii }), className)}
      data-ui-before={before ? true : undefined}
      data-ui-after={after ? true : undefined}
      {...props}
      ref={ref}
    >
      {before}
      {children}
      {after}
    </AsMenuItem>
  )
);
