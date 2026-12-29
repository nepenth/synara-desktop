import type { RoomReading } from '../../utils/room';
import React, { MouseEventHandler, useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import FocusTrap from '../FocusTrap';
import { isKeyHotkey } from 'is-hotkey';

import {
  Icon,
  Icons,
  Avatar,
  Box,
  Chip,
  Line,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Scroll,
  Spinner,
  Text,
} from '../ui';
import { config, toRem, color } from '../../theme';
import { getMxIdServer } from '../../utils/matrix';
import { useCloseUserRoomProfile } from '../../state/hooks/userRoomProfile';
import { stopPropagation } from '../../utils/keyboard';
import { copyToClipboard } from '../../utils/dom';
import { getExploreServerPath } from '../../pages/pathUtils';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { factoryRoomIdByAtoZ } from '../../utils/sort';
import { useMutualRooms, useMutualRoomsSupport } from '../../hooks/useMutualRooms';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { useDirectRooms } from '../../pages/client/direct/useDirectRooms';
import { useAllJoinedRoomsSet, useGetRoom } from '../../hooks/useGetRoom';
import { openExternalUrl } from '../../utils/appLinks';
import { RoomAvatar, RoomIcon } from '../room-avatar';
import { getDirectRoomAvatarUrl, getRoomAvatarUrl } from '../../utils/room';
import { nameInitials } from '../../utils/common';
import { getMatrixToUser } from '../../plugins/matrix-to';
import { useTimeoutToggle } from '../../hooks/useTimeoutToggle';
import { CutoutCard } from '../cutout-card';
import { SettingTile } from '../setting-tile';
import { normalizeRoomJoinRulePresentation } from '../../features/matrix-dto/roomJoinRule';
import { ConfirmDialog } from '../confirm-dialog';
import {
  nativeIgnoredUsersIgnore,
  nativeIgnoredUsersSnapshot,
  nativeIgnoredUsersUnignore,
} from '../../features/settings/account/nativeIgnoredUsers';
import { getSafeMyUserId } from '../../state/nativeIdentity';

export function ServerChip({ server }: { server: string }) {
  const myServer = getMxIdServer(getSafeMyUserId());
  const navigate = useNavigate();
  const closeProfile = useCloseUserRoomProfile();
  const [copied, setCopied] = useTimeoutToggle();

  const [cords, setCords] = useState<RectCords>();

  const open: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setCords(evt.currentTarget.getBoundingClientRect());
  };

  const close = () => setCords(undefined);

  return (
    <PopOut
      anchor={cords}
      position="Bottom"
      align="Start"
      offset={4}
      content={
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            onDeactivate: close,
            clickOutsideDeactivates: true,
            escapeDeactivates: stopPropagation,
            isKeyForward: (evt: KeyboardEvent) => isKeyHotkey('arrowdown', evt),
            isKeyBackward: (evt: KeyboardEvent) => isKeyHotkey('arrowup', evt),
          }}
        >
          <Menu>
            <div style={{ padding: config.space.S100 }}>
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                onClick={() => {
                  copyToClipboard(server);
                  setCopied();
                  close();
                }}
              >
                <Text size="B300">Copy Server</Text>
              </MenuItem>
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                onClick={() => {
                  navigate(getExploreServerPath(server));
                  closeProfile();
                }}
              >
                <Text size="B300">Explore Community</Text>
              </MenuItem>
            </div>
            <Line size="300" />
            <div style={{ padding: config.space.S100 }}>
              <MenuItem
                variant={myServer === server ? 'Surface' : 'Critical'}
                fill="None"
                size="300"
                radii="300"
                onClick={() => {
                  void openExternalUrl(`https://${server}`);
                  close();
                }}
              >
                <Text size="B300">Open in Browser</Text>
              </MenuItem>
            </div>
          </Menu>
        </FocusTrap>
      }
    >
      <Chip
        variant={myServer === server ? 'SurfaceVariant' : 'Warning'}
        radii="Pill"
        before={
          cords ? (
            <Icon size="50" src={Icons.ChevronBottom} />
          ) : (
            <Icon size="50" src={copied ? Icons.Check : Icons.Server} />
          )
        }
        onClick={open}
        aria-pressed={!!cords}
      >
        <Text size="B300" truncate>
          {server}
        </Text>
      </Chip>
    </PopOut>
  );
}

export function ShareChip({ userId }: { userId: string }) {
  const [cords, setCords] = useState<RectCords>();

  const [copied, setCopied] = useTimeoutToggle();

  const open: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setCords(evt.currentTarget.getBoundingClientRect());
  };

  const close = () => setCords(undefined);

  return (
    <PopOut
      anchor={cords}
      position="Bottom"
      align="Start"
      offset={4}
      content={
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            onDeactivate: close,
            clickOutsideDeactivates: true,
            escapeDeactivates: stopPropagation,
            isKeyForward: (evt: KeyboardEvent) => isKeyHotkey('arrowdown', evt),
            isKeyBackward: (evt: KeyboardEvent) => isKeyHotkey('arrowup', evt),
          }}
        >
          <Menu>
            <div style={{ padding: config.space.S100 }}>
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                onClick={() => {
                  copyToClipboard(userId);
                  setCopied();
                  close();
                }}
              >
                <Text size="B300">Copy User ID</Text>
              </MenuItem>
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                onClick={() => {
                  copyToClipboard(getMatrixToUser(userId));
                  setCopied();
                  close();
                }}
              >
                <Text size="B300">Copy User Link</Text>
              </MenuItem>
            </div>
          </Menu>
        </FocusTrap>
      }
    >
      <Chip
        variant={copied ? 'Success' : 'SurfaceVariant'}
        radii="Pill"
        before={
          cords ? (
            <Icon size="50" src={Icons.ChevronBottom} />
          ) : (
            <Icon size="50" src={copied ? Icons.Check : Icons.Link} />
          )
        }
        onClick={open}
        aria-pressed={!!cords}
      >
        <Text size="B300" truncate>
          Share
        </Text>
      </Chip>
    </PopOut>
  );
}

type MutualRoomsData = {
  rooms: RoomReading[];
  spaces: RoomReading[];
  directs: RoomReading[];
};

export function MutualRoomsChip({ userId }: { userId: string }) {
  const mutualRoomSupported = useMutualRoomsSupport();
  const mutualRoomsState = useMutualRooms(userId);
  const { navigateRoom, navigateSpace } = useRoomNavigate();
  const closeUserRoomProfile = useCloseUserRoomProfile();
  const directs = useDirectRooms();

  const allJoinedRooms = useAllJoinedRoomsSet();
  const getRoom = useGetRoom(allJoinedRooms);

  const [cords, setCords] = useState<RectCords>();

  const open: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setCords(evt.currentTarget.getBoundingClientRect());
  };

  const close = () => setCords(undefined);

  const mutual: MutualRoomsData = useMemo(() => {
    const data: MutualRoomsData = {
      rooms: [],
      spaces: [],
      directs: [],
    };

    if (mutualRoomsState.status === AsyncStatus.Success) {
      const mutualRooms = mutualRoomsState.data
        .sort(factoryRoomIdByAtoZ())
        .map(getRoom)
        .filter((room) => !!room);
      mutualRooms.forEach((room) => {
        if (room.isSpaceRoom()) {
          data.spaces.push(room);
          return;
        }
        if (directs.includes(room.roomId)) {
          data.directs.push(room);
          return;
        }
        data.rooms.push(room);
      });
    }
    return data;
  }, [mutualRoomsState, getRoom, directs]);

  if (
    userId === getSafeMyUserId() ||
    !mutualRoomSupported ||
    mutualRoomsState.status === AsyncStatus.Error
  ) {
    return null;
  }

  const renderItem = (room: RoomReading) => {
    const { roomId } = room;
    const dm = directs.includes(roomId);

    return (
      <MenuItem
        key={roomId}
        variant="Surface"
        fill="None"
        size="300"
        radii="300"
        style={{ paddingLeft: config.space.S100 }}
        onClick={() => {
          if (room.isSpaceRoom()) {
            navigateSpace(roomId);
          } else {
            navigateRoom(roomId);
          }
          closeUserRoomProfile();
        }}
        before={
          <Avatar size="200" radii={dm ? '400' : '300'}>
            {dm || room.isSpaceRoom() ? (
              <RoomAvatar
                roomId={room.roomId}
                src={dm ? getDirectRoomAvatarUrl(room, 96) : getRoomAvatarUrl(room, 96)}
                alt={room.name}
                renderFallback={() => (
                  <Text as="span" size="H6">
                    {nameInitials(room.name)}
                  </Text>
                )}
              />
            ) : (
              <RoomIcon
                size="100"
                joinRule={normalizeRoomJoinRulePresentation(room.getJoinRule())}
                roomType={room.getType()}
              />
            )}
          </Avatar>
        }
      >
        <Text size="B300" truncate>
          {room.name}
        </Text>
      </MenuItem>
    );
  };

  return (
    <PopOut
      anchor={cords}
      position="Bottom"
      align="Start"
      offset={4}
      content={
        mutualRoomsState.status === AsyncStatus.Success ? (
          <FocusTrap
            focusTrapOptions={{
              initialFocus: false,
              onDeactivate: close,
              clickOutsideDeactivates: true,
              escapeDeactivates: stopPropagation,
              isKeyForward: (evt: KeyboardEvent) => isKeyHotkey('arrowdown', evt),
              isKeyBackward: (evt: KeyboardEvent) => isKeyHotkey('arrowup', evt),
            }}
          >
            <Menu
              style={{
                display: 'flex',
                maxWidth: toRem(200),
                maxHeight: '80vh',
              }}
            >
              <Box grow="Yes">
                <Scroll size="300" hideTrack>
                  <Box
                    direction="Column"
                    gap="400"
                    style={{ padding: config.space.S200, paddingRight: 0 }}
                  >
                    {mutual.spaces.length > 0 && (
                      <Box direction="Column" gap="100">
                        <Text style={{ paddingLeft: config.space.S100 }} size="L400">
                          Spaces
                        </Text>
                        {mutual.spaces.map(renderItem)}
                      </Box>
                    )}
                    {mutual.rooms.length > 0 && (
                      <Box direction="Column" gap="100">
                        <Text style={{ paddingLeft: config.space.S100 }} size="L400">
                          Rooms
                        </Text>
                        {mutual.rooms.map(renderItem)}
                      </Box>
                    )}
                    {mutual.directs.length > 0 && (
                      <Box direction="Column" gap="100">
                        <Text style={{ paddingLeft: config.space.S100 }} size="L400">
                          Direct Messages
                        </Text>
                        {mutual.directs.map(renderItem)}
                      </Box>
                    )}
                  </Box>
                </Scroll>
              </Box>
            </Menu>
          </FocusTrap>
        ) : null
      }
    >
      <Chip
        variant="SurfaceVariant"
        radii="Pill"
        before={mutualRoomsState.status === AsyncStatus.Loading && <Spinner size="50" />}
        disabled={
          mutualRoomsState.status !== AsyncStatus.Success || mutualRoomsState.data.length === 0
        }
        onClick={open}
        aria-pressed={!!cords}
      >
        <Text size="B300">
          {mutualRoomsState.status === AsyncStatus.Success &&
            `${mutualRoomsState.data.length} Mutual Rooms`}
          {mutualRoomsState.status === AsyncStatus.Loading && 'Mutual Rooms'}
        </Text>
      </Chip>
    </PopOut>
  );
}

export function IgnoredUserAlert() {
  return (
    <CutoutCard style={{ padding: config.space.S200 }} variant="Critical">
      <SettingTile>
        <Box direction="Column" gap="200">
          <Box gap="200" justifyContent="SpaceBetween">
            <Text size="L400">Ignored User</Text>
          </Box>
          <Box direction="Column">
            <Text size="T200">You do not receive any messages or invites from this user.</Text>
          </Box>
        </Box>
      </SettingTile>
    </CutoutCard>
  );
}

export function OptionsChip({ userId }: { userId: string }) {
  const [cords, setCords] = useState<RectCords>();
  const [nativeIgnoredIds, setNativeIgnoredIds] = useState<string[] | null>(null);
  const [ignoredLoadFailed, setIgnoredLoadFailed] = useState(false);
  const [ignoredLoadAttempt, setIgnoredLoadAttempt] = useState(0);

  const open: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setCords(evt.currentTarget.getBoundingClientRect());
    // Reopening the menu retries a failed ignore-status check.
    if (ignoredLoadFailed) setIgnoredLoadAttempt((attempt) => attempt + 1);
  };

  const close = () => setCords(undefined);

  useEffect(() => {
    let disposed = false;
    setIgnoredLoadFailed(false);
    void nativeIgnoredUsersSnapshot()
      .then((ids) => {
        if (!disposed) setNativeIgnoredIds(ids);
      })
      .catch(() => {
        // Unknown is not "not ignored": keep the toggle disabled and say why.
        if (!disposed) setIgnoredLoadFailed(true);
      });
    return () => {
      disposed = true;
    };
  }, [userId, ignoredLoadAttempt]);
  const ignoreKnown = nativeIgnoredIds !== null;
  const ignored = (nativeIgnoredIds ?? []).includes(userId);

  const [ignoreState, toggleIgnore] = useAsyncCallback(
    useCallback(async () => {
      if (ignored) await nativeIgnoredUsersUnignore(userId);
      else await nativeIgnoredUsersIgnore(userId);
      setNativeIgnoredIds((current) => {
        const ids = (current ?? []).filter((id) => id !== userId);
        return ignored ? ids : [...ids, userId];
      });
      // The toggle already succeeded; a failed refresh keeps the local result.
      nativeIgnoredUsersSnapshot().then(setNativeIgnoredIds, () => {});
    }, [userId, ignored])
  );
  const [confirmIgnoreOpen, setConfirmIgnoreOpen] = useState(false);
  const ignoring = ignoreState.status === AsyncStatus.Loading;
  const ignoreError =
    ignoreState.status === AsyncStatus.Error
      ? `Couldn't ${ignored ? 'unignore' : 'ignore'} this user. Try again.`
      : undefined;

  return (
    <>
      <PopOut
        anchor={cords}
        position="Bottom"
        align="Start"
        offset={4}
        content={
          <FocusTrap
            focusTrapOptions={{
              initialFocus: false,
              onDeactivate: close,
              clickOutsideDeactivates: true,
              escapeDeactivates: stopPropagation,
              isKeyForward: (evt: KeyboardEvent) => isKeyHotkey('arrowdown', evt),
              isKeyBackward: (evt: KeyboardEvent) => isKeyHotkey('arrowup', evt),
            }}
          >
            <Menu>
              <div style={{ padding: config.space.S100 }}>
                <MenuItem
                  variant="Critical"
                  fill="None"
                  size="300"
                  radii="300"
                  onClick={() => {
                    if (!ignored) {
                      close();
                      setConfirmIgnoreOpen(true);
                      return;
                    }
                    // Close only on success; a failure stays in the menu below.
                    toggleIgnore().then(close, () => {});
                  }}
                  before={
                    ignoring ? (
                      <Spinner variant="Critical" size="50" />
                    ) : (
                      <Icon size="50" src={Icons.Prohibited} />
                    )
                  }
                  disabled={ignoring || !ignoreKnown}
                >
                  <Text size="B300">{ignored ? 'Unignore' : 'Ignore'}</Text>
                </MenuItem>
                {(ignoreError || ignoredLoadFailed) && (
                  <Text
                    as="p"
                    size="T200"
                    role="alert"
                    style={{ padding: config.space.S200, color: color.Critical.Main }}
                  >
                    {ignoreError ?? "Couldn't check whether this user is ignored. Reopen to retry."}
                  </Text>
                )}
              </div>
            </Menu>
          </FocusTrap>
        }
      >
        <Chip
          variant="SurfaceVariant"
          radii="Pill"
          onClick={open}
          aria-label="More options"
          aria-haspopup="menu"
          aria-expanded={!!cords}
        >
          {ignoring ? (
            <Spinner variant="Secondary" size="50" />
          ) : (
            <Icon size="50" src={Icons.HorizontalDots} />
          )}
        </Chip>
      </PopOut>
      {confirmIgnoreOpen && (
        <ConfirmDialog
          title={`Ignore ${userId}?`}
          description="You will no longer see messages or invites from this person. You can unblock them later in Account › Blocked Users."
          confirmLabel="Ignore"
          busyLabel="Ignoring…"
          tone="critical"
          busy={ignoring}
          error={ignoreError}
          onConfirm={() => {
            toggleIgnore().then(
              () => {
                setConfirmIgnoreOpen(false);
                close();
              },
              () => {}
            );
          }}
          onCancel={() => setConfirmIgnoreOpen(false)}
        />
      )}
    </>
  );
}
