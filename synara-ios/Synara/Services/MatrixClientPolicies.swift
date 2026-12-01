import Foundation
import SynaraCore

enum CryptoVerificationPresentationPolicy {
    static func allowsInteractiveDismiss(_ state: CryptoVerificationState?) -> Bool {
        state?.isTerminal == true
    }

}

enum SecuritySettingsVerificationPolicy {
    /// A stale signature cannot be fixed by verifying again; Security says
    /// what does instead of offering the dead end.
    static func showsVerifyThisDevice(_ status: SessionCryptoStatus) -> Bool {
        status.verification != .verified && status.verificationDetail != .staleSignature
    }

    static func enablesVerifyThisDevice(_ status: SessionCryptoStatus) -> Bool {
        showsVerifyThisDevice(status) && status.hasDevicesToVerifyAgainst == true
    }

    /// Why this device is not verified, when Core knows.
    static func detailMessage(_ status: SessionCryptoStatus) -> String? {
        guard status.verification != .verified else { return nil }
        switch status.verificationDetail {
        case .staleSignature:
            return SharedCoreDevicesLive.ownStaleSignatureMessage
        case .repairFailed:
            return SharedCoreDevicesLive.ownRepairFailedMessage
        case .none:
            return nil
        }
    }

    /// The verification sheet's finished state. Matching codes do not by
    /// themselves sign this session.
    static func finishedDetail(_ status: SessionCryptoStatus) -> String {
        if status.verification == .verified {
            return String(localized: "The codes matched on both devices. This device is verified for encrypted conversations.")
        }
        return detailMessage(status)
            ?? String(localized: "The codes matched on both devices. This device’s verified status is not confirmed yet. Check Security settings if it does not update.")
    }

    static func availabilityMessage(_ status: SessionCryptoStatus) -> String {
        switch status.hasDevicesToVerifyAgainst {
        case true:
            return String(localized: "Compare emoji or number codes with another verified session. Synara does not mark this device verified until both sides confirm.")
        case false:
            return String(localized: "No eligible verified session is available yet. Open Synara or Element on a device that already verified this account, then refresh.")
        case nil:
            return String(localized: "Synara could not check eligible verified sessions. Check your connection and retry.")
        }
    }
}

enum RoomUnreadPresentation {
    static func make(
        membership: RoomSummary.Membership,
        numUnreadMessages: UInt64 = 0,
        numUnreadNotifications: UInt64 = 0,
        numUnreadMentions: UInt64 = 0,
        isMarkedUnread: Bool = false
    ) -> (unreadCount: Int, hasHighlight: Bool) {
        let coreMembership: SynaraCore.RoomUnreadMembership
        switch membership {
        case .joined:
            coreMembership = .joined
        case .invited:
            coreMembership = .invited
        }

        let projection = SynaraCore.roomUnreadPresentation(
            membership: coreMembership,
            numUnreadMessages: numUnreadMessages,
            numUnreadNotifications: numUnreadNotifications,
            numUnreadMentions: numUnreadMentions,
            isMarkedUnread: isMarkedUnread
        )
        return (Int(projection.unreadCount), projection.hasHighlight)
    }
}

