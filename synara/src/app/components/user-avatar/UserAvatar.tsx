import { color } from '../../theme';
import React, { ReactEventHandler, ReactNode, useEffect, useState } from 'react';
import classNames from 'classnames';
import * as css from './UserAvatar.css';
import colorMXID from '../../../util/colorMXID';
import { useNativeMatrixMediaSrc } from '../../hooks/useNativeMatrixMediaSrc';
import { NATIVE_AVATAR_THUMBNAIL_PX } from '../../matrix/media';
import { AvatarFallback, AvatarImage } from '../ui';

type UserAvatarProps = {
  className?: string;
  userId: string;
  src?: string;
  alt?: string;
  fallbackBackground?: string;
  fallbackColor?: string;
  renderFallback: () => ReactNode;
};
export function UserAvatar({
  className,
  userId,
  src,
  alt,
  fallbackBackground,
  fallbackColor,
  renderFallback,
}: UserAvatarProps) {
  const resolvedSrc = useNativeMatrixMediaSrc(src, { size: NATIVE_AVATAR_THUMBNAIL_PX });
  const [error, setError] = useState(false);

  useEffect(() => {
    setError(false);
  }, [src, resolvedSrc]);

  const handleLoad: ReactEventHandler<HTMLImageElement> = (evt) => {
    evt.currentTarget.setAttribute('data-image-loaded', 'true');
  };

  if (!resolvedSrc || error) {
    return (
      <AvatarFallback
        style={{
          backgroundColor: fallbackBackground ?? colorMXID(userId),
          color: fallbackColor ?? color.Surface.Container,
        }}
        className={classNames(css.UserAvatar, className)}
      >
        {renderFallback()}
      </AvatarFallback>
    );
  }

  return (
    <AvatarImage
      className={classNames(css.UserAvatar, className)}
      src={resolvedSrc}
      alt={alt}
      onError={() => setError(true)}
      onLoad={handleLoad}
      draggable={false}
    />
  );
}
