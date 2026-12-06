import type { StyleRule } from '@vanilla-extract/css';
import type { DesktopRenderingStatus } from './desktopRendering';

/** The user asked the system to reduce motion (WCAG 2.3.3). */
export const prefersReducedMotion = (): boolean =>
  typeof window !== 'undefined' &&
  typeof window.matchMedia === 'function' &&
  window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/** Smooth scrolling, unless reduced motion is on: then jump. */
export const preferredScrollBehavior = (): 'auto' | 'smooth' =>
  prefersReducedMotion() ? 'auto' : 'smooth';

/*
 * Motion budget for continuous (infinite) animations.
 *
 * An infinite CSS animation repaints the page at the display rate for as long
 * as it is on screen. In Linux "safe" rendering WebKit paints every frame on
 * the CPU, on the same main thread that handles keys. So every infinite
 * animation goes through one policy, driven by two attributes on <html> that
 * `useMotionPolicy` keeps up to date:
 *
 * - `data-window-active="false"`: the window is unfocused or hidden. Infinite
 *   animations pause and pick up where they stopped on focus.
 * - `data-render-mode="safe"`: frames are painted on the CPU. Infinite
 *   animations switch to a `steps()` form that changes a few times a second.
 *   WebKit schedules the next animation update at the next step boundary
 *   when every keyframe interval uses `steps()` (AnimationEffect /
 *   KeyframeEffect `timeToNextTick` → `progressUntilNextStep`), so a stepped
 *   animation costs a few paints a second instead of one per frame. Keyframes
 *   used in safe mode must not carry their own (non-steps) timing function.
 *
 * `prefers-reduced-motion: reduce` stays the strongest setting: whatever a
 * component does under it is left alone, and the stepped form only applies
 * when the user has no motion preference.
 */

export const WINDOW_ACTIVE_ATTRIBUTE = 'data-window-active';
export const RENDER_MODE_ATTRIBUTE = 'data-render-mode';

export const WINDOW_INACTIVE_SELECTOR = `:root[${WINDOW_ACTIVE_ATTRIBUTE}="false"]`;
export const SAFE_RENDER_SELECTOR = `:root[${RENDER_MODE_ATTRIBUTE}="safe"]`;
export const MOTION_ALLOWED_QUERY = '(prefers-reduced-motion: no-preference)';

/**
 * folds does not export the class names of its two infinite animations, the
 * Spinner's rotating svg and the indeterminate ProgressBar packet. A test
 * checks these against folds' stylesheet so a folds upgrade cannot drop them
 * silently.
 */
export const FOLDS_SPINNER_SVG_CLASS = '_31czpkn';
export const FOLDS_PROGRESS_PACKET_CLASS = 'w2djj9p';

export type WindowActivityInput = {
  visibilityState: DocumentVisibilityState;
  hasFocus: boolean;
};

/** "true" only for a visible, focused window. */
export const windowActiveAttribute = ({
  visibilityState,
  hasFocus,
}: WindowActivityInput): 'true' | 'false' =>
  visibilityState === 'visible' && hasFocus ? 'true' : 'false';

/** The running rendering mode, or `undefined` where the shell has no such setting. */
export const renderModeAttribute = (
  status: Pick<DesktopRenderingStatus, 'available' | 'active'>
): DesktopRenderingStatus['active'] | undefined => (status.available ? status.active : undefined);

/** Sets the attribute, or removes it for `undefined`; skips no-op writes. */
export const writeRootAttribute = (
  root: Pick<Element, 'getAttribute' | 'setAttribute' | 'removeAttribute'>,
  name: string,
  value: string | undefined
): void => {
  if (value === undefined) {
    if (root.getAttribute(name) !== null) root.removeAttribute(name);
    return;
  }
  if (root.getAttribute(name) !== value) root.setAttribute(name, value);
};

/** Longhands only, so a component's own `animation-delay` and the pause survive. */
export type SafeRenderAnimation = Pick<
  StyleRule,
  'animationName' | 'animationDuration' | 'animationTimingFunction' | 'animationDirection'
>;

/**
 * Wraps the style rule of an element that runs an infinite animation: pauses
 * it while the window is inactive and swaps in `safe` (a `steps()` form)
 * in safe rendering mode. The rule's own look and its reduced-motion handling
 * are kept as they are.
 */
export const continuousMotion = (rule: StyleRule, safe: SafeRenderAnimation): StyleRule => {
  const media = rule['@media'] ?? {};
  const allowed = media[MOTION_ALLOWED_QUERY] ?? {};
  return {
    ...rule,
    selectors: {
      ...rule.selectors,
      [`${WINDOW_INACTIVE_SELECTOR} &`]: { animationPlayState: 'paused' },
    },
    '@media': {
      ...media,
      [MOTION_ALLOWED_QUERY]: {
        ...allowed,
        selectors: {
          ...allowed.selectors,
          [`${SAFE_RENDER_SELECTOR} &`]: safe,
        },
      },
    },
  };
};

/*
 * Transient motion: a movement that starts on a user action, runs once and
 * ends (a selection sliding to the segment that was picked, a menu growing
 * out of its button, a toast rising from where it was caused).
 *
 * The rule is that nothing animates at rest. A transient movement is a CSS
 * transition or one Web Animations call with a finite duration: no
 * `requestAnimationFrame` loop, no `infinite`, no timer that repaints. Once
 * it has ended the page costs what it cost before.
 *
 * It is left out entirely, so the change is instant, when the user asked for
 * reduced motion and in safe rendering mode, where every frame is painted on
 * the CPU on the thread that also takes keys.
 */

/** Durations in milliseconds and easings shared by the transient movements. */
export const TRANSIENT_MOTION = {
  /** A selection travelling between segments. */
  selection: { duration: 220, easing: 'cubic-bezier(0.3, 0.9, 0.3, 1)' },
  /** A menu or popover growing out of its opener. */
  popOut: { duration: 150, easing: 'cubic-bezier(0.2, 0.9, 0.3, 1)' },
  /** A toast rising from its cause, and fading when it leaves. */
  toast: { duration: 200, exitDuration: 140, easing: 'cubic-bezier(0.2, 0.9, 0.3, 1)' },
} as const;

/**
 * A style rule with a transient CSS `transition` that is switched off under
 * reduced motion and in safe rendering mode. `when` is the selector the
 * transition applies under (`&` for always). Spread it into a `style()`.
 */
export const transientTransition = (transition: string, when = '&'): StyleRule => ({
  selectors: {
    [when]: { transition },
    [`${SAFE_RENDER_SELECTOR} ${when}`]: { transition: 'none' },
  },
  '@media': {
    '(prefers-reduced-motion: reduce)': {
      selectors: { [when]: { transition: 'none' } },
    },
  },
});

export type TransientMotionInput = {
  reducedMotion: boolean;
  renderMode: string | null | undefined;
};

/** Whether a transient movement may run, from the two inputs that forbid it. */
export const transientMotionAllowedFor = ({
  reducedMotion,
  renderMode,
}: TransientMotionInput): boolean => !reducedMotion && renderMode !== 'safe';

/** Whether a transient movement may run in this page, right now. */
export const transientMotionAllowed = (): boolean =>
  typeof document !== 'undefined' &&
  transientMotionAllowedFor({
    reducedMotion: prefersReducedMotion(),
    renderMode: document.documentElement.getAttribute(RENDER_MODE_ATTRIBUTE),
  });

/**
 * folds does not export the class names of the two elements a `PopOut`
 * renders: the layer and, inside it, the fixed box it positions by the
 * opener. `popOutMotion.ts` finds a freshly opened menu by them. A test
 * checks both against folds' build.
 */
export const FOLDS_POP_OUT_CLASS = '_1v6ozra0';
export const FOLDS_POP_OUT_CONTAINER_CLASS = '_1v6ozra1';
