import React, { useEffect, useRef, useState } from 'react';
import { Icon, Icons, Text } from 'folds';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle, SettingsTonalButton } from '../styles.css';
import { SettingTile } from '../../../components/setting-tile';
import { copyToClipboard } from '../../../utils/dom';
import { showToast } from '../../../components/toast';
import { getSafeMyUserId } from '../../../state/nativeIdentity';
import { SettingsSection } from '../../../components/settings-layout';
import { Button } from '../../../components/ui';

export function MatrixId() {
  const userId = getSafeMyUserId();
  const [copied, setCopied] = useState(false);
  const timerRef = useRef<number | undefined>(undefined);

  useEffect(
    () => () => {
      if (timerRef.current) window.clearTimeout(timerRef.current);
    },
    []
  );

  const handleCopy = () => {
    copyToClipboard(userId);
    showToast('Matrix ID copied');
    setCopied(true);
    if (timerRef.current) window.clearTimeout(timerRef.current);
    timerRef.current = window.setTimeout(() => setCopied(false), 1800);
  };

  return (
    <SettingsSection title="Matrix ID">
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        <SettingTile
          title={
            <Text
              as="span"
              size="T300"
              style={{ fontFamily: 'var(--font-mono)', userSelect: 'all' }}
            >
              {userId}
            </Text>
          }
          after={
            <Button
              className={SettingsTonalButton}
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              before={<Icon size="100" src={copied ? Icons.Check : Icons.Link} />}
              onClick={handleCopy}
            >
              <Text size="B300">{copied ? 'Copied' : 'Copy'}</Text>
            </Button>
          }
        />
      </SequenceCard>
    </SettingsSection>
  );
}
