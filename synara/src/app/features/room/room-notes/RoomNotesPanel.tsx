import React, { FormEventHandler, useMemo, useState } from 'react';
import {
  Box,
  Button,
  Checkbox,
  Chip,
  config,
  Header,
  Icon,
  IconButton,
  Icons,
  Line,
  Scroll,
  Text,
  TextArea,
  color,
  toRem,
} from 'folds';
import { useAtomValue } from 'jotai';
import { SynaraRoomNoteItem } from '../../../../types/matrix/accountData';
import {
  createManualRoomNoteItem,
  getRoomNoteItems,
  rankRoomNoteItem,
} from '../../../utils/roomNotes';
import { roomNotesContentAtom } from '../../../state/roomNotesList';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { InlineMessage } from '../../../components/inline-message';
import {
  completeRoomTodoWithNativeOwner,
  deleteRoomNoteWithNativeOwner,
  moveRoomTodoWithNativeOwner,
  upsertRoomNoteWithNativeOwner,
} from '../nativeRoomNotesOwner';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { getMxIdLocalPart } from '../../../utils/matrix';
import { isNativeMatrixSession } from '../../verification/nativeVerification';
import { useRoomMembers, type RoomMemberListItem } from '../../../hooks/useRoomMembers';
import { floatingShadow } from '../../../styles/Depth.css';
import * as css from './RoomNotesPanel.css';

type RoomIdentity = {
  roomId: string;
  name?: string;
};

const getProjectedMemberDisplayName = (
  member: RoomMemberListItem | undefined
): string | undefined => {
  if (!member) return undefined;
  let displayName: string | undefined;
  if ('displayName' in member && typeof member.displayName === 'string') {
    displayName = member.displayName;
  } else if ('rawDisplayName' in member) {
    displayName = member.rawDisplayName;
  }
  if (!displayName || displayName === member.userId) return undefined;
  return displayName;
};

type RoomNotesPanelProps = {
  room: RoomIdentity;
  requestClose: () => void;
  embedded?: boolean;
};

const formatNoteTime = (ts: number): string =>
  new Intl.DateTimeFormat(undefined, {
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  }).format(new Date(ts));

type RoomNoteItemProps = {
  roomId: string;
  item: SynaraRoomNoteItem;
  memberDisplayNames: ReadonlyMap<string, string>;
  roomItems: SynaraRoomNoteItem[];
  canMoveUp: boolean;
  canMoveDown: boolean;
};

function RoomNoteItem({
  roomId,
  item,
  memberDisplayNames,
  roomItems,
  canMoveUp,
  canMoveDown,
}: RoomNoteItemProps) {
  const { navigateRoom } = useRoomNavigate();
  const [busy, setBusy] = useState(false);
  const [actionError, setActionError] = useState<string>();
  const senderName =
    item.sender &&
    (memberDisplayNames.get(item.sender) ?? getMxIdLocalPart(item.sender) ?? item.sender);
  const itemLabel = item.kind === 'todo' ? 'ToDo' : item.kind === 'message' ? 'message' : 'note';

  /** Run one item action; a failure stays visible on the item. */
  const runAction = (failure: string, action: () => Promise<unknown>) => {
    if (busy) return;
    setBusy(true);
    setActionError(undefined);
    action()
      .catch(() => setActionError(failure))
      .finally(() => setBusy(false));
  };

  const [confirmDelete, setConfirmDelete] = useState(false);

  const handleDelete = () => {
    runAction(`Couldn't delete this ${itemLabel}. Try again.`, () =>
      deleteRoomNoteWithNativeOwner(roomId, item.id).finally(() => setConfirmDelete(false))
    );
  };
  const handleToggleTodo = () => {
    runAction(
      item.completedAt
        ? "Couldn't reopen this ToDo. Try again."
        : "Couldn't complete this ToDo. Try again.",
      () => completeRoomTodoWithNativeOwner(roomId, item.id, !item.completedAt)
    );
  };
  const handleMove = (direction: 'up' | 'down') => {
    const failure = `Couldn't move this ${itemLabel}. Try again.`;
    if (item.kind === 'todo') {
      runAction(failure, () => moveRoomTodoWithNativeOwner(roomId, item.id, direction));
      return;
    }
    const ranked = rankRoomNoteItem(roomItems, item.id, direction);
    if (ranked) runAction(failure, () => upsertRoomNoteWithNativeOwner(ranked));
  };
  const handleMoveUp = () => handleMove('up');
  const handleMoveDown = () => handleMove('down');
  const handleOpenMessage = () => {
    if (item.eventId) navigateRoom(roomId, item.eventId);
  };

  return (
    <Box className={css.NoteItem} direction="Column" gap="200">
      <Box alignItems="Center" gap="200">
        {item.kind === 'todo' && (
          <Checkbox
            checked={!!item.completedAt}
            disabled={busy}
            onClick={handleToggleTodo}
            size="300"
            variant="Primary"
          />
        )}
        <Chip
          as="span"
          size="400"
          radii="Pill"
          variant={item.kind === 'todo' && item.completedAt ? 'Success' : 'Surface'}
        >
          <Text size="L400">
            {item.kind === 'todo' ? 'ToDo' : item.kind === 'message' ? 'Message' : 'Note'}
          </Text>
        </Chip>
        <Box grow="Yes" justifyContent="End">
          <Text size="T200" priority="300">
            {formatNoteTime(item.updatedAt)}
          </Text>
        </Box>
      </Box>
      {item.body && (
        <Text
          size="T300"
          style={{
            whiteSpace: 'pre-wrap',
            textDecoration: item.completedAt ? 'line-through' : undefined,
            opacity: item.completedAt ? config.opacity.P300 : undefined,
          }}
        >
          {item.body}
        </Text>
      )}
      {item.kind === 'message' && (
        <Box alignItems="Center" gap="200">
          <Text size="T200" priority="300" truncate>
            {senderName ? `${senderName} · ` : ''}
            {item.eventTs ? formatNoteTime(item.eventTs) : item.eventId}
          </Text>
        </Box>
      )}
      <Box gap="200" justifyContent="SpaceBetween" alignItems="Center">
        <Box gap="100">
          {(item.kind === 'todo' || item.kind === 'note') && (
            <>
              <IconButton
                className={css.ItemAction}
                size="300"
                radii="300"
                disabled={busy || !canMoveUp}
                onClick={handleMoveUp}
                aria-label={`Move ${item.kind === 'todo' ? 'ToDo' : 'note'} up`}
              >
                <Icon src={Icons.ChevronTop} size="200" />
              </IconButton>
              <IconButton
                className={css.ItemAction}
                size="300"
                radii="300"
                disabled={busy || !canMoveDown}
                onClick={handleMoveDown}
                aria-label={`Move ${item.kind === 'todo' ? 'ToDo' : 'note'} down`}
              >
                <Icon src={Icons.ChevronBottom} size="200" />
              </IconButton>
            </>
          )}
        </Box>
        <Box gap="200" justifyContent="End">
          {item.eventId && (
            <Button
              className={css.ItemAction}
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              onClick={handleOpenMessage}
            >
              <Text size="B300">Open</Text>
            </Button>
          )}
          <Button
            className={css.ItemAction}
            size="300"
            radii="300"
            variant="Critical"
            fill="Soft"
            outlined
            disabled={busy}
            onClick={() => setConfirmDelete(true)}
          >
            <Text size="B300">Delete</Text>
          </Button>
        </Box>
      </Box>
      {confirmDelete && (
        <ConfirmDialog
          title={`Delete this ${itemLabel}?`}
          description="This permanently deletes the item from your private room notes."
          confirmLabel="Delete"
          busyLabel="Deleting…"
          tone="critical"
          busy={busy}
          onConfirm={handleDelete}
          onCancel={() => setConfirmDelete(false)}
        />
      )}
      {actionError && <InlineMessage tone="critical">{actionError}</InlineMessage>}
    </Box>
  );
}

const getItemOrderState = (
  item: SynaraRoomNoteItem,
  roomItems: SynaraRoomNoteItem[]
): { canMoveUp: boolean; canMoveDown: boolean } => {
  if (item.kind !== 'todo' && item.kind !== 'note') {
    return { canMoveUp: false, canMoveDown: false };
  }
  const itemGroup = roomItems.filter(
    (candidate) =>
      candidate.kind === item.kind &&
      (item.kind !== 'todo' || !!candidate.completedAt === !!item.completedAt)
  );
  const index = itemGroup.findIndex((candidate) => candidate.id === item.id);
  return {
    canMoveUp: index > 0,
    canMoveDown: index >= 0 && index < itemGroup.length - 1,
  };
};

export function RoomNotesPanel({ room, requestClose, embedded }: RoomNotesPanelProps) {
  const [kind, setKind] = useState<'note' | 'todo'>('note');
  const [body, setBody] = useState('');
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string>();
  const nativeSession = isNativeMatrixSession();
  const memberSnapshot = useRoomMembers(room.roomId, nativeSession);
  const memberDisplayNames = useMemo(() => {
    const names = new Map<string, string>();
    for (const member of memberSnapshot ?? []) {
      const displayName = getProjectedMemberDisplayName(member);
      if (displayName) names.set(member.userId, displayName);
    }
    return names;
  }, [memberSnapshot]);
  const notesContent = useAtomValue(roomNotesContentAtom);
  const roomItems = useMemo(
    () => getRoomNoteItems(notesContent, room.roomId),
    [notesContent, room.roomId]
  );

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    const item = createManualRoomNoteItem(room.roomId, kind, body);
    if (!item || saving) return;
    setSaving(true);
    setError(undefined);
    void upsertRoomNoteWithNativeOwner(item)
      .then(() => setBody(''))
      .catch(() => setError('Could not save this item.'))
      .finally(() => setSaving(false));
  };

  return (
    <Box
      className={css.Panel}
      direction="Column"
      style={{
        boxSizing: 'border-box',
        minWidth: 0,
        overflow: 'hidden',
        width: embedded ? '100%' : `min(${toRem(560)}, calc(100vw - ${config.space.S600}))`,
        height: embedded ? '100%' : undefined,
        maxHeight: embedded ? undefined : `min(${toRem(720)}, calc(100vh - ${config.space.S600}))`,
        borderRadius: embedded ? 0 : config.radii.R500,
        backgroundColor: color.Surface.Container,
        boxShadow: embedded ? undefined : floatingShadow,
      }}
    >
      <Header size="600" className={css.PanelHeader} style={{ padding: `0 ${config.space.S300}` }}>
        <Box grow="Yes" direction="Column">
          <Text size="H4">Personal Notes</Text>
          <Text size="T200" priority="300" truncate>
            {room.name ?? room.roomId}
          </Text>
        </Box>
        <IconButton
          className={css.HeaderAction}
          variant="Surface"
          fill="None"
          size="300"
          onClick={requestClose}
          radii="300"
          aria-label="Close personal notes"
        >
          <Icon src={Icons.Cross} />
        </IconButton>
      </Header>
      <Line variant="Surface" size="300" />
      <Box
        className={css.ComposerCard}
        as="form"
        direction="Column"
        gap="300"
        onSubmit={handleSubmit}
      >
        <Box className={css.KindSwitch} gap="100" role="group" aria-label="Item kind">
          <Button
            className={css.KindButton}
            type="button"
            size="300"
            radii="300"
            variant="Secondary"
            fill={kind === 'note' ? 'Soft' : 'None'}
            onClick={() => setKind('note')}
            aria-pressed={kind === 'note'}
            before={kind === 'note' ? <Icon size="100" src={Icons.Check} /> : undefined}
          >
            <Text size="B300">Note</Text>
          </Button>
          <Button
            className={css.KindButton}
            type="button"
            size="300"
            radii="300"
            variant="Secondary"
            fill={kind === 'todo' ? 'Soft' : 'None'}
            onClick={() => setKind('todo')}
            aria-pressed={kind === 'todo'}
            before={kind === 'todo' ? <Icon size="100" src={Icons.Check} /> : undefined}
          >
            <Text size="B300">ToDo</Text>
          </Button>
        </Box>
        <TextArea
          className={css.ComposerTextArea}
          required
          value={body}
          onChange={(evt) => setBody(evt.currentTarget.value)}
          size="500"
          variant="SurfaceVariant"
          radii="400"
          placeholder={kind === 'todo' ? 'Add a ToDo item...' : 'Add a private note...'}
          style={{
            boxSizing: 'border-box',
            minHeight: toRem(96),
            resize: 'vertical',
            width: '100%',
          }}
          disabled={saving}
        />
        <Box alignItems="Center" gap="200" style={{ minWidth: 0 }}>
          <Box grow="Yes">
            {error && (
              <Text size="T200" role="alert" style={{ color: color.Critical.Main }}>
                {error}
              </Text>
            )}
          </Box>
          <Button
            className={css.AddAction}
            type="submit"
            variant="Primary"
            fill="Soft"
            size="300"
            radii="300"
            disabled={saving || body.trim().length === 0}
            before={<Icon size="100" src={Icons.Plus} />}
          >
            <Text size="B300">Add</Text>
          </Button>
        </Box>
      </Box>
      <Scroll className={css.NotesScroll} style={{ flexGrow: 1, minHeight: 0 }}>
        <Box direction="Column" gap="200" style={{ minWidth: 0, padding: config.space.S300 }}>
          {roomItems.length > 0 ? (
            roomItems.map((item) => {
              const itemOrderState = getItemOrderState(item, roomItems);
              return (
                <RoomNoteItem
                  key={item.id}
                  roomId={room.roomId}
                  item={item}
                  memberDisplayNames={memberDisplayNames}
                  roomItems={roomItems}
                  canMoveUp={itemOrderState.canMoveUp}
                  canMoveDown={itemOrderState.canMoveDown}
                />
              );
            })
          ) : (
            <Box
              className={css.EmptyState}
              direction="Column"
              alignItems="Center"
              justifyContent="Center"
              gap="200"
            >
              <Icon size="600" src={Icons.Pencil} />
              <Text size="H5">No personal notes yet</Text>
              <Text size="T300" priority="300" style={{ maxWidth: toRem(280) }}>
                Add notes, ToDo items, or pin useful messages from the message menu.
              </Text>
            </Box>
          )}
        </Box>
      </Scroll>
    </Box>
  );
}
