import Foundation
import SynaraCore

/// P4-S34 map of privacy-safe SharedCore device snapshot rows to Settings.
///
/// Uses the existing device snapshot only. No keys, tokens, or IP echo on
/// the product row. This is not iOS-on-engine and not P4 acceptance.
struct SharedCoreSessionDevice: Equatable, Identifiable {
    let id: String
    let displayName: String
    let isCurrent: Bool
    let trust: DeviceTrustDto
    let lastSeenTs: UInt64?
    let isCrossSignedByOwner: Bool
    let firstSeenTs: UInt64?
    let ed25519Fingerprint: String?
    /// The homeserver holds a signature on this session that does not verify
    /// and cannot be replaced; only a new session gets out of it.
    var staleSignature: Bool = false
    /// The snapshot's own-device verification. The current row's label follows
    /// it, as Security does: a device always trusts itself locally.
    var ownVerification: OwnDeviceVerificationDto? = nil

    /// The trust the row shows. Only cross-signed reads Verified.
    var displayTrust: DeviceTrustDto {
        SharedCoreDevicesLive.rowTrust(isCurrent: isCurrent, trust: trust, ownVerification: ownVerification)
    }

    var trustDisplayName: String {
        staleSignature
            ? SharedCoreDevicesLive.notVerifiedDisplayName
            : SharedCoreDevicesLive.trustDisplayName(displayTrust)
    }

    /// The line under the label that explains "Not verified", if any.
    var trustDetail: String? {
        if staleSignature {
            return isCurrent
                ? SharedCoreDevicesLive.ownStaleSignatureMessage
                : SharedCoreDevicesLive.otherStaleSignatureMessage
        }
        if displayTrust == .verifiedLocallyOnly {
            return SharedCoreDevicesLive.verifiedLocallyOnlyMessage
        }
        return nil
    }
}

enum SharedCoreDevicesLive {
    static func devices(
        deviceId: String,
        displayName: String?,
        isCurrent: Bool,
        trust: DeviceTrustDto,
        lastSeenTs: UInt64? = nil,
        isCrossSignedByOwner: Bool = false,
        firstSeenTs: UInt64? = nil,
        ed25519Fingerprint: String? = nil,
        staleSignature: Bool = false,
        ownVerification: OwnDeviceVerificationDto? = nil
    ) -> SharedCoreSessionDevice {
        let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fingerprint = ed25519Fingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SharedCoreSessionDevice(
            id: deviceId,
            displayName: name.isEmpty ? deviceId : name,
            isCurrent: isCurrent,
            trust: trust,
            lastSeenTs: lastSeenTs,
            isCrossSignedByOwner: isCrossSignedByOwner,
            firstSeenTs: firstSeenTs,
            ed25519Fingerprint: (fingerprint?.isEmpty == false) ? fingerprint : nil,
            staleSignature: staleSignature,
            ownVerification: isCurrent ? ownVerification : nil
        )
    }

    static func rowTrust(
        isCurrent: Bool,
        trust: DeviceTrustDto,
        ownVerification: OwnDeviceVerificationDto?
    ) -> DeviceTrustDto {
        guard isCurrent else { return trust }
        switch trust {
        case .noEncryption, .dehydrated:
            return trust
        case .verified, .verifiedLocallyOnly, .verifiedByCertificate, .unverified:
            break
        }
        switch ownVerification {
        case .verified:
            return .verified
        case .unverified:
            return .unverified
        case .unknown, nil:
            return trust == .verified ? .verified : .unverified
        }
    }

    static var notVerifiedDisplayName: String { String(localized: "Not verified") }

    static var verifiedLocallyOnlyMessage: String {
        String(localized: "Codes matched on this device, but this session is not signed by your identity.")
    }

    static var otherStaleSignatureMessage: String {
        String(localized: "Your homeserver holds an outdated signature for this session. Sign it out and sign in again there.")
    }

    static var ownStaleSignatureMessage: String {
        String(localized: "This session can't be verified. Your homeserver holds an outdated signature for it. Sign out and sign in again to create a new session.")
    }

    static var ownRepairFailedMessage: String {
        String(localized: "This session holds your account's keys but could not finish verifying itself. It will try again; check your connection.")
    }

    /// Verified means cross-signed (the SDK's meaning). Codes compared on one
    /// device alone sign nothing, so `verifiedLocallyOnly` is not verified.
    static func trustDisplayName(_ trust: DeviceTrustDto) -> String {
        switch trust {
        case .verified:
            return String(localized: "Verified")
        case .verifiedLocallyOnly:
            return String(localized: "Not verified")
        case .verifiedByCertificate:
            return String(localized: "Verified (certificate)")
        case .unverified:
            return String(localized: "Unverified")
        case .dehydrated:
            return String(localized: "Backup device")
        case .noEncryption:
            return String(localized: "Not encrypted")
        }
    }

    static func lastActivityDisplay(lastSeenTs: UInt64?, now: Date = Date()) -> String? {
        relativeTimestamp(timestampMs: lastSeenTs, now: now).map { relative in
            String(localized: "Last activity \(relative)")
        }
    }

    static func firstSeenDisplay(firstSeenTs: UInt64?, now: Date = Date()) -> String? {
        relativeTimestamp(timestampMs: firstSeenTs, now: now).map { relative in
            String(localized: "First seen \(relative)")
        }
    }

    private static func relativeTimestamp(timestampMs: UInt64?, now: Date) -> String? {
        guard let timestampMs else { return nil }
        let seconds = TimeInterval(timestampMs) / 1000
        guard seconds.isFinite, seconds > 0 else { return nil }
        let date = Date(timeIntervalSince1970: seconds)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
