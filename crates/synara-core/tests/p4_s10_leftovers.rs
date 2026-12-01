//! P4-S10 leftover UniFFI: retire product MatrixRustSDK callers.
//!
//! Status wrappers call already-registered Core commands. Dedicated leftover
//! methods take secrets/bytes as arguments only. Failed errors stay static
//! and must not echo recovery keys, event bodies, MXC URLs, or tokens.
//! Planted leftover I/O does not hit a live homeserver.

use std::collections::HashMap;
use std::fs;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use synara_core::transport::MAX_ENVELOPE_PAYLOAD_JSON_BYTES;
use synara_core::{IosSecretVault, IosSecretVaultError, LeftoverCommandError, SharedCore};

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

fn test_runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
}

fn error_text(error: &LeftoverCommandError) -> String {
    format!("{error:?}{error}")
}

fn temp_root(tag: &str) -> std::path::PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let root = std::env::temp_dir().join(format!("synara-p4-s10-it-{tag}-{nanos}"));
    let _ = fs::remove_dir_all(&root);
    fs::create_dir_all(&root).unwrap();
    root
}

#[test]
fn leftover_surface_exposes_the_authorized_family() {
    let udl = crate::ffi_surface::udl();
    assert!(udl.contains("dictionary BackupStatusDto"));
    assert!(udl.contains("dictionary CryptoStatusDto"));
    assert!(udl.contains("dictionary CrossSigningStatusDto"));
    assert!(udl.contains("dictionary RoomKeyTransferStatusDto"));
    assert!(udl.contains("dictionary LeftoverAckDto"));
    assert!(udl.contains("dictionary LeftoverBytesDto"));
    assert!(udl.contains("interface LeftoverCommandError"));
    let shared_core = udl
        .split("interface SharedCore {")
        .nth(1)
        .and_then(|rest| rest.split("};").next())
        .expect("SharedCore");
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "backup_status"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "crypto_status"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "cross_signing_status"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "room_key_transfer_status"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "wipe_persisted_stores"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "logout"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "recover"
    ));
    assert!(!crate::ffi_surface::shared_core_declares(
        shared_core,
        "send_raw_room_event"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "set_notification_mode"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "media_download"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "media_thumbnail"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "media_upload"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "room_avatar_bytes"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "pusher_set"
    ));
    assert!(crate::ffi_surface::shared_core_declares(
        shared_core,
        "pusher_delete"
    ));
    assert!(!shared_core.contains("matrix_login_password"));
    assert!(!shared_core.contains("matrix_send_attachment"));
    assert!(!crate::ffi_surface::shared_core_declares(
        shared_core,
        "command"
    ));
}

#[test]
fn leftover_commands_without_session_fail_closed_without_echo() {
    let shared = SharedCore::new_with_secret_store(Box::new(MemoryCallbackVault(Arc::new(
        Mutex::new(HashMap::new()),
    ))));
    let rt = test_runtime();
    let recovery_key = "s10-it-recovery-key";
    let room_id = "!s10ItRoom:example.org";
    let action_title = "s10-it-secret-action";
    let mxc = "mxc://example.org/s10ItMedia";
    let push_key = "s10-it-push-key";

    let recover = rt
        .block_on(shared.recover(recovery_key.to_owned()))
        .expect_err("recover");
    let recover_text = error_text(&recover);
    assert!(recover_text.contains("p4-s10-leftover-unavailable"));
    assert!(!recover_text.contains(recovery_key));

    let approval = rt
        .block_on(shared.send_agent_approval(
            room_id.to_owned(),
            "approve-s10".to_owned(),
            action_title.to_owned(),
            "approve".to_owned(),
            Some("$source:example.org".to_owned()),
            1,
        ))
        .expect_err("agent approval");
    let approval_text = format!("{approval:?}{approval}");
    assert!(approval_text.contains("p4-s34-agent-approval-no-session"));
    assert!(!approval_text.contains(room_id));
    assert!(!approval_text.contains(action_title));

    let media = rt
        .block_on(shared.media_download(mxc.to_owned()))
        .expect_err("media");
    let media_text = error_text(&media);
    assert!(media_text.contains("p4-s10-leftover-no-session"));
    assert!(!media_text.contains(mxc));

    let pusher = rt
        .block_on(shared.pusher_set(
            push_key.to_owned(),
            "com.whylandcreative.synara".to_owned(),
            "https://push.example.org".to_owned(),
            "Synara".to_owned(),
            "DEVICE".to_owned(),
            "en-US".to_owned(),
        ))
        .expect_err("pusher");
    let pusher_text = error_text(&pusher);
    assert!(pusher_text.contains("p4-s10-leftover-no-session"));
    assert!(!pusher_text.contains(push_key));
}

#[test]
fn leftover_oversize_media_upload_fails_closed_without_echo() {
    let shared = SharedCore::new();
    let rt = test_runtime();
    let marker = "s10ItOversize";
    let payload = format!(
        "{marker}{}",
        "x".repeat(MAX_ENVELOPE_PAYLOAD_JSON_BYTES + 8)
    )
    .into_bytes();
    let error = rt
        .block_on(shared.media_upload(
            payload,
            "application/octet-stream".to_owned(),
            "secret.bin".to_owned(),
        ))
        .expect_err("oversize upload");
    let text = error_text(&error);
    assert!(text.contains("p4-s10-leftover-oversize"));
    assert!(!text.contains(marker));
    assert!(!text.contains("secret.bin"));
}

#[test]
fn leftover_wipe_and_logout_are_local_only() {
    let shared = SharedCore::new();
    let rt = test_runtime();
    let root = temp_root("wipe");
    fs::create_dir_all(root.join("data")).unwrap();
    let wipe = rt
        .block_on(shared.wipe_persisted_stores(root.to_string_lossy().into_owned()))
        .expect("wipe");
    assert_eq!(wipe.status, "wiped");
    assert!(!root.exists());
    let logout = rt.block_on(shared.logout()).expect("logout");
    assert_eq!(logout.status, "logged_out");
}

/// The iOS sign-out sequence (`forget_session`, then
/// `reset_local_account_store`) leaves nothing of the account on this
/// device: no session material, no store tree, no store key. Another
/// account's store and key, and files beside the account roots, stay.
#[test]
fn user_sign_out_wipes_exactly_that_accounts_store_and_key() {
    let map = Arc::new(Mutex::new(HashMap::new()));
    let shared = SharedCore::new_with_secret_store(Box::new(MemoryCallbackVault(Arc::clone(&map))));
    let rt = test_runtime();
    let root = temp_root("sign-out-wipe");
    let root_path = root.to_string_lossy().into_owned();
    let alice = synara_core::app::store::AccountIdentity::new(
        "@alice:example.org",
        "https://matrix.example.org",
    )
    .unwrap();
    let bob = synara_core::app::store::AccountIdentity::new(
        "@bob:example.org",
        "https://matrix.example.org",
    )
    .unwrap();
    for identity in [&alice, &bob] {
        synara_core::app::store::StorePaths::derive(&root, identity)
            .unwrap()
            .ensure_dirs()
            .unwrap();
        let mut vault = map.lock().unwrap();
        vault.insert(
            synara_core::app::store::StoreKeyId::from_identity(identity)
                .account()
                .to_owned(),
            vec![1; 32],
        );
        vault.insert(
            synara_core::app::lifecycle::SessionMaterialId::from_identity(identity)
                .account()
                .to_owned(),
            b"session".to_vec(),
        );
    }
    let beside = root.join("matrix").join("login-accounts.json");
    fs::write(&beside, b"{}").unwrap();

    rt.block_on(shared.forget_session(
        alice.user_id().to_owned(),
        alice.homeserver_url().to_owned(),
    ))
    .expect("forget");
    let wiped = rt
        .block_on(shared.reset_local_account_store(
            alice.user_id().to_owned(),
            alice.homeserver_url().to_owned(),
            root_path,
        ))
        .expect("wipe");
    assert_eq!(wiped.status, "wiped");

    let alice_paths = synara_core::app::store::StorePaths::derive(&root, &alice).unwrap();
    let bob_paths = synara_core::app::store::StorePaths::derive(&root, &bob).unwrap();
    assert!(!alice_paths.account_root().exists());
    assert!(bob_paths.account_root().exists());
    assert!(beside.exists());
    let vault = map.lock().unwrap();
    assert_eq!(
        vault.len(),
        2,
        "only bob's key and session remain: {:?}",
        vault.keys()
    );
    drop(vault);
    let _ = fs::remove_dir_all(root);
}
