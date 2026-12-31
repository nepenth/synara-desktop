import { IconName, IconSrc } from '../components/ui';

export const bytesToSize = (bytes: number): string => {
  const sizes = ['Bytes', 'KB', 'MB', 'GB', 'TB'];
  if (bytes === 0) return '0KB';

  let sizeIndex = Math.floor(Math.log(bytes) / Math.log(1000));

  if (sizeIndex === 0) sizeIndex = 1;

  return `${(bytes / 1000 ** sizeIndex).toFixed(1)} ${sizes[sizeIndex]}`;
};

export const millisecondsToMinutesAndSeconds = (milliseconds: number): string => {
  const seconds = Math.floor(milliseconds / 1000);
  const mm = Math.floor(seconds / 60);
  const ss = Math.round(seconds % 60);
  return `${mm}:${ss < 10 ? '0' : ''}${ss}`;
};

export const millisecondsToMinutes = (milliseconds: number): string => {
  const seconds = Math.floor(milliseconds / 1000);
  const mm = Math.floor(seconds / 60);

  return mm.toString();
};

export const secondsToMinutesAndSeconds = (seconds: number): string => {
  const mm = Math.floor(seconds / 60);
  const ss = Math.round(seconds % 60);
  return `${mm}:${ss < 10 ? '0' : ''}${ss}`;
};

export const getFileTypeIcon = (icons: Record<IconName, IconSrc>, fileType: string): IconSrc => {
  const type = fileType.toLowerCase();
  if (type.startsWith('audio')) {
    return icons.Play;
  }
  if (type.startsWith('video')) {
    return icons.Vlc;
  }
  if (type.startsWith('image')) {
    return icons.Photo;
  }
  return icons.File;
};

export const fulfilledPromiseSettledResult = <T>(prs: PromiseSettledResult<T>[]): T[] =>
  prs.reduce<T[]>((values, pr) => {
    if (pr.status === 'fulfilled') values.push(pr.value);
    return values;
  }, []);

export const promiseFulfilledResult = <T>(
  settledResult: PromiseSettledResult<T>
): T | undefined => {
  if (settledResult.status === 'fulfilled') return settledResult.value;
  return undefined;
};
export const promiseRejectedResult = <T>(settledResult: PromiseSettledResult<T>): any => {
  if (settledResult.status === 'rejected') return settledResult.reason;
  return undefined;
};

export const binarySearch = <T>(items: T[], match: (item: T) => -1 | 0 | 1): T | undefined => {
  const search = (start: number, end: number): T | undefined => {
    if (start > end) return undefined;

    const mid = Math.floor((start + end) / 2);

    const result = match(items[mid]);
    if (result === 0) return items[mid];

    if (result === 1) return search(start, mid - 1);
    return search(mid + 1, end);
  };

  return search(0, items.length - 1);
};

export const randomNumberBetween = (min: number, max: number) =>
  Math.floor(Math.random() * (max - min + 1)) + min;

export const scaleYDimension = (x: number, scaledX: number, y: number): number => {
  const scaleFactor = scaledX / x;
  return scaleFactor * y;
};

export const parseGeoUri = (location: string) => {
  try {
    const [, data] = location.split(':');
    const [cords] = data.split(';');
    const [latitude, longitude] = cords.split(',');

    if (typeof latitude === 'string' && typeof longitude === 'string') {
      return {
        latitude,
        longitude,
      };
    }
    return undefined;
  } catch {
    return undefined;
  }
};

const START_SLASHES_REG = /^\/+/g;
const END_SLASHES_REG = /\/+$/g;
export const trimLeadingSlash = (str: string): string => str.replace(START_SLASHES_REG, '');
export const trimTrailingSlash = (str: string): string => str.replace(END_SLASHES_REG, '');

export const trimSlash = (str: string): string => trimLeadingSlash(trimTrailingSlash(str));

export const nameInitials = (str: string | undefined | null, len = 1): string => {
  if (!str) return '�';
  return [...str].slice(0, len).join('') || '�';
};

const ROOM_INITIAL_IGNORED_WORDS = new Set(['the', 'and', 'room', 'channel', 'chat']);

/** Two-letter room initials: "Project - Media Management" → "PM", "Alerts" → "AL". */
export const roomNameInitials = (str: string | undefined | null): string => {
  if (!str) return 'S';
  const tokens = str
    .replace(/[#_/\-–—]+/g, ' ')
    .trim()
    .split(/\s+/)
    .filter((word) => word.length > 0);
  const words = tokens.filter((word) => !ROOM_INITIAL_IGNORED_WORDS.has(word.toLowerCase()));
  const source = words.length > 0 ? words : tokens;

  if (source.length >= 2) {
    const letters = source
      .slice(0, 2)
      .map((word) => [...word].find((char) => /\p{L}/u.test(char)) ?? word[0])
      .filter(Boolean)
      .join('');
    if (letters) return letters.toUpperCase();
  }

  const word = source[0];
  if (word && word.length > 1) {
    const letters = [...word].filter((char) => /\p{L}/u.test(char));
    const first = letters[0] ?? word[0];
    const second =
      letters.slice(1).find((char) => !'AEIOUaeiou'.includes(char)) ?? letters[1] ?? word[1];
    return `${first}${second}`.toUpperCase();
  }

  const fallback = [...(word ?? str.trim())].slice(0, 1).join('');
  return fallback ? fallback.toUpperCase() : 'S';
};

const ROOM_AVATAR_PALETTE = [
  { background: '#3a3d43', color: '#d8dbe0' },
  { background: '#3d4046', color: '#d8dbe0' },
  { background: '#404349', color: '#d8dbe0' },
  { background: '#373a40', color: '#d8dbe0' },
  { background: '#3b3e44', color: '#d8dbe0' },
  { background: '#41444a', color: '#d8dbe0' },
] as const;

export const roomAvatarTone = (roomId: string): { background: string; color: string } => {
  let hash = 0;
  for (let i = 0; i < roomId.length; i += 1) {
    hash = (hash * 31 + roomId.charCodeAt(i)) | 0;
  }
  const index = Math.abs(hash) % ROOM_AVATAR_PALETTE.length;
  return ROOM_AVATAR_PALETTE[index];
};

export const randomStr = (len = 12): string => {
  let str = '';
  const minCode = 'A'.charCodeAt(0);
  const maxCode = 'Z'.charCodeAt(0);

  for (let i = 0; i < len; i += 1) {
    const code = Math.floor(Math.random() * (maxCode - minCode + 1) + minCode);
    str += String.fromCharCode(code);
  }
  return str;
};

export const suffixRename = (name: string, validator: (newName: string) => boolean): string => {
  let suffix = 1;
  let newName: string;
  do {
    newName = name + suffix;
    suffix += 1;
  } while (validator(newName));

  return newName;
};

export const replaceSpaceWithDash = (str: string): string => str.replace(/ /g, '-');

export const splitWithSpace = (content: string): string[] => {
  const trimmedContent = content.trim();
  if (trimmedContent === '') return [];
  return trimmedContent.split(' ');
};
