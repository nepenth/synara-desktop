/**
 * What a room has shared: every web link and attachment posted in one room
 * over a time range, each with the message it came in.
 *
 * Core walks the room's history newest first (decrypting as it goes) and
 * returns one batch per call with a token to carry on from. The panel keeps
 * asking until the range is covered.
 */

import { bytesToSize, millisecondsToMinutesAndSeconds } from '../../../utils/common';
import { invokeDesktopWithAvailability } from '../../../utils/desktop';

export type RoomSharedRangeId = '7d' | '30d' | '90d' | '1y' | 'all';

export const ROOM_SHARED_RANGES: ReadonlyArray<{
  id: RoomSharedRangeId;
  label: string;
  /** Calendar days, today included; none for the whole history. */
  days?: number;
}> = [
  { id: '7d', label: '7 days', days: 7 },
  { id: '30d', label: '30 days', days: 30 },
  { id: '90d', label: '3 months', days: 90 },
  { id: '1y', label: '1 year', days: 365 },
  { id: 'all', label: 'All time' },
];

export const DEFAULT_ROOM_SHARED_RANGE: RoomSharedRangeId = '30d';

/** Batches fetched without asking; after that the panel offers to keep looking. */
export const ROOM_SHARED_AUTO_BATCHES = 8;

/** The range's first moment: local midnight `days - 1` days ago, or 0 for all time. */
export const roomSharedRangeFromTs = (id: RoomSharedRangeId, nowMs: number): number => {
  const days = ROOM_SHARED_RANGES.find((range) => range.id === id)?.days;
  if (!days) return 0;
  const from = new Date(nowMs);
  from.setHours(0, 0, 0, 0);
  from.setDate(from.getDate() - (days - 1));
  return from.getTime();
};

export type RoomSharedKind = 'all' | 'links' | 'media' | 'files';

export const ROOM_SHARED_KINDS: ReadonlyArray<{
  id: RoomSharedKind;
  label: string;
  /** As in "No photos or videos were shared…". */
  noun: string;
}> = [
  { id: 'all', label: 'All', noun: 'links or files' },
  { id: 'links', label: 'Links', noun: 'links' },
  { id: 'media', label: 'Media', noun: 'photos or videos' },
  { id: 'files', label: 'Files', noun: 'files' },
];

export type RoomSharedAttachmentKind = 'image' | 'video' | 'audio' | 'file';

export type RoomSharedAttachment = {
  kind: RoomSharedAttachmentKind;
  filename: string;
  size?: number;
  mimeType?: string;
  durationMs?: number;
  /** Opaque native media handle for a small picture of an image or video. */
  previewHandle?: string;
};

export type RoomSharedMessage = {
  eventId: string;
  sender: string;
  ts: number;
  links: string[];
  attachment?: RoomSharedAttachment;
  /** The message text around what it shares; empty when there is none. */
  context: string;
};

export type RoomSharedItemReading = {
  eventId: string;
  sender: string;
  originServerTs: number;
  body: string;
  links?: string[];
  attachment?: {
    kind?: string;
    filename?: string;
    size?: number;
    mimeType?: string;
    durationMs?: number;
    previewHandle?: string;
  };
};

const isWebLink = (link: unknown): link is string =>
  typeof link === 'string' && /^https?:\/\//i.test(link);

const ATTACHMENT_KINDS: readonly string[] = ['image', 'video', 'audio', 'file'];

const readAttachment = (
  value: RoomSharedItemReading['attachment']
): RoomSharedAttachment | undefined => {
  if (!value || typeof value.kind !== 'string' || !ATTACHMENT_KINDS.includes(value.kind)) {
    return undefined;
  }
  const positive = (n: unknown): number | undefined =>
    typeof n === 'number' && Number.isFinite(n) && n > 0 ? n : undefined;
  return {
    kind: value.kind as RoomSharedAttachmentKind,
    filename: typeof value.filename === 'string' ? value.filename.trim() : '',
    size: positive(value.size),
    mimeType: typeof value.mimeType === 'string' ? value.mimeType : undefined,
    durationMs: positive(value.durationMs),
    previewHandle: typeof value.previewHandle === 'string' ? value.previewHandle : undefined,
  };
};

/** `example.org` and `/the/rest?of=it`, for a link shown host first. */
export const roomLinkParts = (link: string): { host: string; rest: string } => {
  try {
    const url = new URL(link);
    const rest = `${url.pathname}${url.search}${url.hash}`;
    return { host: url.host.replace(/^www\./i, ''), rest: rest === '/' ? '' : rest };
  } catch {
    return { host: link, rest: '' };
  }
};

/**
 * What the message says around its links, on one line, each link cut down to
 * its site (the full links are listed above it). Empty when the links are all
 * the message says.
 */
export const roomSharedContext = (body: string, links: readonly string[]): string => {
  const collapsed = body.replace(/\s+/g, ' ').trim();
  const without = links.reduce((text, link) => text.split(link).join(' '), collapsed);
  if (without.replace(/[\s()[\]<>.,;:!?*_~`'"-]+/g, '').length === 0) return '';
  return links.reduce((text, link) => text.split(link).join(roomLinkParts(link).host), collapsed);
};

/**
 * Every batch's messages as one newest-first list. A message met twice (an
 * edit in one batch, the original in the next) keeps its first, newest form.
 */
export const mergeRoomSharedBatches = (
  batches: ReadonlyArray<ReadonlyArray<RoomSharedItemReading>>
): RoomSharedMessage[] => {
  const seen = new Set<string>();
  const messages: RoomSharedMessage[] = [];
  batches.forEach((batch) =>
    batch.forEach((item) => {
      const links = (item.links ?? []).filter(isWebLink);
      const attachment = readAttachment(item.attachment);
      if ((links.length === 0 && !attachment) || seen.has(item.eventId)) return;
      seen.add(item.eventId);
      messages.push({
        eventId: item.eventId,
        sender: item.sender,
        ts: item.originServerTs,
        links,
        attachment,
        context: roomSharedContext(item.body ?? '', links),
      });
    })
  );
  return messages.sort((a, b) => b.ts - a.ts);
};

/** A captioned photo with a link in it is both a link and media. */
export const isRoomSharedKind = (message: RoomSharedMessage, kind: RoomSharedKind): boolean => {
  const attached = message.attachment?.kind;
  switch (kind) {
    case 'links':
      return message.links.length > 0;
    case 'media':
      return attached === 'image' || attached === 'video';
    case 'files':
      return attached === 'audio' || attached === 'file';
    default:
      return true;
  }
};

export const countRoomSharedKinds = (
  messages: readonly RoomSharedMessage[]
): Record<RoomSharedKind, number> => ({
  all: messages.length,
  links: messages.filter((message) => isRoomSharedKind(message, 'links')).length,
  media: messages.filter((message) => isRoomSharedKind(message, 'media')).length,
  files: messages.filter((message) => isRoomSharedKind(message, 'files')).length,
});

const ATTACHMENT_NAMES: Record<RoomSharedAttachmentKind, string> = {
  image: 'Image',
  video: 'Video',
  audio: 'Audio',
  file: 'File',
};

/** `PDF · 1.2 MB`, `MP4 · 1:01 · 8.6 MB`: its type, length and size. */
export const roomSharedAttachmentMeta = (attachment: RoomSharedAttachment): string => {
  const extension = /\.([a-z0-9]{1,5})$/i.exec(attachment.filename)?.[1];
  const subtype = attachment.mimeType?.split('/')[1]?.split(/[;+]/)[0];
  const type =
    extension?.toUpperCase() ??
    (subtype && /^[a-z0-9-]{1,8}$/i.test(subtype) ? subtype.toUpperCase() : undefined) ??
    ATTACHMENT_NAMES[attachment.kind];
  return [
    type,
    attachment.durationMs ? millisecondsToMinutesAndSeconds(attachment.durationMs) : undefined,
    attachment.size ? bytesToSize(attachment.size) : undefined,
  ]
    .filter(Boolean)
    .join(' · ');
};

/** Messages whose link, file name, text or sender holds every word of the query. */
export const filterRoomSharedMessages = (
  messages: readonly RoomSharedMessage[],
  query: string,
  senderName: (userId: string) => string | undefined
): RoomSharedMessage[] => {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (words.length === 0) return [...messages];
  return messages.filter((message) => {
    const haystack = [
      ...message.links,
      message.attachment?.filename ?? '',
      message.context,
      message.sender,
      senderName(message.sender) ?? '',
    ]
      .join('\n')
      .toLowerCase();
    return words.every((word) => haystack.includes(word));
  });
};

export type RoomSharedBatch = {
  items: RoomSharedItemReading[];
  nextToken?: string;
  /** The oldest message time this batch read. */
  scannedToTs?: number;
};

type NativeSharedListing = {
  nextToken?: string;
  scannedToTs?: number;
  groups?: Array<{ items?: RoomSharedItemReading[] }>;
};

export async function listRoomShared(params: {
  roomId: string;
  fromTs: number;
  nextToken?: string;
}): Promise<RoomSharedBatch> {
  const result = await invokeDesktopWithAvailability<NativeSharedListing>('matrix_message_search', {
    term: '',
    rooms: [params.roomId],
    listingKind: 'shared',
    fromTs: params.fromTs,
    toTs: Number.MAX_SAFE_INTEGER,
    nextToken: params.nextToken || undefined,
  });
  if (!result.available) {
    throw new Error('The list of links and files is unavailable.');
  }
  const { value } = result;
  return {
    items: (value?.groups ?? []).flatMap((group) => group.items ?? []),
    nextToken: value?.nextToken || undefined,
    scannedToTs: value?.scannedToTs,
  };
}
