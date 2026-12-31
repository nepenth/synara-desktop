import React, { forwardRef, type AllHTMLAttributes } from 'react';
import classNames from 'classnames';
import * as css from './TextArea.css';

export type { TextAreaVariants } from './TextArea.css';

export type TextAreaProps = Omit<AllHTMLAttributes<HTMLTextAreaElement>, 'size'> &
  css.TextAreaVariants;

export const TextArea = forwardRef<HTMLTextAreaElement, TextAreaProps>(
  ({ className, variant, size, outlined, radii, resize, ...props }, ref) => (
    <textarea
      className={classNames(
        css.TextAreaRecipe({ variant, size, outlined, radii, resize }),
        className
      )}
      {...props}
      ref={ref}
    />
  )
);

TextArea.displayName = 'TextArea';
