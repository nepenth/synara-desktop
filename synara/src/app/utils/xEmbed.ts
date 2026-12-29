/**
 * Official first-party X post embeds. X's undocumented syndication JSON
 * endpoint (`cdn.syndication.twimg.com/tweet-result`) now refuses direct
 * requests with HTTP 403, so posts render inside X's official sandboxed
 * `platform.twitter.com/embed/Tweet.html` frame with `dnt=true`.
 */

const X_HOSTS = new Set([
  'x.com',
  'www.x.com',
  'mobile.x.com',
  'twitter.com',
  'www.twitter.com',
  'mobile.twitter.com',
]);
const STATUS_PATH = /^\/(?:[A-Za-z0-9_]{1,15}|i(?:\/web)?)\/status(?:es)?\/(\d{1,20})(?:\/|$)/;
const POST_ID_PATTERN = /^\d{1,20}$/;
const EMBED_ID_PATTERN = /^[A-Za-z0-9-]{1,64}$/;
const LANG_PATTERN = /^[a-z]{2}(?:-[A-Za-z]{2,4})?$/;
const MAX_EMBED_ID_CHARS = 64;

export const X_EMBED_ORIGIN = 'https://platform.twitter.com';
export const X_EMBED_MIN_HEIGHT = 120;
export const X_EMBED_MAX_HEIGHT = 2400;
export const X_EMBED_DEFAULT_HEIGHT = 280;
export const X_EMBED_LOAD_TIMEOUT_MS = 15_000;

export type XEmbedTheme = 'light' | 'dark';

export type XEmbedMessage =
  { kind: 'resize'; height: number } | { kind: 'rendered' } | { kind: 'no_results' };

/** The post id of an x.com or twitter.com status link. */
export const xStatusId = (value: string): string | undefined => {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    return undefined;
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return undefined;
  if (url.username || url.password || !X_HOSTS.has(url.hostname.toLowerCase())) return undefined;
  return STATUS_PATH.exec(url.pathname)?.[1];
};

/** Normalizes any string (such as React's `useId()`) into a valid X `embedId`. */
export const sanitizeXEmbedId = (raw: string): string => {
  const cleaned = raw.replace(/[^A-Za-z0-9-]/g, '');
  if (!cleaned) return 'synara-x-0';
  return `synara-x-${cleaned}`.slice(0, MAX_EMBED_ID_CHARS);
};

/** Official `platform.twitter.com/embed/Tweet.html` URL with `dnt=true`, or `undefined` on invalid input. */
export const xEmbedIframeUrl = (input: {
  id: string;
  embedId: string;
  theme: XEmbedTheme;
  lang?: string;
}): string | undefined => {
  const lang = input.lang ?? 'en';
  if (
    !POST_ID_PATTERN.test(input.id) ||
    !EMBED_ID_PATTERN.test(input.embedId) ||
    (input.theme !== 'light' && input.theme !== 'dark') ||
    !LANG_PATTERN.test(lang)
  ) {
    return undefined;
  }
  const params = new URLSearchParams([
    ['dnt', 'true'],
    ['embedId', input.embedId],
    ['hideThread', 'true'],
    ['id', input.id],
    ['lang', lang],
    ['theme', input.theme],
  ]);
  return `${X_EMBED_ORIGIN}/embed/Tweet.html?${params.toString()}`;
};

const asObject = (value: unknown): Record<string, unknown> | undefined =>
  value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;

/** Parses a `twttr.embed` postMessage event matching `expectedEmbedId`. */
export const parseXEmbedMessage = (
  data: unknown,
  expectedEmbedId: string
): XEmbedMessage | undefined => {
  if (!EMBED_ID_PATTERN.test(expectedEmbedId)) return undefined;
  let root = asObject(data);
  if (!root && typeof data === 'string') {
    try {
      root = asObject(JSON.parse(data));
    } catch {
      return undefined;
    }
  }
  const embed = asObject(root?.['twttr.embed']);
  if (!embed || embed.id !== expectedEmbedId) return undefined;

  switch (embed.method) {
    case 'twttr.private.resize': {
      const firstParam = Array.isArray(embed.params) ? asObject(embed.params[0]) : undefined;
      const rawHeight = firstParam?.height;
      if (typeof rawHeight !== 'number' || !Number.isFinite(rawHeight) || rawHeight <= 0) {
        return undefined;
      }
      const height = Math.min(
        X_EMBED_MAX_HEIGHT,
        Math.max(X_EMBED_MIN_HEIGHT, Math.ceil(rawHeight))
      );
      return { kind: 'resize', height };
    }
    case 'twttr.private.rendered':
      return { kind: 'rendered' };
    case 'twttr.private.no_results':
      return { kind: 'no_results' };
    default:
      return undefined;
  }
};
