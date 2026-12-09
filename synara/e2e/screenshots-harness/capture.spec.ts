import { mkdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { expect, test, type Page } from '@playwright/test';
import { accountAvatar, accountMenu } from '../accountMenu';

const REPO_ROOT = path.resolve(fileURLToPath(new URL('../../..', import.meta.url)));
const OUT_DIR = process.env.SYNARA_SCREENSHOTS_DIR
  ? path.resolve(process.env.SYNARA_SCREENSHOTS_DIR)
  : path.join(REPO_ROOT, 'docs', 'readme');

const HARNESS = '/e2e/screenshots-harness/index.html';
const DESIGN_ROOM = '!design-studio:matrix.example';
const AGENT_OPS_ROOM = '!agent-ops:matrix.example';

// Fixed wall clock (Dec 9, 2026 2:20 PM EST) so message timestamps and approval
// countdowns are deterministic across regenerations.
const FIXED_TIME = new Date('2026-12-09T19:20:00Z');

type AvatarSpec = {
  bgStart: string;
  bgEnd: string;
  fg: string;
  initials: string;
  kind?: 'agent';
};

const AVATAR_SPECS: Record<string, AvatarSpec> = {
  'avatar-maya': { bgStart: '#6C5CE7', bgEnd: '#A29BFE', fg: '#FFFFFF', initials: 'ML' },
  'avatar-ada': { bgStart: '#00B894', bgEnd: '#55EFC4', fg: '#0B2B26', initials: 'AL' },
  'avatar-ben': { bgStart: '#0984E3', bgEnd: '#74B9FF', fg: '#FFFFFF', initials: 'BC' },
  'avatar-hermes': {
    bgStart: '#E17055',
    bgEnd: '#FDCB6E',
    fg: '#1F130B',
    initials: 'H',
    kind: 'agent',
  },
  'avatar-elena': { bgStart: '#E84393', bgEnd: '#FD79A8', fg: '#FFFFFF', initials: 'ER' },
};

const buildAvatarSvg = (spec: AvatarSpec): string => {
  if (spec.kind === 'agent') {
    return [
      '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 96 96">',
      '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">',
      `<stop offset="0%" stop-color="${spec.bgStart}"/>`,
      `<stop offset="100%" stop-color="${spec.bgEnd}"/>`,
      '</linearGradient></defs>',
      '<rect width="96" height="96" fill="url(#g)"/>',
      `<path d="M48 22L68 34V62L48 74L28 62V34L48 22Z" fill="none" stroke="${spec.fg}" stroke-width="5" stroke-linejoin="round"/>`,
      `<circle cx="48" cy="48" r="9" fill="${spec.fg}"/>`,
      '</svg>',
    ].join('');
  }
  return [
    '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 96 96">',
    '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">',
    `<stop offset="0%" stop-color="${spec.bgStart}"/>`,
    `<stop offset="100%" stop-color="${spec.bgEnd}"/>`,
    '</linearGradient></defs>',
    '<rect width="96" height="96" fill="url(#g)"/>',
    `<text x="48" y="57" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, Inter, sans-serif" font-size="34" font-weight="600" fill="${spec.fg}">${spec.initials}</text>`,
    '</svg>',
  ].join('');
};

const setupRoutes = async (page: Page) => {
  const fulfillAvatar = (url: string) => {
    const matchedKey = Object.keys(AVATAR_SPECS).find((key) => url.includes(key));
    const spec = matchedKey ? AVATAR_SPECS[matchedKey] : AVATAR_SPECS['avatar-maya'];
    return {
      status: 200,
      contentType: 'image/svg+xml',
      body: buildAvatarSvg(spec),
    };
  };

  await page.route('**/__synara-media/**', (route) =>
    route.fulfill(fulfillAvatar(route.request().url()))
  );
  await page.route('**/_matrix/**/thumbnail/**', (route) =>
    route.fulfill(fulfillAvatar(route.request().url()))
  );
  await page.route('**/mock-homeserver/**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '{}' })
  );
};

const settlePage = async (page: Page) => {
  await page.evaluate(async () => {
    await document.fonts.ready;
    await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  });
  await page.waitForTimeout(250);
};

const logUnknownCommands = async (page: Page, shotName: string) => {
  const unknown = await page.evaluate(() => {
    const set = (window as unknown as { synaraScreenshotUnknownCommands?: Set<string> })
      .synaraScreenshotUnknownCommands;
    return set ? [...set] : [];
  });
  if (unknown.length > 0) {
    console.warn(`[screenshots:${shotName}] unhandled IPC commands:`, unknown);
  }
};

const capture = async (page: Page, filename: string) => {
  mkdirSync(OUT_DIR, { recursive: true });
  await settlePage(page);
  await logUnknownCommands(page, filename);
  await page.screenshot({ path: path.join(OUT_DIR, filename), animations: 'disabled' });
};

const openRoom = async (
  page: Page,
  options: { os: 'macos' | 'linux'; env?: 'floating' | 'tiling'; roomId: string }
) => {
  await page.clock.install({ time: FIXED_TIME });
  await setupRoutes(page);
  const params = new URLSearchParams({ os: options.os });
  if (options.env) params.set('env', options.env);
  await page.goto(`${HARNESS}?${params.toString()}#/home/${encodeURIComponent(options.roomId)}`);
};

const hideMembersIfOpen = async (page: Page) => {
  const hideBtn = page.getByRole('button', { name: 'Hide Members' });
  if (await hideBtn.isVisible()) {
    await hideBtn.click();
    await expect(page.getByRole('button', { name: 'Show Members' })).toBeVisible();
  }
};

test('capture macOS and Linux README screenshots', async ({ page }) => {
  // 1. macOS — Main timeline + populated room list
  await openRoom(page, { os: 'macos', roomId: DESIGN_ROOM });
  await expect(page.getByText('Design Studio').first()).toBeVisible();
  await expect(page.getByText('v3.12-desktop-polish-notes.md')).toBeVisible();
  await expect(page.getByTestId('macos-traffic-lights-overlay')).toBeVisible();
  await hideMembersIfOpen(page);
  await capture(page, 'macos-timeline.png');

  // 2. macOS — Agent approval card in timeline
  await openRoom(page, { os: 'macos', roomId: AGENT_OPS_ROOM });
  await expect(page.getByText('Agent Ops').first()).toBeVisible();
  await expect(page.getByText('publish-apt-repo.sh --verify')).toBeVisible();
  await hideMembersIfOpen(page);
  await capture(page, 'macos-approvals.png');

  // 3. macOS — Settings › Appearance
  await openRoom(page, { os: 'macos', roomId: DESIGN_ROOM });
  await expect(accountAvatar(page)).toBeVisible();
  await hideMembersIfOpen(page);
  await accountAvatar(page).click();
  await accountMenu(page).getByRole('button', { name: 'Settings' }).click();
  const macDialog = page.getByRole('dialog', { name: 'Settings' });
  await expect(macDialog).toBeVisible();
  await page
    .getByRole('navigation', { name: 'Settings sections' })
    .getByRole('button', { name: 'Appearance' })
    .click();
  await expect(macDialog.getByRole('heading', { level: 2, name: 'Appearance' })).toBeVisible();
  await capture(page, 'macos-settings.png');

  // 4. Linux (floating) — Main timeline + borderless window controls
  await openRoom(page, { os: 'linux', env: 'floating', roomId: DESIGN_ROOM });
  await expect(page.getByText('Design Studio').first()).toBeVisible();
  await expect(page.getByText('v3.12-desktop-polish-notes.md')).toBeVisible();
  await hideMembersIfOpen(page);
  await capture(page, 'linux-timeline.png');

  // 5. Linux (floating) — Agent approval card in timeline
  await openRoom(page, { os: 'linux', env: 'floating', roomId: AGENT_OPS_ROOM });
  await expect(page.getByText('Agent Ops').first()).toBeVisible();
  await expect(page.getByText('publish-apt-repo.sh --verify')).toBeVisible();
  await hideMembersIfOpen(page);
  await capture(page, 'linux-approvals.png');

  // 6. Linux (floating) — Settings › Appearance (includes Linux Tiling mode)
  await openRoom(page, { os: 'linux', env: 'floating', roomId: DESIGN_ROOM });
  await expect(accountAvatar(page)).toBeVisible();
  await hideMembersIfOpen(page);
  await accountAvatar(page).click();
  await accountMenu(page).getByRole('button', { name: 'Settings' }).click();
  const linuxDialog = page.getByRole('dialog', { name: 'Settings' });
  await expect(linuxDialog).toBeVisible();
  await page
    .getByRole('navigation', { name: 'Settings sections' })
    .getByRole('button', { name: 'Appearance' })
    .click();
  await expect(linuxDialog.getByRole('heading', { level: 2, name: 'Appearance' })).toBeVisible();
  await capture(page, 'linux-settings.png');

  // 7. Linux (tiling WM mode) — Borderless with window buttons hidden
  await openRoom(page, { os: 'linux', env: 'tiling', roomId: DESIGN_ROOM });
  await expect(page.getByText('Design Studio').first()).toBeVisible();
  await expect(page.getByText('v3.12-desktop-polish-notes.md')).toBeVisible();
  await hideMembersIfOpen(page);
  await capture(page, 'linux-tiling.png');
});
