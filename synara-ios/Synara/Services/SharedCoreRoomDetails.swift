import Foundation
import SynaraCore

/// P4-S22 map of privacy-safe SharedCore room snapshots to product details.
///
/// Uses existing list / members / power-level / join-rule / invite reads
/// only. Topic and encryption come from the invite snapshot when the
/// room is an invite; joined-room topic is not on the list DTO. Avatar
/// is an `mxc://` string. Notification mode comes from the Core snapshot.
/// This is not iOS-on-engine and not P4 acceptance.
enum SharedCoreRoomDetails {
    struct RoomRow {
        let roomId: String
        let name: String?
        let canonicalAlias: String?
        let avatarUrl: String?
    }

    struct MemberRow {
        let userId: String
        let displayName: String?
        let membership: RoomMembershipDto
        let powerLevel: Int
    }

    static func details(
        roomID: String,
        ownUserID: String?,
        room: RoomRow?,
        members: [MemberRow],
        powerLevelsJSON: String?,
        capabilities: RoomPermissionCapabilitiesDto? = nil,
        joinRule: String?,
        topic: String?,
        encryptionStatus: SynaraRoomEncryptionStatus,
        notificationMode: SynaraRoomNotificationMode = .default
    ) -> RoomDetails {
        let power = powerSummary(
            ownUserID: ownUserID,
            members: members,
            powerLevelsJSON: powerLevelsJSON,
            capabilities: capabilities
        )
        let aliases = [room?.canonicalAlias]
            .compactMap { $0 }
            .filter { $0.isEmpty == false }
        return RoomDetails(
            roomID: roomID,
            name: room?.name ?? room?.canonicalAlias ?? roomID,
            topic: topic,
            aliases: aliases,
            encryptionStatus: encryptionStatus,
            isPublic: joinRule.map { $0 == "public" },
            memberCount: members.filter { $0.membership == .join }.count,
            canInvite: power?.canInvite ?? false,
            canEditName: power?.canEditName ?? false,
            canEditTopic: power?.canEditTopic ?? false,
            canEditAvatar: power?.canEditAvatar ?? false,
            canEditAliases: capabilities?.canChangeCanonicalAlias ?? false,
            powerLevels: power,
            notificationMode: notificationMode,
            avatarURL: room?.avatarUrl,
            members: members.map {
                RoomMemberSummary(
                    userID: $0.userId,
                    displayName: $0.displayName,
                    membership: $0.membership,
                    powerLevel: $0.powerLevel
                )
            },
            joinRule: joinRule
        )
    }

    static func notificationMode(_ raw: String?) -> SynaraRoomNotificationMode {
        switch raw {
        case "all":
            return .allMessages
        case "mentions":
            return .mentionsOnly
        case "mute":
            return .mute
        default:
            return .default
        }
    }

    static func wireNotificationMode(_ mode: SynaraRoomNotificationMode) -> String {
        switch mode {
        case .default:
            return "default"
        case .allMessages:
            return "all"
        case .mentionsOnly:
            return "mentions"
        case .mute:
            return "mute"
        }
    }

    /// Raw levels come from the power-levels JSON for display. What the
    /// signed-in user may do comes only from Core's capabilities, which apply
    /// the room version's rules (creators outrank every level from v12).
    /// Without capabilities every permission is denied.
    static func powerSummary(
        ownUserID: String?,
        members: [MemberRow],
        powerLevelsJSON: String?,
        capabilities: RoomPermissionCapabilitiesDto?
    ) -> RoomPowerLevelSummary? {
        let ownMemberLevel = ownUserID.flatMap { id in
            members.first(where: { $0.userId == id }).map { Int64($0.powerLevel) }
        }
        guard let parsed = SynaraCore.parseRoomPowerLevelsPresentation(
            powerLevelsJson: powerLevelsJSON,
            ownUserId: ownUserID,
            ownMemberPowerLevel: ownMemberLevel
        ) else {
            return nil
        }
        let ownUserLevel = capabilities.map { $0.ownPowerLevel ?? Int64.max } ?? parsed.ownUserLevel
        return RoomPowerLevelSummary(
            ownUserLevel: ownUserLevel,
            usersDefault: parsed.usersDefault,
            eventsDefault: parsed.eventsDefault,
            stateDefault: parsed.stateDefault,
            invite: parsed.invite,
            kick: parsed.kick,
            ban: parsed.ban,
            redact: parsed.redact,
            roomName: parsed.roomName,
            roomTopic: parsed.roomTopic,
            roomAvatar: parsed.roomAvatar,
            canInvite: capabilities?.canInvite ?? false,
            canKick: capabilities?.canKick ?? false,
            canBan: capabilities?.canBan ?? false,
            canRedactOther: capabilities?.canRedactOthers ?? false,
            canEditName: capabilities?.canChangeName ?? false,
            canEditTopic: capabilities?.canChangeTopic ?? false,
            canEditAvatar: capabilities?.canChangeAvatar ?? false,
            canEditPowerLevels: capabilities?.canChangePowerLevels ?? false,
            isCreator: capabilities?.isCreator ?? false
        )
    }
}
