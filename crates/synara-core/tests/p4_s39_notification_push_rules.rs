//! Deterministic proof that desktop notification decisions are owned by the
//! SDK-evaluated push rules inside Core.
//!
//! The renderer submits only `(room_id, event_id)` plus product strings. Core
//! loads the exact event, compares its sender with the bound session, and folds
//! the SDK push actions into notify / highlight / sound. Mode, mentions,
//! keywords, and mute semantics all come from the account's real `m.push_rules`
//! ruleset; no TypeScript reconstruction is consulted.

use matrix_sdk::test_utils::mocks::MatrixMockServer;
use matrix_sdk::Client;
use matrix_sdk_test::{event_factory::EventFactory, JoinedRoomBuilder, User};
use ruma::push::{
    Action, EventMatchConditionData, NewConditionalPushRule, NewPushRule, NewSimplePushRule,
    PushCondition, Ruleset,
};
use ruma::{event_id, events::Mentions, room_id, OwnedRoomId, OwnedUserId, RoomVersionId};
use synara_core::app::notifications::{
    NativeNotificationDecideRequest, NativeNotificationDecisionOwner, NotificationDeliveryOutcome,
};

const ROOM_ID: &str = "!push-rules:example.org";

fn request(room_id: &str, event_id: Option<&str>) -> NativeNotificationDecideRequest {
    NativeNotificationDecideRequest {
        room_id: room_id.to_owned(),
        event_id: event_id.map(str::to_owned),
        kind: "message".to_owned(),
        title: "Product".to_owned(),
        body: "New inbox notification from Bob".to_owned(),
        route: Some(format!("/home/room/{room_id}")),
        suppress_if_focused_room: true,
    }
}

/// Serialize a ruleset as the global `m.push_rules` account-data event so the
/// SDK reads it from the same sync that carries the timeline events.
fn push_rules_account_data(rules: &Ruleset) -> serde_json::Value {
    serde_json::json!({
        "type": "m.push_rules",
        "content": { "global": rules },
    })
}

async fn synced_group_room() -> (MatrixMockServer, Client, EventFactory, OwnedUserId) {
    let server = MatrixMockServer::new().await;
    let client = server.client_builder().build().await;
    let room_id = room_id!("!push-rules:example.org");
    let own_user_id = client.user_id().unwrap().to_owned();
    let f = EventFactory::new().room(room_id);
    // Three joined members keep the room out of the one-to-one underride so
    // plain messages notify without a sound tweak; mentions add sound and
    // highlight. The own member event is required for the SDK push context.
    server
        .sync_room(
            &client,
            JoinedRoomBuilder::new(room_id)
                .add_state_event(f.create(&own_user_id, RoomVersionId::V11))
                .add_state_event(f.member(&own_user_id).display_name("Me"))
                .add_state_event(f.member(User::Bob).display_name("Bob"))
                .add_state_event(f.member(User::Carol).display_name("Carol"))
                .add_timeline_event(
                    f.text_msg("hello everyone")
                        .sender(User::Bob)
                        .event_id(event_id!("$plain")),
                )
                .add_timeline_event(
                    f.text_msg("hello me")
                        .sender(User::Bob)
                        .mentions(Mentions::with_user_ids([own_user_id.clone()]))
                        .event_id(event_id!("$mention")),
                )
                .add_timeline_event(
                    f.text_msg("my own message")
                        .sender(&own_user_id)
                        .event_id(event_id!("$own")),
                ),
        )
        .await;
    server.mock_room_state_encryption().plain().mount().await;
    (server, client, f, own_user_id)
}

#[tokio::test]
async fn default_rules_decide_notify_highlight_sound_and_own_events_in_core() {
    let (_server, client, _f, _own) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).expect("owner binds session");

    let plain = owner
        .decide_observed(request(ROOM_ID, Some("$plain")))
        .await
        .expect("plain message decides");
    assert_eq!(plain.decision, "show");
    assert!(!plain.highlight, "a plain group message is not a highlight");
    assert!(!plain.sound, "the default group-message rule has no sound");
    let candidate = plain.candidate.expect("show carries a candidate");
    assert_eq!(candidate.room_id, ROOM_ID);
    assert_eq!(candidate.event_id.as_deref(), Some("$plain"));
    assert!(!candidate.is_encrypted);

    let mention = owner
        .decide_observed(request(ROOM_ID, Some("$mention")))
        .await
        .expect("mention decides");
    assert_eq!(mention.decision, "show");
    assert!(
        mention.highlight,
        "`.m.rule.is_user_mention` highlights through the SDK, not TypeScript"
    );
    assert!(mention.sound, "the SDK mention rule carries a sound tweak");

    let own = owner
        .decide_observed(request(ROOM_ID, Some("$own")))
        .await
        .expect("own message decides");
    assert_eq!(own.decision, "suppress");
    assert_eq!(own.reason.as_deref(), Some("own-event"));

    // Dedup is still owned by the wrapped index across a second observation.
    let again = owner
        .decide_observed(request(ROOM_ID, Some("$plain")))
        .await
        .expect("duplicate decides");
    assert_eq!(again.decision, "suppress");
    assert_eq!(again.reason.as_deref(), Some("duplicate-event"));
    assert_eq!(owner.pending_count().unwrap(), 2);
}

#[tokio::test]
async fn account_push_rules_own_mentions_only_and_mute_semantics() {
    let (server, client, f, own_user_id) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).expect("owner binds session");
    let room_id: OwnedRoomId = room_id!("!push-rules:example.org").to_owned();

    // Mentions-only: a room rule with no actions silences ordinary messages
    // while the higher-priority default mention override still notifies.
    let mut mentions_only = Ruleset::server_default(&own_user_id);
    mentions_only
        .insert(
            NewPushRule::Room(NewSimplePushRule::new(room_id.clone(), vec![])),
            None,
            None,
        )
        .unwrap();
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_custom_global_account_data(push_rules_account_data(&mentions_only));
            builder.add_joined_room(
                JoinedRoomBuilder::new(&room_id)
                    .add_timeline_event(
                        f.text_msg("quiet update")
                            .sender(User::Bob)
                            .event_id(event_id!("$plain-mentions-only")),
                    )
                    .add_timeline_event(
                        f.text_msg("hey me")
                            .sender(User::Bob)
                            .mentions(Mentions::with_user_ids([own_user_id.clone()]))
                            .event_id(event_id!("$mention-mentions-only")),
                    ),
            );
        })
        .await;

    let quiet = owner
        .decide_observed(request(ROOM_ID, Some("$plain-mentions-only")))
        .await
        .expect("quiet message decides");
    assert_eq!(quiet.decision, "suppress");
    assert_eq!(
        quiet.reason.as_deref(),
        Some("push-rules-no-notify"),
        "the room rule silenced a plain message"
    );

    let mention = owner
        .decide_observed(request(ROOM_ID, Some("$mention-mentions-only")))
        .await
        .expect("mention decides");
    assert_eq!(mention.decision, "show");
    assert!(mention.highlight);

    // Mute: an override with no actions for this room precedes every mention
    // rule, so even a highlight-worthy event stays silent.
    let mut muted = Ruleset::server_default(&own_user_id);
    muted
        .insert(
            NewPushRule::Override(NewConditionalPushRule::new(
                room_id.to_string(),
                vec![PushCondition::EventMatch(EventMatchConditionData::new(
                    "room_id".to_owned(),
                    room_id.to_string(),
                ))],
                vec![],
            )),
            None,
            None,
        )
        .unwrap();
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_custom_global_account_data(push_rules_account_data(&muted));
            builder.add_joined_room(
                JoinedRoomBuilder::new(&room_id).add_timeline_event(
                    f.text_msg("hey me again")
                        .sender(User::Bob)
                        .mentions(Mentions::with_user_ids([own_user_id.clone()]))
                        .event_id(event_id!("$mention-muted")),
                ),
            );
        })
        .await;

    let muted_mention = owner
        .decide_observed(request(ROOM_ID, Some("$mention-muted")))
        .await
        .expect("muted mention decides");
    assert_eq!(muted_mention.decision, "suppress");
    assert_eq!(
        muted_mention.reason.as_deref(),
        Some("push-rules-no-notify"),
        "mute is a push-rule outcome, not a renderer mode"
    );
    assert!(!muted_mention.highlight && !muted_mention.sound);

    // Rules with `notify` but no tweaks still show without highlight/sound.
    let mut loud = Ruleset::server_default(&own_user_id);
    loud.insert(
        NewPushRule::Room(NewSimplePushRule::new(
            room_id.clone(),
            vec![Action::Notify],
        )),
        None,
        None,
    )
    .unwrap();
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_custom_global_account_data(push_rules_account_data(&loud));
            builder.add_joined_room(
                JoinedRoomBuilder::new(&room_id).add_timeline_event(
                    f.text_msg("all messages again")
                        .sender(User::Bob)
                        .event_id(event_id!("$plain-all")),
                ),
            );
        })
        .await;
    let all = owner
        .decide_observed(request(ROOM_ID, Some("$plain-all")))
        .await
        .expect("all-messages decides");
    assert_eq!(all.decision, "show");
    assert!(!all.highlight && !all.sound);
}

#[tokio::test]
async fn observations_outside_the_synced_state_fail_closed_or_fetch_once() {
    let (server, client, f, own_user_id) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).expect("owner binds session");

    let no_event = owner
        .decide_observed(request(ROOM_ID, None))
        .await
        .expect_err("message decisions require an event id");
    assert_eq!(no_event.diagnostic_id(), "v-notify.event-id-required");

    let bad_room = owner
        .decide_observed(request("not-a-room", Some("$plain")))
        .await
        .expect_err("malformed room ids fail closed");
    assert_eq!(bad_room.diagnostic_id(), "v-notify.invalid-room-id");

    let unknown_room = owner
        .decide_observed(request("!elsewhere:example.org", Some("$plain")))
        .await
        .expect_err("rooms the session has not synced fail closed");
    assert_eq!(unknown_room.diagnostic_id(), "v-notify.room-unknown");
    assert!(
        !format!("{unknown_room:?}").contains("elsewhere"),
        "diagnostics never echo identifiers"
    );

    // An event the cache has not seen is fetched once through the
    // authenticated `/event` route and evaluated with the current push
    // context, so a decision that raced the cache still has one owner.
    let fetched_id = event_id!("$fetched-mention");
    server
        .mock_room_event()
        .room(room_id!("!push-rules:example.org"))
        .match_event_id()
        .ok(f
            .text_msg("fetched mention")
            .sender(User::Bob)
            .mentions(Mentions::with_user_ids([own_user_id.clone()]))
            .event_id(fetched_id)
            .into_event())
        .mock_once()
        .mount()
        .await;
    let fetched = owner
        .decide_observed(request(ROOM_ID, Some(fetched_id.as_str())))
        .await
        .expect("fetched event decides");
    assert_eq!(fetched.decision, "show");
    assert!(
        fetched.highlight,
        "fetched events use the same SDK evaluation"
    );

    // Nothing served for this id: the decision fails closed and the renderer
    // resubmits on its next scan instead of notifying blind.
    let missing = owner
        .decide_observed(request(ROOM_ID, Some("$never-existed")))
        .await
        .expect_err("unfetchable events fail closed");
    assert_eq!(missing.diagnostic_id(), "v-notify.event-unavailable");
}

#[tokio::test]
async fn unresolved_encrypted_events_fail_closed_without_consuming_notification_state() {
    let server = MatrixMockServer::new().await;
    let client = server.client_builder().build().await;
    let room_id = room_id!("!encrypted:example.org");
    let own_user_id = client.user_id().unwrap().to_owned();
    let f = EventFactory::new().room(room_id);
    // No Megolm session exists for this ciphertext, so the SDK keeps the
    // event as `m.room.encrypted`. Core must not evaluate push rules or
    // classify the sender from this unresolved ciphertext.
    server
        .sync_room(
            &client,
            JoinedRoomBuilder::new(room_id)
                .add_state_event(f.create(&own_user_id, RoomVersionId::V11))
                .add_state_event(f.room_encryption().sender(&own_user_id))
                .add_state_event(f.member(&own_user_id).display_name("Me"))
                .add_state_event(f.member(User::Bob).display_name("Bob"))
                .add_state_event(f.member(User::Carol).display_name("Carol"))
                .add_timeline_event(
                    f.encrypted(
                        "AwgAEnACgAkLmt6qF84IK++J7UDH2Za1YVchHyprqTqsg",
                        "sender-key",
                        "BOBDEVICE",
                        "session-1",
                    )
                    .sender(User::Bob)
                    .event_id(event_id!("$utd")),
                )
                .add_timeline_event(
                    f.encrypted(
                        "AwgAEnACgAkLmt6qF84IK++J7UDH2Za1YVchHyprqTqsh",
                        "sender-key",
                        "MYDEVICE",
                        "session-2",
                    )
                    .sender(&own_user_id)
                    .event_id(event_id!("$utd-own")),
                ),
        )
        .await;
    server
        .mock_room_state_encryption()
        .encrypted()
        .mount()
        .await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).expect("owner binds session");

    for event in ["$utd", "$utd-own", "$utd"] {
        let unresolved = owner
            .decide_observed(request("!encrypted:example.org", Some(event)))
            .await
            .expect_err("unresolved ciphertext cannot create a notification");
        assert_eq!(unresolved.diagnostic_id(), "v-notify.event-not-ready");
        assert!(owner.list_pending().unwrap().is_empty());
        assert_eq!(
            owner.delivery_ledger().unwrap(),
            synara_core::app::notifications::NotificationDeliveryLedger::default()
        );
    }
}

#[tokio::test]
async fn real_late_room_keys_allow_same_event_push_rules_without_sticky_ciphertext_dedup() {
    use matrix_sdk_crypto::{olm::EncryptionSettings, OlmMachine};
    use ruma::{
        device_id,
        events::room::{encrypted::RoomEncryptedEventContent, message::RoomMessageEventContent},
        UserId,
    };

    let server = MatrixMockServer::new().await;
    let client = server.client_builder().logged_in_with_oauth().build().await;
    let room_id = room_id!("!late-encrypted:example.org");
    let own_user = client.user_id().unwrap().to_owned();
    let f = EventFactory::new().room(room_id);
    server
        .sync_room(
            &client,
            JoinedRoomBuilder::new(room_id)
                .add_state_event(f.create(&own_user, RoomVersionId::V11))
                .add_state_event(f.room_encryption().sender(&own_user))
                .add_state_event(f.member(&own_user).display_name("Me"))
                .add_state_event(f.member(User::Bob).display_name("Bob"))
                .add_state_event(f.member(User::Carol).display_name("Carol")),
        )
        .await;
    server
        .mock_room_state_encryption()
        .encrypted()
        .mount()
        .await;
    let sender = OlmMachine::new(User::Bob.into(), device_id!("BOBDEVICE")).await;
    sender
        .share_room_key(
            room_id,
            std::iter::empty::<&UserId>(),
            EncryptionSettings::default(),
        )
        .await
        .unwrap();

    // The homeserver always returns the same actual Megolm ciphertext. Only
    // native room-key arrival changes what the SDK can resolve; no plaintext
    // response replacement or decision bypass stands in for decryption.
    for (id, mention) in [
        (event_id!("$late-encrypted-plain"), false),
        (event_id!("$late-encrypted-mention"), true),
    ] {
        let mut content = RoomMessageEventContent::text_plain("hello from encrypted room");
        if mention {
            content.mentions = Some(Mentions::with_user_ids([own_user.clone()]));
        }
        let encrypted = sender.encrypt_room_event(room_id, content).await.unwrap();
        let content: RoomEncryptedEventContent =
            serde_json::from_str(encrypted.content.json().get()).unwrap();
        server
            .mock_room_event()
            .room(room_id)
            .match_event_id()
            .ok(f.event(content).sender(User::Bob).event_id(id).into_event())
            .mount()
            .await;
    }
    let owner = NativeNotificationDecisionOwner::new(&client, 7).unwrap();
    for id in [
        "$late-encrypted-plain",
        "$late-encrypted-mention",
        "$late-encrypted-mention",
    ] {
        let unresolved = owner
            .decide_observed(request(room_id.as_str(), Some(id)))
            .await
            .expect_err("ciphertext stays nonsticky while the native key is absent");
        assert_eq!(unresolved.diagnostic_id(), "v-notify.event-not-ready");
        assert!(owner.list_pending().unwrap().is_empty());
    }
    let keys = sender
        .store()
        .export_room_keys(|session| session.room_id() == room_id)
        .await
        .unwrap();
    assert!(
        !keys.is_empty(),
        "actual encrypted events have an exportable key"
    );
    client
        .olm_machine_for_testing()
        .await
        .as_ref()
        .unwrap()
        .store()
        .import_exported_room_keys(keys, |_, _| {})
        .await
        .unwrap();

    for (id, mention) in [
        ("$late-encrypted-plain", false),
        ("$late-encrypted-mention", true),
    ] {
        let resolved = owner
            .decide_observed(request(room_id.as_str(), Some(id)))
            .await
            .expect("same ciphertext resolves through the SDK after native key import");
        assert_eq!(resolved.decision, "show");
        assert_eq!(
            resolved.highlight, mention,
            "SDK plaintext push rules own highlight"
        );
        assert_eq!(
            resolved.sound, mention,
            "SDK plaintext push rules own sound"
        );
        let candidate = resolved
            .candidate
            .expect("resolved notification carries a candidate");
        assert!(
            candidate.is_encrypted,
            "Core reports the encrypted room flag"
        );
        assert_eq!(candidate.event_id.as_deref(), Some(id));
        let duplicate = owner
            .decide_observed(request(room_id.as_str(), Some(id)))
            .await
            .unwrap();
        assert_eq!(duplicate.reason.as_deref(), Some("duplicate-event"));
    }
    assert_eq!(owner.pending_count().unwrap(), 2);
}

#[tokio::test]
async fn focus_changes_re_decide_the_same_event_without_consuming_dedup() {
    let (_server, client, _f, _own) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).expect("owner binds session");

    // The renderer reports focus; Core suppresses even a highlight while the
    // room is on screen and does not remember the event as seen.
    owner.set_focused_room(Some(ROOM_ID)).unwrap();
    let focused = owner
        .decide_observed(request(ROOM_ID, Some("$mention")))
        .await
        .expect("focused decision");
    assert_eq!(focused.decision, "suppress");
    assert_eq!(focused.reason.as_deref(), Some("focused-room"));
    assert_eq!(owner.pending_count().unwrap(), 0);

    // Another room in focus does not shield this one.
    owner.set_focused_room(Some("!other:example.org")).unwrap();
    let elsewhere = owner
        .decide_observed(request(ROOM_ID, Some("$plain")))
        .await
        .expect("unfocused decision");
    assert_eq!(elsewhere.decision, "show");
    assert!(!elsewhere.highlight);

    // Once focus clears, the same mention the focus suppressed still shows
    // with the SDK highlight and sound; only the shown outcome consumes dedup.
    owner.set_focused_room(None).unwrap();
    let shown = owner
        .decide_observed(request(ROOM_ID, Some("$mention")))
        .await
        .expect("cleared focus decision");
    assert_eq!(shown.decision, "show");
    assert!(shown.highlight && shown.sound);
    let candidate_id = shown.candidate.unwrap().candidate_id;
    assert_eq!(owner.pending_count().unwrap(), 2);

    // The platform reports the OS receipt with its acknowledgement; a failed
    // delivery is counted, releases the candidate, and is not retried.
    assert!(owner
        .dismiss(&candidate_id, Some(NotificationDeliveryOutcome::Failed))
        .unwrap());
    assert_eq!(owner.pending_count().unwrap(), 1);
    assert_eq!(owner.delivery_ledger().unwrap().failed, 1);
    let after_failure = owner
        .decide_observed(request(ROOM_ID, Some("$mention")))
        .await
        .expect("post-failure decision");
    assert_eq!(after_failure.reason.as_deref(), Some("duplicate-event"));

    // Malformed focus is rejected and the previous focus is kept.
    assert!(owner.set_focused_room(Some("not-a-room")).is_err());
    let still_clear = owner
        .decide_observed(request(ROOM_ID, Some("$plain")))
        .await
        .expect("dedup still owned by the index");
    assert_eq!(still_clear.reason.as_deref(), Some("duplicate-event"));
}

/// The observation stream is the live route into the decision owner: every
/// message-like event the SDK sync delivers for another sender inside the
/// recency window is pushed once to the shell sink; own events, edits, and
/// replayed history are not. The renderer never scans timelines for this.
#[tokio::test]
async fn synced_messages_reach_the_observation_stream_and_then_the_decision_owner() {
    use std::sync::{Arc, Mutex};
    use std::time::{SystemTime, UNIX_EPOCH};
    use synara_core::app::notifications::{
        NativeNotificationObservationOwner, NOTIFICATION_OBSERVATION_WINDOW_MS,
    };

    let server = MatrixMockServer::new().await;
    let client = server.client_builder().build().await;
    let room_id = room_id!("!push-rules:example.org");
    let own_user_id = client.user_id().unwrap().to_owned();
    let f = EventFactory::new().room(room_id);
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64;

    let observed = Arc::new(Mutex::new(Vec::new()));
    let sink = observed.clone();
    let owner = NativeNotificationObservationOwner::start(
        &client,
        Arc::new(move |observation| sink.lock().unwrap().push(observation)),
        7,
    )
    .expect("observation owner binds session");
    assert_eq!(owner.session_generation(), 7);

    server
        .sync_room(
            &client,
            JoinedRoomBuilder::new(room_id)
                .add_state_event(f.create(&own_user_id, RoomVersionId::V11))
                .add_state_event(f.member(&own_user_id).display_name("Me"))
                .add_state_event(f.member(User::Bob).display_name("Bob"))
                .add_state_event(f.member(User::Carol).display_name("Carol"))
                .add_timeline_event(
                    f.text_msg("replayed history")
                        .sender(User::Bob)
                        .server_ts(now_ms - NOTIFICATION_OBSERVATION_WINDOW_MS - 60_000)
                        .event_id(event_id!("$history")),
                )
                .add_timeline_event(
                    f.text_msg("hello everyone")
                        .sender(User::Bob)
                        .server_ts(now_ms)
                        .event_id(event_id!("$live")),
                )
                .add_timeline_event(
                    f.text_msg("my own message")
                        .sender(&own_user_id)
                        .server_ts(now_ms)
                        .event_id(event_id!("$own")),
                )
                .add_timeline_event(
                    f.text_msg("* edited")
                        .sender(User::Bob)
                        .server_ts(now_ms)
                        .edit(
                            event_id!("$live"),
                            ruma::events::room::message::RoomMessageEventContent::text_plain(
                                "edited",
                            )
                            .into(),
                        )
                        .event_id(event_id!("$edit")),
                ),
        )
        .await;
    server.mock_room_state_encryption().plain().mount().await;

    let observations = observed.lock().unwrap().clone();
    assert_eq!(
        observations.len(),
        1,
        "exactly the live message from another sender is observed"
    );
    let live = &observations[0];
    assert_eq!(live.session_generation, 7);
    assert_eq!(live.room_id, ROOM_ID);
    assert_eq!(live.event_id, "$live");
    assert_eq!(live.sender, User::Bob.as_str());
    assert_eq!(live.event_type, "m.room.message");
    assert!(
        live.agent_approval.is_none(),
        "ordinary messages have no approval classification"
    );
    let wire = serde_json::to_value(live).unwrap();
    assert!(
        wire.get("body").is_none(),
        "raw plaintext is retired from observations"
    );

    // The observation is exactly what the renderer hands back to the
    // decision owner; the SDK push rules still decide.
    let decisions = NativeNotificationDecisionOwner::new(&client, 7).expect("owner binds session");
    let readback = decisions
        .decide_observed(request(&live.room_id, Some(&live.event_id)))
        .await
        .expect("observed event decides");
    assert_eq!(readback.decision, "show");

    // A retired owner stops emitting before its SDK handler is dropped.
    owner.retire();
    server
        .sync_room(
            &client,
            JoinedRoomBuilder::new(room_id).add_timeline_event(
                f.text_msg("after logout")
                    .sender(User::Bob)
                    .server_ts(now_ms)
                    .event_id(event_id!("$after")),
            ),
        )
        .await;
    assert_eq!(observed.lock().unwrap().len(), 1);
}

#[tokio::test]
async fn agent_policy_uses_sdk_sender_and_synced_account_preferences() {
    use synara_core::app::notifications::{
        AgentNotificationPreferences, AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,
    };
    let (server, client, f, _) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).unwrap();
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64;
    let preferences = AgentNotificationPreferences {
        agent_user_ids: vec![User::Bob.as_str().to_owned()],
        notify_tool_activity: false,
        notify_commentary: false,
        ..Default::default()
    };
    server.mock_sync().ok_and_run(&client, |builder| {
        builder.add_custom_global_account_data(serde_json::json!({"type":AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,"content":preferences}));
        builder.add_joined_room(JoinedRoomBuilder::new(room_id!("!push-rules:example.org"))
            .add_timeline_event(f.text_msg("**🛠 Tool activity (7 updates)**\n\n1. terminal").sender(User::Bob).event_id(event_id!("$agent-tools")))
            .add_timeline_event(f.text_msg("🛠 Tool activity (1 update)\n💻 terminal").sender(User::Bob).event_id(event_id!("$agent-tools-raw")))
            .add_timeline_event(f.text_msg("**💬 Commentary (1 update)**\n\n1. Checking").sender(User::Bob).event_id(event_id!("$agent-commentary")))
            .add_timeline_event(f.text_msg("**🛠 Tool activity (7 updates)**\n\n1. terminal").sender(User::Carol).event_id(event_id!("$human-tools")))
            .add_timeline_event(f.text_msg("Yes. The vLLM answers are saved.").sender(User::Bob).event_id(event_id!("$agent-final"))));
    }).await;
    assert!(!owner
        .agent_notification_event_allowed(ROOM_ID, "$agent-tools")
        .await
        .unwrap());
    assert!(owner
        .agent_notification_event_allowed(ROOM_ID, "$human-tools")
        .await
        .unwrap());
    assert_eq!(owner.pending_count().unwrap(), 0);
    assert_eq!(
        owner.delivery_ledger().unwrap(),
        synara_core::app::notifications::NotificationDeliveryLedger::default()
    );
    for id in ["$agent-tools", "$agent-tools-raw", "$agent-commentary"] {
        let result = owner
            .decide_observed(request(ROOM_ID, Some(id)))
            .await
            .unwrap();
        assert_eq!(result.reason.as_deref(), Some("agent-policy"));
    }
    for id in ["$human-tools", "$agent-final"] {
        assert_eq!(
            owner
                .decide_observed(request(ROOM_ID, Some(id)))
                .await
                .unwrap()
                .decision,
            "show"
        );
    }

    let disabled = AgentNotificationPreferences {
        agent_user_ids: vec![User::Bob.as_str().to_owned()],
        notify_tool_activity: false,
        notify_commentary: false,
        notify_final_responses: false,
        ..Default::default()
    };
    server.mock_sync().ok_and_run(&client, |builder| {
        builder.add_custom_global_account_data(serde_json::json!({"type":AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,"content":disabled}));
        builder.add_joined_room(JoinedRoomBuilder::new(room_id!("!push-rules:example.org")).add_timeline_event(f.text_msg("Approval Required: Dangerous Command\necho hello").sender(User::Bob).server_ts(now).event_id(event_id!("$approval-all-categories-off"))));
    }).await;
    assert!(owner
        .agent_notification_event_allowed(ROOM_ID, "$approval-all-categories-off")
        .await
        .unwrap());
    let approval = owner
        .decide_observed(request(ROOM_ID, Some("$approval-all-categories-off")))
        .await
        .unwrap();
    assert_eq!(approval.decision, "show");
    assert_eq!(
        approval.candidate.unwrap().kind,
        synara_core::dto::NotificationKind::AgentApproval
    );
}

#[tokio::test]
async fn confirmed_save_applies_before_sync_and_same_value_remote_reset_wins() {
    use synara_core::app::notifications::{
        AgentNotificationPreferences, AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,
    };
    use wiremock::{
        matchers::{method, path},
        Mock, ResponseTemplate,
    };
    let (server, client, f, _) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).unwrap();
    let preferences = AgentNotificationPreferences {
        agent_user_ids: vec![User::Bob.as_str().to_owned()],
        notify_tool_activity: false,
        ..Default::default()
    };
    let account_path = format!(
        "/_matrix/client/v3/user/{}/account_data/{}",
        client.user_id().unwrap(),
        AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE
    );
    Mock::given(method("PUT"))
        .and(path(&account_path))
        .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({})))
        .expect(1)
        .mount(server.server())
        .await;
    Mock::given(method("GET"))
        .and(path(&account_path))
        .respond_with(ResponseTemplate::new(200).set_body_json(&preferences))
        .expect(1)
        .mount(server.server())
        .await;
    let saved = owner
        .agent_notification_preferences_set(preferences.clone())
        .await
        .unwrap();
    assert_eq!(saved, preferences);
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_joined_room(
                JoinedRoomBuilder::new(room_id!("!push-rules:example.org")).add_timeline_event(
                    f.text_msg("🛠 Tool activity (1 update)\nterminal")
                        .sender(User::Bob)
                        .event_id(event_id!("$before-pref-sync")),
                ),
            );
        })
        .await;
    assert_eq!(
        owner
            .decide_observed(request(ROOM_ID, Some("$before-pref-sync")))
            .await
            .unwrap()
            .reason
            .as_deref(),
        Some("agent-policy")
    );
    // Another device resets to absent-settings defaults: same as the original cache.
    server.mock_sync().ok_and_run(&client, |builder| {
        builder.add_custom_global_account_data(serde_json::json!({"type":AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,"content":AgentNotificationPreferences::default()}));
        builder.add_joined_room(JoinedRoomBuilder::new(room_id!("!push-rules:example.org")).add_timeline_event(f.text_msg("🛠 Tool activity (1 update)\nterminal").sender(User::Bob).event_id(event_id!("$after-remote-reset"))));
    }).await;
    assert_eq!(
        owner
            .decide_observed(request(ROOM_ID, Some("$after-remote-reset")))
            .await
            .unwrap()
            .decision,
        "show"
    );
}

#[tokio::test]
async fn snapshot_refetches_when_sync_overlaps_an_older_server_response() {
    use std::sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    };
    use synara_core::app::notifications::{
        AgentNotificationPreferences, AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,
    };
    use wiremock::{
        matchers::{method, path},
        Mock, ResponseTemplate,
    };
    let (server, client, _, _) = synced_group_room().await;
    let owner = Arc::new(NativeNotificationDecisionOwner::new(&client, 7).unwrap());
    let old = AgentNotificationPreferences {
        agent_user_ids: vec![User::Bob.as_str().to_owned()],
        notify_tool_activity: false,
        ..Default::default()
    };
    let newer = AgentNotificationPreferences {
        agent_user_ids: vec![User::Bob.as_str().to_owned()],
        notify_commentary: false,
        ..Default::default()
    };
    let expected = newer.clone();
    let requests = Arc::new(AtomicUsize::new(0));
    let seen = requests.clone();
    let started = Arc::new(tokio::sync::Notify::new());
    let signal = started.clone();
    let account_path = format!(
        "/_matrix/client/v3/user/{}/account_data/{}",
        client.user_id().unwrap(),
        AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE
    );
    Mock::given(method("GET"))
        .and(path(account_path))
        .respond_with(move |_: &wiremock::Request| {
            if seen.fetch_add(1, Ordering::SeqCst) == 0 {
                signal.notify_one();
                ResponseTemplate::new(200)
                    .set_body_json(&old)
                    .set_delay(std::time::Duration::from_millis(200))
            } else {
                ResponseTemplate::new(200).set_body_json(&newer)
            }
        })
        .expect(2)
        .mount(server.server())
        .await;
    let fetch_owner = owner.clone();
    let fetch =
        tokio::spawn(async move { fetch_owner.agent_notification_preferences_snapshot().await });
    started.notified().await;
    server.mock_sync().ok_and_run(&client,|builder| {builder.add_custom_global_account_data(serde_json::json!({"type":AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,"content":expected}));}).await;
    assert_eq!(fetch.await.unwrap().unwrap(), expected);
    assert_eq!(requests.load(Ordering::SeqCst), 2);
}

fn approval_request(event_id: &str) -> NativeNotificationDecideRequest {
    NativeNotificationDecideRequest {
        room_id: ROOM_ID.to_owned(),
        event_id: Some(event_id.to_owned()),
        kind: "agent_approval".to_owned(),
        title: "Approval Required: Dangerous Command".to_owned(),
        body: "Reason: renderer text with a command".to_owned(),
        route: None,
        suppress_if_focused_room: false,
    }
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64
}

fn muted_room_rules(own_user_id: &OwnedUserId) -> Ruleset {
    let mut muted = Ruleset::server_default(own_user_id);
    muted
        .insert(
            NewPushRule::Override(NewConditionalPushRule::new(
                ROOM_ID.to_owned(),
                vec![PushCondition::EventMatch(EventMatchConditionData::new(
                    "room_id".to_owned(),
                    ROOM_ID.to_owned(),
                ))],
                vec![],
            )),
            None,
            None,
        )
        .unwrap();
    muted
}

#[tokio::test]
async fn approvals_without_an_agent_list_follow_push_rules_and_name_the_room() {
    let (server, client, f, own_user_id) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).unwrap();
    let now = now_ms();
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_joined_room(
                JoinedRoomBuilder::new(room_id!("!push-rules:example.org")).add_timeline_event(
                    f.text_msg("Approval Required: Dangerous Command\necho hello")
                        .sender(User::Carol)
                        .server_ts(now)
                        .event_id(event_id!("$approval-loud")),
                ),
            );
        })
        .await;
    let loud = owner
        .decide_observed(approval_request("$approval-loud"))
        .await
        .unwrap();
    assert_eq!(loud.decision, "show");
    let candidate = loud.candidate.unwrap();
    assert_eq!(
        candidate.kind,
        synara_core::dto::NotificationKind::AgentApproval
    );
    assert_eq!(candidate.title, "Approval Required: Dangerous Command");
    assert!(
        candidate.body.starts_with("Review a request in ")
            && candidate.body != "Review a request in Synara.",
        "the urgent alert names the room: {}",
        candidate.body
    );

    // A muted room never raises an approval alert from an unlisted sender.
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_custom_global_account_data(push_rules_account_data(&muted_room_rules(
                &own_user_id,
            )));
            builder.add_joined_room(
                JoinedRoomBuilder::new(room_id!("!push-rules:example.org")).add_timeline_event(
                    f.text_msg("Approval Required: Dangerous Command\necho hello")
                        .sender(User::Carol)
                        .server_ts(now)
                        .event_id(event_id!("$approval-muted")),
                ),
            );
        })
        .await;
    let muted = owner
        .decide_observed(approval_request("$approval-muted"))
        .await
        .unwrap();
    assert_eq!(muted.decision, "suppress");
    assert_eq!(muted.reason.as_deref(), Some("push-rules-no-notify"));
}

#[tokio::test]
async fn a_configured_agent_list_gates_approval_senders_and_may_bypass_mute() {
    use synara_core::app::notifications::{
        AgentNotificationPreferences, AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,
    };
    let (server, client, f, own_user_id) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).unwrap();
    let now = now_ms();
    let preferences = AgentNotificationPreferences {
        agent_user_ids: vec![User::Bob.as_str().to_owned()],
        ..Default::default()
    };
    server.mock_sync().ok_and_run(&client, |builder| {
        builder.add_custom_global_account_data(serde_json::json!({"type":AGENT_NOTIFICATION_PREFERENCES_EVENT_TYPE,"content":preferences}));
        builder.add_joined_room(JoinedRoomBuilder::new(room_id!("!push-rules:example.org"))
            .add_timeline_event(f.text_msg("Approval Required: Dangerous Command\nrm -rf /").sender(User::Carol).server_ts(now).event_id(event_id!("$impostor")))
            .add_timeline_event(f.text_msg("Approval Required: Dangerous Command\necho ok").sender(User::Bob).server_ts(now).event_id(event_id!("$agent"))));
    }).await;

    // Someone off the list gets an ordinary, push-rule-governed message with
    // none of the renderer's approval text.
    let impostor = owner
        .decide_observed(approval_request("$impostor"))
        .await
        .unwrap();
    assert_eq!(impostor.decision, "show");
    let candidate = impostor.candidate.unwrap();
    assert_eq!(candidate.kind, synara_core::dto::NotificationKind::Message);
    assert_eq!(candidate.body, "New message");
    assert!(!candidate.title.contains("Approval"));

    let agent = owner
        .decide_observed(approval_request("$agent"))
        .await
        .unwrap();
    assert_eq!(
        agent.candidate.unwrap().kind,
        synara_core::dto::NotificationKind::AgentApproval
    );

    // In a muted room the listed agent still alerts; anyone else is silent.
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            builder.add_custom_global_account_data(push_rules_account_data(&muted_room_rules(
                &own_user_id,
            )));
            builder.add_joined_room(
                JoinedRoomBuilder::new(room_id!("!push-rules:example.org"))
                    .add_timeline_event(
                        f.text_msg("Approval Required: Dangerous Command\nrm -rf /")
                            .sender(User::Carol)
                            .server_ts(now)
                            .event_id(event_id!("$impostor-muted")),
                    )
                    .add_timeline_event(
                        f.text_msg("Approval Required: Dangerous Command\necho ok")
                            .sender(User::Bob)
                            .server_ts(now)
                            .event_id(event_id!("$agent-muted")),
                    ),
            );
        })
        .await;
    let impostor_muted = owner
        .decide_observed(approval_request("$impostor-muted"))
        .await
        .unwrap();
    assert_eq!(impostor_muted.decision, "suppress");
    assert_eq!(
        impostor_muted.reason.as_deref(),
        Some("push-rules-no-notify")
    );
    let agent_muted = owner
        .decide_observed(approval_request("$agent-muted"))
        .await
        .unwrap();
    assert_eq!(agent_muted.decision, "show");
    assert_eq!(
        agent_muted.candidate.unwrap().kind,
        synara_core::dto::NotificationKind::AgentApproval
    );
}

#[tokio::test]
async fn urgent_approval_alerts_are_rate_limited_per_room() {
    use synara_core::app::notifications::APPROVAL_ALERTS_PER_ROOM_PER_WINDOW;
    let (server, client, f, _) = synced_group_room().await;
    let owner = NativeNotificationDecisionOwner::new(&client, 7).unwrap();
    let now = now_ms();
    let ids: Vec<ruma::OwnedEventId> = (0..=APPROVAL_ALERTS_PER_ROOM_PER_WINDOW)
        .map(|index| ruma::EventId::parse(format!("$flood-{index}")).unwrap())
        .collect();
    server
        .mock_sync()
        .ok_and_run(&client, |builder| {
            let mut room = JoinedRoomBuilder::new(room_id!("!push-rules:example.org"));
            for id in &ids {
                room = room.add_timeline_event(
                    f.text_msg("Approval Required: Dangerous Command\necho hello")
                        .sender(User::Carol)
                        .server_ts(now)
                        .event_id(id),
                );
            }
            builder.add_joined_room(room);
        })
        .await;

    // A retried decision for an already shown prompt does not spend budget.
    let first = owner
        .decide_observed(approval_request(ids[0].as_str()))
        .await
        .unwrap();
    assert_eq!(
        first.candidate.unwrap().kind,
        synara_core::dto::NotificationKind::AgentApproval
    );
    let retry = owner
        .decide_observed(approval_request(ids[0].as_str()))
        .await
        .unwrap();
    assert_eq!(retry.reason.as_deref(), Some("duplicate-event"));

    let mut kinds = Vec::new();
    for id in &ids[1..] {
        let readback = owner
            .decide_observed(approval_request(id.as_str()))
            .await
            .unwrap();
        assert_eq!(readback.decision, "show");
        kinds.push(readback.candidate.unwrap().kind);
    }
    let urgent = kinds
        .iter()
        .filter(|kind| **kind == synara_core::dto::NotificationKind::AgentApproval)
        .count();
    assert_eq!(urgent + 1, APPROVAL_ALERTS_PER_ROOM_PER_WINDOW);
    assert_eq!(
        kinds.last(),
        Some(&synara_core::dto::NotificationKind::Message),
        "the prompt over budget is delivered as an ordinary message"
    );
}
