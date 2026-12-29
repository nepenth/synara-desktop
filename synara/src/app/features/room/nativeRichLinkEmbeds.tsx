import React, { useEffect, useId, useRef, useState } from 'react';
import { isDesktopPlatform, openPlatformExternalUrl } from '../../platform';
import { ThemeKind, useOptionalThemeKind } from '../../hooks/useTheme';
import { invokeDesktopWithAvailability, isSynaraDesktop } from '../../utils/desktop';
import type { InlineGifLink } from '../../utils/gifLinks';
import {
  facebookVideoUrl,
  fetchFacebookVideo,
  type FacebookVideo,
} from '../../utils/facebookEmbed';
import {
  X_EMBED_DEFAULT_HEIGHT,
  X_EMBED_LOAD_TIMEOUT_MS,
  X_EMBED_ORIGIN,
  parseXEmbedMessage,
  sanitizeXEmbedId,
  xEmbedIframeUrl,
  xStatusId,
  type XEmbedTheme,
} from '../../utils/xEmbed';
import * as htmlCss from './nativeTimelineHtml.css';
import { Box, Text } from '../../components/ui';

const openExternal: React.MouseEventHandler<HTMLAnchorElement> = (evt) => {
  if (evt.defaultPrevented || evt.button !== 0 || !isDesktopPlatform()) return;
  const { href } = evt.currentTarget;
  if (!href) return;
  evt.preventDefault();
  void openPlatformExternalUrl(href);
};

/**
 * A Klipy or GIPHY link played in place, loaded straight from the provider
 * as its terms require. If it fails to load, the link shows instead.
 */
export function NativeInlineGif({ gif }: { gif: InlineGifLink }) {
  const [failed, setFailed] = useState(false);
  if (failed) {
    return (
      <a href={gif.url} target="_blank" rel="noreferrer noopener" onClick={openExternal}>
        {gif.url}
      </a>
    );
  }
  return (
    <img
      className={htmlCss.InlineGif}
      src={gif.url}
      alt="GIF"
      loading="lazy"
      referrerPolicy="no-referrer"
      onError={() => setFailed(true)}
      data-testid="inline-gif"
    />
  );
}

/**
 * The official X embed frame for an x.com or twitter.com status link; hidden
 * while loading and removed if X reports `no_results`, errors, or times out.
 */
export function NativeXPostEmbed({ url }: { url: string }) {
  const reactId = useId();
  const themeKind = useOptionalThemeKind();
  const theme: XEmbedTheme = themeKind === ThemeKind.Light ? 'light' : 'dark';
  const statusId = xStatusId(url);
  const desktop = isSynaraDesktop();
  const [generation, setGeneration] = useState(0);
  const [status, setStatus] = useState<'loading' | 'ready' | 'unavailable'>('loading');
  const [height, setHeight] = useState<number>();
  const iframeRef = useRef<HTMLIFrameElement>(null);

  useEffect(() => {
    setGeneration((prev) => prev + 1);
    setStatus('loading');
    setHeight(undefined);
  }, [statusId, theme]);

  const embedId = sanitizeXEmbedId(`${reactId}-${generation}`);
  const iframeUrl =
    desktop && statusId ? xEmbedIframeUrl({ id: statusId, embedId, theme }) : undefined;

  useEffect(() => {
    if (!iframeUrl || status !== 'loading') return undefined;
    const timer = window.setTimeout(() => {
      setStatus((prev) => (prev === 'loading' ? 'unavailable' : prev));
    }, X_EMBED_LOAD_TIMEOUT_MS);
    return () => {
      window.clearTimeout(timer);
    };
  }, [iframeUrl, status]);

  useEffect(() => {
    if (!iframeUrl) return undefined;
    const handleMessage = (event: MessageEvent) => {
      if (event.origin !== X_EMBED_ORIGIN || event.source !== iframeRef.current?.contentWindow) {
        return;
      }
      const parsed = parseXEmbedMessage(event.data, embedId);
      if (!parsed) return;
      if (parsed.kind === 'resize') {
        setHeight(parsed.height);
        setStatus('ready');
      } else if (parsed.kind === 'rendered') {
        setStatus('ready');
      } else if (parsed.kind === 'no_results') {
        setStatus('unavailable');
      }
    };
    window.addEventListener('message', handleMessage);
    return () => {
      window.removeEventListener('message', handleMessage);
    };
  }, [iframeUrl, embedId]);

  if (!iframeUrl || status === 'unavailable') return null;

  return (
    <div
      className={htmlCss.XPostEmbedFrame}
      data-testid="x-post-card"
      style={
        status === 'loading'
          ? { height: 0, opacity: 0, overflow: 'hidden', marginTop: 0, pointerEvents: 'none' }
          : undefined
      }
    >
      <iframe
        ref={iframeRef}
        className={htmlCss.XPostEmbedIframe}
        src={iframeUrl}
        title="X post"
        referrerPolicy="no-referrer"
        sandbox="allow-scripts allow-same-origin allow-popups"
        allow="fullscreen"
        allowFullScreen
        onError={() => setStatus('unavailable')}
        style={{
          height: status === 'ready' ? (height ?? X_EMBED_DEFAULT_HEIGHT) : X_EMBED_DEFAULT_HEIGHT,
          colorScheme: theme,
        }}
        data-testid="x-post-embed-iframe"
      />
    </div>
  );
}

const facebookVideoAspect = (video: FacebookVideo): string | undefined => {
  if (video.width && video.height) return `${video.width} / ${video.height}`;
  if (video.aspectRatio) return `${video.aspectRatio}`;
  return undefined;
};

export function NativeFacebookVideoCard({
  video,
  onVideoError,
}: {
  video: FacebookVideo;
  onVideoError?: () => void;
}) {
  return (
    <div className={htmlCss.XPostCard} data-testid="facebook-video-card">
      {video.authorName || video.avatarUrl ? (
        <Box alignItems="Center" gap="200">
          {video.avatarUrl ? (
            <img
              className={htmlCss.XPostAvatar}
              src={video.avatarUrl}
              alt=""
              referrerPolicy="no-referrer"
            />
          ) : null}
          <Box direction="Column" style={{ minWidth: 0 }}>
            {video.authorName ? (
              <Text size="T300" truncate style={{ fontWeight: 600 }}>
                {video.authorName}
              </Text>
            ) : null}
            <Text size="T200" truncate priority="300">
              Facebook
            </Text>
          </Box>
        </Box>
      ) : null}
      {video.text ? (
        <Text size="T300" style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
          {video.text}
        </Text>
      ) : null}
      {/* eslint-disable-next-line jsx-a11y/media-has-caption -- Facebook embed plugin provides no caption track. */}
      <video
        className={htmlCss.XPostMedia}
        style={{ aspectRatio: facebookVideoAspect(video) }}
        src={video.videoSrc}
        poster={video.posterUrl}
        controls
        playsInline
        preload="none"
        onError={onVideoError}
        data-testid="facebook-video-player"
      />
      <a
        className={htmlCss.XPostSource}
        href={video.canonicalUrl}
        target="_blank"
        rel="noreferrer noopener"
        onClick={openExternal}
      >
        View on Facebook
      </a>
    </div>
  );
}

/** The Facebook video card for a public video, reel, or share link; nothing while loading or unavailable. */
export function NativeFacebookVideoEmbed({ url }: { url: string }) {
  const [video, setVideo] = useState<FacebookVideo>();
  const generationRef = useRef(0);
  const retriedRef = useRef(false);

  useEffect(() => {
    generationRef.current += 1;
    const gen = generationRef.current;
    retriedRef.current = false;
    setVideo(undefined);
    if (!facebookVideoUrl(url) || !isSynaraDesktop()) return undefined;
    void fetchFacebookVideo(url, invokeDesktopWithAvailability).then((next) => {
      if (generationRef.current === gen) setVideo(next);
    });
    return () => {
      generationRef.current += 1;
    };
  }, [url]);

  const handleVideoError = () => {
    if (retriedRef.current || !isSynaraDesktop()) return;
    retriedRef.current = true;
    const gen = generationRef.current;
    void fetchFacebookVideo(url, invokeDesktopWithAvailability, { force: true }).then((next) => {
      if (generationRef.current === gen && next) setVideo(next);
    });
  };

  return video ? <NativeFacebookVideoCard video={video} onVideoError={handleVideoError} /> : null;
}
