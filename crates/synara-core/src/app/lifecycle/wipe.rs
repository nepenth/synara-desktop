//! Exact-target local wipe of per-account Matrix store paths (P2.6).
//!
//! Destroys **one** account's native store tree under the derived
//! `account_root`. Never wipes the Matrix root, app-data root, sibling
//! accounts, or non-Matrix local data.
//!
//! Store open / vault failures must **not** call into this module (plan §8.3).
//! Its callers are a user-initiated sign-out, a user-confirmed store reset,
//! and a password sign-in that finds a leftover store without a soft-logout
//! record, once the homeserver accepted the credentials
//! (`app::auth::inspect_sign_in_store`, `app::auth::wipe_leftover_store`).

use std::fs;
use std::path::{Component, Path, PathBuf};

use crate::app::store::{
    AccountIdentity, StoreKeyId, StoreKeyVault, StorePathError, StorePaths,
    MATRIX_STORE_ROOT_SEGMENT,
};

use super::LifecycleError;

/// Resolved wipe target for exactly one account under one app-data root.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WipeTarget {
    identity: AccountIdentity,
    app_data_root: PathBuf,
    paths: StorePaths,
    matrix_root: PathBuf,
}

impl WipeTarget {
    /// Resolve and validate a wipe target. Performs **no** deletion.
    ///
    /// Requirements:
    /// - `app_data_root` absolute, non-empty, no `..` components
    /// - identity fully validated
    /// - account root is exactly one normal component under `{root}/matrix/`
    pub fn resolve(
        app_data_root: impl AsRef<Path>,
        identity: AccountIdentity,
    ) -> Result<Self, LifecycleError> {
        let app_data_root = app_data_root.as_ref();
        validate_app_data_root(app_data_root)?;

        let paths = StorePaths::derive(app_data_root, &identity).map_err(map_path_err)?;
        let matrix_root = app_data_root.join(MATRIX_STORE_ROOT_SEGMENT);

        let target = Self {
            identity,
            app_data_root: app_data_root.to_path_buf(),
            paths,
            matrix_root,
        };
        assert_exact_account_root(&target)?;
        Ok(target)
    }

    pub fn identity(&self) -> &AccountIdentity {
        &self.identity
    }

    pub fn app_data_root(&self) -> &Path {
        &self.app_data_root
    }

    pub fn matrix_root(&self) -> &Path {
        &self.matrix_root
    }

    pub fn paths(&self) -> &StorePaths {
        &self.paths
    }

    pub fn account_segment(&self) -> &str {
        self.paths.account_segment()
    }

    pub fn account_root(&self) -> &Path {
        self.paths.account_root()
    }
}

/// Bounded wipe target category for privacy-safe reports (R0.6 / REV-003).
pub const WIPE_TARGET_KIND_ACCOUNT_ROOT: &str = "account_root";

/// Privacy-safe wipe report (no absolute paths, URLs, or user IDs).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WipeReport {
    pub account_segment: String,
    /// True when account root is absent after the operation (idempotent).
    pub account_root_removed: bool,
    pub store_key_removed: bool,
    /// Bounded wipe target kind — never an absolute filesystem path.
    pub wipe_target_kind: String,
}

/// Assert the resolved account root is a direct child of the matrix root.
pub fn assert_exact_account_root(target: &WipeTarget) -> Result<(), LifecycleError> {
    let root = target.account_root();
    if root == target.app_data_root() || root == target.matrix_root() {
        return Err(LifecycleError::WipeRefused {
            diagnostic_id: "p2.6-refuse-root-wipe",
            reason: "refusing to wipe app-data or matrix root",
        });
    }
    if root.parent() != Some(target.matrix_root()) {
        return Err(LifecycleError::WipeRefused {
            diagnostic_id: "p2.6-refuse-nested-or-sibling-layout",
            reason: "account root must be a direct child of matrix root",
        });
    }
    let file_name = root.file_name().and_then(|s| s.to_str());
    if file_name != Some(target.account_segment()) {
        return Err(LifecycleError::TargetMismatch {
            diagnostic_id: "p2.6-account-segment-name-mismatch",
        });
    }
    Ok(())
}

/// Refuse wipe if `candidate` is not exactly the derived account root.
pub fn assert_path_is_wipe_allowed(
    target: &WipeTarget,
    candidate: &Path,
) -> Result<(), LifecycleError> {
    if candidate.as_os_str().is_empty() {
        return Err(LifecycleError::WipeRefused {
            diagnostic_id: "p2.6-empty-wipe-candidate",
            reason: "empty path",
        });
    }
    for comp in candidate.components() {
        if matches!(comp, Component::ParentDir) {
            return Err(LifecycleError::PathEscapesRoot {
                diagnostic_id: "p2.6-wipe-parent-dir-component",
            });
        }
    }
    if candidate == target.app_data_root() || candidate == target.matrix_root() {
        return Err(LifecycleError::WipeRefused {
            diagnostic_id: "p2.6-refuse-root-wipe",
            reason: "refusing to wipe app-data or matrix root",
        });
    }
    if candidate != target.account_root() {
        return Err(LifecycleError::TargetMismatch {
            diagnostic_id: "p2.6-wipe-path-not-exact-account-root",
        });
    }
    // Symlink account roots are refused (avoid following out of the tree).
    if target.account_root().exists() {
        let meta = fs::symlink_metadata(target.account_root())?;
        if meta.file_type().is_symlink() {
            return Err(LifecycleError::WipeRefused {
                diagnostic_id: "p2.6-refuse-symlink-wipe-target",
                reason: "refusing to wipe symlink account root",
            });
        }
    }
    assert_exact_account_root(target)?;
    Ok(())
}

/// Wipe the exact account store tree. Optionally delete the store encryption key.
///
/// Idempotent when the account root is already absent.
pub fn wipe_account_store<K: StoreKeyVault + ?Sized>(
    target: &WipeTarget,
    key_vault: Option<&K>,
) -> Result<WipeReport, LifecycleError> {
    assert_path_is_wipe_allowed(target, target.account_root())?;

    let account_root = target.account_root();
    if account_root.exists() {
        remove_dir_all_once_released(account_root)?;
    }
    if account_root.exists() {
        return Err(LifecycleError::WipeRefused {
            diagnostic_id: "p2.6-wipe-root-still-present",
            reason: "account root still present after remove_dir_all",
        });
    }

    let mut store_key_removed = false;
    if let Some(vault) = key_vault {
        let key_id = StoreKeyId::from_identity(target.identity());
        store_key_removed = vault.delete(&key_id)?;
    }

    Ok(WipeReport {
        account_segment: target.account_segment().to_owned(),
        account_root_removed: true,
        store_key_removed,
        wipe_target_kind: WIPE_TARGET_KIND_ACCOUNT_ROOT.to_owned(),
    })
}

/// Suffix of the durable "wipe pending" marker, a file beside the account
/// root (`{matrix_root}/{account_segment}.wipe-pending`). It lives outside
/// the account root so removing that tree cannot remove the marker first.
pub const PENDING_WIPE_MARKER_SUFFIX: &str = ".wipe-pending";
/// Tombstone written when a finished wipe's marker cannot be deleted. It
/// names the marker's nonce, so that marker no longer counts as pending and
/// a new store for the account is never wiped by it.
const WIPE_DONE_SUFFIX: &str = ".wipe-done";
const PENDING_WIPE_MARKER_PREFIX: &str = "synara-account-wipe-pending-v1 ";
const MAX_MARKER_BYTES: u64 = 256;

/// Path of the "wipe pending" marker for `target`'s account.
pub fn pending_wipe_marker_path(target: &WipeTarget) -> PathBuf {
    target.matrix_root().join(format!(
        "{}{PENDING_WIPE_MARKER_SUFFIX}",
        target.account_segment()
    ))
}

fn wipe_done_path(target: &WipeTarget) -> PathBuf {
    target
        .matrix_root()
        .join(format!("{}{WIPE_DONE_SUFFIX}", target.account_segment()))
}

fn marker_unreadable() -> LifecycleError {
    LifecycleError::WipeRefused {
        diagnostic_id: "p2.6-wipe-marker-unreadable",
        reason: "the wipe-pending marker could not be read",
    }
}

/// Read a small marker file. `Ok(None)` only for `NotFound`; any other error
/// is "could not determine" and is returned as an error.
fn read_marker_file(path: &Path) -> Result<Option<String>, LifecycleError> {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err(marker_unreadable()),
    };
    if !meta.is_file() || meta.len() > MAX_MARKER_BYTES {
        return Err(marker_unreadable());
    }
    match fs::read(path) {
        Ok(bytes) => String::from_utf8(bytes)
            .map(Some)
            .map_err(|_| marker_unreadable()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err(marker_unreadable()),
    }
}

/// The nonce of the pending wipe, if one is pending.
///
/// Only a successfully read, well-formed marker without a matching
/// tombstone is pending. A missing marker is not. Anything else (an I/O or
/// permission error, a stale handle, a malformed file) is "could not
/// determine": an error, on which callers fail without destroying anything.
fn pending_wipe_nonce(target: &WipeTarget) -> Result<Option<String>, LifecycleError> {
    let Some(body) = read_marker_file(&pending_wipe_marker_path(target))? else {
        return Ok(None);
    };
    let nonce = body
        .strip_prefix(PENDING_WIPE_MARKER_PREFIX)
        .and_then(|rest| rest.strip_suffix('\n'))
        .filter(|nonce| nonce.len() == 32 && nonce.bytes().all(|b| b.is_ascii_hexdigit()))
        .ok_or_else(marker_unreadable)?
        .to_owned();
    match read_marker_file(&wipe_done_path(target))? {
        Some(done) if done.trim_end() == nonce => Ok(None),
        _ => Ok(Some(nonce)),
    }
}

/// Whether a confirmed sign-out of this account started a wipe that has not
/// finished.
///
/// While it is pending, nothing may open, restore or reuse the account's
/// store: the user signed out, so the store, its key and any session
/// material left behind are leftovers to remove. `Err` means the marker
/// could not be read: callers fail the operation and wipe nothing.
pub fn has_pending_wipe(target: &WipeTarget) -> Result<bool, LifecycleError> {
    pending_wipe_nonce(target).map(|nonce| nonce.is_some())
}

/// Record durably that this account's store must be wiped before any later
/// store open or sign-in. Never creates the account root.
pub fn mark_wipe_pending(target: &WipeTarget) -> Result<(), LifecycleError> {
    assert_exact_account_root(target)?;
    let matrix_root = target.matrix_root();
    if fs::symlink_metadata(matrix_root).is_ok_and(|meta| meta.file_type().is_symlink()) {
        return Err(LifecycleError::WipeRefused {
            diagnostic_id: "p2.6-refuse-symlink-matrix-root",
            reason: "refusing to write a wipe marker under a symlink",
        });
    }
    fs::create_dir_all(matrix_root)?;
    let mut nonce = [0_u8; 16];
    getrandom::fill(&mut nonce).map_err(|_| LifecycleError::WipeRefused {
        diagnostic_id: "p2.6-wipe-marker-entropy",
        reason: "no entropy for the wipe marker",
    })?;
    let nonce: String = nonce.iter().map(|b| format!("{b:02x}")).collect();
    let marker = pending_wipe_marker_path(target);
    let staged = marker.with_extension("wipe-pending.tmp");
    {
        use std::io::Write;
        let mut file = fs::File::create(&staged)?;
        file.write_all(format!("{PENDING_WIPE_MARKER_PREFIX}{nonce}\n").as_bytes())?;
        file.sync_all()?;
    }
    fs::rename(&staged, &marker)?;
    sync_directory(matrix_root);
    // The marker just written is the one that counts.
    if pending_wipe_nonce(target)? != Some(nonce) {
        return Err(marker_unreadable());
    }
    Ok(())
}

/// Retire the marker of a finished wipe. If it cannot be deleted, a
/// tombstone naming its nonce retires it instead, so it never blocks sign-in
/// and never applies to a store created later. Only when neither works is
/// the wipe reported incomplete.
fn retire_wipe_marker(target: &WipeTarget, nonce: Option<&str>) -> Result<(), LifecycleError> {
    match fs::remove_file(pending_wipe_marker_path(target)) {
        Ok(()) => {
            let _ = fs::remove_file(wipe_done_path(target));
            sync_directory(target.matrix_root());
            return Ok(());
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            let _ = fs::remove_file(wipe_done_path(target));
            return Ok(());
        }
        Err(_) => {}
    }
    let Some(nonce) = nonce else {
        return Err(marker_unreadable());
    };
    let done = wipe_done_path(target);
    let staged = done.with_extension("wipe-done.tmp");
    let written = (|| -> std::io::Result<()> {
        use std::io::Write;
        let mut file = fs::File::create(&staged)?;
        file.write_all(format!("{nonce}\n").as_bytes())?;
        file.sync_all()?;
        fs::rename(&staged, &done)
    })();
    written.map_err(LifecycleError::from)?;
    sync_directory(target.matrix_root());
    if pending_wipe_nonce(target)?.is_some() {
        return Err(marker_unreadable());
    }
    Ok(())
}

#[cfg(unix)]
fn sync_directory(path: &Path) {
    if let Ok(directory) = fs::File::open(path) {
        let _ = directory.sync_all();
    }
}

#[cfg(not(unix))]
fn sync_directory(_path: &Path) {}

/// `Ok(true)` only when `path` verifiably does not exist (`NotFound`).
fn verifiably_absent(path: &Path) -> Result<bool, LifecycleError> {
    match fs::symlink_metadata(path) {
        Ok(_) => Ok(false),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(true),
        Err(error) => Err(error.into()),
    }
}

/// Wipe one account's store tree and store key, durably.
///
/// **Key invariant:** the store key is deleted only when the account tree is
/// verifiably gone, or when a well-formed pending marker for this wipe was
/// durably written (and read back) *before* the tree removal was attempted.
/// So a key is never lost while its store stays behind unless the next store
/// open, restore or sign-in is sure to find the marker and finish the wipe;
/// "store exists, key gone" is then completed, never shown as a reset prompt
/// and never silently opened.
///
/// The marker is retired only after the tree is gone and the key deleted;
/// a marker that cannot be deleted is retired by a tombstone. Returns the
/// first failure after attempting every allowed step.
pub fn wipe_account_store_durably<K: StoreKeyVault + ?Sized>(
    target: &WipeTarget,
    key_vault: &K,
) -> Result<WipeReport, LifecycleError> {
    assert_path_is_wipe_allowed(target, target.account_root())?;
    // A fresh marker, or (when it cannot be rewritten) the well-formed one a
    // confirmed sign-out already left.
    let _ = mark_wipe_pending(target);
    let nonce = pending_wipe_nonce(target).ok().flatten();
    let marked = nonce.is_some();

    let account_root = target.account_root();
    let tree = match verifiably_absent(account_root) {
        Ok(true) => Ok(()),
        Ok(false) => remove_dir_all_once_released(account_root)
            .map_err(LifecycleError::from)
            .and_then(|()| match verifiably_absent(account_root)? {
                true => Ok(()),
                false => Err(LifecycleError::WipeRefused {
                    diagnostic_id: "p2.6-wipe-root-still-present",
                    reason: "account root still present after remove_dir_all",
                }),
            }),
        Err(error) => Err(error),
    };
    if let Err(error) = tree {
        if marked {
            // The marker makes the next open finish this wipe: the store
            // left behind must already be undecryptable.
            let _ = key_vault.delete(&StoreKeyId::from_identity(target.identity()));
        }
        return Err(error);
    }
    let key_id = StoreKeyId::from_identity(target.identity());
    let store_key_removed = key_vault.delete(&key_id).map_err(LifecycleError::from)?;
    if let Err(error) = retire_wipe_marker(target, nonce.as_deref()) {
        // Tree and key are verifiably gone, so the wipe is done even though
        // its marker could not be retired (it is retried next time). This
        // never refuses a sign-in: a new store needs a writable matrix root,
        // where the tombstone above would have been written.
        let key_absent = matches!(key_vault.get(&key_id), Ok(None));
        if !(key_absent && verifiably_absent(account_root)?) {
            return Err(error);
        }
    }
    Ok(WipeReport {
        account_segment: target.account_segment().to_owned(),
        account_root_removed: true,
        store_key_removed,
        wipe_target_kind: WIPE_TARGET_KIND_ACCOUNT_ROOT.to_owned(),
    })
}

/// Finish a wipe an earlier confirmed sign-out left pending. `Ok(true)` when
/// one was pending and is now complete, `Ok(false)` when none was pending,
/// and an error (nothing removed beyond what the wipe allows) when it still
/// cannot complete or the marker cannot be read.
pub fn complete_pending_wipe<K: StoreKeyVault + ?Sized>(
    target: &WipeTarget,
    key_vault: &K,
) -> Result<bool, LifecycleError> {
    if !has_pending_wipe(target)? {
        return Ok(false);
    }
    wipe_account_store_durably(target, key_vault).map(|_| true)
}
/// Removes `path`, waiting briefly on Windows for SQLite handles to close.
///
/// The SDK closes a dropped client's store connections on its runtime a moment
/// later. Unix unlinks open files, but Windows refuses with a sharing violation
/// until the last handle is gone, so a wipe right after sign-out would fail.
fn remove_dir_all_once_released(path: &Path) -> std::io::Result<()> {
    #[cfg(windows)]
    {
        // ERROR_SHARING_VIOLATION and ERROR_LOCK_VIOLATION.
        const STILL_OPEN: [i32; 2] = [32, 33];
        const ATTEMPTS: u32 = 50;
        for _ in 1..ATTEMPTS {
            match fs::remove_dir_all(path) {
                Err(error)
                    if error
                        .raw_os_error()
                        .is_some_and(|code| STILL_OPEN.contains(&code)) =>
                {
                    std::thread::sleep(std::time::Duration::from_millis(100));
                }
                result => return result,
            }
        }
    }
    fs::remove_dir_all(path)
}

fn validate_app_data_root(root: &Path) -> Result<(), LifecycleError> {
    if root.as_os_str().is_empty() {
        return Err(LifecycleError::InvalidTarget {
            diagnostic_id: "p2.6-empty-app-data-root",
        });
    }
    if !root.is_absolute() {
        return Err(LifecycleError::InvalidTarget {
            diagnostic_id: "p2.6-relative-app-data-root",
        });
    }
    for comp in root.components() {
        if matches!(comp, Component::ParentDir) {
            return Err(LifecycleError::PathEscapesRoot {
                diagnostic_id: "p2.6-app-data-root-parent-dir",
            });
        }
    }
    Ok(())
}

fn map_path_err(err: StorePathError) -> LifecycleError {
    match err {
        StorePathError::PathEscapesRoot => LifecycleError::PathEscapesRoot {
            diagnostic_id: "p2.6-store-path-escapes-root",
        },
        StorePathError::RelativeAppDataRoot => LifecycleError::InvalidTarget {
            diagnostic_id: "r0.4-relative-app-data-root",
        },
        StorePathError::SymlinkRefused => LifecycleError::WipeRefused {
            diagnostic_id: "r0.4-symlink-refused",
            reason: "managed store path must not be a symlink",
        },
        StorePathError::Io(e) => LifecycleError::Io(e),
    }
}

#[cfg(test)]
mod durable_tests {
    use super::*;
    use crate::app::store::{InMemoryStoreKeyVault, StoreKeyMaterial};

    fn root(tag: &str) -> PathBuf {
        let root = std::env::temp_dir().join(format!(
            "synara-durable-wipe-{tag}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&root).unwrap();
        root
    }

    fn account(user: &str) -> AccountIdentity {
        AccountIdentity::new(user, "https://matrix.example.org").unwrap()
    }

    fn with_store(root: &Path, identity: &AccountIdentity, vault: &InMemoryStoreKeyVault) {
        let paths = StorePaths::derive(root, identity).unwrap();
        paths.ensure_dirs().unwrap();
        fs::write(paths.state_dir().join("matrix-sdk-crypto.sqlite3"), b"x").unwrap();
        fs::create_dir_all(paths.account_root().join("x509")).unwrap();
        vault
            .set(
                &StoreKeyId::from_identity(identity),
                &StoreKeyMaterial::from_bytes([3; 32]),
            )
            .unwrap();
    }

    #[test]
    fn a_sign_out_wipe_removes_only_that_account_and_its_key() {
        let root = root("exact");
        let vault = InMemoryStoreKeyVault::new();
        let alice = account("@alice:example.org");
        let bob = account("@bob:example.org");
        with_store(&root, &alice, &vault);
        with_store(&root, &bob, &vault);
        let root_level = root
            .join(MATRIX_STORE_ROOT_SEGMENT)
            .join("login-accounts.json");
        fs::write(&root_level, b"{}").unwrap();
        let app_level = root.join(".synara-nse-store-ready-v1");
        fs::write(&app_level, b"ready-v1").unwrap();

        let target = WipeTarget::resolve(&root, alice.clone()).unwrap();
        let report = wipe_account_store_durably(&target, &vault).unwrap();
        assert!(report.account_root_removed && report.store_key_removed);
        assert!(!target.account_root().exists());
        assert!(!has_pending_wipe(&target).unwrap());
        assert!(vault
            .get(&StoreKeyId::from_identity(&alice))
            .unwrap()
            .is_none());
        let bob_target = WipeTarget::resolve(&root, bob.clone()).unwrap();
        assert!(bob_target.account_root().exists());
        assert!(vault
            .get(&StoreKeyId::from_identity(&bob))
            .unwrap()
            .is_some());
        assert!(root_level.exists() && app_level.exists());
        // Idempotent.
        wipe_account_store_durably(&target, &vault).unwrap();
        let _ = fs::remove_dir_all(root);
    }

    /// A tree that cannot be removed (a file still held open on Windows
    /// past the release wait; here a read-only directory) leaves the marker
    /// beside the account root. The key is gone, so what is left cannot be
    /// decrypted, and the next attempt finishes the wipe.
    #[cfg(unix)]
    #[test]
    fn a_wipe_that_cannot_finish_stays_pending_until_completed() {
        use std::os::unix::fs::PermissionsExt;
        let root = root("pending");
        let vault = InMemoryStoreKeyVault::new();
        let alice = account("@alice:example.org");
        with_store(&root, &alice, &vault);
        let target = WipeTarget::resolve(&root, alice.clone()).unwrap();
        let state = target.paths().state_dir().to_path_buf();
        fs::set_permissions(&state, fs::Permissions::from_mode(0o500)).unwrap();

        assert!(wipe_account_store_durably(&target, &vault).is_err());
        assert!(
            has_pending_wipe(&target).unwrap(),
            "the marker survives the failure"
        );
        assert!(pending_wipe_marker_path(&target).starts_with(target.matrix_root()));
        assert!(!pending_wipe_marker_path(&target).starts_with(target.account_root()));
        assert!(vault
            .get(&StoreKeyId::from_identity(&alice))
            .unwrap()
            .is_none());
        assert!(
            complete_pending_wipe(&target, &vault).is_err(),
            "still blocked"
        );
        assert!(has_pending_wipe(&target).unwrap());

        fs::set_permissions(&state, fs::Permissions::from_mode(0o700)).unwrap();
        assert!(complete_pending_wipe(&target, &vault).unwrap());
        assert!(!target.account_root().exists());
        assert!(!has_pending_wipe(&target).unwrap());
        assert!(
            !complete_pending_wipe(&target, &vault).unwrap(),
            "nothing pending"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn marking_a_wipe_pending_never_creates_the_account_root() {
        let root = root("mark");
        let target = WipeTarget::resolve(&root, account("@alice:example.org")).unwrap();
        mark_wipe_pending(&target).unwrap();
        assert!(has_pending_wipe(&target).unwrap());
        assert!(!target.account_root().exists());
        let _ = fs::remove_dir_all(root);
    }

    fn intact(target: &WipeTarget, vault: &InMemoryStoreKeyVault) -> bool {
        target.account_root().exists()
            && vault
                .get(&StoreKeyId::from_identity(target.identity()))
                .unwrap()
                .is_some()
    }

    /// Only a readable, well-formed marker is pending. Anything that cannot
    /// be determined fails without removing the store or its key.
    #[test]
    fn an_unreadable_or_malformed_marker_is_not_pending_and_wipes_nothing() {
        let root = root("unreadable");
        let vault = InMemoryStoreKeyVault::new();
        let alice = account("@alice:example.org");
        with_store(&root, &alice, &vault);
        let target = WipeTarget::resolve(&root, alice).unwrap();
        let marker = pending_wipe_marker_path(&target);

        // Not a marker file (a directory): cannot be read as one.
        fs::create_dir_all(&marker).unwrap();
        assert!(has_pending_wipe(&target).is_err());
        assert!(complete_pending_wipe(&target, &vault).is_err());
        assert!(intact(&target, &vault));
        fs::remove_dir_all(&marker).unwrap();

        // Junk content.
        fs::write(&marker, b"something else\n").unwrap();
        assert!(has_pending_wipe(&target).is_err());
        assert!(complete_pending_wipe(&target, &vault).is_err());
        assert!(intact(&target, &vault));
        fs::remove_file(&marker).unwrap();

        // A stat error (EACCES) on the marker location.
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            mark_wipe_pending(&target).unwrap();
            let matrix_root = target.matrix_root().to_path_buf();
            fs::set_permissions(&matrix_root, fs::Permissions::from_mode(0o000)).unwrap();
            let pending = has_pending_wipe(&target);
            let completed = complete_pending_wipe(&target, &vault);
            fs::set_permissions(&matrix_root, fs::Permissions::from_mode(0o700)).unwrap();
            assert!(pending.is_err());
            assert!(completed.is_err());
            assert!(intact(&target, &vault));
        }
        // No marker at all: not pending.
        let _ = fs::remove_file(&marker);
        assert!(!has_pending_wipe(&target).unwrap());
        let _ = fs::remove_dir_all(root);
    }

    /// The key invariant: with no marker written and the tree still there,
    /// the key stays, so the store is never left undecryptable unnoticed.
    #[cfg(unix)]
    #[test]
    fn the_key_stays_when_no_marker_was_written_and_the_tree_could_not_be_removed() {
        use std::os::unix::fs::PermissionsExt;
        let root = root("no-marker");
        let vault = InMemoryStoreKeyVault::new();
        let alice = account("@alice:example.org");
        with_store(&root, &alice, &vault);
        let target = WipeTarget::resolve(&root, alice).unwrap();
        let matrix_root = target.matrix_root().to_path_buf();
        // Read-only matrix root: no marker can be written, the account root
        // cannot be unlinked.
        fs::set_permissions(&matrix_root, fs::Permissions::from_mode(0o500)).unwrap();
        let result = wipe_account_store_durably(&target, &vault);
        fs::set_permissions(&matrix_root, fs::Permissions::from_mode(0o700)).unwrap();
        assert!(result.is_err());
        assert!(target.account_root().exists());
        assert!(
            vault
                .get(&StoreKeyId::from_identity(target.identity()))
                .unwrap()
                .is_some(),
            "the key is kept: nothing would finish this wipe"
        );
        assert!(!has_pending_wipe(&target).unwrap());
        let _ = fs::remove_dir_all(root);
    }

    /// A finished wipe whose marker cannot be deleted (here: an immutable
    /// file) is retired by a tombstone: it neither blocks the next sign-in
    /// nor applies to a store created afterwards.
    #[cfg(target_os = "macos")]
    #[test]
    fn a_finished_wipe_with_an_undeletable_marker_does_not_block_sign_in() {
        let root = root("stuck-marker");
        let vault = InMemoryStoreKeyVault::new();
        let alice = account("@alice:example.org");
        with_store(&root, &alice, &vault);
        let target = WipeTarget::resolve(&root, alice.clone()).unwrap();
        mark_wipe_pending(&target).unwrap();
        let marker = pending_wipe_marker_path(&target);
        let chflags = |flag: &str| {
            std::process::Command::new("chflags")
                .arg(flag)
                .arg(&marker)
                .status()
                .unwrap()
        };
        assert!(chflags("uchg").success());
        let completed = complete_pending_wipe(&target, &vault);
        let after = has_pending_wipe(&target);
        // A new store for the account after the wipe.
        with_store(&root, &alice, &vault);
        let still = has_pending_wipe(&target);
        assert!(chflags("nouchg").success());
        assert!(completed.unwrap(), "done although the marker stayed");
        assert!(marker.exists());
        assert!(!after.unwrap());
        assert!(
            !still.unwrap(),
            "the stale marker never targets the new store"
        );
        assert!(intact(&target, &vault));
        let _ = fs::remove_dir_all(root);
    }
}
