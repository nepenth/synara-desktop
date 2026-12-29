import React, { ReactNode } from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './styles.css';
import { Header } from '../ui';

export type NavCategoryHeaderProps = {
  children: ReactNode;
};
export const NavCategoryHeader = as<'div', NavCategoryHeaderProps>(
  ({ className, ...props }, ref) => (
    <Header
      className={classNames(css.NavCategoryHeader, className)}
      variant="Surface"
      size="300"
      {...props}
      ref={ref}
    />
  )
);
