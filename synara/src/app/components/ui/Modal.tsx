import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Modal.css';

export type { ModalVariants } from './Modal.css';

export const Modal = as<'div', css.ModalVariants>(
  ({ as: AsModal = 'div', className, variant, size, flexHeight, ...props }, ref) => (
    <AsModal
      className={classNames(css.ModalRecipe({ variant, size, flexHeight }), className)}
      {...props}
      ref={ref}
    />
  )
);
