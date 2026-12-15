//! End-to-end encrypted cross-device sync for the AmphionLive bearer token.
//!
//! Stores an XChaCha20-Poly1305 padded envelope in Matrix global account data
//! (`in.synara.live_voice.token`) sealed under a 256-bit symmetric account key
//! (`in.synara.live_voice.key.v1`). The key is:
//! - Backed up in Matrix Secret Storage (SSSS) whenever Recovery is enabled,
//!   unlocked, or reset (`on_secret_store_open`),
//! - Cached locally in the SDK's encrypted SQLite state store, and
//! - Shared between the user's cross-signing-verified own devices over
//!   Olm-encrypted to-device messages (`in.synara.live_voice.key.request` /
//!   `in.synara.live_voice.key.share`).
//!
//! When a device is not yet verified and SSSS has not been unlocked, callers
//! gracefully fall back to device-local OS Keyring / iOS Keychain storage
//! (`LiveVoiceTokenSyncState::LocalOnly`) and automatically upgrade to
//! `LiveVoiceTokenSyncState::Synced` once the key becomes available.
//!
//! The homeserver never sees plaintext tokens, Developer Tools / raw account
//! data APIs block `in.synara.live_voice.token`, and the Desktop WebView never
//! receives raw token strings.

use std::cmp::Ordering;
use std::collections::HashSet;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use hmac::{Hmac, Mac};
use matrix_sdk::{
    deserialized_responses::{EncryptionInfo, VerificationState},
    encryption::secret_storage::SecretStore,
    event_handler::EventHandlerDropGuard,
    ruma::{
        events::{
            secret::request::SecretName, AnyGlobalAccountDataEventContent, AnyToDeviceEvent,
            AnyToDeviceEventContent, GlobalAccountDataEventType,
        },
        serde::{Base64, Raw},
        OwnedDeviceId,
    },
    Client,
};
use serde::{Deserialize, Serialize};
use serde_json::value::RawValue as RawJsonValue;
use sha2::Sha256;
use tokio::sync::{watch, Mutex as AsyncMutex};
use zeroize::{Zeroize, Zeroizing};

type B64 = Base64;

/// Global Matrix account-data event type storing the AEAD-encrypted bearer token envelope.
/// Listed in `SECRET_BEARING_PREFIXES` so raw account-data readers/editors never expose it.
pub const LIVE_VOICE_TOKEN_EVENT_TYPE: &str = "in.synara.live_voice.token";
pub const LIVE_VOICE_TOKEN_ENVELOPE_VERSION: u32 = 1;
pub const LIVE_VOICE_TOKEN_PAYLOAD_VERSION: u32 = 1;
pub const LIVE_VOICE_TOKEN_ALGORITHM: &str = "in.synara.live_voice.token.v1.xchacha20poly1305";

/// Matrix Secret Storage (SSSS) secret name for the 256-bit Live Voice token key.
pub const LIVE_VOICE_TOKEN_SECRET_NAME: &str = "in.synara.live_voice.key.v1";
pub const LIVE_VOICE_TOKEN_KEY_CACHE_KEY: &[u8] = b"in.synara.live_voice.key.v1";
pub const LIVE_VOICE_TOKEN_KEY_FLOOR_CACHE_KEY: &[u8] = b"in.synara.live_voice.key_floor.v1";
pub const LIVE_VOICE_TOKEN_UPDATED_AT_CACHE_KEY: &[u8] = b"in.synara.live_voice.updated_at.v1";
pub const LIVE_VOICE_TOKEN_KEY_REQUEST_EVENT_TYPE: &str = "in.synara.live_voice.key.request";
pub const LIVE_VOICE_TOKEN_KEY_SHARE_EVENT_TYPE: &str = "in.synara.live_voice.key.share";

const AAD_DOMAIN: &[u8] = b"in.synara.live_voice.token.v1";
const KEY_ID_INFO: &[u8] = b"in.synara.live_voice.token.key_id";
pub const LIVE_VOICE_TOKEN_KEY_BYTES: usize = 32;
const KEY_ID_BYTES: usize = 8;
const NONCE_BYTES: usize = 24;
const PADDING_BUCKET_BYTES: usize = 512;
const MAX_TOKEN_BYTES: usize = 4 * 1024;
const MAX_ENVELOPE_BYTES: usize = 16 * 1024;
const MAX_OUTSTANDING_REQUESTS: usize = 8;
const MAX_REQUEST_ID_BYTES: usize = 64;
const PEER_REQUEST_INTERVAL: Duration = Duration::from_secs(60);

static KEY_EPOCH: LazyLock<watch::Sender<u64>> = LazyLock::new(|| watch::channel(0).0);

fn subscribe_key_epoch() -> watch::Receiver<u64> {
    KEY_EPOCH.subscribe()
}

fn bump_key_epoch() {
    KEY_EPOCH.send_modify(|epoch| *epoch = epoch.wrapping_add(1));
}

fn secret_name() -> SecretName {
    SecretName::from(LIVE_VOICE_TOKEN_SECRET_NAME)
}

fn token_event_type() -> GlobalAccountDataEventType {
    GlobalAccountDataEventType::from(LIVE_VOICE_TOKEN_EVENT_TYPE)
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |elapsed| {
            u64::try_from(elapsed.as_millis()).unwrap_or(u64::MAX)
        })
}

/// Public sync posture reported to Desktop/iOS UI (never includes token material).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LiveVoiceTokenSyncState {
    /// No bearer token configured locally or remotely.
    None,
    /// Token is saved in device-local Keyring/Keychain only (device not yet
    /// verified and SSSS Recovery not yet unlocked).
    LocalOnly,
    /// Token is E2EE-synced via `in.synara.live_voice.token` + SSSS/verified own devices.
    Synced,
}

impl LiveVoiceTokenSyncState {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::LocalOnly => "local_only",
            Self::Synced => "synced",
        }
    }
}

/// Native-only pull outcome. Never serialized to WebView IPC!
pub enum LiveVoiceTokenPullOutcome {
    /// Decrypted bearer token ready to cache in native OS Keyring / iOS Keychain.
    Token {
        token: Zeroizing<String>,
        updated_at: u64,
    },
    /// Remote tombstone instructing this device to clear its cached token.
    Cleared { updated_at: u64 },
    /// Sync key is ready, and no remote envelope exists yet (caller may push a
    /// local fallback token to upgrade `LocalOnly` -> `Synced`).
    RemoteEmpty,
    /// Remote envelope was already applied (or is older than a newer local write);
    /// caller must leave the local keyring/keychain untouched.
    Unchanged,
    /// Device has no sync key yet (unverified and SSSS not unlocked); keep local fallback.
    NeedsKey,
    /// Remote envelope is sealed under a different key; peers were asked to share.
    UnknownKey,
    /// Remote envelope is malformed or uses a newer unsupported version; fail closed
    /// without overwriting remote state.
    Invalid,
}

/// 256-bit account key used solely for `in.synara.live_voice.token`.
#[derive(Clone)]
pub struct LiveVoiceTokenKey(Zeroizing<[u8; LIVE_VOICE_TOKEN_KEY_BYTES]>);

impl std::fmt::Debug for LiveVoiceTokenKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("LiveVoiceTokenKey(..)")
    }
}

impl PartialEq for LiveVoiceTokenKey {
    fn eq(&self, other: &Self) -> bool {
        self.key_id() == other.key_id()
    }
}

impl LiveVoiceTokenKey {
    pub fn generate() -> Self {
        let mut bytes = Zeroizing::new([0u8; LIVE_VOICE_TOKEN_KEY_BYTES]);
        getrandom::fill(bytes.as_mut()).expect("live voice token key entropy");
        Self(bytes)
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, &'static str> {
        let bytes: [u8; LIVE_VOICE_TOKEN_KEY_BYTES] = bytes
            .try_into()
            .map_err(|_| "live-voice-key-invalid-length")?;
        Ok(Self(Zeroizing::new(bytes)))
    }

    pub fn from_base64(encoded: &str) -> Result<Self, &'static str> {
        let decoded = Zeroizing::new(
            B64::parse(encoded.trim())
                .map_err(|_| "live-voice-key-invalid-encoding")?
                .into_inner(),
        );
        Self::from_bytes(&decoded)
    }

    fn as_bytes(&self) -> &[u8] {
        self.0.as_ref()
    }

    pub fn to_base64(&self) -> Zeroizing<String> {
        Zeroizing::new(B64::new(self.0.to_vec()).encode())
    }

    pub fn key_id(&self) -> String {
        let mut mac = <Hmac<Sha256> as hmac::KeyInit>::new_from_slice(self.0.as_ref())
            .expect("HMAC accepts any key length");
        mac.update(KEY_ID_INFO);
        let digest = mac.finalize().into_bytes();
        B64::new(digest[..KEY_ID_BYTES].to_vec()).encode()
    }

    fn cipher(&self) -> XChaCha20Poly1305 {
        XChaCha20Poly1305::new_from_slice(self.0.as_ref()).expect("32-byte key")
    }
}

/// Encrypted envelope stored in Matrix global account data (`in.synara.live_voice.token`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LiveVoiceTokenEnvelope {
    pub v: u32,
    pub alg: String,
    pub key_id: String,
    pub nonce: String,
    pub ciphertext: String,
}

/// Plaintext payload sealed inside [`LiveVoiceTokenEnvelope`]. Zeroized on drop.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LiveVoiceTokenPayload {
    pub v: u32,
    pub updated_at: u64,
    pub device_id: String,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub cleared: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub token: Option<String>,
}

impl std::fmt::Debug for LiveVoiceTokenPayload {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LiveVoiceTokenPayload")
            .field("v", &self.v)
            .field("updated_at", &self.updated_at)
            .field("device_id", &self.device_id)
            .field("cleared", &self.cleared)
            .field("has_token", &self.token.is_some())
            .finish()
    }
}

impl Drop for LiveVoiceTokenPayload {
    fn drop(&mut self) {
        if let Some(ref mut tok) = self.token {
            tok.zeroize();
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LiveVoiceTokenOpenError {
    UnknownKey,
    Unsupported,
    Invalid,
}

fn aad(user_id: &str) -> Vec<u8> {
    let mut aad = Vec::with_capacity(AAD_DOMAIN.len() + user_id.len() + 1);
    aad.extend_from_slice(AAD_DOMAIN);
    aad.push(0);
    aad.extend_from_slice(user_id.as_bytes());
    aad
}

fn pad(mut plaintext: Vec<u8>) -> Vec<u8> {
    let padded = plaintext.len().div_ceil(PADDING_BUCKET_BYTES).max(1) * PADDING_BUCKET_BYTES;
    plaintext.resize(padded, b' ');
    plaintext
}

/// Validate bearer token hygiene before sealing (no control chars, bounded size).
pub fn validate_bearer_token(raw: &str) -> Result<&str, &'static str> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("live-voice-token-empty");
    }
    if trimmed.len() > MAX_TOKEN_BYTES {
        return Err("live-voice-token-too-large");
    }
    if trimmed.bytes().any(|b| b < 0x20 || b == 0x7f) {
        return Err("live-voice-token-invalid-chars");
    }
    Ok(trimmed)
}

pub fn seal_token_payload(
    key: &LiveVoiceTokenKey,
    user_id: &str,
    payload: &LiveVoiceTokenPayload,
) -> Result<LiveVoiceTokenEnvelope, &'static str> {
    if let Some(ref token) = payload.token {
        validate_bearer_token(token)?;
    }
    let plaintext = Zeroizing::new(
        serde_json::to_vec(payload).map_err(|_| "live-voice-token-serialize-failed")?,
    );
    let padded = Zeroizing::new(pad(plaintext.to_vec()));
    let mut nonce = [0u8; NONCE_BYTES];
    getrandom::fill(&mut nonce).expect("live voice token nonce entropy");
    let aad = aad(user_id);
    let ciphertext = key
        .cipher()
        .encrypt(
            &XNonce::from(nonce),
            Payload {
                msg: padded.as_ref(),
                aad: &aad,
            },
        )
        .map_err(|_| "live-voice-token-seal-failed")?;
    Ok(LiveVoiceTokenEnvelope {
        v: LIVE_VOICE_TOKEN_ENVELOPE_VERSION,
        alg: LIVE_VOICE_TOKEN_ALGORITHM.to_owned(),
        key_id: key.key_id(),
        nonce: B64::new(nonce.to_vec()).encode(),
        ciphertext: B64::new(ciphertext).encode(),
    })
}

pub fn parse_token_envelope(
    raw_json: &str,
) -> Result<LiveVoiceTokenEnvelope, LiveVoiceTokenOpenError> {
    if raw_json.len() > MAX_ENVELOPE_BYTES {
        return Err(LiveVoiceTokenOpenError::Invalid);
    }
    serde_json::from_str(raw_json).map_err(|_| LiveVoiceTokenOpenError::Invalid)
}

pub fn open_token_envelope(
    key: &LiveVoiceTokenKey,
    user_id: &str,
    envelope: &LiveVoiceTokenEnvelope,
) -> Result<LiveVoiceTokenPayload, LiveVoiceTokenOpenError> {
    if envelope.v != LIVE_VOICE_TOKEN_ENVELOPE_VERSION || envelope.alg != LIVE_VOICE_TOKEN_ALGORITHM
    {
        return Err(LiveVoiceTokenOpenError::Unsupported);
    }
    if envelope.key_id != key.key_id() {
        return Err(LiveVoiceTokenOpenError::UnknownKey);
    }
    let nonce = B64::parse(&envelope.nonce)
        .map_err(|_| LiveVoiceTokenOpenError::Invalid)?
        .into_inner();
    let nonce: [u8; NONCE_BYTES] = nonce
        .try_into()
        .map_err(|_| LiveVoiceTokenOpenError::Invalid)?;
    let ciphertext = B64::parse(&envelope.ciphertext)
        .map_err(|_| LiveVoiceTokenOpenError::Invalid)?
        .into_inner();
    let aad = aad(user_id);
    let plaintext = Zeroizing::new(
        key.cipher()
            .decrypt(
                &XNonce::from(nonce),
                Payload {
                    msg: &ciphertext,
                    aad: &aad,
                },
            )
            .map_err(|_| LiveVoiceTokenOpenError::Invalid)?,
    );
    let mut payload: LiveVoiceTokenPayload =
        serde_json::from_slice(plaintext.as_ref()).map_err(|_| LiveVoiceTokenOpenError::Invalid)?;
    if payload.v != LIVE_VOICE_TOKEN_PAYLOAD_VERSION {
        return Err(LiveVoiceTokenOpenError::Unsupported);
    }
    if payload.cleared {
        if let Some(ref mut tok) = payload.token {
            tok.zeroize();
        }
        payload.token = None;
    } else if let Some(ref tok) = payload.token {
        validate_bearer_token(tok).map_err(|_| LiveVoiceTokenOpenError::Invalid)?;
    } else {
        return Err(LiveVoiceTokenOpenError::Invalid);
    }
    Ok(payload)
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct KeyRank {
    generation: u32,
    key_id: String,
}

impl KeyRank {
    fn beats(&self, other: &Self) -> bool {
        match self.generation.cmp(&other.generation) {
            Ordering::Greater => true,
            Ordering::Less => false,
            Ordering::Equal => self.key_id < other.key_id,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
struct HeldKey {
    key: LiveVoiceTokenKey,
    generation: u32,
}

impl HeldKey {
    fn rank(&self) -> KeyRank {
        KeyRank {
            generation: self.generation,
            key_id: self.key.key_id(),
        }
    }

    fn preferred(self, other: Self) -> Self {
        if other.rank().beats(&self.rank()) {
            other
        } else {
            self
        }
    }

    fn to_cache_bytes(&self) -> Zeroizing<Vec<u8>> {
        let mut bytes = Zeroizing::new(self.key.as_bytes().to_vec());
        if self.generation > 0 {
            bytes.extend_from_slice(&self.generation.to_le_bytes());
        }
        bytes
    }

    fn from_cache_bytes(bytes: &[u8]) -> Option<Self> {
        let (key, generation) = match bytes.len() {
            LIVE_VOICE_TOKEN_KEY_BYTES => (bytes, 0),
            len if len == LIVE_VOICE_TOKEN_KEY_BYTES + 4 => {
                let (key, generation) = bytes.split_at(LIVE_VOICE_TOKEN_KEY_BYTES);
                (key, u32::from_le_bytes(generation.try_into().ok()?))
            }
            _ => return None,
        };
        Some(Self {
            key: LiveVoiceTokenKey::from_bytes(key).ok()?,
            generation,
        })
    }

    fn to_secret(&self) -> Zeroizing<String> {
        let mut secret = self.key.to_base64();
        if self.generation > 0 {
            secret.push('.');
            secret.push_str(&self.generation.to_string());
        }
        secret
    }

    fn from_secret(secret: &str) -> Result<Self, &'static str> {
        let secret = secret.trim();
        let (key, generation) = match secret.split_once('.') {
            Some((key, generation)) => (
                key,
                generation
                    .parse::<u32>()
                    .map_err(|_| "live-voice-key-invalid-generation")?,
            ),
            None => (secret, 0),
        };
        Ok(Self {
            key: LiveVoiceTokenKey::from_base64(key)?,
            generation,
        })
    }
}

async fn load_held_key(client: &Client) -> Option<HeldKey> {
    let floor = load_floor(client).await;
    let bytes = Zeroizing::new(
        client
            .state_store()
            .get_custom_value(LIVE_VOICE_TOKEN_KEY_CACHE_KEY)
            .await
            .ok()??,
    );
    HeldKey::from_cache_bytes(&bytes).filter(|held| held.generation >= floor)
}

async fn store_held_key(client: &Client, held: &HeldKey) -> Result<(), &'static str> {
    let floor = load_floor(client).await;
    if held.generation < floor {
        return Err("live-voice-key-below-floor");
    }
    if load_held_key(client).await.as_ref() == Some(held) {
        return Ok(());
    }
    client
        .state_store()
        .set_custom_value_no_read(
            LIVE_VOICE_TOKEN_KEY_CACHE_KEY,
            held.to_cache_bytes().to_vec(),
        )
        .await
        .map_err(|_| "live-voice-key-cache-write-failed")?;
    bump_key_epoch();
    Ok(())
}

async fn load_persisted_updated_at(client: &Client) -> u64 {
    client
        .state_store()
        .get_custom_value(LIVE_VOICE_TOKEN_UPDATED_AT_CACHE_KEY)
        .await
        .ok()
        .flatten()
        .and_then(|bytes| Some(u64::from_le_bytes(bytes.as_slice().try_into().ok()?)))
        .unwrap_or(0)
}

async fn store_persisted_updated_at(client: &Client, updated_at: u64) {
    let current = load_persisted_updated_at(client).await;
    let next = current.max(updated_at);
    if next > current {
        let _ = client
            .state_store()
            .set_custom_value_no_read(
                LIVE_VOICE_TOKEN_UPDATED_AT_CACHE_KEY,
                next.to_le_bytes().to_vec(),
            )
            .await;
    }
}

async fn load_floor(client: &Client) -> u32 {
    client
        .state_store()
        .get_custom_value(LIVE_VOICE_TOKEN_KEY_FLOOR_CACHE_KEY)
        .await
        .ok()
        .flatten()
        .and_then(|bytes| Some(u32::from_le_bytes(bytes.as_slice().try_into().ok()?)))
        .unwrap_or(0)
}

async fn forget_cached_key(client: &Client) {
    let floor = load_floor(client).await;
    let retired = load_held_key(client)
        .await
        .map_or(floor, |held| held.generation.max(floor).saturating_add(1));
    // Scrub the account-data envelope sealed under the retired key so a leaked
    // old key cannot decrypt the bearer token after an identity reset.
    if let Ok(empty) = Raw::new(&serde_json::json!({})) {
        let _ = client
            .account()
            .set_account_data_raw(
                token_event_type(),
                empty.cast_unchecked::<AnyGlobalAccountDataEventContent>(),
            )
            .await;
    }
    let _ = client
        .state_store()
        .set_custom_value_no_read(
            LIVE_VOICE_TOKEN_KEY_FLOOR_CACHE_KEY,
            retired.to_le_bytes().to_vec(),
        )
        .await;
    let _ = client
        .state_store()
        .remove_custom_value(LIVE_VOICE_TOKEN_KEY_CACHE_KEY)
        .await;
    bump_key_epoch();
}

/// If `in.synara.live_voice.token` was sealed under `old_key` (a losing key we
/// are replacing with `new_key`), re-seal that exact payload under `new_key`.
async fn reseal_if_opened_by_old_key(
    client: &Client,
    old_key: &LiveVoiceTokenKey,
    new_key: &LiveVoiceTokenKey,
) {
    let Some(user_id) = client.user_id() else {
        return;
    };
    let raw = match client.account().account_data_raw(token_event_type()).await {
        Ok(Some(found)) => Some(found),
        _ => client
            .account()
            .fetch_account_data(token_event_type())
            .await
            .ok()
            .flatten(),
    };
    let Some(raw_event) = raw else {
        return;
    };
    let json_str = raw_event.json().get();
    let env = serde_json::from_str::<RawAccountDataEvent>(json_str)
        .ok()
        .and_then(|wrapped| parse_token_envelope(wrapped.content.get()).ok())
        .or_else(|| parse_token_envelope(json_str).ok());
    let Some(env) = env else {
        return;
    };
    let Ok(payload) = open_token_envelope(old_key, user_id.as_str(), &env) else {
        return;
    };
    let Ok(resealed) = seal_token_payload(new_key, user_id.as_str(), &payload) else {
        return;
    };
    if let Ok(raw_resealed) = Raw::new(&resealed) {
        let _ = client
            .account()
            .set_account_data_raw(
                token_event_type(),
                raw_resealed.cast_unchecked::<AnyGlobalAccountDataEventContent>(),
            )
            .await;
    }
}

async fn own_device_verified(client: &Client) -> bool {
    matches!(
        client.encryption().get_own_device().await,
        Ok(Some(device)) if device.is_verified_with_cross_signing()
    )
}

async fn create_key_if_verified(client: &Client) -> Option<HeldKey> {
    if let Some(held) = load_held_key(client).await {
        return Some(held);
    }
    if !own_device_verified(client).await {
        return None;
    }
    let held = HeldKey {
        key: LiveVoiceTokenKey::generate(),
        generation: load_floor(client).await,
    };
    store_held_key(client, &held).await.ok()?;
    Some(held)
}

async fn sync_with_secret_store(
    client: &Client,
    store: &SecretStore,
) -> Result<LiveVoiceTokenKey, &'static str> {
    let floor = load_floor(client).await;
    let read_stored = || async {
        let Some(secret) = store
            .get_secret(secret_name())
            .await
            .map_err(|_| "live-voice-key-secret-read-failed")?
        else {
            return Ok::<_, &'static str>(None);
        };
        let held = HeldKey::from_secret(&Zeroizing::new(secret))?;
        Ok((held.generation >= floor).then_some(held))
    };
    let stored = read_stored().await?;
    let cached = load_held_key(client).await;
    let mut winner = match (stored.clone(), cached.clone()) {
        (Some(stored), Some(cached)) => stored.preferred(cached),
        (Some(only), None) | (None, Some(only)) => only,
        (None, None) => HeldKey {
            key: LiveVoiceTokenKey::generate(),
            generation: floor,
        },
    };
    if stored.as_ref() != Some(&winner) {
        store
            .put_secret(secret_name(), &winner.to_secret())
            .await
            .map_err(|_| "live-voice-key-secret-write-failed")?;
        if let Some(landed) = read_stored().await? {
            winner = winner.preferred(landed);
        }
    }
    if let Some(old_cached) = cached.as_ref() {
        if old_cached != &winner {
            reseal_if_opened_by_old_key(client, &old_cached.key, &winner.key).await;
        }
    }
    store_held_key(client, &winner).await?;
    Ok(winner.key)
}

/// Called right after secret storage is enabled, unlocked, or reset.
/// Never fails recovery.
pub(crate) async fn on_secret_store_open(client: &Client, secret: &str) {
    if secret.is_empty() {
        return;
    }
    let Ok(store) = client
        .encryption()
        .secret_storage()
        .open_secret_store(secret)
        .await
    else {
        return;
    };
    let _ = sync_with_secret_store(client, &store).await;
}

/// Called on cryptographic identity reset so old keys cannot be re-adopted.
pub(crate) async fn on_identity_reset(client: &Client) {
    forget_cached_key(client).await;
}

#[allow(clippy::trivially_copy_pass_by_ref)]
fn is_zero(value: &u32) -> bool {
    *value == 0
}

#[derive(Debug, Serialize, Deserialize)]
struct KeyRequestContent {
    request_id: String,
    requesting_device_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    key_id: Option<String>,
    #[serde(default, skip_serializing_if = "is_zero")]
    generation: u32,
}

#[derive(Serialize, Deserialize)]
struct KeyShareContent {
    request_id: String,
    key: String,
    #[serde(default, skip_serializing_if = "is_zero")]
    generation: u32,
}

impl Drop for KeyShareContent {
    fn drop(&mut self) {
        self.key.zeroize();
    }
}

#[derive(Deserialize)]
struct RawToDevice<T> {
    #[serde(rename = "type")]
    event_type: String,
    content: T,
}

#[derive(Default)]
struct PeerShareState {
    outstanding: Mutex<HashSet<String>>,
    last_request: Mutex<Option<(Instant, Option<KeyRank>)>>,
    last_ask_back: Mutex<Option<(Instant, KeyRank)>>,
}

impl PeerShareState {
    fn remember(&self, request_id: &str) {
        let mut outstanding = self.outstanding.lock().unwrap_or_else(|e| e.into_inner());
        if outstanding.len() >= MAX_OUTSTANDING_REQUESTS {
            outstanding.clear();
        }
        outstanding.insert(request_id.to_owned());
    }

    fn asked(&self, request_id: &str) -> bool {
        self.outstanding
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .contains(request_id)
    }

    fn begin_request(&self, rank: Option<&KeyRank>, repeat_after: Option<Duration>) -> bool {
        let mut last = self.last_request.lock().unwrap_or_else(|e| e.into_inner());
        if let Some((at, announced)) = last.as_ref() {
            let unchanged = announced.as_ref() == rank;
            let fresh = repeat_after.is_none_or(|after| at.elapsed() < after);
            if unchanged && fresh {
                return false;
            }
        }
        *last = Some((Instant::now(), rank.cloned()));
        true
    }

    fn begin_ask_back(&self, wanted: &KeyRank, repeat_after: Duration) -> bool {
        let mut last = self.last_ask_back.lock().unwrap_or_else(|e| e.into_inner());
        if last
            .as_ref()
            .is_some_and(|(at, asked)| asked == wanted && at.elapsed() < repeat_after)
        {
            return false;
        }
        *last = Some((Instant::now(), wanted.clone()));
        true
    }

    fn forget_request(&self) {
        *self.last_request.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }
}

fn random_request_id() -> String {
    let mut bytes = [0u8; 16];
    getrandom::fill(&mut bytes).expect("live voice key request id entropy");
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

async fn verified_own_devices(client: &Client) -> Vec<matrix_sdk::encryption::identities::Device> {
    let (Some(user_id), Some(own_device)) = (client.user_id(), client.device_id()) else {
        return Vec::new();
    };
    let Ok(devices) = client.encryption().get_user_devices(user_id).await else {
        return Vec::new();
    };
    devices
        .devices()
        .filter(|device| device.device_id() != own_device)
        .filter(|device| !device.is_deleted() && device.is_cross_signed_by_owner())
        .collect()
}

async fn request_from_peers(
    client: &Client,
    state: &PeerShareState,
    repeat_after: Option<Duration>,
) {
    let Some(own_device) = client.device_id() else {
        return;
    };
    if !own_device_verified(client).await {
        return;
    }
    let rank = load_held_key(client).await.map(|held| held.rank());
    if !state.begin_request(rank.as_ref(), repeat_after) {
        return;
    }
    let devices = verified_own_devices(client).await;
    if devices.is_empty() {
        state.forget_request();
        return;
    }
    let request_id = random_request_id();
    let Ok(raw_content) = Raw::new(&KeyRequestContent {
        request_id: request_id.clone(),
        requesting_device_id: own_device.to_string(),
        key_id: rank.as_ref().map(|r| r.key_id.clone()),
        generation: rank.as_ref().map_or(0, |r| r.generation),
    }) else {
        state.forget_request();
        return;
    };
    state.remember(&request_id);
    let sent = client
        .encryption()
        .encrypt_and_send_raw_to_device(
            devices.iter().collect(),
            LIVE_VOICE_TOKEN_KEY_REQUEST_EVENT_TYPE,
            raw_content.cast_unchecked::<AnyToDeviceEventContent>(),
            matrix_sdk_crypto::CollectStrategy::AllDevices,
        )
        .await;
    if !matches!(sent, Ok(failures) if failures.len() < devices.len()) {
        state.forget_request();
    }
}

async fn verified_own_sender(
    client: &Client,
    encryption_info: Option<&EncryptionInfo>,
) -> Option<OwnedDeviceId> {
    let info = encryption_info?;
    if Some(info.sender.as_ref()) != client.user_id()
        || info.verification_state != VerificationState::Verified
    {
        return None;
    }
    let device_id = info.sender_device.clone()?;
    if Some(device_id.as_ref()) == client.device_id() {
        return None;
    }
    let device = client
        .encryption()
        .get_device(&info.sender, &device_id)
        .await
        .ok()??;
    (!device.is_deleted() && device.is_cross_signed_by_owner()).then_some(device_id)
}

enum PeerEventOutcome {
    Ignored,
    AskBackFor(KeyRank),
    Announce,
}

async fn handle_to_device(
    client: &Client,
    state: &PeerShareState,
    raw: &Raw<AnyToDeviceEvent>,
    encryption_info: Option<&EncryptionInfo>,
) -> PeerEventOutcome {
    let Ok(header) = serde_json::from_str::<RawToDevice<serde_json::Value>>(raw.json().get())
    else {
        return PeerEventOutcome::Ignored;
    };
    if header.event_type != LIVE_VOICE_TOKEN_KEY_REQUEST_EVENT_TYPE
        && header.event_type != LIVE_VOICE_TOKEN_KEY_SHARE_EVENT_TYPE
    {
        return PeerEventOutcome::Ignored;
    }
    let Some(sender_device) = verified_own_sender(client, encryption_info).await else {
        return PeerEventOutcome::Ignored;
    };
    let Some(user_id) = client.user_id() else {
        return PeerEventOutcome::Ignored;
    };

    if header.event_type == LIVE_VOICE_TOKEN_KEY_REQUEST_EVENT_TYPE {
        let Ok(request) = serde_json::from_value::<KeyRequestContent>(header.content) else {
            return PeerEventOutcome::Ignored;
        };
        if request.request_id.is_empty()
            || request.request_id.len() > MAX_REQUEST_ID_BYTES
            || request.requesting_device_id != sender_device.as_str()
        {
            return PeerEventOutcome::Ignored;
        }
        let peer_rank = request.key_id.map(|key_id| KeyRank {
            generation: request.generation,
            key_id,
        });
        let held = load_held_key(client).await;
        let floor = load_floor(client).await;
        if let Some(ref peer_rank) = peer_rank {
            if peer_rank.generation >= floor
                && held.as_ref().is_none_or(|h| peer_rank.beats(&h.rank()))
            {
                return PeerEventOutcome::AskBackFor(peer_rank.clone());
            }
        }
        let Some(held) = held else {
            return PeerEventOutcome::Ignored;
        };
        if peer_rank
            .as_ref()
            .is_some_and(|peer| !held.rank().beats(peer))
        {
            return PeerEventOutcome::Ignored;
        }
        let Ok(Some(target)) = client
            .encryption()
            .get_device(user_id, &sender_device)
            .await
        else {
            return PeerEventOutcome::Ignored;
        };
        let Ok(content) = Raw::new(&KeyShareContent {
            request_id: request.request_id,
            key: held.key.to_base64().to_string(),
            generation: held.generation,
        }) else {
            return PeerEventOutcome::Ignored;
        };
        let _ = client
            .encryption()
            .encrypt_and_send_raw_to_device(
                vec![&target],
                LIVE_VOICE_TOKEN_KEY_SHARE_EVENT_TYPE,
                content.cast_unchecked::<AnyToDeviceEventContent>(),
                matrix_sdk_crypto::CollectStrategy::AllDevices,
            )
            .await;
        return PeerEventOutcome::Ignored;
    }

    // LIVE_VOICE_TOKEN_KEY_SHARE_EVENT_TYPE
    let Ok(share) = serde_json::from_value::<KeyShareContent>(header.content) else {
        return PeerEventOutcome::Ignored;
    };
    if !state.asked(&share.request_id) {
        return PeerEventOutcome::Ignored;
    }
    let Ok(key) = LiveVoiceTokenKey::from_base64(&share.key) else {
        return PeerEventOutcome::Ignored;
    };
    let floor = load_floor(client).await;
    if share.generation < floor {
        return PeerEventOutcome::Ignored;
    }
    let incoming = HeldKey {
        key,
        generation: share.generation,
    };
    let current = load_held_key(client).await;
    let winner = match current.clone() {
        Some(existing) => existing.preferred(incoming.clone()),
        None => incoming.clone(),
    };
    if current.as_ref() != Some(&winner) {
        if let Some(ref old) = current {
            reseal_if_opened_by_old_key(client, &old.key, &winner.key).await;
        }
        let _ = store_held_key(client, &winner).await;
    }
    if winner != incoming {
        return PeerEventOutcome::Announce;
    }
    PeerEventOutcome::Ignored
}

pub type LiveVoiceTokenWakeupEmit = Arc<dyn Fn() + Send + Sync>;

struct Inner {
    client: Client,
    write_lock: AsyncMutex<()>,
    peers: PeerShareState,
    /// Last envelope written by this process until `/sync` delivers it back.
    overlay: Mutex<Option<LiveVoiceTokenEnvelope>>,
    seen_updated_at: Mutex<u64>,
}

/// Live owner for E2EE `in.synara.live_voice.token` sync.
/// Hosted inside `NativeImagePackOwner` so its lifecycle matches the Matrix session.
pub struct LiveVoiceTokenSyncOwner {
    inner: Arc<Inner>,
    _account_data: EventHandlerDropGuard,
    _to_device: EventHandlerDropGuard,
    epoch_task: Option<tokio::task::JoinHandle<()>>,
}

impl Drop for LiveVoiceTokenSyncOwner {
    fn drop(&mut self) {
        if let Some(task) = self.epoch_task.take() {
            task.abort();
        }
    }
}

#[derive(Deserialize)]
struct RawAccountDataEvent {
    content: Box<RawJsonValue>,
}

impl LiveVoiceTokenSyncOwner {
    pub fn start(
        client: &Client,
        on_change: LiveVoiceTokenWakeupEmit,
    ) -> Result<Self, &'static str> {
        client.user_id().ok_or("live-voice-token-no-user")?;
        let inner = Arc::new(Inner {
            client: client.clone(),
            write_lock: AsyncMutex::new(()),
            peers: PeerShareState::default(),
            overlay: Mutex::new(None),
            seen_updated_at: Mutex::new(0),
        });

        let account_inner = Arc::clone(&inner);
        let account_handle = client.add_event_handler(
            move |event: matrix_sdk::ruma::events::AnyGlobalAccountDataEvent| {
                let inner = Arc::clone(&account_inner);
                async move {
                    if event.event_type().to_string() == LIVE_VOICE_TOKEN_EVENT_TYPE {
                        *inner.overlay.lock().unwrap_or_else(|e| e.into_inner()) = None;
                    }
                }
            },
        );

        let device_inner = Arc::clone(&inner);
        let to_device_handle = client.add_event_handler(
            move |raw: Raw<AnyToDeviceEvent>, info: Option<EncryptionInfo>| {
                let inner = Arc::clone(&device_inner);
                async move {
                    let outcome =
                        handle_to_device(&inner.client, &inner.peers, &raw, info.as_ref()).await;
                    let repeat_after = match outcome {
                        PeerEventOutcome::AskBackFor(wanted) => inner
                            .peers
                            .begin_ask_back(&wanted, PEER_REQUEST_INTERVAL)
                            .then_some(Duration::ZERO),
                        PeerEventOutcome::Announce => Some(PEER_REQUEST_INTERVAL),
                        PeerEventOutcome::Ignored => None,
                    };
                    if let Some(repeat_after) = repeat_after {
                        request_from_peers(&inner.client, &inner.peers, Some(repeat_after)).await;
                    }
                }
            },
        );

        let mut epoch = subscribe_key_epoch();
        let epoch_task = tokio::runtime::Handle::try_current().ok().map(|handle| {
            handle.spawn(async move {
                while epoch.changed().await.is_ok() {
                    on_change();
                }
            })
        });

        Ok(Self {
            inner,
            _account_data: client.event_handler_drop_guard(account_handle),
            _to_device: client.event_handler_drop_guard(to_device_handle),
            epoch_task,
        })
    }

    /// Encrypt and upload a bearer token (or a `cleared` tombstone when `None`)
    /// to `in.synara.live_voice.token`. Falls back cleanly to `LocalOnly` if
    /// the device is unverified and SSSS has not been unlocked yet.
    pub async fn save_token(
        &self,
        token: Option<&str>,
    ) -> Result<LiveVoiceTokenSyncState, &'static str> {
        let _guard = self.inner.write_lock.lock().await;
        let user_id = self
            .inner
            .client
            .user_id()
            .ok_or("live-voice-token-no-user")?
            .as_str()
            .to_owned();
        let device_id = self
            .inner
            .client
            .device_id()
            .map(|id| id.to_string())
            .unwrap_or_else(|| "unknown".to_owned());

        let validated = match token {
            Some(raw) => Some(validate_bearer_token(raw)?.to_owned()),
            None => None,
        };

        let held = match load_held_key(&self.inner.client).await {
            Some(held) => Some(held),
            None => {
                let created = create_key_if_verified(&self.inner.client).await;
                if created.is_some() {
                    request_from_peers(
                        &self.inner.client,
                        &self.inner.peers,
                        Some(PEER_REQUEST_INTERVAL),
                    )
                    .await;
                }
                created
            }
        };

        let Some(held) = held else {
            return Ok(if validated.is_some() {
                LiveVoiceTokenSyncState::LocalOnly
            } else {
                LiveVoiceTokenSyncState::None
            });
        };

        let persisted_seen = load_persisted_updated_at(&self.inner.client).await;
        let updated_at = {
            let mut seen = self
                .inner
                .seen_updated_at
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            let base = (*seen).max(persisted_seen);
            let next = now_ms().max(base.saturating_add(1));
            *seen = next;
            next
        };

        let payload = LiveVoiceTokenPayload {
            v: LIVE_VOICE_TOKEN_PAYLOAD_VERSION,
            updated_at,
            device_id,
            cleared: validated.is_none(),
            token: validated,
        };
        let envelope = seal_token_payload(&held.key, &user_id, &payload)?;
        let raw = Raw::new(&envelope)
            .map_err(|_| "live-voice-token-encode-failed")?
            .cast_unchecked::<AnyGlobalAccountDataEventContent>();
        self.inner
            .client
            .account()
            .set_account_data_raw(token_event_type(), raw)
            .await
            .map_err(|_| "live-voice-token-upload-failed")?;
        store_persisted_updated_at(&self.inner.client, updated_at).await;
        *self.inner.overlay.lock().unwrap_or_else(|e| e.into_inner()) = Some(envelope);

        Ok(if payload.cleared {
            LiveVoiceTokenSyncState::None
        } else {
            LiveVoiceTokenSyncState::Synced
        })
    }

    /// Read and decrypt the synced `in.synara.live_voice.token` envelope if this
    /// device holds the sync key. Never exposes plaintext to JS/WebView.
    pub async fn pull_token(&self) -> Result<LiveVoiceTokenPullOutcome, &'static str> {
        let _guard = self.inner.write_lock.lock().await;
        let user_id = self
            .inner
            .client
            .user_id()
            .ok_or("live-voice-token-no-user")?
            .as_str()
            .to_owned();

        let Some(held) = load_held_key(&self.inner.client).await else {
            request_from_peers(
                &self.inner.client,
                &self.inner.peers,
                Some(PEER_REQUEST_INTERVAL),
            )
            .await;
            return Ok(LiveVoiceTokenPullOutcome::NeedsKey);
        };

        let overlay = {
            self.inner
                .overlay
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .clone()
        };
        let (envelope, is_corrupt_or_empty) = if let Some(overlay) = overlay {
            (Some(overlay), false)
        } else {
            let raw = match self
                .inner
                .client
                .account()
                .account_data_raw(token_event_type())
                .await
                .map_err(|_| "live-voice-token-read-failed")?
            {
                Some(found) => Some(found),
                None => self
                    .inner
                    .client
                    .account()
                    .fetch_account_data(token_event_type())
                    .await
                    .ok()
                    .flatten(),
            };
            match raw {
                Some(raw_event) => {
                    let json_str = raw_event.json().get();
                    let content_str = serde_json::from_str::<RawAccountDataEvent>(json_str)
                        .ok()
                        .map(|wrapped| wrapped.content.get().to_owned())
                        .unwrap_or_else(|| json_str.to_owned());
                    let trimmed = content_str.trim();
                    // Empty `{}` (for example after identity reset scrub) is treated as RemoteEmpty.
                    if trimmed == "{}" {
                        (None, false)
                    } else {
                        match parse_token_envelope(trimmed) {
                            Ok(env) => (Some(env), false),
                            Err(_) => (None, true),
                        }
                    }
                }
                None => (None, false),
            }
        };

        if is_corrupt_or_empty {
            return Ok(LiveVoiceTokenPullOutcome::Invalid);
        }
        let Some(envelope) = envelope else {
            return Ok(LiveVoiceTokenPullOutcome::RemoteEmpty);
        };

        let persisted_seen = load_persisted_updated_at(&self.inner.client).await;
        match open_token_envelope(&held.key, &user_id, &envelope) {
            Ok(mut payload) => {
                let last_seen = {
                    let seen = self
                        .inner
                        .seen_updated_at
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    (*seen).max(persisted_seen)
                };
                // Reject stale/rolled-back replays older than what this device already applied.
                if payload.updated_at < last_seen {
                    return Ok(LiveVoiceTokenPullOutcome::Unchanged);
                }
                {
                    let mut seen = self
                        .inner
                        .seen_updated_at
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    *seen = (*seen).max(payload.updated_at);
                }
                store_persisted_updated_at(&self.inner.client, payload.updated_at).await;
                if payload.cleared {
                    Ok(LiveVoiceTokenPullOutcome::Cleared {
                        updated_at: payload.updated_at,
                    })
                } else if let Some(tok) = payload.token.take() {
                    Ok(LiveVoiceTokenPullOutcome::Token {
                        token: Zeroizing::new(tok),
                        updated_at: payload.updated_at,
                    })
                } else {
                    Ok(LiveVoiceTokenPullOutcome::Invalid)
                }
            }
            Err(LiveVoiceTokenOpenError::UnknownKey) => {
                request_from_peers(
                    &self.inner.client,
                    &self.inner.peers,
                    Some(PEER_REQUEST_INTERVAL),
                )
                .await;
                Ok(LiveVoiceTokenPullOutcome::UnknownKey)
            }
            Err(LiveVoiceTokenOpenError::Unsupported | LiveVoiceTokenOpenError::Invalid) => {
                Ok(LiveVoiceTokenPullOutcome::Invalid)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn seal_and_open_round_trip_token_and_tombstone() {
        let key = LiveVoiceTokenKey::generate();
        let user_id = "@alice:example.org";
        let payload = LiveVoiceTokenPayload {
            v: LIVE_VOICE_TOKEN_PAYLOAD_VERSION,
            updated_at: 1_765_760_000_000,
            device_id: "MAC01".to_owned(),
            cleared: false,
            token: Some("amphion-secret-token-123".to_owned()),
        };

        let envelope = seal_token_payload(&key, user_id, &payload).expect("seal");
        assert_eq!(envelope.v, LIVE_VOICE_TOKEN_ENVELOPE_VERSION);
        assert_eq!(envelope.alg, LIVE_VOICE_TOKEN_ALGORITHM);
        assert_eq!(envelope.key_id, key.key_id());

        let opened = open_token_envelope(&key, user_id, &envelope).expect("open");
        assert!(!opened.cleared);
        assert_eq!(opened.token.as_deref(), Some("amphion-secret-token-123"));
        assert_eq!(opened.updated_at, 1_765_760_000_000);

        let clear_payload = LiveVoiceTokenPayload {
            v: LIVE_VOICE_TOKEN_PAYLOAD_VERSION,
            updated_at: 1_765_760_005_000,
            device_id: "MAC01".to_owned(),
            cleared: true,
            token: None,
        };
        let clear_env = seal_token_payload(&key, user_id, &clear_payload).expect("seal clear");
        let opened_clear = open_token_envelope(&key, user_id, &clear_env).expect("open clear");
        assert!(opened_clear.cleared);
        assert!(opened_clear.token.is_none());
    }

    #[test]
    fn envelope_rejects_wrong_key_wrong_user_and_tampering() {
        let key_a = LiveVoiceTokenKey::generate();
        let key_b = LiveVoiceTokenKey::generate();
        let payload = LiveVoiceTokenPayload {
            v: LIVE_VOICE_TOKEN_PAYLOAD_VERSION,
            updated_at: 100,
            device_id: "DEV1".to_owned(),
            cleared: false,
            token: Some("tok-abc".to_owned()),
        };
        let envelope = seal_token_payload(&key_a, "@alice:example.org", &payload).expect("seal");

        assert_eq!(
            open_token_envelope(&key_b, "@alice:example.org", &envelope).unwrap_err(),
            LiveVoiceTokenOpenError::UnknownKey
        );
        assert_eq!(
            open_token_envelope(&key_a, "@bob:example.org", &envelope).unwrap_err(),
            LiveVoiceTokenOpenError::Invalid
        );

        let mut tampered = envelope.clone();
        let mut bytes = B64::parse(&tampered.ciphertext).unwrap().into_inner();
        bytes[0] ^= 0xff;
        tampered.ciphertext = B64::new(bytes).encode();
        assert_eq!(
            open_token_envelope(&key_a, "@alice:example.org", &tampered).unwrap_err(),
            LiveVoiceTokenOpenError::Invalid
        );
    }

    #[test]
    fn padding_bucket_hides_exact_token_length() {
        let key = LiveVoiceTokenKey::generate();
        let short = seal_token_payload(
            &key,
            "@alice:example.org",
            &LiveVoiceTokenPayload {
                v: 1,
                updated_at: 1,
                device_id: "D1".to_owned(),
                cleared: false,
                token: Some("short".to_owned()),
            },
        )
        .unwrap();
        let medium = seal_token_payload(
            &key,
            "@alice:example.org",
            &LiveVoiceTokenPayload {
                v: 1,
                updated_at: 1,
                device_id: "D1".to_owned(),
                cleared: false,
                token: Some("m".repeat(180)),
            },
        )
        .unwrap();
        assert_eq!(short.ciphertext.len(), medium.ciphertext.len());
    }

    #[test]
    fn validates_token_hygiene_and_key_rank_order() {
        assert!(validate_bearer_token("  ").is_err());
        assert!(validate_bearer_token("abc\r\nX-Injected: 1").is_err());
        assert!(validate_bearer_token(&"x".repeat(MAX_TOKEN_BYTES + 1)).is_err());
        assert_eq!(validate_bearer_token("  good-tok  ").unwrap(), "good-tok");

        let k1 = HeldKey {
            key: LiveVoiceTokenKey::generate(),
            generation: 0,
        };
        let k2 = HeldKey {
            key: LiveVoiceTokenKey::generate(),
            generation: 1,
        };
        assert_eq!(k1.clone().preferred(k2.clone()), k2);
        assert_eq!(k2.clone().preferred(k1), k2);

        let secret = k2.to_secret();
        let parsed = HeldKey::from_secret(&secret).unwrap();
        assert_eq!(parsed, k2);
    }
}
