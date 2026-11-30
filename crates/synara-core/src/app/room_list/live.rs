//! Live D0.2 room-list snapshot projection.
//!
//! SDK room objects and vector diffs stop here. The Tauri boundary receives
//! only ordered room IDs and product-owned, privacy-safe summaries.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use eyeball_im::{Vector, VectorDiff};
use futures_util::StreamExt;
use matrix_sdk::event_handler::EventHandlerHandle;
use matrix_sdk::notification_settings::{
    IsEncrypted, IsOneToOne, NotificationSettings, RoomNotificationMode,
};
use matrix_sdk::ruma::events::room::member::MembershipState;
use matrix_sdk::ruma::events::{
    AnyGlobalAccountDataEvent, AnyRoomAccountDataEvent, AnySyncStateEvent, MessageLikeEventContent,
};
use matrix_sdk::ruma::serde::Raw;
use matrix_sdk::ruma::{OwnedRoomId, OwnedUserId, RoomId, UserId};
use matrix_sdk::sync::RoomUpdates;
use matrix_sdk::{Client, EncryptionState, Room, RoomState};
use matrix_sdk_ui::room_list_service::{
    filters, RoomListItem, RoomListLoadingState, State as RoomListServiceState,
};
use serde::{Deserialize, Serialize};
use tokio::sync::{broadcast, mpsc};

use crate::app::account_data::{RoomFoldersState, ROOM_FOLDERS_EVENT_TYPE};
use crate::app::room_list::counts::{room_unread_presentation, RoomUnreadMembership};
use crate::app::room_list::dm_avatar::dm_avatar_source;
use crate::app::room_list::folders::apply_room_folders;
use crate::app::room_list::last_message::{
    is_own_membership_event, last_message_event_is_agent_approval,
    last_message_event_is_agent_approval_str, last_message_event_is_agent_workflow,
    last_message_preview_for_user, ENCRYPTED_MESSAGE_PREVIEW,
};
use crate::app::room_list::presentation::{room_list_presentation, RoomListPresentation};
use crate::app::room_list::server_highlights::{
    fetch_server_highlights, own_read_up_to_ts, run_highlight_refresh, unread_highlight_count,
    ServerHighlights,
};
use crate::app::room_list::snapshot_cache::{CachedRoom, RoomListSnapshotCache};
use crate::app::spaces::NativeSpaceParentEntry;
use crate::app::sync::{
    spawn_supervised, RestartPolicy, SupervisedTask, SyncServiceOwner, TaskHealth,
};
use crate::dto::{Membership, NotificationMode, RoomEncryptionStatus, RoomSummary};

/// Privacy-safe room-list wake-up. No room ids, names, tokens, or password.
/// Consumers re-fetch via the existing snapshot command. `revision` grows by
/// one per coalesced change for this owner; it is not a wall-clock value.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NativeRoomListUpdateSignal {
    pub session_generation: u64,
    pub revision: u64,
}

pub type RoomListUpdateEmit = Arc<dyn Fn(NativeRoomListUpdateSignal) + Send + Sync>;

/// Changes inside this window collapse into one wake-up. The first change
/// emits after at most this delay, so a burst of sync updates costs one
/// snapshot instead of one per room.
pub const ROOM_LIST_UPDATE_DEBOUNCE: Duration = Duration::from_millis(150);

/// Safety net for a change no SDK stream reports. Room-info writes (unread
/// counts, receipts, latest events, names, tags), invites, push rules and
/// account data already wake the owner.
pub const ROOM_LIST_SAFETY_PULSE: Duration = Duration::from_secs(30);

/// Rooms at the top of the SDK room list (latest event, then recency) that
/// get a full sliding-sync room subscription (timeline limit 20 plus extra
/// state), so the rows a user sees first have full previews and client-side
/// unread counts. Every other room starts from the list's
/// `ROOM_LIST_TIMELINE_LIMIT` window, which the SDK's background
/// back-pagination extends when it holds nothing to preview or not the read
/// receipt; the open room is subscribed separately.
/// Subscribing every joined room made the first sync heavier, grew every
/// long-poll body, and restarted the request at each growth step.
pub const ROOM_LIST_RECENT_SUBSCRIPTIONS: usize = 20;

/// Owns one joined-room entries stream for an attached SyncService.
///
/// Wakes consumers only when something they render can have changed:
/// room-list diffs (the SDK turns every room-info notable update into a
/// `Set` diff), invite/leave/knock sync updates, push-rule changes and
/// account data. Once the list has loaded it keeps the sliding-sync room
/// subscriptions on the [`ROOM_LIST_RECENT_SUBSCRIPTIONS`] most recent rooms,
/// updated at most once per debounce window.
///
/// The task is supervised: if it exits (a failed `all_rooms`, a rejected
/// filter, an ended stream) or panics, it starts again with back-off instead
/// of leaving the list without updates for the rest of the session.
pub struct NativeRoomListOwner {
    task: SupervisedTask,
    /// Keeps the server highlight notifications behind mention badges fresh.
    _highlights_task: SupervisedTask,
    client: Client,
    handlers: Vec<EventHandlerHandle>,
    /// The sync owner's snapshot cache; this owner marks what changed and
    /// counts the revision there.
    cache: Arc<RoomListSnapshotCache>,
}

/// What a wake-up from outside the entries stream invalidates.
#[derive(Debug, Clone, PartialEq, Eq)]
enum RoomListWake {
    /// Global account data (`m.direct`, agent settings) or new server
    /// highlights: any row can change.
    All,
    /// Account data of one room (tags, unread marker, fully-read marker).
    Room(OwnedRoomId),
    /// An `m.space.child` or `m.space.parent` state event: the space graph.
    SpaceGraph,
    /// `in.synara.room_folders` from sync: no row changes; the snapshot
    /// applies folders on top of the rows.
    Folders,
}

/// Whether a state event of `event_type` can change the space graph.
fn changes_space_graph(event_type: &str) -> bool {
    matches!(event_type, "m.space.child" | "m.space.parent")
}

impl NativeRoomListOwner {
    pub fn start(owner: &Arc<SyncServiceOwner>, emit: RoomListUpdateEmit) -> Self {
        let service = owner.room_list_service();
        let client = service.client().clone();
        let sync_owner = Arc::clone(owner);
        let session_generation = owner.session_generation();
        let cache = Arc::clone(owner.room_list_cache());
        let (wake, wakes) = mpsc::unbounded_channel::<RoomListWake>();
        let handlers = vec![
            client.add_event_handler({
                let wake = wake.clone();
                let folders = Arc::clone(owner.room_folders());
                move |event: Raw<AnyGlobalAccountDataEvent>| {
                    // Folders change sections and `folder_id`, which every
                    // snapshot applies on top of the cached rows, so no row
                    // needs projecting again.
                    let is_folders = event
                        .get_field::<String>("type")
                        .ok()
                        .flatten()
                        .is_some_and(|event_type| event_type == ROOM_FOLDERS_EVENT_TYPE);
                    if is_folders {
                        folders.observe_sync_event(event.json());
                        let _ = wake.send(RoomListWake::Folders);
                    } else {
                        let _ = wake.send(RoomListWake::All);
                    }
                    async {}
                }
            }),
            client.add_event_handler({
                let wake = wake.clone();
                move |_: Raw<AnyRoomAccountDataEvent>, room: Room| {
                    let _ = wake.send(RoomListWake::Room(room.room_id().to_owned()));
                    async {}
                }
            }),
            // The graph reads these from room state, which the SDK stores
            // before it runs sync handlers. A child event also arrives as a
            // change to its space; a parent event only changes a plain room.
            client.add_event_handler({
                let wake = wake.clone();
                move |event: Raw<AnySyncStateEvent>| {
                    if event
                        .get_field::<String>("type")
                        .ok()
                        .flatten()
                        .is_some_and(|event_type| changes_space_graph(&event_type))
                    {
                        let _ = wake.send(RoomListWake::SpaceGraph);
                    }
                    async {}
                }
            }),
        ];
        let highlights_task = spawn_highlight_refresh(owner, &client, wake.clone());
        // Shared across restarts: the handlers above keep the senders.
        let wakes = Arc::new(tokio::sync::Mutex::new(wakes));
        let mut first_room_updates = Some(client.subscribe_to_all_room_updates());
        let task_cache = Arc::clone(&cache);
        let task_folders = Arc::clone(owner.room_folders());
        let task_client = client.clone();
        let task = spawn_supervised(RestartPolicy::default(), move || {
            let service = Arc::clone(&service);
            let task_client = task_client.clone();
            let sync_owner = Arc::clone(&sync_owner);
            let wakes = Arc::clone(&wakes);
            let room_updates = first_room_updates
                .take()
                .unwrap_or_else(|| task_client.subscribe_to_all_room_updates());
            let task_cache = Arc::clone(&task_cache);
            let task_folders = Arc::clone(&task_folders);
            let emit = Arc::clone(&emit);
            async move {
                let mut wakes = wakes.lock_owned().await;
                let Ok(list) = service.all_rooms().await else {
                    return;
                };
                let (entries, controller) = list.entries_with_dynamic_adapters(usize::MAX);
                if !controller.set_filter(Box::new(filters::new_filter_joined())) {
                    return;
                }
                // Changes before this point were not seen, so everything
                // starts dirty; snapshots trust the cache only while some
                // owner task holds a guard.
                let _tracking = task_cache.track();
                let settings = task_client.notification_settings().await;
                let loaded = list
                    .loading_state()
                    .map(|state| matches!(state, RoomListLoadingState::Loaded { .. }));
                run_room_list_updates(
                    entries,
                    &task_cache,
                    RoomListWakeSources {
                        wakes: &mut wakes,
                        push_rules: settings.subscribe_to_changes(),
                        room_updates,
                        loaded,
                        folders: &task_folders,
                    },
                    |room_ids| {
                        let sync_owner = Arc::clone(&sync_owner);
                        async move { sync_owner.subscribe_to_room_list(&room_ids).await }
                    },
                    || {
                        let revision = task_cache.next_revision();
                        emit(NativeRoomListUpdateSignal {
                            session_generation,
                            revision,
                        });
                    },
                )
                .await;
                drop(settings);
                drop(controller);
            }
        });
        Self {
            task,
            _highlights_task: highlights_task,
            client,
            handlers,
            cache,
        }
    }

    /// Coalesced changes emitted for this sync owner so far. Zero until the
    /// first change.
    pub fn revision(&self) -> u64 {
        self.cache.revision()
    }

    /// Exits of the owner task so far; each was followed by a restart.
    pub fn health(&self) -> &Arc<TaskHealth> {
        self.task.health()
    }
}

impl Drop for NativeRoomListOwner {
    fn drop(&mut self) {
        self.task.abort();
        for handle in self.handlers.drain(..) {
            self.client.remove_event_handler(handle);
        }
    }
}

/// Supervised [`run_highlight_refresh`] for this session. A successful read
/// wakes the room-list owner, which re-emits like any other change.
fn spawn_highlight_refresh(
    owner: &Arc<SyncServiceOwner>,
    client: &Client,
    wake: mpsc::UnboundedSender<RoomListWake>,
) -> SupervisedTask {
    let sync_owner = Arc::clone(owner);
    let client = client.clone();
    // Subscribed before spawning so the first response is not missed.
    let mut first = Some((
        client.subscribe_to_all_room_updates(),
        owner.room_list_service().state(),
        owner.service().state(),
    ));
    spawn_supervised(RestartPolicy::default(), move || {
        let (room_updates, list_states, sync_states) = first.take().unwrap_or_else(|| {
            (
                client.subscribe_to_all_room_updates(),
                sync_owner.room_list_service().state(),
                sync_owner.service().state(),
            )
        });
        let known = client
            .joined_rooms()
            .iter()
            .map(|room| room.room_id().to_owned())
            .collect();
        let responses = list_states.filter_map(|state| {
            std::future::ready(
                matches!(
                    state,
                    RoomListServiceState::SettingUp
                        | RoomListServiceState::Recovering
                        | RoomListServiceState::Running
                )
                .then_some(()),
            )
        });
        let running =
            sync_states.map(|state| matches!(state, matrix_sdk_ui::sync_service::State::Running));
        let store = Arc::clone(sync_owner.server_highlights());
        let fetch_client = client.clone();
        let wake = wake.clone();
        run_highlight_refresh(
            room_updates,
            responses,
            running,
            known,
            move || {
                let client = fetch_client.clone();
                async move { fetch_server_highlights(&client).await }
            },
            store,
            move || {
                let _ = wake.send(RoomListWake::All);
            },
        )
    })
}

struct RoomListWakeSources<'a, L> {
    wakes: &'a mut mpsc::UnboundedReceiver<RoomListWake>,
    push_rules: broadcast::Receiver<()>,
    room_updates: broadcast::Receiver<RoomUpdates>,
    /// `true` once the SDK room list has loaded (a first response arrived).
    loaded: L,
    /// Local folder writes; they emit before their sync echo arrives.
    folders: &'a RoomFoldersState,
}

/// Ids of the rooms that get a full room subscription: the first
/// [`ROOM_LIST_RECENT_SUBSCRIPTIONS`] in SDK list order.
fn recent_subscription_ids<'a>(
    rooms: impl IntoIterator<Item = &'a RoomListItem>,
) -> Vec<OwnedRoomId> {
    rooms
        .into_iter()
        .take(ROOM_LIST_RECENT_SUBSCRIPTIONS)
        .map(|room| room.room_id().to_owned())
        .collect()
}

/// True when a sync update touches rooms outside the joined filter. Joined
/// rooms already arrive as entry diffs.
fn room_updates_change_non_joined(update: &RoomUpdates) -> bool {
    !update.invited.is_empty() || !update.left.is_empty() || !update.knocked.is_empty()
}

/// Mark in `cache` what one entries diff changes, before it is applied to
/// `rooms`. A moved room arrives as `Remove` plus `Insert`, so it is
/// projected again; the snapshot notices a changed room set on its own.
fn invalidate_for_diff(
    cache: &RoomListSnapshotCache,
    diff: &VectorDiff<RoomListItem>,
    rooms: &Vector<RoomListItem>,
) {
    match diff {
        VectorDiff::Set { index, value } => {
            if let Some(old) = rooms.get(*index) {
                if old.room_id() != value.room_id() {
                    cache.forget_rooms([old.room_id()]);
                }
            }
            cache.invalidate_rooms([value.room_id()]);
        }
        VectorDiff::Insert { value, .. }
        | VectorDiff::PushBack { value }
        | VectorDiff::PushFront { value } => cache.invalidate_rooms([value.room_id()]),
        VectorDiff::Append { values } => {
            cache.invalidate_rooms(values.iter().map(|room| room.room_id()));
        }
        VectorDiff::Remove { index } => {
            cache.forget_rooms(rooms.get(*index).map(|room| room.room_id()));
        }
        VectorDiff::PopBack => cache.forget_rooms(rooms.back().map(|room| room.room_id())),
        VectorDiff::PopFront => cache.forget_rooms(rooms.front().map(|room| room.room_id())),
        VectorDiff::Truncate { length } => {
            cache.forget_rooms(rooms.iter().skip(*length).map(|room| room.room_id()));
        }
        VectorDiff::Reset { .. } | VectorDiff::Clear => cache.invalidate_all(),
    }
}

/// Mark in `cache` what a wake-up from outside the entries stream changes.
fn invalidate_for_wake(cache: &RoomListSnapshotCache, wake: &RoomListWake) {
    match wake {
        RoomListWake::All => cache.invalidate_all(),
        RoomListWake::Room(room_id) => cache.invalidate_rooms([&**room_id]),
        RoomListWake::SpaceGraph => cache.invalidate_space_graph(),
        RoomListWake::Folders => {}
    }
}

/// Apply entry diffs and emit one debounced wake-up per burst of changes.
/// Every change is marked in `cache` before the wake-up that reports it, so
/// a snapshot that reads the revision first never reuses a row older than
/// that revision. At each wake-up after the list has loaded, point the room
/// subscriptions at the most recent rooms if that set changed. Waiting for
/// the load and the debounce keeps list growth from cancelling the sync
/// request at every step. Returns when the entries stream ends.
async fn run_room_list_updates<S, L, Subscribe, SubscribeFuture, Emit>(
    entries: S,
    cache: &RoomListSnapshotCache,
    sources: RoomListWakeSources<'_, L>,
    subscribe: Subscribe,
    emit: Emit,
) where
    S: futures_util::Stream<Item = Vec<VectorDiff<RoomListItem>>>,
    L: futures_util::Stream<Item = bool>,
    Subscribe: Fn(Vec<OwnedRoomId>) -> SubscribeFuture,
    SubscribeFuture: std::future::Future<Output = ()>,
    Emit: Fn(),
{
    let RoomListWakeSources {
        wakes,
        mut push_rules,
        mut room_updates,
        loaded,
        folders,
    } = sources;
    futures_util::pin_mut!(entries);
    futures_util::pin_mut!(loaded);
    let mut rooms: Vector<RoomListItem> = Vector::new();
    let mut subscribed: HashSet<OwnedRoomId> = HashSet::new();
    let mut is_loaded = false;
    let mut loaded_open = true;
    let mut debounce = RoomListDebounce::default();
    let mut wakes_open = true;
    let mut push_rules_open = true;
    let mut room_updates_open = true;
    let mut pulse = tokio::time::interval_at(
        tokio::time::Instant::now() + ROOM_LIST_SAFETY_PULSE,
        ROOM_LIST_SAFETY_PULSE,
    );
    pulse.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

    loop {
        tokio::select! {
            diffs = entries.next() => {
                let Some(diffs) = diffs else { break };
                if diffs.is_empty() {
                    continue;
                }
                for diff in diffs {
                    invalidate_for_diff(cache, &diff, &rooms);
                    diff.apply(&mut rooms);
                }
                debounce.mark();
            }
            state = loaded.next(), if loaded_open => match state {
                Some(state) => {
                    if state && !is_loaded {
                        debounce.mark();
                    }
                    is_loaded = state;
                }
                None => loaded_open = false,
            },
            wake = wakes.recv(), if wakes_open => match wake {
                Some(wake) => {
                    invalidate_for_wake(cache, &wake);
                    debounce.mark();
                }
                None => wakes_open = false,
            },
            // Notification modes of every row.
            changed = push_rules.recv(), if push_rules_open => match changed {
                Ok(()) | Err(broadcast::error::RecvError::Lagged(_)) => {
                    cache.invalidate_all();
                    debounce.mark();
                }
                Err(broadcast::error::RecvError::Closed) => push_rules_open = false,
            },
            update = room_updates.recv(), if room_updates_open => match update {
                Ok(update) if room_updates_change_non_joined(&update) => {
                    cache.invalidate_all();
                    debounce.mark();
                }
                Ok(_) => {}
                Err(broadcast::error::RecvError::Lagged(_)) => {
                    cache.invalidate_all();
                    debounce.mark();
                }
                Err(broadcast::error::RecvError::Closed) => room_updates_open = false,
            },
            () = debounce.elapsed(), if debounce.is_pending() => {
                debounce.clear();
                if is_loaded {
                    let recent = recent_subscription_ids(&rooms);
                    let recent_set: HashSet<OwnedRoomId> = recent.iter().cloned().collect();
                    if recent_set != subscribed {
                        subscribe(recent).await;
                        subscribed = recent_set;
                    }
                }
                emit();
            }
            // A local folder write: sections change, rows do not.
            () = folders.changed() => debounce.mark(),
            // Heals any change no stream reported, in rows and graph alike.
            _ = pulse.tick() => {
                cache.invalidate_all();
                debounce.mark();
            }
        }
    }
}

/// Leading-edge debounce: the first change starts the window and later ones
/// in that window join it.
#[derive(Default)]
struct RoomListDebounce {
    deadline: Option<tokio::time::Instant>,
}

impl RoomListDebounce {
    fn mark(&mut self) {
        if self.deadline.is_none() {
            self.deadline = Some(tokio::time::Instant::now() + ROOM_LIST_UPDATE_DEBOUNCE);
        }
    }

    fn is_pending(&self) -> bool {
        self.deadline.is_some()
    }

    fn clear(&mut self) {
        self.deadline = None;
    }

    async fn elapsed(&self) {
        match self.deadline {
            Some(deadline) => tokio::time::sleep_until(deadline).await,
            None => std::future::pending().await,
        }
    }
}

/// Retry window for a room whose encryption state could not be learned.
/// `latest_encryption_state` sends `GET /state/m.room.encryption` whenever the
/// state is unknown, so without a throttle every snapshot repeated that
/// request for each such room.
const ENCRYPTION_PROBE_RETRY: Duration = Duration::from_secs(300);
const ENCRYPTION_PROBE_MAX_TRACKED: usize = 4096;

/// Keyed by account and room: one process can hold two accounts (and parallel
/// tests), and one account's probe must not hold back another's.
type EncryptionProbeKey = (OwnedUserId, OwnedRoomId);

fn encryption_probes() -> &'static Mutex<HashMap<EncryptionProbeKey, Instant>> {
    static PROBES: OnceLock<Mutex<HashMap<EncryptionProbeKey, Instant>>> = OnceLock::new();
    PROBES.get_or_init(|| Mutex::new(HashMap::new()))
}

fn encryption_probe_allowed(own_user: &UserId, room_id: &RoomId, now: Instant) -> bool {
    let Ok(probes) = encryption_probes().lock() else {
        return false;
    };
    probes
        .get(&(own_user.to_owned(), room_id.to_owned()))
        .is_none_or(|last| now.saturating_duration_since(*last) >= ENCRYPTION_PROBE_RETRY)
}

fn record_encryption_probe(own_user: &UserId, room_id: &RoomId, resolved: bool, now: Instant) {
    let Ok(mut probes) = encryption_probes().lock() else {
        return;
    };
    let key = (own_user.to_owned(), room_id.to_owned());
    if resolved {
        probes.remove(&key);
        return;
    }
    if probes.len() >= ENCRYPTION_PROBE_MAX_TRACKED {
        probes.retain(|_, last| now.saturating_duration_since(*last) < ENCRYPTION_PROBE_RETRY);
        if probes.len() >= ENCRYPTION_PROBE_MAX_TRACKED {
            probes.clear();
        }
    }
    probes.insert(key, now);
}

/// Cached encryption state, probing the homeserver at most once per
/// [`ENCRYPTION_PROBE_RETRY`] while it stays unknown.
pub(super) async fn room_encryption_state(room: &Room) -> matrix_sdk::Result<EncryptionState> {
    let cached = room.encryption_state();
    if !cached.is_unknown() {
        return Ok(cached);
    }
    let now = Instant::now();
    if !encryption_probe_allowed(room.own_user_id(), room.room_id(), now) {
        return Ok(cached);
    }
    let result = room.latest_encryption_state().await;
    let resolved = result.as_ref().is_ok_and(|state| !state.is_unknown());
    record_encryption_probe(room.own_user_id(), room.room_id(), resolved, now);
    result
}

const SNAPSHOT_TIMEOUT: Duration = Duration::from_secs(5);

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeRoomListSnapshot {
    pub session_generation: u64,
    pub ordered_room_ids: Vec<String>,
    pub rooms: Vec<RoomSummary>,
    /// Section orders, favorites and unread attention derived by Core, so the
    /// renderer does not re-apply room rules.
    #[serde(default)]
    pub presentation: RoomListPresentation,
    /// Whether the SDK room list has loaded. Until it has, an empty `rooms`
    /// means "not synced yet", not "no rooms".
    #[serde(default)]
    pub loading: NativeRoomListLoading,
    /// Rooms Core counts as agent rooms ([`room_is_agent_room`]). iOS reads
    /// them for its Agents filter and agent styling; desktop has no agent
    /// room UI and keeps its wire shape.
    #[serde(skip)]
    pub agent_room_ids: Vec<String>,
    /// The child to parent-space graph `presentation` was built from. iOS
    /// reads it from here instead of building it again with a second
    /// snapshot; desktop keeps its own wire shape.
    #[serde(skip)]
    pub space_parents: Vec<NativeSpaceParentEntry>,
}

/// The SDK `RoomListLoadingState`, without SDK types.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", tag = "state")]
pub enum NativeRoomListLoading {
    /// No room-list response yet in this session (and none cached).
    #[default]
    NotLoaded,
    /// At least one response arrived. `maximum_number_of_rooms` is the
    /// server's count for the list when known.
    #[serde(rename_all = "camelCase")]
    Loaded {
        maximum_number_of_rooms: Option<u32>,
    },
}

fn project_loading(
    list_state: RoomListLoadingState,
    service_state: &RoomListServiceState,
) -> NativeRoomListLoading {
    match list_state {
        RoomListLoadingState::Loaded {
            maximum_number_of_rooms,
        } => NativeRoomListLoading::Loaded {
            maximum_number_of_rooms,
        },
        // A list created for this snapshot starts `NotLoaded` and flips in a
        // background task once the service state shows a response. Read the
        // service state directly so the snapshot does not race that task.
        RoomListLoadingState::NotLoaded => match service_state {
            RoomListServiceState::SettingUp
            | RoomListServiceState::Recovering
            | RoomListServiceState::Running => NativeRoomListLoading::Loaded {
                maximum_number_of_rooms: None,
            },
            _ => NativeRoomListLoading::NotLoaded,
        },
    }
}

/// A room-list read for a presenter that may already hold a snapshot.
///
/// `Unchanged` says the list has not changed since `revision`; it is only
/// given while an owner task tracks changes. `Snapshot` carries the revision
/// read before the build, so a change during the build gets a later wake-up.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(untagged)]
pub enum RoomListSnapshotReply {
    #[serde(rename_all = "camelCase")]
    Unchanged {
        session_generation: u64,
        revision: u64,
    },
    #[serde(rename_all = "camelCase")]
    Snapshot {
        revision: u64,
        snapshot: Box<NativeRoomListSnapshot>,
    },
}

/// Room-list snapshot that reuses the rows and space graph nothing changed
/// since the previous snapshot (see `snapshot_cache`).
pub async fn snapshot_from_sync_owner(
    owner: &SyncServiceOwner,
) -> Result<NativeRoomListSnapshot, &'static str> {
    build_snapshot(owner, SnapshotCacheUse::Reuse).await
}

/// `Unchanged` when `known_revision` is still the owner's revision and an
/// owner task is tracking changes, else a snapshot with its revision.
pub async fn snapshot_since_from_sync_owner(
    owner: &SyncServiceOwner,
    known_revision: Option<u64>,
) -> Result<RoomListSnapshotReply, &'static str> {
    let cache = owner.room_list_cache();
    // Read first: a change marked after this read bumps the revision past it.
    let revision = cache.revision();
    if known_revision == Some(revision) && cache.is_tracked() {
        return Ok(RoomListSnapshotReply::Unchanged {
            session_generation: owner.session_generation(),
            revision,
        });
    }
    let snapshot = snapshot_from_sync_owner(owner).await?;
    Ok(RoomListSnapshotReply::Snapshot {
        revision,
        snapshot: Box::new(snapshot),
    })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SnapshotCacheUse {
    Reuse,
    /// Project everything and leave the cache untouched (tests compare it
    /// with a cached build).
    #[cfg_attr(not(test), allow(dead_code))]
    Bypass,
}

async fn build_snapshot(
    owner: &SyncServiceOwner,
    cache_use: SnapshotCacheUse,
) -> Result<NativeRoomListSnapshot, &'static str> {
    build_snapshot_with_graph(owner, cache_use)
        .await
        .map(|(snapshot, _)| snapshot)
}

/// The space graph [`crate::app::spaces::snapshot_space_parents`] returns,
/// taken from the room list's snapshot cache instead of read again.
///
/// A room-list wake makes desktop read the room list and the space parents.
/// The room list already holds this graph for its space rollup and keeps it
/// between snapshots (see `snapshot_cache`); reading it a second time walked
/// every joined room and space on every wake. iOS reads it from the snapshot
/// for the same reason.
///
/// `None` when the caller must read the graph itself: no owner task tracks
/// changes (the cache is not trusted, and a full list build costs more than
/// the graph), the list could not be built, or the graph read failed (the
/// list then shows no rollup, but the caller reports its own error).
pub async fn space_parents_from_sync_owner(
    owner: &SyncServiceOwner,
) -> Option<Vec<NativeSpaceParentEntry>> {
    let cache = owner.room_list_cache();
    if !cache.is_tracked() {
        return None;
    }
    {
        // The usual case: the room-list read of the same wake has already
        // built its snapshot, and nothing has changed since.
        let _build = cache.build_gate().await;
        if let Some(entries) = cache.unchanged_space_parents() {
            return Some(entries);
        }
    }
    // Something changed since the last snapshot: build one. It reads the
    // graph only if the change can have touched it, and keeps what it read.
    let (snapshot, graph_read) = build_snapshot_with_graph(owner, SnapshotCacheUse::Reuse)
        .await
        .ok()?;
    graph_read.then_some(snapshot.space_parents)
}

/// The snapshot, and whether its space graph was read (reused or fresh)
/// rather than left empty by a failed read.
async fn build_snapshot_with_graph(
    owner: &SyncServiceOwner,
    cache_use: SnapshotCacheUse,
) -> Result<(NativeRoomListSnapshot, bool), &'static str> {
    let service = owner.room_list_service();
    let list = service
        .all_rooms()
        .await
        .map_err(|_| "d0.2-room-list-open-failed")?;
    let loading = project_loading(list.loading_state().get(), &service.state().get());
    let (entries, controller) = list.entries_with_dynamic_adapters(usize::MAX);
    if !controller.set_filter(Box::new(filters::new_filter_joined())) {
        return Err("d0.2-room-list-filter-failed");
    }

    futures_util::pin_mut!(entries);
    let diffs = tokio::time::timeout(SNAPSHOT_TIMEOUT, entries.next())
        .await
        .map_err(|_| "d0.2-room-list-snapshot-timeout")?
        .ok_or("d0.2-room-list-stream-ended")?;
    let values = diffs
        .into_iter()
        .find_map(|diff| match diff {
            VectorDiff::Reset { values } => Some(values),
            _ => None,
        })
        .ok_or("d0.2-room-list-reset-missing")?;

    // Room subscriptions belong to `NativeRoomListOwner` (the most recent
    // rooms); a snapshot only reads.

    // One push-rule read per snapshot. `Room::notification_mode` builds a new
    // `NotificationSettings` (a store read plus an event handler) per room.
    let settings = service.client().notification_settings().await;
    let agents = configured_agents(service.client()).await;
    let cache = owner.room_list_cache();
    let room_ids: HashSet<OwnedRoomId> = values
        .iter()
        .map(|item| item.room_id().to_owned())
        .collect();
    // Order and identity come from the list above; only rows and the space
    // graph nothing changed since the previous snapshot are reused.
    let (_build, mut plan) = match cache_use {
        SnapshotCacheUse::Reuse => {
            let build = cache.build_gate().await;
            let plan = cache.begin(&room_ids, &agents);
            (Some(build), plan)
        }
        SnapshotCacheUse::Bypass => (None, Default::default()),
    };
    let mut ordered_room_ids = Vec::with_capacity(values.len());
    let mut rooms = Vec::with_capacity(values.len());
    let mut agent_room_ids = Vec::new();
    let mut fresh = Vec::new();
    for item in values {
        let room = match plan.take_room(item.room_id()) {
            Some(cached) => cached,
            None => {
                let projected = CachedRoom {
                    is_agent_room: room_is_agent_room(&item, &agents).await,
                    summary: project_room(&item, &settings, owner.server_highlights()).await,
                };
                if cache_use == SnapshotCacheUse::Reuse {
                    fresh.push((item.room_id().to_owned(), projected.clone()));
                }
                projected
            }
        };
        if room.is_agent_room {
            agent_room_ids.push(item.room_id().to_string());
        }
        ordered_room_ids.push(item.room_id().to_string());
        rooms.push(room.summary);
    }

    // Space rollup needs the parent graph. A space whose row changed can
    // have new children or power levels, so the graph is read again. A
    // failed read leaves rollup empty rather than failing the whole snapshot.
    let reused_parents = plan
        .take_space_parents()
        .filter(|_| !fresh.iter().any(|(_, room)| room.summary.is_space));
    let space_parents = match reused_parents {
        Some(entries) => Some(entries),
        None => crate::app::spaces::snapshot_space_parents(service.client(), 0)
            .await
            .map(|snapshot| snapshot.entries)
            .ok(),
    };
    if cache_use == SnapshotCacheUse::Reuse {
        cache.finish(room_ids, fresh, &agents, space_parents.clone());
    }
    let graph_read = space_parents.is_some();
    let space_parents = space_parents.unwrap_or_default();
    let parents = space_parents
        .iter()
        .map(|entry| (entry.room_id.clone(), entry.parent_ids.clone()))
        .collect::<std::collections::BTreeMap<_, _>>();
    // Folders apply on top of the (possibly cached) rows: a folder change
    // re-projects no room. A failed read shows no folders rather than
    // failing the snapshot.
    let folders = owner
        .room_folders()
        .current(service.client())
        .await
        .unwrap_or_default();
    apply_room_folders(&mut rooms, &folders);
    let presentation = room_list_presentation(&rooms, &parents, &folders.snapshot(0).folders);

    Ok((
        NativeRoomListSnapshot {
            session_generation: owner.session_generation(),
            ordered_room_ids,
            rooms,
            presentation,
            loading,
            agent_room_ids,
            space_parents,
        },
        graph_read,
    ))
}

/// The agent accounts listed in Agent Notifications settings (the list
/// desktop and iOS already use to trust approval alerts). Unreadable or
/// absent settings mean no list.
async fn configured_agents(client: &Client) -> Vec<OwnedUserId> {
    crate::app::notifications::cached_agent_notification_preferences(client)
        .await
        .map(|preferences| {
            preferences
                .agent_user_ids
                .iter()
                .filter_map(|id| UserId::parse(id).ok())
                .collect()
        })
        .unwrap_or_default()
}

/// One agent-room rule for both shells: a listed agent account is a joined
/// member, or the newest event is agent content (an approval prompt or a
/// Hermes workflow payload), which also covers accounts with no agent list.
async fn room_is_agent_room(room: &Room, agents: &[OwnedUserId]) -> bool {
    if latest_event_is_agent_content(room) {
        return true;
    }
    for agent in agents {
        if let Ok(Some(member)) = room.get_member_no_sync(agent).await {
            if *member.membership() == MembershipState::Join {
                return true;
            }
        }
    }
    false
}

fn latest_event_is_agent_content(room: &Room) -> bool {
    use matrix_sdk::latest_events::LatestEventValue;
    match room.latest_event() {
        LatestEventValue::Remote(event) => {
            serde_json::from_str::<serde_json::Value>(event.raw().json().get()).is_ok_and(|value| {
                last_message_event_is_agent_approval(&value)
                    || last_message_event_is_agent_workflow(&value)
            })
        }
        _ => false,
    }
}

/// Unread counts the SDK computes on the client from the events it holds.
/// They skip reactions, edits, redactions and the user's own events, and
/// see inside encrypted events.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct ClientUnreadCounts {
    messages: u64,
    notifications: u64,
    mentions: u64,
}

/// The homeserver's push counts. For encrypted rooms they are computed on
/// the encrypted envelope, so encrypted reactions and edits count too.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct ServerUnreadCounts {
    notifications: u64,
    highlights: u64,
}

/// The notification and mention counts one row shows, all from one source.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct RowUnreadCounts {
    messages: u64,
    notifications: u64,
    mentions: u64,
}

/// The counts one row shows.
///
/// Encrypted rooms use only the client counts, as Element X does: the
/// server cannot tell a reaction or an edit from a message inside an
/// encrypted event, and it cannot see mentions, so its counts there turn
/// encrypted reactions into badges. Unencrypted rooms take the larger of
/// both: the server sees events the room-list window never delivered, and
/// the client covers servers that send no counts at all (Synapse's
/// simplified sliding sync always sends 0). `messages` is always the client
/// count; the server has no equivalent.
fn row_unread_counts(
    encrypted: bool,
    client: ClientUnreadCounts,
    server: ServerUnreadCounts,
) -> RowUnreadCounts {
    if encrypted {
        RowUnreadCounts {
            messages: client.messages,
            notifications: client.notifications,
            mentions: client.mentions,
        }
    } else {
        RowUnreadCounts {
            messages: client.messages,
            notifications: client.notifications.max(server.notifications),
            mentions: client.mentions.max(server.highlights),
        }
    }
}

async fn project_room(
    room: &Room,
    settings: &NotificationSettings,
    highlights: &ServerHighlights,
) -> RoomSummary {
    let server_counts = room.unread_notification_counts();
    // `recency_stamp` is an opaque ordering value, not wall-clock time. Only
    // expose a timestamp when the SDK has an actual latest-event timestamp.
    let last_activity_ts = room
        .latest_event_timestamp()
        .map(|timestamp| timestamp.get().into());
    // Same answer as `Room::notification_mode`, without its per-room HTTP
    // encryption probe or push-rule reload.
    let latest_encryption = room_encryption_state(room).await;
    let notification_mode = room_notification_mode(room, settings, &latest_encryption)
        .await
        .map(map_notification_mode);
    let membership = membership(room.state());
    let last_message_preview = last_message_preview(room).await;
    // Classification uses the raw latest event, not the sanitized preview.
    let last_message_is_approval = last_message_is_agent_approval(room);
    // Approval prompts only promote unread/highlight while the SDK still
    // reports unread. Reading the room does not change the latest body, so
    // boosting from the last message alone would recreate badges after every
    // receipt that already zeroed the counters. Marked-unread is unread.
    let counts = row_unread_counts(
        latest_encryption
            .as_ref()
            .is_ok_and(|state| state.is_encrypted()),
        ClientUnreadCounts {
            messages: room.num_unread_messages(),
            notifications: room.num_unread_notifications(),
            mentions: room.num_unread_mentions(),
        },
        ServerUnreadCounts {
            notifications: server_counts.notification_count,
            highlights: server_counts.highlight_count,
        },
    );
    // Mentions the room-list window never delivered, from the bounded
    // server notification read; the receipt check runs only for rooms
    // that have such highlights.
    let records = highlights.records(room.room_id());
    let server_mentions = if records.is_empty() {
        0
    } else {
        unread_highlight_count(&records, own_read_up_to_ts(room).await)
    };
    let counts = RowUnreadCounts {
        mentions: counts.mentions.max(server_mentions),
        ..counts
    };
    let has_unread = room_has_unread(
        counts.messages,
        counts.notifications,
        counts.mentions,
        room.is_marked_unread(),
    );
    let pending_approval = pending_approval_unread_boost(has_unread, last_message_is_approval);
    let mention_count = counts.mentions.max(u64::from(pending_approval));
    let unread = room_unread_presentation(
        match membership {
            Membership::Invite => RoomUnreadMembership::Invited,
            _ => RoomUnreadMembership::Joined,
        },
        counts.messages,
        counts.notifications.max(u64::from(pending_approval)),
        mention_count,
        room.is_marked_unread(),
    );
    // Room derefs to `BaseRoom`: `is_favourite`/`is_low_priority` read cached
    // `notable_tags` derived from the room's m.tag account data.
    let state_encrypted = latest_encryption
        .as_ref()
        .is_ok_and(|state| state.is_state_encrypted());
    let encryption_status = project_encryption_status(latest_encryption);
    let is_direct = room.is_direct().await.unwrap_or(false);
    let avatar_url = {
        let room_avatar = room.avatar_url();
        if is_direct && room_avatar.is_none() {
            dm_avatar_source(room, room.own_user_id(), true)
                .await
                .map(|uri| uri.to_string())
        } else {
            room_avatar.map(|uri| uri.to_string())
        }
    };
    let (has_active_call, active_call_participant_count) = project_active_call(room);
    RoomSummary {
        room_id: room.room_id().to_string(),
        name: room.cached_display_name().map(|name| name.to_string()),
        canonical_alias: room.canonical_alias().map(|alias| alias.to_string()),
        avatar_url,
        membership,
        is_direct,
        direct_user_id: project_direct_user_id(room, is_direct),
        is_space: room.is_space(),
        is_call: room.is_call(),
        has_active_call,
        active_call_participant_count,
        is_favorite: room.is_favourite(),
        is_low_priority: room.is_low_priority(),
        // Set per snapshot from room folders (`apply_room_folders`).
        folder_id: None,
        encryption_status,
        state_encrypted,
        join_rule: None,
        unread_count: bounded_count(unread.unread_count),
        highlight_count: bounded_count(mention_count),
        notification_count: bounded_count(counts.notifications.max(u64::from(pending_approval))),
        marked_unread: room.is_marked_unread(),
        notification_mode,
        last_activity_ts,
        last_message_preview,
        last_message_is_agent_approval: last_message_is_approval,
        heroes: None,
        tombstone_successor_room_id: None,
    }
}

async fn room_notification_mode(
    room: &Room,
    settings: &NotificationSettings,
    encryption: &matrix_sdk::Result<EncryptionState>,
) -> Option<RoomNotificationMode> {
    if !matches!(room.state(), RoomState::Joined) {
        return None;
    }
    if let Some(mode) = room.cached_user_defined_notification_mode() {
        return Some(mode);
    }
    if let Some(mode) = settings
        .get_user_defined_room_notification_mode(room.room_id())
        .await
    {
        return Some(mode);
    }
    let Ok(state) = encryption else {
        return None;
    };
    // From the point of view of notification settings, a one-to-one room
    // involves exactly two people.
    let is_one_to_one = IsOneToOne::from(room.active_members_count() == 2);
    Some(
        settings
            .get_default_room_notification_mode(
                IsEncrypted::from(state.is_encrypted()),
                is_one_to_one,
            )
            .await,
    )
}

const MAX_ACTIVE_CALL_PARTICIPANTS: u32 = 99;

fn project_direct_user_id(room: &Room, is_direct: bool) -> Option<String> {
    if !is_direct {
        return None;
    }
    let client = room.client();
    let own = client.user_id();
    let mut peer: Option<String> = None;
    for target in room.direct_targets() {
        let Some(user_id) = target.as_user_id() else {
            continue;
        };
        if own.is_some_and(|own| own == user_id) {
            continue;
        }
        let next = user_id.to_string();
        if peer.as_ref().is_some_and(|existing| existing != &next) {
            return None;
        }
        peer = Some(next);
    }
    peer
}

fn project_active_call(room: &Room) -> (bool, u32) {
    if !room.has_active_room_call() {
        return (false, 0);
    }
    let mut unique = std::collections::HashSet::new();
    for participant in room.active_room_call_participants() {
        unique.insert(participant);
    }
    (
        true,
        unique.len().min(MAX_ACTIVE_CALL_PARTICIPANTS as usize) as u32,
    )
}

fn project_encryption_status<E>(result: Result<EncryptionState, E>) -> RoomEncryptionStatus {
    match result {
        Ok(state) if state.is_unknown() => RoomEncryptionStatus::Unknown,
        Ok(state) if state.is_encrypted() => RoomEncryptionStatus::Encrypted,
        Ok(_) => RoomEncryptionStatus::NotEncrypted,
        Err(_) => RoomEncryptionStatus::Unknown,
    }
}

async fn last_message_preview(room: &Room) -> Option<String> {
    use matrix_sdk::latest_events::LatestEventValue;
    let own_user_id = room.own_user_id().as_str();
    match room.latest_event() {
        // The snapshot is joined-only, so `RemoteInvite` never reaches here;
        // invite rows take their preview from the invite snapshot.
        LatestEventValue::None | LatestEventValue::RemoteInvite { .. } => None,
        LatestEventValue::Remote(event) => {
            let value: serde_json::Value = serde_json::from_str(event.raw().json().get()).ok()?;
            // The SDK falls back to the user's own membership when nothing
            // newer is displayable, for example every newer event is still
            // undecryptable on a new device. Say there is encrypted activity
            // instead of "You joined" in that case.
            if is_own_membership_event(&value, own_user_id) {
                let event_id = value.get("event_id").and_then(serde_json::Value::as_str);
                if has_newer_undecryptable_event(room, event_id).await {
                    return Some(ENCRYPTED_MESSAGE_PREVIEW.to_owned());
                }
            }
            last_message_preview_for_user(&value, Some(own_user_id))
        }
        LatestEventValue::LocalIsSending(local)
        | LatestEventValue::LocalHasBeenSent { value: local, .. }
        | LatestEventValue::LocalCannotBeSent(local) => {
            let Ok(content) = local.content.deserialize() else {
                return None;
            };
            last_message_preview_for_user(
                &serde_json::json!({
                    "type": content.event_type().to_string(),
                    "content": content,
                }),
                Some(own_user_id),
            )
        }
    }
}

/// Whether the event cache holds an undecryptable event newer than
/// `latest_event_id`. Looks at loaded events only; no I/O beyond opening the
/// room's event cache.
async fn has_newer_undecryptable_event(room: &Room, latest_event_id: Option<&str>) -> bool {
    use matrix_sdk::deserialized_responses::TimelineEventKind;
    let Ok((cache, _drop_handles)) = room.event_cache().await else {
        return false;
    };
    cache
        .rfind_map_event_in_memory_by(|event| {
            if latest_event_id.is_some_and(|id| event.event_id().is_some_and(|own| own == id)) {
                return Some(false);
            }
            matches!(event.kind, TimelineEventKind::UnableToDecrypt { .. }).then_some(true)
        })
        .await
        .ok()
        .flatten()
        .unwrap_or(false)
}

fn room_has_unread(
    unread_messages: u64,
    unread_notifications: u64,
    unread_mentions: u64,
    is_marked_unread: bool,
) -> bool {
    unread_messages > 0 || unread_notifications > 0 || unread_mentions > 0 || is_marked_unread
}

/// Last-message approval must not manufacture unread after receipts clear.
fn pending_approval_unread_boost(has_unread: bool, last_message_is_approval: bool) -> bool {
    has_unread && last_message_is_approval
}

fn last_message_is_agent_approval(room: &Room) -> bool {
    use matrix_sdk::latest_events::LatestEventValue;
    match room.latest_event() {
        LatestEventValue::Remote(event) => {
            last_message_event_is_agent_approval_str(event.raw().json().get())
        }
        LatestEventValue::LocalIsSending(local)
        | LatestEventValue::LocalHasBeenSent { value: local, .. }
        | LatestEventValue::LocalCannotBeSent(local) => {
            let Ok(content) = local.content.deserialize() else {
                return false;
            };
            last_message_event_is_agent_approval(&serde_json::json!({
                "type": content.event_type().to_string(),
                "content": content,
            }))
        }
        LatestEventValue::None | LatestEventValue::RemoteInvite { .. } => false,
    }
}

fn map_notification_mode(mode: RoomNotificationMode) -> NotificationMode {
    match mode {
        RoomNotificationMode::AllMessages => NotificationMode::All,
        RoomNotificationMode::MentionsAndKeywordsOnly => NotificationMode::Mentions,
        RoomNotificationMode::Mute => NotificationMode::Mute,
    }
}

fn membership(state: RoomState) -> Membership {
    match state {
        RoomState::Invited => Membership::Invite,
        RoomState::Joined => Membership::Join,
        RoomState::Knocked => Membership::Knock,
        RoomState::Left => Membership::Leave,
        RoomState::Banned => Membership::Ban,
    }
}

fn bounded_count(value: u64) -> u32 {
    value.min(u32::MAX.into()) as u32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn room_states_map_to_product_memberships() {
        assert_eq!(membership(RoomState::Joined), Membership::Join);
        assert_eq!(membership(RoomState::Invited), Membership::Invite);
        assert_eq!(membership(RoomState::Knocked), Membership::Knock);
        assert_eq!(membership(RoomState::Left), Membership::Leave);
        assert_eq!(membership(RoomState::Banned), Membership::Ban);
    }

    #[test]
    fn notification_modes_map_to_product_dto() {
        assert_eq!(
            map_notification_mode(RoomNotificationMode::AllMessages),
            NotificationMode::All
        );
        assert_eq!(
            map_notification_mode(RoomNotificationMode::MentionsAndKeywordsOnly),
            NotificationMode::Mentions
        );
        assert_eq!(
            map_notification_mode(RoomNotificationMode::Mute),
            NotificationMode::Mute
        );
    }

    #[test]
    fn unread_counts_are_bounded_for_ipc() {
        assert_eq!(bounded_count(7), 7);
        assert_eq!(bounded_count(u64::MAX), u32::MAX);
    }

    #[test]
    fn pending_approval_does_not_restore_unread_after_receipts_clear_counts() {
        // Latest event can still be the approval prompt after a read receipt
        // zeros every SDK counter; the boost must stay off so badges clear.
        assert!(!pending_approval_unread_boost(false, true));
        assert!(pending_approval_unread_boost(true, true));
        assert!(!pending_approval_unread_boost(true, false));
        assert!(!pending_approval_unread_boost(false, false));
    }

    #[test]
    fn marked_unread_counts_as_unread_for_approval_boost() {
        assert!(!room_has_unread(0, 0, 0, false));
        assert!(room_has_unread(0, 0, 0, true));
        assert!(room_has_unread(1, 0, 0, false));
        assert!(pending_approval_unread_boost(
            room_has_unread(0, 0, 0, true),
            true
        ));
        assert!(!pending_approval_unread_boost(
            room_has_unread(0, 0, 0, false),
            true
        ));
    }

    #[test]
    fn last_message_preview_matches_local_send_queue_states() {
        let source = include_str!("live.rs");
        assert!(source.contains("LatestEventValue::LocalIsSending"));
        assert!(source.contains("LatestEventValue::LocalHasBeenSent"));
        assert!(source.contains("LatestEventValue::LocalCannotBeSent"));
        assert!(source.contains("LatestEventValue::Remote("));
    }

    #[test]
    fn encryption_projection_preserves_unknown_and_errors_fail_closed() {
        assert_eq!(
            project_encryption_status::<()>(Ok(EncryptionState::Encrypted)),
            RoomEncryptionStatus::Encrypted
        );
        assert_eq!(
            project_encryption_status::<()>(Ok(EncryptionState::NotEncrypted)),
            RoomEncryptionStatus::NotEncrypted
        );
        assert_eq!(
            project_encryption_status::<()>(Ok(EncryptionState::Unknown)),
            RoomEncryptionStatus::Unknown
        );
        assert_eq!(
            project_encryption_status::<()>(Err(())),
            RoomEncryptionStatus::Unknown
        );
        assert_eq!(
            project_encryption_status::<()>(Ok(EncryptionState::StateEncrypted)),
            RoomEncryptionStatus::Encrypted
        );
        assert!(EncryptionState::StateEncrypted.is_encrypted());
        assert!(EncryptionState::StateEncrypted.is_state_encrypted());
        assert!(!EncryptionState::Encrypted.is_state_encrypted());
    }

    #[test]
    fn encryption_probe_is_throttled_until_the_state_resolves() {
        let room_id: OwnedRoomId = "!probe-throttle:example.org".try_into().unwrap();
        let alice = matrix_sdk::ruma::user_id!("@probe-alice:example.org");
        let bob = matrix_sdk::ruma::user_id!("@probe-bob:example.org");
        let now = Instant::now();
        assert!(encryption_probe_allowed(alice, &room_id, now));
        record_encryption_probe(alice, &room_id, false, now);
        assert!(!encryption_probe_allowed(alice, &room_id, now));
        // Another account in the same process probes the same room itself.
        assert!(encryption_probe_allowed(bob, &room_id, now));
        assert!(!encryption_probe_allowed(
            alice,
            &room_id,
            now + ENCRYPTION_PROBE_RETRY - Duration::from_secs(1)
        ));
        assert!(encryption_probe_allowed(
            alice,
            &room_id,
            now + ENCRYPTION_PROBE_RETRY
        ));
        record_encryption_probe(alice, &room_id, true, now);
        assert!(encryption_probe_allowed(alice, &room_id, now));
    }

    #[test]
    fn only_non_joined_sync_updates_wake_the_owner() {
        let mut update = RoomUpdates::default();
        assert!(!room_updates_change_non_joined(&update));
        update.joined.insert(
            "!joined:example.org".try_into().unwrap(),
            Default::default(),
        );
        assert!(
            !room_updates_change_non_joined(&update),
            "joined rooms arrive as entry diffs"
        );
        update.invited.insert(
            "!invite:example.org".try_into().unwrap(),
            Default::default(),
        );
        assert!(room_updates_change_non_joined(&update));
    }

    #[tokio::test]
    async fn debounce_collapses_a_burst_into_one_emit() {
        let mut debounce = RoomListDebounce::default();
        assert!(!debounce.is_pending());
        let started = tokio::time::Instant::now();
        debounce.mark();
        let first_deadline = debounce.deadline;
        tokio::time::sleep(Duration::from_millis(50)).await;
        debounce.mark();
        assert_eq!(
            debounce.deadline, first_deadline,
            "later marks join the window"
        );
        debounce.elapsed().await;
        let waited = started.elapsed();
        assert!(waited >= ROOM_LIST_UPDATE_DEBOUNCE);
        assert!(waited < ROOM_LIST_UPDATE_DEBOUNCE + Duration::from_millis(100));
        debounce.clear();
        assert!(!debounce.is_pending());
    }

    #[test]
    fn room_list_projection_keeps_its_safeguards() {
        let source = include_str!("live.rs");
        assert!(source.contains("MissedTickBehavior::Skip"));
        assert!(source.contains("last_message_is_agent_approval"));
        assert!(source.contains("last_message_is_agent_approval: last_message_is_approval"));
        assert!(source.contains("pending_approval_unread_boost"));
        assert!(source.contains("room_has_unread("));
        assert!(source.contains("room.is_marked_unread()"));
        assert!(source.contains("dm_avatar_source"));
        assert!(source.contains("is_direct && room_avatar.is_none()"));
        // A snapshot never changes the subscriptions; the owner does.
        let snapshot = source
            .split("pub async fn snapshot_from_sync_owner(")
            .nth(1)
            .and_then(|rest| rest.split("\nasync fn project_room").next())
            .unwrap();
        assert!(!snapshot.contains("subscribe_to_room_list"));
        // Builds are serialized and take their reuse plan from the cache;
        // order and identity still come from the SDK list every time.
        assert!(snapshot.contains("cache.build_gate()"));
        assert!(snapshot.contains("cache.begin(&room_ids, &agents)"));
        assert!(snapshot.contains("entries_with_dynamic_adapters"));
    }

    #[test]
    fn encrypted_rooms_use_client_counts_and_others_use_server_counts() {
        let reactions_only = ClientUnreadCounts::default();
        let server = ServerUnreadCounts {
            notifications: 3,
            highlights: 0,
        };
        // Encrypted reactions and edits count on the server only.
        assert_eq!(
            row_unread_counts(true, reactions_only, server),
            RowUnreadCounts {
                messages: 0,
                notifications: 0,
                mentions: 0
            }
        );
        // Unencrypted rooms keep the larger of both.
        assert_eq!(
            row_unread_counts(false, reactions_only, server),
            RowUnreadCounts {
                messages: 0,
                notifications: 3,
                mentions: 0
            }
        );
        // Mentions in encrypted rooms are only visible to the client.
        let mention = ClientUnreadCounts {
            messages: 2,
            notifications: 2,
            mentions: 1,
        };
        assert_eq!(
            row_unread_counts(true, mention, ServerUnreadCounts::default()),
            RowUnreadCounts {
                messages: 2,
                notifications: 2,
                mentions: 1
            }
        );
        // Synapse's sliding sync sends zero counts; the client's still count.
        assert_eq!(
            row_unread_counts(false, mention, ServerUnreadCounts::default()),
            RowUnreadCounts {
                messages: 2,
                notifications: 2,
                mentions: 1
            }
        );
    }

    #[test]
    fn loading_state_follows_the_sdk_list_and_service_state() {
        assert_eq!(
            project_loading(RoomListLoadingState::NotLoaded, &RoomListServiceState::Init),
            NativeRoomListLoading::NotLoaded
        );
        assert_eq!(
            project_loading(
                RoomListLoadingState::NotLoaded,
                &RoomListServiceState::Running
            ),
            NativeRoomListLoading::Loaded {
                maximum_number_of_rooms: None
            }
        );
        assert_eq!(
            project_loading(
                RoomListLoadingState::Loaded {
                    maximum_number_of_rooms: Some(3)
                },
                &RoomListServiceState::Init
            ),
            NativeRoomListLoading::Loaded {
                maximum_number_of_rooms: Some(3)
            }
        );
        assert_eq!(
            serde_json::to_value(NativeRoomListLoading::Loaded {
                maximum_number_of_rooms: Some(2)
            })
            .unwrap(),
            serde_json::json!({"state": "loaded", "maximumNumberOfRooms": 2})
        );
    }
}

#[cfg(test)]
mod live_owner_tests {
    use super::*;
    use crate::app::sync::{build_sync_service, SyncServiceConfig};
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use wiremock::matchers::{body_partial_json, method, path, path_regex};
    use wiremock::{Mock, ResponseTemplate};

    const SLIDING_SYNC: &str = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync";
    const ROOM: &str = "!live-owner:example.org";

    fn room_list_response(pos: &str, name: &str) -> serde_json::Value {
        serde_json::json!({
            "pos": pos,
            "lists": { "all_rooms": { "count": 1 } },
            "rooms": { ROOM: { "name": name, "initial": true, "timeline": [] } },
            "extensions": {}
        })
    }

    async fn mount_room_list_response(server: &MatrixMockServer, pos: &str, name: &str) {
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .and(body_partial_json(
                serde_json::json!({"conn_id": "room-list"}),
            ))
            .respond_with(ResponseTemplate::new(200).set_body_json(room_list_response(pos, name)))
            .up_to_n_times(1)
            .with_priority(1)
            .mount(server.server())
            .await;
    }

    async fn requests_matching(
        server: &MatrixMockServer,
        matches: impl Fn(&wiremock::Request) -> bool,
    ) -> usize {
        server
            .server()
            .received_requests()
            .await
            .unwrap_or_default()
            .iter()
            .filter(|request| matches(request))
            .count()
    }

    fn subscribes_room(request: &wiremock::Request) -> bool {
        request.url.path() == SLIDING_SYNC
            && request
                .body_json::<serde_json::Value>()
                .ok()
                .and_then(|body| body.get("room_subscriptions").cloned())
                .is_some_and(|subscriptions| subscriptions.get(ROOM).is_some())
    }

    #[tokio::test]
    async fn owner_emits_on_room_changes_and_stays_quiet_while_idle() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        Mock::given(method("GET"))
            .and(path("/_matrix/client/versions"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "versions": ["v1.12"],
                "unstable_features": { "org.matrix.simplified_msc3575": true }
            })))
            .mount(server.server())
            .await;
        server.mock_upload_keys().ok().mount().await;
        Mock::given(method("GET"))
            .and(path_regex(r"/state/m\.room\.encryption"))
            .respond_with(ResponseTemplate::new(500))
            .mount(server.server())
            .await;
        mount_room_list_response(&server, "1", "Room A").await;
        // Idle long-poll: nothing about the room changes.
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(serde_json::json!({
                        "pos": "idle", "lists": {}, "rooms": {}, "extensions": {}
                    }))
                    .set_delay(Duration::from_millis(100)),
            )
            .mount(server.server())
            .await;

        let owner = Arc::new(
            build_sync_service(&client, 4, SyncServiceConfig::default())
                .await
                .expect("sync service"),
        );
        let signals = Arc::new(Mutex::new(Vec::<NativeRoomListUpdateSignal>::new()));
        let sink = Arc::clone(&signals);
        let live = NativeRoomListOwner::start(
            &owner,
            Arc::new(move |signal| sink.lock().unwrap().push(signal)),
        );
        owner.start().await.expect("sync starts");

        let wait_for = |count: usize| {
            let signals = Arc::clone(&signals);
            async move {
                tokio::time::timeout(Duration::from_secs(5), async {
                    while signals.lock().unwrap().len() < count {
                        tokio::time::sleep(Duration::from_millis(20)).await;
                    }
                })
                .await
                .is_ok()
            }
        };
        assert!(wait_for(1).await, "the joined room wakes the owner");
        // The owner keeps sliding-sync subscriptions equal to the joined set
        // without a snapshot poll.
        tokio::time::timeout(Duration::from_secs(5), async {
            while requests_matching(&server, subscribes_room).await == 0 {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("the owner subscribes the joined room");

        // Two snapshots with an unknown encryption state probe it once.
        snapshot_from_sync_owner(&owner).await.expect("snapshot");
        snapshot_from_sync_owner(&owner).await.expect("snapshot");
        let probes = requests_matching(&server, |request| {
            request.url.path().contains("/state/m.room.encryption")
        })
        .await;
        assert!(probes <= 1, "encryption probes are throttled, saw {probes}");

        // Let the initial burst settle, then idle across what used to be the
        // unconditional 2 s pulse.
        tokio::time::sleep(Duration::from_millis(500)).await;
        let settled = signals.lock().unwrap().len();
        tokio::time::sleep(Duration::from_millis(2500)).await;
        assert_eq!(
            signals.lock().unwrap().len(),
            settled,
            "an idle room list must not wake consumers"
        );
        // A consumer that starts reading after those signals were emitted
        // (iOS returning to the list from a notification-opened room) gets
        // the current rooms and revision without waiting for another change.
        let late = snapshot_from_sync_owner(&owner)
            .await
            .expect("late snapshot");
        assert!(!late.rooms.is_empty(), "a late reader sees the joined room");
        assert_eq!(
            live.revision(),
            signals.lock().unwrap().last().unwrap().revision
        );
        assert_eq!(
            signals.lock().unwrap().len(),
            settled,
            "a late read needs no new signal"
        );
        // A reader that holds the current revision gets no rebuild; any other
        // revision gets a snapshot stamped with the current one.
        let current = live.revision();
        assert_eq!(
            snapshot_since_from_sync_owner(&owner, Some(current))
                .await
                .expect("probe"),
            RoomListSnapshotReply::Unchanged {
                session_generation: 4,
                revision: current,
            }
        );
        for known in [None, Some(current + 1)] {
            let reply = snapshot_since_from_sync_owner(&owner, known)
                .await
                .expect("read");
            assert!(
                matches!(reply, RoomListSnapshotReply::Snapshot { revision, .. } if revision == current)
            );
        }

        mount_room_list_response(&server, "2", "Room A renamed").await;
        assert!(wait_for(settled + 1).await, "a room change wakes the owner");
        // The change was marked before its wake-up: a cached build matches
        // a full rebuild.
        let cached = build_snapshot(&owner, SnapshotCacheUse::Reuse)
            .await
            .expect("cached snapshot");
        let full = build_snapshot(&owner, SnapshotCacheUse::Bypass)
            .await
            .expect("full snapshot");
        assert_eq!(cached, full);
        let signals = signals.lock().unwrap().clone();
        assert!(signals.iter().all(|signal| signal.session_generation == 4));
        assert!(
            signals
                .windows(2)
                .all(|pair| pair[1].revision == pair[0].revision + 1),
            "revisions are consecutive"
        );
        assert_eq!(live.revision(), signals.last().unwrap().revision);
        let last = live.revision();
        drop(live);
        // Without an owner task nothing marks changes, so a probe at the last
        // revision is answered with a snapshot.
        tokio::time::timeout(Duration::from_secs(5), async {
            while owner.room_list_cache().is_tracked() {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("the stopped owner task stops tracking");
        assert!(matches!(
            snapshot_since_from_sync_owner(&owner, Some(last))
                .await
                .expect("read"),
            RoomListSnapshotReply::Snapshot { .. }
        ));
        owner.stop().await.expect("sync stops");
    }

    /// `GET`/`PUT` of `in.synara.room_folders` against one stored document.
    struct FoldersAccountData(Arc<Mutex<Option<serde_json::Value>>>);

    impl wiremock::Respond for FoldersAccountData {
        fn respond(&self, request: &wiremock::Request) -> ResponseTemplate {
            let mut stored = self.0.lock().unwrap();
            if request.method.as_str() == "PUT" {
                *stored = request.body_json().ok();
                return ResponseTemplate::new(200).set_body_json(serde_json::json!({}));
            }
            match stored.as_ref() {
                Some(content) => ResponseTemplate::new(200).set_body_json(content),
                None => ResponseTemplate::new(404).set_body_json(serde_json::json!({
                    "errcode": "M_NOT_FOUND", "error": "not found"
                })),
            }
        }
    }

    /// One room-list sliding-sync response that carries `content` as this
    /// account's `in.synara.room_folders`, as another device's write (or an
    /// echo) arrives. Returns once the client has processed it: its next
    /// room-list request carries the response's `pos`.
    async fn deliver_folders(server: &MatrixMockServer, pos: &str, content: serde_json::Value) {
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .and(body_partial_json(
                serde_json::json!({"conn_id": "room-list"}),
            ))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "pos": pos,
                "lists": {},
                "rooms": {},
                "extensions": {
                    "account_data": {
                        "global": [{ "type": ROOM_FOLDERS_EVENT_TYPE, "content": content }]
                    }
                }
            })))
            .up_to_n_times(1)
            .with_priority(1)
            .mount(server.server())
            .await;
        let after = |request: &wiremock::Request| {
            request.url.path() == SLIDING_SYNC
                && request
                    .url
                    .query_pairs()
                    .any(|(key, value)| key == "pos" && value == pos)
        };
        let processed = tokio::time::timeout(Duration::from_secs(5), async {
            while requests_matching(server, after).await == 0 {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await;
        assert!(processed.is_ok(), "the folders sync response is processed");
    }

    async fn folder_view(owner: &SyncServiceOwner) -> (Option<String>, Vec<(String, Vec<String>)>) {
        let snapshot = snapshot_from_sync_owner(owner).await.expect("snapshot");
        let row = snapshot
            .rooms
            .iter()
            .find(|room| room.room_id == ROOM)
            .expect("the joined room is listed");
        (
            row.folder_id.clone(),
            snapshot
                .presentation
                .folders
                .iter()
                .map(|folder| (folder.name.clone(), folder.room_ids.clone()))
                .collect(),
        )
    }

    #[tokio::test]
    async fn folder_writes_show_before_their_echo_and_other_devices_update_the_list() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        Mock::given(method("GET"))
            .and(path("/_matrix/client/versions"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "versions": ["v1.12"],
                "unstable_features": { "org.matrix.simplified_msc3575": true }
            })))
            .mount(server.server())
            .await;
        server.mock_upload_keys().ok().mount().await;
        Mock::given(method("GET"))
            .and(path_regex(r"/state/m\.room\.encryption"))
            .respond_with(ResponseTemplate::new(500))
            .mount(server.server())
            .await;
        let stored = Arc::new(Mutex::new(None));
        Mock::given(path_regex(r"/account_data/in\.synara\.room_folders$"))
            .respond_with(FoldersAccountData(Arc::clone(&stored)))
            .mount(server.server())
            .await;
        mount_room_list_response(&server, "1", "Room A").await;
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(serde_json::json!({
                        "pos": "idle", "lists": {}, "rooms": {}, "extensions": {}
                    }))
                    .set_delay(Duration::from_millis(100)),
            )
            .mount(server.server())
            .await;

        let owner = Arc::new(
            build_sync_service(&client, 4, SyncServiceConfig::default())
                .await
                .expect("sync service"),
        );
        let signals = Arc::new(Mutex::new(0usize));
        let sink = Arc::clone(&signals);
        let _live =
            NativeRoomListOwner::start(&owner, Arc::new(move |_| *sink.lock().unwrap() += 1));
        owner.start().await.expect("sync starts");
        let wait_for_signal_after = |seen: usize| {
            let signals = Arc::clone(&signals);
            async move {
                tokio::time::timeout(Duration::from_secs(5), async {
                    while *signals.lock().unwrap() <= seen {
                        tokio::time::sleep(Duration::from_millis(20)).await;
                    }
                })
                .await
                .is_ok()
            }
        };
        assert!(wait_for_signal_after(0).await, "the joined room is listed");
        tokio::time::timeout(Duration::from_secs(5), async {
            while client
                .get_room(<&RoomId>::try_from(ROOM).unwrap())
                .is_none()
            {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("the client knows the joined room");
        assert_eq!(folder_view(&owner).await, (None, vec![]));

        // A local write shows in the very next snapshot and wakes the list,
        // without waiting for its sync echo.
        let seen = *signals.lock().unwrap();
        let created = owner
            .room_folders()
            .create(&client, 4, "Work", Some(ROOM))
            .await
            .expect("create a folder holding the room");
        let filed = (
            Some(created.folder_id.clone()),
            vec![("Work".to_owned(), vec![ROOM.to_owned()])],
        );
        assert_eq!(folder_view(&owner).await, filed);
        assert!(
            wait_for_signal_after(seen).await,
            "a local folder write wakes the room list"
        );
        let written = stored
            .lock()
            .unwrap()
            .clone()
            .expect("the folders were PUT");
        assert_eq!(written["folders"][0]["rooms"], serde_json::json!([ROOM]));

        // A delayed sync of the pre-write state must not flip it back.
        deliver_folders(
            &server,
            "2",
            serde_json::json!({ "version": 1, "folders": [] }),
        )
        .await;
        assert_eq!(folder_view(&owner).await, filed);

        // The echo of the write acknowledges it.
        deliver_folders(&server, "3", written).await;
        assert_eq!(folder_view(&owner).await, filed);

        // Another device renames the folder and unfiles the room.
        let seen = *signals.lock().unwrap();
        deliver_folders(
            &server,
            "4",
            serde_json::json!({
                "version": 1,
                "folders": [{ "id": created.folder_id, "name": "Elsewhere", "rooms": [] }]
            }),
        )
        .await;
        assert!(
            wait_for_signal_after(seen).await,
            "a synced folder change wakes the room list"
        );
        assert_eq!(
            folder_view(&owner).await,
            (None, vec![("Elsewhere".to_owned(), vec![])])
        );
        // Folders apply on top of cached rows: a cached build still matches
        // a full projection.
        let cached = build_snapshot(&owner, SnapshotCacheUse::Reuse)
            .await
            .expect("cached snapshot");
        let full = build_snapshot(&owner, SnapshotCacheUse::Bypass)
            .await
            .expect("full snapshot");
        assert_eq!(cached, full);
        owner.stop().await.expect("sync stops");
    }
}

/// Room-list cost and projection rules against a mock homeserver: login
/// requests, subscription scope, loading state, badge sources and previews.
#[cfg(test)]
mod room_list_cost_tests {
    use super::*;
    use crate::app::client_builder::apply_event_cache_policy;
    use crate::app::sync::{build_sync_service, SyncServiceConfig, ROOM_LIST_TIMELINE_LIMIT};
    use matrix_sdk::ruma::{event_id, room_id, user_id};
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use matrix_sdk_test::{event_factory::EventFactory, JoinedRoomBuilder, BOB};
    use serde_json::json;
    use wiremock::matchers::{body_partial_json, method, path, path_regex};
    use wiremock::{Mock, ResponseTemplate};

    const SLIDING_SYNC: &str = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync";
    const JOINED: usize = 30;
    const OWN: &str = "@example:localhost";
    const INVITE: &str = "!b5-invite:example.org";

    fn joined_room_id(index: usize) -> String {
        format!("!b5-room-{index:02}:example.org")
    }

    /// A fresh login on a busy account: each room's window holds only a
    /// reaction (nothing to preview, no read-receipt target) and is limited,
    /// so the SDK back-paginates every room. Bump stamps rise
    /// with the index, so the SDK lists the highest index first.
    fn many_rooms_response() -> serde_json::Value {
        let mut rooms = serde_json::Map::new();
        for index in 0..JOINED {
            rooms.insert(
                joined_room_id(index),
                json!({
                    "initial": true,
                    "name": format!("Room {index:02}"),
                    "bump_stamp": index + 1,
                    "limited": true,
                    "prev_batch": format!("prev-{index}"),
                    "required_state": [{
                        "type": "m.room.create",
                        "state_key": "",
                        "event_id": format!("$create-{index}"),
                        "sender": "@bob:example.org",
                        "origin_server_ts": 1,
                        "content": { "room_version": "11" }
                    }],
                    "timeline": [{
                        "type": "m.reaction",
                        "event_id": format!("$reaction-{index}"),
                        "sender": "@bob:example.org",
                        "origin_server_ts": 1_000 + index,
                        "content": { "m.relates_to": {
                            "rel_type": "m.annotation",
                            "event_id": format!("$gone-{index}"),
                            "key": "+1"
                        } }
                    }]
                }),
            );
        }
        rooms.insert(
            INVITE.to_owned(),
            json!({
                "initial": true,
                "name": "Launch Party",
                "bump_stamp": 1_000,
                "invite_state": [{
                    "type": "m.room.member",
                    "state_key": OWN,
                    "sender": "@eve:example.org",
                    "content": { "membership": "invite" }
                }, {
                    "type": "m.room.name",
                    "state_key": "",
                    "sender": "@eve:example.org",
                    "content": { "name": "Launch Party" }
                }]
            }),
        );
        json!({
            "pos": "1",
            "lists": { "all_rooms": { "count": JOINED + 1 } },
            "rooms": rooms,
            "extensions": {}
        })
    }

    async fn mount_homeserver(server: &MatrixMockServer) {
        Mock::given(method("GET"))
            .and(path("/_matrix/client/versions"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "versions": ["v1.12"],
                "unstable_features": { "org.matrix.simplified_msc3575": true }
            })))
            .mount(server.server())
            .await;
        server.mock_upload_keys().ok().mount().await;
        Mock::given(method("GET"))
            .and(path_regex(r"/state/m\.room\.encryption"))
            .respond_with(ResponseTemplate::new(404).set_body_json(json!({
                "errcode": "M_NOT_FOUND", "error": "not found"
            })))
            .mount(server.server())
            .await;
        Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/notifications"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "notifications": [] })))
            .mount(server.server())
            .await;
        Mock::given(method("GET"))
            .and(path_regex(r"/rooms/[^/]+/messages$"))
            .respond_with(
                ResponseTemplate::new(200).set_body_json(json!({ "chunk": [], "start": "t0" })),
            )
            .mount(server.server())
            .await;
    }

    async fn sliding_sync_bodies(server: &MatrixMockServer) -> Vec<serde_json::Value> {
        server
            .server()
            .received_requests()
            .await
            .unwrap_or_default()
            .iter()
            .filter(|request| request.url.path() == SLIDING_SYNC)
            .filter_map(|request| request.body_json::<serde_json::Value>().ok())
            .filter(|body| body.get("conn_id").and_then(|id| id.as_str()) == Some("room-list"))
            .collect()
    }

    fn subscribed_ids(body: &serde_json::Value) -> HashSet<String> {
        body.get("room_subscriptions")
            .and_then(|subscriptions| subscriptions.as_object())
            .map(|subscriptions| subscriptions.keys().cloned().collect())
            .unwrap_or_default()
    }

    async fn messages_requests(server: &MatrixMockServer) -> Vec<String> {
        server
            .server()
            .received_requests()
            .await
            .unwrap_or_default()
            .iter()
            .filter(|request| request.url.path().ends_with("/messages"))
            .map(|request| request.url.path().to_owned())
            .collect()
    }

    #[tokio::test]
    async fn login_on_many_rooms_bounds_history_requests_and_subscribes_only_recent_rooms() {
        let server = MatrixMockServer::new().await;
        let client = server
            .client_builder()
            .on_builder(apply_event_cache_policy)
            .build()
            .await;
        // Session start subscribes the event cache before the first sync
        // (`NativeTimelineOwner::new`), which is what arms the SDK backfill.
        client.event_cache().subscribe().unwrap();
        mount_homeserver(&server).await;
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .and(body_partial_json(json!({"conn_id": "room-list"})))
            .respond_with(ResponseTemplate::new(200).set_body_json(many_rooms_response()))
            .up_to_n_times(1)
            .with_priority(1)
            .mount(server.server())
            .await;
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({
                        "pos": "idle", "lists": {}, "rooms": {}, "extensions": {}
                    }))
                    .set_delay(Duration::from_millis(100)),
            )
            .mount(server.server())
            .await;

        let owner = Arc::new(
            build_sync_service(&client, 9, SyncServiceConfig::default())
                .await
                .expect("sync service"),
        );
        // Not synced yet: an empty list must read as loading, not "no rooms".
        let before = snapshot_from_sync_owner(&owner).await.expect("snapshot");
        assert_eq!(before.loading, NativeRoomListLoading::NotLoaded);
        assert!(before.rooms.is_empty());

        let live = NativeRoomListOwner::start(&owner, Arc::new(|_| {}));
        owner.start().await.expect("sync starts");
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                let bodies = sliding_sync_bodies(&server).await;
                if bodies.iter().any(|body| !subscribed_ids(body).is_empty()) {
                    return;
                }
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("the owner subscribes the recent rooms once the list has loaded");
        // Room for any background backfill to have started.
        tokio::time::sleep(Duration::from_millis(1500)).await;

        // The SDK looks for a previewable event and for the read receipt in
        // each room: at most two background requests a room on this server,
        // whose history is empty.
        let messages = messages_requests(&server).await;
        assert!(
            messages.len() <= 2 * (JOINED + 1),
            "background back-pagination at sign-in stays bounded, saw {} requests",
            messages.len()
        );

        let bodies = sliding_sync_bodies(&server).await;
        assert_eq!(
            bodies[0]["lists"]["all_rooms"]["timeline_limit"],
            json!(ROOM_LIST_TIMELINE_LIMIT),
            "the room list asks for a preview window per room"
        );
        assert!(
            subscribed_ids(&bodies[0]).is_empty(),
            "nothing is subscribed before the list has loaded"
        );
        assert!(bodies
            .iter()
            .all(|body| subscribed_ids(body).len() <= ROOM_LIST_RECENT_SUBSCRIPTIONS));
        let subscribed = subscribed_ids(bodies.last().unwrap());
        let expected: HashSet<String> = (JOINED - ROOM_LIST_RECENT_SUBSCRIPTIONS..JOINED)
            .map(joined_room_id)
            .collect();
        assert_eq!(
            subscribed, expected,
            "only the most recent rooms get a full subscription"
        );
        assert!(!subscribed.contains(INVITE));

        // One bounded highlight read once the first response settled (this
        // mock answers every 100 ms, so it waits out HIGHLIGHT_MAX_DEFER);
        // the rooms that arrived later are first appearances, not gaps.
        let highlight_reads = || async {
            server
                .server()
                .received_requests()
                .await
                .unwrap_or_default()
                .iter()
                .filter(|request| request.url.path() == "/_matrix/client/v3/notifications")
                .count()
        };
        tokio::time::timeout(Duration::from_secs(10), async {
            while highlight_reads().await == 0 {
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("a highlight read after the first response");
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert_eq!(highlight_reads().await, 1);

        let after = snapshot_from_sync_owner(&owner).await.expect("snapshot");
        assert!(matches!(
            after.loading,
            NativeRoomListLoading::Loaded { .. }
        ));
        assert_eq!(after.rooms.len(), JOINED);
        // Nothing changed since: the rows `after` left in the cache match a
        // full rebuild.
        let cached = build_snapshot(&owner, SnapshotCacheUse::Reuse)
            .await
            .expect("cached snapshot");
        let full = build_snapshot(&owner, SnapshotCacheUse::Bypass)
            .await
            .expect("full snapshot");
        assert_eq!(cached, after);
        assert_eq!(cached, full);
        assert_eq!(live.health().restarts(), 0);
        drop(live);
        owner.stop().await.expect("sync stops");
    }

    /// A catch-up whose window holds only edits of a message outside it: an
    /// agent streaming its reply while the app was suspended. Nothing in the
    /// window can be a preview. With automatic back-pagination off the row
    /// kept its old message, time and place until the room was opened.
    #[tokio::test]
    async fn a_catch_up_of_only_edits_updates_the_preview() {
        use matrix_sdk::ruma::events::room::message::RoomMessageEventContentWithoutRelation;

        let server = MatrixMockServer::new().await;
        let client = server
            .client_builder()
            .on_builder(apply_event_cache_policy)
            .build()
            .await;
        client.event_cache().subscribe().unwrap();
        let room_id = room_id!("!b5-agent:example.org");
        // Mounted before the catch-all in `mount_homeserver`: the page before
        // the window holds the message the edits belong to.
        Mock::given(method("GET"))
            .and(path_regex(r"/rooms/!b5-agent:example\.org/messages$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "start": "prev-agent",
                "chunk": [{
                    "type": "m.room.message",
                    "event_id": "$reply",
                    "room_id": room_id,
                    "sender": "@bob:example.org",
                    "origin_server_ts": 2_000,
                    "content": { "msgtype": "m.text", "body": "Steer queued into current run" }
                }]
            })))
            .with_priority(1)
            .mount(server.server())
            .await;
        mount_homeserver(&server).await;

        let f = EventFactory::new()
            .room(room_id)
            .sender(user_id!("@bob:example.org"));
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(room_id).add_timeline_event(
                    f.text_msg("Password stays as-is")
                        .event_id(event_id!("$old"))
                        .server_ts(1_000),
                ),
            )
            .await;
        client
            .latest_events()
            .await
            .listen_to_room(room_id)
            .await
            .expect("listen to the latest event");
        let room = client.get_room(room_id).expect("room");
        let settings = client.notification_settings().await;
        let row = || async { project_room(&room, &settings, &ServerHighlights::default()).await };
        let wait_for_activity = |ts: u64| {
            let row = &row;
            async move {
                tokio::time::timeout(Duration::from_secs(5), async {
                    while row().await.last_activity_ts != Some(ts) {
                        tokio::time::sleep(Duration::from_millis(20)).await;
                    }
                })
                .await
                .unwrap_or_else(|_| panic!("the row never reached activity {ts}"));
            }
        };
        wait_for_activity(1_000).await;

        let mut catch_up = JoinedRoomBuilder::new(room_id)
            .set_timeline_limited()
            .set_timeline_prev_batch("prev-agent");
        for step in 0..ROOM_LIST_TIMELINE_LIMIT as u64 {
            let edit_id = matrix_sdk::ruma::OwnedEventId::try_from(format!("$edit-{step}"))
                .expect("event id");
            catch_up = catch_up.add_timeline_event(
                f.text_msg(format!("* streamed {step}"))
                    .edit(
                        event_id!("$reply"),
                        RoomMessageEventContentWithoutRelation::text_plain(format!(
                            "streamed {step}"
                        )),
                    )
                    .event_id(&edit_id)
                    .server_ts(2_001 + step),
            );
        }
        server.sync_room(&client, catch_up).await;

        // The SDK loads the page before the window; with the original
        // message loaded, its newest edit is the latest event.
        wait_for_activity(2_000 + ROOM_LIST_TIMELINE_LIMIT as u64).await;
        let fresh = row().await;
        assert!(
            fresh
                .last_message_preview
                .as_deref()
                .is_some_and(|preview| !preview.contains("Password stays")),
            "the preview follows the newer message, got {:?}",
            fresh.last_message_preview
        );
        tokio::time::sleep(Duration::from_millis(500)).await;
        let requests = messages_requests(&server).await.len();
        assert!(
            (1..=3).contains(&requests),
            "one bounded history read finds the edited message, saw {requests}"
        );
    }

    #[tokio::test]
    async fn encrypted_badges_ignore_server_counted_reactions() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        client.event_cache().subscribe().unwrap();
        mount_homeserver(&server).await;
        let encrypted = room_id!("!b5-encrypted:example.org");
        let plain = room_id!("!b5-plain:example.org");
        for (room_id, is_encrypted) in [(encrypted, true), (plain, false)] {
            let f = EventFactory::new().room(room_id).sender(*BOB);
            let mut builder = JoinedRoomBuilder::new(room_id)
                .add_timeline_event(f.text_msg("read already").event_id(event_id!("$read")))
                .add_timeline_event(f.reaction(event_id!("$read"), "+1"))
                .add_timeline_event(f.reaction(event_id!("$read"), "!"))
                .add_timeline_event(f.reaction(event_id!("$read"), "?"))
                .add_receipt(
                    f.read_receipts()
                        .add(
                            event_id!("$read"),
                            user_id!("@example:localhost"),
                            matrix_sdk::ruma::events::receipt::ReceiptType::Read,
                            matrix_sdk::ruma::events::receipt::ReceiptThread::Unthreaded,
                        )
                        .into_event(),
                )
                .set_unread_notifications_count(json!({
                    "notification_count": 3,
                    "highlight_count": 0
                }));
            if is_encrypted {
                builder = builder.add_state_event(f.room_encryption());
            }
            server.sync_room(&client, builder).await;
        }
        let settings = client.notification_settings().await;
        let encrypted_row = project_room(
            &client.get_room(encrypted).unwrap(),
            &settings,
            &ServerHighlights::default(),
        )
        .await;
        let plain_row = project_room(
            &client.get_room(plain).unwrap(),
            &settings,
            &ServerHighlights::default(),
        )
        .await;
        assert_eq!(
            encrypted_row.encryption_status,
            RoomEncryptionStatus::Encrypted
        );
        // The server counted three encrypted reactions; the client saw none
        // worth a badge.
        assert_eq!(encrypted_row.unread_count, 0);
        assert_eq!(encrypted_row.highlight_count, 0);
        // An unencrypted room keeps the server's count.
        assert_eq!(plain_row.unread_count, 3);
    }

    #[tokio::test]
    async fn own_join_previews_as_you_unless_newer_events_are_undecryptable() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        client.event_cache().subscribe().unwrap();
        mount_homeserver(&server).await;
        let own = user_id!("@example:localhost");
        let joined_only = room_id!("!b5-joined-only:example.org");
        let locked = room_id!("!b5-locked:example.org");
        for room_id in [joined_only, locked] {
            let f = EventFactory::new().room(room_id);
            let mut builder = JoinedRoomBuilder::new(room_id)
                .add_state_event(f.room_encryption().sender(*BOB))
                .add_timeline_event(f.member(own).display_name("Ada Lovelace"));
            if room_id == locked {
                builder = builder.add_timeline_event(
                    f.encrypted("ciphertext", "sender-key", "DEVICE", "missing-session")
                        .sender(*BOB),
                );
            }
            server.sync_room(&client, builder).await;
            client
                .latest_events()
                .await
                .listen_to_room(room_id)
                .await
                .expect("listen to the latest event");
        }
        let settings = client.notification_settings().await;
        let preview_of = |room_id| {
            let client = client.clone();
            let settings = &settings;
            async move {
                tokio::time::timeout(Duration::from_secs(5), async {
                    loop {
                        let row = project_room(
                            &client.get_room(room_id).unwrap(),
                            settings,
                            &ServerHighlights::default(),
                        )
                        .await;
                        if let Some(preview) = row.last_message_preview {
                            return preview;
                        }
                        tokio::time::sleep(Duration::from_millis(20)).await;
                    }
                })
                .await
                .expect("a preview")
            }
        };
        assert_eq!(preview_of(joined_only).await, "You joined");
        assert_eq!(preview_of(locked).await, ENCRYPTED_MESSAGE_PREVIEW);
    }

    fn highlight_notification(
        room_id: &str,
        event_id: &str,
        ts: u64,
        read: bool,
    ) -> serde_json::Value {
        json!({
            "actions": ["notify", { "set_tweak": "highlight" }],
            "read": read,
            "room_id": room_id,
            "ts": ts,
            "event": {
                "type": "m.room.message",
                "event_id": event_id,
                "sender": "@bob:example.org",
                "origin_server_ts": ts,
                "content": { "msgtype": "m.text", "body": "Ada, look" }
            }
        })
    }

    #[tokio::test]
    async fn server_highlight_read_is_bounded_to_two_pages() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        // A server that always has another full page.
        let page: Vec<serde_json::Value> = (0..crate::app::room_list::HIGHLIGHT_PAGE_LIMIT)
            .map(|index| {
                highlight_notification("!b5-page:example.org", &format!("$page-{index}"), 10, false)
            })
            .collect();
        Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/notifications"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "next_token": "more",
                "notifications": page
            })))
            .mount(server.server())
            .await;
        let by_room = crate::app::room_list::fetch_server_highlights(&client)
            .await
            .expect("highlights");
        let requests: Vec<String> = server
            .server()
            .received_requests()
            .await
            .unwrap_or_default()
            .iter()
            .filter(|request| request.url.path() == "/_matrix/client/v3/notifications")
            .map(|request| request.url.query().unwrap_or_default().to_owned())
            .collect();
        assert_eq!(requests.len(), crate::app::room_list::HIGHLIGHT_MAX_PAGES);
        assert!(requests
            .iter()
            .all(|query| query.contains("only=highlight")));
        assert!(requests[1].contains("from=more"));
        assert_eq!(
            by_room.values().map(Vec::len).sum::<usize>(),
            2 * crate::app::room_list::HIGHLIGHT_PAGE_LIMIT as usize
        );
    }

    #[tokio::test]
    async fn a_short_highlight_page_is_the_last_one() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        // Synapse sends a next_token with every non-empty page.
        Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/notifications"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "next_token": "38",
                "notifications": [highlight_notification("!b5-short:example.org", "$short", 10, false)]
            })))
            .mount(server.server())
            .await;
        let by_room = crate::app::room_list::fetch_server_highlights(&client)
            .await
            .expect("highlights");
        let requests = server
            .server()
            .received_requests()
            .await
            .unwrap_or_default()
            .iter()
            .filter(|request| request.url.path() == "/_matrix/client/v3/notifications")
            .count();
        assert_eq!(requests, 1);
        assert_eq!(by_room.values().map(Vec::len).sum::<usize>(), 1);
    }

    #[tokio::test]
    async fn server_highlights_raise_mentions_until_the_room_is_read() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        client.event_cache().subscribe().unwrap();
        mount_homeserver(&server).await;
        let room_id = room_id!("!b5-old-mention:example.org");
        let f = EventFactory::new().room(room_id).sender(*BOB);
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(room_id).add_timeline_event(
                    f.text_msg("newest, no mention").event_id(event_id!("$new")),
                ),
            )
            .await;
        let room = client.get_room(room_id).unwrap();
        let settings = client.notification_settings().await;
        let highlights = ServerHighlights::default();
        highlights.replace(std::collections::HashMap::from([(
            room_id.to_owned(),
            vec![
                // Older than the synced window, unread on the server.
                crate::app::room_list::HighlightRecord {
                    event_ts: 10,
                    read: false,
                },
                // The server already saw a receipt past this one.
                crate::app::room_list::HighlightRecord {
                    event_ts: 20,
                    read: true,
                },
            ],
        )]));
        let row = project_room(&room, &settings, &highlights).await;
        assert_eq!(row.highlight_count, 1, "the client window held no mention");
        assert!(row.unread_count >= 1);

        // Reading the room here sends a receipt; its timestamp is newer than
        // the old highlight, so the badge clears without another server read.
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(room_id).add_receipt(
                    f.read_receipts()
                        .add_with_timestamp(
                            event_id!("$new"),
                            user_id!("@example:localhost"),
                            matrix_sdk::ruma::events::receipt::ReceiptType::ReadPrivate,
                            matrix_sdk::ruma::events::receipt::ReceiptThread::Unthreaded,
                            Some(matrix_sdk::ruma::MilliSecondsSinceUnixEpoch(
                                matrix_sdk::ruma::UInt::from(1_000u32),
                            )),
                        )
                        .into_event(),
                ),
            )
            .await;
        let read = project_room(&room, &settings, &highlights).await;
        assert_eq!(read.highlight_count, 0);
    }

    #[tokio::test]
    async fn agent_rooms_are_listed_agents_or_agent_content() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        client.event_cache().subscribe().unwrap();
        mount_homeserver(&server).await;
        let hermes = user_id!("@hermes:example.org");
        let with_agent = room_id!("!b5-with-agent:example.org");
        let approval = room_id!("!b5-approval:example.org");
        let plain = room_id!("!b5-plain-chat:example.org");
        let f = EventFactory::new().room(with_agent);
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(with_agent)
                    .add_state_event(f.member(hermes))
                    .add_timeline_event(f.text_msg("hello").sender(hermes)),
            )
            .await;
        let f = EventFactory::new().room(approval).sender(*BOB);
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(approval).add_timeline_event(f.text_msg(
                    "⚠️ **Dangerous command requires approval**\n\n```\nrm -rf dist/\n```",
                )),
            )
            .await;
        let f = EventFactory::new().room(plain).sender(*BOB);
        server
            .sync_room(
                &client,
                JoinedRoomBuilder::new(plain).add_timeline_event(f.text_msg("lunch?")),
            )
            .await;
        for room_id in [with_agent, approval, plain] {
            client
                .latest_events()
                .await
                .listen_to_room(room_id)
                .await
                .expect("listen to the latest event");
        }
        let agents = vec![hermes.to_owned()];
        let room = |room_id| client.get_room(room_id).unwrap();
        tokio::time::timeout(Duration::from_secs(5), async {
            while !latest_event_is_agent_content(&room(approval)) {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("the approval prompt becomes the latest event");

        assert!(room_is_agent_room(&room(with_agent), &agents).await);
        assert!(
            !room_is_agent_room(&room(with_agent), &[]).await,
            "without a list, membership alone does not make an agent room"
        );
        assert!(
            room_is_agent_room(&room(approval), &[]).await,
            "an approval prompt marks the room even without a list"
        );
        assert!(!room_is_agent_room(&room(plain), &agents).await);
    }
}

/// The space graph the room list keeps, against a fresh read of it, while
/// spaces gain and lose children and rooms join and leave.
#[cfg(test)]
mod space_graph_reuse_tests {
    use super::*;
    use crate::app::spaces::{snapshot_space_parents, SPACE_PARENT_READS};
    use crate::app::sync::{build_sync_service, SyncServiceConfig};
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use serde_json::json;
    use std::sync::Mutex;
    use wiremock::matchers::{body_partial_json, method, path, path_regex};
    use wiremock::{Mock, ResponseTemplate};

    const SLIDING_SYNC: &str = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync";
    const OWN: &str = "@example:localhost";
    const SPACE: &str = "!graph-space:example.org";
    const ROOM_A: &str = "!graph-a:example.org";
    const ROOM_B: &str = "!graph-b:example.org";
    const ROOM_C: &str = "!graph-c:example.org";

    fn state(event_type: &str, state_key: &str, content: serde_json::Value) -> serde_json::Value {
        json!({
            "type": event_type,
            "state_key": state_key,
            "event_id": format!("${}-{}-{}", event_type, state_key.len(), content.to_string().len()),
            "sender": "@bob:example.org",
            "origin_server_ts": 1,
            "content": content
        })
    }

    fn create(space: bool) -> serde_json::Value {
        let content = if space {
            json!({ "room_version": "11", "type": "m.space" })
        } else {
            json!({ "room_version": "11" })
        };
        state("m.room.create", "", content)
    }

    fn child(room_id: &str, listed: bool) -> serde_json::Value {
        let content = if listed {
            json!({ "via": ["example.org"] })
        } else {
            json!({})
        };
        state("m.space.child", room_id, content)
    }

    fn room(name: &str, required_state: Vec<serde_json::Value>) -> serde_json::Value {
        json!({
            "initial": true,
            "name": name,
            "bump_stamp": 1,
            "required_state": required_state,
            "timeline": []
        })
    }

    async fn mount_homeserver(server: &MatrixMockServer) {
        Mock::given(method("GET"))
            .and(path("/_matrix/client/versions"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "versions": ["v1.12"],
                "unstable_features": { "org.matrix.simplified_msc3575": true }
            })))
            .mount(server.server())
            .await;
        server.mock_upload_keys().ok().mount().await;
        Mock::given(method("GET"))
            .and(path_regex(r"/state/m\.room\.encryption"))
            .respond_with(ResponseTemplate::new(404).set_body_json(json!({
                "errcode": "M_NOT_FOUND", "error": "not found"
            })))
            .mount(server.server())
            .await;
        Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/notifications"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "notifications": [] })))
            .mount(server.server())
            .await;
        Mock::given(method("GET"))
            .and(path_regex(r"/rooms/[^/]+/messages$"))
            .respond_with(
                ResponseTemplate::new(200).set_body_json(json!({ "chunk": [], "start": "t0" })),
            )
            .mount(server.server())
            .await;
    }

    /// Answer the room list's next request with `rooms`, once.
    async fn mount_rooms(
        server: &MatrixMockServer,
        pos: &str,
        count: usize,
        rooms: serde_json::Value,
    ) {
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .and(body_partial_json(json!({"conn_id": "room-list"})))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "pos": pos,
                "lists": { "all_rooms": { "count": count } },
                "rooms": rooms,
                "extensions": {}
            })))
            .up_to_n_times(1)
            .with_priority(1)
            .mount(server.server())
            .await;
    }

    type Entries = Vec<(String, Vec<String>)>;

    fn view(entries: Vec<NativeSpaceParentEntry>) -> Entries {
        entries
            .into_iter()
            .map(|entry| (entry.room_id, entry.parent_ids))
            .collect()
    }

    fn reads() -> usize {
        SPACE_PARENT_READS.with(|reads| reads.get())
    }

    #[tokio::test]
    async fn the_room_lists_space_graph_matches_a_fresh_read_through_changes() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        mount_homeserver(&server).await;
        mount_rooms(
            &server,
            "1",
            3,
            json!({
                SPACE: room("Space", vec![create(true), child(ROOM_A, true)]),
                ROOM_A: room("A", vec![create(false)]),
                ROOM_B: room("B", vec![create(false)]),
            }),
        )
        .await;
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({
                        "pos": "idle", "lists": {}, "rooms": {}, "extensions": {}
                    }))
                    .set_delay(Duration::from_millis(100)),
            )
            .mount(server.server())
            .await;

        let owner = Arc::new(
            build_sync_service(&client, 7, SyncServiceConfig::default())
                .await
                .expect("sync service"),
        );
        // No owner task yet: the cache is not trusted, the caller reads.
        assert!(space_parents_from_sync_owner(&owner).await.is_none());

        let signals = Arc::new(Mutex::new(0usize));
        let sink = Arc::clone(&signals);
        let live =
            NativeRoomListOwner::start(&owner, Arc::new(move |_| *sink.lock().unwrap() += 1));
        owner.start().await.expect("sync starts");
        let emitted = || *signals.lock().unwrap();
        // The owner has seen everything up to a wake once it has emitted for it.
        let wait_for_emit = |after: usize| {
            let signals = Arc::clone(&signals);
            async move {
                tokio::time::timeout(Duration::from_secs(5), async {
                    while *signals.lock().unwrap() <= after {
                        tokio::time::sleep(Duration::from_millis(20)).await;
                    }
                })
                .await
                .expect("the owner wakes for the change");
                // Let a second wake of the same response join the first.
                tokio::time::sleep(ROOM_LIST_UPDATE_DEBOUNCE * 2).await;
            }
        };
        let deliver = |pos: &'static str, count: usize, rooms: serde_json::Value| {
            let server = &server;
            let wait_for_emit = &wait_for_emit;
            let before = emitted();
            async move {
                mount_rooms(server, pos, count, rooms).await;
                wait_for_emit(before).await;
            }
        };
        // What the command returned before (a read) and returns now (the
        // room list's graph), and how many reads the second one cost.
        let compare = || {
            let owner = Arc::clone(&owner);
            let client = client.clone();
            async move {
                let fresh = view(
                    snapshot_space_parents(&client, 0)
                        .await
                        .expect("fresh graph")
                        .entries,
                );
                let first = view(
                    space_parents_from_sync_owner(&owner)
                        .await
                        .expect("the tracked room list has the graph"),
                );
                let before = reads();
                let second = view(
                    space_parents_from_sync_owner(&owner)
                        .await
                        .expect("the tracked room list has the graph"),
                );
                assert_eq!(first, fresh, "the room list graph matches a fresh read");
                assert_eq!(second, fresh, "and still does when nothing changed");
                assert_eq!(reads(), before, "an unchanged graph is not read again");
                fresh
            }
        };

        wait_for_emit(0).await;
        let initial = compare().await;
        assert_eq!(initial, vec![(ROOM_A.to_owned(), vec![SPACE.to_owned()])]);

        // The space lists another room.
        deliver(
            "2",
            3,
            json!({ SPACE: { "required_state": [child(ROOM_B, true)], "timeline": [] } }),
        )
        .await;
        let two_children = compare().await;
        assert_eq!(
            two_children,
            vec![
                (ROOM_A.to_owned(), vec![SPACE.to_owned()]),
                (ROOM_B.to_owned(), vec![SPACE.to_owned()]),
            ]
        );

        // The space drops its first child (an emptied `m.space.child`).
        deliver(
            "3",
            3,
            json!({ SPACE: { "required_state": [child(ROOM_A, false)], "timeline": [] } }),
        )
        .await;
        assert_eq!(
            compare().await,
            vec![(ROOM_B.to_owned(), vec![SPACE.to_owned()])]
        );

        // A room is joined that the space already lists.
        deliver(
            "4",
            4,
            json!({
                SPACE: { "required_state": [child(ROOM_C, true)], "timeline": [] },
                ROOM_C: room("C", vec![create(false)]),
            }),
        )
        .await;
        assert_eq!(
            compare().await,
            vec![
                (ROOM_B.to_owned(), vec![SPACE.to_owned()]),
                (ROOM_C.to_owned(), vec![SPACE.to_owned()]),
            ]
        );

        // A listed room is left. The space still names it, so the graph
        // keeps the edge, as a fresh read does.
        let leave = |room_id: &str| {
            json!({ room_id: {
                "required_state": [state("m.room.member", OWN, json!({ "membership": "leave" }))],
                "timeline": []
            } })
        };
        deliver("5", 3, leave(ROOM_B)).await;
        let left = |room_id: &str| {
            let room_id = matrix_sdk::ruma::RoomId::parse(room_id).expect("room id");
            client.get_room(&room_id).map(|room| room.state()) == Some(matrix_sdk::RoomState::Left)
        };
        assert!(left(ROOM_B), "the room is left");
        assert_eq!(
            compare().await,
            vec![
                (ROOM_B.to_owned(), vec![SPACE.to_owned()]),
                (ROOM_C.to_owned(), vec![SPACE.to_owned()]),
            ]
        );

        // The space itself is left: its rooms have no parent any more.
        deliver("6", 2, leave(SPACE)).await;
        assert!(left(SPACE), "the space is left");
        assert_eq!(compare().await, Entries::new());

        assert_eq!(live.health().restarts(), 0);
        drop(live);
        owner.stop().await.expect("sync stops");
    }
    /// What one room-list wake costs for the space-parents command: a read
    /// of the graph (before) against the room list's cached graph (after).
    /// Not a pass/fail test; run it for the numbers with
    /// `cargo test -p synara-core --lib space_parents_cost -- --ignored --nocapture`.
    #[tokio::test]
    #[ignore = "prints timings"]
    async fn space_parents_cost_per_wake() {
        const SPACES: usize = 8;
        const CHILDREN: usize = 7;
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        mount_homeserver(&server).await;
        let mut rooms = serde_json::Map::new();
        for space in 0..SPACES {
            let mut space_state = vec![create(true)];
            for index in 0..CHILDREN {
                let child_id = format!("!cost-{space}-{index}:example.org");
                space_state.push(child(&child_id, true));
                rooms.insert(
                    child_id,
                    room(&format!("Room {space}-{index}"), vec![create(false)]),
                );
            }
            rooms.insert(
                format!("!cost-space-{space}:example.org"),
                room(&format!("Space {space}"), space_state),
            );
        }
        let count = rooms.len();
        mount_rooms(&server, "1", count, serde_json::Value::Object(rooms)).await;
        Mock::given(method("POST"))
            .and(path(SLIDING_SYNC))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({
                        "pos": "idle", "lists": {}, "rooms": {}, "extensions": {}
                    }))
                    .set_delay(Duration::from_millis(100)),
            )
            .mount(server.server())
            .await;
        let owner = Arc::new(
            build_sync_service(&client, 7, SyncServiceConfig::default())
                .await
                .expect("sync service"),
        );
        let live = NativeRoomListOwner::start(&owner, Arc::new(|_| {}));
        owner.start().await.expect("sync starts");
        tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                let listed = space_parents_from_sync_owner(&owner).await;
                if listed.is_some_and(|entries| entries.len() == SPACES * CHILDREN) {
                    return;
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("the rooms are listed");
        tokio::time::sleep(Duration::from_millis(500)).await;

        const ROUNDS: u32 = 200;
        let started = std::time::Instant::now();
        for _ in 0..ROUNDS {
            snapshot_space_parents(&client, 0).await.expect("graph");
        }
        let read = started.elapsed() / ROUNDS;
        let started = std::time::Instant::now();
        for _ in 0..ROUNDS {
            space_parents_from_sync_owner(&owner).await.expect("graph");
        }
        let reused = started.elapsed() / ROUNDS;
        println!(
            "space parents, {count} rooms ({SPACES} spaces): read {read:?} per wake, \
             from the room list {reused:?} per wake"
        );
        drop(live);
        owner.stop().await.expect("sync stops");
    }
}
