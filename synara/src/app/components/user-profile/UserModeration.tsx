import { Box, Button, color, config, Icon, Icons, Spinner, Text, Input } from 'folds';
import React, { useCallback, useRef, useState } from 'react';
import { useRoom } from '../../hooks/useRoom';
import { CutoutCard } from '../cutout-card';
import { SettingTile } from '../setting-tile';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { BreakWord } from '../../styles/Text.css';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { timeDayMonYear, timeHourMinute } from '../../utils/time';
import {
  banUserWithNativeOwner,
  inviteUserWithNativeOwner,
  kickUserWithNativeOwner,
  unbanUserWithNativeOwner,
} from '../nativeRoomModerationOwner';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import { ConfirmDialog } from '../confirm-dialog';
import { composerErrorMessage } from '../../features/room/composerSendError';

type UserKickAlertProps = {
  reason?: string;
  kickedBy?: string;
  ts?: number;
};
export function UserKickAlert({ reason, kickedBy, ts }: UserKickAlertProps) {
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');

  const time = ts ? timeHourMinute(ts, hour24Clock) : undefined;
  const date = ts ? timeDayMonYear(ts, dateFormatString) : undefined;

  return (
    <CutoutCard style={{ padding: config.space.S200 }} variant="Critical">
      <SettingTile>
        <Box direction="Column" gap="200">
          <Box gap="200" justifyContent="SpaceBetween">
            <Text size="L400">Kicked User</Text>
            {time && date && (
              <Text size="T200">
                {date} {time}
              </Text>
            )}
          </Box>
          <Box direction="Column">
            {kickedBy && (
              <Text size="T200">
                Kicked by: <b>{kickedBy}</b>
              </Text>
            )}
            <Text size="T200">
              {reason ? (
                <>
                  Reason: <b>{reason}</b>
                </>
              ) : (
                <i>No Reason Provided.</i>
              )}
            </Text>
          </Box>
        </Box>
      </SettingTile>
    </CutoutCard>
  );
}

type UserBanAlertProps = {
  userId: string;
  reason?: string;
  canUnban?: boolean;
  bannedBy?: string;
  ts?: number;
};
export function UserBanAlert({ userId, reason, canUnban, bannedBy, ts }: UserBanAlertProps) {
  const room = useRoom();
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');

  const time = ts ? timeHourMinute(ts, hour24Clock) : undefined;
  const date = ts ? timeDayMonYear(ts, dateFormatString) : undefined;

  const [unbanState, unban] = useAsyncCallback<undefined, Error, []>(
    useCallback(async () => {
      await unbanUserWithNativeOwner(
        room.roomId,
        userId,
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
    }, [room, userId])
  );
  const banning = unbanState.status === AsyncStatus.Loading;
  const error = unbanState.status === AsyncStatus.Error;

  return (
    <CutoutCard style={{ padding: config.space.S200 }} variant="Critical">
      <SettingTile>
        <Box direction="Column" gap="200">
          <Box gap="200" justifyContent="SpaceBetween">
            <Text size="L400">Banned User</Text>
            {time && date && (
              <Text size="T200">
                {date} {time}
              </Text>
            )}
          </Box>
          <Box direction="Column">
            {bannedBy && (
              <Text size="T200">
                Banned by: <b>{bannedBy}</b>
              </Text>
            )}
            <Text size="T200">
              {reason ? (
                <>
                  Reason: <b>{reason}</b>
                </>
              ) : (
                <i>No Reason Provided.</i>
              )}
            </Text>
          </Box>
          {error && (
            <Text className={BreakWord} size="T200" style={{ color: color.Critical.Main }}>
              <b>
                {composerErrorMessage(
                  unbanState.error,
                  'Synara could not unban this person. Try again.'
                )}
              </b>
            </Text>
          )}
          {canUnban && (
            <Button
              size="300"
              variant="Critical"
              radii="300"
              onClick={unban}
              before={banning && <Spinner size="100" variant="Critical" fill="Solid" />}
              disabled={banning}
            >
              <Text size="B300">Unban</Text>
            </Button>
          )}
        </Box>
      </SettingTile>
    </CutoutCard>
  );
}

type UserInviteAlertProps = {
  userId: string;
  reason?: string;
  canKick?: boolean;
  invitedBy?: string;
  ts?: number;
};
export function UserInviteAlert({ userId, reason, canKick, invitedBy, ts }: UserInviteAlertProps) {
  const room = useRoom();
  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');

  const time = ts ? timeHourMinute(ts, hour24Clock) : undefined;
  const date = ts ? timeDayMonYear(ts, dateFormatString) : undefined;

  const [kickState, kick] = useAsyncCallback<undefined, Error, []>(
    useCallback(async () => {
      await kickUserWithNativeOwner(
        room.roomId,
        userId,
        undefined,
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
    }, [room, userId])
  );
  const kicking = kickState.status === AsyncStatus.Loading;
  const error = kickState.status === AsyncStatus.Error;

  return (
    <CutoutCard style={{ padding: config.space.S200 }} variant="Success">
      <SettingTile>
        <Box direction="Column" gap="200">
          <Box gap="200" justifyContent="SpaceBetween">
            <Text size="L400">Invited User</Text>
            {time && date && (
              <Text size="T200">
                {date} {time}
              </Text>
            )}
          </Box>
          <Box direction="Column">
            {invitedBy && (
              <Text size="T200">
                Invited by: <b>{invitedBy}</b>
              </Text>
            )}
            <Text size="T200">
              {reason ? (
                <>
                  Reason: <b>{reason}</b>
                </>
              ) : (
                <i>No Reason Provided.</i>
              )}
            </Text>
          </Box>
          {error && (
            <Text className={BreakWord} size="T200" style={{ color: color.Critical.Main }}>
              <b>
                {composerErrorMessage(
                  kickState.error,
                  'Synara could not remove this person. Try again.'
                )}
              </b>
            </Text>
          )}
          {canKick && <UserInviteCancelButton kicking={kicking} onConfirm={kick} />}
        </Box>
      </SettingTile>
    </CutoutCard>
  );
}

function UserInviteCancelButton({
  kicking,
  onConfirm,
}: {
  kicking: boolean;
  onConfirm: () => void;
}) {
  const [confirmOpen, setConfirmOpen] = useState(false);
  return (
    <>
      <Button
        size="300"
        variant="Critical"
        fill="Soft"
        outlined
        radii="300"
        onClick={() => setConfirmOpen(true)}
        before={kicking && <Spinner size="100" variant="Critical" fill="Soft" />}
        disabled={kicking}
        data-testid="member-option-cancel-invite"
      >
        <Text size="B300">Cancel Invite</Text>
      </Button>
      {confirmOpen && (
        <ConfirmDialog
          title="Cancel invite?"
          description="This will withdraw their pending invitation to this room."
          confirmLabel="Cancel invite"
          busyLabel="Cancelling…"
          tone="critical"
          busy={kicking}
          onConfirm={onConfirm}
          onCancel={() => setConfirmOpen(false)}
        />
      )}
    </>
  );
}

type ConfirmAction = 'remove' | 'ban' | 'cancel-invite' | 'deny-knock';

type ModerationConfirmDialogProps = {
  action: ConfirmAction;
  busy?: boolean;
  error?: string;
  onCancel: () => void;
  onConfirm: () => void;
};
function ModerationConfirmDialog({
  action,
  busy,
  error,
  onCancel,
  onConfirm,
}: ModerationConfirmDialogProps) {
  let title = 'Remove from room';
  let body = 'They will be removed from this room and can rejoin if the room allows it.';
  let confirm = 'Remove from room';
  if (action === 'ban') {
    title = 'Ban from room';
    body = 'They will be removed and will not be able to rejoin until they are unbanned.';
    confirm = 'Ban from room';
  } else if (action === 'cancel-invite') {
    title = 'Cancel invite';
    body = 'This will withdraw their pending invitation to this room.';
    confirm = 'Cancel invite';
  } else if (action === 'deny-knock') {
    title = 'Deny knock';
    body = 'This will reject their request to join this room.';
    confirm = 'Deny knock';
  }

  return (
    <ConfirmDialog
      title={title}
      description={body}
      confirmLabel={confirm}
      busy={busy}
      error={error}
      tone="critical"
      onConfirm={onConfirm}
      onCancel={onCancel}
    />
  );
}

type UserModerationProps = {
  userId: string;
  canKick: boolean;
  canBan: boolean;
  canInvite: boolean;
  canCancelInvite?: boolean;
  canAcceptKnock?: boolean;
  canDenyKnock?: boolean;
};
export function UserModeration({
  userId,
  canKick,
  canBan,
  canInvite,
  canCancelInvite = false,
  canAcceptKnock = false,
  canDenyKnock = false,
}: UserModerationProps) {
  const room = useRoom();
  const reasonInputRef = useRef<HTMLInputElement>(null);
  const [confirmAction, setConfirmAction] = useState<ConfirmAction>();

  const getReason = useCallback((): string | undefined => {
    const reason = reasonInputRef.current?.value.trim() || undefined;
    if (reasonInputRef.current) {
      reasonInputRef.current.value = '';
    }
    return reason;
  }, []);

  const [kickState, kick] = useAsyncCallback<undefined, Error, []>(
    useCallback(async () => {
      await kickUserWithNativeOwner(
        room.roomId,
        userId,
        getReason(),
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
    }, [room, userId, getReason])
  );

  const [banState, ban] = useAsyncCallback<undefined, Error, []>(
    useCallback(async () => {
      await banUserWithNativeOwner(
        room.roomId,
        userId,
        getReason(),
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
    }, [room, userId, getReason])
  );

  const [inviteState, invite] = useAsyncCallback<undefined, Error, []>(
    useCallback(async () => {
      await inviteUserWithNativeOwner(
        room.roomId,
        userId,
        getReason(),
        isSynaraDesktop(),
        invokeDesktopWithAvailability
      );
    }, [room, userId, getReason])
  );

  const disabled =
    kickState.status === AsyncStatus.Loading ||
    banState.status === AsyncStatus.Loading ||
    inviteState.status === AsyncStatus.Loading;

  if (!canBan && !canKick && !canInvite && !canCancelInvite && !canAcceptKnock && !canDenyKnock) {
    return null;
  }

  const confirmCopy = confirmAction;
  const confirmBusy =
    confirmCopy === 'ban'
      ? banState.status === AsyncStatus.Loading
      : kickState.status === AsyncStatus.Loading;
  const confirmError =
    confirmCopy === 'ban'
      ? banState.status === AsyncStatus.Error
        ? composerErrorMessage(banState.error, 'Synara could not ban this person. Try again.')
        : undefined
      : kickState.status === AsyncStatus.Error
        ? composerErrorMessage(kickState.error, 'Synara could not remove this person. Try again.')
        : undefined;

  return (
    <Box direction="Column" gap="400">
      {confirmCopy && (
        <ModerationConfirmDialog
          action={confirmCopy}
          busy={confirmBusy}
          error={confirmError}
          onCancel={() => setConfirmAction(undefined)}
          onConfirm={() => {
            const action = confirmAction;
            if (action === 'ban') {
              void ban().then(() => setConfirmAction(undefined));
            } else if (
              action === 'deny-knock' ||
              action === 'cancel-invite' ||
              action === 'remove'
            ) {
              void kick().then(() => setConfirmAction(undefined));
            }
          }}
        />
      )}
      <Box direction="Column" gap="200">
        <Box grow="Yes" direction="Column" gap="100">
          <Text as="label" htmlFor="user-moderation-reason" size="L400">
            Moderation reason
          </Text>
          <Input
            id="user-moderation-reason"
            ref={reasonInputRef}
            aria-label="Moderation reason"
            placeholder="Reason"
            size="300"
            variant="Secondary"
            outlined
            radii="300"
            disabled={disabled}
          />
          {kickState.status === AsyncStatus.Error && (
            <Text style={{ color: color.Critical.Main }} className={BreakWord} size="T200">
              <b>
                {composerErrorMessage(
                  kickState.error,
                  'Synara could not remove this person. Try again.'
                )}
              </b>
            </Text>
          )}
          {banState.status === AsyncStatus.Error && (
            <Text style={{ color: color.Critical.Main }} className={BreakWord} size="T200">
              <b>
                {composerErrorMessage(
                  banState.error,
                  'Synara could not ban this person. Try again.'
                )}
              </b>
            </Text>
          )}
          {inviteState.status === AsyncStatus.Error && (
            <Text style={{ color: color.Critical.Main }} className={BreakWord} size="T200">
              <b>
                {composerErrorMessage(
                  inviteState.error,
                  'Synara could not invite this person. Try again.'
                )}
              </b>
            </Text>
          )}
        </Box>
        <Box shrink="No" gap="200" wrap="Wrap">
          {canInvite && (
            <Button
              style={{ flexGrow: 1 }}
              size="300"
              variant="Secondary"
              fill="Soft"
              radii="300"
              before={
                inviteState.status === AsyncStatus.Loading ? (
                  <Spinner size="50" variant="Secondary" fill="Soft" />
                ) : (
                  <Icon size="50" src={Icons.ArrowRight} />
                )
              }
              onClick={invite}
              disabled={disabled}
            >
              <Text size="B300">Invite</Text>
            </Button>
          )}
          {canAcceptKnock && (
            <Button
              style={{ flexGrow: 1 }}
              size="300"
              variant="Success"
              fill="Soft"
              radii="300"
              before={
                inviteState.status === AsyncStatus.Loading ? (
                  <Spinner size="50" variant="Secondary" fill="Soft" />
                ) : (
                  <Icon size="50" src={Icons.ArrowRight} />
                )
              }
              onClick={invite}
              disabled={disabled}
              data-testid="member-option-accept-knock"
            >
              <Text size="B300">Accept knock</Text>
            </Button>
          )}
          {canDenyKnock && (
            <Button
              style={{ flexGrow: 1 }}
              size="300"
              variant="Critical"
              fill="Soft"
              radii="300"
              before={
                kickState.status === AsyncStatus.Loading ? (
                  <Spinner size="50" variant="Critical" fill="Soft" />
                ) : (
                  <Icon size="50" src={Icons.ArrowLeft} />
                )
              }
              onClick={() => setConfirmAction('deny-knock')}
              disabled={disabled}
              data-testid="member-option-deny-knock"
            >
              <Text size="B300">Deny knock</Text>
            </Button>
          )}
          {canCancelInvite && (
            <Button
              style={{ flexGrow: 1 }}
              size="300"
              variant="Critical"
              fill="Soft"
              radii="300"
              before={
                kickState.status === AsyncStatus.Loading ? (
                  <Spinner size="50" variant="Critical" fill="Soft" />
                ) : (
                  <Icon size="50" src={Icons.ArrowLeft} />
                )
              }
              onClick={() => setConfirmAction('cancel-invite')}
              disabled={disabled}
              data-testid="member-option-cancel-invite"
            >
              <Text size="B300">Cancel invite</Text>
            </Button>
          )}
          {canKick && (
            <Button
              style={{ flexGrow: 1 }}
              size="300"
              variant="Critical"
              fill="Soft"
              radii="300"
              before={
                kickState.status === AsyncStatus.Loading ? (
                  <Spinner size="50" variant="Critical" fill="Soft" />
                ) : (
                  <Icon size="50" src={Icons.ArrowLeft} />
                )
              }
              onClick={() => setConfirmAction('remove')}
              disabled={disabled}
              data-testid="member-option-remove"
            >
              <Text size="B300">Remove from room</Text>
            </Button>
          )}
          {canBan && (
            <Button
              style={{ flexGrow: 1 }}
              size="300"
              variant="Critical"
              fill="Solid"
              radii="300"
              before={
                banState.status === AsyncStatus.Loading ? (
                  <Spinner size="50" variant="Critical" fill="Solid" />
                ) : (
                  <Icon size="50" src={Icons.Prohibited} />
                )
              }
              onClick={() => setConfirmAction('ban')}
              disabled={disabled}
              data-testid="member-option-ban"
            >
              <Text size="B300">Ban from room</Text>
            </Button>
          )}
        </Box>
      </Box>
    </Box>
  );
}
