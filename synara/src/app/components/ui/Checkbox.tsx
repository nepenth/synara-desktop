import React, { forwardRef, type AllHTMLAttributes } from 'react';
import classNames from 'classnames';
import { Icon } from './Icon';
import { Icons } from './Icons';
import * as css from './Checkbox.css';

export type { CheckboxVariants } from './Checkbox.css';

export type CheckboxProps = Omit<
  AllHTMLAttributes<HTMLInputElement>,
  'children' | 'onChange' | 'type' | 'size'
> &
  css.CheckboxVariants & {
    defaultChecked?: boolean;
    checked?: boolean;
  };

export const Checkbox = forwardRef<HTMLInputElement, CheckboxProps>(
  ({ className, variant, size, style, ...props }, ref) => (
    <span className={classNames(css.CheckboxRecipe({ variant, size }), className)} style={style}>
      <input className={css.CheckboxInput} type="checkbox" {...props} ref={ref} />
      <Icon className={css.CheckboxIcon} aria-hidden="true" size={size} src={Icons.Check} />
    </span>
  )
);

Checkbox.displayName = 'Checkbox';
