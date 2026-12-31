//! Recover remote `m.reaction` annotation event ids for native projection.
//!
//! 0.19 `ReactionInfo` exposes `send_state` only for our local echoes. Remote
//! reactions (`send_state: None`) omit the annotation id. The public recovery
//! order is: `EventSendState::Sent`, then in-memory room event cache, then
//! (viewer open / redact only) stored cache relations and `Room::relations`.
//! Timeline deltas never call `/relations`.

use std::collections::{HashMap, HashSet};

use matrix_sdk::{
    deserialized_responses::TimelineEvent,
    room::{IncludeRelations, RelationsOptions},
    ruma::{
        events::{
            relation::RelationType, AnySyncMessageLikeEvent, AnySyncTimelineEvent,
            TimelineEventType,
        },
        uint, EventId, OwnedEventId,
    },
    Room,
};
use matrix_sdk_ui::timeline::EventSendState;

use super::native::{NativeTimelineItem, NativeTimelineReaction};
use super::view::{TimelineReaction, TimelineReactionSender, TimelineViewDeltaOp, TimelineViewRow};

/// `(target_event_id, sender, folded key) → annotation event id`. The key is
/// stored through [`fold_reaction_key`], matching the merged reaction pills.
pub type AnnotationIdMap = HashMap<(String, String, String), String>;

/// One recovered `m.reaction` annotation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecoveredAnnotation {
    pub reaction_event_id: String,
    pub sender: String,
    pub target_event_id: String,
    pub key: String,
}

/// `key` without its presentation selectors, U+FE0F (variation selector
/// 16, emoji style) and U+FE0E (variation selector 15, text style).
///
/// Clients disagree on the selectors: "❤️" is sent as U+2764 U+FE0F by some
/// and as bare U+2764 by others (emojibase 18 dropped U+FE0F from 152
/// emoji), and inside a ZWJ sequence each part may or may not carry one.
/// U+FE0E can arrive too: a reaction key is free text, and system character
/// pickers and bridges emit text-style symbols such as U+2764 U+FE0E. The
/// selector only asks for a glyph style; our emoji font draws all three
/// spellings alike, so they are the same reaction to a reader. Grouping,
/// own-reaction lookup and annotation-id recovery compare keys in this
/// folded form. The key sent to the server is never rewritten.
///
/// Skin-tone modifiers and ZWJ are not presentation selectors and are kept:
/// "👍🏽" and "👍" stay different reactions.
pub fn fold_reaction_key(key: &str) -> std::borrow::Cow<'_, str> {
    if key.contains(is_presentation_selector) {
        std::borrow::Cow::Owned(
            key.chars()
                .filter(|ch| !is_presentation_selector(*ch))
                .collect(),
        )
    } else {
        std::borrow::Cow::Borrowed(key)
    }
}

fn is_presentation_selector(ch: char) -> bool {
    matches!(ch, '\u{FE0E}' | '\u{FE0F}')
}

/// Whether two reaction keys differ at most by presentation selectors.
pub fn same_reaction_key(left: &str, right: &str) -> bool {
    left == right || fold_reaction_key(left) == fold_reaction_key(right)
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn reaction_key_fold(key: String) -> String {
    fold_reaction_key(&key).into_owned()
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn reaction_key_same(left: String, right: String) -> bool {
    same_reaction_key(&left, &right)
}

/// How strongly a spelling asks for emoji presentation: one point per
/// U+FE0F, minus one per U+FE0E. The pill shows the highest-ranked spelling.
fn emoji_presentation_rank(key: &str) -> isize {
    key.chars()
        .map(|ch| match ch {
            '\u{FE0F}' => 1,
            '\u{FE0E}' => -1,
            _ => 0,
        })
        .sum()
}

/// Groups reaction keys that differ only by presentation selectors, in
/// first-seen order.
///
/// Each group is shown under its most emoji-qualified spelling (the one
/// carrying the most U+FE0F, and a bare key before a U+FE0E one), so the
/// pill does not depend on which variant arrived first.
pub fn group_reaction_keys<'a, V: 'a>(
    reactions: impl IntoIterator<Item = (&'a String, &'a V)>,
) -> Vec<(&'a str, Vec<&'a V>)> {
    let mut groups: Vec<(&'a str, Vec<&'a V>)> = Vec::new();
    let mut index_by_folded: HashMap<std::borrow::Cow<'a, str>, usize> = HashMap::new();
    for (key, value) in reactions {
        match index_by_folded.entry(fold_reaction_key(key)) {
            std::collections::hash_map::Entry::Occupied(slot) => {
                let group = &mut groups[*slot.get()];
                if emoji_presentation_rank(key) > emoji_presentation_rank(group.0) {
                    group.0 = key.as_str();
                }
                group.1.push(value);
            }
            std::collections::hash_map::Entry::Vacant(slot) => {
                slot.insert(groups.len());
                groups.push((key.as_str(), vec![value]));
            }
        }
    }
    groups
}

/// Every spelling of `requested` among this account's reaction keys.
///
/// A merged pill may show "❤️" while this account's reaction was sent as
/// "❤", or as both. Toggling the pill must remove each spelling that exists:
/// toggling only the requested one would add a second reaction, or leave the
/// pill "own" after the click.
pub fn own_reaction_key_spellings<'a>(
    own_keys: impl IntoIterator<Item = &'a str>,
    requested: &str,
) -> Vec<&'a str> {
    own_keys
        .into_iter()
        .filter(|key| same_reaction_key(key, requested))
        .collect()
}

/// One sender entry per user for a pill merged from several key spellings.
/// A user who sent both spellings is counted once; the entry that carries an
/// annotation id is kept so the reaction stays redactable.
pub fn merge_reaction_senders<T>(
    senders: Vec<T>,
    user_id: impl Fn(&T) -> &str,
    has_event_id: impl Fn(&T) -> bool,
) -> Vec<T> {
    let mut merged: Vec<T> = Vec::with_capacity(senders.len());
    for sender in senders {
        match merged
            .iter_mut()
            .find(|existing| user_id(existing) == user_id(&sender))
        {
            Some(existing) => {
                if !has_event_id(existing) && has_event_id(&sender) {
                    *existing = sender;
                }
            }
            None => merged.push(sender),
        }
    }
    merged
}

fn annotation_id_key(
    target_event_id: String,
    sender: String,
    key: &str,
) -> (String, String, String) {
    (target_event_id, sender, fold_reaction_key(key).into_owned())
}

/// Map 0.19 `ReactionInfo.send_state` onto a public annotation id.
///
/// Remote reactions (`None`) and unsent/failed local echoes stay `None`.
pub fn reaction_event_id_from_send_state(send_state: &Option<EventSendState>) -> Option<String> {
    match send_state {
        Some(EventSendState::Sent { event_id }) => Some(event_id.to_string()),
        _ => None,
    }
}

/// Parse a timeline/cache event as an `m.reaction` annotation.
///
/// Reads only the `type` field before a full deserialize: a cache scan
/// visits up to 2000 events and almost none of them are reactions.
pub fn annotation_from_timeline_event(event: &TimelineEvent) -> Option<RecoveredAnnotation> {
    if event
        .raw()
        .get_field::<String>("type")
        .ok()
        .flatten()
        .as_deref()
        != Some("m.reaction")
    {
        return None;
    }
    let reaction_event_id = event.event_id()?.to_string();
    let AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::Reaction(reaction)) =
        event.raw().deserialize().ok()?
    else {
        return None;
    };
    let original = reaction.as_original()?;
    Some(RecoveredAnnotation {
        reaction_event_id,
        sender: original.sender.to_string(),
        target_event_id: original.content.relates_to.event_id.to_string(),
        key: original.content.relates_to.key.clone(),
    })
}

/// Fill a missing sender id from a recovered map. Existing ids are kept.
pub fn fill_sender_event_id(
    target_event_id: &str,
    key: &str,
    user_id: &str,
    reaction_event_id: &mut Option<String>,
    recovered: &AnnotationIdMap,
) {
    if reaction_event_id.is_some() {
        return;
    }
    if let Some(id) = recovered.get(&annotation_id_key(
        target_event_id.to_owned(),
        user_id.to_owned(),
        key,
    )) {
        *reaction_event_id = Some(id.clone());
    }
}

pub fn fill_native_items_reaction_ids(
    items: &mut [NativeTimelineItem],
    recovered: &AnnotationIdMap,
) {
    for item in items {
        fill_native_reactions(&item.event_id, &mut item.reactions, recovered);
    }
}

pub fn fill_native_reactions(
    target_event_id: &str,
    reactions: &mut [NativeTimelineReaction],
    recovered: &AnnotationIdMap,
) {
    for reaction in reactions {
        for sender in &mut reaction.senders {
            fill_sender_event_id(
                target_event_id,
                &reaction.key,
                &sender.user_id,
                &mut sender.reaction_event_id,
                recovered,
            );
        }
    }
}

/// Annotation ids a view stream already knows, kept across its updates so
/// a re-projected row (an edit, a receipt move, an authority reset) is
/// filled without scanning the event cache again.
#[derive(Debug, Default)]
pub struct KnownAnnotationIds {
    ids: AnnotationIdMap,
}

impl KnownAnnotationIds {
    /// Bound on remembered ids; past it the map starts over and later rows
    /// fall back to one cache scan each.
    const MAX_ENTRIES: usize = 8_192;

    pub fn fill_ops(&self, ops: &mut [TimelineViewDeltaOp]) {
        fill_view_delta_ops_reaction_ids(ops, &self.ids);
    }

    pub fn fill_rows(&self, rows: &mut [TimelineViewRow]) {
        fill_view_rows_reaction_ids(rows, &self.ids);
    }

    pub fn remember_ops(&mut self, ops: &[TimelineViewDeltaOp]) {
        for op in ops {
            match op {
                TimelineViewDeltaOp::Append { rows } | TimelineViewDeltaOp::Reset { rows } => {
                    self.remember_rows(rows);
                }
                TimelineViewDeltaOp::PushFront { row }
                | TimelineViewDeltaOp::PushBack { row }
                | TimelineViewDeltaOp::Insert { row, .. }
                | TimelineViewDeltaOp::Set { row, .. } => {
                    self.remember_rows(std::slice::from_ref(row));
                }
                _ => {}
            }
        }
    }

    pub fn remember_rows(&mut self, rows: &[TimelineViewRow]) {
        for row in rows {
            let (Some(target), reactions) = (match row {
                TimelineViewRow::Message(row) => (row.event.event_id.as_deref(), &row.reactions),
                TimelineViewRow::Poll(row) => (row.event.event_id.as_deref(), &row.reactions),
                TimelineViewRow::Sticker {
                    event, reactions, ..
                } => (event.event_id.as_deref(), reactions),
                _ => continue,
            }) else {
                continue;
            };
            for reaction in reactions {
                for sender in &reaction.senders {
                    let Some(reaction_event_id) = &sender.reaction_event_id else {
                        continue;
                    };
                    if self.ids.len() >= Self::MAX_ENTRIES {
                        self.ids.clear();
                    }
                    self.ids.insert(
                        annotation_id_key(target.to_owned(), sender.user_id.clone(), &reaction.key),
                        reaction_event_id.clone(),
                    );
                }
            }
        }
    }
}

pub fn fill_view_rows_reaction_ids(rows: &mut [TimelineViewRow], recovered: &AnnotationIdMap) {
    for row in rows {
        fill_view_row_reaction_ids(row, recovered);
    }
}

pub fn fill_view_delta_ops_reaction_ids(
    ops: &mut [TimelineViewDeltaOp],
    recovered: &AnnotationIdMap,
) {
    for op in ops {
        match op {
            TimelineViewDeltaOp::Append { rows } | TimelineViewDeltaOp::Reset { rows } => {
                fill_view_rows_reaction_ids(rows, recovered);
            }
            TimelineViewDeltaOp::PushFront { row }
            | TimelineViewDeltaOp::PushBack { row }
            | TimelineViewDeltaOp::Insert { row, .. }
            | TimelineViewDeltaOp::Set { row, .. } => {
                fill_view_row_reaction_ids(row, recovered);
            }
            _ => {}
        }
    }
}

fn fill_view_row_reaction_ids(row: &mut TimelineViewRow, recovered: &AnnotationIdMap) {
    match row {
        TimelineViewRow::Message(row) => {
            let Some(target) = row.event.event_id.clone() else {
                return;
            };
            fill_view_reactions(&target, &mut row.reactions, recovered);
        }
        TimelineViewRow::Poll(row) => {
            let Some(target) = row.event.event_id.clone() else {
                return;
            };
            fill_view_reactions(&target, &mut row.reactions, recovered);
        }
        TimelineViewRow::Sticker {
            event, reactions, ..
        } => {
            let Some(target) = event.event_id.clone() else {
                return;
            };
            fill_view_reactions(&target, reactions, recovered);
        }
        _ => {}
    }
}

fn fill_view_reactions(
    target_event_id: &str,
    reactions: &mut [TimelineReaction],
    recovered: &AnnotationIdMap,
) {
    for reaction in reactions {
        for sender in &mut reaction.senders {
            fill_sender_event_id(
                target_event_id,
                &reaction.key,
                &sender.user_id,
                &mut sender.reaction_event_id,
                recovered,
            );
        }
    }
}

pub fn native_items_reaction_targets(items: &[NativeTimelineItem]) -> HashSet<String> {
    items
        .iter()
        .filter(|item| {
            item.reactions.iter().any(|reaction| {
                reaction
                    .senders
                    .iter()
                    .any(|sender| sender.reaction_event_id.is_none())
            })
        })
        .map(|item| item.event_id.clone())
        .collect()
}

pub fn view_rows_reaction_targets(rows: &[TimelineViewRow]) -> HashSet<String> {
    let mut targets = HashSet::new();
    collect_view_row_targets(rows, &mut targets);
    targets
}

pub fn view_delta_ops_reaction_targets(ops: &[TimelineViewDeltaOp]) -> HashSet<String> {
    let mut targets = HashSet::new();
    for op in ops {
        match op {
            TimelineViewDeltaOp::Append { rows } | TimelineViewDeltaOp::Reset { rows } => {
                collect_view_row_targets(rows, &mut targets);
            }
            TimelineViewDeltaOp::PushFront { row }
            | TimelineViewDeltaOp::PushBack { row }
            | TimelineViewDeltaOp::Insert { row, .. }
            | TimelineViewDeltaOp::Set { row, .. } => {
                collect_view_row_targets(std::slice::from_ref(row), &mut targets);
            }
            _ => {}
        }
    }
    targets
}

fn collect_view_row_targets(rows: &[TimelineViewRow], targets: &mut HashSet<String>) {
    for row in rows {
        let (event_id, reactions) = match row {
            TimelineViewRow::Message(row) => {
                (row.event.event_id.as_deref(), row.reactions.as_slice())
            }
            TimelineViewRow::Poll(row) => (row.event.event_id.as_deref(), row.reactions.as_slice()),
            TimelineViewRow::Sticker {
                event, reactions, ..
            } => (event.event_id.as_deref(), reactions.as_slice()),
            _ => continue,
        };
        let Some(event_id) = event_id else {
            continue;
        };
        if reactions.iter().any(|reaction| {
            reaction
                .senders
                .iter()
                .any(|sender| sender.reaction_event_id.is_none())
        }) {
            targets.insert(event_id.to_owned());
        }
    }
}

/// In-memory cache scan. Does not page storage or call `/relations`.
pub async fn recover_annotation_ids_in_memory(
    room: &Room,
    targets: &HashSet<String>,
) -> AnnotationIdMap {
    let mut recovered = AnnotationIdMap::new();
    if targets.is_empty() {
        return recovered;
    }
    let client = room.client();
    let Some(event_cache) = client.event_cache() else {
        return recovered;
    };
    let Ok((cache, _handles)) = event_cache.room(room.room_id()).await else {
        return recovered;
    };
    let mut visited = 0usize;
    let _ = cache
        .rfind_map_event_in_memory_by(|event| {
            visited += 1;
            if let Some(annotation) = annotation_from_timeline_event(event) {
                if targets.contains(&annotation.target_event_id) {
                    recovered.insert(
                        annotation_id_key(
                            annotation.target_event_id,
                            annotation.sender,
                            &annotation.key,
                        ),
                        annotation.reaction_event_id,
                    );
                }
            }
            (visited >= 2_000).then_some(())
        })
        .await;
    recovered
}

/// Stored + loaded related events. Still not a `/relations` network fetch.
pub async fn recover_annotation_ids_from_room_cache(
    room: &Room,
    target: &EventId,
) -> AnnotationIdMap {
    let mut recovered = AnnotationIdMap::new();
    let client = room.client();
    let Some(event_cache) = client.event_cache() else {
        return recovered;
    };
    let Ok((cache, _handles)) = event_cache.room(room.room_id()).await else {
        return recovered;
    };
    let Ok(related) = cache
        .find_event_relations(target, Some(vec![RelationType::Annotation]))
        .await
    else {
        return recovered;
    };
    extend_recovered_from_events(&mut recovered, related);
    recovered
}

/// Lazy `/relations` used only on viewer open / redact.
pub async fn recover_annotation_ids_from_relations(
    room: &Room,
    target: OwnedEventId,
) -> AnnotationIdMap {
    let mut recovered = AnnotationIdMap::new();
    let mut opts = RelationsOptions {
        include_relations: IncludeRelations::RelationsOfTypeAndEventType(
            RelationType::Annotation,
            TimelineEventType::Reaction,
        ),
        limit: Some(uint!(100)),
        recurse: false,
        ..Default::default()
    };
    for _ in 0..5 {
        let Ok(page) = room.relations(target.clone(), opts.clone()).await else {
            break;
        };
        extend_recovered_from_events(&mut recovered, page.chunk);
        match page.prev_batch_token {
            Some(from) if recovered.len() < 500 => opts.from = Some(from),
            _ => break,
        }
    }
    recovered
}

fn extend_recovered_from_events(
    recovered: &mut AnnotationIdMap,
    events: impl IntoIterator<Item = TimelineEvent>,
) {
    for event in events {
        if let Some(annotation) = annotation_from_timeline_event(&event) {
            recovered.insert(
                annotation_id_key(
                    annotation.target_event_id,
                    annotation.sender,
                    &annotation.key,
                ),
                annotation.reaction_event_id,
            );
        }
    }
}

/// Recover missing annotation ids. `network` enables stored-cache relations
/// and `/relations` after the in-memory pass.
pub async fn recover_missing_annotation_ids(
    room: &Room,
    targets: &HashSet<String>,
    network: bool,
) -> AnnotationIdMap {
    let mut recovered = recover_annotation_ids_in_memory(room, targets).await;
    if !network {
        return recovered;
    }
    for target in targets {
        let Ok(event_id) = OwnedEventId::try_from(target.as_str()) else {
            continue;
        };
        let stored = recover_annotation_ids_from_room_cache(room, &event_id).await;
        recovered.extend(stored);
        let networked = recover_annotation_ids_from_relations(room, event_id).await;
        recovered.extend(networked);
    }
    recovered
}

pub async fn enrich_native_items(room: &Room, items: &mut [NativeTimelineItem], network: bool) {
    let targets = native_items_reaction_targets(items);
    if targets.is_empty() {
        return;
    }
    let recovered = recover_missing_annotation_ids(room, &targets, network).await;
    fill_native_items_reaction_ids(items, &recovered);
}

pub async fn enrich_native_reactions(
    room: &Room,
    target_event_id: &str,
    reactions: &mut [NativeTimelineReaction],
    network: bool,
) {
    if !reactions.iter().any(|reaction| {
        reaction
            .senders
            .iter()
            .any(|sender| sender.reaction_event_id.is_none())
    }) {
        return;
    }
    let mut targets = HashSet::new();
    targets.insert(target_event_id.to_owned());
    let recovered = recover_missing_annotation_ids(room, &targets, network).await;
    fill_native_reactions(target_event_id, reactions, &recovered);
}

pub async fn enrich_view_rows(room: &Room, rows: &mut [TimelineViewRow]) {
    let targets = view_rows_reaction_targets(rows);
    if targets.is_empty() {
        return;
    }
    let recovered = recover_missing_annotation_ids(room, &targets, false).await;
    fill_view_rows_reaction_ids(rows, &recovered);
}

pub async fn enrich_view_delta_ops(room: &Room, ops: &mut [TimelineViewDeltaOp]) {
    let targets = view_delta_ops_reaction_targets(ops);
    if targets.is_empty() {
        return;
    }
    let recovered = recover_missing_annotation_ids(room, &targets, false).await;
    fill_view_delta_ops_reaction_ids(ops, &recovered);
}

pub fn project_view_reaction_senders<'a, U>(
    by_sender: impl IntoIterator<Item = (&'a U, &'a matrix_sdk_ui::timeline::ReactionInfo)>,
) -> Vec<TimelineReactionSender>
where
    U: std::fmt::Display + 'a,
{
    by_sender
        .into_iter()
        .map(|(user_id, info)| TimelineReactionSender {
            user_id: user_id.to_string(),
            reaction_event_id: reaction_event_id_from_send_state(&info.send_state),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use matrix_sdk::ruma::{serde::Raw, MilliSecondsSinceUnixEpoch, OwnedEventId, UInt};
    use matrix_sdk_ui::timeline::{EventSendState, ReactionInfo};
    use serde_json::json;

    use super::*;
    use crate::app::timeline::native::NativeTimelineReactionSender;

    fn sent_id(id: &str) -> EventSendState {
        EventSendState::Sent {
            event_id: OwnedEventId::try_from(id).unwrap(),
        }
    }

    #[test]
    fn sent_send_state_maps_the_annotation_id() {
        assert_eq!(
            reaction_event_id_from_send_state(&Some(sent_id("$reaction:example.org"))),
            Some("$reaction:example.org".into())
        );
    }

    #[test]
    fn remote_and_unsent_send_states_do_not_invent_ids() {
        assert_eq!(reaction_event_id_from_send_state(&None), None);
        assert_eq!(
            reaction_event_id_from_send_state(&Some(EventSendState::NotSentYet { progress: None })),
            None
        );
    }

    #[test]
    fn recovered_ids_fill_only_missing_remote_senders() {
        let mut senders = vec![
            NativeTimelineReactionSender {
                user_id: "@alice:example.org".into(),
                reaction_event_id: Some("$local-sent:example.org".into()),
            },
            NativeTimelineReactionSender {
                user_id: "@bob:example.org".into(),
                reaction_event_id: None,
            },
        ];
        let mut recovered = AnnotationIdMap::new();
        recovered.insert(
            (
                "$target:example.org".into(),
                "@bob:example.org".into(),
                "👍".into(),
            ),
            "$bob-reaction:example.org".into(),
        );
        recovered.insert(
            (
                "$target:example.org".into(),
                "@alice:example.org".into(),
                "👍".into(),
            ),
            "$should-not-replace:example.org".into(),
        );
        for sender in &mut senders {
            fill_sender_event_id(
                "$target:example.org",
                "👍",
                &sender.user_id,
                &mut sender.reaction_event_id,
                &recovered,
            );
        }
        assert_eq!(
            senders[0].reaction_event_id.as_deref(),
            Some("$local-sent:example.org")
        );
        assert_eq!(
            senders[1].reaction_event_id.as_deref(),
            Some("$bob-reaction:example.org")
        );
    }

    #[test]
    fn annotation_parse_reads_sender_key_and_target() {
        let raw = Raw::from_json_string(
            json!({
                "event_id": "$reaction:example.org",
                "sender": "@alice:example.org",
                "origin_server_ts": 1,
                "type": "m.reaction",
                "content": {
                    "m.relates_to": {
                        "rel_type": "m.annotation",
                        "event_id": "$target:example.org",
                        "key": "👍"
                    }
                }
            })
            .to_string(),
        )
        .unwrap();
        let event = TimelineEvent::from_plaintext(raw);
        let parsed = annotation_from_timeline_event(&event).expect("reaction");
        assert_eq!(parsed.reaction_event_id, "$reaction:example.org");
        assert_eq!(parsed.sender, "@alice:example.org");
        assert_eq!(parsed.target_event_id, "$target:example.org");
        assert_eq!(parsed.key, "👍");
    }

    #[test]
    fn reaction_info_send_state_matches_projection_contract() {
        let sent = ReactionInfo {
            timestamp: MilliSecondsSinceUnixEpoch(UInt::from(1u32)),
            send_state: Some(sent_id("$r:example.org")),
        };
        let remote = ReactionInfo {
            timestamp: MilliSecondsSinceUnixEpoch(UInt::from(1u32)),
            send_state: None,
        };
        assert_eq!(
            reaction_event_id_from_send_state(&sent.send_state).as_deref(),
            Some("$r:example.org")
        );
        assert_eq!(reaction_event_id_from_send_state(&remote.send_state), None);
    }

    #[test]
    fn view_and_live_projection_keep_sent_ids_and_fill_remote_none() {
        let alice = matrix_sdk::ruma::user_id!("@alice:example.org").to_owned();
        let bob = matrix_sdk::ruma::user_id!("@bob:example.org").to_owned();
        let sent = ReactionInfo {
            timestamp: MilliSecondsSinceUnixEpoch(UInt::from(1u32)),
            send_state: Some(sent_id("$alice-reaction:example.org")),
        };
        let remote = ReactionInfo {
            timestamp: MilliSecondsSinceUnixEpoch(UInt::from(1u32)),
            send_state: None,
        };
        let mut senders = project_view_reaction_senders([(&alice, &sent), (&bob, &remote)]);
        assert_eq!(
            senders[0].reaction_event_id.as_deref(),
            Some("$alice-reaction:example.org")
        );
        assert_eq!(senders[1].reaction_event_id, None);

        let mut recovered = AnnotationIdMap::new();
        recovered.insert(
            (
                "$target:example.org".into(),
                "@bob:example.org".into(),
                "👍".into(),
            ),
            "$bob-reaction:example.org".into(),
        );
        for sender in &mut senders {
            fill_sender_event_id(
                "$target:example.org",
                "👍",
                &sender.user_id,
                &mut sender.reaction_event_id,
                &recovered,
            );
        }
        assert_eq!(
            senders[0].reaction_event_id.as_deref(),
            Some("$alice-reaction:example.org")
        );
        assert_eq!(
            senders[1].reaction_event_id.as_deref(),
            Some("$bob-reaction:example.org")
        );
    }
    #[test]
    fn reaction_keys_that_differ_only_by_fe0f_form_one_group() {
        let heart = "\u{2764}".to_owned();
        let heart_fe0f = "\u{2764}\u{FE0F}".to_owned();
        let thumbs = "👍".to_owned();
        let keycap = "1\u{20E3}".to_owned();
        let keycap_fe0f = "1\u{FE0F}\u{20E3}".to_owned();
        let reactions = [
            (&heart, &"bob"),
            (&thumbs, &"carol"),
            (&heart_fe0f, &"alice"),
            (&keycap_fe0f, &"dave"),
            (&keycap, &"erin"),
        ];

        assert_eq!(
            group_reaction_keys(reactions),
            vec![
                // Shown with U+FE0F whichever spelling arrived first.
                (heart_fe0f.as_str(), vec![&"bob", &"alice"]),
                (thumbs.as_str(), vec![&"carol"]),
                (keycap_fe0f.as_str(), vec![&"dave", &"erin"]),
            ]
        );
        assert!(same_reaction_key(&heart, &heart_fe0f));
        assert!(!same_reaction_key(&heart, &thumbs));
        assert_eq!(fold_reaction_key(&heart_fe0f), heart);
    }

    #[test]
    fn toggling_a_merged_pill_targets_every_spelling_this_account_sent() {
        let heart = "\u{2764}";
        let heart_fe0f = "\u{2764}\u{FE0F}";
        // Own reaction is the bare heart; the pill sends the qualified key.
        assert_eq!(
            own_reaction_key_spellings([heart, "👍"], heart_fe0f),
            vec![heart]
        );
        // Both spellings are own: one click removes both.
        assert_eq!(
            own_reaction_key_spellings([heart, "👍", heart_fe0f], heart_fe0f),
            vec![heart, heart_fe0f]
        );
        assert!(own_reaction_key_spellings(["👍"], heart_fe0f).is_empty());
    }

    #[test]
    fn text_presentation_selector_folds_like_the_emoji_one() {
        let bare = "\u{2764}".to_owned();
        let text = "\u{2764}\u{FE0E}".to_owned();
        let emoji = "\u{2764}\u{FE0F}".to_owned();
        assert!(same_reaction_key(&text, &bare));
        assert!(same_reaction_key(&text, &emoji));
        assert_eq!(fold_reaction_key(&text), bare);

        // The pill prefers emoji style, then the bare key, then text style,
        // whatever the arrival order.
        assert_eq!(
            group_reaction_keys([(&text, &1), (&bare, &2)]),
            vec![(bare.as_str(), vec![&1, &2])]
        );
        assert_eq!(
            group_reaction_keys([(&bare, &1), (&text, &2), (&emoji, &3)]),
            vec![(emoji.as_str(), vec![&1, &2, &3])]
        );
        assert_eq!(
            group_reaction_keys([(&text, &1)]),
            vec![(text.as_str(), vec![&1])],
            "a lone text-style key is shown as sent"
        );
    }

    #[test]
    fn zwj_sequences_fold_with_or_without_selectors_on_any_part() {
        // Heart on fire: U+2764 [U+FE0F] ZWJ U+1F525.
        let on_fire = "\u{2764}\u{FE0F}\u{200D}\u{1F525}".to_owned();
        let on_fire_bare = "\u{2764}\u{200D}\u{1F525}".to_owned();
        // Eye in speech bubble: U+1F441 [U+FE0F] ZWJ U+1F5E8 [U+FE0F].
        let eye_full = "\u{1F441}\u{FE0F}\u{200D}\u{1F5E8}\u{FE0F}".to_owned();
        let eye_first = "\u{1F441}\u{FE0F}\u{200D}\u{1F5E8}".to_owned();
        let eye_second = "\u{1F441}\u{200D}\u{1F5E8}\u{FE0F}".to_owned();
        let eye_bare = "\u{1F441}\u{200D}\u{1F5E8}".to_owned();
        // Woman health worker: U+1F469 ZWJ U+2695 [U+FE0F].
        let worker = "\u{1F469}\u{200D}\u{2695}\u{FE0F}".to_owned();
        let worker_bare = "\u{1F469}\u{200D}\u{2695}".to_owned();
        // Different emoji that must stay apart.
        let heart = "\u{2764}\u{FE0F}".to_owned();
        let worker_tone = "\u{1F469}\u{1F3FD}\u{200D}\u{2695}\u{FE0F}".to_owned();

        assert_eq!(
            group_reaction_keys([
                (&on_fire_bare, &1),
                (&eye_second, &2),
                (&eye_bare, &3),
                (&heart, &4),
                (&eye_full, &5),
                (&worker_bare, &6),
                (&on_fire, &7),
                (&eye_first, &8),
                (&worker_tone, &9),
                (&worker, &10),
            ]),
            vec![
                (on_fire.as_str(), vec![&1, &7]),
                (eye_full.as_str(), vec![&2, &3, &5, &8]),
                (heart.as_str(), vec![&4]),
                (worker.as_str(), vec![&6, &10]),
                (worker_tone.as_str(), vec![&9]),
            ]
        );
        // ZWJ itself is never folded away: the sequence is not its parts.
        assert_eq!(fold_reaction_key(&on_fire), on_fire_bare);
        assert!(!same_reaction_key(&on_fire, &heart));
        assert!(!same_reaction_key(&worker, &worker_tone));
        assert!(!same_reaction_key("👍", "👍\u{1F3FD}"));
    }

    #[test]
    fn a_sender_of_both_spellings_is_one_sender_and_keeps_the_annotation_id() {
        let sender = |user_id: &str, id: Option<&str>| TimelineReactionSender {
            user_id: user_id.to_owned(),
            reaction_event_id: id.map(str::to_owned),
        };
        let merged = merge_reaction_senders(
            vec![
                sender("@alice:example.org", None),
                sender("@bob:example.org", None),
                sender("@alice:example.org", Some("$a")),
            ],
            |sender| sender.user_id.as_str(),
            |sender| sender.reaction_event_id.is_some(),
        );
        assert_eq!(
            merged,
            vec![
                sender("@alice:example.org", Some("$a")),
                sender("@bob:example.org", None),
            ]
        );
    }

    #[test]
    fn annotation_ids_are_found_across_fe0f_spellings() {
        let mut recovered = AnnotationIdMap::new();
        recovered.insert(
            annotation_id_key("$t".to_owned(), "@bob:example.org".to_owned(), "\u{2764}"),
            "$r".to_owned(),
        );
        let mut id = None;
        fill_sender_event_id(
            "$t",
            "\u{2764}\u{FE0F}",
            "@bob:example.org",
            &mut id,
            &recovered,
        );
        assert_eq!(id.as_deref(), Some("$r"));
    }
}
