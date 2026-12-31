import React, { useRef } from 'react';
import classNames from 'classnames';
import { Icon } from './Icon';
import { Icons } from './Icons';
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
  const buttonRefs = useRef<Array<HTMLButtonElement | null>>([]);
  const balanced = options.length >= 2 && options.every((option) => option.label.length <= 12);

  const handleKeyDown = (evt: React.KeyboardEvent<HTMLButtonElement>, index: number) => {
    if (disabled || options.length <= 1) return;
    let nextIndex: number | undefined;
    if (evt.key === 'ArrowRight' || evt.key === 'ArrowDown') {
      nextIndex = (index + 1) % options.length;
    } else if (evt.key === 'ArrowLeft' || evt.key === 'ArrowUp') {
      nextIndex = (index - 1 + options.length) % options.length;
    } else if (evt.key === 'Home') {
      nextIndex = 0;
    } else if (evt.key === 'End') {
      nextIndex = options.length - 1;
    }
    if (nextIndex === undefined) return;
    evt.preventDefault();
    onChange(options[nextIndex].value);
    buttonRefs.current[nextIndex]?.focus();
  };

  return (
    <div
      ref={trackRef}
      className={classNames(css.Track, balanced && css.TrackBalanced, className)}
      role="group"
      aria-label={label}
      data-sliding={active}
      data-disabled={disabled ? 'true' : undefined}
    >
      <span className={classNames(SelectionIndicator, css.Thumb)} {...indicatorProps} />
      {options.map((option, index) => {
        const selected = value === option.value;
        return (
          <button
            key={option.value}
            ref={(el) => {
              buttonRefs.current[index] = el;
            }}
            type="button"
            className={css.Segment}
            aria-pressed={selected}
            disabled={disabled}
            onClick={() => onChange(option.value)}
            onKeyDown={(evt) => handleKeyDown(evt, index)}
          >
            <span className={css.SegmentSizer} aria-hidden="true">
              <Icon size="50" src={Icons.Check} aria-hidden />
              {option.label}
            </span>
            <span className={css.SegmentContent}>
              {selected && <Icon size="50" src={Icons.Check} aria-hidden />}
              {option.label}
            </span>
          </button>
        );
      })}
    </div>
  );
}
