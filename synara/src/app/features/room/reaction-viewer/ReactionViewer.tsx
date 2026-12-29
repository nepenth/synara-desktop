import React, { useState } from 'react';
import classNames from 'classnames';
import {
  Icon,
  Icons,
  as,
  Avatar,
  Box,
  Header,
  IconButton,
  Line,
  MenuItem,
  Scroll,
  Spinner,
  Text,
} from '../../../components/ui';
import { config } from '../../../theme';
import * as css from './ReactionViewer.css';
import { Reaction } from '../../../components/message';
import { InlineMessage } from '../../../components/inline-message';
import { getShortcodeForEmoji } from '../../../plugins/emoji';
import { UserAvatar, avatarLadderStyle } from '../../../components/user-avatar';
import { useMediaAuthentication } from '../../../hooks/useMediaAuthentication';
import { useOpenUserRoomProfile } from '../../../state/hooks/userRoomProfile';
import { getMouseEventCords } from '../../../utils/dom';
import { findReactionByKey } from '../../../utils/reactionKey';
import { redactReactionWithNativeOwner, type NativeReactionReadback } from '../nativeReactionOwner';
import { reactionSenderName, useReactionSenderNames } from '../reactionSenders';

type LegacyRoomReference = { roomId: string };

export type ReactionViewerProps = {
  /** Native room identity and target event identity. */
  roomId?: string;
  targetEventId?: string;
  reactions?: readonly NativeReactionReadback[];
  initialKey?: string;
  canRedact?: boolean;
  canRedactOwn?: boolean;
  canRedactOther?: boolean;
  ownUserId?: string;
  requestClose: () => void;
  /**
   * Compatibility fields for the retired JS message surface. They are not
   * read: without a native projection this viewer is intentionally empty.
   */
  room?: LegacyRoomReference;
  relations?: unknown;
};

export const ReactionViewer = as<'div', ReactionViewerProps>(
  (
    {
      className,
      roomId,
      targetEventId,
      reactions = [],
      initialKey,
      canRedact,
      canRedactOwn,
      canRedactOther,
      ownUserId,
      requestClose,
      room,
      relations: legacyRelations,
      ...props
    },
    ref
  ) => {
    void legacyRelations;
    const useAuthentication = useMediaAuthentication();
    const openProfile = useOpenUserRoomProfile();
    const resolvedRoomId = roomId ?? room?.roomId;

    const [selectedKey, setSelectedKey] = useState<string>(() => {
      if (initialKey) return initialKey;
      const defaultReaction = reactions[0];
      return defaultReaction?.key ?? '';
    });
    const [redactingEventId, setRedactingEventId] = useState<string>();
    const [redactError, setRedactError] = useState<string>();

    // The pill's spelling can change while the viewer is open (a sender
    // adds the U+FE0F form), or the last reaction for that key may be removed.
    const selectedReaction = findReactionByKey(reactions, selectedKey) ?? reactions[0];
    const effectiveSelectedKey = selectedReaction?.key ?? '';
    const selectedSenders = selectedReaction?.senders ?? [];
    const senderNames = useReactionSenderNames();
    const shortcode = getShortcodeForEmoji(effectiveSelectedKey);
    const reactionTitle = shortcode
      ? `Reacted with :${shortcode}:`
      : effectiveSelectedKey
        ? `Reacted with ${effectiveSelectedKey}`
        : 'Reactions';

    const handleRedactReaction = async (key: string, reactionEventId: string | undefined) => {
      if (!resolvedRoomId || !targetEventId || !reactionEventId) return;
      setRedactingEventId(reactionEventId);
      setRedactError(undefined);
      try {
        await redactReactionWithNativeOwner({
          roomId: resolvedRoomId,
          eventId: targetEventId,
          reactionEventId,
          key,
        });
      } catch {
        setRedactError('Failed to remove reaction.');
      } finally {
        setRedactingEventId(undefined);
      }
    };

    return (
      <Box
        className={classNames(css.ReactionViewer, className)}
        direction="Row"
        {...props}
        ref={ref}
      >
        <Box shrink="No" className={css.Sidebar}>
          <Scroll visibility="Hover" hideTrack size="300">
            <Box className={css.SidebarContent} direction="Column" gap="200">
              {reactions.map((reaction) => (
                <Reaction
                  key={reaction.key}
                  reaction={reaction.key}
                  count={reaction.count}
                  aria-selected={reaction === selectedReaction}
                  onClick={() => setSelectedKey(reaction.key)}
                  useAuthentication={useAuthentication}
                />
              ))}
            </Box>
          </Scroll>
        </Box>
        <Line variant="Surface" direction="Vertical" size="300" />
        <Box grow="Yes" direction="Column">
          <Header className={css.Header} variant="Surface" size="600">
            <Box grow="Yes">
              <Text size="H3" truncate>
                {reactionTitle}
              </Text>
            </Box>
            <IconButton size="300" onClick={requestClose} aria-label="Close">
              <Icon src={Icons.Cross} />
            </IconButton>
          </Header>
          {redactError && (
            <Box style={{ padding: `0 ${config.space.S400}` }}>
              <InlineMessage tone="critical">{redactError}</InlineMessage>
            </Box>
          )}

          <Box grow="Yes">
            <Scroll visibility="Hover" hideTrack size="300">
              <Box className={css.Content} direction="Column">
                {selectedSenders.map((sender) => {
                  const senderId = sender.userId;
                  const reactionEventId = sender.reactionEventId;
                  const isRedacting = redactingEventId === reactionEventId;
                  const senderIsOwn = Boolean(ownUserId) && senderId === ownUserId;
                  const canRemove =
                    Boolean(reactionEventId) &&
                    (senderIsOwn
                      ? Boolean(canRedactOwn ?? canRedact)
                      : Boolean(canRedactOther ?? canRedact));

                  return (
                    <Box
                      key={`${senderId}:${reactionEventId ?? 'local'}`}
                      alignItems="Center"
                      gap="100"
                    >
                      <MenuItem
                        style={{ padding: `0 ${config.space.S200}`, flexGrow: 1, minWidth: 0 }}
                        radii="400"
                        onClick={(event: React.MouseEvent<HTMLButtonElement>) => {
                          if (!resolvedRoomId) return;
                          const rect = event.currentTarget.getBoundingClientRect();
                          openProfile(
                            resolvedRoomId,
                            undefined,
                            senderId,
                            event.detail === 0 ? rect : getMouseEventCords(event.nativeEvent),
                            'Bottom'
                          );
                        }}
                        before={
                          <Avatar style={avatarLadderStyle('list')}>
                            <UserAvatar
                              userId={senderId}
                              alt={reactionSenderName(senderId, senderNames)}
                              renderFallback={() => <Icon size="50" src={Icons.User} filled />}
                            />
                          </Avatar>
                        }
                      >
                        <Box grow="Yes" direction="Column" style={{ minWidth: 0 }}>
                          <Text size="T400" truncate>
                            {reactionSenderName(senderId, senderNames, ownUserId)}
                          </Text>
                          <Text size="T200" priority="300" truncate>
                            {senderId}
                          </Text>
                        </Box>
                      </MenuItem>
                      {canRemove && (
                        <IconButton
                          size="300"
                          radii="300"
                          variant="Critical"
                          fill="Soft"
                          outlined
                          aria-label="Remove reaction"
                          disabled={isRedacting}
                          onClick={(event: React.MouseEvent<HTMLButtonElement>) => {
                            event.preventDefault();
                            event.stopPropagation();
                            void handleRedactReaction(selectedKey, reactionEventId);
                          }}
                        >
                          {isRedacting ? (
                            <Spinner size="100" variant="Critical" />
                          ) : (
                            <Icon size="100" src={Icons.Delete} />
                          )}
                        </IconButton>
                      )}
                    </Box>
                  );
                })}
              </Box>
            </Scroll>
          </Box>
        </Box>
      </Box>
    );
  }
);
