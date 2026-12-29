import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useLayoutEffect,
  useRef,
  type ReactNode,
} from 'react';
import classNames from 'classnames';
import { as } from 'folds';
import { Portal } from './Portal';
import { getRelativeFixedPosition, type Align, type Position, type RectCords } from './position';
import * as css from './PopOut.css';

const PopOutContainerContext = createContext<Element | DocumentFragment | undefined>(undefined);
export const PopOutContainerProvider = PopOutContainerContext.Provider;
export const usePopOutContainer = (): Element | DocumentFragment | undefined =>
  useContext(PopOutContainerContext);

export interface PopOutProps {
  anchor?: RectCords;
  position?: Position;
  align?: Align;
  offset?: number;
  alignOffset?: number;
  content: ReactNode;
  container?: Element | DocumentFragment;
}

export const PopOut = as<'div', PopOutProps>(
  (
    {
      as: AsPopOut = 'div',
      className,
      anchor,
      position = 'Bottom',
      align = 'Center',
      offset = 10,
      alignOffset = 0,
      content,
      children,
      container,
      ...props
    },
    ref
  ) => {
    const baseRef = useRef<HTMLDivElement>(null);
    const contextContainer = usePopOutContainer();

    const positionPopOut = useCallback(() => {
      const baseEl = baseRef.current;
      if (!baseEl || !anchor) return;

      const pCSS = getRelativeFixedPosition(
        anchor,
        baseEl.getBoundingClientRect(),
        position,
        align,
        offset,
        alignOffset
      );
      baseEl.style.top = pCSS.top ?? 'unset';
      baseEl.style.bottom = pCSS.bottom ?? 'unset';
      baseEl.style.left = pCSS.left ?? 'unset';
      baseEl.style.right = pCSS.right ?? 'unset';
    }, [anchor, position, align, offset, alignOffset]);

    useEffect(() => {
      window.addEventListener('resize', positionPopOut);
      return () => {
        window.removeEventListener('resize', positionPopOut);
      };
    }, [positionPopOut]);

    useLayoutEffect(() => {
      positionPopOut();
    }, [positionPopOut]);

    return (
      <>
        {children}
        {anchor && (
          <Portal container={container ?? contextContainer}>
            <AsPopOut
              data-pop-out="true"
              className={classNames(css.PopOut, className)}
              {...props}
              ref={ref}
            >
              <div ref={baseRef} data-pop-out-container="true" className={css.PopOutContainer}>
                {content}
              </div>
            </AsPopOut>
          </Portal>
        )}
      </>
    );
  }
);
