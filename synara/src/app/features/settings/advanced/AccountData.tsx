import React, { useEffect, useState } from 'react';
import { Box, Text, Icon, Icons, MenuItem } from 'folds';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle, SettingsQuietControl, SettingsTonalButton } from '../styles.css';
import { SettingTile } from '../../../components/setting-tile';
import { CutoutCard } from '../../../components/cutout-card';
import { listNativeAccountDataTypes } from '../../../native/nativeAccountData';
import { Button } from '../../../components/ui';

type AccountDataProps = {
  expand: boolean;
  onExpandToggle: (expand: boolean) => void;
  onSelect: (type: string | null) => void;
};
export function AccountData({ expand, onExpandToggle, onSelect }: AccountDataProps) {
  const [accountDataTypes, setAccountDataTypes] = useState<string[]>([]);
  useEffect(() => {
    if (!expand) return undefined;
    let cancelled = false;
    void listNativeAccountDataTypes()
      .then((types) => {
        if (!cancelled) setAccountDataTypes(types);
      })
      .catch(() => undefined);
    return () => {
      cancelled = true;
    };
  }, [expand]);

  // A row of Advanced › Developer, shown only outside native sessions.
  return (
    <SequenceCard
      className={SequenceCardStyle}
      variant="SurfaceVariant"
      direction="Column"
      gap="400"
    >
      <SettingTile
        title="Account data"
        description="Data stored in your global account data."
        after={
          <Button
            className={SettingsTonalButton}
            onClick={() => onExpandToggle(!expand)}
            variant="Secondary"
            fill="Soft"
            size="300"
            radii="300"
            outlined
            before={
              <Icon src={expand ? Icons.ChevronTop : Icons.ChevronBottom} size="100" filled />
            }
          >
            <Text size="B300">{expand ? 'Collapse' : 'Expand'}</Text>
          </Button>
        }
      />
      {expand && (
        <Box direction="Column" gap="100">
          <Box justifyContent="SpaceBetween">
            <Text size="L400">Events</Text>
            <Text size="L400">Total: {accountDataTypes.length}</Text>
          </Box>
          <CutoutCard>
            <MenuItem
              className={SettingsQuietControl}
              variant="Surface"
              fill="None"
              size="300"
              radii="0"
              before={<Icon size="50" src={Icons.Plus} />}
              onClick={() => onSelect(null)}
            >
              <Box grow="Yes">
                <Text size="T200" truncate>
                  Add New
                </Text>
              </Box>
            </MenuItem>
            {accountDataTypes.map((type) => (
              <MenuItem
                key={type}
                className={SettingsQuietControl}
                variant="Surface"
                fill="None"
                size="300"
                radii="0"
                after={<Icon size="50" src={Icons.ChevronRight} />}
                onClick={() => onSelect(type)}
              >
                <Box grow="Yes">
                  <Text size="T200" truncate>
                    {type}
                  </Text>
                </Box>
              </MenuItem>
            ))}
          </CutoutCard>
        </Box>
      )}
    </SequenceCard>
  );
}
