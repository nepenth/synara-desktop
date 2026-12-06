import { expect, Page, test } from '@playwright/test';

// The transient movements (utils/motion.ts), from the production app shell
// (e2e/settings-harness): a menu grows out of the button that opened it, a
// selection slides to the option that was picked, a toast rises from the
// action that caused it, and nothing is left animating afterwards.
// Screenshots are written only when SETTINGS_SHOTS_DIR is set.
const SHOTS = process.env.SETTINGS_SHOTS_DIR;
const HARNESS = '/e2e/settings-harness/index.html';
const ROOM = `#/home/${encodeURIComponent('!review:example.test')}/`;

const shot = async (page: Page, name: string) => {
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png` });
};

/** Running animations in the page, as `target class | properties`. */
const running = (page: Page) =>
  page.evaluate(() =>
    document
      .getAnimations()
      .filter((animation) => animation.playState === 'running')
      .map((animation) => {
        const effect = animation.effect as KeyframeEffect | null;
        const properties = effect
          ?.getKeyframes()
          .flatMap((frame) => Object.keys(frame))
          .filter((key) => !['offset', 'easing', 'composite', 'computedOffset'].includes(key));
        return [...new Set(properties)].sort().join(',');
      })
  );

const atRest = async (page: Page) => {
  await expect.poll(() => running(page), { timeout: 3000 }).toEqual([]);
};

const moreOptions = (page: Page) =>
  page.locator('header').getByRole('button', { name: 'More Options', exact: true });

/** The folds pop-out box that is open, with what its opening animation was given. */
const openMenuGrowth = (page: Page) =>
  page.evaluate(() => {
    const box = document.querySelector<HTMLElement>('#portalContainer > div > div');
    if (!box) return undefined;
    const effect = box.getAnimations()[0]?.effect as KeyframeEffect | undefined;
    const first = effect?.getKeyframes()[0] as Record<string, unknown> | undefined;
    const rect = box.getBoundingClientRect();
    return {
      origin: first?.transformOrigin as string | undefined,
      transform: first?.transform as string | undefined,
      duration: effect?.getTiming().duration,
      iterations: effect?.getTiming().iterations,
      rect: { left: rect.left, top: rect.top, width: rect.width, height: rect.height },
    };
  });

test('a menu grows out of the button that opened it, then nothing runs', async ({ page }) => {
  await page.goto(`${HARNESS}${ROOM}`);
  await atRest(page);

  const button = await moreOptions(page).boundingBox();
  // Hold the animation at its first frame so its start can be read.
  await page.evaluate(() => {
    const original = Element.prototype.animate;
    Element.prototype.animate = function hold(this: Element, ...args) {
      const animation = original.apply(this, args as Parameters<Element['animate']>);
      animation.pause();
      (window as unknown as { heldAnimations: Animation[] }).heldAnimations ??= [];
      (window as unknown as { heldAnimations: Animation[] }).heldAnimations.push(animation);
      return animation;
    };
  });
  await moreOptions(page).click();
  await expect(page.getByRole('group', { name: 'Room tools' })).toBeVisible();

  const growth = await openMenuGrowth(page);
  expect(growth?.duration).toBe(150);
  expect(growth?.iterations).toBe(1);
  expect(growth?.transform).toMatch(/^scale\(0\.\d+\)$/);
  await shot(page, 'motion-menu-first-frame');

  await page.evaluate(() => {
    (window as unknown as { heldAnimations: Animation[] }).heldAnimations.forEach((animation) =>
      animation.play()
    );
  });
  await atRest(page);
  // The origin is the point of the menu nearest the button's centre: the
  // menu opens below the button, so that is on its top edge, under the
  // button. Measured at rest, when the box is no longer scaled.
  const rest = (await openMenuGrowth(page))!.rect;
  const [originX, originY] = (growth?.origin ?? '').split(' ').map((part) => parseFloat(part));
  const centreX = button!.x + button!.width / 2;
  expect(originY).toBe(0);
  expect(rest.left + originX).toBeCloseTo(
    Math.min(Math.max(centreX, rest.left), rest.left + rest.width),
    0
  );
  await shot(page, 'motion-menu-open');
});

test('copying a link raises a toast from where it was pressed', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-write']);
  await page.goto(`${HARNESS}${ROOM}`);
  await moreOptions(page).click();
  const copy = page.getByRole('button', { name: 'Copy link' });
  // Once the menu has finished growing its items are where they stay.
  await atRest(page);
  const pressed = await copy.boundingBox();
  await copy.click();

  const toast = page.getByTestId('toast');
  await expect(toast).toHaveText('Link copied');
  await expect(toast).toHaveAttribute('data-placed', 'true');
  // It is announced: the toast sits in a polite live region.
  await expect(toast.locator('xpath=..')).toHaveAttribute('role', 'status');
  // Read where it rests, once it has finished rising.
  await atRest(page);
  const box = await toast.boundingBox();
  // Centred on the menu item that was pressed and resting just above it.
  expect(box!.x + box!.width / 2).toBeCloseTo(pressed!.x + pressed!.width / 2, 0);
  expect(box!.y + box!.height).toBeLessThanOrEqual(pressed!.y);
  expect(pressed!.y - (box!.y + box!.height)).toBeLessThan(16);
  await atRest(page);
  await shot(page, 'motion-toast');

  // It leaves by itself and leaves nothing running.
  await expect(toast).toHaveCount(0, { timeout: 4000 });
  await atRest(page);
});

test('the Links & Files selection slides to the chip that was picked', async ({ page }) => {
  await page.goto(`${HARNESS}${ROOM}`);
  await moreOptions(page).click();
  await page
    .getByRole('group', { name: 'Room tools' })
    .locator('[data-room-menu-tool="shared"]')
    .getByRole('button')
    .first()
    .click();
  const group = page.getByTestId('room-shared-panel').getByRole('radiogroup', { name: 'Show' });
  await expect(group).toHaveAttribute('data-sliding', 'true');
  const indicator = group.locator('> span[aria-hidden]');
  // Placed without a slide on first paint.
  await expect(indicator).toHaveAttribute('data-animate', 'false');

  const matches = async (name: string) => {
    const chip = await group.getByRole('radio', { name }).boundingBox();
    await expect
      .poll(async () => {
        const at = await indicator.boundingBox();
        return [
          Math.round(at!.x),
          Math.round(at!.y),
          Math.round(at!.width),
          Math.round(at!.height),
        ];
      })
      .toEqual([
        Math.round(chip!.x),
        Math.round(chip!.y),
        Math.round(chip!.width),
        Math.round(chip!.height),
      ]);
  };
  await matches('All');

  await group.getByRole('radio', { name: 'Links' }).click();
  await expect(indicator).toHaveAttribute('data-animate', 'true');
  expect(await indicator.evaluate((element) => getComputedStyle(element).transitionProperty)).toBe(
    'transform, width, height'
  );
  await matches('Links');
  // The chosen chip no longer draws the fill itself (pointer off it: hover tints it).
  await page.mouse.move(0, 0);
  await expect
    .poll(() =>
      group
        .getByRole('radio', { name: 'Links' })
        .evaluate((element) => getComputedStyle(element).backgroundColor)
    )
    .toBe('rgba(0, 0, 0, 0)');
  await atRest(page);
  await shot(page, 'motion-chips');
});

test('the segmented control thumb slides between segments', async ({ page }) => {
  await page.goto(`${HARNESS}#/settings/`);
  await page.getByRole('button', { name: 'Appearance', exact: true }).click();
  const group = page.getByRole('group', { name: 'Thread display' });
  await group.scrollIntoViewIfNeeded();
  await expect(group).toHaveAttribute('data-sliding', 'true');
  const thumb = group.locator('> span[aria-hidden]');
  const pressed = group.locator('button[aria-pressed="true"]');
  const other = group.locator('button[aria-pressed="false"]').first();
  const target = await other.boundingBox();
  await other.click();
  await expect(thumb).toHaveAttribute('data-animate', 'true');
  await expect
    .poll(async () => {
      const at = await thumb.boundingBox();
      return [Math.round(at!.x), Math.round(at!.width)];
    })
    .toEqual([Math.round(target!.x), Math.round(target!.width)]);
  await expect(pressed).toHaveCount(1);
  await atRest(page);
  await shot(page, 'motion-segments');
});

test.describe('reduced motion', () => {
  test.use({ reducedMotion: 'reduce' });

  test('everything changes at once', async ({ page, context }) => {
    await context.grantPermissions(['clipboard-write']);
    await page.goto(`${HARNESS}${ROOM}`);
    await moreOptions(page).click();
    await expect(page.getByRole('group', { name: 'Room tools' })).toBeVisible();
    expect((await openMenuGrowth(page))?.duration).toBeUndefined();

    await page.getByRole('button', { name: 'Copy link' }).click();
    await expect(page.getByTestId('toast')).toHaveText('Link copied');
    expect(
      await page.getByTestId('toast').evaluate((element) => element.getAnimations().length)
    ).toBe(0);

    await moreOptions(page).click();
    await page
      .getByRole('group', { name: 'Room tools' })
      .locator('[data-room-menu-tool="shared"]')
      .getByRole('button')
      .first()
      .click();
    const group = page.getByTestId('room-shared-panel').getByRole('radiogroup', { name: 'Show' });
    await group.getByRole('radio', { name: 'Links' }).click();
    expect(
      await group
        .locator('> span[aria-hidden]')
        .evaluate((element) => getComputedStyle(element).transitionDuration)
    ).toBe('0s');
  });
});
