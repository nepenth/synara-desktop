//! P2.3 — Matrix Rust SDK client builder foundation (error + features + config).
//!
//! Privacy-safe client-build errors, approved/forbidden Cargo feature pins,
//! and the live [`build_unauthenticated_client`] constructor. The desktop
//! shell projects its errors into the native auth command contract.

mod config;
mod error;
mod features;
mod open;

pub use config::{
    default_user_agent, product_user_agent, ClientBuildConfig, ClientBuildPlan, ClientProduct,
    HomeserverMode, NetworkPolicy, StoreFootprint, TimeoutPolicy, DEFAULT_REQUEST_TIMEOUT_SECS,
    DEFAULT_RETRY_LIMIT,
};
pub use error::{ClientBuilderError, FactoryError};
pub use features::{
    forbidden_requested_features, requested_cargo_features, APPROVED_MATRIX_SDK_FEATURES,
    FORBIDDEN_MATRIX_SDK_FEATURES, MATRIX_SDK_PIN_VERSION,
};
#[cfg(feature = "full-app")]
pub use open::{build_auth_probe_client, build_oauth_ephemeral_client};
#[cfg(feature = "full-app")]
pub(crate) use open::classify_sqlite_open_error;
pub use open::{
    apply_event_cache_policy, build_discovery_client, build_memory_only_client,
    build_unauthenticated_client, exclude_unverified_devices_setting_enabled,
    room_key_recipient_strategy_for, set_exclude_unverified_devices_setting_enabled,
};
