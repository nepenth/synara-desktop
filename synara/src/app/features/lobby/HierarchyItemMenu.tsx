import React, { MouseEventHandler, useCallback, useEffect, useState } from 'react';
import FocusTrap from '../../components/FocusTrap';
import {
  Box,
  IconButton,
  Icon,
  Icons,
  PopOut,
  Menu,
  MenuItem,
  Text,
  RectCords,
  config,
  Line,
  Spinner,
  toRem,
} from 'folds';
import { HierarchyItem } from '../../hooks/useSpaceHierarchy';
import { MSpaceChildContent } from '../../../types/matrix/room';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { removeSpaceChild, setSpaceChild } from './nativeSpaceChild';
import { ConfirmDialog } from '../../components/confirm-dialog';
import { showToast } from '../../components/toast';
import { UseStateProvider } from '../../components/UseStateProvider';
import { LeaveSpacePrompt } from '../../components/leave-space-prompt';
import { LeaveRoomPrompt } from '../../components/leave-room-prompt';
import { stopPropagation } from '../../utils/keyboard';
import { useOpenRoomSettings } from '../../state/hooks/roomSettings';
import { useSpaceOptionally } from '../../hooks/useSpace';
import { useOpenSpaceSettings } from '../../state/hooks/spaceSettings';
import { IPowerLevels } from '../../hooks/usePowerLevels';
import { getRoomPermissionsAPI } from '../../hooks/useRoomPermissions';
import { InviteUserPrompt } from '../../components/invite-user-prompt';
import * as depthCss from '../../styles/Depth.css';

import { getNativeRoom } from '../../native/nativeSession';
type HierarchyItemWithParent = HierarchyItem & {
  parentId: string;
};

function SuggestMenuItem({
  item,
  requestClose,
}: {
  item: HierarchyItemWithParent;
  requestClose: () => void;
}) {
  const { roomId, parentId, content } = item;

  const [toggleState, handleToggleSuggested] = useAsyncCallback(
    useCallback(() => {
      const newContent: MSpaceChildContent = { ...content, suggested: !content.suggested };
      return setSpaceChild(parentId, roomId, newContent);
    }, [parentId, roomId, content])
  );

  useEffect(() => {
    if (toggleState.status === AsyncStatus.Success) {
      requestClose();
    } else if (toggleState.status === AsyncStatus.Error) {
      showToast('Could not update suggested status. Try again.', { tone: 'critical' });
    }
  }, [requestClose, toggleState]);

  return (
    <MenuItem
      variant="Surface"
      fill="None"
      onClick={handleToggleSuggested}
      size="300"
      radii="300"
      before={toggleState.status === AsyncStatus.Loading && <Spinner size="100" />}
      disabled={toggleState.status === AsyncStatus.Loading}
    >
      <Text as="span" size="T300" truncate>
        {content.suggested ? 'Unset Suggested' : 'Set Suggested'}
      </Text>
    </MenuItem>
  );
}

function RemoveMenuItem({
  item,
  requestClose,
}: {
  item: HierarchyItemWithParent;
  requestClose: () => void;
}) {
  const { roomId, parentId } = item;
  const [confirmOpen, setConfirmOpen] = useState(false);

  const [removeState, handleRemove] = useAsyncCallback(
    useCallback(() => removeSpaceChild(parentId, roomId), [parentId, roomId])
  );

  useEffect(() => {
    if (removeState.status === AsyncStatus.Success) {
      setConfirmOpen(false);
      requestClose();
    }
  }, [requestClose, removeState]);

  return (
    <>
      <MenuItem
        onClick={() => setConfirmOpen(true)}
        variant="Critical"
        fill="None"
        size="300"
        radii="300"
        before={
          removeState.status === AsyncStatus.Loading ? (
            <Spinner variant="Critical" fill="Soft" size="100" />
          ) : (
            <Icon size="100" src={Icons.Delete} />
          )
        }
        disabled={removeState.status === AsyncStatus.Loading}
      >
        <Text as="span" size="T300" truncate>
          Remove
        </Text>
      </MenuItem>
      {confirmOpen && (
        <ConfirmDialog
          title="Remove from space?"
          description="This removes the item from this space hierarchy. Members in the room are not affected."
          confirmLabel="Remove"
          busyLabel="Removing…"
          tone="critical"
          busy={removeState.status === AsyncStatus.Loading}
          error={
            removeState.status === AsyncStatus.Error
              ? (removeState.error instanceof Error ? removeState.error.message : undefined) ||
                'Could not remove this item from the space. Try again.'
              : undefined
          }
          onConfirm={() => {
            handleRemove();
          }}
          onCancel={() => setConfirmOpen(false)}
        />
      )}
    </>
  );
}

function InviteMenuItem({
  item,
  requestClose,
  disabled,
}: {
  item: HierarchyItemWithParent;
  requestClose: () => void;
  disabled?: boolean;
}) {
  const room = getNativeRoom(item.roomId);
  const [invitePrompt, setInvitePrompt] = useState(false);

  const handleInvite = () => {
    setInvitePrompt(true);
  };

  return (
    <>
      <MenuItem
        onClick={handleInvite}
        variant="Surface"
        fill="None"
        size="300"
        radii="300"
        className={depthCss.quietInteractiveSurface}
        aria-pressed={invitePrompt}
        disabled={disabled || !room}
      >
        <Text as="span" size="T300" truncate>
          Invite
        </Text>
      </MenuItem>
      {invitePrompt && room && (
        <InviteUserPrompt
          room={room}
          requestClose={() => {
            setInvitePrompt(false);
            requestClose();
          }}
        />
      )}
    </>
  );
}

function SettingsMenuItem({
  item,
  requestClose,
  disabled,
}: {
  item: HierarchyItemWithParent;
  requestClose: () => void;
  disabled?: boolean;
}) {
  const openRoomSettings = useOpenRoomSettings();
  const openSpaceSettings = useOpenSpaceSettings();
  const space = useSpaceOptionally();

  const handleSettings = () => {
    if ('space' in item) {
      openSpaceSettings(item.roomId, item.parentId);
    } else {
      openRoomSettings(item.roomId, space?.roomId);
    }
    requestClose();
  };

  return (
    <MenuItem
      variant="Surface"
      fill="None"
      onClick={handleSettings}
      size="300"
      radii="300"
      disabled={disabled}
    >
      <Text as="span" size="T300" truncate>
        Settings
      </Text>
    </MenuItem>
  );
}

type HierarchyItemMenuProps = {
  item: HierarchyItem & {
    parentId: string;
  };
  joined: boolean;
  powerLevels?: IPowerLevels;
  canEditChild: boolean;
  pinned?: boolean;
  onTogglePin?: (roomId: string) => void;
  onMoveUp?: () => void;
  onMoveDown?: () => void;
};
export function HierarchyItemMenu({
  item,
  joined,
  powerLevels,
  canEditChild,
  pinned,
  onTogglePin,
  onMoveUp,
  onMoveDown,
}: HierarchyItemMenuProps) {
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();

  const canInvite = (): boolean => {
    if (!powerLevels) return false;
    const permissions = getRoomPermissionsAPI(powerLevels);

    return permissions.action('invite');
  };

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  const handleRequestClose = useCallback(() => setMenuAnchor(undefined), []);

  if (!joined && !canEditChild) {
    return null;
  }

  return (
    <Box gap="200" alignItems="Center" shrink="No">
      <IconButton
        onClick={handleOpenMenu}
        size="300"
        variant="SurfaceVariant"
        fill="None"
        radii="300"
        aria-label="More options"
        aria-pressed={!!menuAnchor}
      >
        <Icon size="50" src={Icons.VerticalDots} />
      </IconButton>
      {menuAnchor && (
        <PopOut
          anchor={menuAnchor}
          position="Bottom"
          align="End"
          content={
            <FocusTrap
              focusTrapOptions={{
                initialFocus: false,
                onDeactivate: () => setMenuAnchor(undefined),
                clickOutsideDeactivates: true,
                isKeyForward: (evt: KeyboardEvent) => evt.key === 'ArrowDown',
                isKeyBackward: (evt: KeyboardEvent) => evt.key === 'ArrowUp',
                escapeDeactivates: stopPropagation,
              }}
            >
              <Menu style={{ maxWidth: toRem(150), width: '100vw' }}>
                {joined && (
                  <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
                    {onTogglePin && (
                      <MenuItem
                        variant="Surface"
                        fill="None"
                        size="300"
                        radii="300"
                        onClick={() => {
                          onTogglePin(item.roomId);
                          handleRequestClose();
                        }}
                      >
                        <Text as="span" size="T300" truncate>
                          {pinned ? 'Unpin from Sidebar' : 'Pin to Sidebar'}
                        </Text>
                      </MenuItem>
                    )}
                    <InviteMenuItem
                      item={item}
                      requestClose={handleRequestClose}
                      disabled={!canInvite()}
                    />
                    <SettingsMenuItem item={item} requestClose={handleRequestClose} />
                    <UseStateProvider initial={false}>
                      {(promptLeave, setPromptLeave) => (
                        <>
                          <MenuItem
                            onClick={() => setPromptLeave(true)}
                            variant="Critical"
                            fill="None"
                            size="300"
                            after={<Icon size="100" src={Icons.ArrowGoLeft} />}
                            radii="300"
                            aria-pressed={promptLeave}
                          >
                            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                              Leave
                            </Text>
                          </MenuItem>
                          {promptLeave &&
                            ('space' in item ? (
                              <LeaveSpacePrompt
                                roomId={item.roomId}
                                onDone={handleRequestClose}
                                onCancel={() => setPromptLeave(false)}
                              />
                            ) : (
                              <LeaveRoomPrompt
                                roomId={item.roomId}
                                onDone={handleRequestClose}
                                onCancel={() => setPromptLeave(false)}
                              />
                            ))}
                        </>
                      )}
                    </UseStateProvider>
                  </Box>
                )}
                {joined && canEditChild && (
                  <Line size="300" variant="Surface" direction="Horizontal" />
                )}
                {canEditChild && (
                  <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
                    {onMoveUp && (
                      <MenuItem
                        variant="Surface"
                        fill="None"
                        size="300"
                        radii="300"
                        before={<Icon size="100" src={Icons.ChevronTop} />}
                        onClick={() => {
                          onMoveUp();
                          handleRequestClose();
                        }}
                      >
                        <Text as="span" size="T300" truncate>
                          Move up
                        </Text>
                      </MenuItem>
                    )}
                    {onMoveDown && (
                      <MenuItem
                        variant="Surface"
                        fill="None"
                        size="300"
                        radii="300"
                        before={<Icon size="100" src={Icons.ChevronBottom} />}
                        onClick={() => {
                          onMoveDown();
                          handleRequestClose();
                        }}
                      >
                        <Text as="span" size="T300" truncate>
                          Move down
                        </Text>
                      </MenuItem>
                    )}
                    <SuggestMenuItem item={item} requestClose={handleRequestClose} />
                    <RemoveMenuItem item={item} requestClose={handleRequestClose} />
                  </Box>
                )}
              </Menu>
            </FocusTrap>
          }
        />
      )}
    </Box>
  );
}
