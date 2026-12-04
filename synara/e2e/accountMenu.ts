import { expect, Page } from '@playwright/test';

/** The account avatar in the bottom bar. */
export const accountAvatar = (page: Page) => page.getByTestId('nav-bar-account');

/** The menu the avatar opens: status, presence and Settings. */
export const accountMenu = (page: Page) => page.getByRole('dialog', { name: 'Account' });

/** Opens Settings the way a user does: the avatar, then Settings in its menu. */
export const openSettingsFromAvatar = async (page: Page) => {
  await accountAvatar(page).click();
  await accountMenu(page).getByRole('button', { name: 'Settings' }).click();
  await expect(page.getByRole('dialog', { name: 'Settings' })).toBeVisible();
};
