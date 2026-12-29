import React, { KeyboardEvent as ReactKeyboardEvent, useCallback, useEffect } from 'react';
import { Editor } from 'slate';
import { Icon, Icons } from 'folds';
import { useAtomValue } from 'jotai';

import { createMentionElement, moveCursor, replaceWithElement } from '../utils';
import { getDirectRoomAvatarUrl } from '../../../utils/room';
import { AutocompleteQuery } from './autocompleteQuery';
import {
  AutocompleteMenu,
  AutocompleteSelectFirstRef,
  useAutocompleteSelectFirst,
} from './AutocompleteMenu';
import { getMxIdServer, isRoomAlias } from '../../../utils/matrix';
import { UseAsyncSearchOptions, useAsyncSearch } from '../../../hooks/useAsyncSearch';
import { onTabPress } from '../../../utils/keyboard';
import { useKeyDown } from '../../../hooks/useKeyDown';
import { mDirectAtom } from '../../../state/mDirectList';
import { allRoomsAtom } from '../../../state/room-list/roomList';
import { factoryRoomIdByActivity } from '../../../utils/sort';
import { RoomAvatar, RoomIcon } from '../../room-avatar';
import { getViaServers } from '../../../plugins/via-servers';
import { normalizeRoomJoinRulePresentation } from '../../../features/matrix-dto/roomJoinRule';
import { getMyUserId } from '../../../state/nativeIdentity';

import { getNativeRoom } from '../../../native/nativeSession';
import { Avatar, MenuItem, Text } from '../../ui';
type MentionAutoCompleteHandler = (roomAliasOrId: string, name: string) => void | Promise<void>;

const roomAliasFromQueryText = (text: string) =>
  isRoomAlias(`#${text}`)
    ? `#${text}`
    : `#${text}${text.endsWith(':') ? '' : ':'}${getMxIdServer(getMyUserId() ?? '')}`;

function UnknownRoomMentionItem({
  query,
  handleAutocomplete,
}: {
  query: AutocompleteQuery<string>;
  handleAutocomplete: MentionAutoCompleteHandler;
}) {
  const roomAlias: string = roomAliasFromQueryText(query.text);

  const handleSelect = () => handleAutocomplete(roomAlias, roomAlias);

  return (
    <MenuItem
      as="button"
      radii="300"
      onKeyDown={(evt: ReactKeyboardEvent<HTMLButtonElement>) => onTabPress(evt, handleSelect)}
      onClick={handleSelect}
      before={
        <Avatar size="200">
          <Icon src={Icons.Hash} size="100" />
        </Avatar>
      }
    >
      <Text style={{ flexGrow: 1 }} size="B400">
        {roomAlias}
      </Text>
    </MenuItem>
  );
}

type RoomMentionAutocompleteProps = {
  roomId: string;
  editor: Editor;
  query: AutocompleteQuery<string>;
  requestClose: () => void;
  selectFirstRef?: AutocompleteSelectFirstRef;
};

const SEARCH_OPTIONS: UseAsyncSearchOptions = {
  matchOptions: {
    contain: true,
  },
};

export function RoomMentionAutocomplete({
  roomId,
  editor,
  query,
  requestClose,
  selectFirstRef,
}: RoomMentionAutocompleteProps) {
  const mDirects = useAtomValue(mDirectAtom);

  const allRooms = useAtomValue(allRoomsAtom).sort(factoryRoomIdByActivity());

  const [result, search, resetSearch] = useAsyncSearch(
    allRooms,
    useCallback((rId) => {
      const r = getNativeRoom(rId);
      if (!r) return 'Unknown Room';
      const alias = r.getCanonicalAlias();
      if (alias) return [r.name, alias];
      return r.name;
    }, []),
    SEARCH_OPTIONS
  );

  const autoCompleteRoomIds = result ? result.items.slice(0, 20) : allRooms.slice(0, 20);

  useEffect(() => {
    if (query.text) search(query.text);
    else resetSearch();
  }, [query.text, search, resetSearch]);

  const handleAutocomplete: MentionAutoCompleteHandler = async (roomAliasOrId, name) => {
    const mentionRoom = getNativeRoom(roomAliasOrId);
    const viaServers = mentionRoom ? await getViaServers(mentionRoom) : undefined;
    const mentionEl = createMentionElement(
      roomAliasOrId,
      name.startsWith('#') ? name : `#${name}`,
      roomId === roomAliasOrId || getNativeRoom(roomId)?.getCanonicalAlias() === roomAliasOrId,
      undefined,
      viaServers
    );
    replaceWithElement(editor, query.range, mentionEl);
    moveCursor(editor, true);
    requestClose();
  };

  const selectFirst = (): boolean => {
    if (autoCompleteRoomIds.length === 0) {
      const alias = roomAliasFromQueryText(query.text);
      handleAutocomplete(alias, alias);
      return true;
    }
    const rId = autoCompleteRoomIds[0];
    const r = getNativeRoom(rId);
    const name = r?.name ?? rId;
    handleAutocomplete(r?.getCanonicalAlias() ?? rId, name);
    return true;
  };
  useAutocompleteSelectFirst(selectFirstRef, selectFirst);

  useKeyDown(window, (evt: KeyboardEvent) => {
    onTabPress(evt, () => {
      selectFirst();
    });
  });

  return (
    <AutocompleteMenu headerContent={<Text size="L400">Rooms</Text>} requestClose={requestClose}>
      {autoCompleteRoomIds.length === 0 ? (
        <UnknownRoomMentionItem query={query} handleAutocomplete={handleAutocomplete} />
      ) : (
        autoCompleteRoomIds.map((rId) => {
          const room = getNativeRoom(rId);
          if (!room) return null;
          const dm = mDirects.has(room.roomId);

          const handleSelect = () => handleAutocomplete(room.getCanonicalAlias() ?? rId, room.name);

          return (
            <MenuItem
              key={rId}
              as="button"
              radii="300"
              onKeyDown={(evt: ReactKeyboardEvent<HTMLButtonElement>) =>
                onTabPress(evt, handleSelect)
              }
              onClick={handleSelect}
              after={
                <Text size="T200" priority="300" truncate>
                  {room.getCanonicalAlias() ?? ''}
                </Text>
              }
              before={
                <Avatar size="200">
                  {dm ? (
                    <RoomAvatar
                      roomId={room.roomId}
                      src={getDirectRoomAvatarUrl(room)}
                      alt={room.name}
                      renderFallback={() => (
                        <RoomIcon
                          size="50"
                          joinRule={normalizeRoomJoinRulePresentation(room.getJoinRule())}
                          roomType={room.getType()}
                          filled
                        />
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
              <Text style={{ flexGrow: 1 }} size="B400" truncate>
                {room.name}
              </Text>
            </MenuItem>
          );
        })
      )}
    </AutocompleteMenu>
  );
}
