import React, { MouseEventHandler, useCallback, useId, useMemo, useState } from 'react';
import FocusTrap from '../../../components/FocusTrap';
import {
  Overlay,
  OverlayCenter,
  OverlayBackdrop,
  Header,
  config,
  Box,
  Text,
  IconButton,
  Icon,
  Icons,
  Button,
  Spinner,
  PopOut,
  RectCords,
} from 'folds';
import { Dialog } from '../../../components/modal-dialog';
import { InlineMessage } from '../../../components/inline-message';
import type { MatrixError } from '../../../utils/matrix';
import { timestampToEventWithNativeOwner } from '../nativeTimelineTimestampToEvent';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { stopPropagation } from '../../../utils/keyboard';
import { useAlive } from '../../../hooks/useAlive';
import { useStateEvent } from '../../../hooks/useStateEvent';
import { useRoom } from '../../../hooks/useRoom';
import { StateEvent } from '../../../../types/matrix/room';
import { getToday, getYesterday, timeDayMonthYear, timeHourMinute } from '../../../utils/time';
import { DatePicker, TimePicker } from '../../../components/time-date';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';
import { composerErrorMessage } from '../composerSendError';

type JumpToTimeProps = {
  onCancel: () => void;
  onSubmit: (eventId: string) => void;
};
export function JumpToTime({ onCancel, onSubmit }: JumpToTimeProps) {
  const timeLabelId = useId();
  const dateLabelId = useId();
  const room = useRoom();
  const alive = useAlive();
  const createStateEvent = useStateEvent(room, StateEvent.RoomCreate);

  const todayTs = getToday();
  const yesterdayTs = getYesterday();
  const createTs = useMemo(() => createStateEvent?.getTs() ?? 0, [createStateEvent]);
  const [ts, setTs] = useState(() => Date.now());

  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');

  const [timePickerCords, setTimePickerCords] = useState<RectCords>();
  const [datePickerCords, setDatePickerCords] = useState<RectCords>();

  const handleTimePicker: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setTimePickerCords(evt.currentTarget.getBoundingClientRect());
  };
  const handleDatePicker: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setDatePickerCords(evt.currentTarget.getBoundingClientRect());
  };

  const handleToday = () => {
    setTs(todayTs < createTs ? createTs : todayTs);
  };
  const handleYesterday = () => {
    setTs(yesterdayTs < createTs ? createTs : yesterdayTs);
  };
  const handleBeginning = () => setTs(createTs);

  const [timestampState, timestampToEvent] = useAsyncCallback<string, MatrixError, [number]>(
    useCallback(
      async (newTs) => {
        const result = await timestampToEventWithNativeOwner(room.roomId, newTs);
        return result.eventId;
      },
      [room]
    )
  );

  const handleSubmit = () => {
    timestampToEvent(ts).then((eventId) => {
      if (alive()) {
        onSubmit(eventId);
      }
    });
  };

  return (
    <Overlay open backdrop={<OverlayBackdrop />}>
      <OverlayCenter>
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            onDeactivate: onCancel,
            clickOutsideDeactivates: true,
            escapeDeactivates: stopPropagation,
          }}
        >
          <Dialog variant="Surface">
            <Header
              style={{
                padding: `0 ${config.space.S200} 0 ${config.space.S400}`,
                borderBottomWidth: config.borderWidth.B300,
              }}
              variant="Surface"
              size="500"
            >
              <Box grow="Yes">
                <Text as="h2" size="H4">
                  Jump to time
                </Text>
              </Box>
              <IconButton size="300" onClick={onCancel} radii="300" aria-label="Close">
                <Icon src={Icons.Cross} />
              </IconButton>
            </Header>
            <Box style={{ padding: config.space.S400 }} direction="Column" gap="500">
              <Box direction="Row" gap="300">
                <Box direction="Column" gap="100">
                  <Text id={timeLabelId} size="L400" priority="400">
                    Time
                  </Text>
                  <Box gap="100" alignItems="Center">
                    <Button
                      size="400"
                      variant="Secondary"
                      fill="Soft"
                      outlined
                      radii="300"
                      aria-labelledby={timeLabelId}
                      aria-haspopup="dialog"
                      aria-expanded={!!timePickerCords}
                      after={<Icon size="100" src={Icons.ArrowUpDown} />}
                      onClick={handleTimePicker}
                    >
                      <Text size="B300" style={{ fontVariantNumeric: 'tabular-nums' }}>
                        {timeHourMinute(ts, hour24Clock)}
                      </Text>
                    </Button>
                    <PopOut
                      anchor={timePickerCords}
                      offset={4}
                      position="Bottom"
                      align="Center"
                      content={
                        <FocusTrap
                          focusTrapOptions={{
                            initialFocus: false,
                            onDeactivate: () => setTimePickerCords(undefined),
                            clickOutsideDeactivates: true,
                            isKeyForward: (evt: KeyboardEvent) =>
                              evt.key === 'ArrowDown' || evt.key === 'ArrowRight',
                            isKeyBackward: (evt: KeyboardEvent) =>
                              evt.key === 'ArrowUp' || evt.key === 'ArrowLeft',
                            escapeDeactivates: stopPropagation,
                          }}
                        >
                          <TimePicker min={createTs} max={Date.now()} value={ts} onChange={setTs} />
                        </FocusTrap>
                      }
                    />
                  </Box>
                </Box>
                <Box direction="Column" gap="100">
                  <Text id={dateLabelId} size="L400" priority="400">
                    Date
                  </Text>
                  <Box gap="100" alignItems="Center">
                    <Button
                      size="400"
                      variant="Secondary"
                      fill="Soft"
                      outlined
                      radii="300"
                      aria-labelledby={dateLabelId}
                      aria-haspopup="dialog"
                      aria-expanded={!!datePickerCords}
                      after={<Icon size="100" src={Icons.ArrowUpDown} />}
                      onClick={handleDatePicker}
                    >
                      <Text size="B300" style={{ fontVariantNumeric: 'tabular-nums' }}>
                        {timeDayMonthYear(ts)}
                      </Text>
                    </Button>
                    <PopOut
                      anchor={datePickerCords}
                      offset={4}
                      position="Bottom"
                      align="Center"
                      content={
                        <FocusTrap
                          focusTrapOptions={{
                            initialFocus: false,
                            onDeactivate: () => setDatePickerCords(undefined),
                            clickOutsideDeactivates: true,
                            isKeyForward: (evt: KeyboardEvent) =>
                              evt.key === 'ArrowDown' || evt.key === 'ArrowRight',
                            isKeyBackward: (evt: KeyboardEvent) =>
                              evt.key === 'ArrowUp' || evt.key === 'ArrowLeft',
                            escapeDeactivates: stopPropagation,
                          }}
                        >
                          <DatePicker min={createTs} max={Date.now()} value={ts} onChange={setTs} />
                        </FocusTrap>
                      }
                    />
                  </Box>
                </Box>
              </Box>
              <Box direction="Column" gap="100">
                <Text size="L400">Preset</Text>
                <Box gap="200">
                  {createTs < todayTs && (
                    <Button
                      size="300"
                      variant={ts === todayTs ? 'Success' : 'Secondary'}
                      fill="Soft"
                      outlined
                      radii="300"
                      aria-pressed={ts === todayTs}
                      before={ts === todayTs ? <Icon size="50" src={Icons.Check} /> : undefined}
                      onClick={handleToday}
                    >
                      <Text size="B300">Today</Text>
                    </Button>
                  )}
                  {createTs < yesterdayTs && (
                    <Button
                      size="300"
                      variant={ts === yesterdayTs ? 'Success' : 'Secondary'}
                      fill="Soft"
                      outlined
                      radii="300"
                      aria-pressed={ts === yesterdayTs}
                      before={ts === yesterdayTs ? <Icon size="50" src={Icons.Check} /> : undefined}
                      onClick={handleYesterday}
                    >
                      <Text size="B300">Yesterday</Text>
                    </Button>
                  )}
                  <Button
                    size="300"
                    variant={ts === createTs ? 'Success' : 'Secondary'}
                    fill="Soft"
                    outlined
                    radii="300"
                    aria-pressed={ts === createTs}
                    before={ts === createTs ? <Icon size="50" src={Icons.Check} /> : undefined}
                    onClick={handleBeginning}
                  >
                    <Text size="B300">Beginning</Text>
                  </Button>
                </Box>
              </Box>
              {timestampState.status === AsyncStatus.Error && (
                <InlineMessage tone="critical">
                  {composerErrorMessage(
                    timestampState.error,
                    'Synara could not find a message at that time. Try again.'
                  )}
                </InlineMessage>
              )}
              <Button
                type="submit"
                variant="Primary"
                fill="Solid"
                before={
                  timestampState.status === AsyncStatus.Loading ? (
                    <Spinner fill="Solid" variant="Primary" size="200" />
                  ) : undefined
                }
                disabled={
                  timestampState.status === AsyncStatus.Loading ||
                  timestampState.status === AsyncStatus.Success
                }
                aria-disabled={
                  timestampState.status === AsyncStatus.Loading ||
                  timestampState.status === AsyncStatus.Success
                }
                onClick={handleSubmit}
              >
                <Text size="B400">Open Timeline</Text>
              </Button>
            </Box>
          </Dialog>
        </FocusTrap>
      </OverlayCenter>
    </Overlay>
  );
}
