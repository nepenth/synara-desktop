//! Credential-free V-CRYPTO.4 secret-storage presentation DTOs.
//!
//! Core owns SDK recovery I/O; platforms retain confirmation and one-time secret display.

mod live;
pub(crate) use live::enable_recovery;
pub use live::{bootstrap, reset, status, unlock, SecretStorageSetup};

use serde::Serialize;

use crate::app::SessionClient;
use crate::platform::{
    PlatformSecretStorageAction, PlatformSecretStorageMissingSecrets, PlatformSecretStorageState,
    PlatformSecretStorageStatus, PlatformSecretStorageStatusError,
};

pub const RECOVERY_DOCUMENT_NAME: &str = "synara-recovery-key.txt";

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeSecretStorageState {
    Unavailable,
    NotSetUp,
    Locked,
    Ready,
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeSecretStorageAction {
    BootstrapRequired,
    UnlockRequired,
    None,
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeMissingSecret {
    CrossSigningMaster,
    CrossSigningSelfSigning,
    CrossSigningUserSigning,
    EncryptionBackup,
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeSecretStorageStatus {
    pub session_generation: u64,
    pub state: NativeSecretStorageState,
    pub exists: bool,
    pub unlocked: bool,
    pub default_key_set: bool,
    pub passphrase_configured: bool,
    pub bootstrap_ready: bool,
    pub missing_secrets: Vec<NativeMissingSecret>,
    pub action: NativeSecretStorageAction,
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeSecretStorageOutcome {
    Complete,
    AlreadyConfigured,
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeSecretStorageOperationResult {
    pub outcome: NativeSecretStorageOutcome,
    pub recovery_document_saved: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "ts-export", ts(optional))]
    pub recovery_document_name: Option<&'static str>,
    pub status: NativeSecretStorageStatus,
}

/// SDK-neutral recovery phase used by the presentation projector.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NativeRecoveryPhase {
    Unknown,
    Disabled,
    Incomplete,
    Enabled,
}

pub fn project_secret_storage_status(
    session_generation: u64,
    recovery_phase: NativeRecoveryPhase,
    exists: bool,
    default_key_set: bool,
    passphrase_configured: bool,
    bootstrap_ready: bool,
    missing_secrets: Vec<NativeMissingSecret>,
) -> NativeSecretStorageStatus {
    let (state, unlocked, action) = match recovery_phase {
        NativeRecoveryPhase::Unknown => (
            NativeSecretStorageState::Unavailable,
            false,
            NativeSecretStorageAction::UnlockRequired,
        ),
        NativeRecoveryPhase::Disabled => (
            NativeSecretStorageState::NotSetUp,
            false,
            NativeSecretStorageAction::BootstrapRequired,
        ),
        NativeRecoveryPhase::Incomplete => (
            NativeSecretStorageState::Locked,
            false,
            NativeSecretStorageAction::UnlockRequired,
        ),
        NativeRecoveryPhase::Enabled => (
            NativeSecretStorageState::Ready,
            true,
            NativeSecretStorageAction::None,
        ),
    };
    NativeSecretStorageStatus {
        session_generation,
        state,
        exists,
        unlocked,
        default_key_set,
        passphrase_configured,
        bootstrap_ready,
        missing_secrets,
        action,
    }
}

pub fn operation_result(
    outcome: NativeSecretStorageOutcome,
    recovery_document_saved: bool,
    status: NativeSecretStorageStatus,
) -> NativeSecretStorageOperationResult {
    NativeSecretStorageOperationResult {
        outcome,
        recovery_document_saved,
        recovery_document_name: recovery_document_saved.then_some(RECOVERY_DOCUMENT_NAME),
        status,
    }
}

/// Read secret-storage status through a live [`SessionClient`] and reduce it
/// to the closed Platform projection.
pub async fn secret_storage_status_projection(
    client: &SessionClient,
    session_generation: u64,
) -> Result<PlatformSecretStorageStatus, PlatformSecretStorageStatusError> {
    let status = status(client, session_generation)
        .await
        .map_err(map_secret_storage_status_error)?;
    platform_secret_storage_status(status)
}

/// Reduce a [`NativeSecretStorageStatus`] DTO into fixed booleans/enums so no
/// dynamic list crosses the Platform/Core seam.
pub fn platform_secret_storage_status(
    status: NativeSecretStorageStatus,
) -> Result<PlatformSecretStorageStatus, PlatformSecretStorageStatusError> {
    let state = match status.state {
        NativeSecretStorageState::Unavailable => PlatformSecretStorageState::Unavailable,
        NativeSecretStorageState::NotSetUp => PlatformSecretStorageState::NotSetUp,
        NativeSecretStorageState::Locked => PlatformSecretStorageState::Locked,
        NativeSecretStorageState::Ready => PlatformSecretStorageState::Ready,
    };
    let action = match status.action {
        NativeSecretStorageAction::BootstrapRequired => {
            PlatformSecretStorageAction::BootstrapRequired
        }
        NativeSecretStorageAction::UnlockRequired => PlatformSecretStorageAction::UnlockRequired,
        NativeSecretStorageAction::None => PlatformSecretStorageAction::None,
    };
    let missing_secrets = PlatformSecretStorageMissingSecrets::new(
        status
            .missing_secrets
            .contains(&NativeMissingSecret::CrossSigningMaster),
        status
            .missing_secrets
            .contains(&NativeMissingSecret::CrossSigningSelfSigning),
        status
            .missing_secrets
            .contains(&NativeMissingSecret::CrossSigningUserSigning),
        status
            .missing_secrets
            .contains(&NativeMissingSecret::EncryptionBackup),
    );
    PlatformSecretStorageStatus::new(
        status.session_generation,
        state,
        status.exists,
        status.unlocked,
        status.default_key_set,
        status.passphrase_configured,
        status.bootstrap_ready,
        missing_secrets,
        action,
    )
}

/// Map only the three exact legacy status failures to closed Platform errors.
pub fn map_secret_storage_status_error(diagnostic_id: &str) -> PlatformSecretStorageStatusError {
    match diagnostic_id {
        "v-crypto.4-status-default-key-failed" => {
            PlatformSecretStorageStatusError::DefaultKeyLoadFailed
        }
        "v-crypto.4-status-key-info-failed" => PlatformSecretStorageStatusError::KeyInfoLoadFailed,
        "v-crypto.4-status-secret-check-failed" => {
            PlatformSecretStorageStatusError::SecretCheckFailed
        }
        _ => PlatformSecretStorageStatusError::InvalidSnapshot,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn projection_distinguishes_setup_unlock_and_ready() {
        let disabled = project_secret_storage_status(
            4,
            NativeRecoveryPhase::Disabled,
            false,
            false,
            false,
            false,
            vec![],
        );
        assert_eq!(disabled.state, NativeSecretStorageState::NotSetUp);
        assert_eq!(
            disabled.action,
            NativeSecretStorageAction::BootstrapRequired
        );
        assert!(!disabled.unlocked);

        let locked = project_secret_storage_status(
            4,
            NativeRecoveryPhase::Incomplete,
            true,
            true,
            true,
            true,
            vec![],
        );
        assert_eq!(locked.state, NativeSecretStorageState::Locked);
        assert_eq!(locked.action, NativeSecretStorageAction::UnlockRequired);

        let ready = project_secret_storage_status(
            4,
            NativeRecoveryPhase::Enabled,
            true,
            true,
            true,
            true,
            vec![],
        );
        assert_eq!(ready.state, NativeSecretStorageState::Ready);
        assert_eq!(ready.action, NativeSecretStorageAction::None);
        assert!(ready.unlocked);
    }

    #[test]
    fn status_and_operation_results_never_serialize_secret_material() {
        let status = project_secret_storage_status(
            8,
            NativeRecoveryPhase::Incomplete,
            true,
            true,
            true,
            true,
            vec![NativeMissingSecret::EncryptionBackup],
        );
        let result = operation_result(NativeSecretStorageOutcome::Complete, true, status);
        let json = serde_json::to_string(&result).unwrap().to_ascii_lowercase();
        for forbidden in [
            "recoverykey",
            "recovery_key",
            "privatekey",
            "private_key",
            "ciphertext",
            "passphrase\":\"",
            "secret_storage_key",
        ] {
            assert!(!json.contains(forbidden), "{json}");
        }
        assert!(json.contains("\"recoverydocumentsaved\":true"));
    }

    #[test]
    fn secret_storage_error_mapper_and_reducer_cover_all_states_and_missing_secret_bits() {
        for (diagnostic_id, expected) in [
            (
                "v-crypto.4-status-default-key-failed",
                PlatformSecretStorageStatusError::DefaultKeyLoadFailed,
            ),
            (
                "v-crypto.4-status-key-info-failed",
                PlatformSecretStorageStatusError::KeyInfoLoadFailed,
            ),
            (
                "v-crypto.4-status-secret-check-failed",
                PlatformSecretStorageStatusError::SecretCheckFailed,
            ),
            (
                "unexpected-private-diagnostic",
                PlatformSecretStorageStatusError::InvalidSnapshot,
            ),
        ] {
            assert_eq!(map_secret_storage_status_error(diagnostic_id), expected);
        }

        let states = [
            (
                NativeSecretStorageState::Unavailable,
                false,
                NativeSecretStorageAction::UnlockRequired,
            ),
            (
                NativeSecretStorageState::NotSetUp,
                false,
                NativeSecretStorageAction::BootstrapRequired,
            ),
            (
                NativeSecretStorageState::Locked,
                false,
                NativeSecretStorageAction::UnlockRequired,
            ),
            (
                NativeSecretStorageState::Ready,
                true,
                NativeSecretStorageAction::None,
            ),
        ];
        let known = [
            NativeMissingSecret::CrossSigningMaster,
            NativeMissingSecret::CrossSigningSelfSigning,
            NativeMissingSecret::CrossSigningUserSigning,
            NativeMissingSecret::EncryptionBackup,
        ];
        for (state, unlocked, action) in states {
            for bits in 0_u8..16 {
                let missing_secrets = known
                    .iter()
                    .enumerate()
                    .filter_map(|(index, missing)| (bits & (1 << index) != 0).then_some(*missing))
                    .collect();
                let projection = platform_secret_storage_status(NativeSecretStorageStatus {
                    session_generation: 9,
                    state,
                    exists: true,
                    unlocked,
                    default_key_set: true,
                    passphrase_configured: true,
                    bootstrap_ready: true,
                    missing_secrets,
                    action,
                })
                .expect("closed valid projection");
                let missing = projection.missing_secrets();
                assert_eq!(missing.cross_signing_master(), bits & 1 != 0);
                assert_eq!(missing.cross_signing_self_signing(), bits & 2 != 0);
                assert_eq!(missing.cross_signing_user_signing(), bits & 4 != 0);
                assert_eq!(missing.encryption_backup(), bits & 8 != 0);
            }
        }

        assert_eq!(
            platform_secret_storage_status(NativeSecretStorageStatus {
                session_generation: 9,
                state: NativeSecretStorageState::Ready,
                exists: true,
                unlocked: false,
                default_key_set: true,
                passphrase_configured: true,
                bootstrap_ready: true,
                missing_secrets: Vec::new(),
                action: NativeSecretStorageAction::None,
            }),
            Err(PlatformSecretStorageStatusError::InvalidSnapshot)
        );
    }
}
