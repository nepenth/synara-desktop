import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';

const source = (path: string) => readFileSync(path, 'utf8');

const withoutComments = (text: string) =>
  text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');

const sourceFiles = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return entry.name === '__tests__' ? [] : sourceFiles(path);
    return /\.(tsx?|css)$/.test(entry.name) ? [path] : [];
  });

test('every infinite animation in the app goes through the motion budget', () => {
  const unguarded: string[] = [];
  for (const path of sourceFiles('src')) {
    const code = withoutComments(source(path));
    const infinite = code.match(/\binfinite\b/g)?.length ?? 0;
    if (infinite === 0) continue;
    // One continuousMotion() per infinite animation: it pauses the animation
    // in an inactive window and steps it in safe rendering mode.
    const guarded = code.match(/\bcontinuousMotion\(/g)?.length ?? 0;
    if (guarded < infinite) unguarded.push(`${path} (${infinite} infinite, ${guarded} guarded)`);
  }
  assert.deepEqual(unguarded, [], 'wrap infinite animations in continuousMotion (utils/motion.ts)');
});

test('the message highlight pulses a fixed number of times', () => {
  const layout = withoutComments(source('src/app/components/message/layout/layout.css.ts'));
  assert.match(layout, /animationIterationCount: 3/);
  assert.doesNotMatch(layout, /infinite/);
});

test('Synara Spinner and ProgressBar infinite animations use continuousMotion with clean keyframes', () => {
  for (const relPath of [
    'src/app/components/ui/Spinner.css.ts',
    'src/app/components/ui/ProgressBar.css.ts',
  ]) {
    const css = withoutComments(source(relPath));
    assert.match(css, /\bcontinuousMotion\(/, `${relPath} must wrap its infinite animation`);
    assert.match(css, /\bsteps\(/, `${relPath} must step in safe rendering mode`);
    assert.match(
      css,
      /prefers-reduced-motion:\s*reduce/,
      `${relPath} must handle prefers-reduced-motion`
    );
    const keyframeBlocks = [...css.matchAll(/keyframes\(\{([\s\S]*?)\}\);/g)];
    assert.ok(keyframeBlocks.length > 0, `${relPath} must define at least one keyframes() block`);
    for (const keyframes of keyframeBlocks) {
      assert.doesNotMatch(keyframes[1], /animationTimingFunction/);
    }
  }
});

test('the policy is mounted once at the app root', () => {
  const app = source('src/app/pages/App.tsx');
  assert.doesNotMatch(app, /motion\.css/);
  assert.match(app, /^\s+useMotionPolicy\(\);$/m);
  const callers = sourceFiles('src').filter(
    (path) => !path.endsWith('useMotionPolicy.ts') && /useMotionPolicy\(\)/.test(source(path))
  );
  assert.deepEqual(callers, [join('src', 'app', 'pages', 'App.tsx')]);
});
