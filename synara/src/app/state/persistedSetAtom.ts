import { WritableAtom, atom } from 'jotai';
import { produce } from 'immer';
import {
  atomWithLocalStorage,
  getLocalStorageItem,
  setLocalStorageItem,
} from './utils/atomWithLocalStorage';

export type PersistedSetAction<K extends string = 'id'> =
  ({ type: 'PUT' } & Record<K, string>) | ({ type: 'DELETE' } & Record<K, string>);

export type PersistedSetAtom<K extends string = 'id'> = WritableAtom<
  Set<string>,
  [PersistedSetAction<K>],
  undefined
>;

export const makePersistedSetAtom = <K extends string>(
  keyPrefix: string,
  userId: string,
  itemKey: K
): PersistedSetAtom<K> => {
  const storeKey = `${keyPrefix}${userId}`;

  const baseAtom = atomWithLocalStorage<Set<string>>(
    storeKey,
    (key) => {
      const arrayValue = getLocalStorageItem<string[]>(key, []);
      return new Set(arrayValue);
    },
    (key, value) => {
      const arrayValue = Array.from(value);
      setLocalStorageItem(key, arrayValue);
    }
  );

  return atom<Set<string>, [PersistedSetAction<K>], undefined>(
    (get) => get(baseAtom),
    (get, set, action) => {
      const target = action[itemKey];
      if (action.type === 'DELETE') {
        set(
          baseAtom,
          produce(get(baseAtom), (draft) => {
            draft.delete(target);
          })
        );
        return;
      }
      if (action.type === 'PUT') {
        set(
          baseAtom,
          produce(get(baseAtom), (draft) => {
            draft.add(target);
          })
        );
      }
    }
  );
};

export const makeScopedCategoryId = (...args: string[]): string => args.join('|');
