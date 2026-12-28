import { OriginRect, recentInteractionOrigin } from '../../utils/interactionOrigin';

/*
 * One short confirmation at a time ("Link copied"). A toast says that an
 * action the user just took worked; it is not for errors or for anything the
 * user has to answer. It rises from the place the action happened, which
 * `showToast` picks up from the last press or key unless told otherwise.
 */

export type ToastTone = 'success' | 'info' | 'warning' | 'critical';

export type ToastAction = {
  label: string;
  onClick: () => void;
};

export type Toast = {
  id: number;
  message: string;
  tone?: ToastTone;
  action?: ToastAction;
  /** Optional explicit duration override in milliseconds. */
  durationMs?: number;
  /** Where it was caused, in viewport pixels; undefined when nothing was pressed. */
  origin: OriginRect | undefined;
};

/** How long a standard confirmation toast stays before it fades. */
export const TOAST_VISIBLE_MS = 2200;
/** How long a critical toast stays visible before fading. */
export const TOAST_CRITICAL_VISIBLE_MS = 5000;
/** Minimum duration for actionable / Undo toasts (ADR 0007 §3). */
export const TOAST_UNDO_VISIBLE_MS = 8000;

export const MAX_TOAST_MESSAGE_CHARS = 80;

type Listener = () => void;

let current: Toast | undefined;
let nextId = 1;
const listeners = new Set<Listener>();

const publish = (toast: Toast | undefined) => {
  current = toast;
  listeners.forEach((listener) => listener());
};

export const subscribeToast = (listener: Listener): (() => void) => {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
};

export const currentToast = (): Toast | undefined => current;

/**
 * Shows `message`, replacing a toast that is still up. `origin` overrides
 * the place of the last action; `null` means it has no place and it comes up
 * at the bottom of the window.
 */
export const showToast = (
  message: string,
  options: {
    origin?: OriginRect | null;
    now?: number;
    tone?: ToastTone;
    action?: ToastAction;
    durationMs?: number;
  } = {}
): number => {
  const chars = [...message.trim()];
  const text =
    chars.length > MAX_TOAST_MESSAGE_CHARS
      ? `${chars
          .slice(0, MAX_TOAST_MESSAGE_CHARS - 1)
          .join('')
          .trimEnd()}…`
      : chars.join('');
  if (!text) return 0;
  const now = options.now ?? (typeof performance === 'undefined' ? 0 : performance.now());
  const origin = options.origin === undefined ? recentInteractionOrigin(now) : options.origin;
  const id = nextId;
  nextId += 1;
  publish({
    id,
    message: text,
    ...(options.tone ? { tone: options.tone } : {}),
    ...(options.action ? { action: options.action } : {}),
    ...(options.durationMs !== undefined ? { durationMs: options.durationMs } : {}),
    origin: origin ?? undefined,
  });
  return id;
};

/** Removes the toast with `id`; a newer toast is left alone. */
export const dismissToast = (id: number): void => {
  if (current?.id === id) publish(undefined);
};

export const resetToasts = (): void => {
  nextId = 1;
  publish(undefined);
};
