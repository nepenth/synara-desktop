import { expect, Page, test } from '@playwright/test';

// The room header's tools, from the production app shell
// (e2e/settings-harness): the pinned ones are buttons, the rest are listed in
// More options with a star to keep them in the header, and a narrow header
// drops them one at a time. Screenshots are written only when
// SETTINGS_SHOTS_DIR is set.
const SHOTS = process.env.SETTINGS_SHOTS_DIR;
const HARNESS = '/e2e/settings-harness/index.html';
const ROOM = `#/home/${encodeURIComponent('!review:example.test')}/`;

const shot = async (page: Page, name: string) => {
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png` });
};

const header = (page: Page) =>
  page.locator('header[data-tauri-drag-region]').filter({
    has: page.getByRole('heading', { name: 'Design review', level: 1 }),
  });
const more = (page: Page) => header(page).getByRole('button', { name: 'More Options' });
const tools = (page: Page) => page.getByRole('group', { name: 'Room tools' });
/** The tools shown as header buttons, in order. */
const shown = (page: Page) =>
  header(page)
    .locator('[data-room-header-tool][data-shown="true"]')
    .evaluateAll((nodes) => nodes.map((node) => node.getAttribute('data-room-header-tool')));
const star = (page: Page, name: string) =>
  tools(page).getByRole('button', { name: `Keep ${name} in the header` });

test('the header shows the pinned tools; the rest are in More options', async ({ page }) => {
  await page.goto(`${HARNESS}${ROOM}`);
  await expect(header(page)).toBeVisible();
  expect(await shown(page)).toEqual(['call', 'search', 'threads', 'members']);
  // A tool that is not shown is out of the accessibility tree and tab order.
  await expect(header(page).getByRole('button', { name: 'Pinned Messages' })).toHaveCount(0);
  await expect(header(page).getByRole('button', { name: 'Search', exact: true })).toBeVisible();
  await shot(page, 'room-header-default');

  await more(page).click();
  await expect(tools(page).locator('[data-room-menu-tool]')).toHaveCount(8);
  for (const name of ['Call', 'Search', 'Threads', 'Members']) {
    await expect(star(page, name)).toHaveAttribute('aria-pressed', 'true');
  }
  for (const name of ['Widgets', 'Pinned Messages', 'Links & Files', 'Personal Notes']) {
    await expect(star(page, name)).toHaveAttribute('aria-pressed', 'false');
  }
  await shot(page, 'room-header-more');
});

test('a star keeps a tool in the header, another press takes it out, and the choice is kept', async ({
  page,
}) => {
  await page.goto(`${HARNESS}${ROOM}`);
  await more(page).click();
  await star(page, 'Pinned Messages').click();
  await expect(star(page, 'Pinned Messages')).toHaveAttribute('aria-pressed', 'true');
  // The menu stays open, so several can be changed in one go.
  await star(page, 'Call').click();
  await expect(star(page, 'Call')).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(() => shown(page)).toEqual(['search', 'threads', 'pins', 'members']);
  await page.keyboard.press('Escape');
  await expect(header(page).getByRole('button', { name: 'Pinned Messages' })).toBeVisible();
  await expect(header(page).getByRole('button', { name: 'Call' })).toHaveCount(0);
  // The header's width did not change: buttons slid, nothing overflowed.
  const box = (await header(page).boundingBox())!;
  const moreBox = (await more(page).boundingBox())!;
  expect(moreBox.x + moreBox.width).toBeLessThanOrEqual(box.x + box.width);
  await shot(page, 'room-header-pinned');

  await page.reload();
  await expect.poll(() => shown(page)).toEqual(['search', 'threads', 'pins', 'members']);

  // Call still works from More options, opening its menu there.
  await more(page).click();
  await tools(page).getByRole('button', { name: 'Call', exact: true }).click();
  await expect(page.getByRole('button', { name: /Start call/ })).toBeVisible();
});

test('a tool that is open but not in the header puts a dot on More options', async ({ page }) => {
  await page.goto(`${HARNESS}${ROOM}`);
  await expect(page.getByTestId('room-header-more-dot')).toHaveCount(0);
  await more(page).click();
  await star(page, 'Members').click();
  await tools(page)
    .getByRole('button', { name: /Members$/ })
    .first()
    .click();
  await expect.poll(() => shown(page)).toEqual(['call', 'search', 'threads']);
  // Members is open (the fixture starts with the drawer on, so make sure).
  await more(page).click();
  const members = tools(page)
    .locator('[data-room-menu-tool="members"]')
    .getByRole('button')
    .first();
  if ((await members.getAttribute('aria-pressed')) !== 'true') {
    await members.click();
    await more(page).click();
  }
  await page.keyboard.press('Escape');
  await expect(page.getByTestId('room-header-more-dot')).toBeVisible();
});

test('a narrow header drops pinned tools one at a time and never overflows', async ({ page }) => {
  await page.addInitScript(() =>
    localStorage.setItem(
      'synara.roomHeaderTools',
      JSON.stringify(['call', 'widgets', 'search', 'threads', 'pins', 'shared', 'notes', 'members'])
    )
  );
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`${HARNESS}${ROOM}`);
  await expect(header(page)).toBeVisible();
  const all = await shown(page);
  expect(all.length).toBeGreaterThanOrEqual(6);

  let previous = all.length;
  for (const width of [960, 900, 860, 820, 780]) {
    await page.setViewportSize({ width, height: 800 });
    await expect
      .poll(async () => (await shown(page)).length, { message: `at ${width}px` })
      .toBeLessThanOrEqual(previous);
    // Let the collapse finish before measuring.
    await page.waitForTimeout(250);
    const now = await shown(page);
    previous = now.length;
    const box = (await header(page).boundingBox())!;
    const moreBox = (await more(page).boundingBox())!;
    expect(moreBox.x + moreBox.width, `More options at ${width}px`).toBeLessThanOrEqual(
      box.x + box.width + 1
    );
    const title = (await header(page).getByRole('heading', { level: 1 }).boundingBox())!;
    expect(title.width, `the room name at ${width}px`).toBeGreaterThan(60);
    expect(
      await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth),
      `no horizontal overflow at ${width}px`
    ).toBe(true);
  }
  // Call is the last to go; the least important went first.
  const narrow = await shown(page);
  expect(narrow[0]).toBe('call');
  expect(narrow).not.toContain('widgets');
  expect(narrow.length).toBeLessThan(all.length);
  await shot(page, 'room-header-narrow');
});
