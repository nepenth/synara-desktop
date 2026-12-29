import React from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './IconButton.css';

export type { IconButtonVariants } from './IconButton.css';

export const IconButton = as<'button', css.IconButtonVariants>(
  (
    { as: AsIconButton = 'button', className, size, variant, fill, radii, outlined, ...props },
    ref
  ) => (
    <AsIconButton
      className={classNames(
        css.IconButtonRecipe({ variant, fill, size, radii, outlined }),
        className
      )}
      {...props}
      ref={ref}
    />
  )
);
