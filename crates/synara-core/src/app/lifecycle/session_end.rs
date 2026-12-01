//! How the account's last session on this device ended, when that decides
//! whether the next sign-in may reuse the local store.
//!
//! A sign-out the user asked for wipes the store at once
//! ([`super::wipe_account_store_durably`]). A session the homeserver ended is
//! decided at the next password sign-in: the store and its device ID are
//! reused only after a *soft logout* (`M_UNKNOWN_TOKEN` with
//! `soft_logout: true`), where the server keeps the device and its keys. That
//! is the only case this record is written for. Every other leftover store,
//! including one from an earlier app version that kept stores across
//! sign-out, is wiped at sign-in so the homeserver assigns a new device.
//!
//! The record sits in the account root next to the revision manifest, so a
//! wipe removes it with the store. It holds only the device ID.

use std::fs;
use std::io;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::app::store::StorePaths;

/// Root-level record of a soft-logout session end.
pub const SESSION_END_RECORD_FILE: &str = "session-end.json";
const SESSION_END_RECORD_VERSION: u32 = 1;
const SOFT_LOGOUT: &str = "soft_logout";
/// Device IDs are short; anything larger is not a record we wrote.
const MAX_RECORD_BYTES: u64 = 4 * 1024;

#[derive(Debug, Serialize, Deserialize)]
struct SessionEndRecord {
    version: u32,
    ended_by: String,
    device_id: String,
}

fn record_path(paths: &StorePaths) -> PathBuf {
    paths.account_root().join(SESSION_END_RECORD_FILE)
}

/// Record that the homeserver soft-logged-out `device_id`, so the next
/// password sign-in may reuse this store and device. Writes nothing when the
/// account root is absent: it never creates a store.
pub fn record_soft_logout(paths: &StorePaths, device_id: &str) -> io::Result<()> {
    let root = paths.account_root();
    let meta = fs::symlink_metadata(root)?;
    if !meta.is_dir() || device_id.is_empty() || device_id.len() > 255 {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "no account store to record a soft logout for",
        ));
    }
    let record = SessionEndRecord {
        version: SESSION_END_RECORD_VERSION,
        ended_by: SOFT_LOGOUT.to_owned(),
        device_id: device_id.to_owned(),
    };
    let bytes = serde_json::to_vec(&record).map_err(io::Error::other)?;
    let path = record_path(paths);
    let staged = path.with_extension("json.tmp");
    {
        use std::io::Write;
        let mut file = fs::File::create(&staged)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
    }
    fs::rename(&staged, &path)
}

/// The device ID of a recorded soft logout, if this store has one. Anything
/// unreadable or unexpected counts as no record, so the store is not reused.
pub fn soft_logout_device_id(paths: &StorePaths) -> Option<String> {
    let path = record_path(paths);
    let meta = fs::symlink_metadata(&path).ok()?;
    if !meta.is_file() || meta.len() > MAX_RECORD_BYTES {
        return None;
    }
    let record: SessionEndRecord = serde_json::from_slice(&fs::read(&path).ok()?).ok()?;
    (record.version == SESSION_END_RECORD_VERSION
        && record.ended_by == SOFT_LOGOUT
        && !record.device_id.is_empty())
    .then_some(record.device_id)
}

/// Forget the session-end record: after a successful sign-in, and before a
/// store reset or a hard server-ended session. Absent is success.
pub fn clear_session_end_record(paths: &StorePaths) -> io::Result<()> {
    match fs::remove_file(record_path(paths)) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app::store::AccountIdentity;

    fn paths(tag: &str) -> (PathBuf, StorePaths) {
        let root = std::env::temp_dir().join(format!(
            "synara-session-end-{tag}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let identity = AccountIdentity::new("@alice:example.org", "https://example.org").unwrap();
        let paths = StorePaths::derive(&root, &identity).unwrap();
        (root, paths)
    }

    #[test]
    fn a_soft_logout_record_round_trips_and_clears() {
        let (root, paths) = paths("round-trip");
        paths.ensure_dirs().unwrap();
        assert_eq!(soft_logout_device_id(&paths), None);
        record_soft_logout(&paths, "SOFTDEV").unwrap();
        assert_eq!(soft_logout_device_id(&paths).as_deref(), Some("SOFTDEV"));
        clear_session_end_record(&paths).unwrap();
        assert_eq!(soft_logout_device_id(&paths), None);
        clear_session_end_record(&paths).unwrap();
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn recording_never_creates_a_store() {
        let (root, paths) = paths("no-store");
        assert!(record_soft_logout(&paths, "SOFTDEV").is_err());
        assert!(!paths.account_root().exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_unexpected_record_is_not_a_soft_logout() {
        let (root, paths) = paths("unexpected");
        paths.ensure_dirs().unwrap();
        let path = paths.account_root().join(SESSION_END_RECORD_FILE);
        for body in [
            &b"not json"[..],
            br#"{"version":2,"ended_by":"soft_logout","device_id":"D"}"#,
            br#"{"version":1,"ended_by":"hard","device_id":"D"}"#,
            br#"{"version":1,"ended_by":"soft_logout","device_id":""}"#,
        ] {
            fs::write(&path, body).unwrap();
            assert_eq!(soft_logout_device_id(&paths), None);
        }
        let _ = fs::remove_dir_all(root);
    }
}
