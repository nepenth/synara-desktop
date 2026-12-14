import { expect, Page, test } from '@playwright/test';
import { accountAvatar, accountMenu, openSettingsFromAvatar } from './accountMenu';

// The account avatar and how Settings opens, from the production app shell
// (e2e/settings-harness): the avatar opens the account menu (status, presence,
// Settings), Settings remembers the last page, links open a page and row, and
// the composer leads to GIF search. Screenshots are written only when
// SETTINGS_SHOTS_DIR is set.
const SHOTS = process.env.SETTINGS_SHOTS_DIR;
const HARNESS = '/e2e/settings-harness/index.html';
const ROOM = '!review:example.test';

const shot = async (page: Page, name: string) => {
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png` });
};

const avatar = accountAvatar;
const menu = accountMenu;
const dialog = (page: Page) => page.getByRole('dialog', { name: 'Settings' });
const pageTitle = (page: Page) => dialog(page).getByRole('heading', { level: 2 });
const nav = (page: Page) => page.getByRole('navigation', { name: 'Settings sections' });

/** A 1×1 PNG for avatar requests, so the picture really loads. */
const PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  'base64'
);
const serveMedia = async (page: Page) => {
  const png = { status: 200, contentType: 'image/png', body: PNG };
  await page.route('**/__synara-media/**', (route) => route.fulfill(png));
  // The bar resolves the avatar to the homeserver's thumbnail URL.
  await page.route('**/_matrix/**/thumbnail/**', (route) => route.fulfill(png));
};

test('the avatar opens the account menu; Settings is in it, and a press on the avatar closes Settings', async ({
  page,
}) => {
  await page.goto(`${HARNESS}#/home/`);
  await expect(avatar(page)).toHaveAccessibleName('Account, Online');
  await expect(avatar(page)).toHaveAttribute('aria-haspopup', 'dialog');
  await expect(avatar(page)).toHaveAttribute('aria-expanded', 'false');
  await avatar(page).click();
  await expect(menu(page)).toBeVisible();
  await expect(dialog(page)).toHaveCount(0);
  await expect(avatar(page)).toHaveAttribute('aria-expanded', 'true');
  // Who is signed in, then status, presence and Settings.
  await expect(menu(page)).toContainText('Reviewer');
  await expect(menu(page)).toContainText('@reviewer:example.test');
  await expect(menu(page).getByRole('button', { name: 'Set a status' })).toBeVisible();
  await expect(menu(page).getByRole('radio')).toHaveText(['Online', 'Away', 'Appear offline']);
  await shot(page, 'account-menu');

  // Escape closes the menu and focus returns to the avatar.
  await page.keyboard.press('Escape');
  await expect(menu(page)).toHaveCount(0);
  await expect(avatar(page)).toHaveAttribute('aria-expanded', 'false');

  // Settings, on General the first time.
  await avatar(page).click();
  await menu(page).getByRole('button', { name: 'Settings' }).click();
  await expect(menu(page)).toHaveCount(0);
  await expect(dialog(page)).toBeVisible();
  await expect(pageTitle(page)).toHaveText('General');
  await expect(avatar(page)).toHaveAttribute('aria-expanded', 'true');
  // Log out is still at the foot of the Settings nav.
  await expect(dialog(page).getByRole('button', { name: 'Log out' })).toBeVisible();

  // In a window wide enough to leave the avatar under the backdrop, a press
  // where it is closes Settings and must open neither Settings nor the menu.
  await page.setViewportSize({ width: 1700, height: 860 });
  const box = (await avatar(page).boundingBox())!;
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
  await expect(dialog(page)).toHaveCount(0);
  await page.waitForTimeout(600);
  await expect(dialog(page)).toHaveCount(0);
  await expect(menu(page)).toHaveCount(0);
  await expect(avatar(page)).toHaveAttribute('aria-expanded', 'false');
  await expect(avatar(page)).toBeFocused();

  // Escape closes Settings too, and focus returns to the avatar.
  await openSettingsFromAvatar(page);
  await page.keyboard.press('Escape');
  await expect(dialog(page)).toHaveCount(0);
  await expect(avatar(page)).toBeFocused();
});

test('presence: the menu sets it, the avatar dot and Settings follow, and it survives a restart', async ({
  page,
}) => {
  await page.goto(`${HARNESS}#/home/`);
  const dot = avatar(page).locator('[data-presence]');
  await expect(dot).toHaveAttribute('data-presence', 'online');
  await avatar(page).click();
  await expect(menu(page).getByRole('radio', { name: 'Online' })).toHaveAttribute(
    'aria-checked',
    'true'
  );
  await menu(page).getByRole('radio', { name: 'Away' }).click();
  await expect(menu(page).getByRole('radio', { name: 'Away' })).toHaveAttribute(
    'aria-checked',
    'true'
  );
  await expect(dot).toHaveAttribute('data-presence', 'unavailable');
  await expect(avatar(page)).toHaveAccessibleName('Account, Away');
  await shot(page, 'account-menu-away');

  // Settings › Account shows the same choice, and changing it there moves the dot.
  await menu(page).getByRole('button', { name: 'Settings' }).click();
  await nav(page).getByRole('button', { name: 'Account', exact: true }).click();
  const presence = dialog(page).getByRole('region', { name: 'Profile' });
  await expect(presence.getByRole('button', { name: 'Away' })).toHaveAttribute(
    'aria-pressed',
    'true'
  );
  await presence.getByRole('button', { name: 'Appear offline' }).click();
  await expect(presence.getByRole('button', { name: 'Appear offline' })).toHaveAttribute(
    'aria-pressed',
    'true'
  );
  await page.keyboard.press('Escape');
  await expect(dot).toHaveAttribute('data-presence', 'offline');

  // A new start is Online on the homeserver; the choice is put back.
  await page.reload();
  await expect(avatar(page).locator('[data-presence]')).toHaveAttribute('data-presence', 'offline');
  await expect(avatar(page)).toHaveAccessibleName('Account, Appear offline');
});

test('status: set, shown and cleared from the account menu', async ({ page }) => {
  await page.goto(`${HARNESS}#/home/`);
  await avatar(page).click();
  await menu(page).getByRole('button', { name: 'Set a status' }).click();
  await expect(menu(page).getByRole('textbox', { name: 'Status text' })).toBeFocused();
  await menu(page).getByRole('textbox', { name: 'Status emoji' }).fill('🌴');
  await menu(page).getByRole('textbox', { name: 'Status text' }).fill('On holiday');
  await page.keyboard.press('Enter');
  await expect(menu(page).getByRole('button', { name: '🌴 On holiday' })).toBeVisible();
  await shot(page, 'account-menu-status');
  await page.keyboard.press('Escape');

  // Still there when the menu opens again, and in Settings › Account.
  await avatar(page).click();
  await expect(menu(page).getByRole('button', { name: '🌴 On holiday' })).toBeVisible();
  await menu(page).getByRole('button', { name: 'Settings' }).click();
  await nav(page).getByRole('button', { name: 'Account', exact: true }).click();
  await expect(page.getByRole('textbox', { name: 'Status text' })).toHaveValue('On holiday');
  await page.keyboard.press('Escape');

  await avatar(page).click();
  await menu(page).getByRole('button', { name: 'Clear status' }).click();
  await expect(menu(page).getByRole('button', { name: 'Set a status' })).toBeVisible();
});

test('with no presence to ask, the menu keeps status and Settings and the avatar has no dot', async ({
  page,
}) => {
  await page.goto(`${HARNESS}?noPresence#/home/`);
  await expect(avatar(page)).toHaveAccessibleName('Account');
  await expect(avatar(page).locator('[data-presence]')).toHaveCount(0);
  await avatar(page).click();
  await expect(menu(page).getByRole('radio')).toHaveCount(0);
  await expect(menu(page).getByRole('button', { name: 'Settings' })).toBeVisible();
});

test('Settings reopens on the last page viewed', async ({ page }) => {
  await page.goto(`${HARNESS}#/home/`);
  await openSettingsFromAvatar(page);
  await expect(pageTitle(page)).toHaveText('General');
  await nav(page).getByRole('button', { name: 'Privacy', exact: true }).click();
  await expect(pageTitle(page)).toHaveText('Privacy');
  await page.keyboard.press('Escape');
  await expect(dialog(page)).toHaveCount(0);
  await page.waitForTimeout(500);
  await openSettingsFromAvatar(page);
  await expect(pageTitle(page)).toHaveText('Privacy');
  // The route without a page also returns there.
  await page.keyboard.press('Escape');
  await page.goto(`${HARNESS}#/settings/`);
  await expect(pageTitle(page)).not.toHaveText('');
});

test('a link opens Settings at a page and row', async ({ page }) => {
  await page.goto(`${HARNESS}#/settings/media-links/?setting=GIF%20search`);
  await expect(pageTitle(page)).toHaveText('Media & links');
  await expect(page.locator('[data-setting-title="GIF search"]').first()).toBeInViewport();
  await page.goto(`${HARNESS}#/settings/advanced/`);
  await expect(pageTitle(page)).toHaveText('Advanced');
  // An unknown page falls back to the remembered or first page.
  await page.goto(`${HARNESS}#/settings/developer-tools/`);
  await expect(pageTitle(page)).not.toHaveText('Developer tools');
});

test('an unverified session: the avatar warns and opens Security & recovery', async ({ page }) => {
  await page.goto(`${HARNESS}?unverified#/home/`);
  await expect(avatar(page)).toHaveAccessibleName('Account, this session is not verified');
  await expect(avatar(page)).toHaveAttribute('aria-haspopup', 'dialog');
  await avatar(page).click();
  await expect(menu(page)).toHaveCount(0);
  await expect(pageTitle(page)).toHaveText('Security & recovery');
  await expect(page.locator('[data-setting-title="Verify this session"]').first()).toBeVisible();
  await shot(page, 'settings-avatar-unverified');

  // The account menu stays reachable: right-click, or Shift+F10 on the avatar.
  await page.keyboard.press('Escape');
  await expect(dialog(page)).toHaveCount(0);
  await avatar(page).click({ button: 'right' });
  await expect(menu(page).getByRole('radio', { name: 'Away' })).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(menu(page)).toHaveCount(0);
  await avatar(page).focus();
  await page.keyboard.press('Shift+F10');
  await expect(menu(page)).toBeVisible();
});

test('a stale signature: Security says why, and Sessions label only cross-signed sessions Verified', async ({
  page,
}) => {
  await page.goto(`${HARNESS}?staleSignature#/settings/security/`);
  await expect(pageTitle(page)).toHaveText('Security & recovery');
  await expect(dialog(page).getByText("This session can't be verified")).toBeVisible();
  await expect(
    dialog(page).getByText(
      'Your homeserver holds an outdated signature for it. Sign out and sign in again to create a new session.'
    )
  ).toBeVisible();
  // Verifying again cannot help, so the dead-end prompt is not offered.
  await expect(dialog(page).getByText('This session is not verified')).toHaveCount(0);
  await shot(page, 'settings-security-stale-signature');

  await nav(page).getByRole('button', { name: 'Sessions', exact: true }).click();
  await expect(pageTitle(page)).toHaveText('Sessions');
  await expect(dialog(page).getByText('Synara iOS')).toBeVisible();
  // Only the cross-signed phone reads Verified; this session, the stale
  // tablet and the locally matched laptop read Not verified.
  await expect(dialog(page).getByText('Verified', { exact: true })).toHaveCount(1);
  await expect(dialog(page).getByText('Not verified', { exact: true })).toHaveCount(3);
  await expect(
    dialog(page).getByText(
      'Codes matched on this device, but this session is not signed by your identity.'
    )
  ).toBeVisible();
  await expect(
    dialog(page).getByText(
      'Your homeserver holds an outdated signature for this session. Sign it out and sign in again there.'
    )
  ).toBeVisible();
  await expect(
    dialog(page).getByText(
      "This session can't be verified. Your homeserver holds an outdated signature for it. Sign out and sign in again to create a new session."
    )
  ).toBeVisible();
  await shot(page, 'settings-sessions-stale-signature');
});

test('the avatar keeps its picture moving between Home and Activity', async ({ page }) => {
  await serveMedia(page);
  await page.goto(`${HARNESS}?avatar#/home/`);
  const picture = avatar(page).locator('img');
  await expect(picture).toHaveAttribute('data-image-loaded', 'true');
  // Record every time the initial tile ("R" for Reviewer) is drawn in the bar.
  await page.evaluate(() => {
    const win = window as unknown as { fallbackSeen: number };
    win.fallbackSeen = 0;
    new MutationObserver(() => {
      const button = document.querySelector('[data-testid="nav-bar-account"]');
      if (button && !button.querySelector('img')) win.fallbackSeen += 1;
    }).observe(document.body, { childList: true, subtree: true });
  });
  for (const place of ['activity', 'approvals', 'home', 'activity', 'home']) {
    await page.getByTestId(`nav-bar-${place}`).click();
    await page.waitForTimeout(150);
    await expect(picture).toBeVisible();
  }
  expect(
    await page.evaluate(() => (window as unknown as { fallbackSeen: number }).fallbackSeen)
  ).toBe(0);
});

test('the bar is mounted once: the same nodes survive Home, Activity and Approvals', async ({
  page,
}) => {
  await serveMedia(page);
  await page.goto(`${HARNESS}?avatar&unverified#/home/`);
  const bar = page.getByTestId('nav-bottom-bar');
  const badge = avatar(page).locator('[data-badge-role], [aria-hidden="true"]').first();
  await expect(avatar(page).locator('img')).toHaveAttribute('data-image-loaded', 'true');
  await expect(avatar(page)).toHaveAccessibleName('Account, this session is not verified');
  await expect(badge).toBeVisible();
  // Tag the bar, the avatar picture and the warning badge, and watch for the
  // initial or a missing badge in between.
  await page.evaluate(() => {
    const win = window as unknown as {
      tagged: Element[];
      fallbackSeen: number;
      badgeMissing: number;
    };
    const button = document.querySelector('[data-testid="nav-bar-account"]')!;
    win.tagged = [
      document.querySelector('[data-testid="nav-bottom-bar"]')!,
      button.querySelector('img')!,
      button.querySelector('span[aria-hidden="true"]')!,
    ];
    win.fallbackSeen = 0;
    win.badgeMissing = 0;
    new MutationObserver(() => {
      const current = document.querySelector('[data-testid="nav-bar-account"]');
      if (!current) return;
      if (!current.querySelector('img')) win.fallbackSeen += 1;
      if (!current.querySelector('span[aria-hidden="true"]')) win.badgeMissing += 1;
    }).observe(document.body, { childList: true, subtree: true });
  });
  for (const place of ['activity', 'approvals', 'home']) {
    await page.getByTestId(`nav-bar-${place}`).click();
    await page.waitForTimeout(200);
    await expect(bar).toBeVisible();
  }
  const result = await page.evaluate(() => {
    const win = window as unknown as {
      tagged: Element[];
      fallbackSeen: number;
      badgeMissing: number;
    };
    const button = document.querySelector('[data-testid="nav-bar-account"]')!;
    const now = [
      document.querySelector('[data-testid="nav-bottom-bar"]'),
      button.querySelector('img'),
      button.querySelector('span[aria-hidden="true"]'),
    ];
    return {
      same: win.tagged.map((node, index) => node === now[index] && node.isConnected),
      fallbackSeen: win.fallbackSeen,
      badgeMissing: win.badgeMissing,
    };
  });
  expect(result).toEqual({ same: [true, true, true], fallbackSeen: 0, badgeMissing: 0 });
  // The highlight follows the route, and the bar still sits in the list column.
  await expect(page.getByTestId('nav-bar-home')).toHaveAttribute('aria-current', 'page');
  await expect(page.locator('#synara-room-list-pane [data-testid="nav-bottom-bar"]')).toHaveCount(
    1
  );
  // The toggle and the unverified route still work.
  await avatar(page).click();
  await expect(pageTitle(page)).toHaveText('Security & recovery');
  await page.keyboard.press('Escape');
  await expect(dialog(page)).toHaveCount(0);
});

test('the composer keeps its GIF item with GIF search off, and /gif leads to the setting', async ({
  page,
}) => {
  // A provider is configured but GIF search is off (after "Not now").
  await page.addInitScript(() => {
    const stored = JSON.parse(localStorage.getItem('settings') ?? '{}');
    localStorage.setItem(
      'settings',
      JSON.stringify({
        ...stored,
        gifSearchEnabled: false,
        gifOnboardingDismissed: true,
        // Written by this version, so the 2.5 "GIFs on" migration leaves it.
        previewDefaultsVersion: 3,
      })
    );
  });
  // A provider with a key, as a packaged build has (a placeholder key: no
  // GIF request is made in this test).
  await page.route('**/config.json', async (route) => {
    const response = await route.fetch();
    const config = await response.json();
    config.gifPicker = { ...config.gifPicker, enabled: true, apiKey: 'harness-placeholder' };
    await route.fulfill({ response, json: config });
  });
  await page.goto(`${HARNESS}?composer#/home/${ROOM}/`);
  const more = page.getByRole('button', { name: 'More message actions' });
  await more.click();
  const gif = page
    .getByRole('menuitem', { name: 'GIF' })
    .or(page.getByRole('button', { name: 'GIF', exact: true }));
  await expect(gif).toBeVisible();
  await shot(page, 'composer-plus-menu-gif-off');
  await gif.click();
  const prompt = page.getByTestId('gif-enable-prompt');
  await expect(prompt).toContainText('Enable GIFs?');
  await shot(page, 'composer-enable-gifs-prompt');
  await prompt.getByRole('button', { name: 'Open settings' }).click();
  await expect(pageTitle(page)).toHaveText('Media & links');
  await expect(page.locator('[data-setting-title="GIF search"]').first()).toBeInViewport();
  await page.keyboard.press('Escape');
  await expect(dialog(page)).toHaveCount(0);

  // /gif says where the switch is, with an action that opens it.
  const composer = page.getByRole('textbox', { name: /message/i }).first();
  await composer.click();
  await page.keyboard.type('/gif cats');
  await page.keyboard.press('Escape');
  await page.keyboard.press('Enter');
  const alert = page.getByRole('alert').filter({ hasText: 'GIF search' });
  await expect(alert).toContainText('Turn on GIF search in Settings → Media & links to use /gif.');
  await shot(page, 'composer-gif-command-off');
  await alert.getByRole('button', { name: 'Open settings' }).click();
  await expect(pageTitle(page)).toHaveText('Media & links');
});

test('/gif opens the GIF picker and cancels on Escape or clicking outside', async ({ page }) => {
  await page.addInitScript(() => {
    const stored = JSON.parse(localStorage.getItem('settings') ?? '{}');
    localStorage.setItem(
      'settings',
      JSON.stringify({
        ...stored,
        gifSearchEnabled: true,
        gifOnboardingDismissed: true,
        previewDefaultsVersion: 3,
      })
    );
  });
  await page.route('**/config.json', async (route) => {
    const response = await route.fetch();
    const config = await response.json();
    config.gifPicker = {
      ...config.gifPicker,
      enabled: true,
      provider: 'klipy',
      apiKey: 'harness-placeholder',
    };
    await route.fulfill({ response, json: config });
  });
  await page.route('https://api.klipy.com/**', async (route) => {
    await route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ result: true, data: { data: [], has_next: false } }),
    });
  });

  await page.goto(`${HARNESS}?composer#/home/${ROOM}/`);
  const composer = page.getByRole('textbox', { name: /message/i }).first();
  const gifSearch = page.getByRole('textbox', { name: 'Search GIFs' });

  // Open via /gif <query>, then cancel with Escape while the search input is focused.
  await composer.click();
  await page.keyboard.type('/gif cats');
  await page.keyboard.press('Enter');
  await expect(gifSearch).toBeVisible();
  await expect(gifSearch).toHaveValue('cats');
  await expect(gifSearch).toBeFocused();
  await page.keyboard.press('Escape');
  await expect(gifSearch).toBeHidden();
  await expect(composer).toBeFocused();

  // Open again via /gif <query>, then cancel by clicking outside the popout.
  await page.keyboard.type('/gif dogs');
  await page.keyboard.press('Enter');
  await expect(gifSearch).toBeVisible();
  await expect(gifSearch).toHaveValue('dogs');
  await page.mouse.click(20, 20);
  await expect(gifSearch).toBeHidden();
});
