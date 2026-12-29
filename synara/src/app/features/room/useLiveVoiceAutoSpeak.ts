import { useEffect, useRef, useState } from 'react';
import { isSynaraDesktop } from '../../utils/desktop';
import {
  loadAgentNotificationPreferences,
  subscribeAgentNotificationPreferences,
} from '../settings/notifications/nativeAgentNotificationPreferences';
import { readRoomMembersWithNativeOwner } from '../../hooks/nativeRoomMembersOwner';
import {
  selectLiveVoiceAutoSpeakUpdates,
  sendLiveVoiceToolUpdate,
  type LiveVoiceAutoSpeakRow,
} from './liveVoiceBridge';
import { useLiveVoiceSnapshot } from './LiveVoiceController';

export { selectLiveVoiceAutoSpeakUpdates, type LiveVoiceAutoSpeakRow };

type UseLiveVoiceAutoSpeakInput = {
  roomId: string;
  rows: readonly LiveVoiceAutoSpeakRow[] | undefined;
  ownUserId?: string;
};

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
