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
const PENDING_WIPE_MARKER_BODY: &[u8] = b"synara-account-wipe-pending-v1\n";

/// Path of the "wipe pending" marker for `target`'s account.
pub fn pending_wipe_marker_path(target: &WipeTarget) -> PathBuf {
    target.matrix_root().join(format!(
        "{}{PENDING_WIPE_MARKER_SUFFIX}",
        target.account_segment()
    ))
}

/// Whether a sign-out of this account started a wipe that has not finished.
///
/// While it is set, nothing may open, restore or reuse the account's store:
/// the user signed out, so the store, its key and any session material left
/// behind are leftovers to remove. An unreadable marker location counts as
/// pending so callers fail closed.
pub fn has_pending_wipe(target: &WipeTarget) -> bool {
    match fs::symlink_metadata(pending_wipe_marker_path(target)) {
        Ok(_) => true,
        Err(error) => error.kind() != std::io::ErrorKind::NotFound,
    }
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
    let marker = pending_wipe_marker_path(target);
    let staged = marker.with_extension("wipe-pending.tmp");
    {
        use std::io::Write;
        let mut file = fs::File::create(&staged)?;
        file.write_all(PENDING_WIPE_MARKER_BODY)?;
        file.sync_all()?;
    }
    fs::rename(&staged, &marker)?;
    sync_directory(matrix_root);
    Ok(())
}

fn clear_wipe_pending(target: &WipeTarget) -> Result<(), LifecycleError> {
    match fs::remove_file(pending_wipe_marker_path(target)) {
        Ok(()) => {
            sync_directory(target.matrix_root());
            Ok(())
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error.into()),
    }
}

#[cfg(unix)]
fn sync_directory(path: &Path) {
    if let Ok(directory) = fs::File::open(path) {
        let _ = directory.sync_all();
    }
}

#[cfg(not(unix))]
fn sync_directory(_path: &Path) {}

/// Wipe one account's store tree and store key, durably.
///
/// The "wipe pending" marker is written before anything is removed and
/// cleared only after the tree is gone and the key is deleted, so a crash,
/// a file another process still holds open (a Windows sharing violation
/// that outlasts the release wait) or a locked keyring leaves the marker for
/// [`complete_pending_wipe`] to finish. The key is deleted even when the
/// tree could not be removed: what is left can no longer be decrypted.
///
/// Returns the first failure after attempting every step.
pub fn wipe_account_store_durably<K: StoreKeyVault + ?Sized>(
    target: &WipeTarget,
    key_vault: &K,
) -> Result<WipeReport, LifecycleError> {
    assert_path_is_wipe_allowed(target, target.account_root())?;
    // Best effort: if even the marker cannot be written, the sign-in rule
    // (a leftover store without a soft-logout record is wiped) still covers
    // what this wipe leaves behind.
    let marked = mark_wipe_pending(target);

    let account_root = target.account_root();
    let tree = if account_root.exists() {
        remove_dir_all_once_released(account_root).map_err(LifecycleError::from)
    } else {
        Ok(())
    };
    let tree = tree.and_then(|()| {
        if account_root.exists() {
            Err(LifecycleError::WipeRefused {
                diagnostic_id: "p2.6-wipe-root-still-present",
                reason: "account root still present after remove_dir_all",
            })
        } else {
            Ok(())
        }
    });
    let key = key_vault
        .delete(&StoreKeyId::from_identity(target.identity()))
        .map_err(LifecycleError::from);

    let store_key_removed = match (tree, key) {
        (Ok(()), Ok(removed)) => removed,
        (Err(error), _) | (Ok(()), Err(error)) => return Err(error),
    };
    // Everything is gone; a marker that could not be written has nothing
    // left to record.
    drop(marked);
    clear_wipe_pending(target)?;
    Ok(WipeReport {
        account_segment: target.account_segment().to_owned(),
        account_root_removed: true,
        store_key_removed,
        wipe_target_kind: WIPE_TARGET_KIND_ACCOUNT_ROOT.to_owned(),
    })
}

/// Finish a wipe an earlier sign-out left pending. `Ok(true)` when one was
/// pending and is now complete, `Ok(false)` when none was pending, and an
/// error (marker kept) while it still cannot complete.
pub fn complete_pending_wipe<K: StoreKeyVault + ?Sized>(
    target: &WipeTarget,
    key_vault: &K,
) -> Result<bool, LifecycleError> {
    if !has_pending_wipe(target) {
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
        assert!(!has_pending_wipe(&target));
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
        assert!(has_pending_wipe(&target), "the marker survives the failure");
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
        assert!(has_pending_wipe(&target));

        fs::set_permissions(&state, fs::Permissions::from_mode(0o700)).unwrap();
        assert!(complete_pending_wipe(&target, &vault).unwrap());
        assert!(!target.account_root().exists());
        assert!(!has_pending_wipe(&target));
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
        assert!(has_pending_wipe(&target));
        assert!(!target.account_root().exists());
        let _ = fs::remove_dir_all(root);
    }
}
