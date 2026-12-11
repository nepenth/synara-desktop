import assert from 'node:assert/strict';
import test from 'node:test';
import {
  clearFacebookVideoCache,
  FACEBOOK_VIDEO_CACHE_CAPACITY,
  facebookVideoCacheSize,
  facebookVideoUrl,
  fetchFacebookVideo,
  parseFacebookVideo,
} from '../facebookEmbed';

const sampleVideo = {
  id: '1454507203502087',
  url: 'https://www.facebook.com/reel/1454507203502087/',
  canonicalUrl: 'https://www.facebook.com/reel/1454507203502087/',
  authorName: 'STAR AI',
  avatarUrl: 'https://scontent-lga3-2.xx.fbcdn.net/v/avatar.jpg',
  text: 'Christmas Eve on the porch. 🎄',
  videoSrc: 'https://video-lga3-2.xx.fbcdn.net/o1/v/clip_720.mp4',
  posterUrl: 'https://scontent-lga3-2.xx.fbcdn.net/v/poster.jpg',
  width: 1080,
  height: 1920,
  aspectRatio: 0.5625,
};

test('recognizes Facebook video, reel, watch, and share links', () => {
  assert.equal(
    facebookVideoUrl('https://www.facebook.com/share/v/1CYBXkV3oe/'),
    'https://www.facebook.com/share/v/1CYBXkV3oe/'
  );
  assert.equal(
    facebookVideoUrl('https://m.facebook.com/share/r/abc_123-XYZ/?mibextid=1'),
    'https://www.facebook.com/share/r/abc_123-XYZ/'
  );
  assert.equal(facebookVideoUrl('https://fb.watch/abc123XYZ/'), 'https://fb.watch/abc123XYZ/');
  assert.equal(
    facebookVideoUrl('https://www.facebook.com/reel/1454507203502087/?rdid=abc'),
    'https://www.facebook.com/reel/1454507203502087/'
  );
  assert.equal(
    facebookVideoUrl('https://www.facebook.com/watch/?v=1454507203502087&ref=sharing'),
    'https://www.facebook.com/watch/?v=1454507203502087'
  );
  assert.equal(
    facebookVideoUrl('https://facebook.com/some.page/videos/my-clip/9876543210/'),
    'https://www.facebook.com/some.page/videos/9876543210/'
  );
  assert.equal(
    facebookVideoUrl('https://www.facebook.com/video.php?v=55555'),
    'https://www.facebook.com/watch/?v=55555'
  );

  // Non-video, non-default port, or unsafe URLs are rejected.
  assert.equal(facebookVideoUrl('https://www.facebook.com/somepage'), undefined);
  assert.equal(facebookVideoUrl('https://www.facebook.com/groups/12345'), undefined);
  assert.equal(facebookVideoUrl('https://www.facebook.com/share/p/1CYBXkV3oe/'), undefined);
  assert.equal(facebookVideoUrl('https://facebook.com.evil.example/reel/123'), undefined);
  assert.equal(facebookVideoUrl('https://user:pass@www.facebook.com/reel/123'), undefined);
  assert.equal(facebookVideoUrl('ftp://www.facebook.com/reel/123'), undefined);
  assert.equal(facebookVideoUrl('https://www.facebook.com:4443/reel/123'), undefined);
});

test('parses valid Facebook videos, pins media to fbcdn.net, strips trackers, and clamps aspect ratio', () => {
  const video = parseFacebookVideo(
    sampleVideo,
    'http://m.facebook.com/reel/1454507203502087/?fbclid=TRACK'
  );
  assert.ok(video);
  assert.equal(video.id, '1454507203502087');
  assert.equal(video.url, 'https://www.facebook.com/reel/1454507203502087/');
  assert.equal(video.canonicalUrl, 'https://www.facebook.com/reel/1454507203502087/');
  assert.equal(video.authorName, 'STAR AI');
  assert.equal(video.videoSrc, 'https://video-lga3-2.xx.fbcdn.net/o1/v/clip_720.mp4');
  assert.equal(video.posterUrl, 'https://scontent-lga3-2.xx.fbcdn.net/v/poster.jpg');
  assert.equal(video.avatarUrl, 'https://scontent-lga3-2.xx.fbcdn.net/v/avatar.jpg');
  assert.equal(video.width, 1080);
  assert.equal(video.height, 1920);
  assert.equal(video.aspectRatio, 1080 / 1920);

  // Extreme dimensions outside 0.1..10 are dropped instead of distorting layout.
  const extreme = parseFacebookVideo({ ...sampleVideo, width: 1, height: 16384 }, sampleVideo.url);
  assert.ok(extreme);
  assert.equal(extreme.width, undefined);
  assert.equal(extreme.height, undefined);
  assert.equal(extreme.aspectRatio, undefined);

  // Facebook UI chrome (static.* / rsrc.php) is dropped as poster.
  const chromePoster = parseFacebookVideo(
    {
      ...sampleVideo,
      posterUrl: 'https://static.xx.fbcdn.net/rsrc.php/v3/y1/r/placeholder.gif',
    },
    sampleVideo.url
  );
  assert.ok(chromePoster);
  assert.equal(chromePoster.posterUrl, undefined);

  // Video off fbcdn.net is rejected entirely.
  assert.equal(
    parseFacebookVideo(
      { ...sampleVideo, videoSrc: 'https://evil.example/clip.mp4' },
      sampleVideo.url
    ),
    undefined
  );
  assert.equal(
    parseFacebookVideo(
      { ...sampleVideo, videoSrc: 'https://fbcdn.net.evil.example/clip.mp4' },
      sampleVideo.url
    ),
    undefined
  );

  // Off-CDN avatar/poster are dropped while keeping a valid video.
  const stripped = parseFacebookVideo(
    {
      ...sampleVideo,
      avatarUrl: 'https://evil.example/avatar.jpg',
      posterUrl: 'https://evil.example/poster.jpg',
    },
    sampleVideo.url
  );
  assert.ok(stripped);
  assert.equal(stripped.avatarUrl, undefined);
  assert.equal(stripped.posterUrl, undefined);
});

test('fetchFacebookVideo normalizes URLs without cross-wiring trackers, supports force refresh, and bounds cache', async () => {
  clearFacebookVideoCache();
  const calls: Array<[string, Record<string, unknown> | undefined]> = [];
  const invoke = async (command: string, args?: Record<string, unknown>) => {
    calls.push([command, args]);
    return { available: true, value: sampleVideo };
  };

  const first = await fetchFacebookVideo(
    'http://m.facebook.com/share/v/1CYBXkV3oe/?fbclid=TRACK',
    invoke
  );
  assert.equal(first?.id, '1454507203502087');
  assert.equal(first?.canonicalUrl, 'https://www.facebook.com/reel/1454507203502087/');
  assert.equal(first?.url, 'https://www.facebook.com/reel/1454507203502087/');

  // Cached second call with clean URL hits cache and never leaks first caller's raw tracker URL.
  const second = await fetchFacebookVideo('https://www.facebook.com/share/v/1CYBXkV3oe/', invoke);
  assert.equal(second?.id, '1454507203502087');
  assert.equal(second?.url, 'https://www.facebook.com/reel/1454507203502087/');
  assert.equal(calls.length, 1);

  // Force refresh bypasses the session cache.
  await fetchFacebookVideo('https://www.facebook.com/share/v/1CYBXkV3oe/', invoke, {
    force: true,
  });
  assert.deepEqual(calls, [
    ['desktop_facebook_video', { url: 'https://www.facebook.com/share/v/1CYBXkV3oe/' }],
    ['desktop_facebook_video', { url: 'https://www.facebook.com/share/v/1CYBXkV3oe/' }],
  ]);

  // Unsupported URL never invokes native command.
  assert.equal(await fetchFacebookVideo('https://www.facebook.com/somepage', invoke), undefined);
  assert.equal(calls.length, 2);

  // Cache stays bounded at FACEBOOK_VIDEO_CACHE_CAPACITY.
  clearFacebookVideoCache();
  for (let i = 1; i <= FACEBOOK_VIDEO_CACHE_CAPACITY + 25; i += 1) {
    const id = String(100000 + i);
    const url = `https://www.facebook.com/reel/${id}/`;
    await fetchFacebookVideo(url, async () => ({
      available: true,
      value: { ...sampleVideo, id, url, canonicalUrl: url },
    }));
  }
  assert.equal(facebookVideoCacheSize(), FACEBOOK_VIDEO_CACHE_CAPACITY);
});
