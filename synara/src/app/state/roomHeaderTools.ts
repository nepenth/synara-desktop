import {
  atomWithLocalStorage,
  getLocalStorageItem,
  setLocalStorageItem,
} from './utils/atomWithLocalStorage';
import {
  normalizePinnedRoomHeaderTools,
  type RoomHeaderToolId,
} from '../features/room/roomHeaderTools';

const ROOM_HEADER_TOOLS_KEY = 'synara.roomHeaderTools';

/** The tools the user keeps in every room's header; the rest are in More options. */
export const pinnedRoomHeaderToolsAtom = atomWithLocalStorage<RoomHeaderToolId[]>(
  ROOM_HEADER_TOOLS_KEY,
  (key) => normalizePinnedRoomHeaderTools(getLocalStorageItem<unknown>(key, undefined)),
  (key, value) => setLocalStorageItem(key, normalizePinnedRoomHeaderTools(value))
);
