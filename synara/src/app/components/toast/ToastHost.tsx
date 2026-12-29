import React, { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { createPortal } from 'react-dom';
import { Icon, Icons } from 'folds';
import { TRANSIENT_MOTION, transientMotionAllowed } from '../../utils/motion';
import { toastPlacement, type ToastPlacement } from './toastPlacement';
import {
  TOAST_CRITICAL_VISIBLE_MS,
  TOAST_UNDO_VISIBLE_MS,
  TOAST_VISIBLE_MS,
  currentToast,
  dismissToast,
  subscribeToast,
  type Toast,
} from './toastStore';
import * as css from './Toast.css';
import { Button, IconButton, Text } from '../ui';

function effectiveToastDuration(toast: Toast): number {
  if (toast.durationMs !== undefined) return toast.durationMs;
  if (toast.action) return TOAST_UNDO_VISIBLE_MS;
  if (toast.tone === 'critical') return TOAST_CRITICAL_VISIBLE_MS;
  return TOAST_VISIBLE_MS;
}

function ToastView({ toast }: { toast: Toast }) {
  const ref = useRef<HTMLDivElement>(null);
  const [placement, setPlacement] = useState<ToastPlacement>();
  const [paused, setPaused] = useState(false);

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

  // Pause auto-dismiss on hover or focus for actionable / critical toasts.
  useEffect(() => {
    if (paused) return undefined;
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
    }, effectiveToastDuration(toast));
    return () => {
      window.clearTimeout(timer);
      if (fade) {
        fade.onfinish = null;
        fade.oncancel = null;
      }
    };
  }, [toast, paused]);

  const tone = toast.tone ?? 'success';
  const interactive = Boolean(toast.action || tone === 'critical');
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
      data-interactive={interactive ? 'true' : undefined}
      data-placed={placement ? 'true' : 'false'}
      style={placement ? { left: placement.left, top: placement.top } : { left: 0, top: 0 }}
      onMouseEnter={interactive ? () => setPaused(true) : undefined}
      onMouseLeave={interactive ? () => setPaused(false) : undefined}
      onFocus={interactive ? () => setPaused(true) : undefined}
      onBlur={interactive ? () => setPaused(false) : undefined}
    >
      <Icon size="100" src={iconSrc} aria-hidden />
      <Text className={css.ToastText} size="T300">
        {toast.message}
      </Text>
      {toast.action ? (
        <Button
          type="button"
          size="300"
          radii="300"
          variant="Secondary"
          fill="Soft"
          outlined
          onClick={() => {
            toast.action?.onClick();
            dismissToast(toast.id);
          }}
        >
          <Text size="B300">{toast.action.label}</Text>
        </Button>
      ) : interactive ? (
        <IconButton
          type="button"
          size="300"
          radii="Pill"
          variant="Surface"
          fill="None"
          aria-label="Dismiss notification"
          onClick={() => dismissToast(toast.id)}
        >
          <Icon size="100" src={Icons.Cross} />
        </IconButton>
      ) : null}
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
  const isCritical = toast?.tone === 'critical';
  return createPortal(
    <>
      <div role="status" aria-live="polite" aria-atomic="true">
        {toast && !isCritical && <ToastView key={toast.id} toast={toast} />}
      </div>
      {toast && isCritical && (
        <div role="alert" aria-live="assertive" aria-atomic="true">
          <ToastView key={toast.id} toast={toast} />
        </div>
      )}
    </>,
    document.body
  );
}
