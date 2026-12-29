import { atom } from 'jotai';
import { Position, RectCords } from '../components/ui';

export type UserRoomProfileState = {
  userId: string;
  roomId: string;
  spaceId?: string;
  cords: RectCords;
  position?: Position;
};

export const userRoomProfileAtom = atom<UserRoomProfileState | undefined>(undefined);
