//! P4 leftover: typed SharedCore consume of `message_search`.
//!
//! Calls the already-registered Core handler. Does not start SyncService.
//! Search term, optional next token, rooms, senders, and order may cross as
//! method arguments. Results stay ids plus a capped body snippet. Failed
//! errors stay static and must not echo term, room id, event id, or tokens.

use std::collections::HashMap;
use std::fs;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use synara_core::app::store::AccountIdentity;
use synara_core::transport::MAX_ENVELOPE_PAYLOAD_JSON_BYTES;
use synara_core::{IosSecretVault, IosSecretVaultError, SharedCore};

struct MemoryCallbackVault(Arc<Mutex<HashMap<String, Vec<u8>>>>);

impl IosSecretVault for MemoryCallbackVault {
    fn get(&self, key: String) -> Result<Option<Vec<u8>>, IosSecretVaultError> {
        Ok(self.0.lock().expect("vault").get(&key).cloned())
    }

    fn put(&self, key: String, value: Vec<u8>) -> Result<(), IosSecretVaultError> {
        self.0.lock().expect("vault").insert(key, value);
        Ok(())
    }

    fn delete(&self, key: String) -> Result<(), IosSecretVaultError> {
        self.0.lock().expect("vault").remove(&key);
        Ok(())
    }
}

fn alice() -> AccountIdentity {
    AccountIdentity::new("@alice:example.org", "https://matrix.example.org").unwrap()
}

fn temp_root(tag: &str) -> std::path::PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let root = std::env::temp_dir().join(format!("synara-p4-s9-message-search-it-{tag}-{nanos}"));
    let _ = fs::remove_dir_all(&root);
    fs::create_dir_all(&root).unwrap();
    root
}

fn test_runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
}

#[test]
fn message_search_surface_exposes_only_the_registered_family() {
    let udl = crate::ffi_surface::udl();
    assert!(udl.contains("message_search"));
    assert!(udl.contains("interface MessageSearchError"));
    assert!(!udl.contains("matrix_login_password"));
    assert!(!udl.contains("matrix_send_attachment"));
    let shared_core = udl
        .split("interface SharedCore {")
        .nth(1)
        .and_then(|rest| rest.split("};").next())
        .expect("SharedCore");
    assert!(shared_core.contains("message_search"));
    assert!(shared_core.contains("user_directory_search"));
    assert!(!crate::ffi_surface::shared_core_declares(
        shared_core,
        "command"
    ));
    assert!(!shared_core.contains("matrix_backup_status"));
}

#[test]
fn message_search_without_session_fails_closed_without_echo() {
    let shared = SharedCore::new();
    let rt = test_runtime();
    let term = "s9MessageSearchSecretTerm";
    let search = rt
        .block_on(shared.message_search(
            term.to_owned(),
            None,
            Some(vec!["!r:example.org".to_owned()]),
            None,
            Some("recent".to_owned()),
        ))
        .expect_err("no attached message-search owner");
    let text = format!("{search:?}{search}");
    assert!(text.contains("p2-message-search-no-session"));
    assert!(!text.contains("syt_"));
    assert!(!text.contains("token"));
    assert!(!text.contains(term));
    assert!(!text.contains("!r:example.org"));
    assert!(!text.contains("@alice"));
}

#[test]
fn room_shared_listing_surface_is_ids_text_and_opaque_handles() {
    let udl = crate::ffi_surface::udl();
    let shared_core = udl
        .split("interface SharedCore {")
        .nth(1)
        .and_then(|rest| rest.split("};").next())
        .expect("SharedCore");
    assert!(shared_core.contains("room_shared_listing"));
    let attachment = udl
        .split("dictionary RoomSharedAttachmentDto {")
        .nth(1)
        .and_then(|rest| rest.split("};").next())
        .expect("RoomSharedAttachmentDto");
    assert!(attachment.contains("string? preview_handle;"));
    assert!(attachment.contains("boolean preview_is_thumbnail;"));
    // What a file is, never where it is stored or how to decrypt it.
    for forbidden in ["mxc", "url", "source", "key", "hashes"] {
        assert!(
            !attachment.contains(forbidden),
            "attachment DTO must not carry `{forbidden}`"
        );
    }
    let item = udl
        .split("dictionary RoomSharedItemDto {")
        .nth(1)
        .and_then(|rest| rest.split("};").next())
        .expect("RoomSharedItemDto");
    assert!(item.contains("sequence<string> links;"));
    assert!(item.contains("RoomSharedAttachmentDto? attachment;"));
}

#[test]
fn room_shared_listing_without_session_fails_closed_without_echo() {
    let shared = SharedCore::new();
    let rt = test_runtime();
    let token = "s9SharedListingSecretToken";
    let listing = rt
        .block_on(shared.room_shared_listing(
            "!r:example.org".to_owned(),
            0,
            Some(token.to_owned()),
        ))
        .expect_err("no attached message-search owner");
    let text = format!("{listing:?}{listing}");
    assert!(text.contains("p2-message-search-no-session"));
    assert!(!text.contains(token));
    assert!(!text.contains("!r:example.org"));
    assert!(!text.contains("syt_"));
}

#[test]
fn room_shared_listing_oversize_token_fails_closed_without_echo() {
    let shared = SharedCore::new();
    let token = "t".repeat(MAX_ENVELOPE_PAYLOAD_JSON_BYTES + 8);
    let rt = test_runtime();
    let listing = rt
        .block_on(shared.room_shared_listing("!r:example.org".to_owned(), 0, Some(token.clone())))
        .expect_err("oversize shared-listing payload must fail closed");
    let text = format!("{listing:?}{listing}");
    assert!(text.contains("p4-s9-message-search-failed"));
    assert!(!text.contains(&token));
}

#[test]
fn message_search_oversize_payload_fails_closed_without_truncate_or_echo() {
    let shared = SharedCore::new();
    let term = "t".repeat(MAX_ENVELOPE_PAYLOAD_JSON_BYTES + 8);
    let rt = test_runtime();
    let search = rt
        .block_on(shared.message_search(term.clone(), None, None, None, None))
        .expect_err("oversize message-search payload must fail closed");
    let text = format!("{search:?}{search}");
    assert!(text.contains("p4-s9-message-search-failed"));
    assert!(!text.contains(&term));
}

#[test]
fn message_search_without_started_sync_returns_handler_result_without_echo() {
    let access = "syt_s9_message_search_access";
    let refresh = "syr_s9_message_search_refresh";
    let identity = alice();
    let term = "s9MessageSearchSecretTerm";
    let map = Arc::new(Mutex::new(HashMap::new()));
    let shared = SharedCore::new_with_secret_store(Box::new(MemoryCallbackVault(Arc::clone(&map))));
    let root = temp_root("message-search-no-start");
    let rt = test_runtime();
    let _enter = rt.enter();
    rt.block_on(shared.persist_planted_session_for_test(
        identity.user_id().to_owned(),
        identity.homeserver_url().to_owned(),
        root.to_string_lossy().into_owned(),
        "DEVICEABC".to_owned(),
        access.to_owned(),
        Some(refresh.to_owned()),
    ))
    .expect("planted persist");
    rt.block_on(shared.attach_session_owners())
        .expect("owners attached");

    let search = rt.block_on(shared.message_search(
        term.to_owned(),
        None,
        Some(vec!["!r:example.org".to_owned()]),
        None,
        Some("recent".to_owned()),
    ));
    drop(shared);
    drop(_enter);
    drop(rt);
    let _ = fs::remove_dir_all(&root);

    let search_text = match search.as_ref() {
        // Desktop `search-index` with no timeline traffic returns an empty page.
        // Highlights may include the query term; that is the DTO, not an error echo.
        Ok(result) => {
            assert!(result.groups.is_empty());
            String::new()
        }
        // iOS CS `/search` without a mocked homeserver stays a v-search diagnostic.
        Err(error) => {
            let text = format!("{error:?}{error}");
            assert!(
                text.contains("v-search."),
                "search must return a registered owner diagnostic: {text}"
            );
            assert!(
                !text.contains("p4-s9-message-search-failed"),
                "search must not hide a wrong envelope behind the generic fallback: {text}"
            );
            text
        }
    };

    assert!(!search_text.contains("leftover-unavailable"));
    assert!(!search_text.contains(access));
    assert!(!search_text.contains(refresh));
    assert!(!search_text.contains("syt_"));
    assert!(!search_text.contains(term));
    assert!(!search_text.contains("!r:example.org"));
    assert!(!search_text.contains("@alice"));
}
