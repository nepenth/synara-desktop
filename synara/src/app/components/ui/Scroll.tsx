import React, { useLayoutEffect, useRef, type MutableRefObject } from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import * as css from './Scroll.css';

export type { ScrollVariants } from './Scroll.css';

export const Scroll = as<'div', css.ScrollVariants>(
  (
    { as: AsScroll = 'div', className, variant, visibility, hideTrack, size, direction, ...props },
    ref
  ) => {
    const scrollLocalRef = useRef<HTMLDivElement | null>(null);

    useLayoutEffect(() => {
      if (scrollLocalRef.current) {
        const $scroll = scrollLocalRef.current;
        if (size === '0') {
          $scroll.setAttribute('data-x-scrollbar-width', '0');
          $scroll.setAttribute('data-y-scrollbar-width', '0');
        } else {
          const xScrollbarWidth = $scroll.offsetHeight - $scroll.clientHeight;
          const yScrollbarWidth = $scroll.offsetWidth - $scroll.clientWidth;

          $scroll.setAttribute('data-x-scrollbar-width', `${xScrollbarWidth}`);
          $scroll.setAttribute('data-y-scrollbar-width', `${yScrollbarWidth}`);
        }
      }
    }, [size]);

    return (
      <AsScroll
        className={classNames(
          css.ScrollRecipe({
            variant,
            visibility,
            hideTrack,
            size,
            direction,
          }),
          className
        )}
        {...props}
        ref={(node: HTMLDivElement | null) => {
          scrollLocalRef.current = node;
          if (!ref) return;
          if (typeof ref === 'function') {
            ref(node);
          } else {
            (ref as MutableRefObject<HTMLDivElement | null>).current = node;
          }
        }}
      />
    );
  }
);
