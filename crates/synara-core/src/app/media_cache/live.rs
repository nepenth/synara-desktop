//! Session-scoped SDK media-store retention. Not a second cache backend.

use std::time::Duration;

use matrix_sdk::media::MediaRetentionPolicy;
use matrix_sdk::{Client, RoomState};
use tokio::task::JoinHandle;

use super::policy::{build_media_retention_policy_spec, shortest_joined_max_lifetime};

const REFRESH_INTERVAL: Duration = Duration::from_secs(15 * 60);

#[cfg(feature = "search-index")]
const SEARCH_REINDEX_V021_KEY: &[u8] = b"synara.search_index.reindexed.v021";

/// Applies `MediaRetentionPolicy` at session start and when joined-room
/// retention may have changed. On Desktop (`search-index`), also performs a
/// one-time local-only reindex of already-cached events into the SDK 0.21
/// encrypted Tantivy store (without triggering multi-month network backfills).
/// Abort on drop (logout).
pub struct NativeMediaRetentionOwner {
    task: JoinHandle<()>,
    #[cfg(feature = "search-index")]
    search_reindex_task: Option<JoinHandle<()>>,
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
                tokio::time::sleep(REFRESH_INTERVAL).await;
            }
        });
        #[cfg(feature = "search-index")]
        let search_reindex_task = {
            let reindex_client = client.clone();
            Some(tokio::spawn(async move {
                reindex_cached_events_once(&reindex_client).await;
            }))
        };
        Ok(Self {
            task,
            #[cfg(feature = "search-index")]
            search_reindex_task,
        })
    }
}

impl Drop for NativeMediaRetentionOwner {
    fn drop(&mut self) {
        self.task.abort();
        #[cfg(feature = "search-index")]
        if let Some(task) = &self.search_reindex_task {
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

/// One-time, strictly local reindex of events already present in the SDK event
/// cache into the SDK 0.21 HKDF-SHA512 encrypted Tantivy store. Never issues
/// network back-pagination requests and runs at most once per store generation.
#[cfg(feature = "search-index")]
pub async fn reindex_cached_events_once(client: &Client) -> bool {
    let store = client.state_store();
    if matches!(
        store.get_custom_value(SEARCH_REINDEX_V021_KEY).await,
        Ok(Some(_))
    ) {
        return false;
    }
    let Some(event_cache) = client.event_cache() else {
        return false;
    };
    for room in client.joined_rooms() {
        let room_id = room.room_id();
        let Ok((room_cache, _drop_handles)) = event_cache.room(room_id).await else {
            continue;
        };
        let Ok(events) = room_cache.events().await else {
            continue;
        };
        if events.is_empty() {
            continue;
        }
        let redaction_rules = room.clone_info().room_version_rules_or_default().redaction;
        let _ = client
            .search_index()
            .lock()
            .await
            .bulk_handle_timeline_event(events.into_iter(), &room_cache, room_id, &redaction_rules)
            .await;
    }
    let _ = store
        .set_custom_value(SEARCH_REINDEX_V021_KEY, b"1".to_vec())
        .await;
    true
}
