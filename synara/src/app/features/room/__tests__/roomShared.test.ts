import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  ROOM_SHARED_KINDS,
  ROOM_SHARED_RANGES,
  countRoomSharedKinds,
  filterRoomSharedMessages,
  isRoomSharedKind,
  mergeRoomSharedBatches,
  roomLinkParts,
  roomSharedAttachmentMeta,
  roomSharedContext,
  roomSharedRangeFromTs,
  type RoomSharedItemReading,
} from '../room-shared/roomShared';

const owner = readFileSync('src/app/features/room/room-shared/roomShared.ts', 'utf8');
const panel = readFileSync('src/app/features/room/room-shared/RoomSharedPanel.tsx', 'utf8');
const header = readFileSync('src/app/features/room/RoomViewHeader.tsx', 'utf8');
const sidePanel = readFileSync('src/app/features/room/RoomSidePanel.tsx', 'utf8');

const item = (
  eventId: string,
  ts: number,
  body: string,
  links: string[],
  extra: Partial<RoomSharedItemReading> = {}
): RoomSharedItemReading => ({
  eventId,
  sender: '@a:x.org',
  originServerTs: ts,
  body,
  links,
  ...extra,
});

test('a range starts at local midnight, today included; all time starts at 0', () => {
  const now = new Date(2026, 11, 5, 15, 30).getTime();
  assert.equal(roomSharedRangeFromTs('7d', now), new Date(2026, 10, 29).getTime());
  assert.equal(roomSharedRangeFromTs('30d', now), new Date(2026, 10, 6).getTime());
  assert.equal(roomSharedRangeFromTs('all', now), 0);
  assert.deepEqual(
    ROOM_SHARED_RANGES.map((range) => range.id),
    ['7d', '30d', '90d', '1y', 'all']
  );
  assert.deepEqual(
    ROOM_SHARED_KINDS.map((kind) => kind.id),
    ['all', 'links', 'media', 'files']
  );
});

test('batches merge newest first and a message met twice keeps its first form', () => {
  const messages = mergeRoomSharedBatches([
    [
      item('$b', 200, 'edited https://new.example', ['https://new.example']),
      item('$c', 300, 'https://c.example', ['https://c.example']),
    ],
    [
      item('$b', 100, 'https://old.example', ['https://old.example']),
      item('$none', 90, 'nothing', []),
      item('$bad', 80, 'x', ['javascript:alert(1)']),
      item('$a', 50, 'two: https://a.example/1 https://a.example/2', [
        'https://a.example/1',
        'https://a.example/2',
      ]),
    ],
  ]);
  assert.deepEqual(
    messages.map((message) => [message.eventId, message.links]),
    [
      ['$c', ['https://c.example']],
      ['$b', ['https://new.example']],
      ['$a', ['https://a.example/1', 'https://a.example/2']],
    ]
  );
  // A message that is only its link has no context line.
  assert.equal(messages[0].context, '');
  assert.equal(messages[1].context, 'edited new.example');
});

test('attachments are kept with their caption, and sorted into Media and Files', () => {
  const messages = mergeRoomSharedBatches([
    [
      item(
        '$photo',
        5,
        'the whiteboard, see https://notes.example/w',
        ['https://notes.example/w'],
        {
          attachment: { kind: 'image', filename: 'board.jpg', size: 204800, previewHandle: 'h1' },
        }
      ),
      item('$video', 4, '', [], {
        attachment: { kind: 'video', filename: 'demo.mp4', durationMs: 61000, size: 8600000 },
      }),
      item('$voice', 3, '', [], { attachment: { kind: 'audio', filename: 'voice.ogg' } }),
      item('$pdf', 2, 'final version', [], {
        attachment: { kind: 'file', filename: ' notes.pdf ', mimeType: 'application/pdf' },
      }),
      item('$odd', 1, '', [], { attachment: { kind: 'sticker', filename: 'x' } }),
      item('$link', 0, 'https://a.example', ['https://a.example']),
    ],
  ]);
  assert.deepEqual(
    messages.map((message) => message.eventId),
    ['$photo', '$video', '$voice', '$pdf', '$link']
  );
  assert.equal(messages[0].context, 'the whiteboard, see notes.example');
  assert.equal(messages[0].attachment?.previewHandle, 'h1');
  assert.equal(messages[3].attachment?.filename, 'notes.pdf');
  assert.equal(messages[3].context, 'final version');

  const ids = (kind: 'all' | 'links' | 'media' | 'files') =>
    messages.filter((message) => isRoomSharedKind(message, kind)).map((message) => message.eventId);
  // A captioned photo with a link in it is both a link and media.
  assert.deepEqual(ids('links'), ['$photo', '$link']);
  assert.deepEqual(ids('media'), ['$photo', '$video']);
  assert.deepEqual(ids('files'), ['$voice', '$pdf']);
  assert.deepEqual(countRoomSharedKinds(messages), { all: 5, links: 2, media: 2, files: 2 });
});

test('an attachment says its type, length and size', () => {
  assert.equal(
    roomSharedAttachmentMeta({ kind: 'file', filename: 'notes.pdf', size: 1200000 }),
    'PDF · 1.2 MB'
  );
  assert.equal(
    roomSharedAttachmentMeta({
      kind: 'video',
      filename: 'demo.mp4',
      durationMs: 61000,
      size: 8600000,
    }),
    'MP4 · 1:01 · 8.6 MB'
  );
  assert.equal(
    roomSharedAttachmentMeta({ kind: 'image', filename: 'image', mimeType: 'image/png' }),
    'PNG'
  );
  assert.equal(roomSharedAttachmentMeta({ kind: 'audio', filename: 'Voice message' }), 'Audio');
});

test('context is the message on one line with links cut to their site, or nothing', () => {
  assert.equal(roomSharedContext(' https://a.example ', ['https://a.example']), '');
  assert.equal(roomSharedContext('(https://a.example).', ['https://a.example']), '');
  assert.equal(
    roomSharedContext('both: https://www.a.example/x?y=1 and https://b.example/z', [
      'https://www.a.example/x?y=1',
      'https://b.example/z',
    ]),
    'both: a.example and b.example'
  );
  assert.equal(roomSharedContext('a caption\nover two lines', []), 'a caption over two lines');
  assert.equal(roomSharedContext('', []), '');
});

test('a link shows its site first, without www', () => {
  assert.deepEqual(roomLinkParts('https://www.Example.org/a/b?c=1#d'), {
    host: 'example.org',
    rest: '/a/b?c=1#d',
  });
  assert.deepEqual(roomLinkParts('http://example.org:8080/'), {
    host: 'example.org:8080',
    rest: '',
  });
  assert.deepEqual(roomLinkParts('not a url'), { host: 'not a url', rest: '' });
});

test('the filter matches every word against link, file name, text and sender', () => {
  const messages = mergeRoomSharedBatches([
    [
      item('$1', 3, 'release notes https://github.com/o/r/releases', [
        'https://github.com/o/r/releases',
      ]),
      item('$2', 2, 'https://docs.example/guide', ['https://docs.example/guide'], {
        sender: '@bob:x.org',
      }),
      item('$3', 1, '', [], { attachment: { kind: 'file', filename: 'Q4-budget.xlsx' } }),
    ],
  ]);
  const name = (userId: string) => (userId === '@bob:x.org' ? 'Robert' : undefined);
  const ids = (query: string) =>
    filterRoomSharedMessages(messages, query, name).map((message) => message.eventId);
  assert.deepEqual(ids(''), ['$1', '$2', '$3']);
  assert.deepEqual(ids('GITHUB notes'), ['$1']);
  assert.deepEqual(ids('robert'), ['$2']);
  assert.deepEqual(ids('budget'), ['$3']);
  assert.deepEqual(ids('github robert'), []);
});

test('the listing asks Core for what was shared through the message-search command', () => {
  assert.match(owner, /invokeDesktopWithAvailability<[\s\S]*?>\('matrix_message_search'/);
  assert.match(owner, /listingKind: 'shared'/);
  assert.match(owner, /nextToken: params\.nextToken \|\| undefined/);
  // Pictures are opaque native handles, never a homeserver address.
  assert.doesNotMatch(owner, /mxc:/);
});

test('the panel jumps to the message and says how far it has looked', () => {
  assert.match(panel, /navigateRoom\(room\.roomId, eventId\)/);
  assert.match(panel, /Jump to message/);
  assert.match(panel, /Keep looking/);
  assert.match(panel, /checked to \$\{scannedDate\}/);
  assert.match(panel, /rel="noreferrer noopener"/);
  assert.match(
    panel,
    /nativeMediaDisplayUrl\(\s*nativeThumbnailContentUri\(attachment\.previewHandle/
  );
});

test('room header and side panel expose a links and files surface', () => {
  assert.match(header, /id: 'shared' as const,\s*name: 'Links & Files',\s*label: 'Links & Files'/);
  assert.match(header, /onToggleSidePanel\('shared'\)/);
  assert.match(sidePanel, /<RoomSharedPanel room=\{room\} requestClose=\{requestClose\}/);
});
