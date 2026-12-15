//! Decide what a password sign-in does with a leftover local store.
//!
//! A sign-out the user confirmed wipes the account's store, so the next
//! sign-in normally finds none and the homeserver assigns a new device. A
//! leftover store is reused, with its device ID, only after a soft logout
//! (the homeserver ended the session with `soft_logout: true` and keeps the
//! device and its keys). Re-creating a deleted device ID lets the homeserver
//! attach stale cross-signing signatures to it (see
//! `docs/matrix-rust-sdk/migration-ux-decision.md`, D-LOGOUT-WIPE).
//!
//! A leftover is wiped only when it was positively inspected (its crypto
//! database opened and was read, or there is none) or is known to be
//! unusable by the existing reset classification (its store key is missing
//! or corrupt, or SQLite reports the database corrupt), and only after the
//! homeserver accepted the credentials. A store that merely failed to open
//! (a lock held by the notification extension or another instance, a busy
//! timeout, an I/O error) is never wiped: the sign-in fails with
//! `p3.2-login-store-locked` / `p3.2-login-store-open-failed` instead.
//!
//! The crypto peek is read-only: it never logs or returns account
//! identifiers other than the device id needed for login.

use std::path::Path;

use matrix_sdk_crypto::store::CryptoStore;
use matrix_sdk_sqlite::SqliteCryptoStore;

use super::error::AuthError;
use crate::app::lifecycle::{
    complete_pending_wipe, has_pending_wipe, soft_logout_device_id, wipe_account_store_durably,
    WipeTarget,
};
use crate::app::store::{
    get_or_migrate_store_key, AccountIdentity, StoreKeyCreationPolicy, StoreKeyVault,
    StoreKeyVaultError, StorePaths,
};
use crate::transport::MatrixIpcErrorCategory;

const CRYPTO_DB_NAME: &str = "matrix-sdk-crypto.sqlite3";

/// Diagnostic when a leftover store, or a wipe an earlier sign-out left
/// pending, cannot be removed before signing in. The sign-in is refused and
/// nothing is reused.
pub const LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID: &str = "p3.2-login-store-wipe-incomplete";
const STORE_LOCKED: &str = "p3.2-login-store-locked";
const STORE_OPEN_FAILED: &str = "p3.2-login-store-open-failed";
const STORE_RESET_REQUIRED: &str = "p3.2-login-store-reset-required";

/// What opening an account's SDK crypto database showed. Read-only.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CryptoStoreInspection {
    /// There is no crypto database.
    Absent,
    /// It opened and holds the Olm account of this device.
    Device(String),
    /// It opened and holds no Olm account.
    NoAccount,
    /// Known unusable: SQLite reports it corrupt, or its account cannot be
    /// read (the classification that asks for the store reset).
    Unusable,
    /// It could not be opened, which says nothing about its contents: a lock
    /// (another process), a busy timeout, an I/O or permission error, or a
    /// key that does not open it. Never grounds for a wipe.
    OpenFailed { locked: bool },
}

/// Open the crypto database read-only and classify what it holds.
pub async fn inspect_crypto_store(state_dir: &Path, passphrase: &str) -> CryptoStoreInspection {
    let db_path = state_dir.join(CRYPTO_DB_NAME);
    match std::fs::symlink_metadata(&db_path) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return CryptoStoreInspection::Absent;
        }
        Err(_) => return CryptoStoreInspection::OpenFailed { locked: false },
        Ok(meta) if !meta.is_file() => return CryptoStoreInspection::OpenFailed { locked: false },
        Ok(_) => {}
    }
    let store = match SqliteCryptoStore::open(state_dir, Some(passphrase)).await {
        Ok(store) => store,
        Err(error) => {
            return match crate::app::client_builder::classify_sqlite_open_error(&error).0 {
                MatrixIpcErrorCategory::StoreCorrupt => CryptoStoreInspection::Unusable,
                MatrixIpcErrorCategory::StoreLocked => {
                    CryptoStoreInspection::OpenFailed { locked: true }
                }
                _ => CryptoStoreInspection::OpenFailed { locked: false },
            };
        }
    };
    match CryptoStore::load_account(&store).await {
        Ok(Some(account)) => CryptoStoreInspection::Device(account.device_id().to_string()),
        Ok(None) => CryptoStoreInspection::NoAccount,
        Err(error) => classify_load_account_error(&error),
    }
}

type SqliteCryptoError = <SqliteCryptoStore as CryptoStore>::Error;

/// A failed account read is "unusable" only for an unpickle failure or a
/// SQLite corruption result code (the same rule as
/// `classify_sqlite_open_error`). Pool and connection errors, BUSY, IOERR,
/// CANTOPEN and everything else only mean the read did not happen.
fn classify_load_account_error(error: &SqliteCryptoError) -> CryptoStoreInspection {
    use rusqlite::ErrorCode;
    match error {
        SqliteCryptoError::Unpickle | SqliteCryptoError::Pickle(_) => {
            CryptoStoreInspection::Unusable
        }
        SqliteCryptoError::Sqlite(rusqlite::Error::SqliteFailure(failure, _)) => {
            match failure.code {
                ErrorCode::DatabaseCorrupt => CryptoStoreInspection::Unusable,
                ErrorCode::DatabaseBusy | ErrorCode::DatabaseLocked => {
                    CryptoStoreInspection::OpenFailed { locked: true }
                }
                _ => CryptoStoreInspection::OpenFailed { locked: false },
            }
        }
        _ => CryptoStoreInspection::OpenFailed { locked: false },
    }
}

/// Whether this account has a local store from an earlier sign-in.
///
/// Read-only: it derives the layout path without creating or migrating it.
/// An account root that cannot be probed counts as existing, so the caller's
/// store open reports why.
pub fn has_account_store(app_data_root: &Path, identity: &AccountIdentity) -> bool {
    StorePaths::derive(app_data_root, identity).map_or(true, |paths| {
        !matches!(
            paths.key_creation_policy(),
            Ok(StoreKeyCreationPolicy::AllowForFreshStore)
        )
    })
}

/// What a password sign-in does with this account's local store.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SignInStore {
    /// No store exists. Sign in without a device ID; the homeserver assigns
    /// a new device.
    Fresh {
        /// A wipe an earlier sign-out left pending was finished just now.
        /// Session material left for this account names the removed device
        /// and must be deleted too, or a later restore would put the old
        /// device ID on an empty store.
        finished_pending_wipe: bool,
    },
    /// The last session ended by a soft logout and the store still holds
    /// that device: sign in again with this device ID. Once that `/login`
    /// succeeds, clear the soft-logout record at once: from then on Synara
    /// owns the session, and any `/logout` it sends (a rollback) must not
    /// leave a record that offers the deleted device ID again.
    ReuseSoftLogout { device_id: String },
    /// A store from an earlier session that may not be reused and was either
    /// read or is known unusable. Once the homeserver has accepted the
    /// credentials (a refused sign-in never wipes), remove it with
    /// [`wipe_leftover_store`] and its session material, then sign in as
    /// [`SignInStore::Fresh`].
    Leftover,
}

impl SignInStore {
    /// Whether a sign-in that completes with this decision removed local data
    /// an earlier session left (a [`SignInStore::Leftover`]). The user is
    /// told once. Not for finishing the wipe of a confirmed log out (the user
    /// knew), a fresh device, or a soft-logout reuse.
    pub fn replaces_leftover_store(&self) -> bool {
        matches!(self, Self::Leftover)
    }

    /// The device ID to send with `/login`, if any.
    pub fn login_device_id(&self) -> Option<String> {
        match self {
            Self::ReuseSoftLogout { device_id } => Some(device_id.clone()),
            Self::Fresh { .. } | Self::Leftover => None,
        }
    }
}

/// Inspect the account's store before a password sign-in opens or creates
/// it. Call it under the shell's install gate. Nothing is removed here
/// except a wipe the user's sign-out left pending.
///
/// | Store | Result |
/// | --- | --- |
/// | wipe pending | finished, then as below |
/// | no account root | `Fresh` |
/// | key vault unavailable | error `p3.2-login-store-locked` |
/// | key missing or corrupt (reset classification) | `Leftover` |
/// | crypto DB cannot be opened (lock, busy, I/O, key does not open it) | error `p3.2-login-store-locked` / `p3.2-login-store-open-failed` |
/// | soft-logout record and the crypto DB holds that device | `ReuseSoftLogout` |
/// | soft-logout record and the crypto DB is corrupt | error `p3.2-login-store-reset-required` |
/// | anything else that was read (no DB, other device, no account, corrupt without a record) | `Leftover` |
pub async fn inspect_sign_in_store<K: StoreKeyVault + ?Sized>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    key_vault: &K,
) -> Result<SignInStore, AuthError> {
    let failed = |diagnostic_id| AuthError::SdkInvariant { diagnostic_id };
    let target = WipeTarget::resolve(app_data_root, identity.clone())
        .map_err(|_| failed(LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID))?;
    // An unreadable marker is "could not determine": fail, wipe nothing.
    let pending = has_pending_wipe(&target).map_err(|_| failed(STORE_OPEN_FAILED))?;
    let finished_pending_wipe = pending
        && complete_pending_wipe(&target, key_vault)
            .map_err(|_| failed(LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID))?;
    let paths = target.paths();
    match paths.key_creation_policy() {
        Ok(StoreKeyCreationPolicy::AllowForFreshStore) => {
            return Ok(SignInStore::Fresh {
                finished_pending_wipe,
            });
        }
        Ok(StoreKeyCreationPolicy::ForbidForExistingStore) => {}
        Err(_) => return Err(failed(STORE_OPEN_FAILED)),
    }

    let key = match get_or_migrate_store_key(
        key_vault,
        identity,
        StoreKeyCreationPolicy::ForbidForExistingStore,
    ) {
        Ok(key) => key,
        Err(StoreKeyVaultError::BackendUnavailable { .. }) => return Err(failed(STORE_LOCKED)),
        // "Store exists, key gone": nothing can ever open it.
        Err(
            StoreKeyVaultError::MissingKeyForExistingStore | StoreKeyVaultError::CorruptPayload,
        ) => {
            return Ok(SignInStore::Leftover);
        }
        Err(_) => return Err(failed(STORE_OPEN_FAILED)),
    };
    let passphrase = passphrase_hex(key.as_bytes());
    let inspection = inspect_crypto_store(paths.state_dir(), passphrase.as_str()).await;
    let soft_device = soft_logout_device_id(paths);
    match (inspection, soft_device) {
        (CryptoStoreInspection::OpenFailed { locked }, _) => Err(failed(if locked {
            STORE_LOCKED
        } else {
            STORE_OPEN_FAILED
        })),
        (CryptoStoreInspection::Device(held), Some(device_id)) if held == device_id => {
            Ok(SignInStore::ReuseSoftLogout { device_id })
        }
        // A soft-logged-out device whose store is corrupt keeps the manual
        // reset: a failed store open never wipes a store meant for reuse.
        (CryptoStoreInspection::Unusable, Some(_)) => Err(failed(STORE_RESET_REQUIRED)),
        _ => Ok(SignInStore::Leftover),
    }
}

/// Remove a [`SignInStore::Leftover`] store and its key, durably, after the
/// homeserver accepted the sign-in and before the new session opens a store.
pub fn wipe_leftover_store<K: StoreKeyVault + ?Sized>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    key_vault: &K,
) -> Result<(), AuthError> {
    let wipe_incomplete = || AuthError::SdkInvariant {
        diagnostic_id: LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID,
    };
    let target =
        WipeTarget::resolve(app_data_root, identity.clone()).map_err(|_| wipe_incomplete())?;
    wipe_account_store_durably(&target, key_vault)
        .map(|_| ())
        .map_err(|_| wipe_incomplete())
}

/// After a [`SignInStore::ReuseSoftLogout`] `/login` succeeded: the record
/// has been used, and a later `/logout` by Synara itself (an install
/// rollback) must not leave it behind. Best effort.
pub fn consume_soft_logout_record(app_data_root: &Path, identity: &AccountIdentity) {
    if let Ok(paths) = StorePaths::derive(app_data_root, identity) {
        let _ = crate::app::lifecycle::clear_session_end_record(&paths);
    }
}

/// The SQLite passphrase for a store key, as `ClientBuildConfig` derives it.
fn passphrase_hex(bytes: &[u8]) -> zeroize::Zeroizing<String> {
    let mut out = zeroize::Zeroizing::new(String::with_capacity(bytes.len() * 2));
    for byte in bytes {
        out.push_str(&format!("{byte:02x}"));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app::lifecycle::{
        mark_wipe_pending, pending_wipe_marker_path, record_soft_logout, SESSION_END_RECORD_FILE,
    };
    use crate::app::store::{
        migrate_store_to_current, InMemoryStoreKeyVault, StoreKeyId, StoreKeyMaterial,
    };
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> std::path::PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .expect("time")
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "synara-crypto-device-{tag}-{}-{nanos}",
            std::process::id()
        ));
        std::fs::create_dir_all(&dir).expect("temp dir");
        dir
    }

    fn identity() -> AccountIdentity {
        AccountIdentity::new("@alice:example.org", "https://matrix.example.org").unwrap()
    }

    /// A store an earlier sign-in left: layout, key in the vault and an SDK
    /// crypto account for `device`.
    async fn leftover_store(root: &Path, vault: &InMemoryStoreKeyVault, device: &str) {
        let identity = identity();
        let paths = StorePaths::derive(root, &identity).unwrap();
        migrate_store_to_current(&paths).unwrap();
        let key = StoreKeyMaterial::from_bytes([7; 32]);
        vault
            .set(&StoreKeyId::from_identity(&identity), &key)
            .unwrap();
        let passphrase = passphrase_hex(key.as_bytes());
        let store = SqliteCryptoStore::open(paths.state_dir(), Some(passphrase.as_str()))
            .await
            .expect("open leftover store");
        let user = ruma::UserId::parse(identity.user_id()).unwrap();
        let device: &ruma::DeviceId = device.into();
        let machine = matrix_sdk_crypto::OlmMachineBuilder::new(&user, device)
            .with_crypto_store(store)
            .build()
            .await
            .expect("create leftover olm account");
        drop(machine);
    }

    #[tokio::test]
    async fn missing_crypto_db_is_absent() {
        let dir = temp_dir("missing");
        assert_eq!(
            inspect_crypto_store(&dir, "unused").await,
            CryptoStoreInspection::Absent
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Make the crypto database impossible to open without saying anything
    /// about its contents (a directory where the file should be: an I/O
    /// error, like a lock or a busy timeout would be).
    fn block_crypto_open(root: &Path) {
        let paths = StorePaths::derive(root, &identity()).unwrap();
        let db = paths.state_dir().join(CRYPTO_DB_NAME);
        let _ = std::fs::remove_file(&db);
        std::fs::create_dir_all(&db).unwrap();
    }

    /// A store that merely fails to open is never a leftover: with or without
    /// a soft-logout record the sign-in fails and nothing is removed.
    #[tokio::test]
    async fn a_store_that_cannot_be_opened_is_never_wiped() {
        for soft in [true, false] {
            let root = temp_dir(if soft {
                "unopenable-soft"
            } else {
                "unopenable"
            });
            let vault = InMemoryStoreKeyVault::new();
            leftover_store(&root, &vault, "SOFTDEVICE").await;
            let paths = StorePaths::derive(&root, &identity()).unwrap();
            if soft {
                record_soft_logout(&paths, "SOFTDEVICE").unwrap();
            }
            block_crypto_open(&root);
            let error = inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .expect_err("cannot inspect");
            assert_eq!(error.diagnostic_id(), STORE_OPEN_FAILED);
            assert!(paths.account_root().exists());
            assert!(vault
                .get(&StoreKeyId::from_identity(&identity()))
                .unwrap()
                .is_some());
            if soft {
                assert_eq!(soft_logout_device_id(&paths).as_deref(), Some("SOFTDEVICE"));
            }
            let _ = std::fs::remove_dir_all(&root);
        }
    }

    /// A folder the notification extension re-created after a wipe (its key
    /// already deleted) is unusable by the reset classification: a leftover,
    /// not a reset prompt and not a reusable store.
    #[tokio::test]
    async fn a_store_recreated_after_its_key_was_deleted_is_a_leftover() {
        let root = temp_dir("recreated");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "OLDDEVICE").await;
        vault
            .delete(&StoreKeyId::from_identity(&identity()))
            .unwrap();
        assert_eq!(
            inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .unwrap(),
            SignInStore::Leftover
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    /// A failed account read is "unusable" (wipeable as a leftover) only for
    /// an unpickle failure or SQLite corruption. BUSY, IOERR and anything
    /// else only mean the read did not happen.
    #[test]
    fn a_failed_account_read_is_unusable_only_for_corruption() {
        let sqlite = |code: i32| {
            SqliteCryptoError::Sqlite(rusqlite::Error::SqliteFailure(
                rusqlite::ffi::Error::new(code),
                None,
            ))
        };
        assert_eq!(
            classify_load_account_error(&sqlite(rusqlite::ffi::SQLITE_BUSY)),
            CryptoStoreInspection::OpenFailed { locked: true }
        );
        assert_eq!(
            classify_load_account_error(&sqlite(rusqlite::ffi::SQLITE_IOERR)),
            CryptoStoreInspection::OpenFailed { locked: false }
        );
        assert_eq!(
            classify_load_account_error(&sqlite(rusqlite::ffi::SQLITE_CANTOPEN)),
            CryptoStoreInspection::OpenFailed { locked: false }
        );
        assert_eq!(
            classify_load_account_error(&SqliteCryptoError::StoreClosed),
            CryptoStoreInspection::OpenFailed { locked: false }
        );
        assert_eq!(
            classify_load_account_error(&sqlite(rusqlite::ffi::SQLITE_CORRUPT)),
            CryptoStoreInspection::Unusable
        );
        assert_eq!(
            classify_load_account_error(&SqliteCryptoError::Unpickle),
            CryptoStoreInspection::Unusable
        );
    }

    /// Only a readable marker counts. An unreadable one fails the sign-in
    /// before any credentials are checked, and nothing is removed.
    #[tokio::test]
    async fn an_unreadable_marker_fails_inspection_without_wiping() {
        let root = temp_dir("unreadable-marker");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "OLDDEVICE").await;
        let target = WipeTarget::resolve(&root, identity()).unwrap();
        std::fs::create_dir_all(pending_wipe_marker_path(&target)).unwrap();
        let error = inspect_sign_in_store(&root, &identity(), &vault)
            .await
            .expect_err("could not determine");
        assert_eq!(error.diagnostic_id(), STORE_OPEN_FAILED);
        assert!(target.account_root().exists());
        assert!(vault
            .get(&StoreKeyId::from_identity(&identity()))
            .unwrap()
            .is_some());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// Only a replaced leftover is news to the user.
    #[test]
    fn only_a_replaced_leftover_is_reported() {
        assert!(SignInStore::Leftover.replaces_leftover_store());
        for quiet in [
            SignInStore::Fresh {
                finished_pending_wipe: false,
            },
            SignInStore::Fresh {
                finished_pending_wipe: true,
            },
            SignInStore::ReuseSoftLogout {
                device_id: "D".into(),
            },
        ] {
            assert!(!quiet.replaces_leftover_store());
        }
    }

    #[test]
    fn using_the_soft_logout_record_clears_it() {
        let root = temp_dir("consume");
        let paths = StorePaths::derive(&root, &identity()).unwrap();
        paths.ensure_dirs().unwrap();
        record_soft_logout(&paths, "SOFTDEVICE").unwrap();
        consume_soft_logout_record(&root, &identity());
        assert_eq!(soft_logout_device_id(&paths), None);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn no_store_signs_in_fresh() {
        let root = temp_dir("fresh");
        let vault = InMemoryStoreKeyVault::new();
        assert_eq!(
            inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .unwrap(),
            SignInStore::Fresh {
                finished_pending_wipe: false
            }
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    /// Stores kept across sign-out by earlier versions have no session-end
    /// record: a leftover. Inspecting removes nothing (a refused sign-in
    /// never wipes); once the homeserver accepted the credentials the shell
    /// wipes exactly that account and signs in without a device ID.
    #[tokio::test]
    async fn a_leftover_store_without_a_record_is_wiped_only_after_sign_in_is_accepted() {
        let root = temp_dir("legacy");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "OLDDEVICE").await;
        let other = AccountIdentity::new("@bob:example.org", "https://matrix.example.org").unwrap();
        let other_paths = StorePaths::derive(&root, &other).unwrap();
        other_paths.ensure_dirs().unwrap();
        let other_key = StoreKeyId::from_identity(&other);
        vault
            .set(&other_key, &StoreKeyMaterial::from_bytes([9; 32]))
            .unwrap();
        std::fs::write(root.join("matrix").join("login-accounts.json"), b"{}").unwrap();

        let decision = inspect_sign_in_store(&root, &identity(), &vault)
            .await
            .unwrap();
        assert_eq!(decision, SignInStore::Leftover);
        assert_eq!(decision.login_device_id(), None);
        let paths = StorePaths::derive(&root, &identity()).unwrap();
        assert!(paths.state_dir().join(CRYPTO_DB_NAME).is_file(), "kept");

        wipe_leftover_store(&root, &identity(), &vault).unwrap();
        assert!(!paths.account_root().exists());
        assert!(vault
            .get(&StoreKeyId::from_identity(&identity()))
            .unwrap()
            .is_none());
        // Other accounts and root-level files are untouched.
        assert!(other_paths.account_root().exists());
        assert!(vault.get(&other_key).unwrap().is_some());
        assert!(root.join("matrix").join("login-accounts.json").exists());
        assert_eq!(
            inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .unwrap(),
            SignInStore::Fresh {
                finished_pending_wipe: false
            }
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn a_soft_logout_reuses_the_store_and_its_device() {
        let root = temp_dir("soft");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "SOFTDEVICE").await;
        let paths = StorePaths::derive(&root, &identity()).unwrap();
        record_soft_logout(&paths, "SOFTDEVICE").unwrap();

        let decision = inspect_sign_in_store(&root, &identity(), &vault)
            .await
            .unwrap();
        assert_eq!(decision.login_device_id().as_deref(), Some("SOFTDEVICE"));
        assert!(paths.state_dir().join(CRYPTO_DB_NAME).is_file());
        assert!(paths.account_root().join(SESSION_END_RECORD_FILE).is_file());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn a_soft_logout_record_for_another_device_is_a_leftover() {
        let root = temp_dir("soft-mismatch");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "STOREDEVICE").await;
        let paths = StorePaths::derive(&root, &identity()).unwrap();
        record_soft_logout(&paths, "OTHERDEVICE").unwrap();
        assert_eq!(
            inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .unwrap(),
            SignInStore::Leftover
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    /// "Store exists, key gone" at sign-in is a leftover to wipe, never a
    /// reset prompt.
    #[tokio::test]
    async fn a_soft_logout_whose_key_is_gone_is_a_leftover_not_a_reset_prompt() {
        let root = temp_dir("soft-no-key");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "SOFTDEVICE").await;
        let paths = StorePaths::derive(&root, &identity()).unwrap();
        record_soft_logout(&paths, "SOFTDEVICE").unwrap();
        vault
            .delete(&StoreKeyId::from_identity(&identity()))
            .unwrap();
        assert_eq!(
            inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .unwrap(),
            SignInStore::Leftover
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    /// A sign-out whose wipe could not finish (here: the store key was
    /// already deleted) leaves "store exists, key gone". The next sign-in
    /// finishes the wipe instead of asking for a reset.
    #[tokio::test]
    async fn a_pending_wipe_is_finished_before_sign_in() {
        let root = temp_dir("pending");
        let vault = InMemoryStoreKeyVault::new();
        leftover_store(&root, &vault, "OLDDEVICE").await;
        let target = WipeTarget::resolve(&root, identity()).unwrap();
        mark_wipe_pending(&target).unwrap();
        vault
            .delete(&StoreKeyId::from_identity(&identity()))
            .unwrap();
        // Even a soft-logout record does not survive a pending wipe.
        record_soft_logout(target.paths(), "OLDDEVICE").unwrap();

        assert_eq!(
            inspect_sign_in_store(&root, &identity(), &vault)
                .await
                .unwrap(),
            SignInStore::Fresh {
                finished_pending_wipe: true
            }
        );
        assert!(!target.account_root().exists());
        assert!(!pending_wipe_marker_path(&target).exists());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn the_passphrase_matches_the_client_config() {
        let key = StoreKeyMaterial::from_bytes([0xab; 32]);
        let config = crate::app::client_builder::ClientBuildConfig::product_default(
            &std::env::temp_dir(),
            identity(),
            Some(StoreKeyMaterial::from_bytes([0xab; 32])),
        )
        .unwrap();
        assert_eq!(
            config.store_passphrase_hex().as_deref(),
            Some(passphrase_hex(key.as_bytes()).as_str())
        );
    }

    #[test]
    fn sign_in_never_peeks_a_dehydrated_device_and_sends_no_device_id_by_default() {
        let production = include_str!("crypto_device.rs")
            .split("#[cfg(test)]")
            .next()
            .expect("production source");
        assert!(production.contains("CryptoStore::load_account"));
        assert!(production.contains("soft_logout_device_id"));
        assert!(!production.contains("dehydrated"));
        assert!(!production.contains("msc3814"));
    }
}

#[cfg(test)]
mod live_tests {
    use super::*;
    use crate::app::{
        auth::{login_with_password, LoginOptions},
        client_builder::{build_unauthenticated_client, ClientBuildConfig},
        store::{InMemoryStoreKeyVault, StoreKeyId, StoreKeyMaterial},
    };
    use matrix_sdk::Client;

    /// Sign in, sign out on the server, wipe as a user sign-out does, sign
    /// in again: the homeserver must hand out a new device ID. The fixture
    /// touches only devices it created and always revokes the last one.
    #[tokio::test(flavor = "multi_thread", worker_threads = 4)]
    #[ignore = "requires authorized dedicated SYNARA_LIVE_* test credentials"]
    async fn live_sign_in_after_sign_out_gets_a_new_device() {
        let homeserver = std::env::var("SYNARA_LIVE_HOMESERVER").expect("test homeserver required");
        let username = std::env::var("SYNARA_LIVE_USERNAME").expect("test username required");
        let password = std::env::var("SYNARA_LIVE_PASSWORD").expect("test password required");
        let user = if username.starts_with('@') {
            username
        } else {
            format!(
                "@{}:{}",
                username,
                url::Url::parse(&homeserver).unwrap().host_str().unwrap()
            )
        };
        assert!(
            std::env::var("SYNARA_LIVE_CONFIRM_TEST_ACCOUNT").as_deref() == Ok("1"),
            "set SYNARA_LIVE_CONFIRM_TEST_ACCOUNT=1 for dedicated test account"
        );
        let identity = AccountIdentity::new(&user, &homeserver).expect("test identity");
        let vault = InMemoryStoreKeyVault::new();
        let mut nonce = [0_u8; 8];
        getrandom::fill(&mut nonce).expect("path entropy");
        let root = std::env::temp_dir().join(format!(
            "synara-relogin-proof-{:016x}",
            u64::from_be_bytes(nonce)
        ));
        std::fs::create_dir_all(&root).expect("proof directory");
        let mut current: Option<Client> = None;
        let result: Result<(), &'static str> = async {
            let sign_in = |vault: &InMemoryStoreKeyVault| {
                let key = StoreKeyMaterial::generate().map_err(|_| "key failed")?;
                vault
                    .set(&StoreKeyId::from_identity(&identity), &key)
                    .map_err(|_| "key save failed")?;
                ClientBuildConfig::product_default(&root, identity.clone(), Some(key))
                    .map_err(|_| "config failed")
            };
            let config = sign_in(&vault)?;
            current = Some(
                build_unauthenticated_client(&config)
                    .await
                    .map_err(|_| "client failed")?,
            );
            let client = current.as_ref().unwrap();
            login_with_password(client, &user, &password, &LoginOptions::default())
                .await
                .map_err(|_| "first login failed")?;
            let first = client.device_id().ok_or("first device missing")?.to_owned();
            client
                .matrix_auth()
                .logout()
                .await
                .map_err(|_| "first logout failed")?;
            current.take();
            let target = WipeTarget::resolve(&root, identity.clone()).map_err(|_| "target")?;
            wipe_account_store_durably(&target, &vault).map_err(|_| "wipe failed")?;

            let decision = inspect_sign_in_store(&root, &identity, &vault)
                .await
                .map_err(|_| "inspect failed")?;
            if decision
                != (SignInStore::Fresh {
                    finished_pending_wipe: false,
                })
            {
                return Err("wiped store offered a device id");
            }
            let config = sign_in(&vault)?;
            current = Some(
                build_unauthenticated_client(&config)
                    .await
                    .map_err(|_| "second client failed")?,
            );
            let client = current.as_ref().unwrap();
            login_with_password(client, &user, &password, &LoginOptions::default())
                .await
                .map_err(|_| "second login failed")?;
            let second = client.device_id().ok_or("second device missing")?;
            if second == first {
                return Err("sign-in after sign-out reused the device id");
            }
            Ok(())
        }
        .await;
        let revoked = if let Some(client) = current.as_ref().filter(|c| c.session().is_some()) {
            client.matrix_auth().logout().await.is_ok()
        } else {
            true
        };
        drop(current);
        let _ = std::fs::remove_dir_all(&root);
        assert!(revoked, "disposable device revocation failed");
        assert_eq!(result, Ok(()));
    }
}
