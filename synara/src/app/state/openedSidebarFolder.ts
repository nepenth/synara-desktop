import { OPENED_SIDEBAR_FOLDER_PREFIX } from './sessions';
import { makePersistedSetAtom, type PersistedSetAtom } from './persistedSetAtom';

export type OpenedSidebarFolderAtom = PersistedSetAtom<'id'>;

export const makeOpenedSidebarFolderAtom = (userId: string): OpenedSidebarFolderAtom =>
  makePersistedSetAtom(OPENED_SIDEBAR_FOLDER_PREFIX, userId, 'id');
