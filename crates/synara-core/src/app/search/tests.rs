//! Unit tests for P6.8 search session.

use super::*;
use super::{listing, live};
use crate::dto::{SearchResult, SearchResultItem};
use crate::transport::MatrixIpcErrorCategory;

fn item(event: &str, room: &str) -> SearchResultItem {
    SearchResultItem {
        event_id: event.into(),
        room_id: room.into(),
        origin_server_ts: Some(1),
        sender: Some("@a:example.org".into()),
        snippet: Some("hi".into()),
    }
}

fn page(query: &str, events: &[&str]) -> SearchResult {
    SearchResult {
        query: query.into(),
        room_id: None,
        results: events.iter().map(|e| item(e, "!r:example.org")).collect(),
        next_batch: Some("b1".into()),
        total_count: Some(events.len() as u32),
    }
}

#[test]
fn begin_apply_snapshot() {
    let mut s = SearchSession::new(1);
    let rid = s.begin("hello", None).unwrap();
    assert_eq!(s.state(), SearchState::InFlight);
    assert!(s
        .apply_page(rid, page("hello", &["$e1", "$e2"]), false)
        .unwrap());
    assert_eq!(s.state(), SearchState::Ready);
    assert_eq!(s.items().len(), 2);
    let snap = s.to_result();
    assert_eq!(snap.query, "hello");
    assert_eq!(snap.results.len(), 2);
    assert_eq!(snap.next_batch.as_deref(), Some("b1"));
}

#[test]
fn stale_request_ignored() {
    let mut s = SearchSession::new(1);
    let r1 = s.begin("a", None).unwrap();
    let r2 = s.begin("b", None).unwrap();
    assert_ne!(r1, r2);
    assert!(!s.apply_page(r1, page("a", &["$old"]), false).unwrap());
    assert!(s.apply_page(r2, page("b", &["$new"]), false).unwrap());
    assert_eq!(s.items().len(), 1);
    assert_eq!(s.items()[0].event_id, "$new");
}

#[test]
fn cancel_blocks_apply() {
    let mut s = SearchSession::new(1);
    let rid = s.begin("q", None).unwrap();
    s.cancel();
    assert_eq!(s.state(), SearchState::Cancelled);
    let err = s.apply_page(rid, page("q", &["$e"]), false).unwrap_err();
    assert_eq!(err.diagnostic_id(), "p6.8-apply-after-cancel");
    assert_eq!(err.category(), MatrixIpcErrorCategory::Cancellation);
}

#[test]
fn append_dedup_and_cap() {
    let mut s = SearchSession::new(1);
    let rid = s.begin("q", None).unwrap();
    s.apply_page(rid, page("q", &["$e1"]), false).unwrap();
    s.apply_page(rid, page("q", &["$e1", "$e2"]), true).unwrap();
    assert_eq!(s.items().len(), 2);
}

#[test]
fn validation() {
    let mut s = SearchSession::new(1);
    assert!(s.begin("", None).is_err());
    assert!(s.begin("q", Some("bad".into())).is_err());
    let rid = s.begin("q", Some("!r:example.org".into())).unwrap();
    let bad = SearchResult {
        query: "other".into(),
        room_id: None,
        results: vec![item("$e", "!r:example.org")],
        next_batch: None,
        total_count: None,
    };
    assert!(s.apply_page(rid, bad, false).is_err());
}

#[test]
fn fail_and_retire() {
    let mut s = SearchSession::new(2);
    let rid = s.begin("q", None).unwrap();
    assert!(s.fail(rid, "p6.8-homeserver").unwrap());
    assert_eq!(s.state(), SearchState::Failed);
    assert_eq!(s.failure_diagnostic_id(), Some("p6.8-homeserver"));
    s.retire_generation(3);
    assert_eq!(s.session_generation(), 3);
    assert_eq!(s.state(), SearchState::Idle);
}

#[test]
fn message_search_validates_without_echo() {
    assert_eq!(parse_message_search_term("   ").unwrap(), None);
    let too_long = "t".repeat(MAX_MESSAGE_SEARCH_TERM_CHARS + 1);
    assert_eq!(
        parse_message_search_term(&too_long).unwrap_err(),
        "v-search.term-too-long"
    );
    assert_eq!(
        parse_message_search_term("access_token=syt_secret").unwrap_err(),
        "v-search.invalid-term"
    );
    assert_eq!(
        parse_message_search_rooms(Some(&["not-a-room".into()])).unwrap_err(),
        "v-search.invalid-room"
    );
    assert_eq!(
        parse_message_search_senders(Some(&["not-a-user".into()])).unwrap_err(),
        "v-search.invalid-sender"
    );
    assert_eq!(
        parse_message_search_order(Some("oldest")).unwrap_err(),
        "v-search.invalid-order"
    );
    assert_eq!(
        parse_message_search_next_token(Some("syt_secret")).unwrap_err(),
        "v-search.invalid-token"
    );
    assert_eq!(
        parse_message_search_term("hello").unwrap().as_deref(),
        Some("hello")
    );
    parse_message_search_order(None).expect("omitted order is rank");
    parse_message_search_order(Some("rank")).expect("rank is accepted");
    parse_message_search_order(Some("recent")).expect("recent is accepted as rank");
    let secret_token = parse_message_search_next_token(Some("syt_secret")).unwrap_err();
    assert_eq!(secret_token, "v-search.invalid-token");
    assert!(!secret_token.contains("syt_"));
}

#[cfg(feature = "search-index")]
#[test]
fn message_search_offset_tokens_are_decimal_without_echo() {
    assert_eq!(parse_message_search_offset(None).unwrap(), 0);
    assert_eq!(parse_message_search_offset(Some("20")).unwrap(), 20);
    assert_eq!(
        parse_message_search_next_token(Some("20"))
            .unwrap()
            .as_deref(),
        Some("20")
    );
    let invalid = parse_message_search_next_token(Some("nb-secret")).unwrap_err();
    assert_eq!(invalid, "v-search.invalid-token");
    assert!(!invalid.contains("nb-secret"));
}

#[test]
fn desktop_index_source_never_sends_search_events() {
    let index = include_str!("index.rs");
    assert!(index.contains("client.search_messages"));
    assert!(!index.contains("search::search_events"));
    assert!(!index.contains("client.send("));
    assert!(!index.contains("/_matrix/client"));
    assert!(!index.contains("UnencryptedDirectory"));
}

#[test]
fn message_search_dto_is_ids_and_snippet_only() {
    let result = MatrixMessageSearchResult {
        next_token: Some("nb1".into()),
        highlights: vec!["hello".into()],
        groups: vec![MatrixMessageSearchGroup {
            room_id: "!r:example.org".into(),
            items: vec![MatrixMessageSearchItem {
                rank: 0.5,
                event_id: "$e".into(),
                sender: "@a:example.org".into(),
                origin_server_ts: 1,
                body: "hello".into(),
                room_id: "!r:example.org".into(),
                msg_type: Some("m.text".into()),
                sender_display_name: None,
                links: Vec::new(),
                attachment: None,
            }],
        }],
        scanned_to_ts: None,
    };
    let json = serde_json::to_value(&result).expect("message search serializes");
    assert_eq!(json["nextToken"], "nb1");
    assert_eq!(json["highlights"][0], "hello");
    assert_eq!(json["groups"][0]["roomId"], "!r:example.org");
    assert_eq!(json["groups"][0]["items"][0]["eventId"], "$e");
    assert_eq!(json["groups"][0]["items"][0]["body"], "hello");
    assert_eq!(json["groups"][0]["items"][0]["msgType"], "m.text");
    assert!(json.get("term").is_none());
    assert!(json.get("search_categories").is_none());
    assert!(json["groups"][0]["items"][0].get("result").is_none());
    assert!(json["groups"][0]["items"][0].get("event").is_none());
    assert!(json["groups"][0]["items"][0].get("content").is_none());
}

#[test]
fn map_hit_event_preserves_known_msg_type_and_skips_garbage() {
    let image = live::map_hit_event_from_json(
        1.0,
        None,
        serde_json::json!({
            "event_id": "$img",
            "sender": "@a:example.org",
            "origin_server_ts": 1_700_000_000_000_u64,
            "room_id": "!r:example.org",
            "content": { "msgtype": "m.image", "body": "pic.png" }
        }),
    )
    .expect("image hit");
    assert_eq!(image.msg_type.as_deref(), Some("m.image"));
    assert_eq!(image.body, "pic.png");
    assert_eq!(image.origin_server_ts, 1_700_000_000_000);

    let file = live::map_hit_event_from_json(
        1.0,
        None,
        serde_json::json!({
            "event_id": "$file",
            "sender": "@a:example.org",
            "origin_server_ts": 1_700_000_000_001_u64,
            "room_id": "!r:example.org",
            "content": { "msgtype": "m.file", "filename": "notes.pdf" }
        }),
    )
    .expect("file hit");
    assert_eq!(file.msg_type.as_deref(), Some("m.file"));

    let garbage = live::map_hit_event_from_json(
        1.0,
        None,
        serde_json::json!({
            "event_id": "$bad",
            "sender": "@a:example.org",
            "origin_server_ts": 2,
            "room_id": "!r:example.org",
            "content": { "msgtype": "http://evil.example/m.image", "body": "no" }
        }),
    )
    .expect("garbage msgtype still maps the hit");
    assert_eq!(garbage.msg_type, None);

    assert_eq!(live::accept_msg_type("m.video").as_deref(), Some("m.video"));
    assert_eq!(
        live::accept_msg_type("m.poll.start").as_deref(),
        Some("m.poll.start")
    );
    assert!(live::accept_msg_type("not-a-type").is_none());
    assert!(live::accept_msg_type("m.").is_none());
    assert!(live::accept_msg_type(&"m.x".repeat(40)).is_none());
}

#[test]
fn attachment_listing_kind_matches_media_and_files() {
    assert_eq!(
        parse_attachment_listing_kind("media").unwrap(),
        AttachmentListingKind::Media
    );
    assert_eq!(
        parse_attachment_listing_kind("files").unwrap(),
        AttachmentListingKind::Files
    );
    assert_eq!(
        parse_attachment_listing_kind("audio").unwrap_err(),
        "v-search.invalid-listing"
    );
    assert!(listing::msg_type_matches_listing(
        Some("m.image"),
        AttachmentListingKind::Media
    ));
    assert!(listing::msg_type_matches_listing(
        Some("m.video"),
        AttachmentListingKind::Media
    ));
    assert!(!listing::msg_type_matches_listing(
        Some("m.file"),
        AttachmentListingKind::Media
    ));
    assert!(listing::msg_type_matches_listing(
        Some("m.file"),
        AttachmentListingKind::Files
    ));
    assert!(!listing::msg_type_matches_listing(
        Some("m.audio"),
        AttachmentListingKind::Files
    ));
}

#[test]
fn desktop_listing_source_never_sends_search_events() {
    let listing = include_str!("listing.rs");
    assert!(listing.contains("MessagesOptions::backward"));
    assert!(listing.contains("room.messages"));
    assert!(!listing.contains("search::search_events"));
    assert!(!listing.contains("/_matrix/client/v3/search"));
    assert!(!listing.contains("search_homeserver"));
}

#[test]
fn link_extraction_reads_text_and_formatted_links() {
    use super::shared::extract_links;

    assert_eq!(
        extract_links(
            "see https://example.org/a_(b), then (http://Example.com/x?y=1&z=2). Also HTTPS://UP.example/!",
            None
        ),
        vec![
            "https://example.org/a_(b)",
            "http://Example.com/x?y=1&z=2",
            "HTTPS://UP.example/",
        ]
    );
    // Markdown in the text, the same link in the HTML: listed once.
    assert_eq!(
        extract_links(
            "[docs](https://docs.example/guide)",
            Some("<a href=\"https://docs.example/guide\">docs</a>")
        ),
        vec!["https://docs.example/guide"]
    );
    // A label hides the address in the text: the HTML supplies it.
    assert_eq!(
        extract_links(
            "the report",
            Some("the <a href='https://files.example/r?a=1&amp;b=2'>report</a>")
        ),
        vec!["https://files.example/r?a=1&b=2"]
    );
    // Mentions, permalinks, other schemes and bare words are not web links.
    assert!(extract_links(
        "alice: xhttp://no.example mailto:a@b.example http:// https://matrix.to/#/!r:example.org",
        Some("<a href=\"https://matrix.to/#/@alice:example.org\">alice</a> <a href=\"javascript:alert(1)\">x</a>")
    )
    .is_empty());
    assert_eq!(
        extract_links(
            &(0..40)
                .map(|n| format!("https://a.example/{n} "))
                .collect::<String>(),
            None
        )
        .len(),
        super::MAX_LINKS_PER_MESSAGE
    );
    assert!(extract_links(&format!("https://a.example/{}", "x".repeat(3000)), None).is_empty());
}

fn link_message(event_id: &str, ts: u64, content: serde_json::Value) -> serde_json::Value {
    serde_json::json!({
        "type": "m.room.message",
        "event_id": event_id,
        "sender": "@a:example.org",
        "origin_server_ts": ts,
        "content": content,
    })
}

#[test]
fn shared_scan_keeps_the_range_edits_and_drops_reply_quotes() {
    use super::shared::SharedScan;

    let mut scan = SharedScan::new("!r:example.org", 100, 200);
    // Newest first, as `/messages` backward returns them.
    scan.consider_json(link_message(
        "$future",
        250,
        serde_json::json!({ "msgtype": "m.text", "body": "https://late.example" }),
    ));
    scan.consider_json(link_message(
        "$edit",
        190,
        serde_json::json!({
            "msgtype": "m.text",
            "body": "* https://new.example",
            "m.new_content": { "msgtype": "m.text", "body": "https://new.example" },
            "m.relates_to": { "rel_type": "m.replace", "event_id": "$original" }
        }),
    ));
    scan.consider_json(link_message(
        "$reply",
        180,
        serde_json::json!({
            "msgtype": "m.text",
            "body": "> <@b:example.org> https://quoted.example\n> more\n\nmine is https://reply.example.",
            "formatted_body": "<mx-reply><blockquote><a href=\"https://quoted.example\">q</a></blockquote></mx-reply>mine is https://reply.example.",
            "m.relates_to": { "m.in_reply_to": { "event_id": "$x" } }
        }),
    ));
    scan.consider_json(link_message(
        "$original",
        170,
        serde_json::json!({ "msgtype": "m.text", "body": "https://old.example" }),
    ));
    scan.consider_json(link_message(
        "$plain",
        160,
        serde_json::json!({ "msgtype": "m.text", "body": "no links here" }),
    ));
    scan.consider_json(serde_json::json!({
        "type": "m.room.encrypted",
        "event_id": "$utd",
        "sender": "@a:example.org",
        "origin_server_ts": 150,
        "content": { "ciphertext": "https://not-a-link.example" }
    }));
    assert!(!scan.reached_from);
    scan.consider_json(link_message(
        "$old",
        50,
        serde_json::json!({ "msgtype": "m.text", "body": "https://too-old.example" }),
    ));
    assert!(scan.reached_from);

    let result = scan.into_listing(Some("t1".into())).result;
    assert_eq!(result.scanned_to_ts, Some(50));
    assert_eq!(result.groups.len(), 1);
    let items = &result.groups[0].items;
    let rows: Vec<(&str, Vec<&str>)> = items
        .iter()
        .map(|item| {
            (
                item.event_id.as_str(),
                item.links.iter().map(String::as_str).collect(),
            )
        })
        .collect();
    assert_eq!(
        rows,
        vec![
            ("$original", vec!["https://new.example"]),
            ("$reply", vec!["https://reply.example"]),
        ]
    );
    assert_eq!(items[1].body, "mine is https://reply.example.");

    let json = serde_json::to_value(&result).expect("serializes");
    assert_eq!(json["scannedToTs"], 50);
    assert_eq!(json["nextToken"], "t1");
    assert_eq!(
        json["groups"][0]["items"][0]["links"][0],
        "https://new.example"
    );
}

#[test]
fn shared_listing_token_is_bounded_and_single_line() {
    assert_eq!(parse_shared_listing_token(None).unwrap(), None);
    assert_eq!(parse_shared_listing_token(Some("  ")).unwrap(), None);
    assert_eq!(
        parse_shared_listing_token(Some("t12-34_5"))
            .unwrap()
            .as_deref(),
        Some("t12-34_5")
    );
    assert_eq!(
        parse_shared_listing_token(Some("a b")).unwrap_err(),
        "v-search.invalid-token"
    );
    assert_eq!(
        parse_shared_listing_token(Some(&"x".repeat(2000))).unwrap_err(),
        "v-search.invalid-token"
    );
}

#[test]
fn shared_listing_source_never_sends_search_events() {
    let links = include_str!("shared.rs");
    assert!(links.contains("MessagesOptions::backward"));
    assert!(!links.contains("search::search_events"));
    assert!(!links.contains("search_homeserver"));
}

#[test]
fn shared_scan_lists_attachments_with_their_caption_and_preview() {
    use super::shared::SharedScan;

    let mut scan = SharedScan::new("!r:example.org", 0, u64::MAX);
    scan.consider_json(link_message(
        "$image",
        50,
        serde_json::json!({
            "msgtype": "m.image",
            "body": "whiteboard, see https://notes.example/w",
            "filename": "board.jpg",
            "url": "mxc://example.org/full",
            "info": {
                "mimetype": "image/jpeg",
                "size": 204_800,
                "thumbnail_url": "mxc://example.org/thumb",
                "thumbnail_info": { "mimetype": "image/png" }
            }
        }),
    ));
    scan.consider_json(link_message(
        "$encrypted-image",
        45,
        serde_json::json!({
            "msgtype": "m.image",
            "body": "https://looks-like-a-link.example.png",
            "file": {
                "url": "mxc://example.org/enc",
                "key": { "kty": "oct", "key_ops": ["encrypt", "decrypt"], "alg": "A256CTR", "k": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "ext": true },
                "iv": "AAAAAAAAAAAAAAAAAAAAAA",
                "hashes": { "sha256": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" },
                "v": "v2"
            }
        }),
    ));
    scan.consider_json(link_message(
        "$video",
        40,
        serde_json::json!({
            "msgtype": "m.video",
            "body": "demo.mp4",
            "url": "mxc://example.org/video",
            "info": { "mimetype": "video/mp4", "duration": 61_000, "size": 9_000_000 }
        }),
    ));
    scan.consider_json(link_message(
        "$audio",
        30,
        serde_json::json!({
            "msgtype": "m.audio",
            "body": "voice.ogg",
            "url": "mxc://example.org/audio",
            "info": { "duration": 4_200 }
        }),
    ));
    scan.consider_json(link_message(
        "$file",
        20,
        serde_json::json!({
            "msgtype": "m.file",
            "body": "notes.pdf",
            "url": "mxc://example.org/file",
            "info": { "mimetype": "application/pdf", "size": 1_024 }
        }),
    ));
    scan.consider_json(link_message(
        "$broken",
        10,
        serde_json::json!({ "msgtype": "m.file", "body": "no source" }),
    ));

    let listing = scan.into_listing(None);
    let items = &listing.result.groups[0].items;
    let kinds: Vec<(&str, &str, &str)> = items
        .iter()
        .map(|item| {
            let attachment = item.attachment.as_ref().expect("attachment");
            (
                item.event_id.as_str(),
                attachment.kind.as_str(),
                attachment.filename.as_str(),
            )
        })
        .collect();
    assert_eq!(
        kinds,
        vec![
            ("$image", "image", "board.jpg"),
            (
                "$encrypted-image",
                "image",
                "https://looks-like-a-link.example.png"
            ),
            ("$video", "video", "demo.mp4"),
            ("$audio", "audio", "voice.ogg"),
            ("$file", "file", "notes.pdf"),
        ]
    );
    // A caption is the message; a bare file name is not, and is never a link.
    assert_eq!(items[0].body, "whiteboard, see https://notes.example/w");
    assert_eq!(items[0].links, vec!["https://notes.example/w"]);
    assert_eq!(items[0].attachment.as_ref().unwrap().size, Some(204_800));
    assert!(items[1].links.is_empty());
    assert_eq!(items[1].body, "");
    assert_eq!(
        items[2].attachment.as_ref().unwrap().duration_ms,
        Some(61_000)
    );
    assert_eq!(
        items[3].attachment.as_ref().unwrap().duration_ms,
        Some(4_200)
    );
    assert_eq!(
        items[4].attachment.as_ref().unwrap().mime_type.as_deref(),
        Some("application/pdf")
    );

    // Pictures: the image's thumbnail, the encrypted image itself; a video
    // without a thumbnail, audio and files have none.
    let previews: Vec<(&str, Option<&str>)> = listing
        .previews
        .iter()
        .map(|preview| (preview.event_id.as_str(), preview.mime_type.as_deref()))
        .collect();
    assert_eq!(
        previews,
        vec![("$image", Some("image/png")), ("$encrypted-image", None)]
    );
    assert!(matches!(
        &listing.previews[0].source,
        matrix_sdk::ruma::events::room::MediaSource::Plain(uri) if uri.as_str() == "mxc://example.org/thumb"
    ));

    // No storage location crosses IPC: only names, sizes and types.
    let json = serde_json::to_string(&listing.result).expect("serializes");
    assert!(!json.contains("mxc://"));
    assert!(json.contains("\"attachment\":{\"kind\":\"image\",\"filename\":\"board.jpg\""));
}
