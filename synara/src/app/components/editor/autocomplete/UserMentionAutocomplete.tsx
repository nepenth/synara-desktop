import React, { useEffect, KeyboardEvent as ReactKeyboardEvent } from 'react';
import { Editor } from 'slate';
import { Icon, Icons } from 'folds';
import type { RoomReading } from '../../../utils/room';

import { AutocompleteQuery } from './autocompleteQuery';
import {
  AutocompleteMenu,
  AutocompleteSelectFirstRef,
  useAutocompleteSelectFirst,
} from './AutocompleteMenu';
import { useRoomMembers, type RoomMemberListItem } from '../../../hooks/useRoomMembers';
import {
  SearchItemStrGetter,
  UseAsyncSearchOptions,
  useAsyncSearch,
} from '../../../hooks/useAsyncSearch';
import { onTabPress } from '../../../utils/keyboard';
import { createMentionElement, moveCursor, replaceWithElement } from '../utils';
import { useKeyDown } from '../../../hooks/useKeyDown';
import { getMxIdLocalPart, getMxIdServer, isUserId } from '../../../utils/matrix';
import { getMemberDisplayName, getMemberSearchStr } from '../../../utils/room';
import { UserAvatar } from '../../user-avatar';
import { useMediaAuthentication } from '../../../hooks/useMediaAuthentication';
import { Membership } from '../../../../types/matrix/room';
import { resolveMatrixThumbnailUrl } from '../../../matrix/media';
import { getSessionBootstrapResult } from '../../../state/sessionBootstrap';
import { isSynaraDesktop } from '../../../utils/desktop';
import { getMyUserId } from '../../../state/nativeIdentity';
import { Avatar, MenuItem, Text } from '../../ui';

type MentionAutoCompleteHandler = (userId: string, name: string) => void;

const userIdFromQueryText = (text: string) =>
  isUserId(`@${text}`)
    ? `@${text}`
    : `@${text}${text.endsWith(':') ? '' : ':'}${getMxIdServer(getMyUserId() ?? '')}`;

function UnknownMentionItem({
  userId,
  name,
  handleAutocomplete,
}: {
  userId: string;
  name: string;
  handleAutocomplete: MentionAutoCompleteHandler;
}) {
  return (
    <MenuItem
      as="button"
      radii="300"
      onKeyDown={(evt: ReactKeyboardEvent<HTMLButtonElement>) =>
        onTabPress(evt, () => handleAutocomplete(userId, name))
      }
      onClick={() => handleAutocomplete(userId, name)}
      before={
        <Avatar size="200">
          <UserAvatar
            userId={userId}
            renderFallback={() => <Icon size="50" src={Icons.User} filled />}
          />
        </Avatar>
      }
    >
      <Text style={{ flexGrow: 1 }} size="B400">
        {name}
      </Text>
    </MenuItem>
  );
}

type UserMentionAutocompleteProps = {
  room: RoomReading;
  editor: Editor;
  query: AutocompleteQuery<string>;
  requestClose: () => void;
  selectFirstRef?: AutocompleteSelectFirstRef;
};

const withAllowedMembership = (member: RoomMemberListItem): boolean =>
  member.membership === Membership.Join ||
  member.membership === Membership.Invite ||
  member.membership === Membership.Knock;

const SEARCH_OPTIONS: UseAsyncSearchOptions = {
  limit: 1000,
  matchOptions: {
    contain: true,
  },
};

const mxIdToName = (mxId: string) => getMxIdLocalPart(mxId) ?? mxId;
const getRoomMemberStr: SearchItemStrGetter<RoomMemberListItem> = (m, query) =>
  getMemberSearchStr(m, query, mxIdToName);
const EMPTY_ROOM_MEMBERS: RoomMemberListItem[] = [];

export function UserMentionAutocomplete({
  room,
  editor,
  query,
  requestClose,
  selectFirstRef,
}: UserMentionAutocompleteProps) {
  const useAuthentication = useMediaAuthentication();
  const roomId: string = room.roomId!;
  const roomAliasOrId = room.getCanonicalAlias() || roomId;
  const nativeSession = isSynaraDesktop() && getSessionBootstrapResult().source === 'native';
  const memberSnapshot = useRoomMembers(roomId, nativeSession);
  const members = memberSnapshot ?? EMPTY_ROOM_MEMBERS;

  const [result, search, resetSearch] = useAsyncSearch(members, getRoomMemberStr, SEARCH_OPTIONS);
  const autoCompleteMembers = (result ? result.items.slice(0, 20) : members.slice(0, 20)).filter(
    withAllowedMembership
  );

  useEffect(() => {
    if (query.text) search(query.text);
    else resetSearch();
  }, [query.text, search, resetSearch]);

  const handleAutocomplete: MentionAutoCompleteHandler = (uId, name) => {
    const mentionEl = createMentionElement(
      uId,
      name.startsWith('@') ? name : `@${name}`,
      getMyUserId() === uId || roomAliasOrId === uId
    );
    replaceWithElement(editor, query.range, mentionEl);
    moveCursor(editor, true);
    requestClose();
  };

  const getName = (member: RoomMemberListItem) =>
    (!('getMxcAvatarUrl' in member)
      ? member.displayName
      : getMemberDisplayName(room, member.userId)) ??
    getMxIdLocalPart(member.userId) ??
    member.userId;

  const selectFirst = (): boolean => {
    if (query.text === 'room') {
      handleAutocomplete(roomAliasOrId, '@room');
      return true;
    }
    if (autoCompleteMembers.length === 0) {
      const userId = userIdFromQueryText(query.text);
      handleAutocomplete(userId, userId);
      return true;
    }
    const roomMember = autoCompleteMembers[0];
    handleAutocomplete(roomMember.userId, getName(roomMember));
    return true;
  };
  useAutocompleteSelectFirst(selectFirstRef, selectFirst);

  useKeyDown(window, (evt: KeyboardEvent) => {
    onTabPress(evt, () => {
      selectFirst();
    });
  });

  return (
    <AutocompleteMenu headerContent={<Text size="L400">Mentions</Text>} requestClose={requestClose}>
      {query.text === 'room' && (
        <UnknownMentionItem
          userId={roomAliasOrId}
          name="@room"
          handleAutocomplete={handleAutocomplete}
        />
      )}
      {autoCompleteMembers.length === 0 ? (
        <UnknownMentionItem
          userId={userIdFromQueryText(query.text)}
          name={userIdFromQueryText(query.text)}
          handleAutocomplete={handleAutocomplete}
        />
      ) : (
        autoCompleteMembers.map((roomMember) => {
          const avatarMxcUrl = !('getMxcAvatarUrl' in roomMember)
            ? roomMember.avatarUrl
            : roomMember.getMxcAvatarUrl();
          const avatarUrl = avatarMxcUrl
            ? resolveMatrixThumbnailUrl(avatarMxcUrl, 32, { useAuthentication })
            : undefined;
          return (
            <MenuItem
              key={roomMember.userId}
              as="button"
              radii="300"
              onKeyDown={(evt: ReactKeyboardEvent<HTMLButtonElement>) =>
                onTabPress(evt, () => handleAutocomplete(roomMember.userId, getName(roomMember)))
              }
              onClick={() => handleAutocomplete(roomMember.userId, getName(roomMember))}
              after={
                <Text size="T200" priority="300" truncate>
                  {roomMember.userId}
                </Text>
              }
              before={
                <Avatar size="200">
                  <UserAvatar
                    userId={roomMember.userId}
                    src={avatarUrl ?? undefined}
                    alt={getName(roomMember)}
                    renderFallback={() => <Icon size="50" src={Icons.User} filled />}
                  />
                </Avatar>
              }
            >
              <Text style={{ flexGrow: 1 }} size="B400" truncate>
                {getName(roomMember)}
              </Text>
            </MenuItem>
          );
        })
      )}
    </AutocompleteMenu>
  );
}
