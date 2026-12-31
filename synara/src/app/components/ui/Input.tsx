import React, { forwardRef, type AllHTMLAttributes, type ReactNode } from 'react';
import classNames from 'classnames';
import * as css from './Input.css';

export type { InputVariants } from './Input.css';

export type InputProps = Omit<AllHTMLAttributes<HTMLInputElement>, 'size'> & {
  before?: ReactNode;
  after?: ReactNode;
  inputSize?: number;
};

export const Input = forwardRef<HTMLInputElement, InputProps & css.InputVariants>(
  (
    { className, style, variant, size, inputSize = 1, outlined, radii, before, after, ...props },
    ref
  ) => (
    <div
      className={classNames(css.InputRecipe({ variant, size, outlined, radii }), className)}
      style={style}
      data-ui-before={before ? true : undefined}
      data-ui-after={after ? true : undefined}
    >
      {before}
      <input className={css.InputInput} size={inputSize} {...props} ref={ref} />
      {after}
    </div>
  )
);

Input.displayName = 'Input';
