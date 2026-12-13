import type { RoomSummary } from '../../features/matrix-dto/room';

export const MIN_RECENT_PINNED_DAYS = 1;
export const MAX_RECENT_PINNED_DAYS = 14;
export const DEFAULT_RECENT_PINNED_DAYS = 7;

const MS_PER_DAY = 86_400_000;

export function clampRecentPinnedDays(value: unknown): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    return DEFAULT_RECENT_PINNED_DAYS;
  }
  return Math.min(MAX_RECENT_PINNED_DAYS, Math.max(MIN_RECENT_PINNED_DAYS, Math.round(value)));
}

/**
 * Rooms eligible for the Recent part of "Recent & Pinned":
 * - Must be joined (`membership === 'join'` when provided).
 * - Must have `lastActivityTs` within the configured `[1, 14]`-day window.
 * - Excludes `m.lowpriority` rooms (pinned low-priority rooms still surface via
 *   the Pinned half of the section).
 * - Unread rooms whose activity is older than the window are NOT included
 *   unless pinned.
 */
export function selectRecentRoomIds(
  rooms: Iterable<
    Pick<RoomSummary, 'roomId' | 'isLowPriority' | 'lastActivityTs'> &
      Partial<Pick<RoomSummary, 'membership'>>
  >,
  days: number,
  nowMs: number = Date.now()
): Set<string> {
  const cutoffMs = nowMs - clampRecentPinnedDays(days) * MS_PER_DAY;
  const recent = new Set<string>();
  for (const room of rooms) {
    if (room.membership !== undefined && room.membership !== 'join') continue;
    if (room.isLowPriority) continue;
    if (typeof room.lastActivityTs === 'number' && room.lastActivityTs >= cutoffMs) {
      recent.add(room.roomId);
    }
  }
  return recent;
}
