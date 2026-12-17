//! Live room-profile state owned by the managed native Matrix session.
//!
//! This module projects the bounded join-rule vocabulary needed by the
//! room-settings Publish-to-Directory gate, owns join-rule writes through
//! `privacy_settings().update_join_rule`, and owns the room name/topic/avatar
//! writes. It never sends SDK event objects over the application event
//! boundary.

use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc,
};

use tokio::sync::Mutex as AsyncMutex;

use matrix_sdk::{
    deserialized_responses::RawSyncOrStrippedState,
    event_handler::EventHandlerDropGuard,
    ruma::{
        api::client::{
            membership::joined_members, room::Visibility, state::get_state_event_for_key,
        },
        events::{
            room::join_rules::{RoomJoinRulesEventContent, SyncRoomJoinRulesEvent},
            StateEventType,
        },
        room::{AllowRule, JoinRule, Restricted},
        Int, OwnedMxcUri, OwnedRoomId, OwnedRoomOrAliasId, OwnedServerName, OwnedUserId,
    },
    Client, Room, RoomMemberships, RoomState,
};

use crate::app::members::{
    parse_room_members_room_id, project_room_creators, project_room_member,
    validate_power_level_tags_content, validate_power_level_tags_snapshot_content,
    validate_power_levels_snapshot_content, validate_room_power_levels_content,
    NativePowerLevelWriteResult, NativeRoomCreatorsSnapshot, NativeRoomMembersSnapshot,
    NativeRoomPowerLevelTagsSnapshot, NativeRoomPowerLevelsSnapshot, ROOM_CREATE_EVENT_TYPE,
    ROOM_POWER_LEVELS_EVENT_TYPE, ROOM_POWER_LEVEL_TAGS_EVENT_TYPE,
};
use crate::app::room_ops::{
    build_room_create_request, encrypted_state_events_setting_enabled,
    power_level_tags_readback_source, room_create_failure, room_encryption_enable_write,
    MatrixRoomCreateRequest, PowerLevelTagsReadbackSource, RoomCreateFailure,
    RoomEncryptionEnableWrite,
};
use crate::app::spaces::{
    remove_space_child, reparent_restricted_join_allow, set_space_child, snapshot_space_children,
    snapshot_space_hierarchy, snapshot_space_parents, NativeRestrictedJoinReparentResult,
    NativeSpaceChildMutationResult, NativeSpaceChildrenSnapshot, NativeSpaceHierarchySnapshot,
    NativeSpaceParentsSnapshot,
};
use crate::app::user_profile::MatrixProfileWriteResult;
use crate::dto::{Membership, RoomMember as ProductRoomMember};

use super::{
    retention_snapshot, MatrixRoomDirectoryVisibilityResult,
    MatrixRoomDirectoryVisibilityWriteResult, MatrixRoomJoinRuleSnapshot,
    MatrixRoomRetentionSnapshot, NativeRoomJoinRuleUpdate,
};
use crate::app::media_cache::shortest_joined_room_max_lifetime;

/// Shell-supplied sink for join-rule updates. Desktop maps this to the
/// existing Tauri event; iOS can map it to a UniFFI callback later.
pub type JoinRuleUpdateEmit = Arc<dyn Fn(NativeRoomJoinRuleUpdate) + Send + Sync>;

/// Project the SDK/Ruma enum into the exact product union. Custom rules are
/// intentionally unavailable; in particular they must never become a
/// publishable rule through a string fallback.
pub fn project_join_rule(rule: &JoinRule) -> Option<&'static str> {
    match rule {
        JoinRule::Public => Some("public"),
        JoinRule::Knock => Some("knock"),
        JoinRule::Invite => Some("invite"),
        JoinRule::Restricted(_) => Some("restricted"),
        JoinRule::KnockRestricted(_) => Some("knock_restricted"),
        JoinRule::Private => Some("private"),
        _ => None,
    }
}

/// Owns the native m.room.join_rules update boundary for one managed session.
/// Dropping the guard removes the SDK handler; `retire` makes the lifecycle
/// boundary explicit and prevents a late event from the old generation from
/// reaching the webview during teardown.
pub struct NativeRoomJoinRuleOwner {
    client: Client,
    session_generation: u64,
    retired: Arc<AtomicBool>,
    _handler: EventHandlerDropGuard,
    invite_avatars: Arc<AsyncMutex<crate::app::room_list::InviteAvatarHandles>>,
    preview_cache: Arc<AsyncMutex<crate::app::media::MediaPreviewCache>>,
}

impl NativeRoomJoinRuleOwner {
    pub fn start(
        client: &Client,
        emit: JoinRuleUpdateEmit,
        session_generation: u64,
    ) -> Result<Self, &'static str> {
        if session_generation == 0 {
            return Err("v-send.r-room-profile-join-rule-owner-invalid-generation");
        }
        client
            .user_id()
            .ok_or("v-send.r-room-profile-join-rule-owner-no-user")?;

        let retired = Arc::new(AtomicBool::new(false));
        let retired_for_handler = retired.clone();
        let handler = client.add_event_handler(move |event: SyncRoomJoinRulesEvent, room: Room| {
            let emit = emit.clone();
            let retired = retired_for_handler.clone();
            async move {
                if retired.load(Ordering::Acquire) {
                    return;
                }

                let room_id = room.room_id().to_string();
                let join_rule = if room.state() == RoomState::Joined {
                    project_join_rule(event.join_rule())
                } else {
                    None
                };
                let update = match join_rule {
                    Some(join_rule) => NativeRoomJoinRuleUpdate::Ready {
                        room_id,
                        session_generation,
                        join_rule,
                    },
                    None => NativeRoomJoinRuleUpdate::Unavailable {
                        room_id,
                        session_generation,
                    },
                };
                emit(update);
            }
        });

        Ok(Self {
            client: client.clone(),
            session_generation,
            retired,
            _handler: client.event_handler_drop_guard(handler),
            invite_avatars: Arc::new(AsyncMutex::new(
                crate::app::room_list::InviteAvatarHandles::new(session_generation),
            )),
            preview_cache: Arc::new(AsyncMutex::new(crate::app::media::MediaPreviewCache::new(
                session_generation,
            ))),
        })
    }

    pub fn invite_avatars(&self) -> Arc<AsyncMutex<crate::app::room_list::InviteAvatarHandles>> {
        Arc::clone(&self.invite_avatars)
    }

    pub async fn invites_snapshot(
        &self,
    ) -> Result<crate::app::room_list::NativeInviteSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let mut handles = self.invite_avatars.lock().await;
        crate::app::room_list::snapshot_invites(&self.client, self.session_generation, &mut handles)
            .await
    }

    pub async fn invite_accept(
        &self,
        room_id: &str,
    ) -> Result<crate::app::room_list::NativeInviteSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let invite = self.invite_target(room_id).await?;
        let room = self.invite_room(&invite)?;
        room.join()
            .await
            .map_err(|_| "v-rooms.1-invite-accept-failed")?;
        // A degraded invite row has no known sender to record as the DM peer.
        if invite.is_direct && !invite.sender_id.is_empty() {
            let sender_id = OwnedUserId::try_from(invite.sender_id.as_str())
                .map_err(|_| "v-rooms.1-invite-invalid-sender")?;
            self.client
                .account()
                .mark_as_dm(room.room_id(), &[sender_id])
                .await
                .map_err(|_| "v-rooms.1-invite-direct-mark-failed")?;
        }
        {
            let mut handles = self.invite_avatars.lock().await;
            handles.revoke_room(&invite.room_id);
            crate::app::room_list::snapshot_invites(
                &self.client,
                self.session_generation,
                &mut handles,
            )
            .await
        }
    }

    pub async fn invite_decline(
        &self,
        room_id: &str,
    ) -> Result<crate::app::room_list::NativeInviteSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let invite = self.invite_target(room_id).await?;
        self.invite_room(&invite)?
            .leave()
            .await
            .map_err(|_| "v-rooms.1-invite-decline-failed")?;
        {
            let mut handles = self.invite_avatars.lock().await;
            handles.revoke_room(&invite.room_id);
            crate::app::room_list::snapshot_invites(
                &self.client,
                self.session_generation,
                &mut handles,
            )
            .await
        }
    }

    pub async fn invite_report_spam(
        &self,
        room_id: &str,
    ) -> Result<crate::app::room_list::NativeInviteSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let invite = self.invite_target(room_id).await?;
        self.invite_room(&invite)?
            .report_room("Spam Invite".to_owned())
            .await
            .map_err(|_| "v-rooms.1-invite-report-failed")?;
        {
            let mut handles = self.invite_avatars.lock().await;
            handles.revoke_room(&invite.room_id);
            crate::app::room_list::snapshot_invites(
                &self.client,
                self.session_generation,
                &mut handles,
            )
            .await
        }
    }

    pub async fn invite_block_sender(
        &self,
        room_id: &str,
    ) -> Result<crate::app::room_list::NativeInviteSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let invite = self.invite_target(room_id).await?;
        let sender_id = OwnedUserId::try_from(invite.sender_id.as_str())
            .map_err(|_| "v-rooms.1-invite-invalid-sender")?;
        self.client
            .account()
            .ignore_user(&sender_id)
            .await
            .map_err(|_| "v-rooms.1-invite-block-failed")?;
        {
            let mut handles = self.invite_avatars.lock().await;
            handles.revoke_room(&invite.room_id);
            crate::app::room_list::snapshot_invites(
                &self.client,
                self.session_generation,
                &mut handles,
            )
            .await
        }
    }

    async fn invite_target(
        &self,
        room_id: &str,
    ) -> Result<crate::app::room_list::NativeInvite, &'static str> {
        let normalized_room_id = room_id.trim();
        if normalized_room_id.is_empty() {
            return Err("v-rooms.1-invite-invalid-room");
        }
        let snapshot = {
            let mut handles = self.invite_avatars.lock().await;
            crate::app::room_list::snapshot_invites(
                &self.client,
                self.session_generation,
                &mut handles,
            )
            .await?
        };
        snapshot
            .invites
            .into_iter()
            .find(|invite| invite.room_id == normalized_room_id)
            .ok_or("v-rooms.1-invite-not-found")
    }

    fn invite_room(
        &self,
        invite: &crate::app::room_list::NativeInvite,
    ) -> Result<Room, &'static str> {
        let room_id = OwnedRoomId::try_from(invite.room_id.as_str())
            .map_err(|_| "v-rooms.1-invite-invalid-room")?;
        self.client
            .get_room(&room_id)
            .ok_or("v-rooms.1-invite-not-found")
    }

    pub fn session_generation(&self) -> u64 {
        self.session_generation
    }

    pub fn retire(&self) {
        self.retired.store(true, Ordering::Release);
    }

    pub async fn snapshot(
        &self,
        room_id: &str,
        session_generation: u64,
    ) -> Result<MatrixRoomJoinRuleSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        if session_generation == 0 || session_generation != self.session_generation {
            return Err("v-send.r-room-profile-join-rule-stale-generation");
        }
        let room_id = parse_join_rule_room_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-send.r-room-profile-join-rule-room-not-found")?;
        if room.state() != RoomState::Joined {
            return Err("v-send.r-room-profile-join-rule-room-state-unavailable");
        }
        let raw = room
            .get_state_event_static::<RoomJoinRulesEventContent>()
            .await
            .map_err(|_| "v-send.r-room-profile-join-rule-read-sdk-failed")?
            .ok_or("v-send.r-room-profile-join-rule-room-state-unavailable")?;
        let event = match raw {
            RawSyncOrStrippedState::Sync(raw) => raw
                .deserialize()
                .map_err(|_| "v-send.r-room-profile-join-rule-deserialize-failed")?,
            RawSyncOrStrippedState::Stripped(_) => {
                return Err("v-send.r-room-profile-join-rule-room-state-unavailable");
            }
        };
        let original = event
            .as_original()
            .ok_or("v-send.r-room-profile-join-rule-room-state-unavailable")?;
        let join_rule = project_join_rule(&original.content.join_rule)
            .ok_or("v-send.r-room-profile-join-rule-unsupported")?;
        Ok(MatrixRoomJoinRuleSnapshot {
            status: crate::dto::WriteAck::Ok,
            room_id: room_id.to_string(),
            session_generation: self.session_generation,
            join_rule: join_rule.to_owned(),
        })
    }

    pub async fn set_join_rule(
        &self,
        room_id: &str,
        join_rule: &str,
        allow_room_ids: Option<&[String]>,
    ) -> Result<MatrixProfileWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let rule = parse_join_rule_write(join_rule, allow_room_ids)?;
        let room_id = parse_join_rule_room_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-send.r-room-profile-join-rule-room-not-found")?;
        if room.state() != RoomState::Joined {
            return Err("v-send.r-room-profile-join-rule-room-state-unavailable");
        }
        room.privacy_settings()
            .update_join_rule(rule)
            .await
            .map_err(|_| "v-send.r-room-profile-join-rule-set-sdk-failed")?;
        Ok(MatrixProfileWriteResult {
            status: crate::dto::WriteAck::Ok,
        })
    }

    pub async fn set_name(
        &self,
        room_id: &str,
        name: &str,
    ) -> Result<MatrixProfileWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let name = parse_room_name(name)?;
        let room = self.profile_room(room_id)?;
        room.set_name(name)
            .await
            .map_err(|_| "v-send.r-room-profile-name-sdk-failed")?;
        Ok(MatrixProfileWriteResult {
            status: crate::dto::WriteAck::Ok,
        })
    }

    pub async fn set_topic(
        &self,
        room_id: &str,
        topic: &str,
    ) -> Result<MatrixProfileWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let topic = parse_room_topic(topic)?;
        let room = self.profile_room(room_id)?;
        room.set_room_topic(&topic)
            .await
            .map_err(|_| "v-send.r-room-profile-topic-sdk-failed")?;
        Ok(MatrixProfileWriteResult {
            status: crate::dto::WriteAck::Ok,
        })
    }

    pub async fn set_avatar(
        &self,
        room_id: &str,
        mxc: &str,
    ) -> Result<MatrixProfileWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let mxc = parse_avatar_mxc(mxc)?;
        let room = self.profile_room(room_id)?;
        match mxc {
            Some(url) => {
                room.set_avatar_url(&url, None)
                    .await
                    .map_err(|_| "v-send.r-room-profile-avatar-set-sdk-failed")?;
            }
            None => {
                room.remove_avatar()
                    .await
                    .map_err(|_| "v-send.r-room-profile-avatar-remove-sdk-failed")?;
            }
        }
        Ok(MatrixProfileWriteResult {
            status: crate::dto::WriteAck::Ok,
        })
    }

    /// Generic leftover state write. SDK `send_state_event_raw` encrypts
    /// eligible types when the room is `StateEncrypted`.
    pub async fn send_state_event(
        &self,
        room_id: &str,
        event_type: &str,
        state_key: &str,
        content: serde_json::Value,
    ) -> Result<MatrixProfileWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let event_type = parse_state_event_type(event_type)?;
        let state_key = parse_state_event_key(state_key)?;
        validate_state_event_content(&content)?;
        let room = self.profile_room(room_id)?;
        room.send_state_event_raw(event_type, state_key, content)
            .await
            .map_err(|_| "v-rooms-state-event-send-failed")?;
        Ok(MatrixProfileWriteResult {
            status: crate::dto::WriteAck::Ok,
        })
    }

    /// Enable message encryption and/or opt an already-E2EE room into
    /// MSC4362. Setting-off and call rooms never write the flag. Already
    /// state-encrypted rooms are a no-op. `enable_encryption_with_state_event_encryption`
    /// is not used for upgrades (it no-ops when `is_encrypted()`).
    pub async fn enable_room_encrypted_state(
        &self,
        room_id: &str,
        encrypt_state_events: bool,
    ) -> Result<MatrixProfileWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let room = self.profile_room(room_id)?;
        let current = room
            .latest_encryption_state()
            .await
            .map_err(|_| "v-rooms-encryption-state-unavailable")?;
        match room_encryption_enable_write(
            current.is_encrypted(),
            current.is_state_encrypted(),
            encrypt_state_events,
            encrypted_state_events_setting_enabled(),
            room.is_call(),
        ) {
            RoomEncryptionEnableWrite::NoOp => Ok(MatrixProfileWriteResult {
                status: crate::dto::WriteAck::Ok,
            }),
            RoomEncryptionEnableWrite::Send(content) => {
                room.send_state_event_raw("m.room.encryption", "", content)
                    .await
                    .map_err(|_| "v-rooms-encryption-enable-failed")?;
                Ok(MatrixProfileWriteResult {
                    status: crate::dto::WriteAck::Ok,
                })
            }
        }
    }

    pub async fn leave(&self, room_id: &str) -> Result<(), &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let room_id = parse_room_leave_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-rooms-room-leave-room-not-found")?;
        room.leave().await.map_err(|_| "v-rooms-room-leave-failed")
    }

    /// Persist `m.favourite` via the SDK tag write (`m.tag` account data).
    pub async fn set_favorite(&self, room_id: &str, favorite: bool) -> Result<(), &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let room_id = parse_room_favorite_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-rooms-room-favorite-room-not-found")?;
        room.set_is_favourite(favorite, None)
            .await
            .map_err(|_| "v-rooms-room-favorite-failed")
    }

    /// Persist `m.lowpriority` via the SDK tag write (`m.tag` account data).
    pub async fn set_low_priority(
        &self,
        room_id: &str,
        low_priority: bool,
    ) -> Result<(), &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let room_id = parse_room_favorite_id(room_id)
            .map_err(|_| "v-rooms-room-low-priority-invalid-room")?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-rooms-room-low-priority-room-not-found")?;
        room.set_is_low_priority(low_priority, None)
            .await
            .map_err(|_| "v-rooms-room-low-priority-failed")
    }

    pub async fn join(
        &self,
        room_id_or_alias: &str,
        via_servers: Option<Vec<String>>,
    ) -> Result<(), &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let target = parse_room_join_target(room_id_or_alias)?;
        let via_servers = parse_room_join_via_servers(via_servers.as_deref())?;
        self.client
            .join_room_by_id_or_alias(&target, &via_servers)
            .await
            .map(|_| ())
            .map_err(|_| "v-rooms-room-join-failed")
    }

    pub async fn invite(
        &self,
        room_id: &str,
        user_id: &str,
        reason: Option<String>,
    ) -> Result<(), &'static str> {
        // matrix-sdk 0.19's invite_user_by_id API does not expose a reason field.
        let _reason = normalize_moderation_reason(reason);
        let room = self.moderation_room(room_id)?;
        let user_id = parse_room_moderation_user_id(user_id)?;
        room.invite_user_by_id(&user_id)
            .await
            .map_err(|_| "v-rooms-members-moderation-invite-failed")
    }

    pub async fn kick(
        &self,
        room_id: &str,
        user_id: &str,
        reason: Option<String>,
    ) -> Result<(), &'static str> {
        let room = self.moderation_room(room_id)?;
        let user_id = parse_room_moderation_user_id(user_id)?;
        let reason = normalize_moderation_reason(reason);
        room.kick_user(&user_id, reason.as_deref())
            .await
            .map_err(|_| "v-rooms-members-moderation-kick-failed")
    }

    pub async fn ban(
        &self,
        room_id: &str,
        user_id: &str,
        reason: Option<String>,
    ) -> Result<(), &'static str> {
        let room = self.moderation_room(room_id)?;
        let user_id = parse_room_moderation_user_id(user_id)?;
        let reason = normalize_moderation_reason(reason);
        room.ban_user(&user_id, reason.as_deref())
            .await
            .map_err(|_| "v-rooms-members-moderation-ban-failed")
    }

    pub async fn unban(&self, room_id: &str, user_id: &str) -> Result<(), &'static str> {
        let room = self.moderation_room(room_id)?;
        let user_id = parse_room_moderation_user_id(user_id)?;
        room.unban_user(&user_id, None)
            .await
            .map_err(|_| "v-rooms-members-moderation-unban-failed")
    }

    pub async fn set_power_level(
        &self,
        room_id: &str,
        user_id: &str,
        power_level: i64,
    ) -> Result<(), &'static str> {
        let room = self.moderation_room(room_id)?;
        let user_id = parse_room_moderation_user_id(user_id)?;
        let power_level = parse_room_moderation_power_level(power_level)?;
        room.update_power_levels(vec![(&user_id, power_level)])
            .await
            .map(|_| ())
            .map_err(|_| "v-rooms-members-moderation-power-level-failed")
    }

    pub async fn set_power_level_state(
        &self,
        room_id: &str,
        content: serde_json::Value,
        event_type: &str,
    ) -> Result<NativePowerLevelWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let event_type = match event_type {
            ROOM_POWER_LEVELS_EVENT_TYPE => {
                validate_room_power_levels_content(&content)?;
                ROOM_POWER_LEVELS_EVENT_TYPE
            }
            ROOM_POWER_LEVEL_TAGS_EVENT_TYPE => {
                validate_power_level_tags_content(&content)?;
                ROOM_POWER_LEVEL_TAGS_EVENT_TYPE
            }
            _ => return Err("v-rooms-power-levels-invalid-content"),
        };
        let room_id = parse_power_level_room_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-rooms-power-levels-room-not-found")?;
        room.send_state_event_raw(event_type, "", content.clone())
            .await
            .map_err(|_| "v-rooms-power-levels-send-failed")?;
        let readback = read_power_level_writeback(&room, event_type).await?;
        if self.retired.load(Ordering::Acquire) {
            return Err("v-rooms-power-levels-stale-session-generation");
        }
        if readback != content {
            return Err("v-rooms-power-levels-readback-mismatch");
        }
        Ok(NativePowerLevelWriteResult {
            status: crate::dto::WriteAck::Ok,
            room_id: room_id.to_string(),
            event_type,
            state_key: "",
            session_generation: self.session_generation,
            content: readback,
        })
    }

    pub async fn create_room(
        &self,
        input: MatrixRoomCreateRequest,
    ) -> Result<String, RoomCreateFailure> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session".into());
        }
        let request = build_room_create_request(input)?;
        self.client
            .create_room(request)
            .await
            .map(|room| room.room_id().to_string())
            .map_err(|error| room_create_failure(error.client_api_error_kind()))
    }

    pub async fn directory_search(
        &self,
        session_generation: u64,
        request_id: u64,
        input: crate::app::room_directory::DirectorySearchInput,
    ) -> Result<crate::app::room_directory::NativeRoomDirectorySearchResponse, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        if session_generation != self.session_generation {
            return Err("v-rooms.directory-stale-generation-before-request");
        }
        let result = crate::app::room_directory::search_directory(
            &self.client,
            session_generation,
            request_id,
            input,
        )
        .await?;
        if self.retired.load(Ordering::Acquire) || session_generation != self.session_generation {
            return Err("v-rooms.directory-stale-generation-after-request");
        }
        Ok(result)
    }

    pub fn directory_cancel(
        &self,
        session_generation: u64,
        request_id: u64,
    ) -> Result<crate::app::room_directory::NativeRoomDirectorySearchResponse, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        if session_generation != self.session_generation {
            return Err("v-rooms.directory-cancel-stale-generation");
        }
        Ok(crate::app::room_directory::cancel_directory(
            session_generation,
            request_id,
        ))
    }

    pub async fn directory_protocols(
        &self,
    ) -> Result<crate::app::room_directory::NativeRoomDirectoryProtocols, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        crate::app::room_directory::fetch_protocols(&self.client, self.session_generation).await
    }

    pub async fn space_parents_snapshot(&self) -> Result<NativeSpaceParentsSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        snapshot_space_parents(&self.client, self.session_generation).await
    }

    /// [`Self::space_parents_snapshot`] for a graph the caller already holds
    /// (the room list's cached one), under the same session checks.
    pub fn space_parents_snapshot_from(
        &self,
        entries: Vec<crate::app::spaces::NativeSpaceParentEntry>,
    ) -> Result<NativeSpaceParentsSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        Ok(NativeSpaceParentsSnapshot {
            session_generation: self.session_generation,
            entries,
        })
    }

    pub async fn space_hierarchy_snapshot(
        &self,
        room_id: &str,
    ) -> Result<NativeSpaceHierarchySnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        snapshot_space_hierarchy(&self.client, self.session_generation, room_id).await
    }

    pub async fn space_children_snapshot(
        &self,
    ) -> Result<NativeSpaceChildrenSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        snapshot_space_children(&self.client, self.session_generation).await
    }

    pub async fn space_child_set(
        &self,
        parent_id: &str,
        child_id: &str,
        via: &[String],
        order: Option<&str>,
        suggested: Option<bool>,
    ) -> Result<NativeSpaceChildMutationResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        set_space_child(&self.client, parent_id, child_id, via, order, suggested).await
    }

    pub async fn space_child_remove(
        &self,
        parent_id: &str,
        child_id: &str,
    ) -> Result<NativeSpaceChildMutationResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        remove_space_child(&self.client, parent_id, child_id).await
    }

    pub async fn restricted_join_reparent(
        &self,
        room_id: &str,
        remove_parent_id: Option<&str>,
        add_parent_id: &str,
    ) -> Result<NativeRestrictedJoinReparentResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        reparent_restricted_join_allow(&self.client, room_id, remove_parent_id, add_parent_id).await
    }

    pub async fn members_snapshot(
        &self,
        room_id: &str,
    ) -> Result<NativeRoomMembersSnapshot, &'static str> {
        let room = self.members_room(room_id)?;
        let room_id = room.room_id().to_owned();
        let is_direct = room.is_direct().await.unwrap_or(false);
        let current_user = self.client.user_id();
        let cached_members = room
            .members_no_sync(RoomMemberships::empty())
            .await
            .map_err(|_| "v-rooms-members-read-members-failed")?;
        let cached_joined_count = cached_members
            .iter()
            .filter(|member| {
                matches!(
                    member.membership(),
                    matrix_sdk::ruma::events::room::member::MembershipState::Join
                )
            })
            .count() as u64;
        if room.joined_members_count() > 0 && cached_joined_count >= room.joined_members_count() {
            return self.project_members_snapshot(
                room_id,
                is_direct,
                current_user,
                &cached_members,
            );
        }
        let sdk_members = match room.members(RoomMemberships::empty()).await {
            Ok(members) => members,
            Err(_) => {
                return self
                    .joined_members_snapshot_fallback(&room, is_direct, current_user)
                    .await;
            }
        };
        self.project_members_snapshot(room_id, is_direct, current_user, &sdk_members)
    }

    fn project_members_snapshot(
        &self,
        room_id: matrix_sdk::ruma::OwnedRoomId,
        is_direct: bool,
        current_user: Option<&matrix_sdk::ruma::UserId>,
        sdk_members: &[matrix_sdk::room::RoomMember],
    ) -> Result<NativeRoomMembersSnapshot, &'static str> {
        let is_two_party_direct = is_direct && sdk_members.len() == 2;
        let mut members = sdk_members
            .iter()
            .map(|member| project_room_member(&room_id, member, is_two_party_direct, current_user))
            .collect::<Result<Vec<_>, _>>()?;
        members.sort_by(|left, right| left.user_id.cmp(&right.user_id));

        Ok(NativeRoomMembersSnapshot {
            session_generation: self.session_generation,
            room_id: room_id.to_string(),
            members,
        })
    }

    async fn joined_members_snapshot_fallback(
        &self,
        room: &Room,
        is_direct: bool,
        current_user: Option<&matrix_sdk::ruma::UserId>,
    ) -> Result<NativeRoomMembersSnapshot, &'static str> {
        let room_id = room.room_id().to_owned();
        let response = self
            .client
            .send(joined_members::v3::Request::new(room_id.clone()))
            .await
            .map_err(|_| "v-rooms-members-read-members-failed")?;
        let is_two_party_direct = is_direct && response.joined.len() == 2;
        let mut members = Vec::with_capacity(response.joined.len());

        for (user_id, member) in response.joined {
            let projected = match room.get_member_no_sync(&user_id).await {
                Ok(Some(cached)) => {
                    project_room_member(&room_id, &cached, is_two_party_direct, current_user)?
                }
                _ => ProductRoomMember {
                    room_id: room_id.to_string(),
                    user_id: user_id.to_string(),
                    display_name: member.display_name,
                    avatar_url: member.avatar_url.map(|url| url.to_string()),
                    membership: Membership::Join,
                    power_level: 0,
                    is_direct_target: is_two_party_direct.then(|| {
                        current_user.is_some_and(|current| current.as_str() != user_id.as_str())
                    }),
                },
            };
            members.push(projected);
        }
        members.sort_by(|left, right| left.user_id.cmp(&right.user_id));

        Ok(NativeRoomMembersSnapshot {
            session_generation: self.session_generation,
            room_id: room_id.to_string(),
            members,
        })
    }

    pub async fn power_levels_snapshot(
        &self,
        room_id: &str,
    ) -> Result<NativeRoomPowerLevelsSnapshot, &'static str> {
        let room = self.members_room(room_id)?;
        let content = read_room_state_content(&room, ROOM_POWER_LEVELS_EVENT_TYPE)
            .await?
            .unwrap_or_else(|| serde_json::json!({}));
        validate_power_levels_snapshot_content(&content)?;
        // The SDK applies the room version's rules (creators outrank every
        // level from v12); a failed load leaves capabilities absent.
        let capabilities = match (room.power_levels().await, self.client.user_id()) {
            (Ok(levels), Some(user_id)) => Some(crate::app::members::room_permission_capabilities(
                &levels, user_id,
            )),
            _ => None,
        };
        Ok(NativeRoomPowerLevelsSnapshot {
            status: crate::dto::WriteAck::Ok,
            session_generation: self.session_generation,
            room_id: room.room_id().to_string(),
            event_type: ROOM_POWER_LEVELS_EVENT_TYPE,
            state_key: "",
            content,
            capabilities,
        })
    }

    pub async fn creators_snapshot(
        &self,
        room_id: &str,
    ) -> Result<NativeRoomCreatorsSnapshot, &'static str> {
        let room = self.members_room(room_id)?;
        let Some(event) = read_room_state_event(&room, ROOM_CREATE_EVENT_TYPE).await? else {
            return Ok(NativeRoomCreatorsSnapshot {
                status: crate::dto::WriteAck::Ok,
                session_generation: self.session_generation,
                room_id: room.room_id().to_string(),
                event_type: ROOM_CREATE_EVENT_TYPE,
                state_key: "",
                creators: Vec::new(),
            });
        };
        let creators = project_room_creators(&event)?;
        Ok(NativeRoomCreatorsSnapshot {
            status: crate::dto::WriteAck::Ok,
            session_generation: self.session_generation,
            room_id: room.room_id().to_string(),
            event_type: ROOM_CREATE_EVENT_TYPE,
            state_key: "",
            creators,
        })
    }

    pub async fn power_level_tags_snapshot(
        &self,
        room_id: &str,
    ) -> Result<NativeRoomPowerLevelTagsSnapshot, &'static str> {
        let room = self.members_room(room_id)?;
        let content = read_room_state_content(&room, ROOM_POWER_LEVEL_TAGS_EVENT_TYPE)
            .await?
            .unwrap_or_else(|| serde_json::json!({}));
        validate_power_level_tags_snapshot_content(&content)?;
        Ok(NativeRoomPowerLevelTagsSnapshot {
            status: crate::dto::WriteAck::Ok,
            session_generation: self.session_generation,
            room_id: room.room_id().to_string(),
            event_type: ROOM_POWER_LEVEL_TAGS_EVENT_TYPE,
            state_key: "",
            content,
        })
    }

    pub async fn get_directory_visibility(
        &self,
        room_id: &str,
        session_generation: u64,
    ) -> Result<MatrixRoomDirectoryVisibilityResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-directory-visibility-requires-session");
        }
        if session_generation == 0 || session_generation != self.session_generation {
            return Err("v-send.r-room-profile-directory-visibility-stale-generation");
        }
        let room_id = parse_directory_visibility_room_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-send.r-room-profile-directory-visibility-room-not-found")?;
        let visibility = room
            .privacy_settings()
            .get_room_visibility()
            .await
            .map_err(|_| "v-send.r-room-profile-directory-visibility-get-sdk-failed")?;
        let visibility = match visibility {
            Visibility::Public => "public",
            Visibility::Private => "private",
            _ => return Err("v-send.r-room-profile-directory-visibility-get-sdk-failed"),
        };
        Ok(MatrixRoomDirectoryVisibilityResult {
            status: crate::dto::WriteAck::Ok,
            room_id: room_id.to_string(),
            session_generation: self.session_generation,
            visibility,
        })
    }

    pub async fn get_retention(
        &self,
        room_id: &str,
        session_generation: u64,
    ) -> Result<MatrixRoomRetentionSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-retention-requires-session");
        }
        if session_generation == 0 || session_generation != self.session_generation {
            return Err("v-send.r-room-profile-retention-stale-generation");
        }
        let room_id = parse_retention_room_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-send.r-room-profile-retention-room-not-found")?;
        // SDK maps unimplemented retention-config to `Ok(None)` (unknown, not forever).
        let (max_lifetime, min_lifetime) = match room.effective_retention(true).await {
            Ok(Some(policy)) => (policy.max_lifetime(), policy.min_lifetime()),
            Ok(None) => (None, None),
            Err(_) => return Err("v-send.r-room-profile-retention-sdk-failed"),
        };
        let shortest = shortest_joined_room_max_lifetime(&self.client).await;
        Ok(retention_snapshot(
            room_id.to_string(),
            self.session_generation,
            max_lifetime,
            min_lifetime,
            shortest,
        ))
    }

    /// What slash commands need to know about a room: the user's
    /// permissions (from the SDK's power levels, with room-version rules)
    /// and whether it is a direct message.
    pub async fn composer_context(
        &self,
        room_id: &str,
    ) -> Result<crate::app::composer::CommandContext, &'static str> {
        let room = self.members_room(room_id)?;
        let capabilities = match (room.power_levels().await, self.client.user_id()) {
            (Ok(levels), Some(user_id)) => Some(crate::app::members::room_permission_capabilities(
                &levels, user_id,
            )),
            _ => None,
        };
        Ok(crate::app::composer::CommandContext {
            capabilities,
            is_direct: room.is_direct().await.unwrap_or(false),
        })
    }

    pub fn own_user_id(&self) -> Option<String> {
        self.client.user_id().map(ToString::to_string)
    }

    /// The joined direct message with exactly `user_id`, if there is one.
    pub fn dm_room_for(&self, user_id: &str) -> Result<Option<String>, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let user_id = parse_room_moderation_user_id(user_id)?;
        Ok(self
            .client
            .get_dm_room(&user_id)
            .filter(|room| room.state() == RoomState::Joined)
            .map(|room| room.room_id().to_string()))
    }

    /// The content of one state event from the local store, or `None` when
    /// the room has none.
    pub async fn state_content(
        &self,
        room_id: &str,
        event_type: &str,
        state_key: &str,
    ) -> Result<Option<serde_json::Value>, &'static str> {
        let room = self.members_room(room_id)?;
        let event = room
            .get_state_event(StateEventType::from(event_type), state_key)
            .await
            .map_err(|_| "v-rooms-members-read-state-failed")?;
        event
            .map(|event| {
                serde_json::to_value(event)
                    .map(|event| event["content"].clone())
                    .map_err(|_| "v-rooms-members-read-state-malformed")
            })
            .transpose()
    }

    pub async fn get_media_preview(
        &self,
        room_id: &str,
        session_generation: u64,
        url: &str,
        ts: Option<u64>,
    ) -> Result<crate::app::media::MatrixMediaPreviewSnapshot, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-media-preview-requires-session");
        }
        if session_generation == 0 || session_generation != self.session_generation {
            return Err("v-send.r-media-preview-stale-generation");
        }
        let room_id = parse_preview_room_id(room_id)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-send.r-media-preview-room-not-found")?;
        crate::app::media::room_media_preview(
            &self.client,
            room.encryption_state(),
            Arc::clone(&self.invite_avatars),
            Arc::clone(&self.preview_cache),
            room_id.as_str(),
            self.session_generation,
            url,
            ts,
        )
        .await
    }

    pub async fn set_directory_visibility(
        &self,
        room_id: &str,
        session_generation: u64,
        visibility: &str,
    ) -> Result<MatrixRoomDirectoryVisibilityWriteResult, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-directory-visibility-requires-session");
        }
        if session_generation == 0 || session_generation != self.session_generation {
            return Err("v-send.r-room-profile-directory-visibility-stale-generation");
        }
        let room_id = parse_directory_visibility_room_id(room_id)?;
        let (native_visibility, requested_visibility) = parse_directory_visibility(visibility)?;
        let room = self
            .client
            .get_room(&room_id)
            .ok_or("v-send.r-room-profile-directory-visibility-room-not-found")?;
        let Some(room_version) = room.version() else {
            return Err("v-send.r-room-profile-directory-visibility-permission-state-unavailable");
        };
        if room_version.rules().is_none() {
            return Err("v-send.r-room-profile-directory-visibility-permission-state-unavailable");
        }
        let power_levels = room.power_levels().await.map_err(|_| {
            "v-send.r-room-profile-directory-visibility-permission-state-unavailable"
        })?;
        let user_id = self
            .client
            .user_id()
            .ok_or("v-send.r-room-profile-directory-visibility-permission-state-unavailable")?;
        if !power_levels.user_can_send_state(user_id, StateEventType::RoomCanonicalAlias) {
            return Err("v-send.r-room-profile-directory-visibility-permission-denied");
        }
        room.privacy_settings()
            .update_room_visibility(native_visibility)
            .await
            .map_err(|_| "v-send.r-room-profile-directory-visibility-set-sdk-failed")?;
        Ok(MatrixRoomDirectoryVisibilityWriteResult {
            status: crate::dto::WriteAck::Ok,
            room_id: room_id.to_string(),
            session_generation: self.session_generation,
            requested_visibility,
        })
    }

    fn profile_room(&self, room_id: &str) -> Result<Room, &'static str> {
        let room_id = parse_profile_room_id(room_id)?;
        self.client
            .get_room(&room_id)
            .ok_or("v-send.r-room-profile-room-not-found")
    }

    fn members_room(&self, room_id: &str) -> Result<Room, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let room_id = parse_room_members_room_id(room_id)?;
        self.client
            .get_room(&room_id)
            .ok_or("v-rooms-members-read-room-not-found")
    }

    fn moderation_room(&self, room_id: &str) -> Result<Room, &'static str> {
        if self.retired.load(Ordering::Acquire) {
            return Err("v-send.r-room-profile-join-rule-requires-session");
        }
        let room_id = parse_room_moderation_room_id(room_id)?;
        self.client
            .get_room(&room_id)
            .ok_or("v-rooms-members-moderation-room-not-found")
    }
}

async fn read_room_state_content(
    room: &Room,
    event_type: &str,
) -> Result<Option<serde_json::Value>, &'static str> {
    read_room_state_event(room, event_type)
        .await
        .map(|event| event.map(|event| event["content"].clone()))
}

async fn read_room_state_event(
    room: &Room,
    event_type: &str,
) -> Result<Option<serde_json::Value>, &'static str> {
    let event = room
        .get_state_event(StateEventType::from(event_type), "")
        .await
        .map_err(|_| "v-rooms-members-read-state-failed")?;
    event
        .map(|event| {
            serde_json::to_value(event).map_err(|_| "v-rooms-members-read-state-malformed")
        })
        .transpose()
}

async fn read_power_level_writeback(
    room: &Room,
    event_type: &str,
) -> Result<serde_json::Value, &'static str> {
    let use_store = event_type == ROOM_POWER_LEVEL_TAGS_EVENT_TYPE
        && power_level_tags_readback_source(room.encryption_state().is_state_encrypted())
            == PowerLevelTagsReadbackSource::Store;
    if use_store {
        return read_room_state_content(room, event_type)
            .await?
            .ok_or("v-rooms-power-levels-readback-failed");
    }
    room.client()
        .send(get_state_event_for_key::v3::Request::new(
            room.room_id().to_owned(),
            StateEventType::from(event_type),
            String::new(),
        ))
        .await
        .map_err(|_| "v-rooms-power-levels-readback-failed")?
        .into_content()
        .deserialize_as_unchecked::<serde_json::Value>()
        .map_err(|_| "v-rooms-power-levels-readback-malformed")
}

fn parse_state_event_type(event_type: &str) -> Result<&str, &'static str> {
    let event_type = event_type.trim();
    if event_type.is_empty()
        || event_type.len() > 255
        || event_type.chars().any(char::is_whitespace)
    {
        return Err("v-rooms-state-event-invalid-type");
    }
    Ok(event_type)
}

fn parse_state_event_key(state_key: &str) -> Result<&str, &'static str> {
    if state_key.len() > 255 || state_key.chars().any(|ch| ch == '\n' || ch == '\r') {
        return Err("v-rooms-state-event-invalid-key");
    }
    Ok(state_key)
}

fn validate_state_event_content(content: &serde_json::Value) -> Result<(), &'static str> {
    if !content.is_object() {
        return Err("v-rooms-state-event-invalid-content");
    }
    let bytes = serde_json::to_vec(content).map_err(|_| "v-rooms-state-event-invalid-content")?;
    if bytes.len() > crate::transport::MAX_ENVELOPE_PAYLOAD_JSON_BYTES {
        return Err("v-rooms-state-event-invalid-content");
    }
    Ok(())
}

fn parse_join_rule_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    if room_id.is_empty()
        || room_id.len() > 512
        || room_id.trim() != room_id
        || room_id.chars().any(char::is_whitespace)
        || !room_id.starts_with('!')
    {
        return Err("v-send.r-room-profile-join-rule-invalid");
    }
    room_id
        .parse()
        .map_err(|_| "v-send.r-room-profile-join-rule-invalid")
}

fn parse_join_rule_allow_rooms(
    allow_room_ids: Option<&[String]>,
) -> Result<Vec<AllowRule>, &'static str> {
    allow_room_ids
        .unwrap_or(&[])
        .iter()
        .map(|room_id| parse_join_rule_room_id(room_id).map(AllowRule::room_membership))
        .collect()
}

fn parse_join_rule_write(
    join_rule: &str,
    allow_room_ids: Option<&[String]>,
) -> Result<JoinRule, &'static str> {
    let allow = parse_join_rule_allow_rooms(allow_room_ids)?;
    match join_rule {
        "public" => Ok(JoinRule::Public),
        "invite" => Ok(JoinRule::Invite),
        "knock" => Ok(JoinRule::Knock),
        "restricted" => Ok(JoinRule::Restricted(Restricted::new(allow))),
        "knock_restricted" => Ok(JoinRule::KnockRestricted(Restricted::new(allow))),
        _ => Err("v-send.r-room-profile-join-rule-invalid"),
    }
}

fn parse_profile_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    OwnedRoomId::try_from(room_id.trim()).map_err(|_| "d0.4-send-invalid-room-id")
}

fn parse_room_leave_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    room_id
        .trim()
        .parse()
        .map_err(|_| "v-rooms-room-leave-invalid-room")
}

fn parse_room_favorite_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    room_id
        .trim()
        .parse()
        .map_err(|_| "v-rooms-room-favorite-invalid-room")
}

mod extras;
pub use extras::{
    NativeBulkRedactRequest, NativeBulkRedactResult, NativeMutualRooms, NativeMutualRoomsRequest,
    NativeRoomAliasAvailability, NativeRoomAliasCheck, NativeRoomAliasCreateRequest,
    NativeRoomAliasRequest, NativeRoomIdRequest, NativeRoomLocalAliases, NativeRoomUpgradeRequest,
    NativeRoomUpgradeResult,
};

#[cfg(test)]
mod favorite_id_tests {
    use super::parse_room_favorite_id;

    #[test]
    fn favorite_room_id_must_be_a_matrix_room_id() {
        assert_eq!(
            parse_room_favorite_id("not-a-room").unwrap_err(),
            "v-rooms-room-favorite-invalid-room"
        );
        assert_eq!(
            parse_room_favorite_id("  !room:example.org  ")
                .unwrap()
                .as_str(),
            "!room:example.org"
        );
    }
}

fn parse_room_join_target(room_id_or_alias: &str) -> Result<OwnedRoomOrAliasId, &'static str> {
    room_id_or_alias
        .trim()
        .parse()
        .map_err(|_| "v-rooms-room-join-invalid-room")
}

fn parse_room_moderation_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    room_id
        .trim()
        .parse()
        .map_err(|_| "v-rooms-members-moderation-invalid-room")
}

fn parse_room_moderation_user_id(user_id: &str) -> Result<OwnedUserId, &'static str> {
    user_id
        .trim()
        .parse()
        .map_err(|_| "v-rooms-members-moderation-invalid-user")
}

fn parse_room_moderation_power_level(power_level: i64) -> Result<Int, &'static str> {
    power_level
        .try_into()
        .map_err(|_| "v-rooms-members-moderation-invalid-power-level")
}

fn parse_power_level_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    if room_id.is_empty() || room_id.trim() != room_id {
        return Err("v-rooms-power-levels-invalid-room");
    }
    room_id
        .parse()
        .map_err(|_| "v-rooms-power-levels-invalid-room")
}

fn normalize_moderation_reason(reason: Option<String>) -> Option<String> {
    reason
        .map(|value| value.trim().to_owned())
        .filter(|value| !value.is_empty())
}

fn parse_room_join_via_servers(
    via_servers: Option<&[String]>,
) -> Result<Vec<OwnedServerName>, &'static str> {
    via_servers
        .unwrap_or_default()
        .iter()
        .map(|server| {
            server
                .trim()
                .parse()
                .map_err(|_| "v-rooms-room-join-invalid-via-server")
        })
        .collect()
}

fn parse_directory_visibility_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    room_id
        .parse()
        .map_err(|_| "v-send.r-room-profile-directory-visibility-invalid")
}

fn parse_retention_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    room_id
        .parse()
        .map_err(|_| "v-send.r-room-profile-retention-invalid")
}

fn parse_preview_room_id(room_id: &str) -> Result<OwnedRoomId, &'static str> {
    room_id
        .parse()
        .map_err(|_| "v-send.r-media-preview-invalid")
}

fn parse_directory_visibility(
    visibility: &str,
) -> Result<(Visibility, &'static str), &'static str> {
    match visibility {
        "public" => Ok((Visibility::Public, "public")),
        "private" => Ok((Visibility::Private, "private")),
        _ => Err("v-send.r-room-profile-directory-visibility-invalid"),
    }
}

fn parse_room_name(name: &str) -> Result<String, &'static str> {
    let trimmed = name.trim();
    if trimmed.chars().count() > 255 {
        return Err("v-send.r-room-profile-name-too-long");
    }
    Ok(trimmed.to_owned())
}

fn parse_room_topic(topic: &str) -> Result<String, &'static str> {
    let trimmed = topic.trim();
    if trimmed.chars().count() > 2_048 {
        return Err("v-send.r-room-profile-topic-too-long");
    }
    Ok(trimmed.to_owned())
}

fn parse_avatar_mxc(mxc: &str) -> Result<Option<OwnedMxcUri>, &'static str> {
    let trimmed = mxc.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }
    if !trimmed.starts_with("mxc://") {
        return Err("v-send.r-avatar-invalid-mxc");
    }
    let owned = OwnedMxcUri::from(trimmed);
    if owned.as_str().matches('/').count() < 3 {
        return Err("v-send.r-avatar-invalid-mxc");
    }
    Ok(Some(owned))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn project_join_rule_is_closed_and_fail_closed() {
        let cases = [
            (JoinRule::Public, Some("public")),
            (JoinRule::Knock, Some("knock")),
            (JoinRule::Invite, Some("invite")),
            (JoinRule::Restricted(Default::default()), Some("restricted")),
            (
                JoinRule::KnockRestricted(Default::default()),
                Some("knock_restricted"),
            ),
            (JoinRule::Private, Some("private")),
        ];
        for (rule, expected) in cases {
            assert_eq!(project_join_rule(&rule), expected);
        }

        let custom = serde_json::from_value::<JoinRule>(json!({
            "join_rule": "org.example.custom"
        }))
        .expect("custom join rule is representable by Ruma");
        assert_eq!(project_join_rule(&custom), None);
    }

    #[test]
    fn parse_join_rule_write_maps_closed_vocabulary_and_allow_rooms() {
        assert_eq!(
            parse_join_rule_write("public", None).unwrap(),
            JoinRule::Public
        );
        assert_eq!(
            parse_join_rule_write("invite", None).unwrap(),
            JoinRule::Invite
        );
        assert_eq!(
            parse_join_rule_write("knock", None).unwrap(),
            JoinRule::Knock
        );
        let restricted =
            parse_join_rule_write("restricted", Some(&["!space:example.org".to_owned()])).unwrap();
        match restricted {
            JoinRule::Restricted(rules) => {
                assert_eq!(rules.allow.len(), 1);
                match &rules.allow[0] {
                    AllowRule::RoomMembership(membership) => {
                        assert_eq!(membership.room_id.as_str(), "!space:example.org");
                    }
                    other => panic!("expected room membership allow, got {other:?}"),
                }
            }
            other => panic!("expected restricted, got {other:?}"),
        }
        let knock_restricted = parse_join_rule_write("knock_restricted", Some(&[])).unwrap();
        match knock_restricted {
            JoinRule::KnockRestricted(rules) => assert!(rules.allow.is_empty()),
            other => panic!("expected knock_restricted, got {other:?}"),
        }
        assert_eq!(
            parse_join_rule_write("private", None).unwrap_err(),
            "v-send.r-room-profile-join-rule-invalid"
        );
        assert_eq!(
            parse_join_rule_write("custom", None).unwrap_err(),
            "v-send.r-room-profile-join-rule-invalid"
        );
        assert_eq!(
            parse_join_rule_write("restricted", Some(&["not-a-room".to_owned()])).unwrap_err(),
            "v-send.r-room-profile-join-rule-invalid"
        );
    }
}
