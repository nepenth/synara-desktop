//! Notification-extension-only UniFFI boundary.
//!
//! This crate deliberately exports one operation and one read-only callback.
//! It never constructs the full application `SharedCore`, retains a Matrix
//! client after resolution, or permits the extension to mutate the containing
//! app's vault. The narrow request object exists only to provide prompt,
//! idempotent cancellation across UniFFI's Swift async boundary.

// UniFFI-generated async scaffolding overflows rustc's default query-depth
// limit while laying out `synara_nse_core.uniffi.rs` (iOS nse-release).
#![recursion_limit = "256"]

use std::future::Future;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use tokio_util::sync::CancellationToken;

uniffi::setup_scaffolding!("synara_nse_core");

const VAULT_UNAVAILABLE_CODE: &str = "nse-secret-vault-unavailable";
const VAULT_UNAVAILABLE_DESCRIPTION: &str = "The notification secret store is unavailable.";

#[uniffi::export(callback_interface)]
pub trait NseSecretVault: Send + Sync {
    fn get(&self, key: String) -> Result<Option<Vec<u8>>, NseSecretVaultError>;
    fn save_rotated_session(&self, key: String, value: Vec<u8>) -> Result<(), NseSecretVaultError>;
}

#[derive(Debug, uniffi::Error)]
pub enum NseSecretVaultError {
    Unavailable { code: String, description: String },
}

impl std::fmt::Display for NseSecretVaultError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unavailable { code, description } => write!(formatter, "{code}: {description}"),
        }
    }
}

impl std::error::Error for NseSecretVaultError {}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NsePreviewDto {
    pub event_type: String,
    pub sender_id: Option<String>,
    pub body: Option<String>,
    pub message_type: Option<String>,
    pub is_agent_approval: bool,
    pub approval_reason: Option<String>,
    pub approval_command: Option<String>,
    pub origin_server_ts: u64,
    pub can_send_message: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum NseCoreError {
    Failed { code: String, description: String },
}

impl std::fmt::Display for NseCoreError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Failed { code, description } => write!(formatter, "{code}: {description}"),
        }
    }
}

impl std::error::Error for NseCoreError {}

struct SecretReaderAdapter {
    inner: Box<dyn NseSecretVault>,
}

#[derive(uniffi::Object)]
pub struct NsePreviewRequest {
    store: Arc<SecretReaderAdapter>,
    user_id: String,
    homeserver_url: String,
    store_root: String,
    room_id: String,
    event_id: String,
    /// The app's short version, for the `Synara-iOS-NSE/<version>` User-Agent.
    app_version: String,
    cancellation: CancellationToken,
    started: AtomicBool,
}

impl synara_core::app::nse_preview::NseSecretReader for SecretReaderAdapter {
    fn get(
        &self,
        key: &str,
    ) -> Result<Option<Vec<u8>>, synara_core::app::nse_preview::NsePreviewError> {
        self.inner.get(key.to_owned()).map_err(|_| {
            synara_core::app::nse_preview::NsePreviewError::failed(
                VAULT_UNAVAILABLE_CODE,
                VAULT_UNAVAILABLE_DESCRIPTION,
            )
        })
    }

    fn save_rotated_session(
        &self,
        key: &str,
        value: &[u8],
    ) -> Result<(), synara_core::app::nse_preview::NsePreviewError> {
        self.inner
            .save_rotated_session(key.to_owned(), value.to_vec())
            .map_err(|_| {
                synara_core::app::nse_preview::NsePreviewError::failed(
                    VAULT_UNAVAILABLE_CODE,
                    VAULT_UNAVAILABLE_DESCRIPTION,
                )
            })
    }
}

/// Make async-compat's fallback runtime multi-threaded before `resolve` is
/// first polled, as the app does (see `synara_core::ffi_runtime`). The
/// constructor is the extension's only synchronous entry point.
fn install_nse_ffi_runtime() {
    static INSTALL: std::sync::Once = std::sync::Once::new();
    INSTALL.call_once(|| {
        uniffi::deps::async_compat::set_runtime_builder(Box::new(|| {
            synara_core::ffi_runtime::ffi_runtime_builder(
                synara_core::ffi_runtime::NSE_WORKER_THREADS,
            )
        }));
    });
}

fn map_core_error(error: synara_core::app::nse_preview::NsePreviewError) -> NseCoreError {
    NseCoreError::Failed {
        code: error.code().to_owned(),
        description: error.description().to_owned(),
    }
}

#[uniffi::export(async_runtime = "tokio")]
impl NsePreviewRequest {
    #[uniffi::constructor]
    pub fn new(
        store: Box<dyn NseSecretVault>,
        user_id: String,
        homeserver_url: String,
        store_root: String,
        room_id: String,
        event_id: String,
        app_version: String,
    ) -> Self {
        install_nse_ffi_runtime();
        Self {
            store: Arc::new(SecretReaderAdapter { inner: store }),
            user_id,
            homeserver_url,
            store_root,
            room_id,
            event_id,
            app_version,
            cancellation: CancellationToken::new(),
            started: AtomicBool::new(false),
        }
    }

    pub async fn resolve(&self) -> Result<NsePreviewDto, NseCoreError> {
        if self.started.swap(true, Ordering::AcqRel) {
            return Err(failed(
                "nse-preview-request-already-started",
                "The notification request has already started.",
            ));
        }

        let cancellation = self.cancellation.clone();
        let store: Arc<dyn synara_core::app::nse_preview::NseSecretReader> = self.store.clone();
        let result = resolve_with_cancellation(cancellation.clone(), async {
            let preview = synara_core::app::nse_preview::resolve_event_preview_shared(
                store,
                &self.user_id,
                &self.homeserver_url,
                &self.store_root,
                &self.room_id,
                &self.event_id,
                &self.app_version,
            )
            .await
            .map_err(map_core_error)?;

            Ok(NsePreviewDto {
                event_type: preview.event_type,
                sender_id: preview.sender_id,
                body: preview.body,
                message_type: preview.message_type,
                is_agent_approval: preview.is_agent_approval,
                approval_reason: preview.approval_reason,
                approval_command: preview.approval_command,
                origin_server_ts: preview.origin_server_ts,
                can_send_message: preview.can_send_message,
            })
        })
        .await;

        // A synchronous foreign callback can become ready during the same
        // poll in which another thread cancels this request. In that narrow
        // race the operation branch may finish before `select!` polls the
        // cancellation branch again. Cancellation must still dominate so a
        // timed-out extension never publishes a late result.
        if cancellation.is_cancelled() {
            Err(cancelled_error())
        } else {
            result
        }
    }

    pub fn cancel(&self) {
        self.cancellation.cancel();
    }
}

impl Drop for NsePreviewRequest {
    fn drop(&mut self) {
        self.cancellation.cancel();
    }
}

async fn resolve_with_cancellation<T, F>(
    cancellation: CancellationToken,
    operation: F,
) -> Result<T, NseCoreError>
where
    F: Future<Output = Result<T, NseCoreError>>,
{
    tokio::select! {
        biased;
        _ = cancellation.cancelled() => Err(cancelled_error()),
        result = operation => result,
    }
}

fn cancelled_error() -> NseCoreError {
    failed(
        "nse-preview-request-cancelled",
        "The notification request was cancelled.",
    )
}

fn failed(code: &str, description: &str) -> NseCoreError {
    NseCoreError::Failed {
        code: code.to_owned(),
        description: description.to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    use tokio::time::{timeout, Duration};

    use super::*;

    #[test]
    fn ffi_surface_is_cancelable_and_read_only() {
        // The reviewed Swift surface, kept equal to the generated bindings by
        // scripts/check-swift-api-snapshot.sh.
        let api = include_str!("../../../synara-ios/SynaraCore/api/synara_nse_core.swift-api.txt");
        assert_eq!(api.matches("open func").count(), 2);
        assert_eq!(
            api.matches(" async ").count(),
            2,
            "only resolve() is async (class + protocol)"
        );
        assert_eq!(
            api.matches("func get(key: String) throws -> Data?").count(),
            1
        );
        assert_eq!(api.matches("open func cancel()").count(), 1);
        for forbidden in [
            "func put(",
            "func delete(",
            "closeReadOnlyStore",
            "class NseCore:",
        ] {
            assert!(
                !api.contains(forbidden),
                "forbidden NSE surface: {forbidden}"
            );
        }
    }

    #[tokio::test]
    async fn cancellation_drops_a_pending_operation_promptly() {
        struct DropSignal(Arc<AtomicBool>);
        impl Drop for DropSignal {
            fn drop(&mut self) {
                self.0.store(true, Ordering::Release);
            }
        }

        let cancellation = CancellationToken::new();
        let dropped = Arc::new(AtomicBool::new(false));
        let operation_drop = Arc::clone(&dropped);
        let operation = async move {
            let _drop_signal = DropSignal(operation_drop);
            std::future::pending::<Result<(), NseCoreError>>().await
        };
        let task = tokio::spawn(resolve_with_cancellation(cancellation.clone(), operation));
        tokio::task::yield_now().await;
        cancellation.cancel();

        let result = timeout(Duration::from_millis(250), task)
            .await
            .expect("cancellation must resolve promptly")
            .expect("task must not panic")
            .expect_err("cancellation must fail closed");
        assert!(matches!(
            result,
            NseCoreError::Failed { ref code, .. } if code == "nse-preview-request-cancelled"
        ));
        assert!(dropped.load(Ordering::Acquire));
    }
}
