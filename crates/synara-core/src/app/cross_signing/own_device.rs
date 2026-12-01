//! Own-device signature repair.
//!
//! A device is verified once the account's self-signing key has signed it.
//! The SDK signs the own device itself only in the recovery path
//! (`SecretStore::import_secrets`). A device that received the private
//! cross-signing keys another way (secret sharing after an emoji comparison,
//! or an import whose signature upload failed) holds the self-signing key and
//! stays unverified for good: nothing signs it, and comparing codes again
//! changes nothing when the other device's signature never arrives.
//!
//! The repair does what the recovery path does: with the whole private
//! identity present and the own identity verified, sign the own device with
//! the local self-signing key, upload the signature and refresh the own keys.
//! Holding that key is the authority to sign devices, so no trust is added
//! that the device did not already have.
//!
//! A homeserver can also hold a signature on this device, under the account's
//! current self-signing key, that does not verify. Synapse never validates
//! such a signature and silently refuses to store a replacement from the same
//! key, so no client can repair it: signing again changes nothing. When the
//! current self-signing key ID is known and the device carries a signature
//! under exactly it, the repair reports `StaleSignature` and stops; the
//! user-side fix is a new session (sign out and in again). Without the key
//! ID an old key's signature looks the same, so the repair reports an
//! ordinary, retryable failure instead: advice that leads to signing out
//! (and losing local keys) needs the exact rule.

use std::collections::BTreeSet;
use std::time::Duration;

use matrix_sdk::{
    encryption::identities::Device,
    ruma::{OwnedDeviceKeyId, UserId},
    Client,
};

/// Bound for each own-user `/keys/query`, as in `query_own_identity`.
const OWN_KEYS_QUERY_TIMEOUT: Duration = Duration::from_secs(8);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OwnDeviceSignatureRepair {
    /// The local store already holds the self-signing signature.
    AlreadySigned,
    /// This device cannot sign itself: the private identity is incomplete or
    /// the own identity is missing or unverified. Local checks only.
    NotEligible,
    /// The homeserver already had the signature; the local view was stale.
    Refreshed,
    /// The device signed itself and the signature is in the local store.
    Signed,
    /// The device signed itself and uploaded the signature, but the
    /// homeserver still returns a signature on it under the account's current
    /// self-signing key ID that does not verify (see
    /// `device_has_stale_signature`; only claimed with the key ID known).
    /// Signing again cannot help, so this is settled, with an issue to show.
    StaleSignature,
    /// A request failed or the signature did not come back. Retryable.
    Failed(&'static str),
}

impl OwnDeviceSignatureRepair {
    /// The verified state or its explanation changed, so status readers
    /// should refresh.
    pub fn changed(self) -> bool {
        matches!(self, Self::Refreshed | Self::Signed | Self::StaleSignature)
    }

    /// Nothing is left for a later attempt to do.
    pub fn settled(self) -> bool {
        matches!(
            self,
            Self::AlreadySigned | Self::Refreshed | Self::Signed | Self::StaleSignature
        )
    }
}

/// Key IDs under which `owner` signed this device's keys, other than the
/// device's own key (`ed25519:<device id>`). On a device of the account these
/// are self-signing key signatures, current or old, valid or not.
pub fn owner_signer_key_ids(device: &Device, owner: &UserId) -> BTreeSet<OwnedDeviceKeyId> {
    device
        .signatures()
        .get(owner)
        .map(|signatures| {
            signatures
                .keys()
                .filter(|key_id| key_id.key_name() != device.device_id())
                .cloned()
                .collect()
        })
        .unwrap_or_default()
}

/// The account's current self-signing key ID, as far as the SDK's verified
/// device state shows it.
///
/// matrix-sdk 0.19.1 does not expose the own identity's self-signing key
/// (`UserIdentity` offers only `master_key()`), so it is deduced: a device the
/// SDK reports cross-signed by its owner carries a signature that verified
/// under the current self-signing key ID, so that ID is in every such
/// device's signer set. `sources` are those sets. The ID is known only when
/// the sets agree on exactly one key; an old key that every source also
/// carries makes it ambiguous, and ambiguity answers `None` (no claim).
///
/// The repair cannot learn the ID from its own signing either: matrix-sdk's
/// `Device::verify()` builds the signature upload inside the crypto crate
/// (`PrivateCrossSigningIdentity::sign_device`) and sends it itself,
/// returning `()`; the request is never exposed outside `olm_machine`.
pub fn current_self_signing_key_id<'a>(
    sources: impl IntoIterator<Item = &'a BTreeSet<OwnedDeviceKeyId>>,
) -> Option<OwnedDeviceKeyId> {
    let mut sources = sources.into_iter();
    let mut common = sources.next()?.clone();
    for signers in sources {
        common.retain(|key_id| signers.contains(key_id));
    }
    let mut common = common.into_iter();
    match (common.next(), common.next()) {
        (Some(key_id), None) => Some(key_id),
        _ => None,
    }
}

/// A stale signature: the homeserver holds a signature on the device under
/// the account's current self-signing key ID, yet the SDK does not find the
/// device cross-signed by its owner, so the signature does not verify.
///
/// Claimed only with the current key ID known (`current_self_signing_key_id`):
/// without it an old key's signature cannot be told from the current one's,
/// and the advice that follows (sign out) would rest on a guess.
pub fn device_has_stale_signature(
    signers: &BTreeSet<OwnedDeviceKeyId>,
    cross_signed_by_owner: bool,
    current_key_id: Option<&OwnedDeviceKeyId>,
) -> bool {
    !cross_signed_by_owner && current_key_id.is_some_and(|key_id| signers.contains(key_id))
}

/// Whether the own device, which the repair just signed without getting the
/// signature back, carries a stale signature. Local reads only.
async fn own_device_signature_is_stale(
    client: &Client,
    own: &Device,
) -> Result<bool, &'static str> {
    let user_id = client
        .user_id()
        .ok_or("v-crypto.2-cross-signing-user-missing")?;
    let devices = client
        .encryption()
        .get_user_devices(user_id)
        .await
        .map_err(|_| "v-crypto.2-own-device-repair-device-unavailable")?;
    let others = devices
        .devices()
        .filter(|device| device.device_id() != own.device_id() && device.is_cross_signed_by_owner())
        .map(|device| owner_signer_key_ids(&device, user_id))
        .collect::<Vec<_>>();
    let current_key_id = current_self_signing_key_id(&others);
    Ok(device_has_stale_signature(
        &owner_signer_key_ids(own, user_id),
        own.is_cross_signed_by_owner(),
        current_key_id.as_ref(),
    ))
}

async fn own_device_is_signed(client: &Client) -> Result<bool, &'static str> {
    let device = client
        .encryption()
        .get_own_device()
        .await
        .map_err(|_| "v-crypto.2-own-device-repair-device-unavailable")?;
    Ok(device.is_some_and(|device| device.is_cross_signed_by_owner()))
}

/// One own-user `/keys/query`. The SDK stores the returned device keys and
/// recomputes its verification state from them.
async fn refresh_own_keys(client: &Client) -> Result<(), &'static str> {
    let user_id = client
        .user_id()
        .ok_or("v-crypto.2-cross-signing-user-missing")?;
    match tokio::time::timeout(
        OWN_KEYS_QUERY_TIMEOUT,
        client.encryption().request_user_identity(user_id),
    )
    .await
    {
        Ok(Ok(_)) => Ok(()),
        Ok(Err(_)) => Err("v-crypto.2-own-device-repair-keys-query-failed"),
        Err(_) => Err("v-crypto.2-own-device-repair-keys-query-timeout"),
    }
}

pub async fn repair_own_device_signature(client: &Client) -> OwnDeviceSignatureRepair {
    match repair(client).await {
        Ok(outcome) => outcome,
        Err(diagnostic) => OwnDeviceSignatureRepair::Failed(diagnostic),
    }
}

async fn repair(client: &Client) -> Result<OwnDeviceSignatureRepair, &'static str> {
    if own_device_is_signed(client).await? {
        return Ok(OwnDeviceSignatureRepair::AlreadySigned);
    }
    let encryption = client.encryption();
    let holds_private_identity = encryption
        .cross_signing_status()
        .await
        .is_some_and(|status| status.is_complete());
    if !holds_private_identity {
        return Ok(OwnDeviceSignatureRepair::NotEligible);
    }
    let user_id = client
        .user_id()
        .ok_or("v-crypto.2-cross-signing-user-missing")?;
    // Verified here means the local private master key matches the published
    // identity, so the local self-signing key is the account's current one.
    let identity_verified = encryption
        .get_user_identity(user_id)
        .await
        .map_err(|_| "v-crypto.2-cross-signing-identity-query-failed")?
        .is_some_and(|identity| identity.is_verified());
    if !identity_verified {
        return Ok(OwnDeviceSignatureRepair::NotEligible);
    }

    // Another device may have signed this one already.
    refresh_own_keys(client).await?;
    if own_device_is_signed(client).await? {
        return Ok(OwnDeviceSignatureRepair::Refreshed);
    }

    let device = encryption
        .get_own_device()
        .await
        .map_err(|_| "v-crypto.2-own-device-repair-device-unavailable")?
        .ok_or("v-crypto.2-own-device-repair-device-unavailable")?;
    device
        .verify()
        .await
        .map_err(|_| "v-crypto.2-own-device-repair-sign-failed")?;
    // The signature is attached to the stored device by the next key query.
    refresh_own_keys(client).await?;
    if own_device_is_signed(client).await? {
        return Ok(OwnDeviceSignatureRepair::Signed);
    }
    let own = encryption
        .get_own_device()
        .await
        .map_err(|_| "v-crypto.2-own-device-repair-device-unavailable")?
        .ok_or("v-crypto.2-own-device-repair-device-unavailable")?;
    if own_device_signature_is_stale(client, &own).await? {
        // The homeserver kept a signature from our own key that does not
        // verify and dropped the new one. Uploading again changes nothing.
        Ok(OwnDeviceSignatureRepair::StaleSignature)
    } else {
        Err("v-crypto.2-own-device-repair-signature-not-returned")
    }
}

/// Retry policy for one session: stop once the device is signed, and stop
/// after a few failed requests so a broken homeserver is not hammered on
/// every security wakeup. Ineligible attempts are local and free.
#[derive(Debug, Default)]
pub struct OwnDeviceRepairAttempts {
    settled: bool,
    failures: u8,
}

impl OwnDeviceRepairAttempts {
    const MAX_FAILURES: u8 = 3;

    pub fn should_attempt(&self) -> bool {
        !self.settled && self.failures < Self::MAX_FAILURES
    }

    /// How long to wait before retrying after `outcome`, already recorded:
    /// 30 s, then 2 min. `None` when no timed retry is due.
    pub fn retry_delay(&self, outcome: OwnDeviceSignatureRepair) -> Option<Duration> {
        if !matches!(outcome, OwnDeviceSignatureRepair::Failed(_)) || !self.should_attempt() {
            return None;
        }
        Some(Duration::from_secs(if self.failures <= 1 {
            30
        } else {
            120
        }))
    }

    pub fn record(&mut self, outcome: OwnDeviceSignatureRepair) {
        if outcome.settled() {
            self.settled = true;
        } else if matches!(outcome, OwnDeviceSignatureRepair::Failed(_)) {
            self.failures += 1;
        }
    }
}

#[cfg(test)]
mod tests {
    use matrix_sdk::{
        encryption::VerificationState,
        ruma::{device_id, user_id},
    };

    use super::super::setup_tests::{alice, keys_server, PASSWORD};
    use super::super::{bootstrap_after_login, status, NativeCrossSigningReadiness};
    use super::*;

    #[test]
    fn attempts_stop_when_signed_or_after_three_failures() {
        let mut attempts = OwnDeviceRepairAttempts::default();
        attempts.record(OwnDeviceSignatureRepair::NotEligible);
        attempts.record(OwnDeviceSignatureRepair::NotEligible);
        assert!(attempts.should_attempt(), "ineligible attempts are free");
        for _ in 0..3 {
            assert!(attempts.should_attempt());
            attempts.record(OwnDeviceSignatureRepair::Failed("x"));
        }
        assert!(!attempts.should_attempt());
        assert_eq!(
            attempts.retry_delay(OwnDeviceSignatureRepair::Failed("x")),
            None
        );

        let mut attempts = OwnDeviceRepairAttempts::default();
        assert_eq!(
            attempts.retry_delay(OwnDeviceSignatureRepair::NotEligible),
            None
        );
        attempts.record(OwnDeviceSignatureRepair::Failed("x"));
        assert_eq!(
            attempts.retry_delay(OwnDeviceSignatureRepair::Failed("x")),
            Some(Duration::from_secs(30))
        );
        attempts.record(OwnDeviceSignatureRepair::Failed("x"));
        assert_eq!(
            attempts.retry_delay(OwnDeviceSignatureRepair::Failed("x")),
            Some(Duration::from_secs(120))
        );

        let mut attempts = OwnDeviceRepairAttempts::default();
        attempts.record(OwnDeviceSignatureRepair::Signed);
        assert!(!attempts.should_attempt());
    }

    #[test]
    fn a_stale_signature_settles_the_repair_for_the_session() {
        let mut attempts = OwnDeviceRepairAttempts::default();
        attempts.record(OwnDeviceSignatureRepair::Failed("x"));
        attempts.record(OwnDeviceSignatureRepair::StaleSignature);
        assert!(
            !attempts.should_attempt(),
            "no further sign-and-upload attempts this session"
        );
        assert_eq!(
            attempts.retry_delay(OwnDeviceSignatureRepair::StaleSignature),
            None
        );
        assert!(OwnDeviceSignatureRepair::StaleSignature.changed());
    }

    fn key_ids(ids: &[&str]) -> BTreeSet<OwnedDeviceKeyId> {
        ids.iter()
            .map(|id| OwnedDeviceKeyId::try_from(*id).unwrap())
            .collect()
    }

    #[test]
    fn current_key_is_deduced_only_when_the_signed_devices_agree_on_one() {
        let current = key_ids(&["ed25519:CURRENT"]);
        let current_and_old = key_ids(&["ed25519:CURRENT", "ed25519:OLD"]);
        assert_eq!(current_self_signing_key_id([] as [&BTreeSet<_>; 0]), None);
        assert_eq!(
            current_self_signing_key_id([&current, &current_and_old]),
            key_ids(&["ed25519:CURRENT"]).into_iter().next()
        );
        assert_eq!(
            current_self_signing_key_id([&current_and_old]),
            None,
            "an old key on every source makes the deduction ambiguous"
        );

        let key = key_ids(&["ed25519:CURRENT"]).into_iter().next();
        let unsigned = BTreeSet::new();
        let old_only = key_ids(&["ed25519:OLD"]);
        assert!(device_has_stale_signature(&current, false, key.as_ref()));
        assert!(!device_has_stale_signature(&current, true, key.as_ref()));
        assert!(!device_has_stale_signature(&old_only, false, key.as_ref()));
        assert!(!device_has_stale_signature(&unsigned, false, key.as_ref()));
        // Without the key ID there is no claim, whatever the device carries.
        assert!(!device_has_stale_signature(&current, false, None));
        assert!(!device_has_stale_signature(&old_only, false, None));
        assert!(!device_has_stale_signature(&unsigned, false, None));
    }

    /// What the homeserver in the incident held: a signature on the device
    /// under `key_id` that does not verify. The mock merges it into the
    /// stored device keys, which every later `/keys/query` returns.
    async fn add_bogus_signature(
        client: &Client,
        device: &matrix_sdk::ruma::DeviceId,
        key_id: &str,
    ) {
        use matrix_sdk::ruma::{
            api::client::keys::upload_signatures::v3::{Request, SignedKeys},
            serde::Raw,
        };
        let user = client.user_id().unwrap().to_owned();
        let stored = client
            .encryption()
            .get_device(&user, device)
            .await
            .unwrap()
            .expect("the device is known");
        let mut keys = serde_json::to_value(stored.as_device_keys()).unwrap();
        // A well-formed Ed25519 signature that does not verify under `key_id`.
        let bogus = keys["signatures"][user.as_str()][format!("ed25519:{device}")].clone();
        keys["signatures"] = serde_json::json!({ user.as_str(): { key_id: bogus } });
        let mut signed = SignedKeys::new();
        signed.add_device_keys(
            device.to_owned(),
            Raw::from_json(serde_json::value::to_raw_value(&keys).unwrap()),
        );
        client
            .send(Request::new([(user, signed)].into()))
            .await
            .unwrap();
    }

    /// Synapse after the bogus signature landed: it stores no replacement
    /// from the same key, and says nothing about it.
    async fn refuse_signature_uploads(server: &matrix_sdk::test_utils::mocks::MatrixMockServer) {
        use wiremock::{
            matchers::{method, path_regex},
            Mock, ResponseTemplate,
        };
        Mock::given(method("POST"))
            .and(path_regex(r"^/_matrix/client/.*/keys/signatures/upload$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "failures": {}
            })))
            .with_priority(1)
            .mount(server.server())
            .await;
    }

    /// Uploads whose body does not name `allowed` (a key ID the test adds on
    /// purpose).
    struct SignaturesWithout(String);

    impl wiremock::Match for SignaturesWithout {
        fn matches(&self, request: &wiremock::Request) -> bool {
            !String::from_utf8_lossy(&request.body).contains(&self.0)
        }
    }

    /// A homeserver that drops every signature upload, from the start,
    /// except the ones naming `allowed`: no device of the account ever gets a
    /// self-signing signature that verifies.
    async fn drop_signature_uploads_except(
        server: &matrix_sdk::test_utils::mocks::MatrixMockServer,
        allowed: &str,
    ) {
        use wiremock::{
            matchers::{method, path_regex},
            Mock, ResponseTemplate,
        };
        Mock::given(method("POST"))
            .and(path_regex(r"^/_matrix/client/.*/keys/signatures/upload$"))
            .and(SignaturesWithout(allowed.to_owned()))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "failures": {}
            })))
            .with_priority(1)
            .mount(server.server())
            .await;
    }

    /// Starts an owner on `client` and waits for its first repair outcome.
    async fn owner_after_repair(
        client: &Client,
    ) -> (
        crate::app::devices::NativeDeviceOwner,
        crate::app::devices::NativeDeviceSnapshot,
    ) {
        let owner =
            crate::app::devices::NativeDeviceOwner::start(client, std::sync::Arc::new(|_| {}), 1)
                .await
                .unwrap();
        let snapshot = tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                // Outcome first: a snapshot taken before it is recorded
                // would not carry the detail the outcome produces.
                if owner.last_own_device_repair().is_some() {
                    return owner.snapshot().await.unwrap();
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("the owner's repair runs");
        (owner, snapshot)
    }

    async fn serve_device_list(
        server: &matrix_sdk::test_utils::mocks::MatrixMockServer,
        devices: &[&str],
    ) {
        use wiremock::{
            matchers::{method, path_regex},
            Mock, ResponseTemplate,
        };
        let devices = devices
            .iter()
            .map(|device_id| serde_json::json!({ "device_id": device_id }))
            .collect::<Vec<_>>();
        Mock::given(method("GET"))
            .and(path_regex(r"^/_matrix/client/.*/devices$"))
            .respond_with(
                ResponseTemplate::new(200).set_body_json(serde_json::json!({ "devices": devices })),
            )
            .mount(server.server())
            .await;
    }

    async fn signature_uploads(server: &matrix_sdk::test_utils::mocks::MatrixMockServer) -> usize {
        server
            .server()
            .received_requests()
            .await
            .unwrap()
            .iter()
            .filter(|request| request.url.path().ends_with("/keys/signatures/upload"))
            .count()
    }

    /// The first device's identity and the current self-signing key ID, read
    /// from its own cross-signed device.
    async fn first_device_with_identity(
        server: &matrix_sdk::test_utils::mocks::MatrixMockServer,
    ) -> (Client, String) {
        let user = user_id!("@alice:example.org");
        let first = alice(server, device_id!("FIRSTDEVICE")).await;
        bootstrap_after_login(&first, PASSWORD).await;
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        let own = first.encryption().get_own_device().await.unwrap().unwrap();
        assert!(own.is_cross_signed_by_owner());
        let current = owner_signer_key_ids(&own, user);
        assert_eq!(current.len(), 1, "one self-signing signature");
        let key_id = current.into_iter().next().unwrap().to_string();
        (first, key_id)
    }

    /// A second device holding the exported private identity, as after an
    /// emoji comparison shared the secrets.
    async fn second_device_holding_identity(
        server: &matrix_sdk::test_utils::mocks::MatrixMockServer,
        first: &Client,
    ) -> Client {
        let user = user_id!("@alice:example.org");
        let export = first
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .export_cross_signing_keys()
            .await
            .unwrap()
            .unwrap();
        let second = server
            .set_up_new_device_for_encryption(first, device_id!("SECONDDEVICE"), vec![])
            .await;
        second
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        second
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .import_cross_signing_keys(export)
            .await
            .unwrap();
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        second
    }

    /// The incident: the homeserver holds a signature on this device under
    /// the current self-signing key that does not verify, and refuses the
    /// replacement. The repair signs once, sees it, stops, and the snapshot
    /// explains it.
    #[tokio::test]
    async fn a_stale_own_signature_is_detected_reported_and_not_retried() {
        use crate::app::devices::{NativeDeviceOwner, NativeOwnVerificationDetail};
        use std::sync::Arc;

        let server = keys_server().await;
        let user = user_id!("@alice:example.org");
        let (first, current_key) = first_device_with_identity(&server).await;
        let second = second_device_holding_identity(&server, &first).await;
        add_bogus_signature(&first, device_id!("SECONDDEVICE"), &current_key).await;
        refuse_signature_uploads(&server).await;
        serve_device_list(&server, &["FIRSTDEVICE", "SECONDDEVICE"]).await;
        second
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        let own = second.encryption().get_own_device().await.unwrap().unwrap();
        assert!(
            !own.is_cross_signed_by_owner(),
            "the stored signature does not verify"
        );
        assert!(owner_signer_key_ids(&own, user).contains(current_key.as_str()));

        let before = signature_uploads(&server).await;
        let owner = NativeDeviceOwner::start(&second, Arc::new(|_| {}), 1)
            .await
            .unwrap();
        let snapshot = tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                // Outcome first: a snapshot taken before it is recorded
                // would not carry the detail the outcome produces.
                if owner.last_own_device_repair().is_some() {
                    return owner.snapshot().await.unwrap();
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("the owner's repair settles");
        assert_eq!(
            owner.last_own_device_repair(),
            Some(OwnDeviceSignatureRepair::StaleSignature)
        );
        assert_eq!(
            snapshot.own_verification_detail,
            NativeOwnVerificationDetail::StaleSignature
        );
        let current = snapshot.devices.iter().find(|d| d.is_current).unwrap();
        assert!(current.stale_signature);
        let first_row = snapshot
            .devices
            .iter()
            .find(|d| d.device_id == "FIRSTDEVICE")
            .unwrap();
        assert!(
            !first_row.stale_signature,
            "a cross-signed device is never stale"
        );
        assert_eq!(
            signature_uploads(&server).await,
            before + 1,
            "signed and uploaded once"
        );
        // More security wakeups and reads do not sign again.
        for _ in 0..3 {
            owner.snapshot().await.unwrap();
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert_eq!(signature_uploads(&server).await, before + 1);

        // The repair itself names the state.
        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::StaleSignature
        );
    }

    /// The same server state on another device, seen from a verified one; and
    /// no claim for a device signed only by an old self-signing key, or not
    /// signed at all.
    #[tokio::test]
    async fn other_devices_are_stale_only_under_the_current_key() {
        let server = keys_server().await;
        let user = user_id!("@alice:example.org");
        let (first, current_key) = first_device_with_identity(&server).await;
        for device in ["SECONDDEVICE", "OLDKEYDEVICE", "UNSIGNEDDEVICE"] {
            server
                .set_up_new_device_for_encryption(&first, device.into(), vec![])
                .await;
        }
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        add_bogus_signature(&first, device_id!("SECONDDEVICE"), &current_key).await;
        let old_key = format!("ed25519:{}", "A".repeat(43));
        add_bogus_signature(&first, device_id!("OLDKEYDEVICE"), &old_key).await;
        serve_device_list(
            &server,
            &[
                "FIRSTDEVICE",
                "SECONDDEVICE",
                "OLDKEYDEVICE",
                "UNSIGNEDDEVICE",
            ],
        )
        .await;
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();

        let snapshot = crate::app::devices::snapshot(&first, 1).await.unwrap();
        let stale = |device_id: &str| {
            snapshot
                .devices
                .iter()
                .find(|device| device.device_id == device_id)
                .unwrap_or_else(|| panic!("{device_id} in the snapshot"))
                .stale_signature
        };
        assert!(stale("SECONDDEVICE"));
        assert!(
            !stale("OLDKEYDEVICE"),
            "an old key's signature is not stale"
        );
        assert!(!stale("UNSIGNEDDEVICE"));
        assert!(!stale("FIRSTDEVICE"));
        assert_eq!(
            snapshot.own_verification_detail,
            crate::app::devices::NativeOwnVerificationDetail::None
        );
    }

    /// The only device of the account, signed only by an old self-signing
    /// key, whose new signature the homeserver drops. No device is
    /// cross-signed, so the current key ID is unknown and an old key cannot be
    /// told from the current one: a retryable failure, never "sign out".
    #[tokio::test]
    async fn a_single_device_with_an_old_key_signature_is_a_failed_repair_not_stale() {
        use crate::app::devices::NativeOwnVerificationDetail;
        let server = keys_server().await;
        let user = user_id!("@alice:example.org");
        let old_key = format!("ed25519:{}", "A".repeat(43));
        drop_signature_uploads_except(&server, &old_key).await;
        let first = alice(&server, device_id!("FIRSTDEVICE")).await;
        // Device keys go up first, so the bootstrap's own-device signature
        // travels as a signature upload, which the homeserver drops.
        server.mock_sync().ok_and_run(&first, |_| {}).await;
        bootstrap_after_login(&first, PASSWORD).await;
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        add_bogus_signature(&first, device_id!("FIRSTDEVICE"), &old_key).await;
        serve_device_list(&server, &["FIRSTDEVICE"]).await;
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        let own = first.encryption().get_own_device().await.unwrap().unwrap();
        assert!(!own.is_cross_signed_by_owner());
        assert!(owner_signer_key_ids(&own, user).contains(old_key.as_str()));
        assert!(first
            .encryption()
            .cross_signing_status()
            .await
            .is_some_and(|status| status.is_complete()));

        let (owner, snapshot) = owner_after_repair(&first).await;
        assert_eq!(
            owner.last_own_device_repair(),
            Some(OwnDeviceSignatureRepair::Failed(
                "v-crypto.2-own-device-repair-signature-not-returned"
            ))
        );
        assert_eq!(
            snapshot.own_verification_detail,
            NativeOwnVerificationDetail::RepairFailed
        );
        assert!(snapshot
            .devices
            .iter()
            .all(|device| !device.stale_signature));
        let mut attempts = OwnDeviceRepairAttempts::default();
        attempts.record(owner.last_own_device_repair().unwrap());
        assert!(
            attempts.should_attempt(),
            "failures keep their bounded retries"
        );
    }

    /// Two devices, neither cross-signed (the homeserver dropped every
    /// signature), the own one signed only by an old key: the same answer.
    #[tokio::test]
    async fn an_old_key_signature_without_another_signed_device_is_a_failed_repair() {
        use crate::app::devices::NativeOwnVerificationDetail;
        let server = keys_server().await;
        let user = user_id!("@alice:example.org");
        let old_key = format!("ed25519:{}", "A".repeat(43));
        drop_signature_uploads_except(&server, &old_key).await;
        let first = alice(&server, device_id!("FIRSTDEVICE")).await;
        // Device keys go up first, so the bootstrap's own-device signature
        // travels as a signature upload, which the homeserver drops.
        server.mock_sync().ok_and_run(&first, |_| {}).await;
        bootstrap_after_login(&first, PASSWORD).await;
        let export = first
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .export_cross_signing_keys()
            .await
            .unwrap()
            .unwrap();
        let second = server
            .set_up_new_device_for_encryption(&first, device_id!("SECONDDEVICE"), vec![])
            .await;
        second
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        second
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .import_cross_signing_keys(export)
            .await
            .unwrap();
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        add_bogus_signature(&first, device_id!("SECONDDEVICE"), &old_key).await;
        serve_device_list(&server, &["FIRSTDEVICE", "SECONDDEVICE"]).await;
        second
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        let devices = second.encryption().get_user_devices(user).await.unwrap();
        assert!(
            devices
                .devices()
                .all(|device| !device.is_cross_signed_by_owner()),
            "no device to learn the current key ID from"
        );

        let (owner, snapshot) = owner_after_repair(&second).await;
        assert_eq!(
            owner.last_own_device_repair(),
            Some(OwnDeviceSignatureRepair::Failed(
                "v-crypto.2-own-device-repair-signature-not-returned"
            ))
        );
        assert_eq!(
            snapshot.own_verification_detail,
            NativeOwnVerificationDetail::RepairFailed
        );
        assert!(snapshot
            .devices
            .iter()
            .all(|device| !device.stale_signature));
    }

    /// A device signed only by an old self-signing key gets the new signature
    /// on a homeserver that stores it; where nothing comes back, the known
    /// current key keeps the old signature from reading as stale.
    #[tokio::test]
    async fn an_old_key_signature_on_the_own_device_is_not_stale() {
        let server = keys_server().await;
        let old_key = format!("ed25519:{}", "A".repeat(43));
        let (first, _) = first_device_with_identity(&server).await;
        let second = second_device_holding_identity(&server, &first).await;
        add_bogus_signature(&first, device_id!("SECONDDEVICE"), &old_key).await;
        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::Signed
        );

        let server = keys_server().await;
        let (first, _) = first_device_with_identity(&server).await;
        let second = second_device_holding_identity(&server, &first).await;
        add_bogus_signature(&first, device_id!("SECONDDEVICE"), &old_key).await;
        refuse_signature_uploads(&server).await;
        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::Failed("v-crypto.2-own-device-repair-signature-not-returned")
        );
    }

    /// The reported state: an emoji comparison shared the private keys to a
    /// second device, but no self-signing signature for it was ever uploaded.
    #[tokio::test]
    async fn a_device_holding_the_private_identity_signs_itself() {
        let server = keys_server().await;
        let user = user_id!("@alice:example.org");
        let first = alice(&server, device_id!("FIRSTDEVICE")).await;
        bootstrap_after_login(&first, PASSWORD).await;
        let export = first
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .export_cross_signing_keys()
            .await
            .unwrap()
            .unwrap();

        let second = server
            .set_up_new_device_for_encryption(&first, device_id!("SECONDDEVICE"), vec![])
            .await;
        second
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();

        // Without the private keys the device cannot sign itself.
        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::NotEligible
        );

        second
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .import_cross_signing_keys(export)
            .await
            .unwrap();
        assert_eq!(
            status(&second, 1).await.unwrap().readiness,
            NativeCrossSigningReadiness::Ready,
            "Settings shows Cross-signing: Ready"
        );
        let own = second.encryption().get_own_device().await.unwrap().unwrap();
        assert!(
            !own.is_cross_signed_by_owner(),
            "ready, yet the device is unverified"
        );

        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::Signed
        );
        let own = second.encryption().get_own_device().await.unwrap().unwrap();
        assert!(own.is_cross_signed_by_owner());
        assert_eq!(
            second.encryption().verification_state().get(),
            VerificationState::Verified
        );
        // The first device sees it as cross-signed after its own key query.
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        let seen = first
            .encryption()
            .get_device(user, device_id!("SECONDDEVICE"))
            .await
            .unwrap()
            .unwrap();
        assert!(seen.is_cross_signed_by_owner());

        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::AlreadySigned
        );
    }

    #[tokio::test]
    async fn a_device_another_one_already_signed_only_refreshes() {
        let server = keys_server().await;
        let user = user_id!("@alice:example.org");
        let first = alice(&server, device_id!("FIRSTDEVICE")).await;
        bootstrap_after_login(&first, PASSWORD).await;
        let export = first
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .export_cross_signing_keys()
            .await
            .unwrap()
            .unwrap();
        let second = server
            .set_up_new_device_for_encryption(&first, device_id!("SECONDDEVICE"), vec![])
            .await;
        second
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        second
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .import_cross_signing_keys(export)
            .await
            .unwrap();

        // The first device signs the second; the second has not heard yet.
        first
            .encryption()
            .request_user_identity(user)
            .await
            .unwrap();
        first
            .encryption()
            .get_device(user, device_id!("SECONDDEVICE"))
            .await
            .unwrap()
            .unwrap()
            .verify()
            .await
            .unwrap();
        let own = second.encryption().get_own_device().await.unwrap().unwrap();
        assert!(!own.is_cross_signed_by_owner());

        assert_eq!(
            repair_own_device_signature(&second).await,
            OwnDeviceSignatureRepair::Refreshed
        );
    }
}
