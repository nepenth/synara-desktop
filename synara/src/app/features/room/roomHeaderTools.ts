/**
 * Which of a room's tools sit in the header and which wait in More options.
 *
 * The user pins the tools they want in the header; the rest are listed in
 * More options, where each has a pin. When the header is too narrow for every
 * pinned tool, they give way one at a time, least important first.
 */

/** The tools, in the order the header shows them. */
export const ROOM_HEADER_TOOL_IDS = [
  'call',
  'widgets',
  'search',
  'threads',
  'pins',
  'shared',
  'notes',
  'members',
] as const;

export type RoomHeaderToolId = (typeof ROOM_HEADER_TOOL_IDS)[number];

export const DEFAULT_PINNED_ROOM_HEADER_TOOLS: readonly RoomHeaderToolId[] = [
  'call',
  'search',
  'threads',
  'members',
];

/** Kept longest first: a narrow header drops tools from the end of this list. */
const KEEP_ORDER: readonly RoomHeaderToolId[] = [
  'call',
  'search',
  'threads',
  'members',
  'pins',
  'shared',
  'notes',
  'widgets',
];

/** One icon button in the header. */
export const ROOM_HEADER_TOOL_WIDTH = 40;

/**
 * What the header keeps for the room's name, More options and its paddings.
 * At 600px this leaves room for six tools, as the header always had.
 */
export const ROOM_HEADER_RESERVED_WIDTH = 360;

/** A stored pin list, without unknown or repeated ids; the defaults when it is not a list. */
export const normalizePinnedRoomHeaderTools = (value: unknown): RoomHeaderToolId[] => {
  if (!Array.isArray(value)) return [...DEFAULT_PINNED_ROOM_HEADER_TOOLS];
  return ROOM_HEADER_TOOL_IDS.filter((id) => value.includes(id));
};

export const toggleRoomHeaderToolPin = (
  pinned: readonly RoomHeaderToolId[],
  id: RoomHeaderToolId
): RoomHeaderToolId[] =>
  ROOM_HEADER_TOOL_IDS.filter((tool) =>
    tool === id ? !pinned.includes(id) : pinned.includes(tool)
  );

/** How many tools fit in a header this wide; every one while it is unmeasured. */
export const roomHeaderToolCapacity = (headerWidth: number): number => {
  if (!(headerWidth > 0)) return ROOM_HEADER_TOOL_IDS.length;
  // A pinned Call button always shows: it is a room's one primary action.
  return Math.max(
    1,
    Math.floor((headerWidth - ROOM_HEADER_RESERVED_WIDTH) / ROOM_HEADER_TOOL_WIDTH)
  );
};

/**
 * The tools shown in the header: pinned, available in this room, and as many
 * as fit, keeping the most important.
 */
export const visibleRoomHeaderTools = (
  pinned: readonly RoomHeaderToolId[],
  available: readonly RoomHeaderToolId[],
  headerWidth: number
): RoomHeaderToolId[] => {
  const capacity = roomHeaderToolCapacity(headerWidth);
  const kept = KEEP_ORDER.filter((id) => pinned.includes(id) && available.includes(id)).slice(
    0,
    capacity
  );
  return ROOM_HEADER_TOOL_IDS.filter((id) => kept.includes(id));
};
