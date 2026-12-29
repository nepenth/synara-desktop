import React, { forwardRef, type ButtonHTMLAttributes } from 'react';
import classNames from 'classnames';
import { Icon } from './Icon';
import { Icons } from './Icons';
import * as css from './Switch.css';

export type { SwitchVariants } from './Switch.css';

export type SwitchProps = Omit<
  ButtonHTMLAttributes<HTMLButtonElement>,
  'value' | 'onClick' | 'onChange' | 'children' | 'role'
> & {
  value?: boolean;
  onChange?: (on: boolean) => void;
};

export const Switch = forwardRef<HTMLButtonElement, SwitchProps & css.SwitchVariants>(
  ({ className, variant, value = false, onChange, ...props }, ref) => {
    const handleClick = () => onChange?.(!value);

    return (
      <button
        className={classNames(css.SwitchRecipe({ variant }), className)}
        role="switch"
        type="button"
        aria-checked={value}
        onClick={handleClick}
        {...props}
        ref={ref}
      >
        <span className={css.SwitchThumb} aria-hidden="true">
          <span className={css.SwitchThumbCheck}>
            <Icon src={Icons.Check} size="100" />
          </span>
        </span>
      </button>
    );
  }
);

Switch.displayName = 'Switch';
