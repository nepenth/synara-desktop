import React from 'react';
import classNames from 'classnames';
import * as css from './SynaraSegmentedControl.css';
import { SelectionIndicator } from './slidingSelection.css';
import { useSlidingSelection } from './slidingSelection';

export type SegmentedOption<T extends string> = {
  value: T;
  label: string;
};

export function SynaraSegmentedControl<T extends string>({
  label,
  value,
  options,
  onChange,
  disabled,
  className,
}: {
  label: string;
  value: T;
  options: ReadonlyArray<SegmentedOption<T>>;
  onChange: (value: T) => void;
  disabled?: boolean;
  className?: string;
}) {
  const { trackRef, active, indicatorProps } = useSlidingSelection<HTMLDivElement, T>(value);
  return (
    <div
      ref={trackRef}
      className={classNames(css.Track, className)}
      role="group"
      aria-label={label}
      data-sliding={active}
    >
      <span className={classNames(SelectionIndicator, css.Thumb)} {...indicatorProps} />
      {options.map((option) => (
        <button
          key={option.value}
          type="button"
          className={css.Segment}
          aria-pressed={value === option.value}
          disabled={disabled}
          onClick={() => onChange(option.value)}
        >
          {option.label}
        </button>
      ))}
    </div>
  );
}
