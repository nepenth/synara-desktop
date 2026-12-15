import { useEffect, useRef, useState } from 'react';
import { isSynaraDesktop } from '../../utils/desktop';
import {
  loadAgentNotificationPreferences,
  subscribeAgentNotificationPreferences,
} from '../settings/notifications/nativeAgentNotificationPreferences';
import { readRoomMembersWithNativeOwner } from '../../hooks/nativeRoomMembersOwner';
import { sendLiveVoiceToolUpdate } from './liveVoiceBridge';
import { useLiveVoiceSnapshot } from './LiveVoiceController';

export type LiveVoiceAutoSpeakRow = {
  kind: string;
  eventId?: string;
  senderId?: string;
  senderName?: string;
  body?: string;
  originServerTs?: number;
  isAgentApproval?: boolean;
  agentApprovalDecision?: unknown;
  isLocalEcho?: boolean;
};

type UseLiveVoiceAutoSpeakInput = {
  roomId: string;
  rows: readonly LiveVoiceAutoSpeakRow[] | undefined;
  ownUserId?: string;
};

/**
 * Pure filter deciding whether an incoming timeline row should be forwarded as
 * a closed-loop `role: "tool"` update to an active Live Voice delegation call.
 *
 * - Never forwards history, backfilled older pages (`originServerTs <= baselineTsMs`),
 *   own messages, local echoes, or empty bodies.
 * - When `configuredAgentIds` is non-empty, restricts strictly to configured
 *   agents so silent alert bots in 3-member rooms are never spoken aloud.
 * - When `configuredAgentIds` is empty, only forwards in 1:1 DMs (`isDirect`).
 */
export function selectLiveVoiceAutoSpeakUpdates(params: {
  rows: readonly LiveVoiceAutoSpeakRow[];
  seenEventIds: Set<string>;
  baselineTsMs: number;
  ownUserId?: string;
  configuredAgentIds: readonly string[];
  isDirect: boolean;
}): Array<{
  eventId: string;
  kind: 'reply' | 'approval';
  text: string;
  senderName?: string;
}> {
  const { rows, seenEventIds, baselineTsMs, ownUserId, configuredAgentIds, isDirect } = params;
  const agentSet =
    configuredAgentIds.length > 0 ? new Set(configuredAgentIds.map((id) => id.trim())) : null;
  const updates: Array<{
    eventId: string;
    kind: 'reply' | 'approval';
    text: string;
    senderName?: string;
  }> = [];

  for (const row of rows) {
    if (!row.eventId) continue;
    if (seenEventIds.has(row.eventId)) continue;
    seenEventIds.add(row.eventId);

    if (row.kind !== 'message' || row.isLocalEcho) continue;
    if (
      row.originServerTs === undefined ||
      !Number.isFinite(row.originServerTs) ||
      row.originServerTs <= baselineTsMs
    ) {
      continue;
    }
    if (!row.body || !row.body.trim()) continue;
    if (ownUserId && row.senderId === ownUserId) continue;

    if (agentSet) {
      if (!row.senderId || !agentSet.has(row.senderId)) continue;
    } else if (!isDirect) {
      continue;
    }

    if (row.isAgentApproval) {
      if (row.agentApprovalDecision) continue;
      updates.push({
        eventId: row.eventId,
        kind: 'approval',
        text: row.body,
        senderName: row.senderName,
      });
    } else {
      updates.push({
        eventId: row.eventId,
        kind: 'reply',
        text: row.body,
        senderName: row.senderName,
      });
    }
  }

  return updates;
}

/**
 * Watches incoming decrypted timeline rows while a Live Voice `"delegation"`
 * session is live in `roomId` and `autoSpeakAgentReplies` is enabled, feeding
 * sanitized agent replies and approval alerts back into AmphionLive via
 * `input.text` (`role: "tool"`).
 */
export function useLiveVoiceAutoSpeak({
  roomId,
  rows,
  ownUserId,
}: UseLiveVoiceAutoSpeakInput): void {
  const { status } = useLiveVoiceSnapshot();
  const active = Boolean(
    isSynaraDesktop() &&
    status?.state === 'live' &&
    status.activeRoomId === roomId &&
    status.activeMode === 'delegation' &&
    status.autoSpeakAgentReplies
  );

  const [configuredAgentIds, setConfiguredAgentIds] = useState<string[]>([]);
  const [isDirect, setIsDirect] = useState(false);
  const seededForActiveRef = useRef(false);
  const baselineTsMsRef = useRef(0);
  const seenEventIdsRef = useRef<Set<string>>(new Set());

  useEffect(() => {
    if (!active) return undefined;
    let cancelled = false;

    const refreshAgents = () => {
      void loadAgentNotificationPreferences()
        .then((prefs) => {
          if (!cancelled) setConfiguredAgentIds(prefs.agentUserIds);
        })
        .catch(() => undefined);
    };
    refreshAgents();

    let unlisten: (() => void) | undefined;
    void subscribeAgentNotificationPreferences(refreshAgents).then((cleanup) => {
      if (cancelled) cleanup();
      else unlisten = cleanup;
    });

    void readRoomMembersWithNativeOwner(roomId, true)
      .then((members) => {
        if (cancelled) return;
        const joinedCount = (members ?? []).filter((m) => m.membership === 'join').length;
        setIsDirect(joinedCount > 0 && joinedCount <= 2);
      })
      .catch(() => {
        if (!cancelled) setIsDirect(false);
      });

    return () => {
      cancelled = true;
      unlisten?.();
    };
  }, [active, roomId]);

  useEffect(() => {
    if (!active) {
      seededForActiveRef.current = false;
      baselineTsMsRef.current = 0;
      seenEventIdsRef.current.clear();
      return;
    }
    if (!rows) return;

    // Seed with all existing history and anchor `baselineTsMs` to the latest
    // observed server timestamp (or local clock if empty) so scrolling up /
    // paginating older history never speaks backfilled messages into the call.
    if (!seededForActiveRef.current) {
      seededForActiveRef.current = true;
      let maxObservedTs = 0;
      for (const row of rows) {
        if (row.eventId) seenEventIdsRef.current.add(row.eventId);
        if (
          row.originServerTs !== undefined &&
          Number.isFinite(row.originServerTs) &&
          row.originServerTs > maxObservedTs
        ) {
          maxObservedTs = row.originServerTs;
        }
      }
      baselineTsMsRef.current = maxObservedTs > 0 ? maxObservedTs : Date.now();
      return;
    }

    const updates = selectLiveVoiceAutoSpeakUpdates({
      rows,
      seenEventIds: seenEventIdsRef.current,
      baselineTsMs: baselineTsMsRef.current,
      ownUserId,
      configuredAgentIds,
      isDirect,
    });
    for (const update of updates) {
      void sendLiveVoiceToolUpdate({
        roomId,
        kind: update.kind,
        text: update.text,
        senderName: update.senderName,
      }).catch(() => {});
    }
  }, [active, rows, roomId, ownUserId, configuredAgentIds, isDirect]);
}
