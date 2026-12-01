import { findMessageLinks } from '../../utils/messageLinks';
import type { DesktopInvokeResult } from '../../utils/desktop';
import type { LinkPreviewsMode } from '../../state/settings';
import { hasForbiddenWireFields, isObject } from '../matrix-dto/parseUtil';
import { projectNativeFormattedBody } from './nativeTimelinePresentationProjection';

export const COMPOSER_UNFURL_DEBOUNCE_MS = 400;

/**
 * A room where link previews may load automatically under the default
 * "Trusted rooms" setting: direct messages and invite-only rooms. Public,
 * knock, restricted, and unknown-join-rule rooms require an explicit click
 * so an untrusted room member cannot harvest readers' IPs on sight.
 */
export const isTrustedLinkPreviewRoom = (room: {
  isDirect?: boolean;
  joinRule?: string | null;
}): boolean => room.isDirect === true || room.joinRule === 'invite' || room.joinRule === 'private';

export const linkPreviewsEnabled = (mode: LinkPreviewsMode | boolean): boolean =>
  mode === true || (mode !== false && mode !== 'never');

export const linkPreviewsLoadAutomatically = (
  mode: LinkPreviewsMode | boolean,
  room: { isDirect?: boolean; joinRule?: string | null }
): boolean => {
  if (mode === 'always') return true;
  if (mode === 'never' || mode === false) return false;
  return isTrustedLinkPreviewRoom(room);
};

const ATTACHMENT_MESSAGE_TYPES = new Set(['image', 'file', 'audio', 'video']);
const HANDLE_PATTERN = /^[0-9a-f]{64}$/i;
const MAX_PREVIEW_TEXT = 2048;

export type NativeInvoke = (
  command: string,
  args?: Record<string, unknown>
) => Promise<DesktopInvokeResult<unknown>>;

/**
 * A link preview this device fetched (`desktop_link_preview`). The image is
 * served by the desktop shell on `synara-media:` at `link-preview/<id>`.
 */
export type NativeLinkPreview = {
  url: string;
  title: string;
  description?: string;
  siteName?: string;
  imageHandleId?: string;
};

const inFlight = new Map<string, Promise<NativeLinkPreview | null>>();

const invokeSafely = async (
  command: string,
  args: Record<string, unknown> | undefined,
  invoke: NativeInvoke
): Promise<DesktopInvokeResult<unknown>> => {
  try {
    return await invoke(command, args);
  } catch {
    return { available: false };
  }
};

export const isPreviewCandidateUrl = (value: string): boolean => {
  if (!value || value.length > 2048 || value.trim() !== value) return false;
  try {
    const parsed = new URL(value);
    if (parsed.username || parsed.password) return false;
    // matrix.to links are mentions and permalinks Synara opens itself; a
    // web preview of them is noise (and its card opens the browser).
    if (parsed.hostname.toLowerCase() === 'matrix.to') return false;
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
};

// The same links the timeline draws: a file name or a piece of a path is
// never previewed as a website.
const urlsInText = (text: string): string[] =>
  findMessageLinks(text)
    .map((link) => link.href)
    .filter((href) => /^https?:/i.test(href) && isPreviewCandidateUrl(href));

export const trailingComposerPreviewUrl = (plainText: string): string | undefined => {
  const trimmed = plainText.trim();
  if (!trimmed) return undefined;
  const matches = findMessageLinks(trimmed).filter(
    (match) => /^https?:/i.test(match.href) && isPreviewCandidateUrl(match.href)
  );
  if (matches.length !== 1) return undefined;
  const lastToken = trimmed.split(/\s+/).pop();
  if (!lastToken) return undefined;
  const [match] = matches;
  const hrefNoSlash = match.href.replace(/\/$/, '');
  if (lastToken !== match.href && lastToken !== match.value && lastToken !== hrefNoSlash) {
    return undefined;
  }
  return match.href;
};

export const firstTimelinePreviewUrl = (
  body: string,
  formattedBody?: string
): string | undefined => {
  if (formattedBody) {
    const projection = projectNativeFormattedBody(formattedBody);
    const formatted = projection?.links.find(isPreviewCandidateUrl);
    if (formatted) return formatted;
  }
  return urlsInText(body)[0];
};

export const shouldSkipMessageUnfurl = (input: {
  messageType?: string;
  hasMedia?: boolean;
  skip?: boolean;
}): boolean =>
  Boolean(
    input.skip ||
    input.hasMedia ||
    (input.messageType && ATTACHMENT_MESSAGE_TYPES.has(input.messageType))
  );

/** The URL a message row previews: its first link, unless a skip rule applies. */
export const timelinePreviewUrl = (input: {
  enabled: boolean;
  body: string;
  formattedBody?: string;
  messageType?: string;
  hasMedia?: boolean;
  skip?: boolean;
}): string | undefined => {
  if (!input.enabled || shouldSkipMessageUnfurl(input)) return undefined;
  return firstTimelinePreviewUrl(input.body, input.formattedBody);
};

/** The desktop shell's answer for `url`, or `null` when it is not a valid preview of it. */
export const parseLinkPreview = (value: unknown, url: string): NativeLinkPreview | null => {
  if (!isObject(value) || hasForbiddenWireFields(value)) return null;
  const optional = ['description', 'siteName', 'imageHandleId'] as const;
  const allowed = new Set<string>(['url', 'title', ...optional]);
  if (!Object.keys(value).every((key) => allowed.has(key)) || value.url !== url) return null;
  if (
    typeof value.title !== 'string' ||
    value.title.length === 0 ||
    value.title.length > MAX_PREVIEW_TEXT
  ) {
    return null;
  }
  for (const key of optional) {
    if (!(key in value)) continue;
    const field = value[key];
    if (typeof field !== 'string' || field.length === 0 || field.length > MAX_PREVIEW_TEXT) {
      return null;
    }
  }
  if ('imageHandleId' in value && !HANDLE_PATTERN.test(String(value.imageHandleId))) return null;
  return value as NativeLinkPreview;
};

/**
 * The card's source line: the link's host always comes first, because a page
 * names itself in `og:site_name` and could claim to be any site; the page's
 * own name follows when it says something the host does not.
 */
export const linkPreviewSource = (url: string, siteName?: string): string => {
  let host: string;
  try {
    host = new URL(url).hostname.toLowerCase().replace(/^www\./, '');
  } catch {
    return siteName?.trim() || url;
  }
  const name = siteName?.trim();
  return name && name.toLowerCase() !== host ? `${host} · ${name}` : host;
};

/** Where the desktop shell serves a preview's image on `synara-media:`. */
export const linkPreviewImagePath = (handleId: string): string => `link-preview/${handleId}`;

/**
 * A preview of `url` fetched from this device: the desktop shell requests the
 * page itself and nothing goes through the homeserver, so encrypted rooms
 * preview too. `null` when the Link previews setting is off, outside the
 * desktop app, or when the page has no preview.
 */
export async function fetchDeviceLinkPreview(input: {
  url: string;
  enabled: boolean;
  desktopAvailable: boolean;
  invoke: NativeInvoke;
}): Promise<NativeLinkPreview | null> {
  if (!input.enabled || !input.desktopAvailable || !isPreviewCandidateUrl(input.url)) {
    return null;
  }
  const pending = inFlight.get(input.url);
  if (pending) return pending;
  const task = (async () => {
    const result = await invokeSafely('desktop_link_preview', { url: input.url }, input.invoke);
    if (!result.available) return null;
    return parseLinkPreview(result.value, input.url);
  })();
  inFlight.set(input.url, task);
  try {
    return await task;
  } finally {
    inFlight.delete(input.url);
  }
}
