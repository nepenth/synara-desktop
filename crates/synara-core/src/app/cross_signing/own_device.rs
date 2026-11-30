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

use std::time::Duration;

use matrix_sdk::Client;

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
    /// A request failed or the signature did not come back. Retryable.
    Failed(&'static str),
}

impl OwnDeviceSignatureRepair {
    /// The verified state changed, so status readers should refresh.
    pub fn changed(self) -> bool {
        matches!(self, Self::Refreshed | Self::Signed)
    }

    /// Nothing is left for a later attempt to do.
    pub fn settled(self) -> bool {
        matches!(self, Self::AlreadySigned | Self::Refreshed | Self::Signed)
    }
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
        Ok(OwnDeviceSignatureRepair::Signed)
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
