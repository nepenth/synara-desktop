import React, { useEffect, useMemo, useState } from 'react';
import { Box, Icon, Icons, Text } from 'folds';
import { isDesktopPlatform, openPlatformExternalUrl } from '../../platform';
import {
  convertDesktopFileSrc,
  invokeDesktopWithAvailability,
  isSynaraDesktop,
} from '../../utils/desktop';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import * as htmlCss from './nativeTimelineHtml.css';
import {
  fetchDeviceLinkPreview,
  linkPreviewImagePath,
  linkPreviewsEnabled,
  linkPreviewsLoadAutomatically,
  linkPreviewSource,
  timelinePreviewUrl,
  type NativeLinkPreview,
} from './nativeLinkUnfurl';
import { NativeLinkifiedText } from './nativeTimelineFormattedBody';
import { IconButton } from '../../components/ui';

const handleDesktopExternalLinkClick: React.MouseEventHandler<HTMLAnchorElement> = (evt) => {
  if (
    evt.defaultPrevented ||
    evt.button !== 0 ||
    evt.metaKey ||
    evt.ctrlKey ||
    evt.shiftKey ||
    evt.altKey ||
    !isDesktopPlatform()
  ) {
    return;
  }
  const href = evt.currentTarget.href;
  if (!href) return;
  evt.preventDefault();
  void openPlatformExternalUrl(href);
};

/** A message without HTML: its text and links, as the formatted renderer draws links. */
export function NativePlainMessageBody({
  body,
  style,
  after,
}: {
  body: string;
  style?: React.CSSProperties;
  /** Inline trailer after the last word (the "(edited)" marker). */
  after?: React.ReactNode;
}) {
  return (
    <Text size="T300" style={style}>
      <NativeLinkifiedText text={body} />
      {after}
    </Text>
  );
}

export function NativeLinkUnfurlCard({
  preview,
  onDismiss,
}: {
  preview: NativeLinkPreview;
  onDismiss?: () => void;
}) {
  const [imageFailed, setImageFailed] = useState(false);
  const thumbnailSrc =
    preview.imageHandleId && !imageFailed
      ? convertDesktopFileSrc(linkPreviewImagePath(preview.imageHandleId), 'synara-media')
      : undefined;
  const source = linkPreviewSource(preview.url, preview.siteName);

  return (
    <div className={htmlCss.UnfurlCard}>
      <a
        className={htmlCss.UnfurlLink}
        href={preview.url}
        target="_blank"
        rel="noreferrer noopener"
        onClick={handleDesktopExternalLinkClick}
      >
        {thumbnailSrc ? (
          <img
            className={htmlCss.UnfurlThumb}
            src={thumbnailSrc}
            alt=""
            onError={() => setImageFailed(true)}
          />
        ) : null}
        <Box direction="Column" gap="100" grow="Yes" style={{ minWidth: 0, padding: '8px 10px' }}>
          <Text size="T200" truncate>
            {source}
          </Text>
          {preview.title ? (
            <Text size="T300" style={{ fontWeight: 600 }}>
              {preview.title}
            </Text>
          ) : null}
          {preview.description ? (
            <Text size="T200" style={{ opacity: 0.8 }}>
              {preview.description}
            </Text>
          ) : null}
        </Box>
      </a>
      {onDismiss ? (
        <IconButton
          onClick={(event) => {
            event.preventDefault();
            event.stopPropagation();
            onDismiss();
          }}
          variant="SurfaceVariant"
          size="300"
          radii="300"
          aria-label="Dismiss link preview"
        >
          <Icon src={Icons.Cross} size="50" />
        </IconButton>
      ) : null}
    </div>
  );
}

/**
 * The preview card for a message's first link, fetched from this device when
 * Settings > Media & links > Link previews allows it, in encrypted rooms too.
 * Under the default "Trusted rooms" mode, direct messages and invite-only
 * rooms load automatically; other rooms show a click-to-load "Show preview"
 * button so no request leaves the device until the reader asks for it.
 */
export function NativeTimelineLinkUnfurl({
  body,
  formattedBody,
  messageType,
  hasMedia,
  skip,
  isDirect,
  joinRule,
}: {
  body: string;
  formattedBody?: string;
  messageType?: string;
  hasMedia?: boolean;
  skip?: boolean;
  isDirect?: boolean;
  joinRule?: string | null;
}) {
  const [linkPreviews] = useSetting(settingsAtom, 'linkPreviews');
  const enabled = linkPreviewsEnabled(linkPreviews);
  const automatic = linkPreviewsLoadAutomatically(linkPreviews, { isDirect, joinRule });
  const url = useMemo(
    () =>
      timelinePreviewUrl({
        enabled,
        body,
        formattedBody,
        messageType,
        hasMedia,
        skip,
      }),
    [body, enabled, formattedBody, hasMedia, messageType, skip]
  );
  const [revealedUrl, setRevealedUrl] = useState<string | null>(null);
  const [preview, setPreview] = useState<NativeLinkPreview | null>(null);
  const shouldFetch = Boolean(url) && (automatic || revealedUrl === url);

  useEffect(() => {
    if (!url || !shouldFetch) {
      setPreview(null);
      return undefined;
    }
    let cancelled = false;
    void fetchDeviceLinkPreview({
      url,
      enabled,
      desktopAvailable: isSynaraDesktop(),
      invoke: invokeDesktopWithAvailability,
    }).then((next) => {
      if (!cancelled) setPreview(next);
    });
    return () => {
      cancelled = true;
    };
  }, [enabled, shouldFetch, url]);

  if (!url) return null;
  if (!shouldFetch) {
    const host = linkPreviewSource(url);
    return (
      <div>
        <button
          type="button"
          className={htmlCss.UnfurlRevealButton}
          onClick={() => setRevealedUrl(url)}
          aria-label={`Show link preview for ${host}`}
        >
          <Icon src={Icons.Link} size="50" aria-hidden />
          <span>Show preview · {host}</span>
        </button>
      </div>
    );
  }
  if (!preview || preview.url !== url) return null;
  return <NativeLinkUnfurlCard preview={preview} />;
}
