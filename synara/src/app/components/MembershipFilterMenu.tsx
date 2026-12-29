import FocusTrap from './FocusTrap';
import React from 'react';
import { Icon, Icons, Menu, MenuItem, Text } from './ui';
import { config } from '../theme';
import * as depthCss from '../styles/Depth.css';
import { stopPropagation } from '../utils/keyboard';
import { useMembershipFilterMenu } from '../hooks/useMemberFilter';

type MembershipFilterMenuProps = {
  requestClose: () => void;
  selected: number;
  onSelect: (index: number) => void;
};
export function MembershipFilterMenu({
  selected,
  onSelect,
  requestClose,
}: MembershipFilterMenuProps) {
  const membershipFilterMenu = useMembershipFilterMenu();

  return (
    <FocusTrap
      focusTrapOptions={{
        initialFocus: false,
        onDeactivate: requestClose,
        clickOutsideDeactivates: true,
        isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
        isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
        escapeDeactivates: stopPropagation,
      }}
    >
      <Menu className={depthCss.floatingSurface} style={{ padding: config.space.S100 }}>
        {membershipFilterMenu.map((menuItem, index) => (
          <MenuItem
            key={menuItem.name}
            className={depthCss.quietInteractiveSurface}
            variant="Surface"
            aria-pressed={selected === index}
            size="300"
            radii="300"
            after={
              selected === index ? <Icon size="100" src={Icons.Check} aria-hidden /> : undefined
            }
            onClick={() => {
              onSelect(index);
              requestClose();
            }}
          >
            <Text size="T300">{menuItem.name}</Text>
          </MenuItem>
        ))}
      </Menu>
    </FocusTrap>
  );
}
