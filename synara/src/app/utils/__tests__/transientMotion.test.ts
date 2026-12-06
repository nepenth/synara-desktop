import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  FOLDS_POP_OUT_CLASS,
  FOLDS_POP_OUT_CONTAINER_CLASS,
  SAFE_RENDER_SELECTOR,
  transientMotionAllowedFor,
  transientTransition,
} from '../motion';
import {
  INTERACTION_ORIGIN_MAX_AGE_MS,
  clearInteractionOrigin,
  pointRect,
  recentInteractionOrigin,
  recordInteractionOrigin,
} from '../interactionOrigin';
import { popOutStartScale, popOutTransformOrigin } from '../popOutMotion';
import {
  sameSelectionBox,
  selectionBoxWithin,
  selectionIndicatorStyle,
  slidesFor,
} from '../../components/ui/slidingSelection';
import {
  TOAST_BOTTOM_OFFSET,
  TOAST_EDGE_MARGIN,
  TOAST_ORIGIN_GAP,
  toastPlacement,
} from '../../components/toast/toastPlacement';
import {
  MAX_TOAST_MESSAGE_CHARS,
  currentToast,
  dismissToast,
  resetToasts,
  showToast,
  subscribeToast,
} from '../../components/toast/toastStore';

const source = (path: string) => readFileSync(path, 'utf8');
const withoutComments = (text: string) =>
  text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');

test('transient motion is off under reduced motion and in safe rendering', () => {
  assert.equal(transientMotionAllowedFor({ reducedMotion: false, renderMode: null }), true);
  assert.equal(transientMotionAllowedFor({ reducedMotion: false, renderMode: 'gpu' }), true);
  assert.equal(transientMotionAllowedFor({ reducedMotion: false, renderMode: 'balanced' }), true);
  assert.equal(transientMotionAllowedFor({ reducedMotion: false, renderMode: 'safe' }), false);
  assert.equal(transientMotionAllowedFor({ reducedMotion: true, renderMode: 'gpu' }), false);
});

test('a transient transition carries both of its off switches', () => {
  const rule = transientTransition('transform 220ms ease', '&[data-animate="true"]');
  assert.deepEqual(rule.selectors, {
    '&[data-animate="true"]': { transition: 'transform 220ms ease' },
    [`${SAFE_RENDER_SELECTOR} &[data-animate="true"]`]: { transition: 'none' },
  });
  assert.deepEqual(rule['@media'], {
    '(prefers-reduced-motion: reduce)': {
      selectors: { '&[data-animate="true"]': { transition: 'none' } },
    },
  });
});

test('the place of an action is only its cause for a short while', () => {
  clearInteractionOrigin();
  assert.equal(recentInteractionOrigin(0), undefined);
  recordInteractionOrigin({ left: 10, top: 20, width: 30, height: 40 }, 1000);
  assert.deepEqual(recentInteractionOrigin(1000 + INTERACTION_ORIGIN_MAX_AGE_MS), {
    left: 10,
    top: 20,
    width: 30,
    height: 40,
  });
  assert.equal(recentInteractionOrigin(1001 + INTERACTION_ORIGIN_MAX_AGE_MS), undefined);
  assert.deepEqual(pointRect(5, 6), { left: 5, top: 6, width: 0, height: 0 });
  clearInteractionOrigin();
});

test('a menu grows from the point of its box nearest the opener', () => {
  const box = { left: 100, top: 200, width: 220, height: 300 };
  // A button above the menu, near its left edge.
  assert.deepEqual(popOutTransformOrigin(box, { left: 110, top: 160, width: 32, height: 32 }), {
    x: 26,
    y: 0,
  });
  // A button to the right of the menu, half way down.
  assert.deepEqual(popOutTransformOrigin(box, { left: 330, top: 340, width: 20, height: 20 }), {
    x: 220,
    y: 150,
  });
  // A right-click inside where the menu ends up.
  assert.deepEqual(popOutTransformOrigin(box, pointRect(150, 260)), { x: 50, y: 60 });
  // Nothing was pressed: the middle of the top edge.
  assert.deepEqual(popOutTransformOrigin(box, undefined), { x: 110, y: 0 });
});

test('a large menu starts nearer its full size than a small one', () => {
  assert.equal(popOutStartScale({ left: 0, top: 0, width: 120, height: 80 }), 0.86);
  assert.equal(popOutStartScale({ left: 0, top: 0, width: 400, height: 300 }), 0.91);
  assert.equal(popOutStartScale({ left: 0, top: 0, width: 400, height: 900 }), 0.96);
});

test('the selection box is the chosen option inside the track', () => {
  const track = { left: 40, top: 100, width: 300, height: 34 };
  assert.deepEqual(
    selectionBoxWithin(
      track,
      { left: 104.5, top: 104, width: 80.25, height: 26 },
      { left: 1, top: 1 }
    ),
    { x: 63.5, y: 3, width: 80.25, height: 26 }
  );
  // A hidden control measures as nothing: no indicator, the option draws itself.
  assert.equal(selectionBoxWithin(track, { left: 0, top: 0, width: 0, height: 0 }), undefined);
  assert.deepEqual(selectionIndicatorStyle({ x: 63.5, y: 3, width: 80.25, height: 26 }), {
    width: 80.25,
    height: 26,
    transform: 'translate(63.5px, 3px)',
  });
  assert.equal(sameSelectionBox(undefined, undefined), true);
  assert.equal(
    sameSelectionBox({ x: 1, y: 2, width: 3, height: 4 }, { x: 1, y: 2, width: 3, height: 4 }),
    true
  );
  assert.equal(
    sameSelectionBox({ x: 1, y: 2, width: 3, height: 4 }, { x: 1, y: 2, width: 3, height: 5 }),
    false
  );
});

test('only a change of the chosen value slides', () => {
  assert.equal(slidesFor('a', 'b', true), true);
  // First paint, the same value after a resize, and a control that was hidden.
  assert.equal(slidesFor(undefined, 'a', false), false);
  assert.equal(slidesFor('a', 'a', true), false);
  assert.equal(slidesFor('a', 'b', false), false);
});

test('a toast rests just above its cause and rises out of it', () => {
  const viewport = { width: 1000, height: 700 };
  const toast = { width: 120, height: 32 };
  assert.deepEqual(
    toastPlacement({ left: 400, top: 300, width: 80, height: 28 }, toast, viewport),
    {
      left: 380,
      top: 300 - TOAST_ORIGIN_GAP - 32,
      travel: 14,
      originX: 60,
      originY: 32,
    }
  );
});

test('a toast stays inside the window and drops below a cause at the top', () => {
  const viewport = { width: 1000, height: 700 };
  const toast = { width: 120, height: 32 };
  const nearTopRight = toastPlacement(
    { left: 960, top: 8, width: 30, height: 30 },
    toast,
    viewport
  );
  assert.equal(nearTopRight.left, 1000 - 120 - TOAST_EDGE_MARGIN);
  assert.equal(nearTopRight.top, 8 + 30 + TOAST_ORIGIN_GAP);
  assert.equal(nearTopRight.travel, -14);
  assert.equal(nearTopRight.originX, 975 - nearTopRight.left);
  assert.equal(nearTopRight.originY, 0);

  const nearLeft = toastPlacement({ left: 0, top: 400, width: 20, height: 20 }, toast, viewport);
  assert.equal(nearLeft.left, TOAST_EDGE_MARGIN);
  assert.equal(nearLeft.originX, 0);
});

test('a toast with no cause comes up at the bottom centre', () => {
  assert.deepEqual(
    toastPlacement(undefined, { width: 120, height: 32 }, { width: 1000, height: 700 }),
    {
      left: 440,
      top: 700 - 32 - TOAST_BOTTOM_OFFSET,
      travel: 14,
      originX: 60,
      originY: 32,
    }
  );
});

test('one toast at a time; a newer one replaces it and outlives its dismissal', () => {
  resetToasts();
  clearInteractionOrigin();
  let notified = 0;
  const unsubscribe = subscribeToast(() => {
    notified += 1;
  });

  const first = showToast('  Link copied  ', { now: 0 });
  assert.deepEqual(currentToast(), { id: first, message: 'Link copied', origin: undefined });

  recordInteractionOrigin({ left: 1, top: 2, width: 3, height: 4 }, 100);
  const second = showToast('Message copied', { now: 200 });
  assert.deepEqual(currentToast()?.origin, { left: 1, top: 2, width: 3, height: 4 });
  // The first toast's timer fires late: the second stays.
  dismissToast(first);
  assert.equal(currentToast()?.id, second);
  dismissToast(second);
  assert.equal(currentToast(), undefined);

  // An explicit "no place", an empty message and an over-long one.
  showToast('Saved', { origin: null, now: 250 });
  assert.equal(currentToast()?.origin, undefined);
  assert.equal(showToast('   ', { now: 300 }), 0);
  showToast('x'.repeat(200), { now: 300 });
  assert.equal(currentToast()?.message.length, MAX_TOAST_MESSAGE_CHARS);

  unsubscribe();
  // Three toasts shown after the first, one dismissal that applied.
  assert.equal(notified, 5);
  resetToasts();
  clearInteractionOrigin();
});

test('folds still renders a pop-out as the two elements the grow effect looks for', () => {
  const folds = source('node_modules/folds/dist/index.js');
  assert.match(folds, new RegExp(`var PopOut\\$1 = "${FOLDS_POP_OUT_CLASS}";`));
  assert.match(folds, new RegExp(`var PopOutContainer = "${FOLDS_POP_OUT_CONTAINER_CLASS}";`));
  // The layer is the portal's child and the box is the layer's child.
  assert.match(
    folds,
    /className: classNames\(PopOut\$1, className\), \.\.\.props, ref, children: \/\* @__PURE__ \*\/ jsx\("div", \{ ref: baseRef, className: PopOutContainer, children: content \}\)/
  );
});

test('nothing in the transient movements runs at rest', () => {
  const files = [
    'src/app/utils/interactionOrigin.ts',
    'src/app/utils/popOutMotion.ts',
    'src/app/hooks/useTransientMotion.ts',
    'src/app/components/ui/slidingSelection.ts',
    'src/app/components/ui/slidingSelection.css.ts',
    'src/app/components/ui/SlidingChipRow.tsx',
    'src/app/components/ui/SlidingChipRow.css.ts',
    'src/app/components/toast/ToastHost.tsx',
    'src/app/components/toast/Toast.css.ts',
    'src/app/components/toast/toastStore.ts',
  ];
  for (const path of files) {
    const code = withoutComments(source(path));
    assert.doesNotMatch(code, /requestAnimationFrame|setInterval|\binfinite\b/, path);
    assert.doesNotMatch(code, /iterations\s*:/, path);
  }
  // Each Web Animations call is gated on the policy and has a finite duration.
  for (const path of ['src/app/utils/popOutMotion.ts', 'src/app/components/toast/ToastHost.tsx']) {
    const code = withoutComments(source(path));
    assert.match(code, /transientMotionAllowed\(\)/, path);
    const calls = code.match(/\.animate\(/g)?.length ?? 0;
    const durations = code.match(/duration: TRANSIENT_MOTION\./g)?.length ?? 0;
    assert.ok(
      calls > 0 && calls === durations,
      `${path}: ${calls} animate, ${durations} durations`
    );
  }
  // The sliding selection moves by a CSS transition that has its off switches.
  assert.match(source('src/app/components/ui/slidingSelection.css.ts'), /transientTransition\(/);
});

test('the transient movements are mounted once, at the app root', () => {
  const app = source('src/app/pages/App.tsx');
  assert.match(app, /^\s+useTransientMotion\(portalContainer\);$/m);
  assert.equal(app.match(/<ToastHost \/>/g)?.length, 1);
  // "#portalContainer has children" means "an overlay is open" to the
  // shortcut handlers, so the always-present toast region stays out of it.
  const host = withoutComments(source('src/app/components/toast/ToastHost.tsx'));
  assert.match(host, /document\.body\s*\)/);
  assert.doesNotMatch(host, /portalContainer|container/);
});
