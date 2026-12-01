//! Decide what a password sign-in does with a leftover local store.
//!
//! A sign-out the user asked for wipes the account's store, so the next
//! sign-in normally finds none and the homeserver assigns a new device. A
//! leftover store is reused, with its device ID, only after a soft logout
//! (the homeserver ended the session with `soft_logout: true` and keeps the
//! device and its keys). Every other leftover, including stores that earlier
//! app versions kept across sign-out, is wiped once the homeserver has
//! accepted the credentials, before the new session opens a store (a refused
//! sign-in never wipes). Re-creating a deleted
//! device ID lets the homeserver attach stale cross-signing signatures to it
//! (see `docs/matrix-rust-sdk/migration-ux-decision.md`, D-LOGOUT-WIPE).
//!
//! The crypto peek is read-only: it never logs or returns account
//! identifiers other than the device id needed for login.

use std::path::Path;

use matrix_sdk_crypto::store::CryptoStore;
use matrix_sdk_sqlite::SqliteCryptoStore;

use super::error::AuthError;
use crate::app::lifecycle::{
    complete_pending_wipe, soft_logout_device_id, wipe_account_store_durably, WipeTarget,
};
use crate::app::store::{
    get_or_migrate_store_key, AccountIdentity, StoreKeyCreationPolicy, StoreKeyVault,
    StoreKeyVaultError, StorePaths,
};

const CRYPTO_DB_NAME: &str = "matrix-sdk-crypto.sqlite3";

/// Diagnostic when a leftover store, or a wipe an earlier sign-out left
/// pending, cannot be removed before signing in. The sign-in is refused and
/// nothing is reused.
pub const LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID: &str = "p3.2-login-store-wipe-incomplete";

/// Return the leftover crypto device id for this account store, if any.
///
/// - Missing crypto database → `Ok(None)`.
/// - Existing unreadable/unpicklable database → `p3.2-login-store-reset-required`.
/// - Open/pool failures (including a lock held by another instance) → `None`.
pub async fn existing_sqlite_crypto_device_id(
    state_dir: &Path,
    passphrase: Option<&str>,
) -> Result<Option<String>, AuthError> {
    let db_path = state_dir.join(CRYPTO_DB_NAME);
    if !db_path.is_file() {
        return Ok(None);
    }

    let store = match SqliteCryptoStore::open(state_dir, passphrase).await {
        Ok(store) => store,
        Err(_) => return Ok(None),
    };

    let account = match CryptoStore::load_account(&store).await {
        Ok(account) => account,
        Err(_) => {
            return Err(AuthError::SdkInvariant {
                diagnostic_id: "p3.2-login-store-reset-required",
            });
        }
    };

    Ok(account.map(|account| account.device_id().to_string()))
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
    /// that device: sign in again with this device ID.
    ReuseSoftLogout { device_id: String },
    /// A store from an earlier session that may not be reused. Once the
    /// homeserver has accepted the credentials (a sign-in that was refused
    /// never wipes), remove it with [`wipe_leftover_store`] and its session
    /// material, then sign in as [`SignInStore::Fresh`].
    Leftover,
}

impl SignInStore {
    /// The device ID to send with `/login`, if any.
    pub fn login_device_id(&self) -> Option<String> {
        match self {
            Self::ReuseSoftLogout { device_id } => Some(device_id.clone()),
            Self::Fresh { .. } | Self::Leftover => None,
        }
    }
}

/// Inspect the account's store before a password sign-in opens or creates
/// it. Call it under the shell's install gate.
///
/// 1. A wipe a sign-out left pending is finished first (the user asked for
///    it; nothing else of that store may be used).
/// 2. No account root: [`SignInStore::Fresh`].
/// 3. A soft-logout record whose device the crypto store still holds:
///    [`SignInStore::ReuseSoftLogout`]. A crypto store that exists but cannot
///    be read is `p3.2-login-store-reset-required`: a failed store open never
///    wipes, and the user-confirmed reset stays the way out.
/// 4. Anything else: [`SignInStore::Leftover`]. Nothing is removed here.
///
/// Errors: [`LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID`] when a pending wipe
/// cannot finish, `p3.2-login-store-locked` when the store-key vault is
/// unavailable.
pub async fn inspect_sign_in_store<K: StoreKeyVault + ?Sized>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    key_vault: &K,
) -> Result<SignInStore, AuthError> {
    let wipe_incomplete = || AuthError::SdkInvariant {
        diagnostic_id: LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID,
    };
    let target =
        WipeTarget::resolve(app_data_root, identity.clone()).map_err(|_| wipe_incomplete())?;
    let finished_pending_wipe =
        complete_pending_wipe(&target, key_vault).map_err(|_| wipe_incomplete())?;
    let paths = target.paths();
    match paths.key_creation_policy() {
        Ok(StoreKeyCreationPolicy::AllowForFreshStore) => {
            return Ok(SignInStore::Fresh {
                finished_pending_wipe,
            });
        }
        Ok(StoreKeyCreationPolicy::ForbidForExistingStore) => {}
        Err(_) => return Err(wipe_incomplete()),
    }

    if let Some(device_id) = soft_logout_device_id(paths) {
        match get_or_migrate_store_key(
            key_vault,
            identity,
            StoreKeyCreationPolicy::ForbidForExistingStore,
        ) {
            Ok(key) => {
                let passphrase = passphrase_hex(key.as_bytes());
                let held =
                    existing_sqlite_crypto_device_id(paths.state_dir(), Some(passphrase.as_str()))
                        .await?;
                if held.as_deref() == Some(device_id.as_str()) {
                    return Ok(SignInStore::ReuseSoftLogout { device_id });
                }
            }
            Err(StoreKeyVaultError::BackendUnavailable { .. }) => {
                return Err(AuthError::SdkInvariant {
                    diagnostic_id: "p3.2-login-store-locked",
                });
            }
            // A soft logout whose store key is gone cannot be reused.
            Err(_) => {}
        }
    }
    Ok(SignInStore::Leftover)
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
    async fn missing_crypto_db_has_no_device() {
        let dir = temp_dir("missing");
        let result = existing_sqlite_crypto_device_id(&dir, None)
            .await
            .expect("peek");
        assert_eq!(result, None);
        let _ = std::fs::remove_dir_all(&dir);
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
            !user.starts_with("@chris:"),
            "dedicated test account required"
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
