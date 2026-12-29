//! OAuth 2.0 / OIDC / MAS authentication engine (MSC3861).
//!
//! Owns Dynamic Client Registration metadata, non-secret `(issuer -> client_id)`
//! caching, PKCE authorization start/finish/abort on a memory-only client,
//! bounded RFC 8252 loopback callback handling for desktop, account-management
//! URL construction, and auth-kind-aware SDK logout dispatch.
//!
//! **Security invariants:**
//! - Authorization codes, PKCE verifiers, and tokens never leave Rust Core.
//! - `client_uri` (`https://synara.whylandcreative.com`) matches iOS's
//!   reverse-DNS scheme (`com.whylandcreative.synara:/oauth/callback`) for MAS
//!   `application_type: "native"` validation (RFC 8252).
//! - Loopback responses reflect zero query parameters and set a strict CSP.

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

use matrix_sdk::authentication::oauth::registration::{
    ApplicationType, ClientMetadata, Localized, OAuthGrantType,
};
use matrix_sdk::authentication::oauth::{
    ClientId, ClientRegistrationData, CsrfToken, OAuthError, OAuthSession,
};
use matrix_sdk::authentication::AuthSession;
use matrix_sdk::ruma::api::client::discovery::get_authorization_server_metadata::v1::{
    AccountManagementActionData, DeviceDeleteData, DeviceViewData,
};
use matrix_sdk::ruma::serde::Raw;
use matrix_sdk::ruma::DeviceId;
use matrix_sdk::utils::UrlOrQuery;
use matrix_sdk::Client;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::oneshot;
use url::Url;

use super::error::AuthError;
use super::http_transport::AUTH_HTTP_TIMEOUT_SECS;
use super::input::normalize_homeserver_url;
use crate::app::client_builder::{build_oauth_ephemeral_client, ClientBuilderError, TimeoutPolicy};
use crate::transport::MatrixIpcErrorCategory;

/// Public client name advertised during OAuth 2.0 Dynamic Client Registration.
pub const SYNARA_OAUTH_CLIENT_NAME: &str = "Synara";

/// Public HTTPS client URI advertised during OAuth 2.0 DCR.
///
/// Exact reverse-DNS match with iOS bundle ID `com.whylandcreative.synara`
/// (`com.whylandcreative.synara:/oauth/callback`) as required by MAS / RFC 8252.
pub const SYNARA_OAUTH_CLIENT_URI: &str = "https://synara.whylandcreative.com";

/// Private-use reverse-DNS redirect URI for iOS `ASWebAuthenticationSession`.
pub const SYNARA_IOS_OAUTH_REDIRECT_URI: &str = "com.whylandcreative.synara:/oauth/callback";

/// Registered loopback redirect URI (port-less per RFC 8252 §7.3) for desktop.
pub const SYNARA_DESKTOP_OAUTH_REGISTERED_REDIRECT_URI: &str = "http://127.0.0.1/oauth/callback";

/// Callback path served by the desktop loopback HTTP listener.
pub const SYNARA_DESKTOP_OAUTH_CALLBACK_PATH: &str = "/oauth/callback";

/// Maximum duration a browser sign-in attempt may stay pending.
pub const OAUTH_LOGIN_TIMEOUT: Duration = Duration::from_secs(300);

const REGISTRATION_CACHE_FILENAME: &str = "oauth-client-registrations.json";
const MAX_REGISTRATION_CACHE_ENTRIES: usize = 128;
const MAX_LOOPBACK_REQUEST_BYTES: usize = 16 * 1024;
const LOOPBACK_READ_TIMEOUT: Duration = Duration::from_secs(5);

const LOOPBACK_SUCCESS_HTML: &str = concat!(
    "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">",
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">",
    "<title>Synara Sign-In</title>",
    "<style>body{font-family:-apple-system,BlinkMacSystemFont,Segoe UI,sans-serif;",
    "background:#0f1117;color:#eef2f7;display:flex;align-items:center;",
    "justify-content:center;min-height:100vh;margin:0;padding:24px;}",
    ".card{max-width:420px;padding:28px 32px;border-radius:14px;",
    "background:#171b24;border:1px solid #262d3d;text-align:center;}",
    "h1{font-size:18px;margin:0 0 8px;}p{font-size:14px;color:#9aa6bc;margin:0;}</style>",
    "</head><body><div class=\"card\"><h1>Sign-in received</h1>",
    "<p>You can close this browser tab and return to Synara.</p></div></body></html>"
);

/// Active SDK authentication mechanism without exposing `matrix_sdk::authentication::AuthSession`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SessionAuthKind {
    OAuth,
    Matrix,
    None,
}

/// Inspect whether `client` currently holds an OAuth 2.0 session, a legacy
/// Matrix password/token session, or no session.
pub fn session_auth_kind(client: &Client) -> SessionAuthKind {
    match client.session() {
        Some(AuthSession::OAuth(_)) => SessionAuthKind::OAuth,
        Some(AuthSession::Matrix(_)) => SessionAuthKind::Matrix,
        _ => SessionAuthKind::None,
    }
}

/// Restore a completed OAuth 2.0 session onto a persistent SDK client using
/// Synara's default room-load settings.
pub async fn restore_oauth_session(
    client: &Client,
    oauth_session: OAuthSession,
) -> Result<(), matrix_sdk::Error> {
    client
        .oauth()
        .restore_session(
            oauth_session,
            matrix_sdk::store::RoomLoadSettings::default(),
        )
        .await
}

/// Platform redirect profile for Dynamic Client Registration.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OAuthClientPlatform {
    DesktopLoopback,
    IosCustomScheme,
}

/// Account-management portal actions supported by MAS / MSC3861.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum OAuthAccountManagementAction {
    Profile,
    DevicesList,
    DeviceView(String),
    DeviceDelete(String),
    AccountDeactivate,
}

/// An in-flight OAuth 2.0 Authorization Code login on a memory-only client.
pub struct OAuthPendingLogin {
    pub(crate) ephemeral_client: Client,
    pub homeserver_url: String,
    pub issuer: String,
    pub state: CsrfToken,
    pub redirect_uri: Url,
    pub authorize_url: Url,
}

/// Completed OAuth 2.0 exchange ready to hand off to the persistent store.
///
/// Callers must drop `ephemeral_client` once the persistent client has restored
/// `oauth_session`, or invoke [`Self::cleanup_orphan_session`] best-effort if
/// store preparation or vault sealing fails.
pub struct CompletedOAuthLogin {
    pub homeserver_url: String,
    pub oauth_session: OAuthSession,
    ephemeral_client: Client,
}

impl CompletedOAuthLogin {
    /// Best-effort revocation of the newly minted OAuth session if handoff to
    /// the persistent store fails.
    pub async fn cleanup_orphan_session(self) {
        let _ = tokio::time::timeout(
            Duration::from_secs(AUTH_HTTP_TIMEOUT_SECS),
            self.ephemeral_client.oauth().logout(),
        )
        .await;
    }

    /// Drop the memory-only client without touching the server session (after
    /// the persistent client has taken ownership of `oauth_session`).
    pub fn finish_handoff(self) {
        drop(self.ephemeral_client);
    }
}

/// Non-secret `(issuer -> client_id)` cache stored in the local app data dir.
#[derive(Debug, Clone)]
pub struct OAuthRegistrationCache {
    path: PathBuf,
}

impl OAuthRegistrationCache {
    pub fn in_root(root: &Path) -> Self {
        Self {
            path: root.join(REGISTRATION_CACHE_FILENAME),
        }
    }

    pub fn get(&self, key: &str) -> Option<ClientId> {
        let map = self.load_map();
        map.get(key)
            .map(|id| id.trim())
            .filter(|id| !id.is_empty())
            .map(|id| ClientId::new(id.to_owned()))
    }

    pub fn put(&self, key: &str, client_id: &ClientId) {
        let key = key.trim();
        let id = client_id.as_str().trim();
        if key.is_empty() || id.is_empty() {
            return;
        }
        let mut map = self.load_map();
        if !map.contains_key(key) && map.len() >= MAX_REGISTRATION_CACHE_ENTRIES {
            if let Some(first_key) = map.keys().next().cloned() {
                map.remove(&first_key);
            }
        }
        map.insert(key.to_owned(), id.to_owned());
        let _ = self.save_map(&map);
    }

    pub fn remove(&self, key: &str) {
        let mut map = self.load_map();
        if map.remove(key).is_some() {
            let _ = self.save_map(&map);
        }
    }

    fn load_map(&self) -> HashMap<String, String> {
        let Ok(bytes) = fs::read(&self.path) else {
            return HashMap::new();
        };
        serde_json::from_slice(&bytes).unwrap_or_default()
    }

    fn save_map(&self, map: &HashMap<String, String>) -> std::io::Result<()> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        let encoded = serde_json::to_vec_pretty(map)
            .map_err(|err| std::io::Error::new(std::io::ErrorKind::InvalidData, err))?;
        let tmp = self.path.with_extension("json.tmp");
        fs::write(&tmp, encoded)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
        }
        fs::rename(&tmp, &self.path)?;
        Ok(())
    }
}

/// Build Synara's RFC 7591 / MSC2966 native `ClientMetadata` for the given
/// platform redirect profile.
pub fn build_synara_client_metadata(
    platform: OAuthClientPlatform,
) -> Result<Raw<ClientMetadata>, AuthError> {
    let redirect_uri_str = match platform {
        OAuthClientPlatform::DesktopLoopback => SYNARA_DESKTOP_OAUTH_REGISTERED_REDIRECT_URI,
        OAuthClientPlatform::IosCustomScheme => SYNARA_IOS_OAUTH_REDIRECT_URI,
    };
    let redirect_uri = Url::parse(redirect_uri_str).map_err(|_| AuthError::InvalidInput {
        diagnostic_id: "oauth-invalid-redirect-uri",
        reason: "oauth redirect uri is invalid",
    })?;
    let client_uri = Url::parse(SYNARA_OAUTH_CLIENT_URI).map_err(|_| AuthError::InvalidInput {
        diagnostic_id: "oauth-invalid-client-uri",
        reason: "oauth client uri is invalid",
    })?;
    let mut metadata = ClientMetadata::new(
        ApplicationType::Native,
        vec![OAuthGrantType::AuthorizationCode {
            redirect_uris: vec![redirect_uri],
        }],
        Localized::new(client_uri, []),
    );
    metadata.client_name = Some(Localized::new(SYNARA_OAUTH_CLIENT_NAME.to_owned(), []));
    Raw::new(&metadata).map_err(|_| AuthError::SdkInvariant {
        diagnostic_id: "oauth-client-metadata-encode",
    })
}

/// Build `ClientRegistrationData` with optional cached or static `client_id`.
pub fn build_registration_data(
    platform: OAuthClientPlatform,
    homeserver_url: &Url,
    issuer_url: &Url,
    cached_or_static_client_id: Option<ClientId>,
) -> Result<ClientRegistrationData, AuthError> {
    let metadata = build_synara_client_metadata(platform)?;
    let mut data = ClientRegistrationData::new(metadata);
    if let Some(client_id) = cached_or_static_client_id {
        let mut static_map = HashMap::new();
        static_map.insert(homeserver_url.clone(), client_id.clone());
        static_map.insert(issuer_url.clone(), client_id);
        data.static_registrations = Some(static_map);
    }
    Ok(data)
}

/// Start an OAuth 2.0 Authorization Code + PKCE login against `homeserver_url`.
///
/// Uses a memory-only SDK `Client`, validates OAuth server metadata over HTTPS,
/// reuses any cached `client_id` for `(platform, issuer)` or performs Dynamic
/// Client Registration, and returns the browser authorization URL + pending
/// state.
pub async fn start_oauth_login(
    homeserver_url: &str,
    redirect_uri: Url,
    platform: OAuthClientPlatform,
    user_agent: &str,
    registration_cache_root: Option<&Path>,
    static_client_id: Option<String>,
) -> Result<OAuthPendingLogin, AuthError> {
    let normalized_hs = normalize_homeserver_url(homeserver_url)?.into_string();
    let client = build_oauth_ephemeral_client(
        &normalized_hs,
        user_agent,
        TimeoutPolicy {
            request_timeout: Duration::from_secs(AUTH_HTTP_TIMEOUT_SECS),
            retry_limit: 1,
        },
    )
    .await
    .map_err(map_builder_error)?;

    start_oauth_login_with_client(
        client,
        normalized_hs,
        redirect_uri,
        platform,
        registration_cache_root,
        static_client_id,
    )
    .await
}

async fn start_oauth_login_with_client(
    client: Client,
    normalized_hs: String,
    redirect_uri: Url,
    platform: OAuthClientPlatform,
    registration_cache_root: Option<&Path>,
    static_client_id: Option<String>,
) -> Result<OAuthPendingLogin, AuthError> {
    let server_metadata = client
        .oauth()
        .server_metadata()
        .await
        .map_err(|err| map_oauth_error(&OAuthError::from(err)))?;
    let issuer = server_metadata.issuer.to_string();
    let cache = registration_cache_root.map(OAuthRegistrationCache::in_root);
    let cache_key = format!(
        "{}:{}",
        match platform {
            OAuthClientPlatform::DesktopLoopback => "desktop",
            OAuthClientPlatform::IosCustomScheme => "ios",
        },
        issuer
    );

    let known_client_id = static_client_id
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .map(ClientId::new)
        .or_else(|| cache.as_ref().and_then(|c| c.get(&cache_key)));

    let hs_url = client.homeserver();
    let registration_data =
        build_registration_data(platform, &hs_url, &server_metadata.issuer, known_client_id)?;

    let auth_data = client
        .oauth()
        .login(redirect_uri.clone(), None, Some(registration_data), None)
        .build()
        .await
        .map_err(|err| map_oauth_error(&err))?;

    if let (Some(cache), Some(client_id)) = (cache.as_ref(), client.oauth().client_id()) {
        cache.put(&cache_key, client_id);
    }

    Ok(OAuthPendingLogin {
        ephemeral_client: client,
        homeserver_url: normalized_hs,
        issuer,
        state: auth_data.state,
        redirect_uri,
        authorize_url: auth_data.url,
    })
}

/// Complete an in-flight OAuth 2.0 login from the browser callback URL (or raw
/// query string), exchange the PKCE code, call `whoami()`, and return the
/// resulting `OAuthSession` for persistent store handoff.
pub async fn finish_oauth_login(
    pending: OAuthPendingLogin,
    callback_url_or_query: &str,
) -> Result<CompletedOAuthLogin, AuthError> {
    let trimmed = callback_url_or_query.trim();
    if trimmed.is_empty() {
        pending
            .ephemeral_client
            .oauth()
            .abort_login(&pending.state)
            .await;
        return Err(AuthError::InvalidInput {
            diagnostic_id: "oauth-callback-empty",
            reason: "oauth callback url is empty",
        });
    }

    let url_or_query = if let Ok(parsed) = Url::parse(trimmed) {
        UrlOrQuery::Url(parsed)
    } else {
        UrlOrQuery::Query(trimmed.trim_start_matches('?').to_owned())
    };

    if let Err(err) = pending
        .ephemeral_client
        .oauth()
        .finish_login(url_or_query)
        .await
    {
        pending
            .ephemeral_client
            .oauth()
            .abort_login(&pending.state)
            .await;
        return Err(map_finish_error(&err));
    }

    let Some(oauth_session) = pending.ephemeral_client.oauth().full_session() else {
        let _ = pending.ephemeral_client.oauth().logout().await;
        return Err(AuthError::SdkInvariant {
            diagnostic_id: "oauth-finish-missing-session",
        });
    };

    Ok(CompletedOAuthLogin {
        homeserver_url: pending.homeserver_url,
        oauth_session,
        ephemeral_client: pending.ephemeral_client,
    })
}

/// Cancel an in-flight OAuth 2.0 login and clean up local CSRF/PKCE state.
pub async fn abort_oauth_login(pending: OAuthPendingLogin) {
    pending
        .ephemeral_client
        .oauth()
        .abort_login(&pending.state)
        .await;
}

/// Auth-kind-aware SDK logout dispatch.
///
/// Dispatches `AuthSession::OAuth` to `client.oauth().logout()` (RFC 7009 token
/// revocation) and `AuthSession::Matrix` to `client.matrix_auth().logout()`.
pub async fn logout_sdk_client(client: &Client) -> Result<(), &'static str> {
    match client.session() {
        Some(AuthSession::OAuth(_)) => client
            .oauth()
            .logout()
            .await
            .map_err(|_| "oauth-logout-failed"),
        Some(AuthSession::Matrix(_)) | None => client
            .matrix_auth()
            .logout()
            .await
            .map(|_| ())
            .map_err(|_| "matrix-logout-failed"),
        Some(_) => client
            .matrix_auth()
            .logout()
            .await
            .map(|_| ())
            .map_err(|_| "matrix-logout-failed"),
    }
}

/// Resolve a validated HTTPS account-management URL for an OAuth session.
///
/// Returns `Ok(None)` for legacy Matrix sessions or servers that do not
/// advertise `account_management_uri`.
pub async fn account_management_url_for_client(
    client: &Client,
    action: Option<OAuthAccountManagementAction>,
) -> Option<String> {
    if !matches!(client.session(), Some(AuthSession::OAuth(_))) {
        return None;
    }
    let metadata = client.oauth().cached_server_metadata().await.ok()?;
    let url = match action {
        None => metadata.account_management_uri.clone()?,
        Some(OAuthAccountManagementAction::Profile) => {
            metadata.account_management_url_with_action(AccountManagementActionData::Profile)?
        }
        Some(OAuthAccountManagementAction::DevicesList) => {
            metadata.account_management_url_with_action(AccountManagementActionData::DevicesList)?
        }
        Some(OAuthAccountManagementAction::DeviceView(device_id)) => {
            let owned = <&DeviceId>::from(device_id.as_str()).to_owned();
            metadata.account_management_url_with_action(AccountManagementActionData::DeviceView(
                DeviceViewData::new(&owned),
            ))?
        }
        Some(OAuthAccountManagementAction::DeviceDelete(device_id)) => {
            let owned = <&DeviceId>::from(device_id.as_str()).to_owned();
            metadata.account_management_url_with_action(
                AccountManagementActionData::DeviceDelete(DeviceDeleteData::new(&owned)),
            )?
        }
        Some(OAuthAccountManagementAction::AccountDeactivate) => metadata
            .account_management_url_with_action(AccountManagementActionData::AccountDeactivate)?,
    };
    if url.scheme() != "https" {
        return None;
    }
    Some(url.to_string())
}

/// Bounded one-shot RFC 8252 §7.3 loopback HTTP callback listener for Desktop.
pub struct DesktopOAuthLoopback {
    listener: TcpListener,
    redirect_uri: Url,
}

impl DesktopOAuthLoopback {
    /// Bind an ephemeral port on `127.0.0.1:0` and construct
    /// `http://127.0.0.1:<port>/oauth/callback`.
    pub async fn bind() -> Result<Self, AuthError> {
        let listener =
            TcpListener::bind("127.0.0.1:0")
                .await
                .map_err(|_| AuthError::Connectivity {
                    diagnostic_id: "oauth-loopback-bind-failed",
                })?;
        let port = listener
            .local_addr()
            .map_err(|_| AuthError::Connectivity {
                diagnostic_id: "oauth-loopback-addr-failed",
            })?
            .port();
        let redirect_uri = Url::parse(&format!(
            "http://127.0.0.1:{port}{SYNARA_DESKTOP_OAUTH_CALLBACK_PATH}"
        ))
        .map_err(|_| AuthError::SdkInvariant {
            diagnostic_id: "oauth-loopback-uri-invalid",
        })?;
        Ok(Self {
            listener,
            redirect_uri,
        })
    }

    pub fn redirect_uri(&self) -> Url {
        self.redirect_uri.clone()
    }

    /// Wait for the single OAuth callback matching `expected_state`, or until
    /// `cancel_rx` triggers or `timeout` elapses.
    ///
    /// Ignores unrelated browser requests (e.g., `/favicon.ico`) with `404`.
    pub async fn wait_for_callback(
        self,
        expected_state: &str,
        mut cancel_rx: oneshot::Receiver<()>,
        timeout: Duration,
    ) -> Result<Url, AuthError> {
        let deadline = tokio::time::Instant::now() + timeout;
        loop {
            let accept_result = tokio::select! {
                _ = &mut cancel_rx => {
                    return Err(AuthError::AuthenticationRejected {
                        diagnostic_id: "oauth-login-cancelled",
                    });
                }
                _ = tokio::time::sleep_until(deadline) => {
                    return Err(AuthError::Connectivity {
                        diagnostic_id: "oauth-login-timeout",
                    });
                }
                accepted = self.listener.accept() => accepted,
            };

            let Ok((mut stream, _peer)) = accept_result else {
                continue;
            };

            let mut buf = vec![0_u8; MAX_LOOPBACK_REQUEST_BYTES];
            let read_len =
                match tokio::time::timeout(LOOPBACK_READ_TIMEOUT, stream.read(&mut buf)).await {
                    Ok(Ok(n)) if n > 0 => n,
                    _ => continue,
                };
            let request_text = String::from_utf8_lossy(&buf[..read_len]);
            let Some(request_line) = request_text.lines().next() else {
                let _ =
                    write_loopback_response(&mut stream, "400 Bad Request", "Bad request").await;
                continue;
            };
            let mut parts = request_line.split_whitespace();
            let method = parts.next().unwrap_or_default();
            let target = parts.next().unwrap_or_default();

            if method != "GET" {
                let _ = write_loopback_response(
                    &mut stream,
                    "405 Method Not Allowed",
                    "Method not allowed",
                )
                .await;
                continue;
            }

            let candidate_url = match self.redirect_uri.join(target) {
                Ok(url) => url,
                Err(_) => {
                    let _ = write_loopback_response(&mut stream, "400 Bad Request", "Bad request")
                        .await;
                    continue;
                }
            };

            if candidate_url.path() != SYNARA_DESKTOP_OAUTH_CALLBACK_PATH {
                let _ = write_loopback_response(&mut stream, "404 Not Found", "Not found").await;
                continue;
            }

            let state_matches = candidate_url
                .query_pairs()
                .any(|(k, v)| k == "state" && v == expected_state);
            if !state_matches {
                let _ = write_loopback_response(
                    &mut stream,
                    "400 Bad Request",
                    "Invalid or expired sign-in request.",
                )
                .await;
                continue;
            }

            let _ = write_loopback_html_response(&mut stream, LOOPBACK_SUCCESS_HTML).await;
            return Ok(candidate_url);
        }
    }
}

async fn write_loopback_html_response(
    stream: &mut tokio::net::TcpStream,
    html: &str,
) -> std::io::Result<()> {
    let response = format!(
        "HTTP/1.1 200 OK\r\n\
         Content-Type: text/html; charset=utf-8\r\n\
         Content-Length: {}\r\n\
         Cache-Control: no-store\r\n\
         Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n\
         X-Content-Type-Options: nosniff\r\n\
         Connection: close\r\n\r\n{}",
        html.len(),
        html
    );
    stream.write_all(response.as_bytes()).await?;
    stream.shutdown().await
}

async fn write_loopback_response(
    stream: &mut tokio::net::TcpStream,
    status: &str,
    body: &str,
) -> std::io::Result<()> {
    let response = format!(
        "HTTP/1.1 {status}\r\n\
         Content-Type: text/plain; charset=utf-8\r\n\
         Content-Length: {}\r\n\
         Cache-Control: no-store\r\n\
         Content-Security-Policy: default-src 'none'\r\n\
         X-Content-Type-Options: nosniff\r\n\
         Connection: close\r\n\r\n{}",
        body.len(),
        body
    );
    stream.write_all(response.as_bytes()).await?;
    stream.shutdown().await
}

fn map_builder_error(error: ClientBuilderError) -> AuthError {
    match error.to_factory_error().category {
        MatrixIpcErrorCategory::Connectivity => AuthError::Connectivity {
            diagnostic_id: "oauth-client-connectivity",
        },
        _ => AuthError::HomeserverUnavailable {
            diagnostic_id: "oauth-client-unavailable",
        },
    }
}

fn map_oauth_error(error: &OAuthError) -> AuthError {
    match error {
        OAuthError::Discovery(_) => AuthError::UnsupportedCapability {
            diagnostic_id: "oauth-not-supported",
        },
        OAuthError::ClientRegistration(_) => AuthError::UnsupportedCapability {
            diagnostic_id: "oauth-registration-failed",
        },
        OAuthError::AuthorizationCode(_) => AuthError::AuthenticationRejected {
            diagnostic_id: "oauth-authorization-rejected",
        },
        _ => AuthError::HomeserverUnavailable {
            diagnostic_id: "oauth-request-failed",
        },
    }
}

fn map_finish_error(error: &matrix_sdk::Error) -> AuthError {
    match error {
        matrix_sdk::Error::OAuth(oauth_err) => map_oauth_error(oauth_err),
        matrix_sdk::Error::Http(_) => AuthError::Connectivity {
            diagnostic_id: "oauth-finish-connectivity",
        },
        _ => AuthError::AuthenticationRejected {
            diagnostic_id: "oauth-finish-failed",
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn synara_client_metadata_matches_mas_native_reverse_dns_contract() {
        let ios_raw = build_synara_client_metadata(OAuthClientPlatform::IosCustomScheme).unwrap();
        let ios_json: serde_json::Value = serde_json::from_str(ios_raw.json().get()).unwrap();
        assert_eq!(ios_json["application_type"], "native");
        assert_eq!(ios_json["client_name"], "Synara");
        assert_eq!(
            ios_json["client_uri"],
            "https://synara.whylandcreative.com/"
        );
        assert_eq!(ios_json["token_endpoint_auth_method"], "none");
        assert_eq!(
            ios_json["redirect_uris"],
            serde_json::json!(["com.whylandcreative.synara:/oauth/callback"])
        );

        let desktop_raw =
            build_synara_client_metadata(OAuthClientPlatform::DesktopLoopback).unwrap();
        let desktop_json: serde_json::Value =
            serde_json::from_str(desktop_raw.json().get()).unwrap();
        assert_eq!(desktop_json["application_type"], "native");
        assert_eq!(
            desktop_json["client_uri"],
            "https://synara.whylandcreative.com/"
        );
        assert_eq!(
            desktop_json["redirect_uris"],
            serde_json::json!(["http://127.0.0.1/oauth/callback"])
        );
    }

    #[test]
    fn registration_cache_persists_and_removes_client_ids() {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = std::env::temp_dir().join(format!("synara-oauth-cache-{nanos}"));
        let cache = OAuthRegistrationCache::in_root(&root);
        let key = "desktop:https://auth.example.org/";
        assert!(cache.get(key).is_none());

        cache.put(key, &ClientId::new("client_123".to_owned()));
        assert_eq!(cache.get(key).unwrap().as_str(), "client_123");

        cache.remove(key);
        assert!(cache.get(key).is_none());
        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn loopback_ignores_wrong_path_and_wrong_state_then_accepts_matching_callback() {
        let loopback = DesktopOAuthLoopback::bind().await.unwrap();
        let redirect_uri = loopback.redirect_uri();
        let (_cancel_tx, cancel_rx) = oneshot::channel();
        let expected_state = "csrf_state_expected_123";

        let wait_task = tokio::spawn(async move {
            loopback
                .wait_for_callback(expected_state, cancel_rx, Duration::from_secs(5))
                .await
        });

        let http = reqwest::Client::new();

        // 1. Unrelated path returns 404 and does not terminate listener.
        let favicon = http
            .get(redirect_uri.join("/favicon.ico").unwrap())
            .send()
            .await
            .unwrap();
        assert_eq!(favicon.status(), 404);

        // 2. Wrong CSRF state returns 400 and does not terminate listener.
        let bad_state = http
            .get(format!("{redirect_uri}?code=evil&state=wrong_state"))
            .send()
            .await
            .unwrap();
        assert_eq!(bad_state.status(), 400);

        // 3. Matching state returns static 200 HTML with strict CSP and zero query reflection.
        let secret_code = "secret_auth_code_999";
        let ok_resp = http
            .get(format!(
                "{redirect_uri}?code={secret_code}&state={expected_state}"
            ))
            .send()
            .await
            .unwrap();
        assert_eq!(ok_resp.status(), 200);
        assert!(ok_resp
            .headers()
            .get("content-security-policy")
            .unwrap()
            .to_str()
            .unwrap()
            .contains("default-src 'none'"));
        let body = ok_resp.text().await.unwrap();
        assert!(!body.contains(secret_code));
        assert!(!body.contains(expected_state));

        let received = wait_task.await.unwrap().unwrap();
        assert_eq!(received.path(), SYNARA_DESKTOP_OAUTH_CALLBACK_PATH);
        assert!(received
            .query_pairs()
            .any(|(k, v)| k == "code" && v == secret_code));
    }

    #[tokio::test]
    async fn loopback_cancels_promptly() {
        let loopback = DesktopOAuthLoopback::bind().await.unwrap();
        let (cancel_tx, cancel_rx) = oneshot::channel();
        let _ = cancel_tx.send(());
        let err = loopback
            .wait_for_callback("state_abc", cancel_rx, Duration::from_secs(30))
            .await
            .unwrap_err();
        assert!(matches!(
            err,
            AuthError::AuthenticationRejected {
                diagnostic_id: "oauth-login-cancelled"
            }
        ));
    }
}
