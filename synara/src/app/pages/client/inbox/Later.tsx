import React, { useCallback, useMemo, useRef, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Chip,
  IconButton,
  Input,
  Scroll,
  Text,
} from '../../../components/ui';
import { config, toRem } from '../../../theme';
import { useTranslation } from 'react-i18next';
import { useVirtualizer } from '@tanstack/react-virtual';
import { useAtomValue } from 'jotai';
import { SynaraLaterItem } from '../../../../types/matrix/accountData';
import { getSortedLaterItems } from '../../../utils/later';
import { laterContentAtom } from '../../../state/laterList';
import {
  clearCompletedLaterWithNativeOwner,
  completeLaterWithNativeOwner,
  snoozeLaterWithNativeOwner,
} from '../../../features/room/nativeLaterOwner';
import {
  Page,
  PageContent,
  PageContentCenter,
  PageHeader,
  useHasCollapsibleRoomList,
} from '../../../components/page';
import { ScreenSize, useScreenSizeContext } from '../../../hooks/useScreenSize';
import { BackRouteHandler } from '../../../components/BackRouteHandler';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { InlineMessage } from '../../../components/inline-message';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { SequenceCard } from '../../../components/sequence-card';
import { getMemberDisplayName, getThreadRootEventId } from '../../../utils/room';
import { getMxIdLocalPart } from '../../../utils/matrix';
import { VirtualTile } from '../../../components/virtualizer';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';

import { getNativeRoom } from '../../../native/nativeSession';
import { ShowRoomListButton } from '../../../features/room-list-pane/RoomListToggleButton';
const formatDue = (dueTs?: number, now = Date.now()): string | undefined => {
  if (!dueTs) return undefined;
  const due = new Date(dueTs);
  if (dueTs <= now) return 'Due now';
  const today = new Date(now);
  const tomorrow = new Date(now);
  tomorrow.setDate(today.getDate() + 1);

  if (due.toDateString() === today.toDateString()) {
    return `Today ${due.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}`;
  }
  if (due.toDateString() === tomorrow.toDateString()) {
    return `Tomorrow ${due.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}`;
  }
  return due.toLocaleString([], {
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  });
};

const toDateTimeLocal = (ts?: number): string => {
  if (!ts) return '';
  const date = new Date(ts);
  const offsetDate = new Date(date.getTime() - date.getTimezoneOffset() * 60_000);
  return offsetDate.toISOString().slice(0, 16);
};

const fromDateTimeLocal = (value: string): number | undefined => {
  const ts = new Date(value).getTime();
  return Number.isFinite(ts) ? ts : undefined;
};

const MSGTYPE_PREVIEW_LABELS: Record<string, string> = {
  'm.image': 'Image',
  'm.video': 'Video',
  'm.audio': 'Audio message',
  'm.file': 'File',
  'm.location': 'Location',
};

const getEventPreview = (
  eventType: string | undefined,
  content: { body?: unknown; msgtype?: unknown } | undefined,
  fallback: string
): string => {
  if (eventType === 'm.room.encrypted') return 'Encrypted message';
  if (typeof content?.body === 'string' && content.body.trim()) return content.body;
  if (typeof content?.msgtype === 'string') {
    return MSGTYPE_PREVIEW_LABELS[content.msgtype] ?? fallback;
  }
  return fallback;
};

type LaterItemCardProps = {
  item: SynaraLaterItem;
};

function LaterItemCard({ item }: LaterItemCardProps) {
  const { t } = useTranslation();
  const { navigateRoom } = useRoomNavigate();
  const [editingDue, setEditingDue] = useState(false);
  const [customDue, setCustomDue] = useState(() => toDateTimeLocal(item.dueTs));
  const [busy, setBusy] = useState(false);
  const [actionError, setActionError] = useState<string>();
  const room = getNativeRoom(item.roomId);
  const event = room?.findEventById(item.eventId);
  const sender = event?.getSender() ?? undefined;
  const member = sender ? room?.getMember(sender) : undefined;
  const senderName =
    (sender && room && getMemberDisplayName(room, sender)) ??
    member?.name ??
    (sender ? getMxIdLocalPart(sender) : undefined) ??
    sender;
  const dueLabel = formatDue(item.dueTs);
  const eventContent = event?.getContent() as
    | {
        body?: unknown;
        msgtype?: unknown;
      }
    | undefined;
  const preview = getEventPreview(event?.getType(), eventContent, 'Saved message');

  const openEventId = getThreadRootEventId(event) ?? item.eventId;
  const handleOpen = () => navigateRoom(item.roomId, openEventId);
  /** Run one card action; resolves false and keeps the error on the card when it fails. */
  const runAction = async (failure: string, action: () => Promise<unknown>): Promise<boolean> => {
    if (busy) return false;
    setBusy(true);
    setActionError(undefined);
    try {
      await action();
      return true;
    } catch {
      setActionError(failure);
      return false;
    } finally {
      setBusy(false);
    }
  };
  const handleDone = () => {
    void runAction("Couldn't mark this item done. Try again.", () =>
      completeLaterWithNativeOwner(item.id)
    );
  };
  const handleSnooze = (dueTs: number) =>
    runAction("Couldn't snooze this item. Try again.", () =>
      snoozeLaterWithNativeOwner(item.id, dueTs)
    );
  const handleSaveCustomDue = async () => {
    const dueTs = fromDateTimeLocal(customDue);
    if (!dueTs) {
      setActionError('Choose a valid date and time.');
      return;
    }
    // The editor and the chosen date stay open when saving fails.
    if (await handleSnooze(dueTs)) setEditingDue(false);
  };
  const tomorrow = new Date();
  tomorrow.setDate(tomorrow.getDate() + 1);
  tomorrow.setHours(9, 0, 0, 0);

  return (
    <SequenceCard
      variant="SurfaceVariant"
      direction="Column"
      gap="300"
      style={{ padding: config.space.S400 }}
    >
      <Box justifyContent="SpaceBetween" gap="300" alignItems="Start">
        <Box direction="Column" gap="100" grow="Yes" style={{ minWidth: 0 }}>
          <Box gap="200" alignItems="Center">
            <Text size="H5" truncate>
              {room?.name ?? 'Unknown room'}
            </Text>
            <Chip
              as="span"
              variant={item.kind === 'reminder' ? 'Primary' : 'Surface'}
              radii="Pill"
              outlined
              before={
                <Icon
                  size="50"
                  src={item.kind === 'reminder' ? Icons.RecentClock : Icons.Bookmark}
                />
              }
            >
              <Text size="L400">
                {item.kind === 'reminder'
                  ? t('modernization.later.kind_reminder', 'Reminder')
                  : t('modernization.later.kind_saved', 'Saved')}
              </Text>
            </Chip>
            {item.completedAt && (
              <Chip as="span" variant="Success" radii="Pill" outlined>
                <Text size="L400">{t('modernization.later.done', 'Done')}</Text>
              </Chip>
            )}
            {dueLabel && (
              <Chip
                as="span"
                variant={item.dueTs && item.dueTs <= Date.now() ? 'Success' : 'Surface'}
                radii="Pill"
                outlined
              >
                <Text size="L400">{dueLabel}</Text>
              </Chip>
            )}
          </Box>
          {senderName && (
            <Text size="T200" priority="300" truncate>
              {senderName}
            </Text>
          )}
        </Box>
        <Box shrink="No" gap="200">
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            onClick={handleOpen}
          >
            <Text size="B300">{t('modernization.later.open', 'Open')}</Text>
          </Button>
          {!item.completedAt && (
            <Button
              size="300"
              radii="300"
              variant="Primary"
              fill="Solid"
              disabled={busy}
              onClick={handleDone}
            >
              <Text size="B300">{t('modernization.later.done', 'Done')}</Text>
            </Button>
          )}
        </Box>
      </Box>
      <Text style={{ maxWidth: toRem(720) }} priority="300">
        {preview}
      </Text>
      {!item.completedAt && (
        <Box gap="200" wrap="Wrap" alignItems="Center">
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            disabled={busy}
            onClick={() => void handleSnooze(Date.now() + 20 * 60_000)}
          >
            <Text size="B300">{t('modernization.later.snooze_20m', 'Snooze 20 min')}</Text>
          </Button>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            disabled={busy}
            onClick={() => void handleSnooze(Date.now() + 60 * 60_000)}
          >
            <Text size="B300">{t('modernization.later.snooze_1h', 'Snooze 1 hour')}</Text>
          </Button>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            disabled={busy}
            onClick={() => void handleSnooze(tomorrow.getTime())}
          >
            <Text size="B300">{t('modernization.later.snooze_tomorrow', 'Tomorrow')}</Text>
          </Button>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            onClick={() => setEditingDue((open) => !open)}
          >
            <Text size="B300">{t('modernization.later.edit_due', 'Edit due date')}</Text>
          </Button>
        </Box>
      )}
      {editingDue && !item.completedAt && (
        <Box
          as="form"
          gap="200"
          alignItems="Center"
          onSubmit={(evt: React.FormEvent<HTMLFormElement>) => {
            evt.preventDefault();
            void handleSaveCustomDue();
          }}
        >
          <Input
            type="datetime-local"
            size="300"
            radii="300"
            variant="Background"
            outlined
            value={customDue}
            aria-label={t('modernization.later.custom_due_aria_label', 'Custom reminder due date')}
            onChange={(evt) => setCustomDue(evt.currentTarget.value)}
          />
          <Button
            type="submit"
            size="300"
            radii="300"
            variant="Primary"
            fill="Solid"
            disabled={busy}
          >
            <Text size="B300">{t('modernization.later.save_due', 'Save due date')}</Text>
          </Button>
        </Box>
      )}
      {actionError && <InlineMessage tone="critical">{actionError}</InlineMessage>}
    </SequenceCard>
  );
}

export function Later() {
  const { t } = useTranslation();
  const screenSize = useScreenSizeContext();
  const hasCollapsibleRoomList = useHasCollapsibleRoomList();
  const showMobileBack = screenSize === ScreenSize.Mobile && !hasCollapsibleRoomList;
  const scrollRef = useRef<HTMLDivElement>(null);
  const [showDone, setShowDone] = useState(false);
  const laterContent = useAtomValue(laterContentAtom);
  const sortedItems = useMemo(() => getSortedLaterItems(laterContent), [laterContent]);
  const activeItems = sortedItems.filter((item) => !item.completedAt);
  const doneItems = sortedItems.filter((item) => !!item.completedAt);
  const items = showDone ? doneItems : activeItems;
  const virtualizer = useVirtualizer({
    count: items.length,
    getScrollElement: () => scrollRef.current,
    estimateSize: () => 190,
    overscan: 6,
  });
  const virtualItems = virtualizer.getVirtualItems();

  const [confirmClearDone, setConfirmClearDone] = useState(false);
  const [clearDoneState, clearDone] = useAsyncCallback(
    useCallback(() => clearCompletedLaterWithNativeOwner(), [])
  );
  const handleClearDone = () => {
    clearDone()
      .then(() => setConfirmClearDone(false))
      .catch(() => {});
  };

  return (
    <Page>
      <PageHeader balance>
        <Box grow="Yes" gap="200">
          <Box grow="Yes" basis="No">
            {showMobileBack && (
              <BackRouteHandler>
                {(onBack) => (
                  <IconButton onClick={onBack} aria-label="Back">
                    <Icon src={Icons.ArrowLeft} />
                  </IconButton>
                )}
              </BackRouteHandler>
            )}
            <ShowRoomListButton />
          </Box>
          <Box alignItems="Center" gap="200">
            {screenSize !== ScreenSize.Mobile && <Icon size="400" src={Icons.Bookmark} />}
            <Text size="H3" truncate>
              {t('modernization.later.title', 'Later')}
            </Text>
          </Box>
          <Box grow="Yes" basis="No" justifyContent="End">
            <Button
              size="300"
              radii="300"
              variant={showDone ? 'Primary' : 'Secondary'}
              fill={showDone ? 'Solid' : 'Soft'}
              outlined={!showDone}
              aria-pressed={showDone}
              onClick={() => setShowDone((shown) => !shown)}
            >
              <Text size="B300">
                {showDone
                  ? t('modernization.later.show_active', 'Show active')
                  : t('modernization.later.show_done', 'Done {{count}}', {
                      count: doneItems.length,
                    })}
              </Text>
            </Button>
            {doneItems.length > 0 && (
              <Button
                size="300"
                variant="Critical"
                fill="Soft"
                outlined
                radii="300"
                disabled={clearDoneState.status === AsyncStatus.Loading}
                onClick={() => setConfirmClearDone(true)}
              >
                <Text size="B300">
                  {t('modernization.later.clear_completed', 'Clear completed')}
                </Text>
              </Button>
            )}
          </Box>
        </Box>
      </PageHeader>
      {confirmClearDone && (
        <ConfirmDialog
          title="Clear completed items?"
          description={`This permanently removes ${doneItems.length} completed ${doneItems.length === 1 ? 'item' : 'items'} from Later.`}
          confirmLabel="Clear completed"
          busyLabel="Clearing…"
          tone="critical"
          busy={clearDoneState.status === AsyncStatus.Loading}
          error={
            clearDoneState.status === AsyncStatus.Error
              ? "Couldn't clear completed items. Try again."
              : undefined
          }
          onConfirm={handleClearDone}
          onCancel={() => setConfirmClearDone(false)}
        />
      )}
      <Scroll ref={scrollRef} hideTrack visibility="Hover">
        <PageContent>
          <PageContentCenter>
            <Box direction="Column" gap="300">
              <span data-spacing-node />
              {clearDoneState.status === AsyncStatus.Error && (
                <InlineMessage tone="critical">
                  Couldn&apos;t clear completed items. Try again.
                </InlineMessage>
              )}
              {items.length > 0 && (
                <div
                  style={{
                    position: 'relative',
                    height: virtualizer.getTotalSize(),
                  }}
                >
                  {virtualItems.map((virtualItem) => {
                    const item = items[virtualItem.index];
                    if (!item) return null;
                    return (
                      <VirtualTile
                        virtualItem={virtualItem}
                        style={{ paddingBottom: config.space.S300 }}
                        ref={virtualizer.measureElement}
                        key={item.id}
                      >
                        <LaterItemCard item={item} />
                      </VirtualTile>
                    );
                  })}
                </div>
              )}
              {items.length === 0 && (
                <SequenceCard
                  variant="SurfaceVariant"
                  direction="Column"
                  gap="200"
                  style={{ padding: config.space.S400 }}
                >
                  <Text>
                    {showDone
                      ? t('modernization.later.empty_done', 'No completed Later items.')
                      : t('modernization.later.empty', 'No saved messages or reminders.')}
                  </Text>
                  <Text size="T200" priority="300">
                    {showDone
                      ? t(
                          'modernization.later.empty_done_description',
                          'Items you mark as done will appear here.'
                        )
                      : t(
                          'modernization.later.empty_description',
                          'Use a message menu to save something for later or set a reminder.'
                        )}
                  </Text>
                </SequenceCard>
              )}
            </Box>
          </PageContentCenter>
        </PageContent>
      </Scroll>
    </Page>
  );
}
