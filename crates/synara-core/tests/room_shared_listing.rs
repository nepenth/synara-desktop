//! In-room shared listing (links and attachments) against `/messages`.
//!
//! One call reads a bounded number of pages and hands back a token; the next
//! call carries on from it until the range's start is met.

use matrix_sdk::ruma::{room_id, user_id, EventId};
use matrix_sdk::test_utils::mocks::{MatrixMockServer, RoomMessagesResponseTemplate};
use matrix_sdk_test::{event_factory::EventFactory, JoinedRoomBuilder};
use synara_core::app::search::{list_room_shared, MatrixMessageSearchResult};

fn rows(result: &MatrixMessageSearchResult) -> Vec<(String, Vec<String>)> {
    result
        .groups
        .iter()
        .flat_map(|group| group.items.iter())
        .map(|item| (item.event_id.clone(), item.links.clone()))
        .collect()
}

#[tokio::test]
async fn walks_history_page_by_page_until_the_range_start() {
    let server = MatrixMockServer::new().await;
    let client = server.client_builder().build().await;

    let room_id = room_id!("!links:localhost");
    let f = EventFactory::new()
        .room(room_id)
        .sender(user_id!("@user_id:localhost"));
    let id = |value: &str| EventId::parse(value).expect("event id");
    let from_ts = 1_700_000_000_000_u64;
    let to_ts = 1_700_000_900_000_u64;

    server
        .sync_room(&client, JoinedRoomBuilder::new(room_id))
        .await;
    server.mock_room_state_encryption().plain().mount().await;

    // The second page first: the most specific match wins.
    server
        .mock_room_messages()
        .match_from("t1")
        .ok(RoomMessagesResponseTemplate::default()
            .events(vec![
                f.text_msg("docs moved to https://docs.example/guide.")
                    .event_id(&id("$older:localhost"))
                    .server_ts(from_ts + 1_000)
                    .into_raw_timeline(),
                f.text_msg("https://before.example")
                    .event_id(&id("$before:localhost"))
                    .server_ts(from_ts - 1_000)
                    .into_raw_timeline(),
            ])
            .end_token("t2"))
        .mock_once()
        .mount()
        .await;
    server
        .mock_room_messages()
        .ok(RoomMessagesResponseTemplate::default()
            .events(vec![
                f.text_msg("build is at https://ci.example/run/42 now")
                    .event_id(&id("$newest:localhost"))
                    .server_ts(from_ts + 5_000)
                    .into_raw_timeline(),
                f.text_msg("no link here")
                    .event_id(&id("$plain:localhost"))
                    .server_ts(from_ts + 4_000)
                    .into_raw_timeline(),
            ])
            .end_token("t1"))
        .mock_once()
        .mount()
        .await;

    let result = list_room_shared(&client, room_id.as_str(), from_ts, to_ts, None)
        .await
        .expect("listing")
        .result;

    assert_eq!(
        rows(&result),
        vec![
            (
                "$newest:localhost".to_owned(),
                vec!["https://ci.example/run/42".to_owned()]
            ),
            (
                "$older:localhost".to_owned(),
                vec!["https://docs.example/guide".to_owned()]
            ),
        ]
    );
    assert_eq!(
        result.groups[0].items[1].body,
        "docs moved to https://docs.example/guide."
    );
    // The range's start was met: nothing left to ask for.
    assert_eq!(result.next_token, None);
    assert_eq!(result.scanned_to_ts, Some(from_ts - 1_000));
}

#[tokio::test]
async fn hands_back_a_token_when_history_goes_on_and_resumes_from_it() {
    let server = MatrixMockServer::new().await;
    let client = server.client_builder().build().await;

    let room_id = room_id!("!more:localhost");
    let f = EventFactory::new()
        .room(room_id)
        .sender(user_id!("@user_id:localhost"));
    let ts = 1_700_000_100_000_u64;

    server
        .sync_room(&client, JoinedRoomBuilder::new(room_id))
        .await;
    server.mock_room_state_encryption().plain().mount().await;
    // Every page says there is more: the call stops at its page budget.
    server
        .mock_room_messages()
        .match_from("resume")
        .ok(RoomMessagesResponseTemplate::default().events(vec![f
            .text_msg("https://resumed.example")
            .event_id(&EventId::parse("$resumed:localhost").expect("event id"))
            .server_ts(ts)
            .into_raw_timeline()]))
        .mount()
        .await;
    server
        .mock_room_messages()
        .match_from("again")
        .ok(RoomMessagesResponseTemplate::default().end_token("again"))
        .mount()
        .await;
    server
        .mock_room_messages()
        .ok(RoomMessagesResponseTemplate::default().end_token("again"))
        .mount()
        .await;

    // A token that does not advance ends the walk instead of looping.
    let stuck = list_room_shared(&client, room_id.as_str(), 0, u64::MAX, None)
        .await
        .expect("listing")
        .result;
    assert_eq!(stuck.next_token, None);
    assert!(stuck.groups.is_empty());

    // No end token: the room's first message was reached.
    let resumed = list_room_shared(&client, room_id.as_str(), 0, u64::MAX, Some("resume"))
        .await
        .expect("listing")
        .result;
    assert_eq!(resumed.next_token, None);
    assert_eq!(
        rows(&resumed),
        vec![(
            "$resumed:localhost".to_owned(),
            vec!["https://resumed.example".to_owned()]
        )]
    );

    assert_eq!(
        list_room_shared(&client, room_id.as_str(), 0, u64::MAX, Some("bad token"))
            .await
            .err(),
        Some("v-search.invalid-token")
    );
    assert_eq!(
        list_room_shared(&client, room_id.as_str(), 5, 1, None)
            .await
            .err(),
        Some("v-search.invalid-range")
    );
}

#[tokio::test]
async fn an_image_row_gets_an_opaque_handle_the_owner_resolves() {
    use matrix_sdk::ruma::mxc_uri;
    use std::sync::Arc;
    use synara_core::app::timeline::NativeTimelineOwner;

    let server = MatrixMockServer::new().await;
    let client = server.client_builder().build().await;

    let room_id = room_id!("!pictures:localhost");
    let f = EventFactory::new()
        .room(room_id)
        .sender(user_id!("@user_id:localhost"));

    server
        .sync_room(&client, JoinedRoomBuilder::new(room_id))
        .await;
    server.mock_room_state_encryption().plain().mount().await;
    server
        .mock_room_messages()
        .ok(RoomMessagesResponseTemplate::default().events(vec![
            f.image(
                "board.png".to_owned(),
                mxc_uri!("mxc://localhost/board").to_owned(),
            )
            .event_id(&EventId::parse("$image:localhost").expect("event id"))
            .server_ts(1_700_000_000_000_u64)
            .into_raw_timeline(),
            f.text_msg("https://docs.example/a")
                .event_id(&EventId::parse("$link:localhost").expect("event id"))
                .server_ts(1_699_999_000_000_u64)
                .into_raw_timeline(),
        ]))
        .mount()
        .await;

    let owner = NativeTimelineOwner::new(&client, Arc::new(|_| {}), 7);
    let result = owner
        .list_room_shared(room_id.as_str(), 0, u64::MAX, None)
        .await
        .expect("listing");

    let items = &result.groups[0].items;
    assert_eq!(items.len(), 2);
    let attachment = items[0].attachment.as_ref().expect("image attachment");
    assert_eq!(attachment.kind, "image");
    assert_eq!(attachment.filename, "board.png");
    let handle = attachment.preview_handle.as_deref().expect("handle");
    assert!(handle.starts_with("timeline-media-"));
    assert!(!handle.contains("board"));
    assert!(owner.resolve_media(handle).await.is_some());
    assert!(items[1].attachment.is_none());

    // The same picture listed again keeps its handle.
    let again = owner
        .list_room_shared(room_id.as_str(), 0, u64::MAX, None)
        .await
        .expect("listing");
    assert_eq!(
        again.groups[0].items[0]
            .attachment
            .as_ref()
            .and_then(|attachment| attachment.preview_handle.as_deref()),
        Some(handle)
    );
}
