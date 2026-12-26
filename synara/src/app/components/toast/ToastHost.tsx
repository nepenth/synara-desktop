import React, { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { createPortal } from 'react-dom';
import { Icon, Icons, Text } from 'folds';
import { TRANSIENT_MOTION, transientMotionAllowed } from '../../utils/motion';
import { toastPlacement, type ToastPlacement } from './toastPlacement';
import {
  TOAST_VISIBLE_MS,
  currentToast,
  dismissToast,
  subscribeToast,
  type Toast,
} from './toastStore';
import * as css from './Toast.css';

function ToastView({ toast }: { toast: Toast }) {
  const ref = useRef<HTMLDivElement>(null);
  const [placement, setPlacement] = useState<ToastPlacement>();

  // Measure, place, then rise from the cause: one finite animation.
  useLayoutEffect(() => {
    const element = ref.current;
    if (!element) return;
    const { width, height } = element.getBoundingClientRect();
    const next = toastPlacement(
      toast.origin,
      { width, height },
      { width: window.innerWidth, height: window.innerHeight }
    );
    setPlacement(next);
    if (!transientMotionAllowed() || typeof element.animate !== 'function') return;
    const transformOrigin = `${next.originX}px ${next.originY}px`;
    element.animate(
      [
        { transformOrigin, transform: `translateY(${next.travel}px) scale(0.86)`, opacity: 0 },
        { transformOrigin, transform: 'none', opacity: 1 },
      ],
      { duration: TRANSIENT_MOTION.toast.duration, easing: TRANSIENT_MOTION.toast.easing }
    );
  }, [toast]);

  // One timer for its life; it fades, then leaves.
  useEffect(() => {
    let fade: Animation | undefined;
    const leave = () => dismissToast(toast.id);
    const timer = window.setTimeout(() => {
      const element = ref.current;
      if (!element || !transientMotionAllowed() || typeof element.animate !== 'function') {
        leave();
        return;
      }
      fade = element.animate([{ opacity: 1 }, { opacity: 0 }], {
        duration: TRANSIENT_MOTION.toast.exitDuration,
        easing: 'ease-in',
        fill: 'forwards',
      });
      fade.onfinish = leave;
      fade.oncancel = leave;
    }, TOAST_VISIBLE_MS);
    return () => {
      window.clearTimeout(timer);
      if (fade) {
        fade.onfinish = null;
        fade.oncancel = null;
      }
    };
  }, [toast]);

  const tone = toast.tone ?? 'success';
  const iconSrc =
    tone === 'critical' || tone === 'warning'
      ? Icons.Warning
      : tone === 'info'
        ? Icons.Info
        : Icons.Check;

  return (
    <div
      ref={ref}
      className={css.Toast}
      data-testid="toast"
      data-tone={tone}
      data-placed={placement ? 'true' : 'false'}
      style={placement ? { left: placement.left, top: placement.top } : { left: 0, top: 0 }}
    >
      <Icon size="100" src={iconSrc} aria-hidden />
      <Text className={css.ToastText} size="T300">
        {toast.message}
      </Text>
    </div>
  );
}

/**
 * Draws the current toast (`showToast`). Mount once, at the app root. The
 * live region is always present so a screen reader hears a toast that
 * appears in it.
 *
 * It renders into `document.body`, never into `#portalContainer`: the app
 * reads "the portal container has children" as "a menu or dialog is open"
 * (shortcuts, Escape, the composer's focus), and this element is always there.
 */
export function ToastHost() {
  const toast = useSyncExternalStore(subscribeToast, currentToast, currentToast);
  return createPortal(
    <div role="status" aria-live="polite" aria-atomic="true">
      {toast && <ToastView key={toast.id} toast={toast} />}
    </div>,
    document.body
  );
}
