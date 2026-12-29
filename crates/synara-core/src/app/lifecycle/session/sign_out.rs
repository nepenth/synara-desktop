//! Shell-neutral sign-out intent, durable wipe orchestration, orphan logout
//! cleanup, restore refusal after sign-out, and server-ended session records.

use std::path::Path;

use super::{
    clear_native_logout_material, clear_persisted_logout_material, locator_account_identity,
    read_active_locator, SessionFault, SessionFaultKind, SessionLocator,
};
use crate::app::lifecycle::{
    clear_session_end_record, complete_pending_wipe, has_pending_wipe, mark_wipe_pending,
    record_soft_logout, wipe_account_store_durably, SessionMaterialVault, WipeTarget,
};
use crate::app::store::{AccountIdentity, StoreKeyVault, StorePaths};

/// What a logout call may do to the account's local store.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogoutIntent {
    /// The user confirmed Log Out in the dialog (`wipeLocalData: true`).
    UserConfirmedWipe,
    /// Any other caller, including automatic clean-up after a server-ended
    /// session: end the session, never wipe.
    LocalOnly,
    /// The rejection watcher retiring a rejected generation. Never wipes.
    ServerEnded,
}

impl LogoutIntent {
    pub fn from_request(
        expected_session_generation: Option<u64>,
        wipe_local_data: Option<bool>,
    ) -> Self {
        match (expected_session_generation, wipe_local_data) {
            (Some(_), _) => Self::ServerEnded,
            (None, Some(true)) => Self::UserConfirmedWipe,
            (None, _) => Self::LocalOnly,
        }
    }
}

/// Why a session ends, which decides what happens to its local store.
pub enum SessionEnding {
    /// The user signed out: the store and its key are wiped (D-LOGOUT-WIPE),
    /// whether or not the homeserver answered `/logout`.
    SignedOut(AccountIdentity),
    /// Synara ended the session without a request to wipe. The store stays,
    /// and any soft-logout record is cleared: the device is gone from the
    /// server, so the next sign-in treats the store as a leftover.
    EndedBySynara(AccountIdentity),
    /// The homeserver rejected the session. Nothing is wiped now; the next
    /// sign-in reuses the store only after a soft logout.
    ServerEnded {
        account: AccountIdentity,
        soft_logout_device_id: Option<String>,
    },
}

/// The user's sign-out, last step: wipe the account's store tree and store
/// key, durably. When credential cleanup or Core close did not finish, or the
/// wipe itself cannot, a "wipe pending" marker makes the next restore or
/// sign-in finish it before anything opens the store. Never fails logout.
pub fn wipe_after_sign_out_with<K: StoreKeyVault + ?Sized>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    teardown_finished: bool,
    key_vault: &K,
) {
    let Ok(target) = WipeTarget::resolve(app_data_root, identity.clone()) else {
        return;
    };
    crate::ffi_runtime::block_in_place_if_worker(|| {
        if teardown_finished {
            let _ = wipe_account_store_durably(&target, key_vault);
        } else {
            let _ = mark_wipe_pending(&target);
        }
    });
}

/// Logout with no installed session. Clears whatever credentials the locator
/// names and wipes only for [`LogoutIntent::UserConfirmedWipe`].
pub fn finish_orphan_sign_out<V: SessionMaterialVault + ?Sized, K: StoreKeyVault + ?Sized>(
    root: &Path,
    intent: LogoutIntent,
    server_ended_account: Option<AccountIdentity>,
    session_vault: &V,
    key_vault: &K,
    record_pending_cleanup: impl FnOnce(SessionLocator),
) -> Result<(), SessionFault> {
    let located = read_active_locator(root).ok();
    let cleared = clear_persisted_logout_material(session_vault, root).inspect_err(|_| {
        if let Some(identity) = located.clone() {
            record_pending_cleanup(identity);
        }
    });
    if intent == LogoutIntent::UserConfirmedWipe {
        let account = located
            .as_ref()
            .and_then(|identity| locator_account_identity(identity).ok())
            .or(server_ended_account);
        if let Some(account) = account {
            wipe_after_sign_out_with(root, &account, cleared.is_ok(), key_vault);
        }
    }
    cleared
}

/// A sign-out of this account whose wipe has not finished: nothing of it may
/// come back. Forget what credentials are left, finish the wipe, and report
/// that no session can be restored.
pub fn refuse_restore_after_sign_out_with<
    V: SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
>(
    app_data_root: &Path,
    identity: &SessionLocator,
    account: &AccountIdentity,
    session_vault: &V,
    key_vault: &K,
) -> Result<(), SessionFault> {
    let target = WipeTarget::resolve(app_data_root, account.clone())
        .map_err(|_| SessionFault::unavailable("p3.2-login-store-migration-failed"))?;
    // An unreadable marker is "could not determine": fail this restore and
    // touch neither credentials nor the store.
    let pending = has_pending_wipe(&target)
        .map_err(|_| SessionFault::unavailable("p3.2-login-store-open-failed"))?;
    if !pending {
        return Ok(());
    }
    crate::ffi_runtime::block_in_place_if_worker(|| {
        // Keep the pending-wipe marker until credentials actually clear so a
        // later restore cannot proceed while stale tokens remain in the vault.
        if clear_native_logout_material(session_vault, identity, app_data_root).is_ok() {
            let _ = complete_pending_wipe(&target, key_vault);
        }
    });
    Err(SessionFault::new(
        SessionFaultKind::Forbidden,
        "No restorable native Matrix session is available.",
        "d0.1-session-restore-failed",
    ))
}

/// Record how a server-ended session ended in its store, for the next
/// sign-in: a soft logout keeps the device, anything else does not.
pub fn record_server_ended_session(
    app_data_root: &Path,
    identity: &AccountIdentity,
    soft_logout_device_id: Option<&str>,
) {
    let Ok(paths) = StorePaths::derive(app_data_root, identity) else {
        return;
    };
    let _ = match soft_logout_device_id {
        Some(device_id) => record_soft_logout(&paths, device_id),
        None => clear_session_end_record(&paths),
    };
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::PathBuf;

    use super::*;
    use crate::app::lifecycle::session::write_active_locator;
    use crate::app::lifecycle::{
        pending_wipe_marker_path, soft_logout_device_id, InMemorySessionMaterialVault,
    };
    use crate::app::store::{InMemoryStoreKeyVault, StoreKeyId, StoreKeyMaterial, StoreKeyVault};

    struct TempRoot(PathBuf);

    impl TempRoot {
        fn new(tag: &str) -> Self {
            let nanos = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let root = std::env::temp_dir().join(format!("synara-sign-out-{tag}-{nanos}"));
            fs::create_dir_all(&root).unwrap();
            Self(root)
        }

        fn path(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TempRoot {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn alice() -> (SessionLocator, AccountIdentity) {
        let locator = SessionLocator {
            user_id: "@alice:example.org".to_owned(),
            device_id: "DEVICE".to_owned(),
            homeserver_url: "https://matrix.example.org".to_owned(),
        };
        let account = locator_account_identity(&locator).unwrap();
        (locator, account)
    }

    #[test]
    fn logout_intent_only_wipes_on_explicit_confirmed_user_intent() {
        assert_eq!(
            LogoutIntent::from_request(None, Some(true)),
            LogoutIntent::UserConfirmedWipe
        );
        for wipe in [None, Some(false)] {
            assert_eq!(
                LogoutIntent::from_request(None, wipe),
                LogoutIntent::LocalOnly
            );
        }
        for wipe in [None, Some(false), Some(true)] {
            assert_eq!(
                LogoutIntent::from_request(Some(7), wipe),
                LogoutIntent::ServerEnded
            );
        }
    }

    #[test]
    fn wipe_after_sign_out_and_refuse_restore_handle_finished_and_pending_states() {
        let root = TempRoot::new("wipe-refuse");
        let (locator, account) = alice();
        let target = WipeTarget::resolve(root.path(), account.clone()).unwrap();
        fs::create_dir_all(target.account_root()).unwrap();
        let keys = InMemoryStoreKeyVault::new();
        let sessions = InMemorySessionMaterialVault::new();
        let key_id = StoreKeyId::from_identity(&account);
        keys.set(&key_id, &StoreKeyMaterial::from_bytes([5; 32]))
            .unwrap();

        // Pending wipe: keeps marker and blocks restore.
        wipe_after_sign_out_with(root.path(), &account, false, &keys);
        assert!(pending_wipe_marker_path(&target).is_file());
        let err =
            refuse_restore_after_sign_out_with(root.path(), &locator, &account, &sessions, &keys)
                .unwrap_err();
        assert_eq!(err.diagnostic_id, "d0.1-session-restore-failed");
        assert!(!pending_wipe_marker_path(&target).is_file());
        assert!(refuse_restore_after_sign_out_with(
            root.path(),
            &locator,
            &account,
            &sessions,
            &keys
        )
        .is_ok());

        // Finished wipe removes account root immediately.
        fs::create_dir_all(target.account_root()).unwrap();
        wipe_after_sign_out_with(root.path(), &account, true, &keys);
        assert!(!target.account_root().exists());
    }

    #[test]
    fn orphan_sign_out_and_server_ended_record_preserve_safety_invariants() {
        let root = TempRoot::new("orphan-ended");
        let (locator, account) = alice();
        let paths = StorePaths::derive(root.path(), &account).unwrap();
        fs::create_dir_all(paths.account_root()).unwrap();
        record_server_ended_session(root.path(), &account, Some("SOFTDEV"));
        assert_eq!(soft_logout_device_id(&paths).as_deref(), Some("SOFTDEV"));
        record_server_ended_session(root.path(), &account, None);
        assert_eq!(soft_logout_device_id(&paths), None);

        write_active_locator(root.path(), &locator).unwrap();
        let sessions = InMemorySessionMaterialVault::new();
        let keys = InMemoryStoreKeyVault::new();
        let mut recorded = None;
        finish_orphan_sign_out(
            root.path(),
            LogoutIntent::LocalOnly,
            None,
            &sessions,
            &keys,
            |loc| recorded = Some(loc),
        )
        .unwrap();
        assert!(recorded.is_none());
        assert!(paths.account_root().exists());
    }

    struct FailingClearVault;

    impl SessionMaterialVault for FailingClearVault {
        fn get(
            &self,
            _id: &crate::app::lifecycle::SessionMaterialId,
        ) -> Result<
            Option<crate::app::lifecycle::SessionMaterial>,
            crate::app::lifecycle::LifecycleError,
        > {
            Ok(None)
        }

        fn set(
            &self,
            _id: &crate::app::lifecycle::SessionMaterialId,
            _material: &crate::app::lifecycle::SessionMaterial,
        ) -> Result<(), crate::app::lifecycle::LifecycleError> {
            Ok(())
        }

        fn clear(
            &self,
            _id: &crate::app::lifecycle::SessionMaterialId,
        ) -> Result<bool, crate::app::lifecycle::LifecycleError> {
            Err(crate::app::lifecycle::LifecycleError::Vault {
                diagnostic_id: "test-vault-locked",
                category: crate::transport::MatrixIpcErrorCategory::StoreUnavailable,
            })
        }
    }

    #[test]
    fn refuse_restore_keeps_pending_wipe_marker_when_credential_clear_fails() {
        let root = TempRoot::new("keep-marker");
        let (locator, account) = alice();
        let target = WipeTarget::resolve(root.path(), account.clone()).unwrap();
        fs::create_dir_all(target.account_root()).unwrap();
        let keys = InMemoryStoreKeyVault::new();
        keys.set(
            &StoreKeyId::from_identity(&account),
            &StoreKeyMaterial::from_bytes([7; 32]),
        )
        .unwrap();
        wipe_after_sign_out_with(root.path(), &account, false, &keys);
        assert!(pending_wipe_marker_path(&target).is_file());

        let err = refuse_restore_after_sign_out_with(
            root.path(),
            &locator,
            &account,
            &FailingClearVault,
            &keys,
        )
        .unwrap_err();
        assert_eq!(err.diagnostic_id, "d0.1-session-restore-failed");
        assert!(
            pending_wipe_marker_path(&target).is_file(),
            "marker must stay until credentials actually clear"
        );
        assert!(target.account_root().exists());
    }

    #[test]
    fn sign_out_wipe_is_durable_and_server_ended_never_wipes() {
        let source = include_str!("sign_out.rs");
        let wipe = source
            .split("pub fn wipe_after_sign_out_with<")
            .nth(1)
            .and_then(|s| s.split("\n}\n").next())
            .expect("wipe helper");
        assert!(wipe.contains("wipe_account_store_durably("));
        assert!(wipe.contains("mark_wipe_pending("));
        assert!(!wipe.contains("wipe_account_store("));
        let ended = source
            .split("pub fn record_server_ended_session(")
            .nth(1)
            .and_then(|s| s.split("\n}\n").next())
            .expect("server-ended helper");
        assert!(ended.contains("record_soft_logout("));
        assert!(ended.contains("clear_session_end_record("));
        assert!(!ended.contains("wipe"));
    }
}
