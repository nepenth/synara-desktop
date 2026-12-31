import Combine
import Foundation
import SynaraCore
import UserNotifications

enum SessionState: Equatable {
    case signedOut
    case signedIn(AuthenticatedSession)
}

struct AuthenticatedSession: Codable, Equatable {
    let userID: String
    let deviceID: String
    let homeserverURL: URL
    let accessToken: String
    let refreshToken: String?
    let slidingSyncVersion: String
    let sdkStoreID: String?

    init(
        userID: String,
        deviceID: String,
        homeserverURL: URL,
        accessToken: String,
        refreshToken: String? = nil,
        slidingSyncVersion: String = "native",
        sdkStoreID: String? = nil
    ) {
        self.userID = userID
        self.deviceID = deviceID
        self.homeserverURL = homeserverURL
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.slidingSyncVersion = slidingSyncVersion
        self.sdkStoreID = sdkStoreID
    }
}

enum MatrixSyncStatus: Equatable {
    case stopped
    case starting
    case syncing
    case connected
    case reconnecting
    case disconnected
    case restoreFailed
    case failed(String)

    var description: String {
        ConnectionStatusCopy.banner(self)
    }
}

enum OwnProfileWriteStatus: Equatable {
    case updated
    case rateLimited
    case failed

    /// The profile field a write changed; each has whole-sentence copy.
    enum Field {
        case avatar
        case displayName
    }

    func message(for field: Field) -> String {
        switch (self, field) {
        case (.updated, .avatar): return String(localized: "Avatar updated.")
        case (.updated, .displayName): return String(localized: "Display name updated.")
        case (.rateLimited, _):
            return String(localized: "The homeserver is limiting profile changes. Please try again shortly.")
        case (.failed, .avatar): return String(localized: "Could not update avatar.")
        case (.failed, .displayName): return String(localized: "Could not update display name.")
        }
    }
}

/// The account push rules behind Settings → Notifications.
protocol PushRuleSettingsServicing: AnyObject {
    func pushRulesSnapshot() async -> SynaraPushRulesSnapshot?
    func setPushRuleDefault(encrypted: Bool, oneToOne: Bool, mode: String) async -> Bool
    func setPushRuleMention(ruleID: String, enabled: Bool) async -> Bool
    func addPushKeyword(_ keyword: String) async -> Bool
    func removePushKeyword(_ keyword: String) async -> Bool
}

protocol MatrixClientServicing: PushRuleSettingsServicing {
    var syncStatusDescription: String { get }
    var syncStatus: MatrixSyncStatus { get }

    func start(session: AuthenticatedSession) async
    func warmSync(session: AuthenticatedSession) async
    /// Best-effort authenticated homeserver logout using an already-loaded
    /// client. Must not create or repair a crypto store during local wipe.
    func revokeServerSession(_ session: AuthenticatedSession) async -> Bool
    func forgetPersistedSession(_ session: AuthenticatedSession) async throws
    func stop() async
    /// Synchronously records UIKit's foreground authority before any queued
    /// startup or shutdown task can touch the native stores.
    func setForegroundActive(_ active: Bool)
    func pauseForBackground() async
    func resumeFromForeground(session: AuthenticatedSession) async
    func syncForBackgroundNotification(session: AuthenticatedSession) async -> Bool
    /// Runs one Matrix mutation while the app is not foreground, then returns
    /// the native stores to their suspended state. Returns false when the
    /// session could not be opened or `operation` failed.
    func performBackgroundMutation(
        session: AuthenticatedSession,
        _ operation: @escaping () async -> Bool
    ) async -> Bool
    /// Stop the local client and delete this account's local data and keys
    /// from the device. Only a confirmed Log Out supplies `confirmation`.
    func deleteAccountLocalData(for session: AuthenticatedSession?, confirmation: ConfirmedSignOut) async
    /// Optional, display-only readback. It must not affect SDK lifecycle or
    /// session/credential ownership.
    func coreSessionIdentity() async -> CoreSessionIdentity?
    func presence(userID: String) async -> SharedCorePresence?
    func setOwnPresence(_ state: String) async -> Bool
    func rtcTransportsSnapshot() async -> SharedCoreRtcTransportsSnapshot?
    func rtcTransportsRefresh() async -> SharedCoreRtcTransportsSnapshot?
    func userStatus(userID: String) async -> SharedCoreUserStatusSnapshot?
    func setOwnUserStatus(emoji: String, text: String) async -> Bool
    func clearOwnUserStatus() async -> Bool
    func ownProfile() async -> SharedCoreOwnProfileInfo?
    func setOwnDisplayName(_ displayName: String) async -> Bool
    func setOwnDisplayNameStatus(_ displayName: String) async -> OwnProfileWriteStatus
    func uploadOwnAvatar(payload: Data, mimeType: String) async -> Bool
    func uploadOwnAvatarStatus(payload: Data, mimeType: String) async -> OwnProfileWriteStatus
    func setOutgoingTyping(roomID: String, typing: Bool) async
    /// The `io.element.recent_emoji` list shared with desktop; nil on failure.
    func recentEmoji() async -> [SharedCoreRecentEmojiEntry]?
    /// Records one use the way desktop does; the list as written, nil on failure.
    func recordRecentEmoji(_ emoji: String) async -> [SharedCoreRecentEmojiEntry]?
    func ignoredUserIDs() async -> [String]
    func ignoreUser(_ userID: String) async -> Bool
    func unignoreUser(_ userID: String) async -> Bool
    func agentNotificationPreferences() async throws -> SynaraAgentNotificationPreferences
    func agentNotificationEventAllowed(roomID: String, eventID: String, session: AuthenticatedSession) async -> Bool
    func agentNotificationPreferenceUpdates() -> AsyncStream<Void>
    func setAgentNotificationPreferences(_ preferences: SynaraAgentNotificationPreferences) async throws -> SynaraAgentNotificationPreferences
    func liveVoiceSettingsSnapshot() async -> LiveVoiceSyncedSettings?
    func setLiveVoiceSettings(_ settings: LiveVoiceSyncedSettings) async throws -> LiveVoiceSyncedSettings
    func liveVoiceTokenSave(_ token: String) async throws -> LiveVoiceTokenSyncState
    func liveVoiceTokenClear() async throws -> LiveVoiceTokenSyncState
    func liveVoiceTokenPull() async -> LiveVoiceTokenPullDto?
    func liveVoiceAccountDataUpdates() -> AsyncStream<String>
    func threepidEmails() async -> [String]
    func deleteThreepidEmail(_ address: String) async -> Bool
    func requestThreepidEmailToken(_ email: String) async -> Bool
    func addThreepidEmail() async -> ThreepidAddStatusDto?
    func addThreepidEmailPassword(_ password: String) async -> ThreepidAddStatusDto?
}

struct SynaraPushRuleMentions: Equatable {
    var userMention: Bool
    var displayName: Bool
    var userName: Bool
    var roomMention: Bool
    var atRoom: Bool
}

struct SynaraPushRulesSnapshot: Equatable {
    var dm: String
    var dmEncrypted: String
    var group: String
    var groupEncrypted: String
    var mentions: SynaraPushRuleMentions
    var keywords: [String]
}

extension MatrixClientServicing {
    func liveVoiceSettingsSnapshot() async -> LiveVoiceSyncedSettings? {
        nil
    }

    func setLiveVoiceSettings(_ settings: LiveVoiceSyncedSettings) async throws -> LiveVoiceSyncedSettings {
        settings
    }

    func liveVoiceTokenSave(_ token: String) async throws -> LiveVoiceTokenSyncState {
        _ = token
        return .localOnly
    }

    func liveVoiceTokenClear() async throws -> LiveVoiceTokenSyncState {
        .none
    }

    func liveVoiceTokenPull() async -> LiveVoiceTokenPullDto? {
        nil
    }

    func liveVoiceAccountDataUpdates() -> AsyncStream<String> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    func setOwnDisplayNameStatus(_ displayName: String) async -> OwnProfileWriteStatus {
        await setOwnDisplayName(displayName) ? .updated : .failed
    }

    func uploadOwnAvatarStatus(payload: Data, mimeType: String) async -> OwnProfileWriteStatus {
        await uploadOwnAvatar(payload: payload, mimeType: mimeType) ? .updated : .failed
    }

    func forgetPersistedSession(_ session: AuthenticatedSession) async throws {
        _ = session
    }

    func coreSessionIdentity() async -> CoreSessionIdentity? {
        nil
    }

    func presence(userID: String) async -> SharedCorePresence? {
        _ = userID
        return nil
    }

    func setOwnPresence(_ state: String) async -> Bool {
        _ = state
        return false
    }

    func rtcTransportsSnapshot() async -> SharedCoreRtcTransportsSnapshot? {
        nil
    }

    func rtcTransportsRefresh() async -> SharedCoreRtcTransportsSnapshot? {
        nil
    }

    func userStatus(userID: String) async -> SharedCoreUserStatusSnapshot? {
        _ = userID
        return nil
    }

    func setOwnUserStatus(emoji: String, text: String) async -> Bool {
        _ = emoji
        _ = text
        return false
    }

    func clearOwnUserStatus() async -> Bool {
        false
    }

    func ownProfile() async -> SharedCoreOwnProfileInfo? {
        nil
    }

    func setOwnDisplayName(_ displayName: String) async -> Bool {
        _ = displayName
        return false
    }

    func uploadOwnAvatar(payload: Data, mimeType: String) async -> Bool {
        _ = payload
        _ = mimeType
        return false
    }

    func setOutgoingTyping(roomID: String, typing: Bool) async {
        _ = roomID
        _ = typing
    }

    func recentEmoji() async -> [SharedCoreRecentEmojiEntry]? {
        nil
    }

    func recordRecentEmoji(_ emoji: String) async -> [SharedCoreRecentEmojiEntry]? {
        _ = emoji
        return nil
    }

    func ignoredUserIDs() async -> [String] { [] }
    func ignoreUser(_ userID: String) async -> Bool {
        _ = userID
        return false
    }
    func unignoreUser(_ userID: String) async -> Bool {
        _ = userID
        return false
    }
    func pushRulesSnapshot() async -> SynaraPushRulesSnapshot? { nil }
    func setPushRuleDefault(encrypted: Bool, oneToOne: Bool, mode: String) async -> Bool {
        _ = encrypted
        _ = oneToOne
        _ = mode
        return false
    }
    func setPushRuleMention(ruleID: String, enabled: Bool) async -> Bool {
        _ = ruleID
        _ = enabled
        return false
    }
    func addPushKeyword(_ keyword: String) async -> Bool {
        _ = keyword
        return false
    }
    func removePushKeyword(_ keyword: String) async -> Bool {
        _ = keyword
        return false
    }
    func threepidEmails() async -> [String] { [] }
    func deleteThreepidEmail(_ address: String) async -> Bool {
        _ = address
        return false
    }
    func requestThreepidEmailToken(_ email: String) async -> Bool {
        _ = email
        return false
    }
    func addThreepidEmail() async -> ThreepidAddStatusDto? { nil }
    func addThreepidEmailPassword(_ password: String) async -> ThreepidAddStatusDto? {
        _ = password
        return nil
    }
}

protocol PushServicing {
    var isRegistrationAvailable: Bool { get }
    var isRegistered: Bool { get }
    var tokenSnippet: String? { get }
    var registrationStateDescription: String { get }
    var pushGatewayURL: String? { get }

    func beginRegistration()
    func handleDeviceToken(_ tokenData: Data)
    func handleRegistrationFailure()
    @discardableResult
    func clearRegistrationState() async -> Bool
    func completeRegistrationTeardown()
    func cancelRegistrationTeardown()
    func resumeRegistrationLifecycle()
    func configure(with session: AuthenticatedSession)
    func route(from notificationPayload: [AnyHashable: Any]) -> AppRoute?
    func resolveRoute(from notificationPayload: [AnyHashable: Any]) async -> AppRoute?
    func parseBadgeCount(from notificationPayload: [AnyHashable: Any]) -> Int?
    func applyAppIconBadge(_ count: Int)
    /// Removes delivered notifications of rooms that no longer need attention.
    func removeDeliveredNotifications(forRoomIDs roomIDs: Set<String>)
    /// Removes delivered room notifications, preserving local notices such as
    /// failed background approval sends.
    func removeAllDeliveredRoomNotifications()
    /// Removes delivered notifications for resolved events (e.g. decided approvals).
    func removeDeliveredNotifications(forEventIDs eventIDs: Set<String>)
}

enum NotificationPermissionStatus: Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case unavailable

    var displayName: String {
        switch self {
        case .notDetermined:
            return String(localized: "Not Requested")
        case .denied:
            return String(localized: "Denied")
        case .authorized:
            return String(localized: "Authorized")
        case .provisional:
            return String(localized: "Provisional")
        case .ephemeral:
            return String(localized: "Ephemeral")
        case .unavailable:
            return String(localized: "Unavailable")
        }
    }

    var allowsPushRegistration: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined, .denied, .unavailable:
            return false
        }
    }

    var detail: String {
        switch self {
        case .notDetermined:
            return String(localized: "Notifications can be enabled for room and agent alerts.")
        case .denied:
            return String(localized: "Enable notifications in iOS Settings to receive alerts.")
        case .authorized:
            return String(localized: "Notifications are enabled.")
        case .provisional:
            return String(localized: "Notifications can be delivered quietly.")
        case .ephemeral:
            return String(localized: "Notifications are temporarily available for this session.")
        case .unavailable:
            return String(localized: "Notifications are unavailable on this device.")
        }
    }

    static func map(_ authorizationStatus: UNAuthorizationStatus) -> NotificationPermissionStatus {
        switch authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .authorized:
            return .authorized
        case .provisional:
            return .provisional
        case .ephemeral:
            return .ephemeral
        @unknown default:
            return .unavailable
        }
    }
}

protocol NotificationPermissionServicing {
    func currentStatus() async -> NotificationPermissionStatus
    func requestAuthorization() async -> NotificationPermissionStatus
}

enum SynaraRoomEncryptionStatus: Equatable {
    case unknown
    case notEncrypted
    case encrypted
    case unavailable

    var roomDetailsLabel: String {
        switch self {
        case .encrypted:
            return String(localized: "Encrypted")
        case .notEncrypted:
            return String(localized: "Not encrypted")
        case .unknown:
            return String(localized: "Unknown")
        case .unavailable:
            return String(localized: "Unavailable")
        }
    }
}

enum SynaraCryptoVerificationStatus: Equatable {
    case unknown
    case verified
    case unverified
}

/// Why this device is not verified, when Core knows (the snapshot's
/// `ownVerificationDetail`).
enum SynaraCryptoVerificationDetail: Equatable {
    case none
    /// The homeserver holds a signature on this session that does not verify
    /// and cannot be replaced. Only a new session gets out of it.
    case staleSignature
    /// This session holds the account's keys but its attempt to sign itself
    /// failed. Core retries.
    case repairFailed
}

enum SynaraCryptoRecoveryStatus: Equatable {
    case unknown
    case enabled
    case disabled
    case incomplete
}

enum SynaraCryptoBackupStatus: Equatable {
    case unknown
    case enabled
    case unavailable
    case syncing
}

/// The account's cross-signing identity as this device sees it (Core's
/// `cross_signing_status` readiness).
enum SynaraCryptoCrossSigningStatus: Equatable {
    case unknown
    /// Published, and this device holds and trusts it.
    case ready
    /// The account has no identity yet.
    case notSetUp
    /// Published, but this device is not verified against it yet.
    case needsVerification
    /// Published, but this device lacks some private keys.
    case needsRecovery
}

struct RoomCryptoStatus: Equatable {
    let encryption: SynaraRoomEncryptionStatus
    let verification: SynaraCryptoVerificationStatus
    let recovery: SynaraCryptoRecoveryStatus
    let backup: SynaraCryptoBackupStatus
    let unableToDecryptCount: Int

    static let unknown = RoomCryptoStatus(
        encryption: .unknown,
        verification: .unknown,
        recovery: .unknown,
        backup: .unknown,
        unableToDecryptCount: 0
    )

    var isEncrypted: Bool {
        encryption == .encrypted
    }

    var needsRecoveryAttention: Bool {
        isEncrypted && (recovery == .disabled || recovery == .incomplete || unableToDecryptCount > 0)
    }

    var needsCryptoActionBanner: Bool {
        unableToDecryptCount > 0
            || (isEncrypted && (verification == .unverified || recovery == .incomplete))
    }

    func observing(_ items: [TimelineItem]) -> RoomCryptoStatus {
        RoomCryptoStatus(
            encryption: encryption, verification: verification,
            recovery: recovery, backup: backup,
            unableToDecryptCount: items.filter {
                if case .encryptedPlaceholder = $0.kind { return true }
                return false
            }.count
        )
    }

    func shouldRetryAfterVerification(previous: RoomCryptoStatus) -> Bool {
        previous.verification == .unverified && verification == .verified && unableToDecryptCount > 0
    }

    var cryptoBannerTitle: String {
        if unableToDecryptCount > 0 { return String(localized: "Encrypted history needs attention") }
        if recovery == .incomplete { return String(localized: "Key recovery needs attention") }
        return String(localized: "Verify this device")
    }

    var cryptoBannerDetail: String {
        if unableToDecryptCount > 0 {
            return String(localized: "Some messages could not be decrypted. Retry after keys arrive, or review verification and key recovery in Settings.")
        }
        if recovery == .incomplete {
            return String(localized: "Key recovery is incomplete. Review Security to protect access to encrypted history.")
        }
        return String(localized: "This device is not verified. Compare emoji or number codes with another verified session in Settings. This does not mean messages failed to decrypt.")
    }

    var roomHeaderLabel: String? {
        guard isEncrypted else {
            return encryption == .unavailable ? String(localized: "Encryption Unavailable") : nil
        }
        if unableToDecryptCount > 0 || recovery == .incomplete || recovery == .disabled {
            return String(localized: "Recovery Needed")
        }
        if backup == .unavailable {
            return String(localized: "No Key Backup")
        }
        if verification == .unverified {
            return String(localized: "Unverified")
        }
        return String(localized: "Encrypted")
    }

    var roomHeaderSystemImage: String {
        needsCryptoActionBanner || needsRecoveryAttention
            ? "lock.trianglebadge.exclamationmark"
            : "lock.fill"
    }
}

/// When an open room needs session crypto updates. They exist to retry
/// decryption once this device is verified and to refresh the crypto banner,
/// so a verified session without undecryptable rows needs none.
enum RoomCryptoObservationPolicy {
    static func needsSessionUpdates(_ status: RoomCryptoStatus) -> Bool {
        status.unableToDecryptCount > 0 || status.verification != .verified
    }
}

struct SessionCryptoStatus: Equatable {
    let verification: SynaraCryptoVerificationStatus
    let recovery: SynaraCryptoRecoveryStatus
    let backup: SynaraCryptoBackupStatus
    let hasDevicesToVerifyAgainst: Bool?
    let isLastDevice: Bool?
    let unableToDecryptCount: Int?
    var crossSigning: SynaraCryptoCrossSigningStatus = .unknown
    /// True when the account has no recovery yet, so Security offers
    /// "Set Up Recovery". Nil until secret storage has been read.
    var recoverySetupAvailable: Bool? = nil
    var verificationDetail: SynaraCryptoVerificationDetail = .none

    // Session crypto metadata does not scan message history. A missing count
    // must never be presented as proof that every encrypted event decrypted.
    var decryptionIssuesLabel: String {
        guard let count = unableToDecryptCount else { return String(localized: "Check room history") }
        return count == 0 ? String(localized: "None observed") : String(localized: "\(count) observed")
    }

    static let unknown = SessionCryptoStatus(
        verification: .unknown,
        recovery: .unknown,
        backup: .unknown,
        hasDevicesToVerifyAgainst: nil,
        isLastDevice: nil,
        unableToDecryptCount: nil
    )
}

struct CryptoVerificationRequest: Equatable {
    let userID: String
    let displayName: String?
    let deviceID: String
    let deviceDisplayName: String?
    let flowID: String
}

struct CryptoVerificationEmoji: Equatable, Identifiable {
    let symbol: String
    let description: String

    var id: String {
        "\(symbol)-\(description)"
    }
}

enum CryptoVerificationState: Equatable, Identifiable {
    case requestReceived(CryptoVerificationRequest)
    case requestSent
    case accepted
    case sasStarted
    case keysExchanging
    case emojis([CryptoVerificationEmoji])
    case decimals([UInt16])
    case confirmed
    case mismatched
    case finished
    case cancelled
    case failed

    var id: String {
        "session-verification"
    }

    var isTerminal: Bool {
        switch self {
        case .finished, .cancelled, .failed, .mismatched:
            return true
        case .requestReceived, .requestSent, .accepted, .sasStarted, .keysExchanging, .emojis, .decimals, .confirmed:
            return false
        }
    }

    var logLabel: String {
        switch self {
        case .requestReceived:
            return "request_received"
        case .requestSent:
            return "request_sent"
        case .accepted:
            return "accepted"
        case .sasStarted:
            return "sas_started"
        case .keysExchanging:
            return "keys_exchanging"
        case .emojis(let emojis):
            return "emojis:\(emojis.count)"
        case .decimals(let values):
            return "decimals:\(values.count)"
        case .confirmed:
            return "confirmed"
        case .mismatched:
            return "mismatched"
        case .finished:
            return "finished"
        case .cancelled:
            return "cancelled"
        case .failed:
            return "failed"
        }
    }
}

/// Keep the native identity through every phase, including terminal results.
struct CryptoVerificationSnapshot: Equatable, Identifiable {
    struct ID: Hashable {
        let sessionGeneration: UInt64
        let flowID: String
    }

    let id: ID
    let state: CryptoVerificationState
}

enum CryptoActionResult: Equatable {
    case completed(String)
    case unavailable(String)
    case failed(String)

    var message: String {
        switch self {
        case .completed(let message), .unavailable(let message), .failed(let message):
            return message
        }
    }
}

/// One cross-signing setup step (Security → Set Up Recovery).
enum CrossSigningSetupResult: Equatable {
    /// The account's identity is published (now, or already).
    case ready
    /// The homeserver wants the account password to publish it.
    case passwordRequired
    /// The password was not accepted; it can be entered again.
    case passwordRejected
    case failed(String)
}

/// Recovery enrolment after cross-signing is ready.
enum RecoveryEnrollmentResult: Equatable {
    /// Recovery was set up now. The key is shown once and never stored.
    case enabled(recoveryKey: String)
    /// Recovery was already set up; no new key was made.
    case alreadyEnabled
    case failed(String)
}

enum RecoverySetupCopy {
    static let setupFailed = String(localized: "Synara could not set up cross-signing. Try again.")
    static let enrollmentFailed = String(localized: "Synara could not update secret storage. Try again.")
    static let passwordRejected =
        String(localized: "Cross-signing setup authentication failed. Check your password and try again.")
    static let unavailable = String(localized: "Recovery setup is unavailable.")
}

/// One Reset Identity step (Security, or the "Verify this device" prompt).
enum IdentityResetResult: Equatable {
    /// The new identity is published; recovery setup comes next.
    case complete
    /// The homeserver wants the account password.
    case passwordRequired
    /// Approve the reset on the account page, then continue.
    case approvalRequired(URL)
    /// The password was not accepted; it can be entered again.
    case passwordRejected
    /// Continue came before the approval; approve, then continue again.
    case approvalPending
    case failed(String)
}

/// Desktop's wording, word for word
/// (`synara/src/app/features/cross-signing/nativeIdentityReset.ts`).
enum IdentityResetCopy {
    static let title = String(localized: "Reset identity")
    static let settingsDescription =
        String(localized: "If you have lost your recovery key and all your other devices, start over with a new identity.")
    static let warningIntro =
        String(localized: "Only reset your identity if you have lost your recovery key and are not signed in on any other device you can verify with.")
    static let warnings = [
        String(localized: "People you talk to will see that your identity changed."),
        String(localized: "You will need to verify your other devices and contacts again."),
        String(localized: "Messages that only your old keys can read may be lost, unless another device still has them."),
        String(localized: "Confirming the reset removes your key backup and recovery key. Cancelling before you confirm leaves them unchanged."),
    ]
    static let password = String(localized: "Enter your account password to confirm the reset.")
    static let approval =
        String(localized: "Your homeserver asks you to approve the reset on your account page. Approve it in your browser, then select Continue.")
    static let openAccountPage = String(localized: "Open account page")
    static let recovery = String(localized: "Your identity was reset. Set up recovery now to get a new recovery key.")
    static let configured = String(localized: "Device verification and account recovery are configured for this session.")
    static let cancelled =
        String(localized: "Reset cancelled. Your identity, key backup, and recovery key were not changed.")
    static let recoveryMayBeOff =
        String(localized: "If authentication already went through, your key backup and recovery key may have been removed. Check Recovery in Settings once this device is verified, or reset your identity to finish.")
    static let failed = String(localized: "Synara could not reset your identity. Try again.")
    static let passwordRejected = String(localized: "Identity reset authentication failed. Check your password and try again.")
    static let approvalPending =
        String(localized: "Synara has not seen your approval yet. Approve the reset in your browser, then select Continue.")
    static let network = String(localized: "Synara could not reach your homeserver. Check your connection and try again.")
    static let authUnsupported =
        String(localized: "This homeserver asks for a sign-in step Synara cannot complete for an identity reset.")
    static let requiresSession =
        String(localized: "Synara is not signed in to your Matrix account. Sign in again, then try again.")
}

/// Desktop's "Verify this device" prompt wording.
enum VerifyDevicePromptCopy {
    static let title = String(localized: "Verify this device")
    static let description =
        String(localized: "Your account already has a cross-signing identity. Verify this device to read your encrypted messages and so others can trust it.")
    static let verifyWithDevice = String(localized: "Verify from another device")
    static let recoveryKey = String(localized: "Use recovery key")
    static let cantVerify = String(localized: "Lost your recovery key and all your other devices?")
    static let later = String(localized: "Later")
}

/// Settings › Security › Verification "Exclude unverified devices" (MSC4153).
/// Off by default so unverified bots and small accounts continue decrypting.
enum EncryptionPolicySettings {
    static let excludeUnverifiedDevicesKey = "synara.settings.excludeUnverifiedDevices"
}

protocol CryptoStatusServicing {
    func roomStatus(roomID: String) async -> RoomCryptoStatus
    /// Room status over a session status the caller already has (from
    /// `SessionCryptoStore`), so a room read does not repeat the session read.
    func roomStatus(roomID: String, session: SessionCryptoStatus) async -> RoomCryptoStatus
    func sessionStatus() async -> SessionCryptoStatus
    func verificationUpdates() -> AsyncStream<CryptoVerificationSnapshot?>
    func retryDecryption(roomID: String) async -> CryptoActionResult
    func requestDeviceVerification(deviceId: String?) async -> CryptoActionResult
    func acceptVerificationRequest() async -> CryptoActionResult
    func startSasVerification() async -> CryptoActionResult
    func approveVerification() async -> CryptoActionResult
    func declineVerification() async -> CryptoActionResult
    func cancelVerification() async -> CryptoActionResult
    func recover(recoveryKey: String) async -> CryptoActionResult
    /// Create and publish the account's cross-signing identity when it has none.
    func startCrossSigningSetup() async -> CrossSigningSetupResult
    /// Answer the password stage of a setup that returned `.passwordRequired`.
    func authenticateCrossSigningSetup(password: String) async -> CrossSigningSetupResult
    /// Opt into or out of MSC4153 strict E2EE room-key sharing (`IdentityBasedStrategy`).
    func setExcludeUnverifiedDevices(_ enabled: Bool) async -> Bool
    /// Enrol secret storage and key backup with a recovery passphrase.
    func enableRecovery(passphrase: String) async -> RecoveryEnrollmentResult
    /// Whether to show "Verify this device" now; Core arms it once per sign-in.
    func deviceVerificationPromptVisible() async -> Bool
    /// "Later" (or any choice): hide the prompt for this session.
    func dismissDeviceVerificationPrompt() async
    /// Reset Identity. The SDK deletes key backup and disables recovery first.
    func startIdentityReset() async -> IdentityResetResult
    func authenticateIdentityReset(password: String) async -> IdentityResetResult
    /// Continue after the user approved the reset in the browser.
    func continueIdentityReset() async -> IdentityResetResult
    func cancelIdentityReset() async
    func sessionDevices() async -> [SharedCoreSessionDevice]
    func sessionDeviceUpdates() -> AsyncStream<Void>
    func signOutSession(deviceId: String, password: String) async -> CryptoActionResult
    func dismissVerification(flowID: String) async -> CryptoActionResult
    /// Members of `roomID` whose cryptographic identity changed. Empty when none or unavailable.
    func roomIdentityWarnings(roomID: String) async -> [RoomIdentityWarning]
    /// Acknowledge a changed identity; returns the room's remaining warnings, or nil on failure.
    func resolveRoomIdentityWarning(
        roomID: String,
        warning: RoomIdentityWarning
    ) async -> [RoomIdentityWarning]?
}

/// A room member whose cryptographic identity changed, as Core projects it.
struct RoomIdentityWarning: Equatable, Identifiable {
    enum Kind: String, Equatable {
        /// A previously verified identity changed.
        case verificationViolation = "verification_violation"
        /// An unverified identity changed since it was first seen.
        case pinViolation = "pin_violation"
    }

    let userID: String
    let displayName: String?
    let kind: Kind

    var id: String { userID }

    init(userID: String, displayName: String?, kind: Kind) {
        self.userID = userID
        self.displayName = displayName
        self.kind = kind
    }

    init?(userID: String, displayName: String?, kind coreKind: IdentityWarningKindDto) {
        guard userID.hasPrefix("@") else { return nil }
        let kind: Kind
        switch coreKind {
        case .verificationViolation:
            kind = .verificationViolation
        case .pinViolation:
            kind = .pinViolation
        }
        let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(userID: userID, displayName: trimmed?.isEmpty == false ? trimmed : nil, kind: kind)
    }

    /// Core action for the banner's button.
    var resolveAction: IdentityWarningActionDto {
        kind == .verificationViolation ? .withdrawVerification : .dismiss
    }

    var actionTitle: String {
        kind == .verificationViolation ? String(localized: "Withdraw verification") : String(localized: "Dismiss")
    }

    var message: String {
        let name = displayName ?? userID
        return kind == .verificationViolation
            ? String(localized: "\(name)'s verified identity changed.")
            : String(localized: "\(name)'s identity changed.")
    }

    /// The most serious warning first: verification violations outrank pin violations.
    static func banner(for warnings: [RoomIdentityWarning]) -> RoomIdentityWarning? {
        warnings.first { $0.kind == .verificationViolation } ?? warnings.first
    }
}

extension CryptoStatusServicing {
    func setExcludeUnverifiedDevices(_ enabled: Bool) async -> Bool {
        _ = enabled
        return true
    }

    func roomStatus(roomID: String, session: SessionCryptoStatus) async -> RoomCryptoStatus {
        _ = session
        return await roomStatus(roomID: roomID)
    }

    func roomIdentityWarnings(roomID: String) async -> [RoomIdentityWarning] {
        _ = roomID
        return []
    }

    func resolveRoomIdentityWarning(
        roomID: String,
        warning: RoomIdentityWarning
    ) async -> [RoomIdentityWarning]? {
        _ = roomID
        _ = warning
        return nil
    }

    func requestDeviceVerification() async -> CryptoActionResult {
        await requestDeviceVerification(deviceId: nil)
    }

    func startCrossSigningSetup() async -> CrossSigningSetupResult {
        .failed(RecoverySetupCopy.unavailable)
    }

    func authenticateCrossSigningSetup(password: String) async -> CrossSigningSetupResult {
        _ = password
        return .failed(RecoverySetupCopy.unavailable)
    }

    func enableRecovery(passphrase: String) async -> RecoveryEnrollmentResult {
        _ = passphrase
        return .failed(RecoverySetupCopy.unavailable)
    }

    func deviceVerificationPromptVisible() async -> Bool {
        false
    }

    func dismissDeviceVerificationPrompt() async {}

    func startIdentityReset() async -> IdentityResetResult {
        .failed(IdentityResetCopy.failed)
    }

    func authenticateIdentityReset(password: String) async -> IdentityResetResult {
        _ = password
        return .failed(IdentityResetCopy.failed)
    }

    func continueIdentityReset() async -> IdentityResetResult {
        .failed(IdentityResetCopy.failed)
    }

    func cancelIdentityReset() async {}

    func sessionDevices() async -> [SharedCoreSessionDevice] {
        []
    }

    func sessionDeviceUpdates() -> AsyncStream<Void> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    func signOutSession(deviceId: String, password: String) async -> CryptoActionResult {
        _ = deviceId
        _ = password
        return .unavailable(String(localized: "Session logout is unavailable."))
    }

    func dismissVerification(flowID: String) async -> CryptoActionResult {
        .completed(String(localized: "Verification closed."))
    }

}

enum SynaraRoomVisibility: String, CaseIterable, Identifiable, Equatable {
    case `private` = "Private"
    case `public` = "Public"

    var id: String { rawValue }
}

enum SynaraRoomNotificationMode: String, CaseIterable, Identifiable, Equatable {
    case `default` = "Default"
    case allMessages = "All"
    case mentionsOnly = "Mentions"
    case mute = "Mute"

    var id: String { rawValue }
}

struct RoomCreateRequest: Equatable {
    let name: String
    let topic: String
    let visibility: SynaraRoomVisibility
    let isEncrypted: Bool
}

struct DirectMessageCreateRequest: Equatable {
    let userID: String
    let isEncrypted: Bool
}

struct RoomJoinRequest: Equatable {
    let reference: String
}

struct RoomProfileUpdateRequest: Equatable {
    let roomID: String
    let name: String?
    let topic: String?
    let canonicalAlias: String?
    let alternativeAliases: [String]?
    let avatar: RoomAvatarUpdate?

    init(
        roomID: String,
        name: String?,
        topic: String?,
        canonicalAlias: String? = nil,
        alternativeAliases: [String]? = nil,
        avatar: RoomAvatarUpdate? = nil
    ) {
        self.roomID = roomID
        self.name = name
        self.topic = topic
        self.canonicalAlias = canonicalAlias
        self.alternativeAliases = alternativeAliases
        self.avatar = avatar
    }
}

enum RoomAvatarUpdate: Equatable {
    case upload(data: Data, mimeType: String)
    case remove
}

struct RoomOperationResult: Equatable {
    let roomID: String
    let name: String?
}

struct PublicRoomSummary: Identifiable, Equatable {
    let id: String
    let name: String
    let topic: String?
    let alias: String?
    let memberCount: Int
    let isWorldReadable: Bool

    var joinReference: String {
        alias ?? id
    }
}

struct RoomPowerLevelSummary: Equatable {
    let ownUserLevel: Int64
    let usersDefault: Int64
    let eventsDefault: Int64
    let stateDefault: Int64
    let invite: Int64
    let kick: Int64
    let ban: Int64
    let redact: Int64
    let roomName: Int64
    let roomTopic: Int64
    let roomAvatar: Int64
    let canInvite: Bool
    let canKick: Bool
    let canBan: Bool
    let canRedactOther: Bool
    let canEditName: Bool
    let canEditTopic: Bool
    let canEditAvatar: Bool
    let canEditPowerLevels: Bool
    /// Room creators (room v12+) outrank every integer level.
    var isCreator: Bool = false

    static let fullPower = RoomPowerLevelSummary(
        ownUserLevel: 100,
        usersDefault: 0,
        eventsDefault: 0,
        stateDefault: 50,
        invite: 50,
        kick: 50,
        ban: 50,
        redact: 50,
        roomName: 50,
        roomTopic: 50,
        roomAvatar: 50,
        canInvite: true,
        canKick: true,
        canBan: true,
        canRedactOther: true,
        canEditName: true,
        canEditTopic: true,
        canEditAvatar: true,
        canEditPowerLevels: true
    )
}

struct RoomMemberSummary: Equatable, Identifiable {
    let userID: String
    let displayName: String?
    let membership: RoomMembershipDto
    let powerLevel: Int

    var id: String { userID }

    var title: String {
        let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? userID : name
    }

    static func previewMembers() -> [RoomMemberSummary] {
        [
            RoomMemberSummary(userID: "@alice:matrix.org", displayName: "Alice", membership: .join, powerLevel: 100),
            RoomMemberSummary(userID: "@bob:matrix.org", displayName: "Bob", membership: .join, powerLevel: 0),
            RoomMemberSummary(userID: "@carol:matrix.org", displayName: "Carol", membership: .leave, powerLevel: 0),
            // A sender in the mock timeline, so tapping her name there finds her.
            RoomMemberSummary(userID: "@mina:matrix.org", displayName: "Mina", membership: .join, powerLevel: 0),
        ]
    }
}

struct RoomDetails: Equatable {
    let roomID: String
    let name: String
    let topic: String?
    let aliases: [String]
    let encryptionStatus: SynaraRoomEncryptionStatus
    let isPublic: Bool?
    let memberCount: Int
    let canInvite: Bool
    let canEditName: Bool
    let canEditTopic: Bool
    let canEditAvatar: Bool
    let canEditAliases: Bool
    let powerLevels: RoomPowerLevelSummary?
    let notificationMode: SynaraRoomNotificationMode
    let avatarURL: String?
    let members: [RoomMemberSummary]
    var joinRule: String? = nil

    var isEncrypted: Bool { encryptionStatus == .encrypted }

    var encryptionLabel: String { encryptionStatus.roomDetailsLabel }
}

enum RoomManagementError: LocalizedError, Equatable {
    case signedOut
    case missingRoomName
    case missingUserID
    case missingRoomReference
    case invalidMatrixID
    case invalidRoomAlias
    case noProfileChanges
    case failed
    case directoryFailed(String)

    var errorDescription: String? {
        switch self {
        case .signedOut:
            return String(localized: "Sign in before managing rooms.")
        case .missingRoomName:
            return String(localized: "Enter a room name.")
        case .missingUserID:
            return String(localized: "Enter a valid Matrix ID.")
        case .missingRoomReference:
            return String(localized: "Enter a room ID or alias.")
        case .invalidMatrixID:
            return String(localized: "Matrix IDs must look like @name:server.")
        case .invalidRoomAlias:
            return String(localized: "Room aliases must look like #room:server.")
        case .noProfileChanges:
            return String(localized: "Change the room name or topic before saving.")
        case .failed:
            return String(localized: "Room action failed. Try again.")
        case .directoryFailed(let description):
            return description
        }
    }
}

protocol RoomManagementServicing {
    func createRoom(_ request: RoomCreateRequest) async throws -> RoomOperationResult
    func createDirectMessage(_ request: DirectMessageCreateRequest) async throws -> RoomOperationResult
    func joinRoom(_ request: RoomJoinRequest) async throws -> RoomOperationResult
    func leaveRoom(roomID: String) async throws
    func setRoomFavorite(_ favorite: Bool, roomID: String) async throws
    func setRoomLowPriority(_ lowPriority: Bool, roomID: String) async throws
    func inviteUser(roomID: String, userID: String) async throws
    func kickUser(roomID: String, userID: String, reason: String?) async throws
    func banUser(roomID: String, userID: String, reason: String?) async throws
    func unbanUser(roomID: String, userID: String) async throws
    func setMemberPowerLevel(roomID: String, userID: String, powerLevel: Int) async throws
    func searchPublicRooms(query: String) async throws -> [PublicRoomSummary]
    func roomDetails(roomID: String) async -> RoomDetails?
    func updateRoomProfile(_ request: RoomProfileUpdateRequest) async throws
    func setNotificationMode(_ mode: SynaraRoomNotificationMode, roomID: String) async throws
    func stickers(roomID: String) async -> [SharedCoreSticker]
}

extension RoomManagementServicing {
    func setRoomLowPriority(_ lowPriority: Bool, roomID: String) async throws {
        _ = lowPriority
        _ = roomID
    }

    func stickers(roomID: String) async -> [SharedCoreSticker] {
        _ = roomID
        return []
    }
}

protocol SettingsStoring {
    func bool(for key: String) -> Bool
    func set(_ value: Bool, for key: String)
    func string(for key: String) -> String?
    func setString(_ value: String?, for key: String)
}

final class AppSessionStore: ObservableObject {
    @Published private(set) var currentState: SessionState
    @Published private(set) var sessionEpoch: Int = 0
    @Published private(set) var sessionExpiredNotice = false
    let secureStore: SecureSessionStoring
    private(set) var restoreFailureLogDescription: String?

    init(
        currentState: SessionState = .signedOut,
        secureStore: SecureSessionStoring = InMemorySecureSessionStore(),
        restorePersistedSession: Bool = false
    ) {
        self.secureStore = secureStore

        if restorePersistedSession {
            do {
                _ = try secureStore.migrateIfNeeded()
                if let restored = try secureStore.load() {
                    self.currentState = .signedIn(restored)
                } else {
                    self.currentState = currentState
                }
            } catch let error as SecureSessionStoreError {
                restoreFailureLogDescription = error.logDescription
                self.currentState = .signedOut
            } catch {
                restoreFailureLogDescription = "secure session restore failed"
                self.currentState = .signedOut
            }
        } else {
            self.currentState = currentState
        }
    }

    @MainActor
    func restore() throws {
        do {
            if let restored = try secureStore.load() {
                restoreFailureLogDescription = nil
                currentState = .signedIn(restored)
            } else {
                restoreFailureLogDescription = nil
                currentState = .signedOut
            }
        } catch let error as SecureSessionStoreError {
            restoreFailureLogDescription = error.logDescription
            throw error
        } catch {
            restoreFailureLogDescription = "secure session restore failed"
            throw error
        }
    }

    @MainActor
    func completeLogin(_ session: AuthenticatedSession) throws {
        try secureStore.save(session)
        sessionExpiredNotice = false
        sessionEpoch += 1
        currentState = .signedIn(session)
    }

    @MainActor
    func noteSessionExpired() {
        sessionExpiredNotice = true
    }

    @MainActor
    func signOut() throws {
        try secureStore.delete()
        sessionEpoch += 1
        currentState = .signedOut
    }
}

final class PlaceholderMatrixClientService: MatrixClientServicing {
    private(set) var syncStatus: MatrixSyncStatus = .stopped

    var syncStatusDescription: String {
        syncStatus.description
    }

    func start(session: AuthenticatedSession) async {
        syncStatus = .syncing
    }

    func warmSync(session: AuthenticatedSession) async {
        syncStatus = .syncing
    }

    func revokeServerSession(_ session: AuthenticatedSession) async -> Bool {
        _ = session
        return false
    }

    func stop() async {
        syncStatus = .stopped
    }

    func setForegroundActive(_ active: Bool) {
        if active == false {
            syncStatus = .stopped
        }
    }

    func pauseForBackground() async {
        syncStatus = .stopped
    }

    func resumeFromForeground(session: AuthenticatedSession) async {
        _ = session
        syncStatus = .syncing
    }

    func syncForBackgroundNotification(session: AuthenticatedSession) async -> Bool {
        _ = session
        return false
    }

    func performBackgroundMutation(
        session: AuthenticatedSession,
        _ operation: @escaping () async -> Bool
    ) async -> Bool {
        _ = session
        _ = operation
        return false
    }

    func deleteAccountLocalData(for session: AuthenticatedSession?, confirmation: ConfirmedSignOut) async {
        _ = session
        _ = confirmation
        syncStatus = .stopped
    }
}

final class PlaceholderPushService: PushServicing {
    let isRegistrationAvailable = false
    let isRegistered = false
    let tokenSnippet: String? = nil
    let registrationStateDescription = String(localized: "Push unavailable")
    let pushGatewayURL: String? = nil

    func beginRegistration() {}

    func handleDeviceToken(_ tokenData: Data) {}

    func handleRegistrationFailure() {}

    func clearRegistrationState() async -> Bool { true }
    func completeRegistrationTeardown() {}
    func cancelRegistrationTeardown() {}
    func resumeRegistrationLifecycle() {}

    func configure(with session: AuthenticatedSession) {}

    func route(from notificationPayload: [AnyHashable: Any]) -> AppRoute? {
        nil
    }

    func resolveRoute(from notificationPayload: [AnyHashable: Any]) async -> AppRoute? {
        nil
    }

    func parseBadgeCount(from notificationPayload: [AnyHashable: Any]) -> Int? {
        nil
    }

    func applyAppIconBadge(_ count: Int) {
        _ = count
    }

    func removeDeliveredNotifications(forRoomIDs roomIDs: Set<String>) {
        _ = roomIDs
    }

    func removeAllDeliveredRoomNotifications() {}

    func removeDeliveredNotifications(forEventIDs eventIDs: Set<String>) {
        _ = eventIDs
    }
}

struct MockCryptoStatusService: CryptoStatusServicing {
    var roomCryptoStatus: RoomCryptoStatus
    var sessionCryptoStatus: SessionCryptoStatus
    /// UI tests: show "Verify this device" as after a new sign-in.
    var verifyDevicePrompt: Bool

    init(
        roomCryptoStatus: RoomCryptoStatus = .unknown,
        sessionCryptoStatus: SessionCryptoStatus = .unknown,
        verifyDevicePrompt: Bool = false
    ) {
        self.roomCryptoStatus = roomCryptoStatus
        self.sessionCryptoStatus = sessionCryptoStatus
        self.verifyDevicePrompt = verifyDevicePrompt
    }

    func deviceVerificationPromptVisible() async -> Bool {
        verifyDevicePrompt
    }

    func startIdentityReset() async -> IdentityResetResult {
        .passwordRequired
    }

    func authenticateIdentityReset(password: String) async -> IdentityResetResult {
        password.isEmpty ? .passwordRejected : .complete
    }

    func roomStatus(roomID: String) async -> RoomCryptoStatus {
        roomCryptoStatus
    }

    func sessionStatus() async -> SessionCryptoStatus {
        sessionCryptoStatus
    }

    func verificationUpdates() -> AsyncStream<CryptoVerificationSnapshot?> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    func retryDecryption(roomID: String) async -> CryptoActionResult {
        .completed("Decryption retry started.")
    }

    func requestDeviceVerification(deviceId: String?) async -> CryptoActionResult {
        _ = deviceId
        return .completed("Device verification request sent.")
    }

    func acceptVerificationRequest() async -> CryptoActionResult {
        .completed("Verification request accepted.")
    }

    func startSasVerification() async -> CryptoActionResult {
        .completed("Verification comparison started.")
    }

    func approveVerification() async -> CryptoActionResult {
        .completed("Codes confirmed. Waiting for the other device.")
    }

    func declineVerification() async -> CryptoActionResult {
        .completed("Verification declined.")
    }

    func cancelVerification() async -> CryptoActionResult {
        .completed("Verification cancelled.")
    }

    func recover(recoveryKey: String) async -> CryptoActionResult {
        let trimmed = recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return .failed("Enter a recovery key before recovering keys.")
        }
        return .completed("Recovery key accepted.")
    }
}

final class MockRoomManagementService: RoomManagementServicing {
    private var detailsByRoomID: [String: RoomDetails]
    private var nextRoomIndex = 0
    private(set) var createdRooms: [RoomCreateRequest] = []
    private(set) var createdDMs: [DirectMessageCreateRequest] = []
    private(set) var joinedRooms: [RoomJoinRequest] = []
    private(set) var leftRoomIDs: [String] = []
    private(set) var invitedUsers: [(roomID: String, userID: String)] = []
    private(set) var kickedUsers: [(roomID: String, userID: String, reason: String?)] = []
    private(set) var bannedUsers: [(roomID: String, userID: String, reason: String?)] = []
    private(set) var unbannedUsers: [(roomID: String, userID: String)] = []
    private(set) var powerLevelChanges: [(roomID: String, userID: String, powerLevel: Int)] = []

    init(detailsByRoomID: [String: RoomDetails] = [:]) {
        self.detailsByRoomID = detailsByRoomID
    }

    func createRoom(_ request: RoomCreateRequest) async throws -> RoomOperationResult {
        let trimmedName = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName.isEmpty == false else {
            throw RoomManagementError.missingRoomName
        }
        createdRooms.append(request)
        nextRoomIndex += 1
        let roomID = "!created-\(nextRoomIndex):matrix.org"
        detailsByRoomID[roomID] = RoomDetails(
            roomID: roomID,
            name: trimmedName,
            topic: request.topic.isEmpty ? nil : request.topic,
            aliases: [],
            encryptionStatus: request.isEncrypted ? .encrypted : .notEncrypted,
            isPublic: request.visibility == .public,
            memberCount: 1,
            canInvite: true,
            canEditName: true,
            canEditTopic: true,
            canEditAvatar: true,
            canEditAliases: true,
            powerLevels: .fullPower,
            notificationMode: .default,
            avatarURL: nil,
            members: []
        )
        return RoomOperationResult(roomID: roomID, name: trimmedName)
    }

    func createDirectMessage(_ request: DirectMessageCreateRequest) async throws -> RoomOperationResult {
        let trimmedUserID = request.userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidMatrixID(trimmedUserID) else {
            throw RoomManagementError.invalidMatrixID
        }
        createdDMs.append(request)
        nextRoomIndex += 1
        return RoomOperationResult(roomID: "!dm-\(nextRoomIndex):matrix.org", name: trimmedUserID)
    }

    func joinRoom(_ request: RoomJoinRequest) async throws -> RoomOperationResult {
        let trimmedReference = request.reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedReference.isEmpty == false else {
            throw RoomManagementError.missingRoomReference
        }
        joinedRooms.append(request)
        return RoomOperationResult(roomID: trimmedReference.hasPrefix("!") ? trimmedReference : "!joined:matrix.org", name: trimmedReference)
    }

    func leaveRoom(roomID: String) async throws {
        leftRoomIDs.append(roomID)
    }

    func setRoomFavorite(_ favorite: Bool, roomID: String) async throws {
        _ = favorite
        _ = roomID
    }

    func setRoomLowPriority(_ lowPriority: Bool, roomID: String) async throws {
        _ = lowPriority
        _ = roomID
    }

    func inviteUser(roomID: String, userID: String) async throws {
        let trimmedUserID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidMatrixID(trimmedUserID) else {
            throw RoomManagementError.invalidMatrixID
        }
        invitedUsers.append((roomID: roomID, userID: trimmedUserID))
        updateMember(roomID: roomID, userID: trimmedUserID, membership: .invite)
    }

    func kickUser(roomID: String, userID: String, reason: String?) async throws {
        let trimmedUserID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidMatrixID(trimmedUserID) else {
            throw RoomManagementError.invalidMatrixID
        }
        kickedUsers.append((roomID: roomID, userID: trimmedUserID, reason: reason))
        updateMember(roomID: roomID, userID: trimmedUserID, membership: .leave)
    }

    func banUser(roomID: String, userID: String, reason: String?) async throws {
        let trimmedUserID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidMatrixID(trimmedUserID) else {
            throw RoomManagementError.invalidMatrixID
        }
        bannedUsers.append((roomID: roomID, userID: trimmedUserID, reason: reason))
        updateMember(roomID: roomID, userID: trimmedUserID, membership: .ban)
    }

    func unbanUser(roomID: String, userID: String) async throws {
        let trimmedUserID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidMatrixID(trimmedUserID) else {
            throw RoomManagementError.invalidMatrixID
        }
        unbannedUsers.append((roomID: roomID, userID: trimmedUserID))
        updateMember(roomID: roomID, userID: trimmedUserID, membership: .leave)
    }

    func setMemberPowerLevel(roomID: String, userID: String, powerLevel: Int) async throws {
        let trimmedUserID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidMatrixID(trimmedUserID) else {
            throw RoomManagementError.invalidMatrixID
        }
        powerLevelChanges.append((roomID: roomID, userID: trimmedUserID, powerLevel: powerLevel))
        updateMember(roomID: roomID, userID: trimmedUserID, powerLevel: powerLevel)
    }

    func searchPublicRooms(query: String) async throws -> [PublicRoomSummary] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.isEmpty == false else {
            return []
        }

        return [
            PublicRoomSummary(
                id: "!public-\(trimmedQuery.lowercased()):matrix.org",
                name: "\(trimmedQuery) Public",
                topic: "Public room matching \(trimmedQuery).",
                alias: "#\(trimmedQuery.lowercased()):matrix.org",
                memberCount: 42,
                isWorldReadable: true
            )
        ]
    }

    func roomDetails(roomID: String) async -> RoomDetails? {
        detailsByRoomID[roomID] ?? RoomDetails(
            roomID: roomID,
            name: roomID,
            topic: "Room details from the current Matrix session.",
            aliases: [],
            encryptionStatus: roomID.localizedCaseInsensitiveContains("encrypted")
                ? .encrypted
                : .notEncrypted,
            isPublic: roomID == "!project:matrix.org" ? false : nil,
            memberCount: 3,
            canInvite: true,
            canEditName: true,
            canEditTopic: true,
            canEditAvatar: true,
            canEditAliases: true,
            powerLevels: .fullPower,
            notificationMode: .default,
            avatarURL: nil,
            members: RoomMemberSummary.previewMembers(),
            joinRule: roomID == "!project:matrix.org" ? "invite" : nil
        )
    }

    func updateRoomProfile(_ request: RoomProfileUpdateRequest) async throws {
        var existingDetails = detailsByRoomID[request.roomID]
        if existingDetails == nil {
            existingDetails = await roomDetails(roomID: request.roomID)
        }
        guard var details = existingDetails else {
            throw RoomManagementError.failed
        }

        let trimmedName = request.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTopic = request.topic?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlias = request.canonicalAlias?.trimmingCharacters(in: .whitespacesAndNewlines)
        let alternativeAliases = request.alternativeAliases?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.isEmpty == false }
        guard trimmedName != nil || trimmedTopic != nil || trimmedAlias != nil || alternativeAliases != nil || request.avatar != nil else {
            throw RoomManagementError.noProfileChanges
        }
        if let trimmedName, trimmedName.isEmpty {
            throw RoomManagementError.missingRoomName
        }
        if let trimmedAlias, trimmedAlias.isEmpty == false, Self.isValidRoomAlias(trimmedAlias) == false {
            throw RoomManagementError.invalidRoomAlias
        }

        var aliases = details.aliases
        if let trimmedAlias {
            aliases = trimmedAlias.isEmpty ? (alternativeAliases ?? []) : [trimmedAlias] + (alternativeAliases ?? [])
        } else if let alternativeAliases {
            aliases = alternativeAliases
        }

        details = RoomDetails(
            roomID: details.roomID,
            name: trimmedName ?? details.name,
            topic: trimmedTopic ?? details.topic,
            aliases: aliases,
            encryptionStatus: details.encryptionStatus,
            isPublic: details.isPublic,
            memberCount: details.memberCount,
            canInvite: details.canInvite,
            canEditName: details.canEditName,
            canEditTopic: details.canEditTopic,
            canEditAvatar: details.canEditAvatar,
            canEditAliases: details.canEditAliases,
            powerLevels: details.powerLevels,
            notificationMode: details.notificationMode,
            avatarURL: avatarURL(after: request.avatar, current: details.avatarURL),
            members: details.members
        )
        detailsByRoomID[request.roomID] = details
    }

    private func avatarURL(after update: RoomAvatarUpdate?, current: String?) -> String? {
        switch update {
        case .upload:
            return "mxc://mock/room-avatar"
        case .remove:
            return nil
        case nil:
            return current
        }
    }

    private func storedDetails(roomID: String) -> RoomDetails {
        detailsByRoomID[roomID] ?? RoomDetails(
            roomID: roomID,
            name: roomID,
            topic: "Room details from the current Matrix session.",
            aliases: [],
            encryptionStatus: roomID.localizedCaseInsensitiveContains("encrypted")
                ? .encrypted
                : .notEncrypted,
            isPublic: roomID == "!project:matrix.org" ? false : nil,
            memberCount: 3,
            canInvite: true,
            canEditName: true,
            canEditTopic: true,
            canEditAvatar: true,
            canEditAliases: true,
            powerLevels: .fullPower,
            notificationMode: .default,
            avatarURL: nil,
            members: RoomMemberSummary.previewMembers(),
            joinRule: roomID == "!project:matrix.org" ? "invite" : nil
        )
    }

    private func updateMember(
        roomID: String,
        userID: String,
        membership: RoomMembershipDto? = nil,
        powerLevel: Int? = nil
    ) {
        let existing = storedDetails(roomID: roomID)
        var found = false
        var members = existing.members.map { member -> RoomMemberSummary in
            guard member.userID == userID else { return member }
            found = true
            return RoomMemberSummary(
                userID: member.userID,
                displayName: member.displayName,
                membership: membership ?? member.membership,
                powerLevel: powerLevel ?? member.powerLevel
            )
        }
        if found == false {
            members.append(
                RoomMemberSummary(
                    userID: userID,
                    displayName: nil,
                    membership: membership ?? .join,
                    powerLevel: powerLevel ?? 0
                )
            )
        }
        detailsByRoomID[roomID] = RoomDetails(
            roomID: existing.roomID,
            name: existing.name,
            topic: existing.topic,
            aliases: existing.aliases,
            encryptionStatus: existing.encryptionStatus,
            isPublic: existing.isPublic,
            memberCount: members.filter { $0.membership == .join }.count,
            canInvite: existing.canInvite,
            canEditName: existing.canEditName,
            canEditTopic: existing.canEditTopic,
            canEditAvatar: existing.canEditAvatar,
            canEditAliases: existing.canEditAliases,
            powerLevels: existing.powerLevels,
            notificationMode: existing.notificationMode,
            avatarURL: existing.avatarURL,
            members: members
        )
    }

    func setNotificationMode(_ mode: SynaraRoomNotificationMode, roomID: String) async throws {
        guard var details = detailsByRoomID[roomID] else {
            return
        }
        details = RoomDetails(
            roomID: details.roomID,
            name: details.name,
            topic: details.topic,
            aliases: details.aliases,
            encryptionStatus: details.encryptionStatus,
            isPublic: details.isPublic,
            memberCount: details.memberCount,
            canInvite: details.canInvite,
            canEditName: details.canEditName,
            canEditTopic: details.canEditTopic,
            canEditAvatar: details.canEditAvatar,
            canEditAliases: details.canEditAliases,
            powerLevels: details.powerLevels,
            notificationMode: mode,
            avatarURL: details.avatarURL,
            members: details.members
        )
        detailsByRoomID[roomID] = details
    }

    private static func isValidMatrixID(_ value: String) -> Bool {
        value.hasPrefix("@") && value.contains(":") && value.count > 3
    }

    private static func isValidRoomAlias(_ value: String) -> Bool {
        value.hasPrefix("#") && value.contains(":") && value.count > 3
    }
}

struct UserNotificationPermissionService: NotificationPermissionServicing {
    func currentStatus() async -> NotificationPermissionStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationPermissionStatus.map(settings.authorizationStatus)
    }

    func requestAuthorization() async -> NotificationPermissionStatus {
        let runID = UUID()
        SynaraNotificationDiagnostics.record(.permissionRequested, runID: runID)
        do {
            let center = UNUserNotificationCenter.current()
            _ = try await center.requestAuthorization(options:
                SynaraNotificationAuthorizationPolicy.options(
                    criticalAlertsSupported: SynaraNotificationCapabilities.criticalAlertsEnabled()
                )
            )
            let status = await currentStatus()
            let diagnosticStage: SynaraNotificationDiagnostics.Stage
            switch status {
            case .authorized, .provisional, .ephemeral:
                diagnosticStage = .permissionAuthorized
            case .denied:
                diagnosticStage = .permissionDenied
            case .notDetermined, .unavailable:
                diagnosticStage = .permissionUnavailable
            }
            SynaraNotificationDiagnostics.record(diagnosticStage, runID: runID)
            return status
        } catch {
            SynaraNotificationDiagnostics.record(.permissionUnavailable, runID: runID)
            return .unavailable
        }
    }
}

extension Notification.Name {
    static let synaraSettingsDidChange = Notification.Name("synara.settings.didChange")
}

final class UserDefaultsSettingsStore: SettingsStoring {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: SynaraSharedConstants.registeredUserDefaults)
        defaults.register(defaults: RichLinkSettings.registeredDefaults)
        defaults.register(defaults: LiveVoiceSettings.registeredDefaults)
    }

    func bool(for key: String) -> Bool {
        defaults.bool(forKey: key)
    }

    func set(_ value: Bool, for key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .synaraSettingsDidChange, object: key)
    }

    func string(for key: String) -> String? {
        defaults.string(forKey: key)
    }

    func setString(_ value: String?, for key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .synaraSettingsDidChange, object: key)
    }
}

final class InMemorySettingsStore: SettingsStoring {
    private var values: [String: Bool] = [:]
    private var strings: [String: String] = [:]

    func bool(for key: String) -> Bool {
        values[key]
            ?? RichLinkSettings.registeredDefaults[key]
            ?? LiveVoiceSettings.registeredDefaults[key]
            ?? false
    }

    func set(_ value: Bool, for key: String) {
        values[key] = value
        NotificationCenter.default.post(name: .synaraSettingsDidChange, object: key)
    }

    func string(for key: String) -> String? {
        strings[key]
    }

    func setString(_ value: String?, for key: String) {
        if let value {
            strings[key] = value
        } else {
            strings.removeValue(forKey: key)
        }
        NotificationCenter.default.post(name: .synaraSettingsDidChange, object: key)
    }
}

final class MockMatrixClientService: MatrixClientServicing {
    private(set) var syncStatus: MatrixSyncStatus
    private(set) var startedSessions: [AuthenticatedSession] = []
    private(set) var stopCallCount = 0
    private(set) var resetCallCount = 0
    private(set) var revokedSessions: [AuthenticatedSession] = []
    var serverRevocationResult = true
    var onOperation: ((String) -> Void)?

    var syncStatusDescription: String {
        syncStatus.description
    }

    init(syncStatus: MatrixSyncStatus = .stopped) {
        self.syncStatus = syncStatus
    }

    /// What `start` leaves the session in; UI tests use it to show the
    /// connection banner's error states.
    var statusAfterStart: MatrixSyncStatus = .syncing

    func start(session: AuthenticatedSession) async {
        startedSessions.append(session)
        syncStatus = statusAfterStart
    }

    func warmSync(session: AuthenticatedSession) async {
        startedSessions.append(session)
        syncStatus = .syncing
    }

    func stop() async {
        onOperation?("matrix-stop")
        stopCallCount += 1
        syncStatus = .stopped
    }

    /// Presence the mock reports, by user ID (review fixtures only); other
    /// users are unknown, like a server that withholds presence.
    var presenceByUserID: [String: SharedCorePresence] = [:]

    func presence(userID: String) async -> SharedCorePresence? {
        presenceByUserID[userID]
    }

    func revokeServerSession(_ session: AuthenticatedSession) async -> Bool {
        onOperation?("server-revoke")
        revokedSessions.append(session)
        return serverRevocationResult
    }

    private(set) var pauseCallCount = 0
    private(set) var resumeCallCount = 0
    private(set) var foregroundActivity: [Bool] = []
    private(set) var resumedSessions: [AuthenticatedSession] = []
    private(set) var backgroundSyncCallCount = 0
    var backgroundSyncResult = false
    var pauseDelayNanoseconds: UInt64 = 0

    func setForegroundActive(_ active: Bool) {
        foregroundActivity.append(active)
    }

    func pauseForBackground() async {
        onOperation?("matrix-pause-begin")
        if pauseDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: pauseDelayNanoseconds)
        }
        pauseCallCount += 1
        syncStatus = .stopped
        onOperation?("matrix-pause-end")
    }

    func resumeFromForeground(session: AuthenticatedSession) async {
        onOperation?("matrix-resume")
        resumeCallCount += 1
        resumedSessions.append(session)
        syncStatus = statusAfterStart
    }

    func syncForBackgroundNotification(session: AuthenticatedSession) async -> Bool {
        backgroundSyncCallCount += 1
        _ = session
        return backgroundSyncResult
    }

    private(set) var backgroundMutationSessions: [AuthenticatedSession] = []
    var backgroundMutationOpensSession = true

    func performBackgroundMutation(
        session: AuthenticatedSession,
        _ operation: @escaping () async -> Bool
    ) async -> Bool {
        onOperation?("matrix-background-mutation")
        backgroundMutationSessions.append(session)
        guard backgroundMutationOpensSession else {
            return false
        }
        return await operation()
    }

    private(set) var resetSessions: [AuthenticatedSession?] = []

    func deleteAccountLocalData(for session: AuthenticatedSession?, confirmation: ConfirmedSignOut) async {
        _ = confirmation
        onOperation?("matrix-reset")
        resetCallCount += 1
        resetSessions.append(session)
        syncStatus = .stopped
    }

    private var ignoredUserIDsStorage: [String] = []

    func ignoredUserIDs() async -> [String] {
        ignoredUserIDsStorage
    }

    func ignoreUser(_ userID: String) async -> Bool {
        if ignoredUserIDsStorage.contains(userID) == false {
            ignoredUserIDsStorage.append(userID)
        }
        return true
    }

    func unignoreUser(_ userID: String) async -> Bool {
        ignoredUserIDsStorage.removeAll { $0 == userID }
        return true
    }
}

final class MockPushService: PushServicing {
    let isRegistrationAvailable: Bool
    let pushGatewayURL: String?
    private(set) var clearCallCount = 0
    private(set) var beginRegistrationCallCount = 0
    private(set) var configureCallCount = 0
    private(set) var routeCallCount = 0
    private(set) var badgeParseCallCount = 0
    private(set) var appIconBadgeApplyCallCount = 0
    private(set) var removedDeliveredNotificationRoomIDs: [Set<String>] = []
    private(set) var removedDeliveredNotificationEventIDs: [Set<String>] = []
    private(set) var removeAllDeliveredRoomNotificationsCallCount = 0
    private(set) var lastAppIconBadgeCount: Int?
    private(set) var tokenCallCount = 0
    private(set) var registrationFailureCallCount = 0
    private(set) var completeRegistrationTeardownCallCount = 0
    private(set) var cancelRegistrationTeardownCallCount = 0
    private(set) var resumeRegistrationLifecycleCallCount = 0
    var isRegistered = false
    var clearRegistrationResult = true
    var tokenSnippet: String?
    var onOperation: ((String) -> Void)?
    var registrationStateDescription: String {
        isRegistered ? "Mock registered" : "Mock unregistered"
    }

    private let routeOverride: AppRoute?

    init(
        isRegistrationAvailable: Bool = false,
        pushGatewayURL: String? = nil,
        routeOverride: AppRoute? = nil
    ) {
        self.isRegistrationAvailable = isRegistrationAvailable
        self.pushGatewayURL = pushGatewayURL
        self.routeOverride = routeOverride
    }

    func beginRegistration() {
        beginRegistrationCallCount += 1
    }

    func handleDeviceToken(_ tokenData: Data) {
        tokenCallCount += 1
        tokenSnippet = tokenData.map { String(format: "%02x", $0) }.joined()
        isRegistered = true
    }

    func handleRegistrationFailure() {
        registrationFailureCallCount += 1
    }

    func clearRegistrationState() async -> Bool {
        onOperation?("push-clear")
        clearCallCount += 1
        if clearRegistrationResult {
            isRegistered = false
            tokenSnippet = nil
        }
        return clearRegistrationResult
    }

    func completeRegistrationTeardown() {
        onOperation?("push-finish")
        completeRegistrationTeardownCallCount += 1
    }

    func cancelRegistrationTeardown() {
        onOperation?("push-cancel")
        cancelRegistrationTeardownCallCount += 1
    }

    func resumeRegistrationLifecycle() {
        resumeRegistrationLifecycleCallCount += 1
    }

    func configure(with session: AuthenticatedSession) {
        configureCallCount += 1
    }

    func route(from notificationPayload: [AnyHashable: Any]) -> AppRoute? {
        routeCallCount += 1
        return routeOverride
    }

    func resolveRoute(from notificationPayload: [AnyHashable: Any]) async -> AppRoute? {
        routeCallCount += 1
        return routeOverride
    }

    func parseBadgeCount(from notificationPayload: [AnyHashable: Any]) -> Int? {
        badgeParseCallCount += 1

        if let value = notificationPayload["badge"] as? Int {
            return value
        }

        if let value = notificationPayload["badge_count"] as? Int {
            return value
        }

        if let value = notificationPayload["synara.badge"] as? Int {
            return value
        }

        return nil
    }

    func applyAppIconBadge(_ count: Int) {
        appIconBadgeApplyCallCount += 1
        lastAppIconBadgeCount = max(0, count)
    }

    func removeDeliveredNotifications(forRoomIDs roomIDs: Set<String>) {
        removedDeliveredNotificationRoomIDs.append(roomIDs)
    }

    func removeAllDeliveredRoomNotifications() {
        removeAllDeliveredRoomNotificationsCallCount += 1
    }

    func removeDeliveredNotifications(forEventIDs eventIDs: Set<String>) {
        removedDeliveredNotificationEventIDs.append(eventIDs)
    }
}

final class MockNotificationPermissionService: NotificationPermissionServicing {
    var status: NotificationPermissionStatus
    var statusAfterRequest: NotificationPermissionStatus?
    private(set) var requestCallCount = 0

    init(
        status: NotificationPermissionStatus = .notDetermined,
        statusAfterRequest: NotificationPermissionStatus? = nil
    ) {
        self.status = status
        self.statusAfterRequest = statusAfterRequest
    }

    func currentStatus() async -> NotificationPermissionStatus {
        status
    }

    func requestAuthorization() async -> NotificationPermissionStatus {
        requestCallCount += 1
        if let statusAfterRequest {
            status = statusAfterRequest
        }
        return status
    }
}
