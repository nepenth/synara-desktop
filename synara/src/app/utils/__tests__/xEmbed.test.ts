import assert from 'node:assert/strict';
import test from 'node:test';
import {
  X_EMBED_MAX_HEIGHT,
  X_EMBED_MIN_HEIGHT,
  parseXEmbedMessage,
  sanitizeXEmbedId,
  xEmbedIframeUrl,
  xStatusId,
} from '../xEmbed';

test('status links from x.com and twitter.com give the post id', () => {
  assert.equal(
    xStatusId('https://x.com/example/status/1700000000000000001'),
    '1700000000000000001'
  );
  assert.equal(xStatusId('https://twitter.com/example/status/20?s=20'), '20');
  assert.equal(xStatusId('https://mobile.x.com/example/status/20/video/1'), '20');
  assert.equal(xStatusId('https://x.com/i/web/status/20'), '20');
  assert.equal(xStatusId('https://www.twitter.com/example/statuses/20'), '20');
  assert.equal(xStatusId('https://x.com/example'), undefined);
  assert.equal(xStatusId('https://x.com.evil.example/a/status/20'), undefined);
  assert.equal(xStatusId('https://x.com/a/status/20abc'), undefined);
});

test('sanitizeXEmbedId strips disallowed characters and caps length', () => {
  assert.equal(sanitizeXEmbedId(':r1a:'), 'synara-x-r1a');
  assert.equal(sanitizeXEmbedId(':::'), 'synara-x-0');
  assert.equal(sanitizeXEmbedId(''), 'synara-x-0');
  assert.equal(sanitizeXEmbedId('a'.repeat(100)).length, 64);
  assert.equal(sanitizeXEmbedId('abc-123_XYZ'), 'synara-x-abc-123XYZ');
  assert.notEqual(sanitizeXEmbedId(':r1:-0'), sanitizeXEmbedId(':r1:-1'));
});

test('xEmbedIframeUrl builds validated official Tweet.html URLs', () => {
  assert.equal(
    xEmbedIframeUrl({ id: '20', embedId: 'synara-x-1', theme: 'dark' }),
    'https://platform.twitter.com/embed/Tweet.html?dnt=true&embedId=synara-x-1&hideThread=true&id=20&lang=en&theme=dark'
  );
  assert.equal(
    xEmbedIframeUrl({
      id: '1700000000000000001',
      embedId: 'synara-x-2',
      theme: 'light',
      lang: 'en-US',
    }),
    'https://platform.twitter.com/embed/Tweet.html?dnt=true&embedId=synara-x-2&hideThread=true&id=1700000000000000001&lang=en-US&theme=light'
  );
  assert.equal(xEmbedIframeUrl({ id: '', embedId: 'synara-x-1', theme: 'dark' }), undefined);
  assert.equal(xEmbedIframeUrl({ id: '20abc', embedId: 'synara-x-1', theme: 'dark' }), undefined);
  assert.equal(
    xEmbedIframeUrl({ id: '1'.repeat(21), embedId: 'synara-x-1', theme: 'dark' }),
    undefined
  );
  assert.equal(xEmbedIframeUrl({ id: '20', embedId: 'bad_id!', theme: 'dark' }), undefined);
  assert.equal(xEmbedIframeUrl({ id: '20', embedId: 'a'.repeat(65), theme: 'dark' }), undefined);
  assert.equal(
    xEmbedIframeUrl({ id: '20', embedId: 'synara-x-1', theme: 'dark', lang: 'english' }),
    undefined
  );
});

test('parseXEmbedMessage handles resize clamping, JSON strings, rendered, and no_results', () => {
  assert.deepEqual(
    parseXEmbedMessage(
      {
        'twttr.embed': {
          id: 'synara-x-1',
          method: 'twttr.private.resize',
          params: [{ height: 342.2 }],
        },
      },
      'synara-x-1'
    ),
    { kind: 'resize', height: 343 }
  );
  assert.deepEqual(
    parseXEmbedMessage(
      JSON.stringify({
        'twttr.embed': {
          id: 'synara-x-1',
          method: 'twttr.private.resize',
          params: [{ height: 10 }],
        },
      }),
      'synara-x-1'
    ),
    { kind: 'resize', height: X_EMBED_MIN_HEIGHT }
  );
  assert.deepEqual(
    parseXEmbedMessage(
      {
        'twttr.embed': {
          id: 'synara-x-1',
          method: 'twttr.private.resize',
          params: [{ height: 5000 }],
        },
      },
      'synara-x-1'
    ),
    { kind: 'resize', height: X_EMBED_MAX_HEIGHT }
  );
  assert.deepEqual(
    parseXEmbedMessage(
      { 'twttr.embed': { id: 'synara-x-1', method: 'twttr.private.rendered' } },
      'synara-x-1'
    ),
    { kind: 'rendered' }
  );
  assert.deepEqual(
    parseXEmbedMessage(
      { 'twttr.embed': { id: 'synara-x-1', method: 'twttr.private.no_results' } },
      'synara-x-1'
    ),
    { kind: 'no_results' }
  );

  // Mismatched embedId, bad heights, unknown methods, invalid JSON
  assert.equal(
    parseXEmbedMessage(
      { 'twttr.embed': { id: 'other', method: 'twttr.private.rendered' } },
      'synara-x-1'
    ),
    undefined
  );
  assert.equal(
    parseXEmbedMessage(
      {
        'twttr.embed': {
          id: 'synara-x-1',
          method: 'twttr.private.resize',
          params: [{ height: 0 }],
        },
      },
      'synara-x-1'
    ),
    undefined
  );
  assert.equal(
    parseXEmbedMessage(
      {
        'twttr.embed': {
          id: 'synara-x-1',
          method: 'twttr.private.resize',
          params: [{ height: -20 }],
        },
      },
      'synara-x-1'
    ),
    undefined
  );
  assert.equal(
    parseXEmbedMessage(
      {
        'twttr.embed': {
          id: 'synara-x-1',
          method: 'twttr.private.resize',
          params: [{ height: '400' }],
        },
      },
      'synara-x-1'
    ),
    undefined
  );
  assert.equal(
    parseXEmbedMessage(
      { 'twttr.embed': { id: 'synara-x-1', method: 'twttr.private.unknown' } },
      'synara-x-1'
    ),
    undefined
  );
  assert.equal(parseXEmbedMessage('not json', 'synara-x-1'), undefined);
  assert.equal(parseXEmbedMessage(null, 'synara-x-1'), undefined);
  assert.equal(
    parseXEmbedMessage(
      { 'twttr.embed': { id: 'bad_id', method: 'twttr.private.rendered' } },
      'bad_id'
    ),
    undefined
  );
});
