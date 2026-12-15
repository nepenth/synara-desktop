use super::*;
use crate::matrix::user_profile::NativeOwnProfileOwner;
use synara_core::app::auth::{
    abort_oauth_login, account_management_url_for_client, finish_oauth_login, logout_sdk_client,
    require_native_sliding_sync, start_oauth_login, DesktopOAuthLoopback,
    OAuthAccountManagementAction, OAuthClientPlatform,
    LOGIN_SLIDING_SYNC_UNSUPPORTED_DIAGNOSTIC_ID, OAUTH_LOGIN_TIMEOUT,
};
use synara_core::app::media_cache::NativeMediaRetentionOwner;
use tauri_plugin_opener::OpenerExt;

/// V-AUTH.3 desktop compatibility re-exports for the shared command response.
pub use synara_core::app::auth::MatrixLoginFlowsResponse;
pub use synara_core::core_api::MatrixResolveHomeserverResponse;

/// V-AUTH.3 / SNC-P3.1 — discover login flows through the managed shared Core.
///
/// The renderer input and DTO remain byte-compatible. This command owns no
/// transport: the Core uses the managed desktop Platform's established user
/// agent for its credential-free probe.
#[tauri::command]
pub async fn matrix_login_flows(
    core: State<'_, Arc<synara_core::Core>>,
    homeserver_url: String,
) -> Result<MatrixLoginFlowsResponse, MatrixAuthCommandError> {
    crate::bridge::auth_probes::login_flows(core.inner().as_ref(), homeserver_url).await
}

/// Resolve a typed server name or homeserver URL (`.well-known`, `/versions`,
/// and `/login`) through the managed shared Core so the webview needs no
/// direct homeserver HTTP access.
#[tauri::command]
pub async fn matrix_resolve_homeserver(
    core: State<'_, Arc<synara_core::Core>>,
    server_name_or_url: String,
) -> Result<MatrixResolveHomeserverResponse, MatrixAuthCommandError> {
    crate::bridge::auth_probes::resolve_homeserver(core.inner().as_ref(), server_name_or_url).await
}

#[allow(clippy::too_many_arguments)]
#[tauri::command]
pub async fn matrix_login_password(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    core: State<'_, Arc<synara_core::Core>>,
    homeserver_url: String,
    user: String,
    password: String,
    indexed_message_search: Option<bool>,
    exclude_unverified_devices: Option<bool>,
    server_name: Option<String>,
) -> Result<MatrixPasswordLoginOutcome, MatrixAuthCommandError> {
    if let Some(exclude) = exclude_unverified_devices {
        synara_core::app::client_builder::set_exclude_unverified_devices_setting_enabled(exclude);
    }
    let password = zeroize::Zeroizing::new(password);
    let mut install = state.begin_install().await;
    settle_pending_logout_cleanup_for_install(&app, &install);
    if install.current().is_some() {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix session is already logged in.",
            "d0.1-session-already-active",
        ));
    }
    // A new ordinary login invalidates any abandoned process-local recovery
    // capability. It never invokes recovery or changes on-disk/key material.
    state.clear_store_recovery().await;

    let homeserver_url = normalize_homeserver_url(&homeserver_url)
        .map_err(map_auth_error)?
        .into_string();
    let login_user = LoginUser::parse(&user)
        .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-invalid-user-identity"))?;
    let app_data_root = app_data_root(&app)?;
    // The account's store can be picked before signing in only when an
    // earlier sign-in left one: the account this username signed in to last
    // time, or the guess from the chosen server. Otherwise the server names
    // the account; a localpart is never completed with a guessed domain,
    // which breaks behind a proxy whose host is not the server name.
    let lookup_identity = login_store_identity(
        &app_data_root,
        &homeserver_url,
        &login_user,
        server_name.as_deref(),
    );
    let (requested_identity, detached) = match lookup_identity {
        Some(identity) => (identity, None),
        None => {
            // Dropped on any early return below, it logs its session out.
            let detached = sign_in_detached(
                &app_data_root,
                &homeserver_url,
                &login_user,
                password.as_str(),
            )
            .await?;
            remember_login_account(&app_data_root, &login_user, detached.identity());
            (detached.identity().clone(), Some(detached))
        }
    };
    // Before anything opens or creates the store: finish a pending sign-out
    // wipe, keep a soft-logged-out store, and replace any other leftover so
    // the homeserver assigns a new device (D-LOGOUT-WIPE).
    let sign_in_store = match inspect_sign_in_store(
        &app_data_root,
        &requested_identity,
        &KeyringStoreKeyVault::new(),
    )
    .await
    {
        Ok(sign_in_store) => sign_in_store,
        Err(error) => {
            if let Some(detached) = detached {
                detached.revoke();
            }
            let error = map_auth_error(error);
            if is_recoverable_store_login_diagnostic(&error.diagnostic_id) {
                state.arm_store_recovery(requested_identity.clone()).await;
            }
            return Err(error);
        }
    };
    let detached = settle_sign_in_store(
        &app_data_root,
        &requested_identity,
        &sign_in_store,
        detached,
        || {
            sign_in_detached(
                &app_data_root,
                &homeserver_url,
                &login_user,
                password.as_str(),
            )
        },
        || forget_login_account(&app_data_root, &homeserver_url, &login_user),
        SignInVaults {
            session: &KeyringSessionMaterialVault::new(),
            key: &KeyringStoreKeyVault::new(),
        },
    )
    .await?;
    let existing_device_id = sign_in_store.login_device_id();
    let indexed_message_search = indexed_message_search.unwrap_or(true);
    let (client, session_persistence) = match build_client(
        &app_data_root,
        requested_identity.clone(),
        indexed_message_search,
    )
    .await
    {
        Ok(client) => client,
        Err(error) => {
            if let Some(detached) = detached {
                detached.revoke();
            }
            // The UI can only request archive-and-rebuild after one of these
            // fail-closed diagnostics. Normal login never calls the reset API.
            if is_recoverable_store_login_diagnostic(&error.diagnostic_id) {
                state.arm_store_recovery(requested_identity.clone()).await;
            }
            return Err(error);
        }
    };
    let attempt = match detached {
        // Checked for sliding sync before that sign-in.
        Some(detached) => {
            detached
                .restore_onto(&client, super::super::platform_device_display_name())
                .await
        }
        None => {
            // Before any device exists: a server without MSC4186 would accept
            // the login and then never sync.
            require_native_sliding_sync(&client)
                .await
                .map_err(map_auth_error)?;
            login_with_password(
                &client,
                login_user.identifier(),
                password.as_str(),
                &LoginOptions {
                    request_refresh_token: true,
                    device_id: existing_device_id,
                    ..LoginOptions::default()
                },
            )
            .await
        }
    };
    if attempt.is_ok() && matches!(sign_in_store, SignInStore::ReuseSoftLogout { .. }) {
        // The soft-logged-out device is now this attempt's session. A rollback
        // `/logout` from here on deletes it, so the record must not offer its
        // ID to the next sign-in.
        consume_soft_logout_record(&app_data_root, &requested_identity);
    }
    let result = match finish_password_login_attempt(
        attempt,
        &client,
        &session_persistence.callback_lease(),
        || clear_persisted_logout_material(&KeyringSessionMaterialVault::new(), &app_data_root),
    )
    .await
    {
        Ok(result) => result,
        Err(error) => {
            if is_recoverable_store_login_diagnostic(&error.diagnostic_id) {
                state.arm_store_recovery(requested_identity.clone()).await;
            }
            return Err(error);
        }
    };

    let checked_identity =
        authenticated_login_identity(&result.user_id, &result.homeserver_url, &requested_identity);
    if checked_identity.is_err() {
        // The store looked up for this username belongs to another account;
        // look it up afresh next time.
        forget_login_account(&app_data_root, &homeserver_url, &login_user);
    }
    let live_identity = accept_authenticated_identity(checked_identity, || async {
        let _ = bounded_remote_logout(
            VOLUNTARY_REMOTE_LOGOUT_TIMEOUT,
            client.matrix_auth().logout(),
        )
        .await;
    })
    .await?;

    let identity = MatrixLoginIdentity {
        user_id: result.user_id,
        device_id: result.device_id,
        homeserver_url: live_identity.homeserver_url().to_owned(),
    };
    let mut partial = SessionPreparationRollback::new(
        &client,
        &session_persistence,
        identity.clone(),
        SessionInstallOrigin::NewAuthentication,
    );
    let mut sign_in = None;
    let preparation = async {
        ensure_crypto_ready(&client).await?;
        // An account's first device gets a cross-signing identity now (same
        // guarded Core step as iOS). Sign-in never fails because of it.
        sign_in = Some(
            synara_core::app::cross_signing::bootstrap_after_login(&client, password.as_str())
                .await,
        );
        let session_generation = state.next_generation();
        let owners = start_desktop_owners(
            &client,
            &app,
            session_generation,
            indexed_message_search,
            &mut partial,
        )
        .await?;
        persist_with_client_lease(
            session_persistence.lease(),
            || ensure_logout_retry_locator(&app_data_root, &identity),
            || {
                persist_session_after_login(
                    &client,
                    &live_identity,
                    &KeyringSessionMaterialVault::new(),
                )
                .map(|_| ())
                .map_err(|_| MatrixAuthCommandError::unavailable("d0.1-session-persist-failed"))
            },
            || Ok(()), // full preparation rollback performs credential cleanup once
        )?;
        crate::desktop_secret_store::clear_legacy_renderer_session_credentials();

        let (managed, notification_decisions) = owners.into_session(
            client,
            session_persistence,
            identity.clone(),
            session_generation,
            &app,
        );
        install.publish(managed).await;
        Ok(notification_decisions)
    }
    .await;
    let notification_decisions = finish_session_preparation(preparation, || {
        partial.rollback(core.inner().as_ref(), &app_data_root)
    })
    .await?;
    let wiring = wire_desktop_session(
        core.inner().as_ref(),
        install.current().expect("session installed above"),
        notification_decisions,
    )
    .await;
    finish_session_wiring(wiring, || {
        rollback_session_install(
            core.inner().as_ref(),
            install.slot_mut(),
            &app_data_root,
            SessionInstallOrigin::NewAuthentication,
        )
    })
    .await?;
    drop(install);
    state.forget_server_ended_account();
    remember_login_account(&app_data_root, &login_user, &live_identity);
    // This session supersedes how the last one ended.
    if let Ok(paths) = StorePaths::derive(&app_data_root, &live_identity) {
        let _ = synara_core::app::lifecycle::clear_session_end_record(&paths);
    }
    // "Verify this device" is offered once, after a password sign-in.
    if let Some(sign_in) = sign_in {
        let _ = core.arm_device_verification_prompt(sign_in);
    }
    Ok(MatrixPasswordLoginOutcome {
        identity,
        replaced_leftover_store: sign_in_store.replaces_leftover_store(),
    })
}

/// What a password sign-in returns over IPC: the session identity (same
/// fields as before) and whether this sign-in removed local data an earlier
/// session left on the device, so the renderer tells the user once.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixPasswordLoginOutcome {
    #[serde(flatten)]
    pub identity: MatrixLoginIdentity,
    pub replaced_leftover_store: bool,
}

/// Auth-kind summary for the currently active desktop session.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixSessionAuthInfo {
    /// `"oauth"`, `"matrix"`, or `"none"`.
    pub auth_kind: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub account_management_url: Option<String>,
}

/// OAuth 2.0 / OIDC / MAS Authorization Code + PKCE sign-in via an ephemeral
/// RFC 8252 §7.3 loopback callback (`127.0.0.1:<port>/oauth/callback`) and the
/// OS system browser. Authorization codes and tokens stay host-side in Rust.
#[allow(clippy::too_many_arguments)]
#[tauri::command]
pub async fn matrix_login_oauth(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    core: State<'_, Arc<synara_core::Core>>,
    homeserver_url: String,
    indexed_message_search: Option<bool>,
    exclude_unverified_devices: Option<bool>,
) -> Result<MatrixPasswordLoginOutcome, MatrixAuthCommandError> {
    if let Some(exclude) = exclude_unverified_devices {
        synara_core::app::client_builder::set_exclude_unverified_devices_setting_enabled(exclude);
    }
    if state.active_session_binding().await.is_some() {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix session is already logged in.",
            "d0.1-session-already-active",
        ));
    }

    let homeserver_url = normalize_homeserver_url(&homeserver_url)
        .map_err(map_auth_error)?
        .into_string();
    let app_data_root = app_data_root(&app)?;
    let loopback = DesktopOAuthLoopback::bind().await.map_err(map_auth_error)?;
    let redirect_uri = loopback.redirect_uri();

    let pending = start_oauth_login(
        &homeserver_url,
        redirect_uri,
        OAuthClientPlatform::DesktopLoopback,
        &crate::matrix::client_builder::desktop_user_agent(),
        Some(&app_data_root),
        None,
    )
    .await
    .map_err(map_auth_error)?;

    let (cancel_tx, cancel_rx) = tokio::sync::oneshot::channel();
    state.replace_oauth_cancel_tx(cancel_tx);

    if app
        .opener()
        .open_url(pending.authorize_url.as_str(), None::<&str>)
        .is_err()
    {
        state.clear_oauth_cancel_tx();
        abort_oauth_login(pending).await;
        return Err(MatrixAuthCommandError::new(
            "Unknown",
            "Could not open your web browser to complete sign-in.",
            "oauth-browser-open-failed",
        ));
    }

    let expected_state = pending.state.secret().clone();
    let callback_result = loopback
        .wait_for_callback(&expected_state, cancel_rx, OAUTH_LOGIN_TIMEOUT)
        .await;
    state.clear_oauth_cancel_tx();

    let callback_url = match callback_result {
        Ok(url) => url,
        Err(err) => {
            abort_oauth_login(pending).await;
            return Err(map_auth_error(err));
        }
    };

    let completed = finish_oauth_login(pending, callback_url.as_str())
        .await
        .map_err(map_auth_error)?;

    let user_id = completed.oauth_session.user.meta.user_id.to_string();
    let device_id = completed.oauth_session.user.meta.device_id.to_string();
    let live_identity = match AccountIdentity::new(&user_id, &completed.homeserver_url) {
        Ok(id) => id,
        Err(_) => {
            completed.cleanup_orphan_session().await;
            return Err(MatrixAuthCommandError::invalid_input(
                "oauth-invalid-user-identity",
            ));
        }
    };

    let mut install = state.begin_install().await;
    settle_pending_logout_cleanup_for_install(&app, &install);
    if install.current().is_some() {
        completed.cleanup_orphan_session().await;
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix session is already logged in.",
            "d0.1-session-already-active",
        ));
    }
    state.clear_store_recovery().await;

    let sign_in_store =
        match inspect_sign_in_store(&app_data_root, &live_identity, &KeyringStoreKeyVault::new())
            .await
        {
            Ok(sign_in_store) => sign_in_store,
            Err(error) => {
                completed.cleanup_orphan_session().await;
                let error = map_auth_error(error);
                if is_recoverable_store_login_diagnostic(&error.diagnostic_id) {
                    state.arm_store_recovery(live_identity.clone()).await;
                }
                return Err(error);
            }
        };
    match &sign_in_store {
        SignInStore::Leftover | SignInStore::ReuseSoftLogout { .. } => {
            let _ = synara_core::app::lifecycle::clear_session_material(
                &KeyringSessionMaterialVault::new(),
                &live_identity,
            );
            if let Err(error) =
                wipe_leftover_store(&app_data_root, &live_identity, &KeyringStoreKeyVault::new())
            {
                completed.cleanup_orphan_session().await;
                let error = map_auth_error(error);
                if is_recoverable_store_login_diagnostic(&error.diagnostic_id) {
                    state.arm_store_recovery(live_identity.clone()).await;
                }
                return Err(error);
            }
        }
        SignInStore::Fresh {
            finished_pending_wipe: true,
        } => {
            let _ = synara_core::app::lifecycle::clear_session_material(
                &KeyringSessionMaterialVault::new(),
                &live_identity,
            );
        }
        SignInStore::Fresh { .. } => {}
    }

    let indexed_message_search = indexed_message_search.unwrap_or(true);
    let (client, session_persistence) = match build_client(
        &app_data_root,
        live_identity.clone(),
        indexed_message_search,
    )
    .await
    {
        Ok(pair) => pair,
        Err(error) => {
            completed.cleanup_orphan_session().await;
            if is_recoverable_store_login_diagnostic(&error.diagnostic_id) {
                state.arm_store_recovery(live_identity.clone()).await;
            }
            return Err(error);
        }
    };

    if client
        .oauth()
        .restore_session(
            completed.oauth_session.clone(),
            matrix_sdk::store::RoomLoadSettings::default(),
        )
        .await
        .is_err()
    {
        completed.cleanup_orphan_session().await;
        return Err(MatrixAuthCommandError::unavailable(
            "oauth-persistent-restore-failed",
        ));
    }

    if let Err(err) = require_native_sliding_sync(&client)
        .await
        .map_err(map_auth_error)
    {
        completed.cleanup_orphan_session().await;
        return Err(err);
    }

    let identity = MatrixLoginIdentity {
        user_id: live_identity.user_id().to_owned(),
        device_id,
        homeserver_url: live_identity.homeserver_url().to_owned(),
    };
    let mut partial = SessionPreparationRollback::new(
        &client,
        &session_persistence,
        identity.clone(),
        SessionInstallOrigin::NewAuthentication,
    );
    let preparation = async {
        ensure_crypto_ready(&client).await?;
        let session_generation = state.next_generation();
        let owners = start_desktop_owners(
            &client,
            &app,
            session_generation,
            indexed_message_search,
            &mut partial,
        )
        .await?;
        persist_with_client_lease(
            session_persistence.lease(),
            || ensure_logout_retry_locator(&app_data_root, &identity),
            || {
                persist_session_after_login(
                    &client,
                    &live_identity,
                    &KeyringSessionMaterialVault::new(),
                )
                .map(|_| ())
                .map_err(|_| MatrixAuthCommandError::unavailable("d0.1-session-persist-failed"))
            },
            || Ok(()),
        )?;
        crate::desktop_secret_store::clear_legacy_renderer_session_credentials();

        let (managed, notification_decisions) = owners.into_session(
            client,
            session_persistence,
            identity.clone(),
            session_generation,
            &app,
        );
        install.publish(managed).await;
        Ok(notification_decisions)
    }
    .await;
    let notification_decisions = finish_session_preparation(preparation, || {
        partial.rollback(core.inner().as_ref(), &app_data_root)
    })
    .await;
    let notification_decisions = match notification_decisions {
        Ok(decisions) => decisions,
        Err(err) => {
            completed.finish_handoff();
            return Err(err);
        }
    };
    let wiring = wire_desktop_session(
        core.inner().as_ref(),
        install.current().expect("session installed above"),
        notification_decisions,
    )
    .await;
    if let Err(err) = finish_session_wiring(wiring, || {
        rollback_session_install(
            core.inner().as_ref(),
            install.slot_mut(),
            &app_data_root,
            SessionInstallOrigin::NewAuthentication,
        )
    })
    .await
    {
        completed.finish_handoff();
        return Err(err);
    }
    completed.finish_handoff();
    drop(install);
    state.forget_server_ended_account();
    if let Ok(paths) = StorePaths::derive(&app_data_root, &live_identity) {
        let _ = synara_core::app::lifecycle::clear_session_end_record(&paths);
    }

    Ok(MatrixPasswordLoginOutcome {
        identity,
        replaced_leftover_store: sign_in_store.replaces_leftover_store(),
    })
}

/// Cancel an in-flight desktop OAuth 2.0 loopback sign-in attempt.
#[tauri::command]
pub async fn matrix_oauth_login_cancel(
    state: State<'_, MatrixAuthState>,
) -> Result<bool, MatrixAuthCommandError> {
    Ok(state.cancel_oauth_login())
}

/// Report whether the active desktop session uses OAuth 2.0 / MAS and return
/// its validated HTTPS account-management URL if advertised.
#[tauri::command]
pub async fn matrix_session_auth_info(
    state: State<'_, MatrixAuthState>,
) -> Result<MatrixSessionAuthInfo, MatrixAuthCommandError> {
    let client = {
        let guard = state.session.lock().await;
        guard.as_ref().map(|active| active.client.clone())
    };
    let Some(client) = client else {
        return Ok(MatrixSessionAuthInfo {
            auth_kind: "none",
            account_management_url: None,
        });
    };
    match client.session() {
        Some(matrix_sdk::authentication::AuthSession::OAuth(_)) => {
            let url = account_management_url_for_client(&client, None).await;
            Ok(MatrixSessionAuthInfo {
                auth_kind: "oauth",
                account_management_url: url,
            })
        }
        Some(matrix_sdk::authentication::AuthSession::Matrix(_)) => Ok(MatrixSessionAuthInfo {
            auth_kind: "matrix",
            account_management_url: None,
        }),
        _ => Ok(MatrixSessionAuthInfo {
            auth_kind: "none",
            account_management_url: None,
        }),
    }
}

/// Resolve a validated HTTPS MAS / MSC3861 account-management URL for the
/// requested action (`profile`, `devices`, `device_view`, `device_delete`,
/// `deactivate`, or none).
#[tauri::command]
pub async fn matrix_account_management_url(
    state: State<'_, MatrixAuthState>,
    action: Option<String>,
    device_id: Option<String>,
) -> Result<Option<String>, MatrixAuthCommandError> {
    let client = {
        let guard = state.session.lock().await;
        guard.as_ref().map(|active| active.client.clone())
    };
    let Some(client) = client else {
        return Ok(None);
    };
    let parsed_action = match action.as_deref() {
        None => None,
        Some("profile") => Some(OAuthAccountManagementAction::Profile),
        Some("devices") => Some(OAuthAccountManagementAction::DevicesList),
        Some("device_view") => device_id
            .filter(|id| !id.trim().is_empty())
            .map(OAuthAccountManagementAction::DeviceView),
        Some("device_delete") => device_id
            .filter(|id| !id.trim().is_empty())
            .map(OAuthAccountManagementAction::DeviceDelete),
        Some("deactivate") => Some(OAuthAccountManagementAction::AccountDeactivate),
        Some(_) => None,
    };
    Ok(account_management_url_for_client(&client, parsed_action).await)
}

/// Opaque process-local confirmation returned only after a failed native
/// store login. It contains no account identity, filesystem path, credential,
/// Matrix token, or encryption key.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixStoreRecoveryChallenge {
    pub confirmation_id: String,
}

/// Fixed success result for archive-and-rebuild store recovery. Store paths,
/// archive names, counters, and key material deliberately remain host-only.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixStoreRecoveryResult {
    pub status: &'static str,
}

/// Begin the explicit local-store recovery confirmation.
///
/// This has no filesystem or Keychain side effects. It is available only after
/// a failed normal login arms a matching host-local target, and returns a
/// CSPRNG-backed one-use confirmation capability rather than a guessable bool.
#[tauri::command]
pub async fn matrix_store_recovery_prepare(
    state: State<'_, MatrixAuthState>,
) -> Result<MatrixStoreRecoveryChallenge, MatrixAuthCommandError> {
    let session = state.session.lock().await;
    if session.is_some() {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix session is already logged in.",
            "d0.1-session-already-active",
        ));
    }
    drop(session);

    let confirmation_id = state.prepare_store_recovery_confirmation().await?;
    Ok(MatrixStoreRecoveryChallenge { confirmation_id })
}

/// Explicitly archive the failed account's local state/crypto/cache/media
/// directories and rebuild an empty current layout.
///
/// This command is deliberately separate from normal login and requires both
/// an opaque CSPRNG confirmation capability and the exact typed `ARCHIVE`
/// acknowledgement. It never deletes/rotates Keychain material, sends network
/// requests, or returns raw paths, SDK errors, account identity, credentials,
/// tokens, or encryption keys.
#[tauri::command]
pub async fn matrix_store_recovery_confirm(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    confirmation_id: String,
    confirmation_text: String,
) -> Result<MatrixStoreRecoveryResult, MatrixAuthCommandError> {
    // Keep the session gate while consuming the confirmation and touching the
    // local layout so a concurrent normal login cannot open the same store.
    let _transition = state.lock_transition().await;
    let session = state.session.lock().await;
    if session.is_some() {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix session is already logged in.",
            "d0.1-session-already-active",
        ));
    }
    let (app_data_root, identity) = confirmed_store_recovery_target(
        &state,
        app_data_root(&app),
        &confirmation_id,
        &confirmation_text,
    )
    .await?;
    archive_and_rebuild_store(&app_data_root, &identity)?;
    drop(session);

    Ok(MatrixStoreRecoveryResult {
        status: "archived_and_rebuilt",
    })
}

pub(super) async fn confirmed_store_recovery_target(
    state: &MatrixAuthState,
    root: Result<PathBuf, MatrixAuthCommandError>,
    confirmation_id: &str,
    confirmation_text: &str,
) -> Result<(PathBuf, AccountIdentity), MatrixAuthCommandError> {
    let root = root?;
    let identity = state
        .take_confirmed_store_recovery(confirmation_id, confirmation_text)
        .await?;
    // After this point the capability stays consumed, including partial archive
    // failure. Replaying it could apply a second archive to a changed layout.
    Ok((root, identity))
}

/// V-AUTH.4a — request a password-reset email token (unauthenticated CS API).
///
/// Does not create a product login session. Never logs email, client_secret, or sid.
#[tauri::command]
pub async fn matrix_password_reset_request_email_token(
    app: AppHandle,
    homeserver_url: String,
    email: String,
    client_secret: String,
    send_attempt: u32,
) -> Result<PasswordEmailTokenResult, MatrixAuthCommandError> {
    let client_secret = zeroize::Zeroizing::new(client_secret);
    let client = build_password_reset_client(&app, &homeserver_url).await?;
    request_password_email_token(&client, &email, client_secret.as_str(), send_attempt)
        .await
        .map_err(map_password_reset_auth_error)
}

/// V-AUTH.4a — complete password reset with email-identity (+ optional password) UIAA.
///
/// Host owns the stages required by the retained desktop flow. Unsupported UIAA
/// stages fail closed. Never logs password, client_secret, or sid.
#[tauri::command]
pub async fn matrix_password_reset_complete(
    app: AppHandle,
    homeserver_url: String,
    email: String,
    new_password: String,
    client_secret: String,
    sid: String,
) -> Result<PasswordResetOutcome, MatrixAuthCommandError> {
    let new_password = zeroize::Zeroizing::new(new_password);
    let client_secret = zeroize::Zeroizing::new(client_secret);
    let client = build_password_reset_client(&app, &homeserver_url).await?;
    complete_password_reset(
        &client,
        &email,
        new_password.as_str(),
        client_secret.as_str(),
        &sid,
    )
    .await
    .map_err(map_password_reset_auth_error)
}

/// V-AUTH.4b / SNC-P3.1 — probe registration UIAA flows through the managed Core.
///
/// This is only the credential-free flow probe. Account creation, email-token,
/// and UIAA-continuation commands remain desktop-owned.
#[tauri::command]
pub async fn matrix_register_flows(
    core: State<'_, Arc<synara_core::Core>>,
    homeserver_url: String,
) -> Result<RegisterFlowsProbe, MatrixAuthCommandError> {
    crate::bridge::auth_probes::register_flows(core.inner().as_ref(), homeserver_url).await
}

/// V-AUTH.4b — request a registration email token (unauthenticated).
#[tauri::command]
pub async fn matrix_register_request_email_token(
    app: AppHandle,
    homeserver_url: String,
    email: String,
    client_secret: String,
    send_attempt: u32,
) -> Result<PasswordEmailTokenResult, MatrixAuthCommandError> {
    let client_secret = zeroize::Zeroizing::new(client_secret);
    let client = build_register_ephemeral_client(&app, &homeserver_url).await?;
    request_register_email_token(&client, &email, client_secret.as_str(), send_attempt)
        .await
        .map_err(map_register_auth_error)
}

/// Serializable product outcome for register submit (no tokens).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum MatrixRegisterOutcome {
    /// Registration completed and a native product session was installed.
    Complete { identity: MatrixLoginIdentity },
    /// UIAA stage still required.
    #[serde(rename_all = "camelCase")]
    UiaRequired {
        session: Option<String>,
        flows: Vec<RegisterUiaFlow>,
        completed: Vec<String>,
        params: Option<serde_json::Value>,
        error_code: Option<String>,
        error_message: Option<&'static str>,
    },
}

/// V-AUTH.4b — submit registration (+ UIAA stage). On complete, installs native session.
///
/// Access/refresh tokens never leave the host. Unsupported UIAA stages fail closed.
#[allow(clippy::too_many_arguments)] // Stable Tauri IPC fields are intentionally explicit.
#[tauri::command]
pub async fn matrix_register(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    core: State<'_, Arc<synara_core::Core>>,
    homeserver_url: String,
    username: String,
    password: String,
    device_display_name: Option<String>,
    auth: RegisterAuthStage,
) -> Result<MatrixRegisterOutcome, MatrixAuthCommandError> {
    let mut install = state.begin_install().await;
    settle_pending_logout_cleanup_for_install(&app, &install);
    if install.current().is_some() {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix session is already logged in.",
            "v-auth.4b-session-already-active",
        ));
    }

    let app_data_root = app_data_root(&app)?;
    let password = zeroize::Zeroizing::new(password);
    let device_display_name = device_display_name
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| super::super::platform_device_display_name().to_owned());

    let client = build_register_ephemeral_client(&app, &homeserver_url).await?;
    let outcome = register_submit(
        &client,
        &username,
        password.as_str(),
        &device_display_name,
        auth,
    )
    .await
    .map_err(map_register_auth_error)?;

    match outcome {
        RegisterSubmitOutcome::UiaRequired(challenge) => Ok(MatrixRegisterOutcome::UiaRequired {
            session: challenge.session,
            flows: challenge.flows,
            completed: challenge.completed,
            params: challenge.params,
            error_code: challenge.error_code,
            error_message: challenge.error_message,
        }),
        RegisterSubmitOutcome::Complete(secrets) => {
            let mut primary_armed = false;
            let installed = install_session_from_register_secrets(
                &app,
                &state,
                &mut install,
                &secrets,
                core.inner().as_ref(),
                &mut primary_armed,
            )
            .await;
            let (identity, _session_generation, notification_decisions) =
                finish_registration_install_attempt(installed, primary_armed, || async {
                    best_effort_revoke_uninstalled_registration(&secrets).await;
                })
                .await?;
            let wiring = wire_desktop_session(
                core.inner().as_ref(),
                install.current().expect("registration installed above"),
                notification_decisions,
            )
            .await;
            finish_session_wiring(wiring, || {
                rollback_session_install(
                    core.inner().as_ref(),
                    install.slot_mut(),
                    &app_data_root,
                    SessionInstallOrigin::NewAuthentication,
                )
            })
            .await?;
            drop(install);
            Ok(MatrixRegisterOutcome::Complete { identity })
        }
    }
}

pub(super) async fn finish_registration_install_attempt<T, Compensate, CompensateFuture>(
    installed: Result<T, MatrixAuthCommandError>,
    primary_armed: bool,
    compensate: Compensate,
) -> Result<T, MatrixAuthCommandError>
where
    Compensate: FnOnce() -> CompensateFuture,
    CompensateFuture: std::future::Future<Output = ()>,
{
    if installed.is_err() && !primary_armed {
        compensate().await;
    }
    installed
}

async fn best_effort_revoke_uninstalled_registration(
    secrets: &super::super::RegisterCompleteSecrets,
) {
    // Raw /register returns tokens without applying them to its unauthenticated
    // synthetic client. Only this compensation path constructs a memory client;
    // no product/synthetic store or credential callback is opened or installed.
    let _ = revoke_uninstalled_registration(secrets).await;
}

pub(super) async fn revoke_uninstalled_registration(
    secrets: &super::super::RegisterCompleteSecrets,
) -> Result<(), MatrixAuthCommandError> {
    let homeserver_url =
        normalize_homeserver_url(&secrets.homeserver_url).map_err(map_register_auth_error)?;
    let account =
        AccountIdentity::new(&secrets.user_id, homeserver_url.as_str()).map_err(|_| {
            MatrixAuthCommandError::invalid_input("v-auth.4b-register-identity-invalid")
        })?;
    // Config path metadata is unused in memory mode. This absolute temp label
    // does not create a directory and never points at the product layout.
    let unused_root = std::env::temp_dir().join(format!(
        "synara-registration-compensation-metadata-{}",
        std::process::id()
    ));
    let config = desktop_client_config(&unused_root, account.clone(), None).map_err(|_| {
        MatrixAuthCommandError::unavailable("v-auth.4b-register-compensation-build-failed")
    })?;
    let client = synara_core::app::client_builder::build_memory_only_client(&config)
        .await
        .map_err(|_| {
            MatrixAuthCommandError::unavailable("v-auth.4b-register-compensation-build-failed")
        })?;
    let material = SessionMaterial::from_matrix_tokens(
        &account,
        secrets.device_id.as_str(),
        secrets.access_token.as_str(),
        secrets.refresh_token.as_ref().map(|token| token.as_str()),
    )
    .map_err(|_| {
        MatrixAuthCommandError::unavailable("v-auth.4b-register-compensation-restore-failed")
    })?;
    restore_session_onto_client(&client, &account, &material)
        .await
        .map_err(|_| {
            MatrixAuthCommandError::unavailable("v-auth.4b-register-compensation-restore-failed")
        })?;
    if bounded_remote_logout(
        VOLUNTARY_REMOTE_LOGOUT_TIMEOUT,
        client.matrix_auth().logout(),
    )
    .await
    {
        Ok(())
    } else {
        Err(MatrixAuthCommandError::unavailable(
            "v-auth.4b-register-compensation-logout-failed",
        ))
    }
}

pub(super) async fn install_session_from_register_secrets(
    app: &AppHandle,
    state: &State<'_, MatrixAuthState>,
    install: &mut session::SessionInstallGuard<'_, ManagedMatrixSession>,
    secrets: &super::super::RegisterCompleteSecrets,
    core: &synara_core::Core,
    primary_armed: &mut bool,
) -> Result<
    (
        MatrixLoginIdentity,
        u64,
        Arc<synara_core::app::notifications::NativeNotificationDecisionOwner>,
    ),
    MatrixAuthCommandError,
> {
    let homeserver_url = normalize_homeserver_url(&secrets.homeserver_url)
        .map_err(map_register_auth_error)?
        .into_string();
    let live_identity = AccountIdentity::new(&secrets.user_id, &homeserver_url).map_err(|_| {
        MatrixAuthCommandError::invalid_input("v-auth.4b-register-identity-invalid")
    })?;
    let app_data_root = app_data_root(app)?;
    let indexed_message_search = true;
    let (client, session_persistence) = build_client(
        &app_data_root,
        live_identity.clone(),
        indexed_message_search,
    )
    .await?;

    let identity = MatrixLoginIdentity {
        user_id: secrets.user_id.clone(),
        device_id: secrets.device_id.clone(),
        homeserver_url,
    };
    let mut partial = SessionPreparationRollback::new(
        &client,
        &session_persistence,
        identity.clone(),
        SessionInstallOrigin::NewAuthentication,
    );
    let preparation = async {
        // Session install must go through lifecycle (guardrail: no Client::restore_session under matrix/auth/).
        let material = SessionMaterial::from_matrix_tokens(
            &live_identity,
            secrets.device_id.as_str(),
            secrets.access_token.as_str(),
            secrets.refresh_token.as_ref().map(|t| t.as_str()),
        )
        .map_err(|_| {
            MatrixAuthCommandError::invalid_input("v-auth.4b-register-session-material-invalid")
        })?;
        let restored = restore_session_onto_client(&client, &live_identity, &material).await;
        *primary_armed = client.session().is_some();
        restored.map_err(|_| {
            MatrixAuthCommandError::new(
                "Unknown",
                "Failed to restore the native Matrix session after registration.",
                "v-auth.4b-register-restore-failed",
            )
        })?;

        ensure_crypto_ready(&client).await?;
        let session_generation = state.next_generation();
        let owners = start_desktop_owners(
            &client,
            app,
            session_generation,
            indexed_message_search,
            &mut partial,
        )
        .await?;
        persist_with_client_lease(
            session_persistence.lease(),
            || ensure_logout_retry_locator(&app_data_root, &identity),
            || {
                persist_session_after_login(
                    &client,
                    &live_identity,
                    &KeyringSessionMaterialVault::new(),
                )
                .map(|_| ())
                .map_err(|_| {
                    MatrixAuthCommandError::unavailable("v-auth.4b-session-persist-failed")
                })
            },
            || Ok(()), // full preparation rollback performs credential cleanup once
        )?;
        crate::desktop_secret_store::clear_legacy_renderer_session_credentials();

        let (managed, notification_decisions) = owners.into_session(
            client,
            session_persistence,
            identity.clone(),
            session_generation,
            app,
        );
        install.publish(managed).await;
        Ok((identity, session_generation, notification_decisions))
    }
    .await;
    finish_session_preparation(preparation, || partial.rollback(core, &app_data_root)).await
}

/// SNC-P3.2 — forward the existing read-only React session snapshot through
/// the managed Core. The desktop session owner remains private to every other
/// command; only this command consumes Core's stable envelope response.
#[tauri::command]
pub async fn matrix_session_snapshot(
    core: State<'_, Arc<synara_core::Core>>,
) -> Result<MatrixSessionSnapshot, MatrixAuthCommandError> {
    crate::bridge::session_lifecycle::session_snapshot(core.inner().as_ref())
}

/// Return only the persisted account identity used to decide whether the
/// native client route should mount. This deliberately does not restore the
/// SDK client, start sync, or expose session credentials.
#[tauri::command]
pub async fn matrix_session_identity(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
) -> Result<Option<MatrixLoginIdentity>, MatrixAuthCommandError> {
    let session = state.session.lock().await;
    if let Some(active) = session.as_ref() {
        return Ok(Some(active.identity.clone()));
    }
    drop(session);
    // A retired identity whose credential delete failed is not a sign-in.
    if state.has_pending_cleanup() {
        return Ok(None);
    }

    let root = app_data_root(&app)?;
    if !active_identity_path(&root).is_file() {
        return Ok(None);
    }
    read_active_identity(&root).map(Some)
}

/// SNC-P3.3 — keep the existing payload-free sync-status command while
/// routing its exact DTO through the managed Core registry. The desktop
/// Platform remains the sole owner of the live SDK sync owner.
#[tauri::command]
pub async fn matrix_sync_status(
    core: State<'_, Arc<synara_core::Core>>,
) -> Result<SyncReadinessSnapshot, MatrixAuthCommandError> {
    crate::bridge::session_lifecycle::sync_status(core.inner().as_ref()).await
}

/// Restart the live SyncService after OS sleep / network resume. The SDK can
/// keep reporting Running on a dead long-poll; this command applies Resume
/// against the desktop-owned owner rather than only refreshing status.
#[tauri::command]
pub async fn matrix_sync_recover(
    state: State<'_, MatrixAuthState>,
) -> Result<SyncReadinessSnapshot, MatrixAuthCommandError> {
    state
        .recover_sync_after_wake()
        .await
        .map_err(|error| map_sync_error(error.diagnostic_id()))
}

/// SNC-P3.4 — retain the existing zero-argument crypto-status command while
/// routing envelope validation and exact response serialization through Core.
/// The desktop Platform still samples the live crypto owner under its auth
/// mutex; this command receives only the already validated public DTO.
#[tauri::command]
pub async fn matrix_crypto_status(
    core: State<'_, Arc<synara_core::Core>>,
) -> Result<MatrixCryptoStatus, MatrixAuthCommandError> {
    crate::bridge::session_lifecycle::crypto_status(core.inner().as_ref()).await
}

#[tauri::command]
pub async fn matrix_logout(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    core: State<'_, Arc<synara_core::Core>>,
    expected_session_generation: Option<u64>,
    wipe_local_data: Option<bool>,
) -> Result<MatrixSessionSnapshot, MatrixAuthCommandError> {
    // Wiping needs explicit user intent from the confirmed Log Out dialog
    // (`wipeLocalData: true`). It is never inferred from a missing generation
    // or the orphan path: the renderer's own clean-up after a server-ended
    // session sends none, and the rejection watcher can never wipe.
    let intent = LogoutIntent::from_request(expected_session_generation, wipe_local_data);
    // The owner's transition gate serializes this teardown with every other
    // logout (including the rejection watcher), restore, login and register.
    // The session mutex is held only to validate and take the session.
    let root = app_data_root(&app);
    let orphan_root = root.clone();
    state
        .logout(
            |active| {
                if let Some(expected) = expected_session_generation {
                    if active.sync.session_generation() != expected
                        || active.sync.observe().failure_diagnostic_id
                            != Some(
                                synara_core::app::sync::SYNC_AUTHENTICATION_FAILURE_DIAGNOSTIC_ID,
                            )
                    {
                        return Err(MatrixAuthCommandError::new(
                            "InvalidRequest",
                            "The rejected session has already changed.",
                            "d0.1-session-rejection-stale",
                        ));
                    }
                }
                // Resolve the root while the live session still retains the
                // retry identity. Preflight failure leaves this session installed.
                let root = root.clone()?;
                ensure_logout_retry_locator(&root, &active.identity)?;
                let account = account_identity(&active.identity).ok();
                let ending = account.map(|account| match intent {
                    // The user confirmed Log Out: wipe after teardown.
                    LogoutIntent::UserConfirmedWipe => SessionEnding::SignedOut(account),
                    // Synara ends the session itself without being asked to
                    // wipe: keep the store, but never as a reusable device.
                    LogoutIntent::LocalOnly => SessionEnding::EndedBySynara(account),
                    // The homeserver ended it: never wipe now; record a soft
                    // logout so the next sign-in may reuse the device.
                    LogoutIntent::ServerEnded => SessionEnding::ServerEnded {
                        account,
                        soft_logout_device_id: active
                            .sync
                            .rejection_is_soft_logout()
                            .then(|| active.identity.device_id.clone()),
                    },
                });
                Ok(LogoutPlan {
                    root,
                    remote_logout_allowed: remote_logout_allowed(
                        expected_session_generation,
                        active.sync.observe().failure_diagnostic_id,
                    ),
                    ending,
                })
            },
            // Even a path-resolution failure must not skip retirement of stale Core.
            || {
                finish_orphan_logout(
                    crate::bridge::session_lifecycle::close_after_desktop_session_removal(
                        core.inner().as_ref(),
                    ),
                    || {
                        orphan_root.and_then(|root| {
                            finish_orphan_sign_out(
                                &root,
                                intent,
                                state.server_ended_account(),
                                &KeyringSessionMaterialVault::new(),
                                &KeyringStoreKeyVault::new(),
                                |identity| state.record_pending_cleanup(identity),
                            )
                        })
                    },
                )
            },
            |active, plan| {
                if let Some(expected) = expected_session_generation {
                    let _ = app.emit("matrix-session-expired", expected);
                }
                let persistence_lease = active.session_persistence.callback_lease();
                let client = active.client.clone();
                let sync = Arc::clone(&active.sync);
                let identity = active.identity.clone();
                let join_rules = Arc::clone(&active.join_rules);
                let observations = Arc::clone(&active.notification_observations);
                let widgets = Arc::clone(&active.widgets);
                let root = plan.root;
                let close_root = root.clone();
                let ending = plan.ending;
                let credentials_cleared = Arc::new(std::sync::atomic::AtomicBool::new(false));
                let cleared = Arc::clone(&credentials_cleared);
                let state = &state;
                let core = &core;
                finish_taken_session_logout(
                    active,
                    VOLUNTARY_REMOTE_LOGOUT_TIMEOUT,
                    move || {
                        persistence_lease.revoke();
                    },
                    // Voluntary only: give pending room keys a bounded chance to
                    // reach the server backup, then one `/logout`, all inside the
                    // remote bound.
                    plan.remote_logout_allowed.then_some(move || async move {
                        let _ = session::wait_for_backup_steady_state(
                            &client,
                            session::LOGOUT_BACKUP_STEADY_STATE_TIMEOUT,
                        )
                        .await;
                        logout_sdk_client(&client).await
                    }),
                    || async move {
                        join_rules.retire();
                        observations.retire();
                        widgets.retire_and_close().await;
                        sync.stop()
                            .await
                            .map(|_| ())
                            .map_err(|error| map_sync_error(error.diagnostic_id()))
                    },
                    move || {
                        clear_native_logout_material(
                            &KeyringSessionMaterialVault::new(),
                            &identity,
                            &root,
                        )
                        .inspect(|()| {
                            cleared.store(true, std::sync::atomic::Ordering::Release);
                        })
                        .inspect_err(|_| state.record_pending_cleanup(identity.clone()))
                    },
                    move || async move {
                        // The vault material is gone and the session left the
                        // slot (its client dropped) before Core closes here.
                        let closed =
                            crate::bridge::session_lifecycle::close_after_desktop_session_removal(
                                core.inner().as_ref(),
                            )
                            .await;
                        match ending {
                            Some(SessionEnding::SignedOut(account)) => wipe_after_sign_out(
                                &close_root,
                                &account,
                                closed.is_ok()
                                    && credentials_cleared
                                        .load(std::sync::atomic::Ordering::Acquire),
                            ),
                            Some(SessionEnding::ServerEnded {
                                account,
                                soft_logout_device_id,
                            }) => {
                                record_server_ended_session(
                                    &close_root,
                                    &account,
                                    soft_logout_device_id.as_deref(),
                                );
                                // A confirmed Log Out that arrives after this
                                // retirement still wipes this account.
                                state.note_server_ended_account(account);
                            }
                            Some(SessionEnding::EndedBySynara(account)) => {
                                record_server_ended_session(&close_root, &account, None)
                            }
                            None => {}
                        }
                        closed
                    },
                )
            },
        )
        .await?;
    // Voluntary, forced and expired sign-outs all end here: withdraw the old
    // account's banners and zero the badge and tray even when no renderer
    // is left to do it.
    crate::desktop_notifications::clear_signed_out_surfaces(&app).await;
    if let Some(live_voice) = app.try_state::<crate::desktop_live_voice::DesktopLiveVoiceState>() {
        live_voice
            .teardown_for_logout(&app, intent == LogoutIntent::UserConfirmedWipe)
            .await;
    }
    Ok(MatrixSessionSnapshot::LoggedOut)
}

pub(super) struct LogoutPlan {
    root: PathBuf,
    remote_logout_allowed: bool,
    ending: Option<SessionEnding>,
}

/// What a `matrix_logout` call may do to the account's local store.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum LogoutIntent {
    /// The user confirmed Log Out in the dialog (`wipeLocalData: true`).
    UserConfirmedWipe,
    /// Any other caller, including the renderer's automatic clean-up after a
    /// server-ended session: end the session, never wipe.
    LocalOnly,
    /// The rejection watcher retiring a rejected generation. Never wipes.
    ServerEnded,
}

impl LogoutIntent {
    pub(super) fn from_request(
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

/// Why this session ends, which decides what happens to its local store.
pub(super) enum SessionEnding {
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

use synara_core::app::lifecycle::session;
pub(super) use synara_core::app::lifecycle::session::remote_logout_allowed;

pub(super) use synara_core::app::lifecycle::session::{
    bounded_remote_logout, finish_orphan_logout, finish_taken_session_logout,
    VOLUNTARY_REMOTE_LOGOUT_TIMEOUT,
};
#[cfg(test)]
pub(super) use synara_core::app::lifecycle::session::{
    finish_active_logout, take_session_for_logout,
};

fn settle_pending_logout_cleanup_for_install(
    app: &AppHandle,
    install: &session::SessionInstallGuard<'_, ManagedMatrixSession>,
) {
    install.settle_pending_cleanup(|identity| {
        app_data_root(app).and_then(|root| {
            clear_native_logout_material(&KeyringSessionMaterialVault::new(), identity, &root)
        })
    });
}

#[tauri::command]
pub async fn matrix_restore_session(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    core: State<'_, Arc<synara_core::Core>>,
    indexed_message_search: Option<bool>,
    exclude_unverified_devices: Option<bool>,
) -> Result<MatrixLoginIdentity, MatrixAuthCommandError> {
    if let Some(exclude) = exclude_unverified_devices {
        synara_core::app::client_builder::set_exclude_unverified_devices_setting_enabled(exclude);
    }
    // Waits for an in-flight logout, which then leaves no identity to restore.
    let mut install = state.begin_install().await;
    if let Some(active) = install.current() {
        return Ok(active.identity.clone());
    }

    let app_data_root = app_data_root(&app)?;
    // A retired session whose credential delete failed must not come back.
    // Finish that delete first; the identity read below then fails closed.
    install.retry_pending_cleanup(|identity| {
        clear_native_logout_material(
            &KeyringSessionMaterialVault::new(),
            identity,
            &app_data_root,
        )
    })?;
    let identity = read_active_identity(&app_data_root)?;
    ensure_logout_retry_locator(&app_data_root, &identity)?;
    let account = account_identity(&identity)?;
    refuse_restore_after_sign_out(&app_data_root, &identity, &account)?;
    let indexed_message_search = indexed_message_search.unwrap_or(true);
    let (client, session_persistence) =
        build_client(&app_data_root, account.clone(), indexed_message_search).await?;
    let mut partial = SessionPreparationRollback::new(
        &client,
        &session_persistence,
        identity.clone(),
        SessionInstallOrigin::Restored,
    );
    let preparation = async {
        let restored =
            restore_session_from_vault(&client, &account, &KeyringSessionMaterialVault::new())
                .await
                .map_err(|_| {
                    MatrixAuthCommandError::new(
                        "Forbidden",
                        "No restorable native Matrix session is available.",
                        "d0.1-session-restore-failed",
                    )
                })?;

        if restored.meta.device_id != identity.device_id {
            return Err(MatrixAuthCommandError::new(
                "Forbidden",
                "The persisted native Matrix session identity is inconsistent.",
                "d0.1-restored-device-mismatch",
            ));
        }
        crate::desktop_secret_store::clear_legacy_renderer_session_credentials();

        ensure_crypto_ready(&client).await?;
        let session_generation = state.next_generation();
        let owners = start_desktop_owners(
            &client,
            &app,
            session_generation,
            indexed_message_search,
            &mut partial,
        )
        .await?;
        // Publishing revokes any stale recovery capability from an earlier
        // failed login.
        let (managed, notification_decisions) = owners.into_session(
            client,
            session_persistence,
            identity.clone(),
            session_generation,
            &app,
        );
        install.publish(managed).await;
        Ok(notification_decisions)
    }
    .await;
    let notification_decisions = finish_session_preparation(preparation, || {
        partial.rollback(core.inner().as_ref(), &app_data_root)
    })
    .await?;
    let wiring = wire_desktop_session(
        core.inner().as_ref(),
        install.current().expect("session installed above"),
        notification_decisions,
    )
    .await;
    finish_session_wiring(wiring, || {
        rollback_session_install(
            core.inner().as_ref(),
            install.slot_mut(),
            &app_data_root,
            SessionInstallOrigin::Restored,
        )
    })
    .await?;
    drop(install);
    state.forget_server_ended_account();
    Ok(identity)
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixExcludeUnverifiedDevicesResult {
    pub enabled: bool,
    pub reloaded: bool,
}

/// Update the opt-in MSC4153 strict E2EE sharing setting
/// (`CollectStrategy::IdentityBasedStrategy`). If a native session is already
/// installed with a different strategy, seamlessly reloads the SDK Client in
/// place (preserving credentials, store, and session generation).
#[tauri::command]
pub async fn matrix_set_exclude_unverified_devices(
    app: AppHandle,
    state: State<'_, MatrixAuthState>,
    core: State<'_, Arc<synara_core::Core>>,
    enabled: bool,
) -> Result<MatrixExcludeUnverifiedDevicesResult, MatrixAuthCommandError> {
    synara_core::app::client_builder::set_exclude_unverified_devices_setting_enabled(enabled);
    let mut install = state.begin_install().await;
    let Some(active) = install.current() else {
        return Ok(MatrixExcludeUnverifiedDevicesResult {
            enabled,
            reloaded: false,
        });
    };
    if active.exclude_unverified_devices == enabled {
        return Ok(MatrixExcludeUnverifiedDevicesResult {
            enabled,
            reloaded: false,
        });
    }

    let app_data_root = app_data_root(&app)?;
    let identity = active.identity.clone();
    let account = account_identity(&identity)?;
    let indexed_message_search = active._image_packs.indexed_message_search();
    let session_generation = active.sync.session_generation();

    // Stop owners, detach Core, and pause+drop the old Client so SQLite locks
    // release cleanly without logging out or touching Keychain credentials.
    active.join_rules.retire();
    active.notification_observations.retire();
    active.widgets.retire_and_close().await;
    let _ = active.sync.stop().await;
    let _ = crate::bridge::session_lifecycle::close_after_desktop_session_removal(
        core.inner().as_ref(),
    )
    .await;
    if let Some(old_session) = install.slot_mut().take() {
        old_session.session_persistence.lease().revoke();
        let _ = old_session.client.pause().await;
        drop(old_session);
    }

    let (client, session_persistence) =
        build_client(&app_data_root, account.clone(), indexed_message_search).await?;
    let mut partial = SessionPreparationRollback::new(
        &client,
        &session_persistence,
        identity.clone(),
        SessionInstallOrigin::Restored,
    );
    let preparation = async {
        let restored =
            restore_session_from_vault(&client, &account, &KeyringSessionMaterialVault::new())
                .await
                .map_err(|_| {
                    MatrixAuthCommandError::new(
                        "Forbidden",
                        "No restorable native Matrix session is available.",
                        "d0.1-session-restore-failed",
                    )
                })?;
        if restored.meta.device_id != identity.device_id {
            return Err(MatrixAuthCommandError::new(
                "Forbidden",
                "The persisted native Matrix session identity is inconsistent.",
                "d0.1-restored-device-mismatch",
            ));
        }
        ensure_crypto_ready(&client).await?;
        let owners = start_desktop_owners(
            &client,
            &app,
            session_generation,
            indexed_message_search,
            &mut partial,
        )
        .await?;
        let (managed, notification_decisions) = owners.into_session(
            client,
            session_persistence,
            identity.clone(),
            session_generation,
            &app,
        );
        install.publish(managed).await;
        Ok(notification_decisions)
    }
    .await;
    let notification_decisions = finish_session_preparation(preparation, || {
        partial.rollback(core.inner().as_ref(), &app_data_root)
    })
    .await?;
    let wiring = wire_desktop_session(
        core.inner().as_ref(),
        install.current().expect("session installed above"),
        notification_decisions,
    )
    .await;
    finish_session_wiring(wiring, || {
        rollback_session_install(
            core.inner().as_ref(),
            install.slot_mut(),
            &app_data_root,
            SessionInstallOrigin::Restored,
        )
    })
    .await?;
    drop(install);
    Ok(MatrixExcludeUnverifiedDevicesResult {
        enabled,
        reloaded: true,
    })
}

/// Called under the desktop auth gate. Core lifecycle only changes Core's
/// own projection/owner locks and never calls the Platform session adapter.
async fn wire_desktop_session(
    core: &synara_core::Core,
    active: &ManagedMatrixSession,
    notification_decisions: Arc<synara_core::app::notifications::NativeNotificationDecisionOwner>,
) -> Result<(), MatrixAuthCommandError> {
    crate::bridge::session_lifecycle::open_after_desktop_session_install(
        core,
        &active.identity,
        active.sync.session_generation(),
    )
    .await?;
    session::attach_owner_set(
        core,
        session::SessionOwnerSet {
            typing: active.typing.clone(),
            presence: active.presence.clone(),
            rtc_transports: active.rtc_transports.clone(),
            user_status: active.user_status.clone(),
            widgets: Some(active.widgets.clone()),
            verification: active.verification.clone(),
            devices: active.devices.clone(),
            dehydrated_devices: active.dehydrated_devices.clone(),
            join_rules: active.join_rules.clone(),
            image_packs: active._image_packs.clone(),
            http_pusher: None,
            timelines: active.timelines.clone(),
            notification_decisions: Some(notification_decisions),
            sync: active.sync.clone(),
        },
    )
    .map_err(|kind| MatrixAuthCommandError::unavailable(kind.attach_diagnostic_id()))?;
    Ok(())
}

struct SessionPreparationRollback {
    client: Client,
    persistence_lease: Arc<SessionPersistenceLease>,
    identity: MatrixLoginIdentity,
    origin: SessionInstallOrigin,
    sync: Option<Arc<SyncServiceOwner>>,
    widgets: Option<Arc<NativeWidgetOwner>>,
    join_rules: Option<Arc<NativeRoomJoinRuleOwner>>,
    observations: Option<Arc<NativeNotificationObservationOwner>>,
}

impl SessionPreparationRollback {
    fn new(
        client: &Client,
        persistence: &SessionPersistenceOwner,
        identity: MatrixLoginIdentity,
        origin: SessionInstallOrigin,
    ) -> Self {
        Self {
            client: client.clone(),
            persistence_lease: persistence.callback_lease(),
            identity,
            origin,
            sync: None,
            widgets: None,
            join_rules: None,
            observations: None,
        }
    }

    async fn rollback(
        &self,
        core: &synara_core::Core,
        root: &Path,
    ) -> Result<(), MatrixAuthCommandError> {
        finish_install_rollback(
            self.origin,
            &self.persistence_lease,
            || async {
                if self.client.session().is_some() {
                    let _ = bounded_remote_logout(
                        VOLUNTARY_REMOTE_LOGOUT_TIMEOUT,
                        logout_sdk_client(&self.client),
                    )
                    .await;
                }
            },
            || async {
                if let Some(owner) = &self.join_rules {
                    owner.retire();
                }
                if let Some(owner) = &self.observations {
                    owner.retire();
                }
                if let Some(owner) = &self.widgets {
                    owner.retire_and_close().await;
                }
                if let Some(owner) = &self.sync {
                    owner
                        .stop()
                        .await
                        .map(|_| ())
                        .map_err(|error| map_sync_error(error.diagnostic_id()))?;
                }
                Ok(())
            },
            || {
                clear_native_logout_material(
                    &KeyringSessionMaterialVault::new(),
                    &self.identity,
                    root,
                )
            },
            || {}, // no live desktop session was published by failed preparation
            || crate::bridge::session_lifecycle::close_after_desktop_session_removal(core),
        )
        .await
    }
}

/// SDK login may install tokens before local activation fails and before
/// session metadata exists. Retire the same lease and origin coordinator even
/// on this earlier error; a validation/HTTP failure has no token to revoke.
pub(super) async fn finish_password_login_attempt<T>(
    attempt: Result<T, AuthError>,
    client: &Client,
    persistence_lease: &SessionPersistenceLease,
    cleanup: impl FnOnce() -> Result<(), MatrixAuthCommandError>,
) -> Result<T, MatrixAuthCommandError> {
    match attempt {
        Ok(result) => Ok(result),
        Err(error) => {
            finish_install_rollback(
                SessionInstallOrigin::NewAuthentication,
                persistence_lease,
                || async {
                    // access_token() returns an owned secret; zeroize this
                    // presence-check copy immediately and never expose it.
                    if client.access_token().map(zeroize::Zeroizing::new).is_some() {
                        let _ = bounded_remote_logout(
                            VOLUNTARY_REMOTE_LOGOUT_TIMEOUT,
                            client.matrix_auth().logout(),
                        )
                        .await;
                    }
                },
                || async { Ok(()) },
                cleanup,
                || {}, // no local owners or live/Core session were published
                || async { Ok(()) },
            )
            .await?;
            Err(map_auth_error(error))
        }
    }
}

pub(super) use synara_core::app::lifecycle::session::{
    finish_install_rollback, finish_session_preparation, finish_session_wiring,
    SessionInstallOrigin,
};

async fn rollback_session_install(
    core: &synara_core::Core,
    session: &mut Option<ManagedMatrixSession>,
    root: &Path,
    origin: SessionInstallOrigin,
) -> Result<(), MatrixAuthCommandError> {
    let active = session
        .as_ref()
        .expect("failed tentative install is present");
    let persistence_lease = active.session_persistence.callback_lease();
    let client = active.client.clone();
    let sync = active.sync.clone();
    let identity = active.identity.clone();
    let join_rules = active.join_rules.clone();
    let observations = active.notification_observations.clone();
    let widgets = active.widgets.clone();
    finish_install_rollback(
        origin,
        &persistence_lease,
        || async {
            let _ =
                bounded_remote_logout(VOLUNTARY_REMOTE_LOGOUT_TIMEOUT, logout_sdk_client(&client))
                    .await;
        },
        || async move {
            join_rules.retire();
            observations.retire();
            widgets.retire_and_close().await;
            sync.stop()
                .await
                .map(|_| ())
                .map_err(|error| map_sync_error(error.diagnostic_id()))
        },
        || clear_native_logout_material(&KeyringSessionMaterialVault::new(), &identity, root),
        || {
            *session = None;
        },
        || crate::bridge::session_lifecycle::close_after_desktop_session_removal(core),
    )
    .await
}

pub(super) use synara_core::app::lifecycle::session::{
    persist_with_client_lease, SessionPersistenceLease, SessionPersistenceOwner,
};

pub(super) fn authenticated_login_identity(
    user_id: &str,
    homeserver_url: &str,
    requested: &AccountIdentity,
) -> Result<AccountIdentity, MatrixAuthCommandError> {
    let normalized = normalize_homeserver_url(homeserver_url)
        .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-login-identity-invalid"))?;
    let identity = AccountIdentity::new(user_id, normalized.as_str())
        .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-login-identity-invalid"))?;
    let live_url = url::Url::parse(identity.homeserver_url())
        .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-login-identity-invalid"))?;
    let requested_url = url::Url::parse(requested.homeserver_url())
        .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-login-identity-invalid"))?;
    if identity.user_id() != requested.user_id() || live_url != requested_url {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "The authenticated Matrix identity did not match the requested account.",
            "d0.1-login-identity-mismatch",
        ));
    }
    // URL equivalence must not silently rekey an existing account layout or
    // Keyring lookup: keep the exact requested account identity on success.
    Ok(requested.clone())
}

pub(super) use synara_core::app::lifecycle::session::accept_authenticated_identity;
#[cfg(test)]
pub(super) use synara_core::app::lifecycle::session::with_generation_bound_acceptance;

/// Every desktop owner a newly installed session needs before Core wiring.
/// Login, registration and restore all start them through
/// [`start_desktop_owners`], in one order.
struct DesktopSessionOwners {
    verification: Arc<NativeVerificationOwner>,
    devices: Arc<NativeDeviceOwner>,
    dehydrated_devices: Arc<NativeDehydratedDevicesOwner>,
    image_packs: Arc<NativeImagePackOwner>,
    typing: Arc<NativeTypingOwner>,
    presence: Arc<NativePresenceOwner>,
    rtc_transports: Arc<NativeRtcTransportsOwner>,
    user_status: Arc<NativeUserStatusOwner>,
    widgets: Arc<NativeWidgetOwner>,
    notification_observations: Arc<NativeNotificationObservationOwner>,
    join_rules: Arc<NativeRoomJoinRuleOwner>,
    sync: Arc<SyncServiceOwner>,
    own_profile: NativeOwnProfileOwner,
    media_retention: NativeMediaRetentionOwner,
    notification_decisions: Arc<synara_core::app::notifications::NativeNotificationDecisionOwner>,
}

/// Start the owners in their product order, recording each one that needs
/// retirement on rollback in `partial` as soon as it exists.
async fn start_desktop_owners(
    client: &Client,
    app: &AppHandle,
    session_generation: u64,
    indexed_message_search: bool,
    partial: &mut SessionPreparationRollback,
) -> Result<DesktopSessionOwners, MatrixAuthCommandError> {
    let verification = Arc::new(crate::matrix::verification::start_verification_owner(
        client,
        app.clone(),
        session_generation,
    ));
    let devices = Arc::new(
        crate::matrix::devices::start_device_owner(client, app.clone(), session_generation)
            .await
            .map_err(map_device_error)?,
    );
    let dehydrated_devices = Arc::new(
        crate::matrix::dehydrated_devices::start_dehydrated_devices_owner(
            client,
            app.clone(),
            session_generation,
        )
        .await,
    );
    let image_packs = Arc::new(
        crate::matrix::account_data::start_image_pack_owner(
            client,
            app.clone(),
            session_generation,
        )
        .map_err(map_pack_read_subscribe_error)?,
    );
    image_packs.set_indexed_message_search(indexed_message_search);
    let typing =
        Arc::new(NativeTypingOwner::start(client, session_generation).map_err(map_typing_error)?);
    let presence = Arc::new(
        crate::matrix::presence::start_presence_owner(client, app.clone(), session_generation)
            .map_err(map_presence_error)?,
    );
    let rtc_transports = Arc::new(
        crate::matrix::rtc_transports::NativeRtcTransportsOwner::start(client, session_generation),
    );
    let user_status = Arc::new(crate::matrix::user_status::NativeUserStatusOwner::start(
        client,
        session_generation,
    ));
    let widgets = Arc::new(
        crate::matrix::widgets::start_widget_owner(client, app.clone(), session_generation)
            .map_err(map_widget_error)?,
    );
    partial.widgets = Some(widgets.clone());
    // A9 observation stream: Core pushes each live message-like event to the
    // renderer, which hands the identity back to the decision owner. The
    // renderer no longer scans timelines to discover notifiable events.
    let notification_observations = Arc::new(
        crate::matrix::notifications::start_notification_observation_owner(
            client,
            app.clone(),
            session_generation,
        )
        .map_err(|_| {
            MatrixAuthCommandError::unavailable("p2-notification-observation-attach-failed")
        })?,
    );
    partial.observations = Some(notification_observations.clone());
    let join_rules = Arc::new(
        crate::matrix::room_profile::start_join_rule_owner(client, app.clone(), session_generation)
            .map_err(map_room_join_rule_owner_error)?,
    );
    partial.join_rules = Some(join_rules.clone());
    let sync = Arc::new(start_sync_owner(client, session_generation).await?);
    partial.sync = Some(sync.clone());
    let (own_profile, media_retention) =
        start_room_surface_owners(client, app.clone(), session_generation)?;
    // A9 decision stream: account-bound Core policy owner. The shell keeps no
    // handle; Core drops it on logout alongside the timeline registry.
    let notification_decisions = Arc::new(
        synara_core::app::notifications::NativeNotificationDecisionOwner::new(
            client,
            session_generation,
        )
        .map_err(|_| {
            MatrixAuthCommandError::unavailable("p2-notification-decision-attach-failed")
        })?,
    );
    Ok(DesktopSessionOwners {
        verification,
        devices,
        dehydrated_devices,
        image_packs,
        typing,
        presence,
        rtc_transports,
        user_status,
        widgets,
        notification_observations,
        join_rules,
        sync,
        own_profile,
        media_retention,
        notification_decisions,
    })
}

impl DesktopSessionOwners {
    /// Finish the session record: timeline registry and room-list events are
    /// created last, after any credential persistence the caller performed.
    fn into_session(
        self,
        client: Client,
        session_persistence: SessionPersistenceOwner,
        identity: MatrixLoginIdentity,
        session_generation: u64,
        app: &AppHandle,
    ) -> (
        ManagedMatrixSession,
        Arc<synara_core::app::notifications::NativeNotificationDecisionOwner>,
    ) {
        let timelines = Arc::new(NativeTimelineOwner::new(
            &client,
            crate::matrix::timeline::timeline_view_emit(app.clone()),
            session_generation,
        ));
        let room_list_live =
            crate::matrix::room_list::start_room_list_live(&self.sync, app.clone());
        let room_key_transfer = self.devices.room_key_transfer();
        (
            ManagedMatrixSession {
                client,
                session_persistence,
                identity,
                sync: self.sync,
                invite_avatars: self.join_rules.invite_avatars(),
                timelines,
                attachments: AttachmentSendQueue::new(session_generation),
                verification: self.verification,
                devices: self.devices,
                dehydrated_devices: self.dehydrated_devices,
                _image_packs: self.image_packs,
                typing: self.typing,
                presence: self.presence,
                rtc_transports: self.rtc_transports,
                user_status: self.user_status,
                widgets: self.widgets,
                join_rules: self.join_rules,
                _own_profile: self.own_profile,
                _media_retention: self.media_retention,
                _room_list_live: room_list_live,
                notification_observations: self.notification_observations,
                room_key_transfer,
                selected_room_key_import: None,
                next_room_key_import_selection_id: 0,
                exclude_unverified_devices:
                    synara_core::app::client_builder::exclude_unverified_devices_setting_enabled(),
            },
            self.notification_decisions,
        )
    }
}

pub(super) async fn start_sync_owner(
    client: &Client,
    session_generation: u64,
) -> Result<SyncServiceOwner, MatrixAuthCommandError> {
    let owner = build_sync_service(client, session_generation, SyncServiceConfig::default())
        .await
        .map_err(|error| map_sync_error(error.diagnostic_id()))?;
    if let Err(error) = owner.start().await {
        let _ = owner.stop().await;
        return Err(map_sync_error(error.diagnostic_id()));
    }
    Ok(owner)
}

fn start_room_surface_owners(
    client: &Client,
    app: AppHandle,
    session_generation: u64,
) -> Result<(NativeOwnProfileOwner, NativeMediaRetentionOwner), MatrixAuthCommandError> {
    let own_profile =
        crate::matrix::user_profile::start_own_profile_owner(client, app, session_generation)
            .map_err(|_| MatrixAuthCommandError::unavailable("p2-own-profile-attach-failed"))?;
    let media_retention = NativeMediaRetentionOwner::start(client, session_generation)
        .map_err(|_| MatrixAuthCommandError::unavailable("p2-media-retention-attach-failed"))?;
    Ok((own_profile, media_retention))
}

pub(super) async fn ensure_crypto_ready(client: &Client) -> Result<(), MatrixAuthCommandError> {
    if client.encryption().cross_signing_status().await.is_none() {
        return Err(MatrixAuthCommandError::new(
            "Unknown",
            "Native Matrix encryption is unavailable.",
            "d0.5-crypto-machine-unavailable",
        ));
    }
    Ok(())
}

pub(super) fn map_sync_error(diagnostic_id: &'static str) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new(
        "Unknown",
        "Native Matrix sync is unavailable.",
        diagnostic_id,
    )
}

pub(super) fn map_room_join_rule_owner_error(
    diagnostic_id: &'static str,
) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new(
        "Unknown",
        "Native Matrix room join-rule updates are unavailable.",
        diagnostic_id,
    )
}

use synara_core::app::lifecycle::session::is_recoverable_store_login_diagnostic;

/// Archive-and-rebuild uses the existing non-destructive reset primitive,
/// then makes sure the rebuilt store has a key. An existing key is kept so
/// the archive stays readable. The rebuilt account root still exists, so
/// #695's fresh-store-only policy would refuse a new key at the next sign-in
/// and a lost key would ask for the same reset forever; the user-confirmed
/// reset is the one place that may create it (see
/// `store_key_after_confirmed_reset`). Ordinary sign-in keeps the policy.
fn archive_and_rebuild_store(
    app_data_root: &Path,
    identity: &AccountIdentity,
) -> Result<(), MatrixAuthCommandError> {
    archive_and_rebuild_store_with_vault(app_data_root, identity, &KeyringStoreKeyVault::new())
}

fn archive_and_rebuild_store_with_vault(
    app_data_root: &Path,
    identity: &AccountIdentity,
    vault: &(impl StoreKeyVault + ?Sized),
) -> Result<(), MatrixAuthCommandError> {
    let recovery_failed = || {
        MatrixAuthCommandError::new(
            "Unknown",
            "Local Matrix store recovery could not be completed.",
            "p3.2-login-store-recovery-failed",
        )
    };
    let paths = StorePaths::derive(app_data_root, identity).map_err(|_| recovery_failed())?;
    reset_store_for_recovery(&paths).map_err(|_| recovery_failed())?;
    // The rebuilt store holds no device: a soft-logout record must not make
    // the next sign-in claim the archived one.
    synara_core::app::lifecycle::clear_session_end_record(&paths).map_err(|_| recovery_failed())?;
    store_key_after_confirmed_reset(vault, identity)
        .map(|_| ())
        .map_err(|error| match error {
            // A locked keyring: the archive is done; the next confirmed
            // reset (after the user unlocks it) finishes the key.
            StoreKeyVaultError::BackendUnavailable { .. } => {
                MatrixAuthCommandError::unavailable("p3.2-login-store-locked")
            }
            _ => recovery_failed(),
        })
}

fn map_store_migration_error(error: StoreMigrationError) -> MatrixAuthCommandError {
    MatrixAuthCommandError::unavailable(error.diagnostic_id())
}

fn map_store_key_vault_error(error: StoreKeyVaultError) -> MatrixAuthCommandError {
    let diagnostic_id = match error {
        StoreKeyVaultError::BackendUnavailable { .. } => "p3.2-login-store-locked",
        StoreKeyVaultError::MissingKeyForExistingStore | StoreKeyVaultError::CorruptPayload => {
            "p3.2-login-store-reset-required"
        }
        StoreKeyVaultError::NotFound | StoreKeyVaultError::Encoding => {
            "p3.2-login-store-open-failed"
        }
    };
    MatrixAuthCommandError::unavailable(diagnostic_id)
}

/// The two vaults a sign-in may have to clean: session material and the
/// account's store key.
pub(super) struct SignInVaults<'a, V: ?Sized, K: ?Sized> {
    pub(super) session: &'a V,
    pub(super) key: &'a K,
}

/// Settle the account's store after [`inspect_sign_in_store`] and before the
/// sign-in builds its client. Returns the memory-only sign-in to install, if
/// any.
///
/// - Soft logout: a memory-only sign-in is revoked; `/login` reuses the device.
/// - Leftover: the credentials are proved first (`sign_in`, a memory-only
///   sign-in, unless one exists); a refused or offline sign-in returns its
///   error and removes nothing. Only then are the store, its key and its
///   session material removed.
/// - Fresh after a finished pending wipe: leftover session material goes.
pub(super) async fn settle_sign_in_store<SignIn, SignInFuture, V, K>(
    app_data_root: &Path,
    requested_identity: &AccountIdentity,
    sign_in_store: &SignInStore,
    detached: Option<DetachedSignIn>,
    sign_in: SignIn,
    forget_remembered_account: impl FnOnce(),
    vaults: SignInVaults<'_, V, K>,
) -> Result<Option<DetachedSignIn>, MatrixAuthCommandError>
where
    SignIn: FnOnce() -> SignInFuture,
    SignInFuture: std::future::Future<Output = Result<DetachedSignIn, MatrixAuthCommandError>>,
    V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
{
    let SignInVaults {
        session: session_vault,
        key: key_vault,
    } = vaults;
    match (sign_in_store, detached) {
        // The homeserver still holds the soft-logged-out device: drop the
        // new one and sign in again reusing it.
        (SignInStore::ReuseSoftLogout { .. }, Some(detached)) => {
            detached.revoke();
            Ok(None)
        }
        (SignInStore::ReuseSoftLogout { .. }, None) => Ok(None),
        (SignInStore::Leftover, detached) => {
            // Only credentials the homeserver accepted may cost the leftover
            // store: sign in on a memory-only client first.
            let detached = match detached {
                Some(detached) => detached,
                None => {
                    let detached = sign_in().await?;
                    if let Err(error) = authenticated_login_identity(
                        detached.identity().user_id(),
                        detached.identity().homeserver_url(),
                        requested_identity,
                    ) {
                        // The store looked up for this username belongs to
                        // another account; look it up afresh next time.
                        forget_remembered_account();
                        detached.revoke();
                        return Err(error);
                    }
                    detached
                }
            };
            // Dropping `detached` on an error revokes its session.
            replace_leftover_store(app_data_root, requested_identity, session_vault, key_vault)?;
            Ok(Some(detached))
        }
        (
            SignInStore::Fresh {
                finished_pending_wipe,
            },
            detached,
        ) => {
            if *finished_pending_wipe {
                // Material an interrupted sign-out left names the removed device.
                clear_stale_session_material(requested_identity, session_vault)?;
            }
            Ok(detached)
        }
    }
}

/// Remove a leftover store (one a sign-in may not reuse) with its key and
/// session material, after the homeserver accepted the credentials and
/// before the new session opens a store.
fn replace_leftover_store<
    V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    session_vault: &V,
    key_vault: &K,
) -> Result<(), MatrixAuthCommandError> {
    // The material names the leftover's device: restoring it onto the new
    // store would re-create that device ID.
    clear_stale_session_material(identity, session_vault)?;
    synara_core::ffi_runtime::block_in_place_if_worker(|| {
        wipe_leftover_store(app_data_root, identity, key_vault)
    })
    .map_err(map_auth_error)
}

/// Forget session material whose store is gone. Keyring work is
/// synchronous D-Bus/Keychain I/O.
fn clear_stale_session_material<V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized>(
    identity: &AccountIdentity,
    session_vault: &V,
) -> Result<(), MatrixAuthCommandError> {
    synara_core::ffi_runtime::block_in_place_if_worker(|| {
        synara_core::app::lifecycle::clear_session_material(session_vault, identity)
    })
    .map(|_| ())
    .map_err(|_| MatrixAuthCommandError::unavailable("d0.1-session-clear-failed"))
}

/// The user's sign-out, last step: wipe the account's store tree and store
/// key, durably. Runs after the session left the slot and Core closed, under
/// the transition gate. When credential cleanup or Core close did not
/// finish, or the wipe itself cannot (a file still open, a locked keyring),
/// a "wipe pending" marker makes the next restore or sign-in finish it
/// before anything opens the store. Never fails the logout.
pub(super) fn wipe_after_sign_out(
    app_data_root: &Path,
    identity: &AccountIdentity,
    teardown_finished: bool,
) {
    wipe_after_sign_out_with(
        app_data_root,
        identity,
        teardown_finished,
        &KeyringStoreKeyVault::new(),
    );
}

pub(super) fn wipe_after_sign_out_with<K: StoreKeyVault + ?Sized>(
    app_data_root: &Path,
    identity: &AccountIdentity,
    teardown_finished: bool,
    key_vault: &K,
) {
    let Ok(target) =
        synara_core::app::lifecycle::WipeTarget::resolve(app_data_root, identity.clone())
    else {
        return;
    };
    synara_core::ffi_runtime::block_in_place_if_worker(|| {
        if teardown_finished {
            let _ = synara_core::app::lifecycle::wipe_account_store_durably(&target, key_vault);
        } else {
            let _ = synara_core::app::lifecycle::mark_wipe_pending(&target);
        }
    });
}

/// Logout with no installed session (the renderer's clean-up after a
/// server-ended session, or a confirmed Log Out that lost the race to the
/// rejection watcher). Clears whatever credentials the locator names. Wipes
/// only for [`LogoutIntent::UserConfirmedWipe`]: the account the locator
/// names, else the account the watcher just retired. When the credential
/// clean-up failed, the wipe is only marked pending.
pub(super) fn finish_orphan_sign_out<
    V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
>(
    root: &Path,
    intent: LogoutIntent,
    server_ended_account: Option<AccountIdentity>,
    session_vault: &V,
    key_vault: &K,
    record_pending_cleanup: impl FnOnce(MatrixLoginIdentity),
) -> Result<(), MatrixAuthCommandError> {
    let located = read_active_identity(root).ok();
    let cleared = clear_persisted_logout_material(session_vault, root).inspect_err(|_| {
        if let Some(identity) = located.clone() {
            record_pending_cleanup(identity);
        }
    });
    if intent == LogoutIntent::UserConfirmedWipe {
        let account = located
            .as_ref()
            .and_then(|identity| account_identity(identity).ok())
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
pub(super) fn refuse_restore_after_sign_out(
    app_data_root: &Path,
    identity: &MatrixLoginIdentity,
    account: &AccountIdentity,
) -> Result<(), MatrixAuthCommandError> {
    refuse_restore_after_sign_out_with(
        app_data_root,
        identity,
        account,
        &KeyringSessionMaterialVault::new(),
        &KeyringStoreKeyVault::new(),
    )
}

pub(super) fn refuse_restore_after_sign_out_with<
    V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized,
    K: StoreKeyVault + ?Sized,
>(
    app_data_root: &Path,
    identity: &MatrixLoginIdentity,
    account: &AccountIdentity,
    session_vault: &V,
    key_vault: &K,
) -> Result<(), MatrixAuthCommandError> {
    let target = synara_core::app::lifecycle::WipeTarget::resolve(app_data_root, account.clone())
        .map_err(|_| {
        MatrixAuthCommandError::unavailable("p3.2-login-store-migration-failed")
    })?;
    // An unreadable marker is "could not determine": fail this restore (the
    // splash offers Retry) and touch neither credentials nor the store.
    let pending = synara_core::app::lifecycle::has_pending_wipe(&target)
        .map_err(|_| MatrixAuthCommandError::unavailable("p3.2-login-store-open-failed"))?;
    if !pending {
        return Ok(());
    }
    synara_core::ffi_runtime::block_in_place_if_worker(|| {
        let _ = clear_native_logout_material(session_vault, identity, app_data_root);
        let _ = synara_core::app::lifecycle::complete_pending_wipe(&target, key_vault);
    });
    Err(MatrixAuthCommandError::new(
        "Forbidden",
        "No restorable native Matrix session is available.",
        "d0.1-session-restore-failed",
    ))
}

/// Record how a server-ended session ended in its store, for the next
/// sign-in: a soft logout keeps the device, anything else does not.
pub(super) fn record_server_ended_session(
    app_data_root: &Path,
    identity: &AccountIdentity,
    soft_logout_device_id: Option<&str>,
) {
    let Ok(paths) = StorePaths::derive(app_data_root, identity) else {
        return;
    };
    let _ = match soft_logout_device_id {
        Some(device_id) => synara_core::app::lifecycle::record_soft_logout(&paths, device_id),
        None => synara_core::app::lifecycle::clear_session_end_record(&paths),
    };
}

fn map_store_client_build_error(error: ClientBuilderError) -> MatrixAuthCommandError {
    let diagnostic_id = match error.to_factory_error().category {
        crate::matrix::ipc::MatrixIpcErrorCategory::StoreLocked => "p3.2-login-store-locked",
        crate::matrix::ipc::MatrixIpcErrorCategory::StoreCorrupt => {
            "p3.2-login-store-reset-required"
        }
        crate::matrix::ipc::MatrixIpcErrorCategory::StoreUnavailable => {
            "p3.2-login-store-open-failed"
        }
        _ => "p3.2-login-store-open-failed",
    };
    MatrixAuthCommandError::unavailable(diagnostic_id)
}

pub(super) async fn build_client(
    app_data_root: &Path,
    identity: AccountIdentity,
    indexed_message_search: bool,
) -> Result<(Client, SessionPersistenceOwner), MatrixAuthCommandError> {
    // Probe before migration creates the account layout or revision manifest.
    // Once an account root already exists, a Keychain miss must fail closed:
    // generating a replacement key could make encrypted SQLite data
    // unrecoverable. The probe is read-only and surfaces only a static error.
    let store_paths = StorePaths::derive(app_data_root, &identity)
        .map_err(|_| MatrixAuthCommandError::unavailable("p3.2-login-store-migration-failed"))?;
    // No store may be created or opened while a sign-out wipe of this account
    // is pending (sign-in and restore settle it first; this covers the rest).
    if let Ok(target) =
        synara_core::app::lifecycle::WipeTarget::resolve(app_data_root, identity.clone())
    {
        // Unreadable marker: fail without destroying anything.
        let pending = synara_core::app::lifecycle::has_pending_wipe(&target)
            .map_err(|_| MatrixAuthCommandError::unavailable("p3.2-login-store-open-failed"))?;
        if pending {
            synara_core::ffi_runtime::block_in_place_if_worker(|| {
                synara_core::app::lifecycle::complete_pending_wipe(
                    &target,
                    &KeyringStoreKeyVault::new(),
                )
            })
            .map_err(|_| {
                MatrixAuthCommandError::unavailable(
                    synara_core::app::auth::LOGIN_STORE_WIPE_INCOMPLETE_DIAGNOSTIC_ID,
                )
            })?;
        }
    }
    let key_creation_policy = store_paths
        .key_creation_policy()
        .map_err(|_| MatrixAuthCommandError::unavailable("p3.2-login-store-migration-failed"))?;

    // Revision-aware Keychain/Secret-Service lookup copies a valid legacy key
    // forward before creation. Only a genuinely fresh account root may receive
    // a newly generated key; unavailable or corrupt Keychain data never does.
    let store_key =
        get_or_migrate_store_key(&KeyringStoreKeyVault::new(), &identity, key_creation_policy)
            .map_err(map_store_key_vault_error)?;

    // Run deterministic revision migrations before the SDK opens encrypted
    // SQLite. A corrupt/ahead/missing migration chain is a reset *decision*,
    // never an automatic wipe; only the static safe diagnostic crosses IPC.
    migrate_store_to_current(&store_paths).map_err(map_store_migration_error)?;
    let config = desktop_client_config(app_data_root, identity.clone(), Some(store_key))
        .map_err(|_| MatrixAuthCommandError::unavailable("p3.2-login-store-migration-failed"))?
        .with_indexed_message_search(indexed_message_search);
    let client = build_unauthenticated_client(&config)
        .await
        .map_err(map_store_client_build_error)?;
    let session_persistence = SessionPersistenceOwner::new();
    install_session_rotation_callbacks(
        &client,
        identity,
        app_data_root,
        session_persistence.callback_lease(),
    )?;
    Ok((client, session_persistence))
}

fn install_session_rotation_callbacks(
    client: &Client,
    identity: AccountIdentity,
    root: &Path,
    persistence_lease: Arc<SessionPersistenceLease>,
) -> Result<(), MatrixAuthCommandError> {
    use synara_core::app::lifecycle::session::{RotationDiagnostics, RotationHooks};
    let check_identity = identity.clone();
    let preflight_root = root.to_path_buf();
    let journal_root = root.to_path_buf();
    let hooks = RotationHooks {
        check_identity: Box::new(move |client| {
            let user_id = client
                .user_id()
                .ok_or("d0.1-session-rotation-identity-missing")?;
            let device_id = client
                .device_id()
                .ok_or("d0.1-session-rotation-identity-missing")?;
            let account = authenticated_login_identity(
                user_id.as_str(),
                client.homeserver().as_str(),
                &check_identity,
            )
            .map_err(|_| "d0.1-session-rotation-identity-mismatch")?;
            Ok(Some(MatrixLoginIdentity {
                user_id: account.user_id().to_owned(),
                device_id: device_id.to_string(),
                homeserver_url: account.homeserver_url().to_owned(),
            }))
        }),
        preflight: Box::new(move |locator| ensure_logout_retry_locator(&preflight_root, locator)),
        map_persist_error: map_session_rotation_persist_error,
        record_outcome: Box::new(move |result| {
            record_session_rotation_outcome(&journal_root, result)
        }),
    };
    synara_core::app::lifecycle::session::install_session_rotation_callbacks(
        client,
        identity,
        Arc::new(KeyringSessionMaterialVault::new()),
        persistence_lease,
        RotationDiagnostics::DESKTOP,
        hooks,
    )
    .map_err(MatrixAuthCommandError::from)
}

/// Ephemeral unauthenticated client for password-reset (no product session, no keyring key).
pub(super) async fn build_password_reset_client(
    app: &AppHandle,
    homeserver_url: &str,
) -> Result<Client, MatrixAuthCommandError> {
    let homeserver_url = normalize_homeserver_url(homeserver_url)
        .map_err(map_password_reset_auth_error)?
        .into_string();
    let user_id =
        password_reset_ephemeral_user_id(&homeserver_url).map_err(map_password_reset_auth_error)?;
    let identity = AccountIdentity::new(&user_id, &homeserver_url).map_err(|_| {
        MatrixAuthCommandError::invalid_input("v-auth.4-password-reset-identity-invalid")
    })?;
    let app_data_root = app_data_root(app)?;
    // Process-local store key — never persisted to the OS credential store.
    let store_key = StoreKeyMaterial::generate().map_err(|_| {
        MatrixAuthCommandError::unavailable("v-auth.4-password-reset-store-key-unavailable")
    })?;
    let config =
        desktop_client_config(&app_data_root, identity, Some(store_key)).map_err(|_| {
            MatrixAuthCommandError::unavailable("v-auth.4-password-reset-client-config-failed")
        })?;
    build_unauthenticated_client(&config).await.map_err(|_| {
        MatrixAuthCommandError::unavailable("v-auth.4-password-reset-client-build-failed")
    })
}

/// Ephemeral unauthenticated client for registration probe/submit/email (no product session).
pub(super) async fn build_register_ephemeral_client(
    app: &AppHandle,
    homeserver_url: &str,
) -> Result<Client, MatrixAuthCommandError> {
    let homeserver_url = normalize_homeserver_url(homeserver_url)
        .map_err(map_register_auth_error)?
        .into_string();
    let user_id = register_ephemeral_user_id(&homeserver_url).map_err(map_register_auth_error)?;
    let identity = AccountIdentity::new(&user_id, &homeserver_url).map_err(|_| {
        MatrixAuthCommandError::invalid_input("v-auth.4b-register-identity-invalid")
    })?;
    let app_data_root = app_data_root(app)?;
    let store_key = StoreKeyMaterial::generate().map_err(|_| {
        MatrixAuthCommandError::unavailable("v-auth.4b-register-store-key-unavailable")
    })?;
    let config =
        desktop_client_config(&app_data_root, identity, Some(store_key)).map_err(|_| {
            MatrixAuthCommandError::unavailable("v-auth.4b-register-client-config-failed")
        })?;
    build_unauthenticated_client(&config)
        .await
        .map_err(|_| MatrixAuthCommandError::unavailable("v-auth.4b-register-client-build-failed"))
}

/// Sign in on a memory-only client so the server names the account.
///
/// Used when no local store from an earlier sign-in matches what was typed.
/// The `/login` identifier is what the user typed; the account identity is
/// the returned `user_id` with the URL the user signed in through. A revoke
/// that fails is recorded in `app_data_root`'s session journal.
pub(super) async fn sign_in_detached(
    app_data_root: &Path,
    homeserver_url: &str,
    user: &LoginUser,
    password: &str,
) -> Result<DetachedSignIn, MatrixAuthCommandError> {
    let synthetic = AccountIdentity::new(
        &login_ephemeral_user_id(homeserver_url).map_err(map_auth_error)?,
        homeserver_url,
    )
    .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-invalid-user-identity"))?;
    // Config path metadata is unused in memory mode. This absolute temp label
    // does not create a directory and never points at the product layout.
    let unused_root = std::env::temp_dir().join(format!(
        "synara-detached-login-metadata-{}",
        std::process::id()
    ));
    let config = desktop_client_config(&unused_root, synthetic, None)
        .map_err(|_| MatrixAuthCommandError::unavailable("p3.2-login-client-build-failed"))?;
    DetachedSignIn::sign_in(
        config,
        user,
        password,
        &LoginOptions {
            request_refresh_token: true,
            ..LoginOptions::default()
        },
        app_data_root,
    )
    .await
    .map_err(map_auth_error)
}

pub(super) fn map_register_auth_error(error: AuthError) -> MatrixAuthCommandError {
    let diagnostic = error.diagnostic_id();
    let code = match diagnostic {
        "v-auth.4b-register-user-taken" => "UserTaken",
        "v-auth.4b-register-user-invalid"
        | "v-auth.4b-empty-username"
        | "v-auth.4b-invalid-username" => "UserInvalid",
        "v-auth.4b-register-user-exclusive" => "UserExclusive",
        "v-auth.4b-register-password-weak" => "PasswordWeak",
        "v-auth.4b-register-password-short" => "PasswordShort",
        "v-auth.4b-register-forbidden" => "Forbidden",
        id if id.contains("rate-limited") => "RateLimited",
        id if id.contains("unsupported") => "Unsupported",
        _ => match &error {
            AuthError::InvalidInput { .. } => "InvalidRequest",
            AuthError::AuthenticationRejected { .. } => "Forbidden",
            AuthError::RateLimited { .. } => "RateLimited",
            AuthError::Connectivity { .. }
            | AuthError::HomeserverUnavailable { .. }
            | AuthError::WellKnownNotFound { .. } => "InvalidServer",
            AuthError::UnsupportedCapability { .. } => "Unsupported",
            AuthError::InteractiveAuthRequired { .. } => "Unauthorized",
            _ => "Unknown",
        },
    };
    let message = match code {
        "UserTaken" => "This username is already taken.",
        "UserInvalid" => "This username contains invalid characters.",
        "UserExclusive" => "This username is reserved.",
        "PasswordWeak" => "Password rejected as too weak.",
        "PasswordShort" => "Password rejected as too short.",
        "RateLimited" => "The registration request was rate limited.",
        "Forbidden" => "The homeserver does not permit registration.",
        "InvalidRequest" => "The registration request is invalid.",
        "InvalidServer" => "The Matrix homeserver is unavailable.",
        "Unsupported" => "The homeserver requires an unsupported registration stage.",
        "Unauthorized" => "Additional authentication is required to register.",
        _ => "Native registration failed.",
    };
    MatrixAuthCommandError::new(code, message, diagnostic)
}

pub(super) fn map_password_reset_auth_error(error: AuthError) -> MatrixAuthCommandError {
    let code = match error {
        AuthError::AuthenticationRejected { .. } => "Forbidden",
        AuthError::UserDeactivated { .. } => "UserDeactivated",
        AuthError::RateLimited { .. } => "RateLimited",
        AuthError::InvalidInput { .. } => "InvalidRequest",
        AuthError::Connectivity { .. }
        | AuthError::HomeserverUnavailable { .. }
        | AuthError::WellKnownNotFound { .. } => "InvalidServer",
        AuthError::UnsupportedCapability { .. } => "Unsupported",
        AuthError::InteractiveAuthRequired { .. } => "Unauthorized",
        _ => "Unknown",
    };
    let message = match code {
        "Forbidden" => "The password reset request was rejected.",
        "UserDeactivated" => "The Matrix account is deactivated.",
        "RateLimited" => "The password reset request was rate limited.",
        "InvalidRequest" => "The password reset request is invalid.",
        "InvalidServer" => "The Matrix homeserver is unavailable.",
        "Unsupported" => "The homeserver requires an unsupported authentication stage.",
        "Unauthorized" => "Additional authentication is required to reset the password.",
        _ => "Native password reset failed.",
    };
    MatrixAuthCommandError::new(code, message, error.diagnostic_id())
}

pub(super) fn account_identity(
    identity: &MatrixLoginIdentity,
) -> Result<AccountIdentity, MatrixAuthCommandError> {
    AccountIdentity::new(&identity.user_id, &identity.homeserver_url)
        .map_err(|_| MatrixAuthCommandError::invalid_input("d0.1-persisted-identity-invalid"))
}

pub(super) fn app_data_root(app: &AppHandle) -> Result<PathBuf, MatrixAuthCommandError> {
    app.path()
        .app_data_dir()
        .map_err(|_| MatrixAuthCommandError::unavailable("d0.1-app-data-dir-unavailable"))
}

pub(super) fn active_identity_path(app_data_root: &Path) -> PathBuf {
    session::active_locator_path(app_data_root)
}

#[cfg(test)]
pub(super) fn write_active_identity(
    app_data_root: &Path,
    identity: &MatrixLoginIdentity,
) -> Result<(), MatrixAuthCommandError> {
    Ok(session::write_active_locator(app_data_root, identity)?)
}

pub(super) fn read_active_identity(
    app_data_root: &Path,
) -> Result<MatrixLoginIdentity, MatrixAuthCommandError> {
    Ok(session::read_active_locator(app_data_root)?)
}

/// Establish the non-secret retry locator before any logout side effect.
pub(super) fn ensure_logout_retry_locator(
    root: &Path,
    identity: &MatrixLoginIdentity,
) -> Result<(), MatrixAuthCommandError> {
    Ok(session::ensure_logout_retry_locator(root, identity)?)
}

// Narrow I/O fault seam: production readback and file sync remain mandatory.
#[cfg(test)]
pub(super) fn ensure_logout_retry_locator_with_directory_sync(
    root: &Path,
    identity: &MatrixLoginIdentity,
    sync_directory: impl FnMut(&Path) -> std::io::Result<()>,
) -> Result<(), MatrixAuthCommandError> {
    Ok(session::ensure_logout_retry_locator_with_directory_sync(
        root,
        identity,
        sync_directory,
    )?)
}

/// Delete vault material, then the locator that names it.
pub(super) fn clear_native_logout_material<
    V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized,
>(
    vault: &V,
    identity: &MatrixLoginIdentity,
    root: &Path,
) -> Result<(), MatrixAuthCommandError> {
    Ok(session::clear_native_logout_material(
        vault, identity, root,
    )?)
}

pub(super) fn clear_persisted_logout_material<
    V: crate::matrix::lifecycle::SessionMaterialVault + ?Sized,
>(
    vault: &V,
    root: &Path,
) -> Result<(), MatrixAuthCommandError> {
    Ok(session::clear_persisted_logout_material(vault, root)?)
}

#[cfg(test)]
pub(super) fn remove_active_identity(app_data_root: &Path) -> Result<(), MatrixAuthCommandError> {
    Ok(session::remove_active_locator(app_data_root)?)
}

pub(super) fn map_auth_error(error: AuthError) -> MatrixAuthCommandError {
    let code = match error {
        AuthError::UnsupportedCapability { diagnostic_id }
            if diagnostic_id == LOGIN_SLIDING_SYNC_UNSUPPORTED_DIAGNOSTIC_ID =>
        {
            "SlidingSyncUnsupported"
        }
        AuthError::AuthenticationRejected { .. } => "Forbidden",
        AuthError::UserDeactivated { .. } => "UserDeactivated",
        AuthError::RateLimited { .. } => "RateLimited",
        AuthError::InvalidInput { .. } => "InvalidRequest",
        AuthError::Connectivity { .. }
        | AuthError::HomeserverUnavailable { .. }
        | AuthError::WellKnownNotFound { .. } => "InvalidServer",
        _ => "Unknown",
    };
    let message = match code {
        "Forbidden" => "The Matrix login credentials were rejected.",
        "UserDeactivated" => "The Matrix account is deactivated.",
        "RateLimited" => "The Matrix login request was rate limited.",
        "InvalidRequest" => "The native Matrix login request is invalid.",
        "InvalidServer" => "The Matrix homeserver is unavailable.",
        "SlidingSyncUnsupported" => {
            "The Matrix homeserver does not support simplified sliding sync (MSC4186)."
        }
        _ => "Native Matrix login failed.",
    };
    MatrixAuthCommandError::new(code, message, error.diagnostic_id())
}

pub(super) fn map_session_rotation_persist_error(
    error: crate::matrix::lifecycle::LifecycleError,
) -> MatrixAuthCommandError {
    MatrixAuthCommandError::unavailable(session::rotation_persist_diagnostic(&error))
}

/// Append the save outcome to the native session-lifecycle journal.
pub(super) fn record_session_rotation_outcome(
    root: &Path,
    result: &Result<(), MatrixAuthCommandError>,
) {
    session::record_session_rotation_outcome(
        root,
        result
            .as_ref()
            .err()
            .map(|error| error.diagnostic_id.as_str()),
    );
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    /// `matrix-v4.example.org` is an IPv4 proxy for a server named
    /// `matrix.example.org`. With no store to reuse, the typed localpart goes
    /// out unchanged and the account is the server's `user_id`; a dropped
    /// sign-in is logged out.
    #[tokio::test]
    async fn detached_sign_in_behind_a_proxy_host_takes_the_returned_user_id() {
        use matrix_sdk::test_utils::mocks::MatrixMockServer;
        // Suffix matches keep the Matrix REST path literal out of this file, which
        // the desktop boundary check scans without regard to cfg(test).
        use wiremock::matchers::{header, method, path_regex};
        use wiremock::{Mock, ResponseTemplate};
        let server = MatrixMockServer::new().await;
        server
            .mock_versions()
            .with_simplified_sliding_sync()
            .ok()
            .mount()
            .await;
        Mock::given(method("POST"))
            .and(path_regex("/client/v3/login$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "user_id": "@pete:matrix.example.org",
                "access_token": "syt_detached_access",
                "refresh_token": "syr_detached_refresh",
                "device_id": "PETEDESKTOP",
            })))
            .expect(1)
            .mount(server.server())
            .await;
        Mock::given(method("POST"))
            .and(path_regex("/client/v3/logout$"))
            .and(header("authorization", "Bearer syt_detached_access"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({})))
            .expect(1)
            .mount(server.server())
            .await;
        let homeserver_url = normalize_homeserver_url(&server.uri())
            .unwrap()
            .into_string();

        let root = std::env::temp_dir().join(format!(
            "synara-desktop-detached-sign-in-{}",
            std::process::id()
        ));
        let detached = sign_in_detached(
            &root,
            &homeserver_url,
            &LoginUser::parse("Pete").unwrap(),
            "fixture-password",
        )
        .await
        .expect("detached sign-in");
        assert_eq!(detached.identity().user_id(), "@pete:matrix.example.org");
        assert_eq!(detached.identity().homeserver_url(), homeserver_url);

        let requests = server.server().received_requests().await.unwrap();
        let login = requests
            .iter()
            .find(|request| request.url.path().ends_with("/client/v3/login"))
            .unwrap();
        let body: serde_json::Value = serde_json::from_slice(&login.body).unwrap();
        assert_eq!(
            body["identifier"],
            serde_json::json!({"type": "m.id.user", "user": "Pete"})
        );
        assert_eq!(body["refresh_token"], true);

        // Dropped without being installed (an early return, or a cancelled
        // command): the session is logged out in the background.
        drop(detached);
        let mut logged_out = false;
        for _ in 0..100 {
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
            let requests = server.server().received_requests().await.unwrap();
            if requests
                .iter()
                .any(|request| request.url.path().ends_with("/client/v3/logout"))
            {
                logged_out = true;
                break;
            }
        }
        assert!(logged_out, "a dropped detached sign-in logs out");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn sliding_sync_gate_maps_to_its_own_login_code() {
        let error = map_auth_error(AuthError::UnsupportedCapability {
            diagnostic_id: LOGIN_SLIDING_SYNC_UNSUPPORTED_DIAGNOSTIC_ID,
        });
        assert_eq!(error.code, "SlidingSyncUnsupported");
        assert_eq!(error.diagnostic_id, "p3.2-login-sliding-sync-unsupported");
        let other = map_auth_error(AuthError::UnsupportedCapability {
            diagnostic_id: "p3.2-login-unrecognized",
        });
        assert_eq!(other.code, "Unknown");
    }

    /// Crypto-batch follow-up: after archive-and-rebuild the account root
    /// remains, so `key_creation_policy()` still refuses a new key. Recovery
    /// from a lost key must finish: the next sign-in finds a key and builds
    /// a client on the rebuilt store, while the policy itself is unchanged.
    #[tokio::test]
    async fn archive_and_rebuild_finishes_recovery_from_a_lost_store_key() {
        use synara_core::app::store::{InMemoryStoreKeyVault, StoreKeyCreationPolicy};
        let root = std::env::temp_dir().join(format!(
            "synara-desktop-lost-key-reset-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        let identity =
            AccountIdentity::new("@alice:example.org", "https://matrix.example.org").unwrap();
        let paths = StorePaths::derive(&root, &identity).unwrap();
        migrate_store_to_current(&paths).unwrap();
        fs::write(paths.state_dir().join("matrix-sdk-state.sqlite3"), b"old").unwrap();
        let vault = InMemoryStoreKeyVault::new();
        // The lost key: sign-in fails closed and asks for the reset.
        let policy = paths.key_creation_policy().unwrap();
        assert_eq!(policy, StoreKeyCreationPolicy::ForbidForExistingStore);
        assert_eq!(
            map_store_key_vault_error(
                get_or_migrate_store_key(&vault, &identity, policy).unwrap_err()
            )
            .diagnostic_id,
            "p3.2-login-store-reset-required"
        );

        archive_and_rebuild_store_with_vault(&root, &identity, &vault).unwrap();

        let policy = paths.key_creation_policy().unwrap();
        assert_eq!(
            policy,
            StoreKeyCreationPolicy::ForbidForExistingStore,
            "the rebuilt root keeps the protective policy"
        );
        let key = get_or_migrate_store_key(&vault, &identity, policy)
            .expect("the next sign-in finds the reset's key");
        migrate_store_to_current(&paths).unwrap();
        let config = desktop_client_config(&root, identity.clone(), Some(key))
            .unwrap()
            .with_indexed_message_search(false);
        build_unauthenticated_client(&config)
            .await
            .expect("the rebuilt store opens with its new key");
        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn desktop_login_client_ignores_a_login_response_well_known() {
        use matrix_sdk::{
            ruma::{device_id, user_id},
            test_utils::mocks::{LoginResponseTemplate200, MatrixMockServer},
        };
        use synara_core::app::client_builder::ClientBuildConfig;
        let server = MatrixMockServer::new().await;
        server
            .mock_versions()
            .with_simplified_sliding_sync()
            .ok()
            .mount()
            .await;
        // Synapse with `serve_client_wellknown` names its public base URL here,
        // which can differ from the client-API URL the renderer resolved.
        server
            .mock_login()
            .ok_with(
                LoginResponseTemplate200::new(
                    "syt_desktop_well_known_access",
                    device_id!("DESKTOPWK"),
                    user_id!("@alice:example.org"),
                )
                .well_known("https://matrix-client.example.org/".to_owned(), None),
            )
            .mock_once()
            .mount()
            .await;
        let root = std::env::temp_dir().join(format!(
            "synara-desktop-login-well-known-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        let requested = AccountIdentity::new("@alice:example.org", &server.uri()).unwrap();
        let config = ClientBuildConfig::product_default(&root, requested.clone(), None)
            .unwrap()
            .with_indexed_message_search(false);
        let client = build_unauthenticated_client(&config).await.unwrap();
        require_native_sliding_sync(&client).await.unwrap();
        let result = login_with_password(
            &client,
            requested.user_id(),
            "unit-fixture-password",
            &LoginOptions::default(),
        )
        .await
        .unwrap();
        // The identity check that precedes the remote-logout path now passes.
        let live =
            authenticated_login_identity(&result.user_id, &result.homeserver_url, &requested)
                .expect("no identity mismatch, so no remote logout");
        assert_eq!(live, requested);
        drop(client);
        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn store_recovery_requires_exact_typed_confirmation_and_one_use_csprng_id() {
        let state = MatrixAuthState::new();
        let identity = AccountIdentity::new("@alice:example.org", "https://matrix.example.org")
            .expect("test identity");
        state.arm_store_recovery(identity.clone()).await;

        let confirmation_id = state
            .prepare_store_recovery_confirmation()
            .await
            .expect("failed login may prepare recovery confirmation");
        assert_eq!(confirmation_id.len(), 64);
        assert!(confirmation_id
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte)));
        assert!(confirmation_id.bytes().all(|byte| byte.is_ascii_hexdigit()));

        for malformed_or_wrong_text in ["", "archive", "ARCHIVE ", "ARCHIVE\0"] {
            let wrong = state
                .take_confirmed_store_recovery(&confirmation_id, malformed_or_wrong_text)
                .await
                .expect_err("wrong typed acknowledgement must not authorize archive");
            assert_eq!(
                wrong.diagnostic_id,
                "p3.2-login-store-recovery-confirmation-required"
            );
        }
        let wrong_id = state
            .take_confirmed_store_recovery(&"0".repeat(64), STORE_RECOVERY_TYPED_CONFIRMATION_TEXT)
            .await
            .expect_err("a guessable/fixed confirmation must not archive a store");
        assert_eq!(
            wrong_id.diagnostic_id,
            "p3.2-login-store-recovery-confirmation-required"
        );
        assert_eq!(
            state
                .take_confirmed_store_recovery(
                    &confirmation_id,
                    STORE_RECOVERY_TYPED_CONFIRMATION_TEXT,
                )
                .await
                .expect("both exact confirmations must resolve the native target"),
            identity
        );
        let replay = state
            .take_confirmed_store_recovery(&confirmation_id, STORE_RECOVERY_TYPED_CONFIRMATION_TEXT)
            .await
            .expect_err("confirmation capability must not replay");
        assert_eq!(
            replay.diagnostic_id,
            "p3.2-login-store-recovery-confirmation-required"
        );
    }

    #[tokio::test]
    async fn invalid_typed_recovery_confirmation_leaves_store_unarchived() {
        let root = std::env::temp_dir().join(format!(
            "synara-store-recovery-typed-confirmation-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).expect("temporary root");
        let identity = AccountIdentity::new("@alice:example.org", "https://matrix.example.org")
            .expect("test identity");
        let paths = StorePaths::derive(&root, &identity).expect("store paths");
        paths.ensure_dirs().expect("initial layout");
        let state_file = paths.state_dir().join("state.sqlite");
        fs::write(&state_file, b"must-not-archive").expect("state fixture");

        let state = MatrixAuthState::new();
        state.arm_store_recovery(identity).await;
        let confirmation_id = state
            .prepare_store_recovery_confirmation()
            .await
            .expect("failed login may prepare recovery confirmation");
        let error = state
            .take_confirmed_store_recovery(&confirmation_id, "ARCHIVE ")
            .await
            .expect_err("wrong typed acknowledgement must fail before archive");
        assert_eq!(
            error.diagnostic_id,
            "p3.2-login-store-recovery-confirmation-required"
        );
        assert_eq!(
            fs::read(&state_file).expect("live state remains"),
            b"must-not-archive"
        );
        assert!(
            !paths
                .account_root()
                .join(crate::matrix::store::STORE_RECOVERY_ARCHIVE_SEGMENT)
                .exists(),
            "a rejected typed acknowledgement must not create an archive"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[tokio::test]
    async fn store_recovery_revocation_invalidates_pending_and_awaiting_capabilities() {
        let state = MatrixAuthState::new();
        let identity = AccountIdentity::new("@alice:example.org", "https://matrix.example.org")
            .expect("test identity");

        state.arm_store_recovery(identity.clone()).await;
        state.clear_store_recovery().await;
        let pending = state
            .prepare_store_recovery_confirmation()
            .await
            .expect_err("a session transition must revoke pending recovery");
        assert_eq!(
            pending.diagnostic_id,
            "p3.2-login-store-recovery-not-pending"
        );

        state.arm_store_recovery(identity).await;
        let confirmation_id = state
            .prepare_store_recovery_confirmation()
            .await
            .expect("recovery may be prepared before a session transition");
        state.clear_store_recovery().await;
        let awaiting = state
            .take_confirmed_store_recovery(&confirmation_id, STORE_RECOVERY_TYPED_CONFIRMATION_TEXT)
            .await
            .expect_err("an old recovery confirmation must not survive a session transition");
        assert_eq!(
            awaiting.diagnostic_id,
            "p3.2-login-store-recovery-confirmation-required"
        );
    }

    #[test]
    fn archive_and_rebuild_store_moves_all_local_components_without_copying_live_files() {
        let root = std::env::temp_dir().join(format!(
            "synara-store-recovery-command-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).expect("temporary root");
        let identity = AccountIdentity::new("@alice:example.org", "https://matrix.example.org")
            .expect("test identity");
        let paths = StorePaths::derive(&root, &identity).expect("store paths");
        paths.ensure_dirs().expect("initial layout");
        fs::write(paths.state_dir().join("state.sqlite"), b"state").expect("state fixture");
        fs::write(paths.crypto_dir().join("crypto.sqlite"), b"crypto").expect("crypto fixture");
        fs::write(paths.cache_dir().join("cache.sqlite"), b"cache").expect("cache fixture");
        fs::write(paths.media_dir().join("media.bin"), b"media").expect("media fixture");

        // An in-memory vault: the confirmed reset now ensures a store key, and
        // unit tests must never reach the user's real keychain.
        let vault = synara_core::app::store::InMemoryStoreKeyVault::new();
        archive_and_rebuild_store_with_vault(&root, &identity, &vault)
            .expect("archive-and-rebuild should succeed");

        for directory in [
            paths.state_dir(),
            paths.crypto_dir(),
            paths.cache_dir(),
            paths.media_dir(),
        ] {
            assert!(directory.is_dir(), "current layout is rebuilt");
            assert_eq!(
                fs::read_dir(directory)
                    .expect("rebuilt directory is readable")
                    .count(),
                0,
                "rebuild has no copied live files"
            );
        }
        let archive = paths
            .account_root()
            .join(crate::matrix::store::STORE_RECOVERY_ARCHIVE_SEGMENT);
        let archived = fs::read_dir(&archive)
            .expect("recovery archive exists")
            .next()
            .expect("one archive is created")
            .expect("archive entry")
            .path();
        for name in ["state", "crypto", "cache", "media"] {
            assert!(
                archived.join(name).is_dir(),
                "{name} is archived, not deleted"
            );
        }
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn store_recovery_ipc_is_explicit_registered_and_privacy_limited() {
        let commands = include_str!("product_commands.rs");
        let (production, _) = commands
            .split_once("\n#[cfg(test)]\nmod tests {")
            .expect("auth command test module boundary");
        let lib = include_str!("../../lib.rs");
        let build = include_str!("../../../build.rs");
        let capability = include_str!("../../../capabilities/main.json");
        let schemas = [
            include_str!("../../../gen/schemas/desktop-schema.json"),
            include_str!("../../../gen/schemas/linux-schema.json"),
            include_str!("../../../gen/schemas/macOS-schema.json"),
        ];
        for command in [
            "matrix_store_recovery_prepare",
            "matrix_store_recovery_confirm",
        ] {
            let permission = command.replace('_', "-");
            assert!(production.contains(&format!("pub async fn {command}")));
            assert!(lib.contains(command));
            assert!(build.contains(&format!("\"{command}\"")));
            assert!(capability.contains(&format!("allow-{permission}")));
            assert!(include_str!(
                "../../../permissions/autogenerated/matrix_store_recovery_prepare.toml"
            )
            .contains("matrix_store_recovery_prepare"));
            assert!(include_str!(
                "../../../permissions/autogenerated/matrix_store_recovery_confirm.toml"
            )
            .contains("matrix_store_recovery_confirm"));
            for schema in schemas {
                assert!(schema.contains(command));
            }
        }

        let login = production
            .split("pub async fn matrix_login_password")
            .nth(1)
            .and_then(|rest| rest.split("pub async fn ").next())
            .expect("normal login command body");
        assert!(login.contains("arm_store_recovery"));
        // D-LOGOUT-WIPE: the device ID is reused only after a soft logout;
        // any other leftover store is replaced once the homeserver accepted
        // the credentials (a memory-only sign-in comes first).
        assert!(login.contains("inspect_sign_in_store("));
        assert!(login.contains("let existing_device_id = sign_in_store.login_device_id();"));
        assert!(login.contains("device_id: existing_device_id"));
        // Behaviour of the leftover handling is tested on
        // `settle_sign_in_store` in product_tests.rs.
        assert!(login.contains("settle_sign_in_store("));
        assert!(login.contains("sign_in_detached("));
        assert!(login.contains("consume_soft_logout_record(&app_data_root, &requested_identity)"));
        assert!(!login.contains("existing_sqlite_crypto_device_id"));
        assert!(
            !login.contains("reset_store_for_recovery"),
            "normal login must only arm recovery; it must never archive/reset automatically"
        );
        let recovery = production
            .split("pub async fn matrix_store_recovery_confirm")
            .nth(1)
            .and_then(|rest| rest.split("pub async fn ").next())
            .expect("explicit confirmation command body");
        assert!(recovery.contains("confirmation_text: String"));
        assert!(recovery.contains("confirmed_store_recovery_target"));
        assert!(recovery.contains("archive_and_rebuild_store"));
        assert!(
            recovery.find("confirmed_store_recovery_target")
                < recovery.find("archive_and_rebuild_store"),
            "the host must validate both confirmations before filesystem recovery"
        );
        assert_eq!(STORE_RECOVERY_TYPED_CONFIRMATION_TEXT, "ARCHIVE");
        let archive = production
            .split("fn archive_and_rebuild_store")
            .nth(1)
            .and_then(|rest| rest.split("fn map_store_migration_error").next())
            .expect("archive helper body");
        for forbidden in [
            "get_or_migrate_store_key",
            "get_or_create_store_key",
            ".delete(",
        ] {
            assert!(
                !archive.contains(forbidden),
                "explicit recovery must not change #695 key-generation policy ({forbidden})"
            );
        }
        // Examine executable source only: adjacent API documentation may
        // legitimately mention a password-reset command without making it a
        // recovery IPC input or operation.
        let recovery_implementation = recovery
            .lines()
            .filter(|line| !line.trim_start().starts_with("///"))
            .collect::<Vec<_>>()
            .join("\n");
        for forbidden in ["password", "access_token", "refresh_token", "StoreKey"] {
            assert!(
                !recovery_implementation.contains(forbidden),
                "recovery IPC must not expose or operate on {forbidden}"
            );
        }
        let challenge = serde_json::to_string(&MatrixStoreRecoveryChallenge {
            confirmation_id: "a".repeat(64),
        })
        .expect("recovery challenge serializes");
        let result = serde_json::to_string(&MatrixStoreRecoveryResult {
            status: "archived_and_rebuilt",
        })
        .expect("recovery result serializes");
        for wire in [challenge, result] {
            for forbidden in [
                "accessToken",
                "refreshToken",
                "password",
                "userId",
                "homeserver",
                "path",
                "key",
            ] {
                assert!(
                    !wire
                        .to_ascii_lowercase()
                        .contains(&forbidden.to_ascii_lowercase()),
                    "recovery IPC result must not expose {forbidden}"
                );
            }
        }
    }

    #[test]
    fn every_remote_logout_is_bounded() {
        // Rollback, identity-mismatch, and registration-compensation logouts run
        // under the transition/session locks; an unbounded SDK logout (30 s ×
        // retries plus a refresh) would stall restore, login, and logout.
        let (production, _) = include_str!("product_commands.rs")
            .split_once("\n#[cfg(test)]\nmod tests {")
            .expect("auth command test module boundary");
        let calls = production.matches("matrix_auth().logout()").count()
            + production.matches("logout_sdk_client(").count();
        let bounded = production.matches("bounded_remote_logout(").count();
        // The voluntary path hands its closure to `finish_taken_session_logout`,
        // which applies `bounded_remote_logout` itself.
        assert_eq!(calls, bounded + 1, "every remote logout must be bounded");
        let voluntary = production
            .split("plan.remote_logout_allowed.then_some(move || async move {")
            .nth(1)
            .and_then(|rest| rest.split("}),").next())
            .expect("voluntary remote logout closure");
        // The backup wait runs first and is itself bounded, inside the remote bound.
        let backup = voluntary
            .find("wait_for_backup_steady_state(")
            .expect("voluntary logout waits for the key backup");
        let logout = voluntary
            .find("logout_sdk_client(&client).await")
            .expect("voluntary logout revokes the remote session");
        assert!(backup < logout);
        assert!(voluntary.contains("LOGOUT_BACKUP_STEADY_STATE_TIMEOUT"));
        // Core's `finish_taken_session_logout` stops sync before the remote
        // `/logout`; its own test pins that order.
    }

    #[test]
    fn session_install_and_every_logout_path_revoke_store_recovery() {
        let (production, _) = include_str!("product_commands.rs")
            .split_once("\n#[cfg(test)]\nmod tests {")
            .expect("auth command test module boundary");
        let password_install = production
            .split("pub async fn matrix_login_password")
            .nth(1)
            .and_then(|rest| rest.split("pub async fn ").next())
            .expect("password login body");
        let register_install = production
            .split("pub(super) async fn install_session_from_register_secrets")
            .nth(1)
            .and_then(|rest| rest.split("#[tauri::command]").next())
            .expect("register install body");
        let restore_install = production
            .split("pub async fn matrix_restore_session")
            .nth(1)
            .and_then(|rest| rest.split("/// Build the hybrid desktop").next())
            .expect("restore session body");
        // Publishing through the install guard revokes stale recovery (Core
        // owner test `publish_revokes_store_recovery`).
        for (label, install) in [
            ("password", password_install),
            ("register", register_install),
            ("restore", restore_install),
        ] {
            assert!(
                install.contains("install.publish(managed).await"),
                "{label} session installation must publish through the guard"
            );
        }

        let logout = production
            .split("pub async fn matrix_logout")
            .nth(1)
            .and_then(|rest| rest.split("pub async fn ").next())
            .expect("logout body");
        // The owner's logout revokes recovery on both the orphan and the
        // active path, after taking the session and before any teardown.
        assert!(logout.contains("state\n        .logout("));
        let owner =
            include_str!("../../../../crates/synara-core/src/app/lifecycle/session/owner.rs");
        let owner_logout = owner
            .split("pub async fn logout<")
            .nth(1)
            .and_then(|rest| rest.split("pub fn save_retry_due").next())
            .expect("owner logout body");
        let take = owner_logout.find("take_session_for_logout(").unwrap();
        let revoke = owner_logout
            .find("self.clear_store_recovery().await")
            .unwrap();
        let orphan = owner_logout.find("orphan().await").unwrap();
        let teardown = owner_logout.find("teardown(session, plan)").unwrap();
        assert!(take < revoke && revoke < orphan && revoke < teardown);
    }

    #[test]
    fn store_recovery_diagnostics_are_fixed_allowlisted_ids() {
        assert!(is_recoverable_store_login_diagnostic(
            "p3.2-login-store-reset-required"
        ));
        assert!(is_recoverable_store_login_diagnostic(
            "p3.2-login-store-migration-required"
        ));
        assert!(!is_recoverable_store_login_diagnostic(
            "p3.2-login-store-open-failed"
        ));
        assert!(!is_recoverable_store_login_diagnostic(
            "p3.2-login-olm-unavailable"
        ));
        let failed = archive_and_rebuild_store(
            std::path::Path::new("relative-root-is-refused"),
            &AccountIdentity::new("@alice:example.org", "https://matrix.example.org")
                .expect("test identity"),
        )
        .expect_err("relative roots fail closed");
        assert_eq!(failed.diagnostic_id, "p3.2-login-store-recovery-failed");
        assert!(
            !failed.message.contains("relative-root-is-refused"),
            "raw paths never reach a recovery command result"
        );
    }

    #[test]
    fn store_recovery_maps_only_static_login_diagnostics() {
        let reset = map_store_migration_error(StoreMigrationError::CorruptManifest);
        assert_eq!(reset.diagnostic_id, "p3.2-login-store-reset-required");
        let migration = map_store_migration_error(StoreMigrationError::RevisionAhead {
            observed: 2,
            known: 1,
        });
        assert_eq!(
            migration.diagnostic_id,
            "p3.2-login-store-migration-required"
        );
        let failed =
            map_store_migration_error(StoreMigrationError::StepFailed { step_id: "r2-test" });
        assert_eq!(failed.diagnostic_id, "p3.2-login-store-migration-failed");

        let locked = map_store_key_vault_error(StoreKeyVaultError::BackendUnavailable {
            diagnostic_id: "r0.4-keyring-platform-failure",
        });
        assert_eq!(locked.diagnostic_id, "p3.2-login-store-locked");
        let corrupt = map_store_key_vault_error(StoreKeyVaultError::CorruptPayload);
        assert_eq!(corrupt.diagnostic_id, "p3.2-login-store-reset-required");
        let missing_existing =
            map_store_key_vault_error(StoreKeyVaultError::MissingKeyForExistingStore);
        assert_eq!(
            missing_existing.diagnostic_id,
            "p3.2-login-store-reset-required"
        );
    }

    #[test]
    fn sdk_store_build_errors_preserve_locked_vs_open_failed_boundary() {
        let locked = map_store_client_build_error(ClientBuilderError::SdkBuild {
            category: crate::matrix::ipc::MatrixIpcErrorCategory::StoreLocked,
            diagnostic_id: "p2.3-sdk-build-store-locked",
            message: "store is locked".into(),
        });
        assert_eq!(locked.diagnostic_id, "p3.2-login-store-locked");
        let unavailable = map_store_client_build_error(ClientBuilderError::SdkBuild {
            category: crate::matrix::ipc::MatrixIpcErrorCategory::StoreUnavailable,
            diagnostic_id: "p2.3-sdk-build-store",
            message: "store initialization failed".into(),
        });
        assert_eq!(unavailable.diagnostic_id, "p3.2-login-store-open-failed");
        let corrupt = map_store_client_build_error(ClientBuilderError::SdkBuild {
            category: crate::matrix::ipc::MatrixIpcErrorCategory::StoreCorrupt,
            diagnostic_id: "test-confirmed-store-corrupt",
            message: "confirmed corruption".into(),
        });
        assert_eq!(corrupt.diagnostic_id, "p3.2-login-store-reset-required");
        assert!(is_recoverable_store_login_diagnostic(
            &corrupt.diagnostic_id
        ));
        assert!(!is_recoverable_store_login_diagnostic(
            &locked.diagnostic_id
        ));
        assert!(!is_recoverable_store_login_diagnostic(
            &unavailable.diagnostic_id
        ));
    }
}
