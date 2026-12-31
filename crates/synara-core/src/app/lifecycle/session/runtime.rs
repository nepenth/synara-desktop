//! Shell-neutral installed session runtime aggregate shared across shells.
//!
//! Platform-specific owners (desktop widgets, attachment send queue,
//! notification observations, room-list event task; iOS HTTP pusher, suspension
//! watch) remain in each shell wrapper around [`CoreSessionRuntime`].

use std::sync::Arc;

use tokio::sync::Mutex;

use super::{InstalledSession, SessionLocator, SessionOwnerSet, SessionPersistenceOwner};
use crate::app::account_data::NativeImagePackOwner;
use crate::app::dehydrated_devices::NativeDehydratedDevicesOwner;
use crate::app::devices::NativeDeviceOwner;
use crate::app::media_cache::NativeMediaRetentionOwner;
use crate::app::notifications::{NativeHttpPusherOwner, NativeNotificationDecisionOwner};
use crate::app::presence::NativePresenceOwner;
use crate::app::room_list::InviteAvatarHandles;
use crate::app::room_profile::NativeRoomJoinRuleOwner;
use crate::app::rtc_transports::NativeRtcTransportsOwner;
use crate::app::sync::{SyncError, SyncServiceOwner};
use crate::app::timeline::NativeTimelineOwner;
use crate::app::typing::NativeTypingOwner;
use crate::app::user_profile::NativeOwnProfileOwner;
use crate::app::user_status::NativeUserStatusOwner;
use crate::app::verification::NativeVerificationOwner;
use crate::app::widgets::NativeWidgetOwner;
use crate::app::SessionClient;

/// Shell-neutral live session client, identity, persistence lease, and shared
/// Core owners. Shells embed this inside their platform session wrapper and
/// retain only platform-specific owners alongside it.
pub struct CoreSessionRuntime {
    pub client: SessionClient,
    pub session_persistence: SessionPersistenceOwner,
    pub identity: SessionLocator,
    pub sync: Arc<SyncServiceOwner>,
    pub invite_avatars: Arc<Mutex<InviteAvatarHandles>>,
    pub timelines: Arc<NativeTimelineOwner>,
    pub verification: Arc<NativeVerificationOwner>,
    pub devices: Arc<NativeDeviceOwner>,
    pub dehydrated_devices: Arc<NativeDehydratedDevicesOwner>,
    pub image_packs: Arc<NativeImagePackOwner>,
    pub typing: Arc<NativeTypingOwner>,
    pub presence: Arc<NativePresenceOwner>,
    pub rtc_transports: Arc<NativeRtcTransportsOwner>,
    pub user_status: Arc<NativeUserStatusOwner>,
    pub join_rules: Arc<NativeRoomJoinRuleOwner>,
    pub own_profile: NativeOwnProfileOwner,
    pub media_retention: NativeMediaRetentionOwner,
    pub exclude_unverified_devices: bool,
}

impl CoreSessionRuntime {
    /// Assemble the canonical [`SessionOwnerSet`] for attaching to Core,
    /// combining shared owners with optional platform-only owners.
    pub fn owner_set(
        &self,
        widgets: Option<Arc<NativeWidgetOwner>>,
        http_pusher: Option<Arc<NativeHttpPusherOwner>>,
        notification_decisions: Option<Arc<NativeNotificationDecisionOwner>>,
    ) -> SessionOwnerSet {
        SessionOwnerSet {
            typing: Arc::clone(&self.typing),
            presence: Arc::clone(&self.presence),
            rtc_transports: Arc::clone(&self.rtc_transports),
            user_status: Arc::clone(&self.user_status),
            widgets,
            verification: Arc::clone(&self.verification),
            devices: Arc::clone(&self.devices),
            dehydrated_devices: Arc::clone(&self.dehydrated_devices),
            join_rules: Arc::clone(&self.join_rules),
            image_packs: Arc::clone(&self.image_packs),
            http_pusher,
            timelines: Arc::clone(&self.timelines),
            notification_decisions,
            sync: Arc::clone(&self.sync),
        }
    }

    /// Retire shared background owners that carry independent streams/tasks.
    pub fn retire_common_owners(&self) {
        self.join_rules.retire();
    }

    /// Stop the live sync service owner.
    pub async fn stop_sync(&self) -> Result<(), SyncError> {
        self.sync.stop().await.map(|_| ())
    }
}

impl InstalledSession for CoreSessionRuntime {
    fn session_generation(&self) -> u64 {
        self.sync.session_generation()
    }
}
