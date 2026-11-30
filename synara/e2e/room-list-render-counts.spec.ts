import { writeFileSync } from 'node:fs';
import { expect, test, type Page } from '@playwright/test';

// How much the production Home list (RoomFoldersFixture: 60 rooms, 3 DMs,
// three folders) does for one room-list wake. A commit hook counts which
// components rendered, the page counts layout reads and native commands, and
// the tests hold the list to a budget, so a change that makes every section
// or row render again for one room's activity fails here.
//
// `RENDER_COUNTS_REPORT=<file>` also writes the numbers as JSON (used to
// compare two checkouts); the budgets are still checked unless
// `RENDER_COUNTS_NO_BUDGET=1`.

type WakeCost = {
  commits: number;
  renderMs: number;
  renders: Record<string, number>;
  layoutReads: number;
  commands: Record<string, number>;
};

declare global {
  interface Window {
    __renderCounts: {
      commits: number;
      renderMs: number;
      renders: Record<string, number>;
      layoutReads: number;
      commands: Record<string, number>;
    };
    __roomFolders: {
      receive: (slug: string, change: Record<string, unknown>) => void;
    };
  }
}

const installCounters = () => {
  const counts = {
    commits: 0,
    renderMs: 0,
    renders: {} as Record<string, number>,
    layoutReads: 0,
    commands: {} as Record<string, number>,
  };
  window.__renderCounts = counts;

  type Fiber = {
    type: unknown;
    flags: number;
    alternate: Fiber | null;
    child: Fiber | null;
    sibling: Fiber | null;
    actualDuration?: number;
  };
  const nameOf = (type: unknown): string | undefined => {
    if (typeof type === 'function') return type.name || undefined;
    if (type && typeof type === 'object') {
      const wrapped = type as { displayName?: string; render?: unknown; type?: unknown };
      return wrapped.displayName ?? nameOf(wrapped.render) ?? nameOf(wrapped.type);
    }
    return undefined;
  };
  // React DevTools' rule: a component rendered in this commit when it is new
  // or carries PerformedWork; a subtree whose child pointer did not change
  // was skipped.
  const PERFORMED_WORK = 1;
  const visit = (fiber: Fiber | null) => {
    let node = fiber;
    while (node) {
      const mounted = node.alternate === null;
      if (typeof node.type !== 'string' && node.type !== null) {
        const name = nameOf(node.type);
        // eslint-disable-next-line no-bitwise
        if (name && (mounted || (node.flags & PERFORMED_WORK) !== 0)) {
          counts.renders[name] = (counts.renders[name] ?? 0) + 1;
        }
      }
      if (mounted || node.child !== node.alternate?.child) visit(node.child);
      node = node.sibling;
    }
  };
  Object.assign(window, {
    __REACT_DEVTOOLS_GLOBAL_HOOK__: {
      supportsFiber: true,
      isDisabled: false,
      renderers: new Map(),
      inject: () => 1,
      onScheduleFiberRoot: () => undefined,
      onCommitFiberUnmount: () => undefined,
      onPostCommitFiberRoot: () => undefined,
      onCommitFiberRoot: (_id: number, root: { current: Fiber }) => {
        counts.commits += 1;
        counts.renderMs += root.current.actualDuration ?? 0;
        if (root.current.child !== root.current.alternate?.child) visit(root.current.child);
      },
    },
  });

  const read = Element.prototype.getBoundingClientRect;
  Element.prototype.getBoundingClientRect = function countedRect(this: Element) {
    counts.layoutReads += 1;
    return read.call(this);
  };
};

const countCommands = () => {
  const count = (command: string) => {
    const { commands } = window.__renderCounts;
    commands[command] = (commands[command] ?? 0) + 1;
  };
  const wrap = (owner: { invoke: (command: string, args?: unknown) => unknown } | undefined) => {
    if (!owner) return;
    const { invoke } = owner;
    Object.assign(owner, {
      invoke: (command: string, args?: unknown) => {
        if (!command.startsWith('plugin:')) count(command);
        return invoke(command, args);
      },
    });
  };
  wrap((window as unknown as { __SYNARA_DESKTOP__?: never }).__SYNARA_DESKTOP__);
  wrap((window as unknown as { __TAURI_INTERNALS__?: never }).__TAURI_INTERNALS__);
};

const pane = (page: Page) => page.locator('#synara-room-list-pane');
const mountedRows = (page: Page) => pane(page).locator('a[data-room-nav-link]').count();

const open = async (page: Page) => {
  await page.addInitScript(installCounters);
  await page.goto('/e2e/room-list-harness/index.html?roomFolders');
  await expect(pane(page).locator('a[data-room-nav-link]').first()).toBeVisible();
  await page.evaluate(countCommands);
  await settle(page);
};

/** Wait until React has stopped committing. */
const settle = async (page: Page) => {
  let last = -1;
  let quiet = 0;
  while (quiet < 3) {
    await page.waitForTimeout(60);
    const commits = await page.evaluate(() => window.__renderCounts.commits);
    quiet = commits === last ? quiet + 1 : 0;
    last = commits;
  }
};

/** What one wake cost, for `change` applied to room `slug`. */
const wake = async (
  page: Page,
  slug: string,
  change: Record<string, unknown>
): Promise<WakeCost> => {
  await page.evaluate(() => {
    const counts = window.__renderCounts;
    counts.commits = 0;
    counts.renderMs = 0;
    counts.renders = {};
    counts.layoutReads = 0;
    counts.commands = {};
  });
  await page.evaluate(([room, summary]) => window.__roomFolders.receive(room, summary), [
    slug,
    change,
  ] as const);
  await settle(page);
  return page.evaluate(() => JSON.parse(JSON.stringify(window.__renderCounts)) as WakeCost);
};

const median = (values: number[]) => [...values].sort((a, b) => a - b)[values.length >> 1];

const summarize = (runs: WakeCost[]) => {
  const names = new Set(runs.flatMap((run) => Object.keys(run.renders)));
  const commands = new Set(runs.flatMap((run) => Object.keys(run.commands)));
  return {
    commits: median(runs.map((run) => run.commits)),
    renderMs: Number(median(runs.map((run) => run.renderMs)).toFixed(2)),
    layoutReads: median(runs.map((run) => run.layoutReads)),
    componentRenders: median(
      runs.map((run) => Object.values(run.renders).reduce((sum, value) => sum + value, 0))
    ),
    renders: Object.fromEntries(
      [...names].sort().map((name) => [name, median(runs.map((run) => run.renders[name] ?? 0))])
    ),
    commands: Object.fromEntries(
      [...commands].sort().map((name) => [name, median(runs.map((run) => run.commands[name] ?? 0))])
    ),
  };
};

/** Section renders (the memoised component reports its inner function's name). */
const sections = (cost: { renders: Record<string, number> }) =>
  (cost.renders.VirtualRoomSection ?? 0) + (cost.renders.VirtualRoomSectionImpl ?? 0);

const REPEAT = 9;
const report: Record<string, unknown> = {};
const budgets = process.env.RENDER_COUNTS_NO_BUDGET !== '1';

test.afterAll(() => {
  const file = process.env.RENDER_COUNTS_REPORT;
  if (file) writeFileSync(file, `${JSON.stringify(report, null, 2)}\n`);
});

test('a wake that changes nothing renders nothing', async ({ page }) => {
  await open(page);
  const runs: WakeCost[] = [];
  for (let index = 0; index < REPEAT; index += 1) {
    runs.push(await wake(page, 'general', {}));
  }
  const cost = summarize(runs);
  report.unchangedWake = cost;
  report.mountedRows = await mountedRows(page);
  if (!budgets) return;
  expect(cost.commits).toBe(0);
});

test("one room's new message preview renders that row, not the list", async ({ page }) => {
  await open(page);
  const runs: WakeCost[] = [];
  for (let index = 0; index < REPEAT; index += 1) {
    runs.push(await wake(page, 'random', { lastMessagePreview: `preview ${index}` }));
  }
  const cost = summarize(runs);
  report.previewChange = cost;
  if (!budgets) return;
  // The row itself may render; no section, and no other row, does.
  expect(sections(cost)).toBe(0);
  expect(cost.renders.RoomNavItemImpl ?? 0).toBeLessThanOrEqual(1);
  expect(cost.layoutReads).toBe(0);
  // The space list above the rooms keeps its items and renders once.
  expect(cost.renders.NavPaneHeader ?? 0).toBeLessThanOrEqual(1);
});

test('a preview in a room that is scrolled out of view renders no section', async ({ page }) => {
  await open(page);
  const runs: WakeCost[] = [];
  for (let index = 0; index < REPEAT; index += 1) {
    runs.push(await wake(page, 'legal-3', { lastMessagePreview: `preview ${index}` }));
  }
  const cost = summarize(runs);
  report.offscreenPreviewChange = cost;
  if (!budgets) return;
  expect(sections(cost)).toBe(0);
  expect(cost.renders.RoomNavItemImpl ?? 0).toBe(0);
});

test('a new unread renders its row and its section only', async ({ page }) => {
  await open(page);
  const runs: WakeCost[] = [];
  for (let index = 0; index < REPEAT; index += 1) {
    runs.push(await wake(page, 'random', { unreadCount: index + 1 }));
  }
  const cost = summarize(runs);
  report.unreadChange = cost;
  if (!budgets) return;
  expect(sections(cost)).toBeLessThanOrEqual(1);
  expect(cost.renders.RoomNavItemImpl ?? 0).toBeLessThanOrEqual(1);
});

test('activity that reorders Rooms renders that section only', async ({ page }) => {
  await open(page);
  const runs: WakeCost[] = [];
  const now = Date.UTC(2026, 10, 19, 13, 0, 0);
  const slugs = ['legal-3', 'finance-3', 'marketing-3', 'sales-3', 'support-3'];
  for (let index = 0; index < REPEAT; index += 1) {
    runs.push(
      await wake(page, slugs[index % slugs.length], { lastActivityTs: now + index * 60_000 })
    );
  }
  const cost = summarize(runs);
  report.reorder = cost;
  if (!budgets) return;
  expect(sections(cost)).toBeLessThanOrEqual(1);
});

const rowsPerSection = (page: Page) =>
  pane(page)
    .locator('[data-room-section]')
    .evaluateAll((all) =>
      all.map((section) => {
        let scroller: Element | null = section.parentElement;
        while (scroller && !/auto|scroll/.test(getComputedStyle(scroller).overflowY)) {
          scroller = scroller.parentElement;
        }
        const view = (scroller ?? document.documentElement).getBoundingClientRect();
        const rows = [...section.querySelectorAll('a[data-room-nav-link]')];
        const visible = rows.filter((row) => {
          const box = row.getBoundingClientRect();
          return box.bottom > view.top && box.top < view.bottom;
        });
        const list = section.lastElementChild?.getBoundingClientRect();
        return {
          section: section.getAttribute('data-room-section') ?? '',
          mounted: rows.length,
          visible: visible.length,
          // How far the section's list is from the visible part of the pane.
          distance: list ? Math.max(list.top - view.bottom, view.top - list.bottom, 0) : 0,
        };
      })
    );

test('a section far from the viewport mounts no rows, and mounts them as it comes near', async ({
  page,
}) => {
  // 300 more rooms in an Archive folder put Rooms and Direct messages far below.
  await page.addInitScript(installCounters);
  await page.goto('/e2e/room-list-harness/index.html?roomFolders&manyFiled');
  await expect(pane(page).locator('a[data-room-nav-link]').first()).toBeVisible();
  await settle(page);
  const top = await rowsPerSection(page);
  report.rowsPerSectionAtTop = top;
  report.mountedRowsAtTop = top.reduce((sum, section) => sum + section.mounted, 0);
  report.viewport = page.viewportSize();

  // The end of the list: Direct messages in view, the first sections far above.
  await pane(page)
    .locator('[data-room-section="directs"]')
    .evaluate((section) => section.scrollIntoView({ block: 'end' }));
  await expect(
    pane(page).locator('[data-room-section="directs"] a[data-room-nav-link]')
  ).toHaveCount(3);
  await settle(page);
  const end = await rowsPerSection(page);
  report.rowsPerSectionAtEnd = end;
  report.mountedRowsAtEnd = end.reduce((sum, section) => sum + section.mounted, 0);

  // Back to the top: the first sections mount again.
  await pane(page)
    .locator('[data-room-section="favorites"]')
    .evaluate((section) => section.scrollIntoView({ block: 'start' }));
  await expect(
    pane(page).locator('[data-room-section="favorites"] a[data-room-nav-link]')
  ).toHaveCount(2);
  await settle(page);
  const back = await rowsPerSection(page);
  if (!budgets) return;

  // Rows mount up to the overscan (10 rows of 32px) from the viewport.
  const reach = 320;
  for (const sections of [top, end, back]) {
    for (const section of sections) {
      if (section.distance > reach) {
        expect(section.mounted, `${section.section} at ${section.distance}px`).toBe(0);
      }
    }
    expect(sections.some((section) => section.distance > reach)).toBe(true);
    expect(sections.some((section) => section.visible > 0)).toBe(true);
  }
  expect(back.map((section) => section.mounted)).toEqual(top.map((section) => section.mounted));
});
