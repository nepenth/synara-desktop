//! Session-scoped SDK media-store retention. Not a second cache backend.

use std::collections::HashSet;
use std::time::Duration;

use matrix_sdk::media::MediaRetentionPolicy;
use matrix_sdk::ruma::{MilliSecondsSinceUnixEpoch, OwnedEventId};
use matrix_sdk::{Client, RoomState};
use tokio::task::JoinHandle;

use super::policy::{build_media_retention_policy_spec, shortest_joined_max_lifetime};

const REFRESH_INTERVAL: Duration = Duration::from_secs(15 * 60);

/// Applies `MediaRetentionPolicy` at session start and when joined-room
/// retention may have changed, sweeps MSC1763 expired events, and (on Desktop
/// `search-index` builds) runs one foreground `run_search_backfill` pass so
/// freshly recreated SDK 0.21 encrypted Tantivy indexes repopulate from stored
/// event-cache history. Abort on drop (logout).
pub struct NativeMediaRetentionOwner {
    task: JoinHandle<()>,
    #[cfg(feature = "search-index")]
    search_backfill_task: Option<JoinHandle<()>>,
}

impl NativeMediaRetentionOwner {
    pub fn start(client: &Client, session_generation: u64) -> Result<Self, &'static str> {
        if session_generation == 0 {
            return Err("v-media.retention-owner-invalid-generation");
        }
        client
            .user_id()
            .ok_or("v-media.retention-owner-no-session")?;
        let retention_client = client.clone();
        let task = tokio::spawn(async move {
            loop {
                apply_media_retention_policy(&retention_client).await;
                let _ = sweep_expired_events(&retention_client, MilliSecondsSinceUnixEpoch::now())
                    .await;
                tokio::time::sleep(REFRESH_INTERVAL).await;
            }
        });
        #[cfg(feature = "search-index")]
        let search_backfill_task = {
            let backfill_client = client.clone();
            Some(tokio::spawn(async move {
                if let Some(cache) = backfill_client.event_cache() {
                    cache
                        .run_search_backfill(
                            matrix_sdk::event_cache::SearchBackfillStrategy::Foreground,
                        )
                        .await;
                }
            }))
        };
        Ok(Self {
            task,
            #[cfg(feature = "search-index")]
            search_backfill_task,
        })
    }
}

impl Drop for NativeMediaRetentionOwner {
    fn drop(&mut self) {
        self.task.abort();
        #[cfg(feature = "search-index")]
        if let Some(task) = &self.search_backfill_task {
            task.abort();
        }
    }
}

pub async fn joined_room_max_lifetimes(client: &Client) -> Vec<Duration> {
    let mut lifetimes = Vec::new();
    // Use the SDK's cached retention configuration (TTL-bounded with stale
    // fallback on transient network errors) to avoid redundant fetches.
    let Some(config) = (match client.retention_configuration().await {
        Ok(config) => config,
        Err(_) => return lifetimes,
    }) else {
        return lifetimes;
    };
    for room in client.joined_rooms() {
        if room.state() != RoomState::Joined {
            continue;
        }
        if let Some(policy) = room.effective_retention_with_server_config(&config) {
            if let Some(max_lifetime) = policy.max_lifetime() {
                lifetimes.push(max_lifetime);
            }
        }
    }
    lifetimes
}

pub async fn shortest_joined_room_max_lifetime(client: &Client) -> Option<Duration> {
    let lifetimes = joined_room_max_lifetimes(client).await;
    shortest_joined_max_lifetime(&lifetimes)
}

async fn apply_media_retention_policy(client: &Client) {
    let lifetimes = joined_room_max_lifetimes(client).await;
    let hs_upload = match client.load_or_fetch_max_upload_size().await {
        Ok(size) => {
            let bytes: u64 = size.into();
            (bytes > 0).then_some(bytes)
        }
        Err(_) => None,
    };
    let spec = build_media_retention_policy_spec(&lifetimes, hs_upload);
    let policy = MediaRetentionPolicy::empty()
        .with_max_cache_size(Some(spec.max_cache_size))
        .with_max_file_size(Some(spec.max_file_size))
        .with_last_access_expiry(Some(spec.last_access_expiry))
        .with_cleanup_frequency(Some(spec.cleanup_frequency));
    let media = client.media();
    if media.set_media_retention_policy(policy).await.is_err() {
        return;
    }
    let _ = media.clean().await;
}

/// Summary of one MSC1763 local expired-event retention sweep (counts only,
/// never room or event IDs).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ExpiredEventSweepSummary {
    pub expired_event_count: usize,
    pub cleared_rooms: usize,
    pub cleared_search_index: bool,
}

/// Discover locally cached non-state events past their room's MSC1763
/// `max_lifetime` via `Client::find_expired_events` and evict the affected
/// rooms' event caches (and desktop encrypted search index when enabled).
///
/// No-ops cleanly when the homeserver does not support MSC1763 or no cached
/// events have expired.
pub async fn sweep_expired_events(
    client: &Client,
    now: MilliSecondsSinceUnixEpoch,
) -> ExpiredEventSweepSummary {
    let expired = match client.find_expired_events(now).await {
        Ok(ids) if !ids.is_empty() => ids,
        _ => return ExpiredEventSweepSummary::default(),
    };
    let expired_event_count = expired.len();
    let expired_set: HashSet<OwnedEventId> = expired.into_iter().collect();

    let Ok(Some(config)) = client.retention_configuration().await else {
        return ExpiredEventSweepSummary {
            expired_event_count,
            cleared_rooms: 0,
            cleared_search_index: false,
        };
    };

    let Some(event_cache) = client.event_cache() else {
        return ExpiredEventSweepSummary {
            expired_event_count,
            cleared_rooms: 0,
            cleared_search_index: false,
        };
    };
    let mut cleared_rooms = 0usize;
    for room in client.rooms() {
        if room
            .effective_retention_with_server_config(&config)
            .and_then(|retention| retention.max_lifetime())
            .is_none()
        {
            continue;
        }
        let Ok((room_cache, _drop_handles)) = event_cache.room(room.room_id()).await else {
            continue;
        };
        let mut has_expired = false;
        for event_id in &expired_set {
            if room_cache
                .find_event(event_id)
                .await
                .ok()
                .flatten()
                .is_some()
            {
                has_expired = true;
                break;
            }
        }
        drop(room_cache);
        if has_expired && event_cache.forget_room(room.room_id()).await.is_ok() {
            cleared_rooms += 1;
        }
    }

    #[cfg(feature = "search-index")]
    let cleared_search_index = if cleared_rooms > 0 {
        let cleared = client.search_index().clear().await.is_ok();
        if cleared {
            let backfill_client = client.clone();
            tokio::spawn(async move {
                if let Some(cache) = backfill_client.event_cache() {
                    cache
                        .run_search_backfill(
                            matrix_sdk::event_cache::SearchBackfillStrategy::Foreground,
                        )
                        .await;
                }
            });
        }
        cleared
    } else {
        false
    };
    #[cfg(not(feature = "search-index"))]
    let cleared_search_index = false;

    ExpiredEventSweepSummary {
        expired_event_count,
        cleared_rooms,
        cleared_search_index,
    }
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;

    use super::*;
    use matrix_sdk::ruma::{
        api::client::retention::{
            get_retention_configuration::msc1763::RetentionLimits, RoomIdOrAllRooms,
        },
        event_id,
        events::room::retention::RoomRetentionEventContent,
        room_id, uint, user_id,
    };
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use matrix_sdk_test::{event_factory::EventFactory, JoinedRoomBuilder};

    #[tokio::test]
    async fn sweep_expired_events_forgets_only_rooms_with_expired_cached_messages() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;

        let expired_room_id = room_id!("!expired:example.org");
        let fresh_room_id = room_id!("!fresh:example.org");
        let alice = user_id!("@alice:example.org");
        let old_event_id = event_id!("$old_msg:example.org");
        let fresh_event_id = event_id!("$fresh_msg:example.org");

        server
            .mock_get_retention_configuration()
            .ok(
                BTreeMap::from([(
                    RoomIdOrAllRooms::AllRooms,
                    RoomRetentionEventContent::new()
                        .at_most(Duration::from_millis(3_600_000))
                        .unwrap(),
                )]),
                RetentionLimits::default(),
            )
            .mount()
            .await;

        let f_expired = EventFactory::new().room(expired_room_id).sender(alice);
        let f_fresh = EventFactory::new().room(fresh_room_id).sender(alice);
        let now_ms: u64 = 10_000_000;
        let old_ts = MilliSecondsSinceUnixEpoch(uint!(1_000_000));
        let fresh_ts = MilliSecondsSinceUnixEpoch(uint!(9_500_000));

        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(expired_room_id).add_timeline_event(
                    f_expired
                        .text_msg("expired message")
                        .event_id(old_event_id)
                        .server_ts(old_ts),
                ),
            )
            .await;
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(fresh_room_id).add_timeline_event(
                    f_fresh
                        .text_msg("fresh message")
                        .event_id(fresh_event_id)
                        .server_ts(fresh_ts),
                ),
            )
            .await;

        let summary = sweep_expired_events(
            &client,
            MilliSecondsSinceUnixEpoch(now_ms.try_into().unwrap()),
        )
        .await;
        assert_eq!(summary.expired_event_count, 1);
        assert_eq!(summary.cleared_rooms, 1);

        let event_cache = client.event_cache().expect("event cache");
        let (expired_cache, _) = event_cache
            .room(expired_room_id)
            .await
            .expect("expired cache");
        assert!(
            expired_cache
                .find_event(old_event_id)
                .await
                .unwrap()
                .is_none(),
            "expired room event cache must be cleared"
        );

        let (fresh_cache, _) = event_cache.room(fresh_room_id).await.expect("fresh cache");
        assert!(
            fresh_cache
                .find_event(fresh_event_id)
                .await
                .unwrap()
                .is_some(),
            "untouched room without expired events must retain its cached events"
        );
    }
}
