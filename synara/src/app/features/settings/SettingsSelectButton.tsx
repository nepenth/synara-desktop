import React, { forwardRef, type MouseEventHandler, type ReactNode } from 'react';
import classNames from 'classnames';
import { Icon, Icons, Text } from 'folds';
import * as css from './SettingsSelectButton.css';
import { Button } from '../../components/ui';

export type SettingsSelectButtonProps = {
  /** Currently selected option label shown inside the trigger. */
  label: ReactNode;
  /** Accessible name describing the setting (e.g. "Date format"). */
  ariaLabel?: string;
  /** Whether the associated PopOut menu is currently open. */
  expanded: boolean;
  disabled?: boolean;
  onClick: MouseEventHandler<HTMLButtonElement>;
  id?: string;
  testId?: string;
  className?: string;
};

/**
 * Canonical Value Pop-Up Picker trigger for Settings across App, Room, and Space
 * pages (see docs/adr/0006-interactive-control-design-language.md). Renders a
 * >=3:1 interactive outline, distinct field-well surface, B300 label, and
 * double-chevron pop-up indicator (`Icons.ArrowUpDown`) so every value picker
 * reads unmistakably as selectable at rest.
 */
export const SettingsSelectButton = forwardRef<HTMLButtonElement, SettingsSelectButtonProps>(
  ({ label, ariaLabel, expanded, disabled, onClick, id, testId, className }, ref) => (
    <Button
      ref={ref}
      id={id}
      type="button"
      className={classNames(css.SelectTrigger, className)}
      variant="Secondary"
      fill="Soft"
      size="300"
      radii="300"
      outlined
      disabled={disabled}
      aria-label={ariaLabel}
      aria-haspopup="menu"
      aria-expanded={expanded}
      data-testid={testId}
      after={<Icon size="100" src={Icons.ArrowUpDown} className={css.SelectChevron} />}
      onClick={onClick}
    >
      <Text size="B300" truncate>
        {label}
      </Text>
    </Button>
  )
);
