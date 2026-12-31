import React, { MouseEventHandler, useState } from 'react';
import { Icon, Icons, Box, Button, Menu, PopOut, RectCords, Text } from '../ui';
import { config, toRem } from '../../theme';
import FocusTrap from '../FocusTrap';
import { SettingTile } from '../setting-tile';
import { SequenceCard } from '../sequence-card';
import { stopPropagation } from '../../utils/keyboard';
import * as depthCss from '../../styles/Depth.css';

export function RoomVersionSelector({
  versions,
  value,
  onChange,
  disabled,
}: {
  versions: string[];
  value: string;
  onChange: (value: string) => void;
  disabled?: boolean;
}) {
  const [menuCords, setMenuCords] = useState<RectCords>();

  const handleMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuCords(evt.currentTarget.getBoundingClientRect());
  };

  const handleSelect = (version: string) => {
    setMenuCords(undefined);
    onChange(version);
  };

  return (
    <SequenceCard
      style={{ padding: config.space.S300 }}
      variant="SurfaceVariant"
      direction="Column"
      gap="500"
    >
      <SettingTile
        title="Version"
        after={
          <PopOut
            anchor={menuCords}
            offset={4}
            position="Bottom"
            align="End"
            content={
              <FocusTrap
                focusTrapOptions={{
                  initialFocus: false,
                  onDeactivate: () => setMenuCords(undefined),
                  clickOutsideDeactivates: true,
                  isKeyForward: (evt: KeyboardEvent) =>
                    evt.key === 'ArrowDown' || evt.key === 'ArrowRight',
                  isKeyBackward: (evt: KeyboardEvent) =>
                    evt.key === 'ArrowUp' || evt.key === 'ArrowLeft',
                  escapeDeactivates: stopPropagation,
                }}
              >
                <Menu className={depthCss.floatingSurface}>
                  <Box
                    direction="Column"
                    gap="200"
                    style={{ padding: config.space.S200, maxWidth: toRem(300) }}
                  >
                    <Text size="L400">Versions</Text>
                    <Box wrap="Wrap" gap="100">
                      {versions.map((version) => (
                        <Button
                          key={version}
                          size="300"
                          variant={value === version ? 'Primary' : 'Secondary'}
                          fill="Soft"
                          aria-pressed={value === version}
                          outlined
                          radii="300"
                          before={
                            value === version ? <Icon size="50" src={Icons.Check} /> : undefined
                          }
                          onClick={() => handleSelect(version)}
                          type="button"
                        >
                          <Text truncate size="B300">
                            {version}
                          </Text>
                        </Button>
                      ))}
                    </Box>
                  </Box>
                </Menu>
              </FocusTrap>
            }
          >
            <Button
              type="button"
              onClick={handleMenu}
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              aria-haspopup="menu"
              aria-expanded={!!menuCords}
              after={<Icon size="100" src={Icons.ArrowUpDown} />}
              disabled={disabled}
            >
              <Text size="B300">{value}</Text>
            </Button>
          </PopOut>
        }
      />
    </SequenceCard>
  );
}
