//! Shell-neutral account store settlement, identity verification, recovery
//! archive/rebuild, crypto-readiness guard, and client preparation helpers.

use std::future::Future;
use std::path::Path;

use super::{SessionFault, SessionFaultKind, SessionPersistenceOwner};
use crate::app::auth::{
    normalize_homeserver_url, wipe_leftover_store, AuthError, DetachedSignIn, SignInStore,
    LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID,
};
use crate::app::client_builder::{
    build_unauthenticated_client, ClientBuildConfig, ClientBuilderError,
};
use crate::app::lifecycle::{
    clear_session_end_record, clear_session_material, complete_pending_wipe, has_pending_wipe,
    SessionMaterialVault, WipeTarget,
};
use crate::app::store::{
    get_or_migrate_store_key, migrate_store_to_current, reset_store_for_recovery,
    store_key_after_confirmed_reset, AccountIdentity, StoreKeyMaterial, StoreKeyVault,
    StoreKeyVaultError, StoreMigrationError, StorePaths,
};
use crate::app::SessionClient;
use crate::transport::MatrixIpcErrorCategory;

/// The two vaults a sign-in may have to clean: session material and the
/// account's store key.
pub struct SignInVaults<'a, V: ?Sized, K: ?Sized> {
    pub session: &'a V,
    pub key: &'a K,
}

/// Verify that the authenticated Matrix identity returned by the homeserver
/// matches the requested account, preserving the exact requested identity so
/// URL normalization never silently rekeys a store or keyring entry.
pub fn authenticated_login_identity(
    user_id: &str,
    homeserver_url: &str,
    requested: &AccountIdentity,
) -> Result<AccountIdentity, SessionFault> {
    let normalized = normalize_homeserver_url(homeserver_url)
        .map_err(|_| SessionFault::invalid_input("d0.1-login-identity-invalid"))?;
    let identity = AccountIdentity::new(user_id, normalized.as_str())
        .map_err(|_| SessionFault::invalid_input("d0.1-login-identity-invalid"))?;
    let live_url = url::Url::parse(identity.homeserver_url())
        .map_err(|_| SessionFault::invalid_input("d0.1-login-identity-invalid"))?;
    let requested_url = url::Url::parse(requested.homeserver_url())
        .map_err(|_| SessionFault::invalid_input("d0.1-login-identity-invalid"))?;
    if identity.user_id() != requested.user_id() || live_url != requested_url {
        return Err(SessionFault::new(
            SessionFaultKind::InvalidRequest,
            "The authenticated Matrix identity did not match the requested account.",
            "d0.1-login-identity-mismatch",
        ));
    }
    Ok(requested.clone())
}

/// Forget session material whose store is gone. Keyring work is synchronous
/// D-Bus/Keychain I/O.
pub fn clear_stale_session_material<V: SessionMaterialVault + ?Sized>(
    identity: &AccountIdentity,
    session_vault: &V,
) -> Result<(), SessionFault> {
    crate::ffi_runtime::block_in_place_if_worker(|| clear_session_material(session_vault, identity))
        .map(|_| ())
        .map_err(|_| SessionFault::unavailable("d0.1-session-clear-failed"))
}

/// Remove a leftover store (one a sign-in may not reuse) with its key and
/// session material, after the homeserver accepted the credentials and before
/// the new session opens a store.
pub fn replace_leftover_store<
    V: SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
    E: From<SessionFault>,
>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    session_vault: &V,
    key_vault: &K,
    map_auth_error: impl FnOnce(AuthError) -> E,
) -> Result<(), E> {
    clear_stale_session_material(identity, session_vault)?;
    crate::ffi_runtime::block_in_place_if_worker(|| {
        wipe_leftover_store(app_data_root, identity, key_vault)
    })
    .map_err(map_auth_error)
}

/// Settle the account's store after inspecting the sign-in store and before
/// building the persistent client. Returns the memory-only sign-in to install,
/// if any.
#[allow(clippy::too_many_arguments)]
pub async fn settle_sign_in_store<SignIn, SignInFuture, V, K, E>(
    app_data_root: &Path,
    requested_identity: &AccountIdentity,
    sign_in_store: &SignInStore,
    detached: Option<DetachedSignIn>,
    sign_in: SignIn,
    forget_remembered_account: impl FnOnce(),
    vaults: SignInVaults<'_, V, K>,
    map_auth_error: impl FnOnce(AuthError) -> E,
) -> Result<Option<DetachedSignIn>, E>
where
    SignIn: FnOnce() -> SignInFuture,
    SignInFuture: Future<Output = Result<DetachedSignIn, E>>,
    V: SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
    E: From<SessionFault>,
{
    let SignInVaults {
        session: session_vault,
        key: key_vault,
    } = vaults;
    match (sign_in_store, detached) {
        (SignInStore::ReuseSoftLogout { .. }, Some(detached)) => {
            detached.revoke();
            Ok(None)
        }
        (SignInStore::ReuseSoftLogout { .. }, None) => Ok(None),
        (SignInStore::Leftover, detached) => {
            let detached = match detached {
                Some(detached) => detached,
                None => {
                    let detached = sign_in().await?;
                    if let Err(error) = authenticated_login_identity(
                        detached.identity().user_id(),
                        detached.identity().homeserver_url(),
                        requested_identity,
                    ) {
                        forget_remembered_account();
                        detached.revoke();
                        return Err(error.into());
                    }
                    detached
                }
            };
            replace_leftover_store(
                app_data_root,
                requested_identity,
                session_vault,
                key_vault,
                map_auth_error,
            )?;
            Ok(Some(detached))
        }
        (
            SignInStore::Fresh {
                finished_pending_wipe,
            },
            detached,
        ) => {
            if *finished_pending_wipe {
                clear_stale_session_material(requested_identity, session_vault)?;
            }
            Ok(detached)
        }
    }
}

/// Archive an unrecoverable store, clear any soft-logout record, and install a
/// fresh store key after an explicit user-confirmed reset.
pub fn archive_and_rebuild_store_with_vault<K: StoreKeyVault + ?Sized>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    vault: &K,
) -> Result<(), SessionFault> {
    let recovery_failed = || {
        SessionFault::new(
            SessionFaultKind::Unavailable,
            "Local Matrix store recovery could not be completed.",
            "p3.2-login-store-recovery-failed",
        )
    };
    let paths = StorePaths::derive(app_data_root, identity).map_err(|_| recovery_failed())?;
    reset_store_for_recovery(&paths).map_err(|_| recovery_failed())?;
    clear_session_end_record(&paths).map_err(|_| recovery_failed())?;
    store_key_after_confirmed_reset(vault, identity)
        .map(|_| ())
        .map_err(|error| match error {
            StoreKeyVaultError::BackendUnavailable { .. } => {
                SessionFault::unavailable("p3.2-login-store-locked")
            }
            _ => recovery_failed(),
        })
}

/// Ensure the SDK crypto machine initialized before exposing a session.
pub async fn ensure_crypto_ready(client: &SessionClient) -> Result<(), SessionFault> {
    if client.encryption().cross_signing_status().await.is_none() {
        return Err(SessionFault::new(
            SessionFaultKind::Unavailable,
            "Native Matrix encryption is unavailable.",
            "d0.5-crypto-machine-unavailable",
        ));
    }
    Ok(())
}

pub fn map_store_migration_fault(error: StoreMigrationError) -> SessionFault {
    SessionFault::unavailable(error.diagnostic_id())
}

pub fn map_store_key_vault_fault(error: StoreKeyVaultError) -> SessionFault {
    let diagnostic_id = match error {
        StoreKeyVaultError::BackendUnavailable { .. } => "p3.2-login-store-locked",
        StoreKeyVaultError::MissingKeyForExistingStore | StoreKeyVaultError::CorruptPayload => {
            "p3.2-login-store-reset-required"
        }
        StoreKeyVaultError::NotFound | StoreKeyVaultError::Encoding => {
            "p3.2-login-store-open-failed"
        }
    };
    SessionFault::unavailable(diagnostic_id)
}

pub fn map_store_client_build_fault(error: ClientBuilderError) -> SessionFault {
    let diagnostic_id = match error.to_factory_error().category {
        MatrixIpcErrorCategory::StoreLocked => "p3.2-login-store-locked",
        MatrixIpcErrorCategory::StoreCorrupt => "p3.2-login-store-reset-required",
        MatrixIpcErrorCategory::StoreUnavailable => "p3.2-login-store-open-failed",
        _ => "p3.2-login-store-open-failed",
    };
    SessionFault::unavailable(diagnostic_id)
}

/// Complete any pending sign-out wipe, resolve/migrate the store key, migrate
/// the on-disk layout revision, build the unauthenticated SDK client using
/// `build_config`, and create a fresh [`SessionPersistenceOwner`].
pub async fn prepare_account_store_client<K, F>(
    app_data_root: &Path,
    identity: AccountIdentity,
    key_vault: &K,
    build_config: F,
) -> Result<(SessionClient, SessionPersistenceOwner), SessionFault>
where
    K: StoreKeyVault + ?Sized,
    F: FnOnce(&Path, AccountIdentity, StoreKeyMaterial) -> Result<ClientBuildConfig, SessionFault>,
{
    let store_paths = StorePaths::derive(app_data_root, &identity)
        .map_err(|_| SessionFault::unavailable("p3.2-login-store-migration-failed"))?;
    if let Ok(target) = WipeTarget::resolve(app_data_root, identity.clone()) {
        let pending = has_pending_wipe(&target)
            .map_err(|_| SessionFault::unavailable("p3.2-login-store-open-failed"))?;
        if pending {
            crate::ffi_runtime::block_in_place_if_worker(|| {
                complete_pending_wipe(&target, key_vault)
            })
            .map_err(|_| SessionFault::unavailable(LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID))?;
        }
    }
    let key_creation_policy = store_paths
        .key_creation_policy()
        .map_err(|_| SessionFault::unavailable("p3.2-login-store-migration-failed"))?;
    let store_key = get_or_migrate_store_key(key_vault, &identity, key_creation_policy)
        .map_err(map_store_key_vault_fault)?;
    migrate_store_to_current(&store_paths).map_err(map_store_migration_fault)?;
    let config = build_config(app_data_root, identity, store_key)?;
    let client = build_unauthenticated_client(&config)
        .await
        .map_err(map_store_client_build_fault)?;
    Ok((client, SessionPersistenceOwner::new()))
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::PathBuf;

    use super::*;
    use crate::app::lifecycle::{record_soft_logout, soft_logout_device_id};
    use crate::app::store::InMemoryStoreKeyVault;

    struct TempRoot(PathBuf);

    impl TempRoot {
        fn new(tag: &str) -> Self {
            let nanos = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let root = std::env::temp_dir().join(format!("synara-store-life-{tag}-{nanos}"));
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

    #[test]
    fn authenticated_login_identity_preserves_requested_url_and_rejects_mismatch() {
        let requested = AccountIdentity::new("@url:example.org", "https://example.org").unwrap();
        let accepted =
            authenticated_login_identity("@url:example.org", "https://example.org/", &requested)
                .unwrap();
        assert_eq!(accepted, requested);

        for (user, url) in [
            ("@other:example.org", "https://example.org"),
            ("@url:example.org", "https://other.example.org"),
        ] {
            let err = authenticated_login_identity(user, url, &requested).unwrap_err();
            assert_eq!(err.kind, SessionFaultKind::InvalidRequest);
            assert_eq!(err.diagnostic_id, "d0.1-login-identity-mismatch");
        }
    }

    #[test]
    fn archive_and_rebuild_store_clears_soft_logout_and_provisions_new_key() {
        let root = TempRoot::new("archive");
        let account = AccountIdentity::new("@alice:example.org", "https://example.org").unwrap();
        let paths = StorePaths::derive(root.path(), &account).unwrap();
        fs::create_dir_all(paths.account_root()).unwrap();
        record_soft_logout(&paths, "OLDDEV").unwrap();
        let vault = InMemoryStoreKeyVault::new();
        archive_and_rebuild_store_with_vault(root.path(), &account, &vault).unwrap();
        assert_eq!(soft_logout_device_id(&paths), None);
    }
}
