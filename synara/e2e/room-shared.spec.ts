import { expect, Page, test } from '@playwright/test';

// The room's Links & Files panel, from the production app shell
// (e2e/settings-harness): More options > Links & Files lists the web links and
// attachments posted in the room, newest first, each with who posted it, when,
// and the message around it, and a way to jump to that message. Screenshots
// are written only when SETTINGS_SHOTS_DIR is set.
const SHOTS = process.env.SETTINGS_SHOTS_DIR;
const HARNESS = '/e2e/settings-harness/index.html';
const ROOM = `#/home/${encodeURIComponent('!review:example.test')}/`;

const shot = async (page: Page, name: string) => {
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png` });
};

// A small PNG stands in for the bytes the native media protocol serves.
const PICTURE = Buffer.from(
  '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',
  'base64'
);

const panel = (page: Page) => page.getByTestId('room-shared-panel');
const rows = (page: Page) => panel(page).getByTestId('room-shared-row');
const kind = (page: Page, name: string) =>
  panel(page).getByRole('radiogroup', { name: 'Show' }).getByRole('radio', { name });
const calls = (page: Page) =>
  page.evaluate(() =>
    (
      window as unknown as { synaraSharedListingCalls: Array<Record<string, unknown>> }
    ).synaraSharedListingCalls.filter((call) => call?.listingKind === 'shared')
  );

const openShared = async (page: Page) => {
  const pictures: string[] = [];
  await page.route('**/__synara-media/**', (route) => {
    pictures.push(decodeURIComponent(new URL(route.request().url()).pathname));
    return route.fulfill({ contentType: 'image/png', body: PICTURE });
  });
  await page.goto(`${HARNESS}${ROOM}`);
  await page.getByRole('button', { name: 'More Options', exact: true }).click();
  await page
    .getByRole('group', { name: 'Room tools' })
    .locator('[data-room-menu-tool="shared"]')
    .getByRole('button')
    .first()
    .click();
  await expect(panel(page)).toBeVisible();
  return pictures;
};

test('Links & Files lists links and attachments newest first, through the range', async ({
  page,
}) => {
  const pictures = await openShared(page);
  await expect(rows(page)).toHaveCount(8);
  await expect(panel(page).getByRole('status')).toHaveText(
    'That is everything from the last 30 days.'
  );
  // Site first, then the rest of the address; the full link is the target.
  const first = rows(page).first();
  await expect(first.getByRole('link')).toHaveAttribute(
    'href',
    'https://ci.example.test/synara/runs/4821?tab=summary'
  );
  await expect(first.getByRole('link')).toHaveText('ci.example.test/synara/runs/4821?tab=summary');
  await expect(first).toContainText('The nightly build is green again');

  // A photo: its picture through the native media protocol, name, type and
  // size, and the caption it was posted with.
  const photo = rows(page).nth(1);
  await expect(photo).toContainText('whiteboard-2026-12-05.jpg');
  await expect(photo).toContainText('JPG · 1.8 MB');
  await expect(photo).toContainText('Whiteboard from the planning session');
  await expect(photo.locator('img')).toBeVisible();
  expect(pictures.some((path) => /thumbnail\/\d+x\d+\/crop\/timeline-media-/.test(path))).toBe(
    true
  );
  // A file has an icon, not a picture.
  await expect(rows(page).nth(3)).toContainText('Q4-roadmap-final.pdf');
  await expect(rows(page).nth(3)).toContainText('PDF · 482.0 KB');
  await expect(rows(page).nth(3).locator('img')).toHaveCount(0);
  await expect(rows(page).nth(5)).toContainText('MP4 · 1:01 · 8.6 MB');

  // One listing, carried on with the first batch's token.
  const made = await calls(page);
  expect(made.map((call) => call.nextToken)).toEqual([undefined, 'older']);
  expect(made[0].rooms).toEqual(['!review:example.test']);
  expect(made[0].term).toBe('');
  await shot(page, 'room-shared');
});

test('Links, Media and Files narrow the list without asking again', async ({ page }) => {
  await openShared(page);
  await expect(rows(page)).toHaveCount(8);
  await expect(kind(page, 'All, 8')).toHaveAttribute('aria-checked', 'true');
  const before = (await calls(page)).length;

  await kind(page, 'Links, 4').click();
  await expect(rows(page)).toHaveCount(4);
  await expect(panel(page).getByTestId('room-shared-file')).toHaveCount(0);

  await kind(page, 'Media, 2').click();
  await expect(rows(page)).toHaveCount(2);
  await expect(rows(page).nth(1)).toContainText('scroll-jank.mp4');
  await shot(page, 'room-shared-media');

  await kind(page, 'Files, 2').click();
  await expect(rows(page)).toHaveCount(2);
  await expect(rows(page).first()).toContainText('Q4-roadmap-final.pdf');
  await expect(rows(page).nth(1)).toContainText('Voice message.ogg');
  expect((await calls(page)).length).toBe(before);
});

test('the filter narrows by site, file name, text or person, and a range asks again', async ({
  page,
}) => {
  await openShared(page);
  await expect(rows(page)).toHaveCount(8);
  const filter = panel(page).getByRole('textbox', { name: 'Filter links and files' });
  await filter.fill('github');
  await expect(rows(page)).toHaveCount(1);
  await filter.fill('roadmap');
  await expect(rows(page)).toHaveCount(1);
  await expect(rows(page).first()).toContainText('Q4-roadmap-final.pdf');
  await filter.fill('nothing-like-this');
  await expect(rows(page)).toHaveCount(0);
  await expect(panel(page)).toContainText('Nothing matches “nothing-like-this”.');
  await filter.fill('');

  const before = (await calls(page)).length;
  await panel(page).getByRole('radio', { name: 'All time' }).click();
  await expect(panel(page).getByRole('status')).toHaveText(
    'That is everything shared in this room.'
  );
  const made = await calls(page);
  expect(made.length).toBe(before + 2);
  expect(made[made.length - 2].fromTs).toBe(0);
});

test('Jump to message opens the message in the room and keeps the list', async ({ page }) => {
  await openShared(page);
  await rows(page)
    .nth(6)
    .getByRole('button', { name: /^Jump to the message from/ })
    .click();
  await expect(page).toHaveURL(/%24link-old|\$link-old/);
  await expect(panel(page)).toBeVisible();
  await expect(rows(page)).toHaveCount(8);
});
