import React, { useCallback, useEffect, useState } from 'react';
import { Icon, Icons, Box, Button, Line, Text } from '../../components/ui';
import { config } from '../../theme';
import type { NativeSession } from '../../native/nativeSession';
import { useSyncState } from '../../hooks/useSyncState';
import { ContainerColor } from '../../styles/ContainerColor.css';
import {
  getSlidingSyncCapabilityBannerCopy,
  getSyncStatusBannerVariant,
  getTransientSyncStatusBannerCopy,
  isSignedInSessionForBanner,
  type SyncState,
} from './syncStatusCopy';
import { ConnectionBeam, useConnectionBeamPhase } from './ConnectionBeam';

type StateData = {
  current: SyncState | null;
  previous: SyncState | null | undefined;
};

type SyncStatusProps = {
  session: NativeSession;
};
export function SyncStatus({ session }: SyncStatusProps) {
  const [stateData, setStateData] = useState<StateData>({
    current: null,
    previous: undefined,
  });
  /**
   * Tri-state server sliding-sync capability carried on the native sync-status
   * DTO (readiness.rs `sliding_sync_capable`): true=advertised, false=absent,
   * null=unprobed, undefined=js-sdk/non-native path (no banner).
   */
  const [slidingSyncCapable, setSlidingSyncCapable] = useState<boolean | null | undefined>(
    undefined
  );
  useSyncState(
    session,
    useCallback((current, previous, data) => {
      setStateData((s) => {
        if (s.current === current && s.previous === previous) {
          return s;
        }
        return { current, previous };
      });
      if (data && typeof data === 'object' && 'slidingSyncCapable' in data) {
        setSlidingSyncCapable((prev) => {
          const next = (data as { slidingSyncCapable?: boolean | null }).slidingSyncCapable;
          return next === prev ? prev : next;
        });
      }
    }, [])
  );

  const currentSyncState = stateData.current;
  const [connectedDuringMount, setConnectedDuringMount] = useState(false);
  useEffect(() => {
    if (currentSyncState === 'PREPARED') setConnectedDuringMount(true);
  }, [currentSyncState]);

  const signedInSession = isSignedInSessionForBanner(session, connectedDuringMount);
  // Reconnecting and the recovery flash belong to the beam; the text banner
  // is only for a connection that has failed outright.
  const beamPhase = useConnectionBeamPhase(currentSyncState, signedInSession);
  const bannerCopy = getTransientSyncStatusBannerCopy(
    currentSyncState,
    false,
    false,
    signedInSession
  );
  const bannerVariant = getSyncStatusBannerVariant(currentSyncState, signedInSession);

  const banners: Array<{
    key: string;
    variant: 'Warning' | 'Critical' | 'Success';
    element: React.ReactElement;
  }> = [];
  if (slidingSyncCapable === false) {
    banners.push({
      key: 'capability',
      variant: 'Warning',
      element: (
        <Box
          role="status"
          aria-live="polite"
          className={ContainerColor({ variant: 'Warning' })}
          style={{ padding: `${config.space.S100} ${config.space.S300}` }}
          alignItems="Center"
          justifyContent="Center"
          gap="200"
        >
          <Icon size="100" src={Icons.Warning} aria-hidden />
          <Text size="L400">{getSlidingSyncCapabilityBannerCopy()}</Text>
        </Box>
      ),
    });
  }
  if (bannerCopy && bannerVariant) {
    banners.push({
      key: 'connection',
      variant: bannerVariant,
      element: (
        <Box
          role="status"
          aria-live={bannerVariant === 'Critical' ? 'assertive' : 'polite'}
          className={ContainerColor({ variant: bannerVariant })}
          style={{ padding: `${config.space.S100} ${config.space.S300}` }}
          alignItems="Center"
          justifyContent="Center"
          gap="300"
          wrap="Wrap"
        >
          <Box alignItems="Center" gap="200">
            <Icon size="100" src={Icons.Warning} aria-hidden />
            <Text size="L400">{bannerCopy}</Text>
          </Box>
          {bannerVariant === 'Critical' && (
            <Button
              type="button"
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              onClick={() => void session.retrySyncNow().catch(() => undefined)}
            >
              <Text size="B300">Reconnect</Text>
            </Button>
          )}
        </Box>
      ),
    });
  }
  const beam = <ConnectionBeam phase={beamPhase} />;
  if (banners.length === 0) {
    return beam;
  }

  return (
    <Box direction="Column" shrink="No">
      {beam}
      {banners.map((banner) => (
        <Box key={banner.key} direction="Column" shrink="No">
          {banner.element}
          <Line variant={banner.variant} size="300" />
        </Box>
      ))}
    </Box>
  );
}
