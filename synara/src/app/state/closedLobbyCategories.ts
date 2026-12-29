import { CLOSED_LOBBY_CATEGORIES_PREFIX } from './sessions';
import {
  makePersistedSetAtom,
  makeScopedCategoryId,
  type PersistedSetAtom,
} from './persistedSetAtom';

export type ClosedLobbyCategoriesAtom = PersistedSetAtom<'categoryId'>;

export const makeClosedLobbyCategoriesAtom = (userId: string): ClosedLobbyCategoriesAtom =>
  makePersistedSetAtom(CLOSED_LOBBY_CATEGORIES_PREFIX, userId, 'categoryId');

export const makeLobbyCategoryId = makeScopedCategoryId;
