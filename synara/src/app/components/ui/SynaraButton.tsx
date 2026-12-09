import React, { forwardRef, type ButtonHTMLAttributes, type ReactNode } from 'react';
import classNames from 'classnames';
import { SynaraButtonRecipe, type SynaraButtonVariants } from './SynaraButton.css';

export type SynaraButtonProps = ButtonHTMLAttributes<HTMLButtonElement> &
  SynaraButtonVariants & {
    before?: ReactNode;
    after?: ReactNode;
  };

export const SynaraButton = forwardRef<HTMLButtonElement, SynaraButtonProps>(
  ({ tone, size, selected, before, after, className, children, type = 'button', ...rest }, ref) => (
    <button
      ref={ref}
      type={type}
      className={classNames(SynaraButtonRecipe({ tone, size, selected }), className)}
      {...rest}
    >
      {before}
      {children}
      {after}
    </button>
  )
);
