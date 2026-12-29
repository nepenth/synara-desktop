import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Dialog.css';

export type { DialogVariants } from './Dialog.css';

export const Dialog = as<'div', css.DialogVariants>(
  ({ as: AsDialog = 'div', className, variant, ...props }, ref) => (
    <AsDialog
      className={classNames(css.DialogRecipe({ variant }), className)}
      {...props}
      ref={ref}
    />
  )
);
