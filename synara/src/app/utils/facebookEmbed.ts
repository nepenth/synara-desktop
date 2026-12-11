import type { DesktopInvokeResult } from './desktop';
import { safeRemoteContentUrl } from './remoteContent';

/**
 * Facebook video and reel embeds. The desktop shell resolves public Facebook
 * video/reel/share links via `plugins/video.php` (`desktop_facebook_video`)
 * and returns the progressive MP4 stream and card metadata; this module
 * recognizes supported links, validates returned `*.fbcdn.net` URLs, and
 * caches results in a bounded session LRU with a TTL.
 */

const FACEBOOK_HOSTS = new Set([
  'facebook.com',
  'www.facebook.com',
  'm.facebook.com',
  'mobile.facebook.com',
  'web.facebook.com',
]);
const FB_WATCH_HOSTS = new Set(['fb.watch', 'www.fb.watch']);
const NUMERIC_ID = /^\d{1,25}$/;
const SHARE_TOKEN = /^[A-Za-z0-9_-]{1,64}$/;
const OWNER_SEGMENT = /^[A-Za-z0-9._-]{1,100}$/;
const SLUG_SEGMENT = /^[A-Za-z0-9._%-]{1,200}$/;
const MAX_TEXT_CHARS = 1000;
const MAX_AUTHOR_CHARS = 120;
const CACHE_TTL_MS = 2 * 60 * 60 * 1000;
export const FACEBOOK_VIDEO_CACHE_CAPACITY = 200;

export type FacebookVideo = {
  id: string;
  /** Validated canonical HTTPS Facebook URL (never raw tracker/http/port message text). */
  url: string;
  canonicalUrl: string;
  authorName?: string;
  avatarUrl?: string;
  text: string;
  videoSrc: string;
  posterUrl?: string;
  width?: number;
  height?: number;
  aspectRatio?: number;
};

export type NativeInvoke = (
  command: string,
  args?: Record<string, unknown>
) => Promise<DesktopInvokeResult<unknown>>;

/**
 * Normalized HTTPS target URL for a supported Facebook video, reel, or share
 * link, or `undefined` when the link is not a Facebook video/reel.
 */
export const facebookVideoUrl = (value: string): string | undefined => {
  let url: URL;
  try {
    url = new URL(value.trim());
  } catch {
    return undefined;
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return undefined;
  if (url.port) return undefined;
  if (url.username || url.password) return undefined;

  const host = url.hostname.toLowerCase();
  const segments = url.pathname.split('/').filter(Boolean);

  if (FB_WATCH_HOSTS.has(host)) {
    if (segments.length === 1 && SHARE_TOKEN.test(segments[0])) {
      return `https://fb.watch/${segments[0]}/`;
    }
    return undefined;
  }

  if (!FACEBOOK_HOSTS.has(host)) return undefined;

  if (
    segments.length === 3 &&
    segments[0] === 'share' &&
    (segments[1] === 'v' || segments[1] === 'r') &&
    SHARE_TOKEN.test(segments[2])
  ) {
    return `https://www.facebook.com/share/${segments[1]}/${segments[2]}/`;
  }

  if (
    segments.length === 2 &&
    (segments[0] === 'reel' || segments[0] === 'reels') &&
    NUMERIC_ID.test(segments[1])
  ) {
    return `https://www.facebook.com/reel/${segments[1]}/`;
  }

  if (
    (segments.length === 1 && (segments[0] === 'watch' || segments[0] === 'video.php')) ||
    (segments.length === 2 && segments[0] === 'watch' && segments[1] === 'live')
  ) {
    const id = url.searchParams.get('v');
    if (id && NUMERIC_ID.test(id)) {
      return `https://www.facebook.com/watch/?v=${id}`;
    }
    return undefined;
  }

  if (segments.length === 2 && segments[0] === 'videos' && NUMERIC_ID.test(segments[1])) {
    return `https://www.facebook.com/watch/?v=${segments[1]}`;
  }

  if (
    segments.length === 3 &&
    OWNER_SEGMENT.test(segments[0]) &&
    segments[1] === 'videos' &&
    NUMERIC_ID.test(segments[2])
  ) {
    return `https://www.facebook.com/${segments[0]}/videos/${segments[2]}/`;
  }

  if (
    segments.length === 4 &&
    OWNER_SEGMENT.test(segments[0]) &&
    segments[1] === 'videos' &&
    SLUG_SEGMENT.test(segments[2]) &&
    NUMERIC_ID.test(segments[3])
  ) {
    return `https://www.facebook.com/${segments[0]}/videos/${segments[3]}/`;
  }

  return undefined;
};

const asObject = (value: unknown): Record<string, unknown> | undefined =>
  value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;

const asString = (value: unknown): string | undefined =>
  typeof value === 'string' && value.length > 0 ? value : undefined;

const asPositiveNumber = (value: unknown): number | undefined =>
  typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : undefined;

const onFbCdn = (value: unknown): string | undefined => {
  const raw = asString(value);
  const safe = raw && safeRemoteContentUrl(raw);
  if (!safe) return undefined;
  const host = new URL(safe).hostname.toLowerCase();
  return host.endsWith('.fbcdn.net') && host.length > '.fbcdn.net'.length ? safe : undefined;
};

const onFbPosterCdn = (value: unknown): string | undefined => {
  const safe = onFbCdn(value);
  if (!safe) return undefined;
  const parsed = new URL(safe);
  if (
    parsed.hostname.toLowerCase().startsWith('static.') ||
    parsed.pathname.includes('/rsrc.php/') ||
    parsed.pathname.includes('/images/emoji.php/')
  ) {
    return undefined;
  }
  return safe;
};

const clipText = (value: string, maxChars: number): string => {
  const trimmed = value.trim();
  const chars = Array.from(trimmed);
  return chars.length > maxChars ? `${chars.slice(0, maxChars).join('')}…` : trimmed;
};

/** Validates the native command's response and pins all media URLs to `*.fbcdn.net`. */
export const parseFacebookVideo = (
  data: unknown,
  requestUrl: string
): FacebookVideo | undefined => {
  const record = asObject(data);
  if (!record) return undefined;
  const id = asString(record.id);
  const videoSrc = onFbCdn(record.videoSrc);
  if (!id || !NUMERIC_ID.test(id) || !videoSrc) return undefined;

  const rawCanonical = asString(record.canonicalUrl);
  const canonicalUrl =
    (rawCanonical && facebookVideoUrl(rawCanonical)) ?? facebookVideoUrl(requestUrl);
  if (!canonicalUrl) return undefined;

  const rawAuthor = asString(record.authorName);
  const authorName = rawAuthor ? clipText(rawAuthor, MAX_AUTHOR_CHARS) : undefined;
  const rawText = typeof record.text === 'string' ? record.text : '';
  const rawWidth = asPositiveNumber(record.width);
  const rawHeight = asPositiveNumber(record.height);
  const rawAspect = asPositiveNumber(record.aspectRatio);

  let width: number | undefined;
  let height: number | undefined;
  let aspectRatio: number | undefined;
  if (rawWidth && rawHeight) {
    const ratio = rawWidth / rawHeight;
    if (ratio >= 0.1 && ratio <= 10) {
      width = rawWidth;
      height = rawHeight;
      aspectRatio = ratio;
    }
  } else if (rawAspect && rawAspect >= 0.1 && rawAspect <= 10) {
    aspectRatio = rawAspect;
  }

  return {
    id,
    url: canonicalUrl,
    canonicalUrl,
    authorName,
    avatarUrl: onFbCdn(record.avatarUrl),
    text: clipText(rawText, MAX_TEXT_CHARS),
    videoSrc,
    posterUrl: onFbPosterCdn(record.posterUrl),
    width,
    height,
    aspectRatio,
  };
};

type CachedEntry = {
  promise: Promise<FacebookVideo | undefined>;
  fetchedAt: number;
};

/** Bounded session LRU of videos by normalized URL, with a TTL for signed CDN URLs. */
const videoCache = new Map<string, CachedEntry>();

const setCacheEntry = (key: string, entry: CachedEntry): void => {
  videoCache.delete(key);
  videoCache.set(key, entry);
  while (videoCache.size > FACEBOOK_VIDEO_CACHE_CAPACITY) {
    const oldest = videoCache.keys().next().value;
    if (oldest === undefined) break;
    videoCache.delete(oldest);
  }
};

export const clearFacebookVideoCache = (): void => {
  videoCache.clear();
};

export const facebookVideoCacheSize = (): number => videoCache.size;

export const fetchFacebookVideo = (
  url: string,
  invoke: NativeInvoke,
  options?: { force?: boolean }
): Promise<FacebookVideo | undefined> => {
  const normalized = facebookVideoUrl(url);
  if (!normalized) return Promise.resolve(undefined);

  const now = Date.now();
  const cached = videoCache.get(normalized);
  if (!options?.force && cached && now - cached.fetchedAt < CACHE_TTL_MS) {
    // Refresh recency in the bounded LRU.
    videoCache.delete(normalized);
    videoCache.set(normalized, cached);
    return cached.promise;
  }

  const promise = (async () => {
    try {
      const result = await invoke('desktop_facebook_video', { url: normalized });
      if (!result.available || !result.value) return undefined;
      return parseFacebookVideo(result.value, normalized);
    } catch {
      return undefined;
    }
  })();

  const entry: CachedEntry = { promise, fetchedAt: now };
  setCacheEntry(normalized, entry);
  // A failed fetch may succeed later; only a parsed video stays cached.
  void promise.then((video) => {
    if (!video && videoCache.get(normalized) === entry) {
      videoCache.delete(normalized);
    }
  });
  return promise;
};
