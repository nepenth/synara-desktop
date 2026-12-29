import React, { useCallback, useEffect, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Header,
  IconButton,
  Line,
  Scroll,
  Spinner,
  Switch,
  Text,
} from '../../components/ui';
import { config } from '../../theme';
import { ContainerColor } from '../../styles/ContainerColor.css';
import * as depthCss from '../../styles/Depth.css';
import { InlineMessage } from '../../components/inline-message';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { useOpenAppSettings } from '../../state/appSettings';
import { isSynaraDesktop } from '../../utils/desktop';
import { SettingsPages } from '../settings/settingsPages';
import {
  listExperimentalWidgets,
  openExperimentalWidget,
  widgetsAgentHowToCopy,
  widgetsPanelEmptyCopy,
  type ListedWidget,
} from '../widgets/experimentalWidgets';

type RoomWidgetsPanelProps = {
  roomId: string;
  requestClose: () => void;
};

export function RoomWidgetsPanel({ roomId, requestClose }: RoomWidgetsPanelProps) {
  const openAppSettings = useOpenAppSettings();
  const [experimentalWidgetsEnabled] = useSetting(settingsAtom, 'experimentalWidgetsEnabled');
  const [agentWidgetEntries] = useSetting(settingsAtom, 'agentWidgetEntries');
  const [widgets, setWidgets] = useState<ListedWidget[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string>();
  const [pending, setPending] = useState<ListedWidget>();
  const [opening, setOpening] = useState(false);
  const [allowSend, setAllowSend] = useState(false);

  const refresh = useCallback(async () => {
    if (!experimentalWidgetsEnabled) {
      setWidgets([]);
      setLoading(false);
      setError(undefined);
      return;
    }
    setLoading(true);
    setError(undefined);
    try {
      const snapshot = await listExperimentalWidgets(
        roomId,
        agentWidgetEntries,
        experimentalWidgetsEnabled
      );
      if (isSynaraDesktop() && snapshot === undefined) {
        setError('Could not load widgets for this room. Try again.');
        setWidgets([]);
      } else {
        setWidgets(snapshot?.widgets ?? []);
      }
    } catch {
      setError('Could not load widgets for this room. Try again.');
    } finally {
      setLoading(false);
    }
  }, [agentWidgetEntries, experimentalWidgetsEnabled, roomId]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const handleConfirmOpen = async () => {
    if (!pending || opening) return;
    setOpening(true);
    setError(undefined);
    try {
      const opened = await openExperimentalWidget({
        experimentalWidgetsEnabled,
        roomId,
        widget: pending,
        receiveRoom: true,
        sendRoomMessage: allowSend,
      });
      if (!opened) {
        setError('Could not open this widget. Check that Experimental Widgets are enabled.');
        return;
      }
      setPending(undefined);
      setAllowSend(false);
    } catch {
      setError('Could not open this widget. Try again.');
    } finally {
      setOpening(false);
    }
  };

  return (
    <Box className={ContainerColor({ variant: 'Surface' })} direction="Column" grow="Yes">
      <Header
        size="600"
        data-tauri-drag-region
        style={{ padding: `0 ${config.space.S200} 0 ${config.space.S400}` }}
      >
        <Box grow="Yes" alignItems="Center" gap="200">
          <Icon src={Icons.Code} size="300" />
          <Text size="H4">Widgets</Text>
        </Box>
        <IconButton
          className={depthCss.quietInteractiveSurface}
          size="300"
          onClick={requestClose}
          radii="300"
          aria-label="Close"
        >
          <Icon src={Icons.Cross} size="400" />
        </IconButton>
      </Header>
      <Line variant="Surface" size="300" />
      <Scroll size="300" hideTrack visibility="Hover">
        <Box direction="Column" gap="400" style={{ padding: config.space.S400 }}>
          <Text size="T200" priority="300">
            Widgets run third-party or local web code as the logged-in user for any granted
            capabilities. Room widgets never load loopback addresses.
          </Text>
          {error && (
            <InlineMessage tone="critical">
              <Box direction="Column" gap="200">
                <Text size="T200">{error}</Text>
                <Box>
                  <Button
                    type="button"
                    size="300"
                    radii="300"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    onClick={() => void refresh()}
                  >
                    <Text size="B300">Retry</Text>
                  </Button>
                </Box>
              </Box>
            </InlineMessage>
          )}
          {loading && (
            <Box alignItems="Center" gap="200">
              <Spinner size="200" />
              <Text size="T200" priority="300">
                Loading widgets…
              </Text>
            </Box>
          )}
          {!loading && !error && widgets.length === 0 && (
            <Box direction="Column" gap="200">
              <Text size="T200" priority="300">
                {widgetsPanelEmptyCopy(experimentalWidgetsEnabled)}
              </Text>
              {!experimentalWidgetsEnabled ? (
                <Box>
                  <Button
                    type="button"
                    size="300"
                    radii="300"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    onClick={() =>
                      openAppSettings({
                        page: SettingsPages.AdvancedPage,
                        setting: 'Experimental widgets',
                      })
                    }
                  >
                    <Text size="B300">Open settings</Text>
                  </Button>
                </Box>
              ) : (
                <Text size="T200" priority="300">
                  {widgetsAgentHowToCopy()}
                </Text>
              )}
            </Box>
          )}
          {!loading &&
            widgets.map((widget) => (
              <Box key={`${widget.kind}-${widget.widgetId}`} direction="Column" gap="200">
                <Text size="T300">{widget.name}</Text>
                <Text size="T200" priority="300">
                  {widget.origin} · {widget.kind === 'agent' ? 'Agent' : 'Room'}
                </Text>
                <Button
                  type="button"
                  size="300"
                  radii="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  onClick={() => {
                    setPending(widget);
                    setAllowSend(false);
                  }}
                >
                  <Text size="B300">Open widget</Text>
                </Button>
              </Box>
            ))}
          {pending && (
            <Box direction="Column" gap="200">
              <Text size="T300">Open {pending.name}?</Text>
              <Text size="T200" priority="300">
                Origin: {pending.origin}. This widget can read room events you already see. Sending
                messages requires an explicit permission below.
              </Text>
              <Box alignItems="Center" justifyContent="SpaceBetween" gap="200">
                <Text size="T300">Allow sending messages in this room</Text>
                <Switch
                  variant="Primary"
                  value={allowSend}
                  onChange={setAllowSend}
                  disabled={opening}
                  aria-label="Allow sending messages in this room"
                />
              </Box>
              <Box gap="200">
                <Button
                  type="button"
                  size="300"
                  radii="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  disabled={opening}
                  onClick={() => setPending(undefined)}
                >
                  <Text size="B300">Cancel</Text>
                </Button>
                <Button
                  type="button"
                  size="300"
                  radii="300"
                  variant="Primary"
                  fill="Solid"
                  disabled={opening}
                  before={
                    opening ? <Spinner size="100" variant="Primary" fill="Solid" /> : undefined
                  }
                  onClick={() => void handleConfirmOpen()}
                >
                  <Text size="B300">{opening ? 'Opening…' : 'Open widget'}</Text>
                </Button>
              </Box>
            </Box>
          )}
        </Box>
      </Scroll>
    </Box>
  );
}
