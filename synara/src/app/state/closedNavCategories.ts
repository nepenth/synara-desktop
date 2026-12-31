import { CLOSED_NAV_CATEGORIES_PREFIX } from './sessions';
import {
  makePersistedSetAtom,
  makeScopedCategoryId,
  type PersistedSetAtom,
} from './persistedSetAtom';

export type ClosedNavCategoriesAtom = PersistedSetAtom<'categoryId'>;

export const makeClosedNavCategoriesAtom = (userId: string): ClosedNavCategoriesAtom =>
  makePersistedSetAtom(CLOSED_NAV_CATEGORIES_PREFIX, userId, 'categoryId');

export const makeNavCategoryId = makeScopedCategoryId;
