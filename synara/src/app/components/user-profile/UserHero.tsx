import React, { useState } from 'react';
import { Box, Icon, Icons, Text } from 'folds';
import { Modal } from '../modal-dialog';
import classNames from 'classnames';
import FocusTrap from '../FocusTrap';
import * as css from './styles.css';
import { UserAvatar, avatarLadderStyle } from '../user-avatar';
import colorMXID from '../../../util/colorMXID';
import { getMxIdLocalPart } from '../../utils/matrix';
import { BreakWord, LineClamp3 } from '../../styles/Text.css';
import { UserPresence } from '../../features/matrix-presence/nativePresence';
import type { NativeUserStatus } from '../../features/matrix-presence/nativeUserStatus';
import { AvatarPresence, PresenceBadge } from '../presence';
import { ImageViewer } from '../image-viewer';
import { stopPropagation } from '../../utils/keyboard';
import { useNativeMatrixMediaSrc } from '../../hooks/useNativeMatrixMediaSrc';
import { Avatar, Overlay, OverlayBackdrop, OverlayCenter } from '../ui';

type UserHeroProps = {
  userId: string;
  avatarUrl?: string;
  presence?: UserPresence;
  userStatus?: NativeUserStatus;
  inCall?: boolean;
};
export function UserHero({ userId, avatarUrl, presence, userStatus, inCall }: UserHeroProps) {
  const resolvedAvatarUrl = useNativeMatrixMediaSrc(avatarUrl);
  const [viewAvatar, setViewAvatar] = useState<string>();

  return (
    <Box direction="Column" className={css.UserHero}>
      <div
        className={css.UserHeroCoverContainer}
        style={{
          backgroundColor: colorMXID(userId),
          filter: resolvedAvatarUrl ? undefined : 'brightness(50%)',
        }}
      >
        {resolvedAvatarUrl && (
          <img
            className={css.UserHeroCover}
            src={resolvedAvatarUrl}
            alt={userId}
            draggable="false"
          />
        )}
      </div>
      <div className={css.UserHeroAvatarContainer}>
        <AvatarPresence
          className={css.UserAvatarContainer}
          badge={
            presence && (
              <PresenceBadge
                presence={presence.presence}
                status={presence.status}
                userStatus={userStatus}
                inCall={inCall}
              />
            )
          }
        >
          <Avatar
            as={resolvedAvatarUrl ? 'button' : 'div'}
            aria-label={resolvedAvatarUrl ? `View ${userId} avatar` : undefined}
            onClick={resolvedAvatarUrl ? () => setViewAvatar(resolvedAvatarUrl) : undefined}
            className={css.UserHeroAvatar}
            style={avatarLadderStyle('hero')}
          >
            <UserAvatar
              className={css.UserHeroAvatarImg}
              userId={userId}
              src={avatarUrl}
              alt={userId}
              renderFallback={() => <Icon size="500" src={Icons.User} filled />}
            />
          </Avatar>
        </AvatarPresence>
        {inCall && (
          <Text size="T200" data-testid="user-hero-in-call">
            In a call
          </Text>
        )}
        {viewAvatar && (
          <Overlay open backdrop={<OverlayBackdrop />}>
            <OverlayCenter>
              <FocusTrap
                focusTrapOptions={{
                  initialFocus: false,
                  onDeactivate: () => setViewAvatar(undefined),
                  clickOutsideDeactivates: true,
                  escapeDeactivates: stopPropagation,
                }}
              >
                <Modal size="500" onContextMenu={(evt: any) => evt.stopPropagation()}>
                  <ImageViewer
                    src={viewAvatar}
                    alt={userId}
                    requestClose={() => setViewAvatar(undefined)}
                  />
                </Modal>
              </FocusTrap>
            </OverlayCenter>
          </Overlay>
        )}
      </div>
    </Box>
  );
}

type UserHeroNameProps = {
  displayName?: string;
  userId: string;
  userStatus?: NativeUserStatus;
};
export function UserHeroName({ displayName, userId, userStatus }: UserHeroNameProps) {
  const username = getMxIdLocalPart(userId);
  const statusLabel = userStatus
    ? [userStatus.emoji, userStatus.text].filter((part) => part.length > 0).join(' ')
    : undefined;

  return (
    <Box grow="Yes" direction="Column" gap="0">
      <Box alignItems="Baseline" gap="200" wrap="Wrap">
        <Text
          size="H4"
          className={classNames(BreakWord, LineClamp3)}
          title={displayName ?? username}
        >
          {displayName ?? username ?? userId}
        </Text>
      </Box>
      <Box alignItems="Center" gap="100" wrap="Wrap">
        <Text
          size="T200"
          className={classNames(BreakWord, LineClamp3)}
          style={{ fontFamily: 'var(--font-mono)' }}
          title={username}
        >
          @{username}
        </Text>
      </Box>
      {statusLabel && (
        <Text size="T200" className={classNames(BreakWord, LineClamp3)} title={statusLabel}>
          {statusLabel}
        </Text>
      )}
    </Box>
  );
}
