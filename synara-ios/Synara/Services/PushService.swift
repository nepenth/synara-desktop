import Foundation
import SynaraCore
import UserNotifications

#if canImport(UIKit)
import UIKit
#endif

protocol SparsePushRouteResolving {
    func resolveRoute(eventID: String) async -> AppRoute?
}

/// Settings copy for agent approval alerts. It must describe the action
/// options `SynaraNotificationActionContract` registers in either state.
enum SynaraApprovalNotificationSettingsCopy {
    static let approveOnceWithoutUnlockTitle = String(localized: "Approve once without unlocking")

    static func footer(approveOnceWithoutUnlock: Bool) -> String {
        let delivery = String(localized: "Approval requests arrive as Critical Alerts if you allow them in iOS, and as Time Sensitive alerts otherwise. Show approval details puts the reason and command on the notification, on the Lock Screen and Apple Watch too, even when message previews are off.")
        let actions = approveOnceWithoutUnlock
            ? String(localized: "Approve once and Deny work from the Lock Screen and Apple Watch without unlocking your iPhone.")
            : String(localized: "Approve once requires unlocking your iPhone first. Deny works without unlocking.")
        return String(localized: "\(delivery) \(actions) Always approval remains in-app only.")
    }
}

enum SynaraNotificationActionContract {
    static let agentApprovalCategoryIdentifier = "synara.agent-approval"
    static let reviewIdentifier = SynaraAgentApprovalNotificationActionID.review.rawValue
    static let approveOnceIdentifier = SynaraAgentApprovalNotificationActionID.approveOnce.rawValue
    static let approveAlwaysIdentifier = SynaraAgentApprovalNotificationActionID.approveAlways.rawValue
    static let denyIdentifier = SynaraAgentApprovalNotificationActionID.deny.rawValue

    /// Re-run whenever the Approve once unlock setting changes: the category
    /// owns the action options that iOS enforces on the Lock Screen.
    static func registerCategories(
        center: UNUserNotificationCenter = UNUserNotificationCenter.current(),
        approveOnceWithoutUnlock: Bool = SynaraApproveOnceWithoutUnlockPreference.isEnabled()
    ) {
        // Approve-always is intentionally omitted from the native category: permanent
        // approval requires an explicit in-app confirmation path. Keep the two
        // time-critical decisions first for compact notification surfaces;
        // tapping the notification body remains the primary Review path.
        center.setNotificationCategories([
            agentApprovalCategory(approveOnceWithoutUnlock: approveOnceWithoutUnlock)
        ])
    }

    static func agentApprovalCategory(approveOnceWithoutUnlock: Bool) -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: agentApprovalCategoryIdentifier,
            actions: agentApprovalActions(approveOnceWithoutUnlock: approveOnceWithoutUnlock),
            intentIdentifiers: [],
            options: []
        )
    }

    static func agentApprovalActions(approveOnceWithoutUnlock: Bool) -> [UNNotificationAction] {
        [
            UNNotificationAction(
                identifier: approveOnceIdentifier,
                title: String(localized: "Approve once"),
                // Background actions, so the app delegate decides in a bounded
                // background transaction without foregrounding. By default iOS
                // first asks to unlock the iPhone, because approving runs an
                // agent's command. The opt-in drops that requirement so the
                // action also completes from a locked iPhone or a mirrored Apple
                // Watch alert. Core still enforces the five-minute expiry, sender
                // eligibility and one decision per prompt. Approve always
                // remains in-app only.
                options: approveOnceWithoutUnlock ? [] : [.authenticationRequired]
            ),
            UNNotificationAction(
                identifier: denyIdentifier,
                title: String(localized: "Deny"),
                // Denying cannot run anything, so it never needs an unlock.
                options: [.destructive]
            ),
            UNNotificationAction(
                identifier: reviewIdentifier,
                title: String(localized: "Review"),
                options: [.foreground]
            )
        ]
    }

    /// Plans how a native/push notification action should be handled.
    /// Does not send Matrix traffic; decision callers must use the shared-core
    /// decision route for authoritative event and expiry validation.
    static func planAgentApprovalNotificationAction(
        actionIdentifier: String,
        userInfo: [AnyHashable: Any],
        now _: Date = Date(),
        alreadyActed: Bool = false
    ) -> SynaraAgentApprovalNotificationActionPlan {
        guard let action = SynaraAgentApprovalNotificationActionID(rawValue: actionIdentifier) else {
            return .ignore(reason: "unknown-action-id")
        }

        let candidates = NotificationPushRouteParser.flattenPayload(userInfo)
        guard let roomID = firstString(candidates, keys: ["room_id", "roomId"]),
              let eventID = firstString(candidates, keys: ["event_id", "eventId"]) else {
            return .ignore(reason: "missing-room-or-event-id")
        }

        if action == .review {
            return .openRoom(
                roomID: roomID,
                eventID: eventID,
                reason: "review-requested"
            )
        }

        // Session and permanent approvals must not fire from a background notification action.
        if action == .approveSession {
            return .openRoom(
                roomID: roomID,
                eventID: eventID,
                reason: "approve-session-requires-in-app-action"
            )
        }
        if action == .approveAlways {
            return .openRoom(
                roomID: roomID,
                eventID: eventID,
                reason: "approve-always-requires-in-app-confirmation"
            )
        }

        if alreadyActed {
            return .ignore(reason: "already-acted")
        }

        return .submitDecision(
            SynaraAgentApprovalPromptDecisionRequest(
                roomID: roomID,
                sourceEventID: eventID,
                actionIdentifier: action.rawValue
            )
        )
    }

    /// Convenience parser used by unit tests and callers that only need the
    /// Core-owned decision request. Returns nil for approve-always and malformed payloads.
    static func agentApprovalDecisionRequest(
        actionIdentifier: String,
        userInfo: [AnyHashable: Any],
        now: Date = Date(),
        alreadyActed: Bool = false
    ) -> SynaraAgentApprovalPromptDecisionRequest? {
        if case .submitDecision(let request) = planAgentApprovalNotificationAction(
            actionIdentifier: actionIdentifier,
            userInfo: userInfo,
            now: now,
            alreadyActed: alreadyActed
        ) {
            return request
        }
        return nil
    }

    private static func firstString(_ values: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = values[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty == false {
                    return trimmed
                }
            }
        }
        return nil
    }
}

enum SynaraAgentApprovalNotificationActionPlan: Equatable {
    case submitDecision(SynaraAgentApprovalPromptDecisionRequest)
    case openRoom(roomID: String, eventID: String, reason: String)
    case ignore(reason: String)
}

final class SynaraAgentApprovalNotificationActionDedupeStore {
    private let defaults: UserDefaults
    private let storageKey: String
    private let maxStoredKeys = 200

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "synara.agent-approval.native-action-dedupe"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    func contains(_ key: String) -> Bool {
        Set(storedKeys()).contains(key)
    }

    func insert(_ key: String) {
        var keys = storedKeys().filter { $0 != key }
        keys.append(key)
        if keys.count > maxStoredKeys {
            keys = Array(keys.suffix(maxStoredKeys))
        }
        defaults.set(keys, forKey: storageKey)
    }

    func remove(_ key: String) {
        defaults.set(storedKeys().filter { $0 != key }, forKey: storageKey)
    }

    static func key(roomID: String, eventID: String, actionIdentifier _: String) -> String {
        "\(roomID)\u{0}\(eventID)"
    }

    private func storedKeys() -> [String] {
        defaults.stringArray(forKey: storageKey) ?? []
    }
}

protocol MatrixPusherServicing {
    var isGatewayConfigured: Bool { get }
    var configuredGatewayURL: URL? { get }
    func bindPusher(to session: AuthenticatedSession) throws -> MatrixPusherAccountServicing
}

/// A capability retained by the push reconciler for exactly one authenticated
/// Matrix client. Rotation and logout must invoke this bound owner rather than
/// resolving through whichever Core session is current at cleanup time.
protocol MatrixPusherAccountServicing: AnyObject {
    /// Registers the pusher. Returns Core's closed diagnostic when the pusher
    /// is registered but the edit-suppression push rule could not be
    /// installed, so edits can alert; `nil` when fully registered.
    @discardableResult
    func registerPusher(pushKey: String) async throws -> String?
    func unregisterPusher(pushKey: String) async throws
    func unregisterAllPushersForDevice(lastPushKey: String?) async throws
}

struct MatrixPusherRegistrationFailure: Error {
    let statusCode: Int
}

@MainActor
final class SynaraPushService: NSObject, @preconcurrency PushServicing {
    private struct PusherBinding: Equatable {
        let session: AuthenticatedSession
        let sessionSignature: String
        let pushKey: String
        let owner: MatrixPusherAccountServicing

        static func == (lhs: PusherBinding, rhs: PusherBinding) -> Bool {
            lhs.session == rhs.session
                && lhs.sessionSignature == rhs.sessionSignature
                && lhs.pushKey == rhs.pushKey
        }
    }

    static let registeredWithoutEditSuppressionDescription =
        String(localized: "Pusher registration complete; edited messages may notify")

    private(set) var isRegistered = false
    private(set) var fullDeviceToken: String?
    private var registeredBinding: PusherBinding?
    var pushGatewayURL: String? { pusherService.configuredGatewayURL?.absoluteString }
    var tokenSnippet: String? {
        fullDeviceToken?.prefix(10).description
    }
    private(set) var registrationStateDescription = String(localized: "Waiting for APNs token")
    private(set) var currentSession: AuthenticatedSession?
    private var currentPusherOwner: MatrixPusherAccountServicing?

    private let pusherService: MatrixPusherServicing
    private let sparseRouteResolver: SparsePushRouteResolving?
    private let logger: LoggingServicing
    private(set) var isRegistrationAvailable: Bool = true
    private var currentSessionSignature: String?
    private var reconciliationRevision: UInt64 = 0
    private var reconciliationTask: Task<Void, Never>?
    private var registrationDiagnosticRunID: UUID?
    private var isRegistrationTeardownInProgress = false
    /// UIKit may rotate the APNs token while logout is suspended on remote or
    /// Keychain work. Keep only the latest value in memory: successful logout
    /// discards it, while a failed local handoff restores the correct token.
    private var pendingDeviceTokenDuringTeardown: String?

    #if targetEnvironment(simulator)
    private let isSimulator = true
    #else
    private let isSimulator = false
    #endif

    init(
        logger: LoggingServicing = AppLogger(),
        pusherService: MatrixPusherServicing? = nil,
        sparseRouteResolver: SparsePushRouteResolving? = nil,
        isRegistrationAvailable: Bool? = nil
    ) {
        self.logger = logger
        self.pusherService = pusherService ?? DisabledMatrixPusherService()
        self.sparseRouteResolver = sparseRouteResolver

        let defaultAvailability = {
            #if targetEnvironment(simulator)
            return false
            #else
            return true
            #endif
        }()

        self.isRegistrationAvailable = isRegistrationAvailable ?? defaultAvailability
        if self.isRegistrationAvailable == false,
           isSimulator {
            registrationStateDescription = String(localized: "Simulator: APNs unavailable")
        }
    }

    func beginRegistration() {
        guard isRegistrationAvailable else {
            logger.info("Push registration unavailable on this device", category: .push)
            return
        }
        guard isRegistrationTeardownInProgress == false else { return }

        let runID = UUID()
        registrationDiagnosticRunID = runID
        SynaraNotificationDiagnostics.record(.apnsRegistrationRequested, runID: runID)

        #if canImport(UIKit)
        Task { @MainActor in
            UIApplication.shared.registerForRemoteNotifications()
        }
        #endif
    }

    func handleDeviceToken(_ tokenData: Data) {
        guard isRegistrationAvailable else {
            return
        }
        let token = tokenData.map { String(format: "%02.2hhx", $0) }.joined()
        guard isRegistrationTeardownInProgress == false else {
            pendingDeviceTokenDuringTeardown = token
            return
        }
        acceptDeviceToken(token)
    }

    private func acceptDeviceToken(_ token: String) {
        let tokenChanged = fullDeviceToken.map { $0 != token } ?? false
        if tokenChanged {
            registrationStateDescription = String(localized: "Token changed, re-registering")
            registrationDiagnosticRunID = UUID()
        }

        fullDeviceToken = token
        registrationStateDescription = pusherService.isGatewayConfigured
            ? String(localized: "Token captured for APNs")
            : String(localized: "Push gateway not configured")
        logger.info("APNs token captured", category: .push)
        let runID = registrationDiagnosticRunID ?? UUID()
        registrationDiagnosticRunID = runID
        SynaraNotificationDiagnostics.record(.apnsTokenCaptured, runID: runID)
        schedulePusherReconciliation()
    }

    func handleRegistrationFailure() {
        guard isRegistrationTeardownInProgress == false else { return }
        let runID = registrationDiagnosticRunID ?? UUID()
        registrationDiagnosticRunID = runID
        SynaraNotificationDiagnostics.record(.apnsRegistrationFailed, runID: runID)
        registrationStateDescription = isRegistered
            ? String(localized: "APNs registration failed; existing pusher retained")
            : String(localized: "APNs registration failed")
    }

    @discardableResult
    func clearRegistrationState() async -> Bool {
        let diagnosticRunID = registrationDiagnosticRunID ?? UUID()
        isRegistrationTeardownInProgress = true
        reconciliationRevision &+= 1
        reconciliationTask?.cancel()
        await reconciliationTask?.value
        reconciliationTask = nil

        var logoutOwner = registeredBinding?.owner ?? currentPusherOwner
        if logoutOwner == nil, let session = currentSession {
            do {
                logoutOwner = try pusherService.bindPusher(to: session)
                currentPusherOwner = logoutOwner
            } catch {
                isRegistered = false
                SynaraNotificationDiagnostics.record(
                    .pusherUnregistrationFailed,
                    runID: diagnosticRunID
                )
                registrationStateDescription = String(localized: "Push cleanup unavailable; finishing local logout")
                return false
            }
        }
        if let logoutOwner {
            SynaraNotificationDiagnostics.record(
                .pusherUnregistrationStarted,
                runID: diagnosticRunID
            )
            do {
                // Logout always enumerates exact app+device pushers in Core.
                // This removes stale registrations left by an earlier crash;
                // exact-key deletion remains rotation/supersession-only.
                try await logoutOwner.unregisterAllPushersForDevice(
                    lastPushKey: [registeredBinding?.pushKey, fullDeviceToken]
                        .compactMap { $0 }
                        .first { $0.isEmpty == false }
                )
                SynaraNotificationDiagnostics.record(
                    .pusherUnregistrationSucceeded,
                    runID: diagnosticRunID
                )
            } catch {
                logger.error("Push unregister failed", category: .push)
                SynaraNotificationDiagnostics.record(
                    .pusherUnregistrationFailed,
                    runID: diagnosticRunID
                )
                isRegistered = false
                // Keep registration quiescent while local credentials are
                // removed. Only a failed local deletion may resume this owner.
                registrationStateDescription = String(localized: "Push cleanup failed; finishing local logout")
                return false
            }
        }

        registeredBinding = nil
        isRegistered = false
        registrationStateDescription = String(localized: "Pusher cleanup complete, finishing logout")
        return true
    }

    func completeRegistrationTeardown() {
        guard isRegistrationTeardownInProgress else { return }
        registeredBinding = nil
        isRegistered = false
        currentSessionSignature = nil
        currentSession = nil
        currentPusherOwner = nil
        fullDeviceToken = nil
        pendingDeviceTokenDuringTeardown = nil
        registrationDiagnosticRunID = nil
        registrationStateDescription = isSimulator ? String(localized: "Simulator: APNs unavailable") : String(localized: "Waiting for APNs token")
        // Stay gated while signed out. SessionCoordinator explicitly resumes
        // registration before a later authenticated session is configured.
    }

    func cancelRegistrationTeardown() {
        guard isRegistrationTeardownInProgress else { return }
        abortRegistrationTeardown(
            statusDescription: String(localized: "Logout cancelled, restoring push registration")
        )
    }

    private func abortRegistrationTeardown(statusDescription: String) {
        isRegistrationTeardownInProgress = false
        registrationStateDescription = statusDescription
        if let pendingDeviceTokenDuringTeardown {
            self.pendingDeviceTokenDuringTeardown = nil
            acceptDeviceToken(pendingDeviceTokenDuringTeardown)
        } else if fullDeviceToken == nil {
            beginRegistration()
        } else {
            schedulePusherReconciliation()
        }
    }

    func resumeRegistrationLifecycle() {
        isRegistrationTeardownInProgress = false
    }

    func configure(with session: AuthenticatedSession) {
        guard isRegistrationTeardownInProgress == false else { return }
        let nextSignature = sessionSignature(for: session)
        let previousSignature = currentSessionSignature
        if let previousSignature = currentSessionSignature, previousSignature != nextSignature {
            registrationStateDescription = String(localized: "Session changed, updating push registration")
            registrationDiagnosticRunID = UUID()
        }

        do {
            currentPusherOwner = try pusherService.bindPusher(to: session)
            currentSession = session
            currentSessionSignature = nextSignature
        } catch {
            if previousSignature != nextSignature {
                currentPusherOwner = nil
            }
            currentSession = session
            currentSessionSignature = nextSignature
            if currentPusherOwner == nil {
                isRegistered = false
                registrationStateDescription = String(localized: "Pusher owner unavailable")
            }
            logger.error("Push owner binding failed", category: .push)
        }
        schedulePusherReconciliation()
    }

    func route(from notificationPayload: [AnyHashable: Any]) -> AppRoute? {
        NotificationPushRouteParser.route(from: notificationPayload)
    }

    func resolveRoute(from notificationPayload: [AnyHashable: Any]) async -> AppRoute? {
        if let route = route(from: notificationPayload) {
            return route
        }

        guard let eventID = NotificationPushRouteParser.sparseEventID(from: notificationPayload),
              let sparseRouteResolver else {
            return nil
        }

        return await sparseRouteResolver.resolveRoute(eventID: eventID)
    }

    func parseBadgeCount(from notificationPayload: [AnyHashable: Any]) -> Int? {
        AppIconBadge.parseBadgeCount(from: notificationPayload)
    }

    func applyAppIconBadge(_ count: Int) {
        AppIconBadge.apply(count, logger: logger)
    }

    func removeDeliveredNotifications(forRoomIDs roomIDs: Set<String>) {
        AppIconBadge.removeDeliveredNotifications(forRoomIDs: roomIDs)
    }

    func removeAllDeliveredRoomNotifications() {
        AppIconBadge.removeAllDeliveredRoomNotifications()
    }

    func removeDeliveredNotifications(forEventIDs eventIDs: Set<String>) {
        AppIconBadge.removeDeliveredNotifications(forEventIDs: eventIDs)
    }

    private func schedulePusherReconciliation() {
        guard isRegistrationTeardownInProgress == false else { return }
        reconciliationRevision &+= 1
        guard reconciliationTask == nil else { return }

        reconciliationTask = Task { [weak self] in
            await self?.drainPusherReconciliation()
        }
    }

    private func drainPusherReconciliation() async {
        while Task.isCancelled == false {
            let revision = reconciliationRevision
            await reconcilePusher()
            guard Task.isCancelled == false, revision != reconciliationRevision else {
                break
            }
        }
        reconciliationTask = nil
    }

    private func reconcilePusher() async {
        guard isRegistrationAvailable,
              let token = fullDeviceToken,
              let session = currentSession,
              let sessionSignature = currentSessionSignature else {
            return
        }

        let diagnosticRunID = registrationDiagnosticRunID ?? UUID()
        if registrationDiagnosticRunID == nil {
            registrationDiagnosticRunID = diagnosticRunID
        }
        guard pusherService.isGatewayConfigured else {
            registrationStateDescription = String(localized: "Push gateway not configured")
            SynaraNotificationDiagnostics.record(
                .pusherGatewayUnavailable,
                runID: diagnosticRunID
            )
            return
        }

        if let binding = registeredBinding,
           bindingMatchesDesired(
               binding,
               session: session,
               sessionSignature: sessionSignature,
               pushKey: token
           ) {
            isRegistered = true
            return
        }

        if let previousBinding = registeredBinding {
            registrationStateDescription = String(localized: "Replacing previous push registration")
            SynaraNotificationDiagnostics.record(
                .pusherUnregistrationStarted,
                runID: diagnosticRunID
            )
            do {
                try await previousBinding.owner.unregisterPusher(pushKey: previousBinding.pushKey)
                if registeredBinding == previousBinding {
                    registeredBinding = nil
                    isRegistered = false
                }
                SynaraNotificationDiagnostics.record(
                    .pusherUnregistrationSucceeded,
                    runID: diagnosticRunID
                )
            } catch {
                logger.error("Push unregister failed during rotation", category: .push)
                isRegistered = false
                registrationStateDescription = String(localized: "Previous pusher cleanup failed")
                SynaraNotificationDiagnostics.record(
                    .pusherUnregistrationFailed,
                    runID: diagnosticRunID
                )
                // Keep the exact old binding so a later trigger or logout can
                // retry deletion. Never overwrite it with a new registration
                // and lose the only credentials that can remove it.
                return
            }
        }

        guard Task.isCancelled == false,
              currentSession == session,
              currentSessionSignature == sessionSignature,
              fullDeviceToken == token else {
            return
        }
        guard let owner = currentPusherOwner else {
            isRegistered = false
            registrationStateDescription = String(localized: "Pusher owner unavailable")
            return
        }
        let desiredBinding = PusherBinding(
            session: session,
            sessionSignature: sessionSignature,
            pushKey: token,
            owner: owner
        )
        guard
              isDesired(desiredBinding) else {
            return
        }

        SynaraNotificationDiagnostics.record(
            .pusherRegistrationStarted,
            runID: diagnosticRunID
        )
        do {
            let editPolicyDiagnostic = try await desiredBinding.owner.registerPusher(pushKey: token)
            if Task.isCancelled == false,
               isDesired(desiredBinding) {
                registeredBinding = desiredBinding
                isRegistered = true
                SynaraNotificationDiagnostics.record(
                    .pusherRegistrationSucceeded,
                    runID: diagnosticRunID
                )
                if editPolicyDiagnostic != nil {
                    // Pushes arrive, but the server did not keep the rule
                    // that silences edits, so an edited message can alert.
                    logger.info("Push registered without edit suppression", category: .push)
                    registrationStateDescription = Self.registeredWithoutEditSuppressionDescription
                    SynaraNotificationDiagnostics.record(
                        .pusherEditPolicyDegraded,
                        runID: diagnosticRunID
                    )
                } else {
                    registrationStateDescription = String(localized: "Pusher registration complete")
                }
            } else {
                // The target changed while registration was in flight. Remove
                // the stale binding with the exact session that created it;
                // the drain loop will then reconcile the latest target.
                SynaraNotificationDiagnostics.record(
                    .pusherRegistrationSuperseded,
                    runID: diagnosticRunID
                )
                SynaraNotificationDiagnostics.record(
                    .pusherUnregistrationStarted,
                    runID: diagnosticRunID
                )
                do {
                    try await desiredBinding.owner.unregisterPusher(pushKey: desiredBinding.pushKey)
                    SynaraNotificationDiagnostics.record(
                        .pusherUnregistrationSucceeded,
                        runID: diagnosticRunID
                    )
                } catch {
                    logger.error("Stale push registration cleanup failed", category: .push)
                    registeredBinding = desiredBinding
                    isRegistered = false
                    registrationStateDescription = String(localized: "Stale pusher cleanup failed")
                    SynaraNotificationDiagnostics.record(
                        .pusherUnregistrationFailed,
                        runID: diagnosticRunID
                    )
                }
            }
        } catch {
            logger.error("Push registration failed", category: .push)
            isRegistered = false
            registrationStateDescription = String(localized: "Pusher registration failed")
            SynaraNotificationDiagnostics.record(
                .pusherRegistrationFailed,
                runID: diagnosticRunID
            )
        }
    }

    private func sessionSignature(for session: AuthenticatedSession) -> String {
        "\(session.userID)|\(session.deviceID)|\(session.homeserverURL.absoluteString)"
    }

    private func isDesired(_ binding: PusherBinding) -> Bool {
        currentSession == binding.session
            && currentSessionSignature == binding.sessionSignature
            && fullDeviceToken == binding.pushKey
    }

    private func bindingMatchesDesired(
        _ binding: PusherBinding,
        session: AuthenticatedSession,
        sessionSignature: String,
        pushKey: String
    ) -> Bool {
        binding.session == session
            && binding.sessionSignature == sessionSignature
            && binding.pushKey == pushKey
    }

    private func currentDesiredBinding() -> PusherBinding? {
        guard let session = currentSession,
              let sessionSignature = currentSessionSignature,
              let pushKey = fullDeviceToken,
              let owner = currentPusherOwner else {
            return nil
        }
        return PusherBinding(
            session: session,
            sessionSignature: sessionSignature,
            pushKey: pushKey,
            owner: owner
        )
    }

}

enum AppIconBadge {
    static let localApprovalNotSentIdentifierPrefix = "synara.agent-approval.not-sent."

    static func parseBadgeCount(from notificationPayload: [AnyHashable: Any]) -> Int? {
        let flattened = NotificationPushRouteParser.flattenPayload(notificationPayload)
        let candidates: [Any?] = [
            notificationPayload["badge"],
            notificationPayload["badge_count"],
            notificationPayload["synara.badge"],
            flattened["badge"],
            flattened["badge_count"],
            flattened["appBadgeCount"],
            (notificationPayload["aps"] as? [AnyHashable: Any])?["badge"],
            flattened["aps.badge"],
            notificationPayload["notification_summary"],
            flattened["notification_summary"],
            flattened["synara"],
            flattened["synara.notification_summary"],
            flattened["count"]
        ]

        for value in candidates {
            if let badge = badgeCount(from: value) {
                return badge
            }
        }

        return nil
    }

    private static func badgeCount(from value: Any?) -> Int? {
        if let parsed = IntValueParser.parse(value) {
            return parsed
        }
        return extractSummaryBadgeCount(from: value)
    }

    private static func extractSummaryBadgeCount(from value: Any?) -> Int? {
        guard let summary = value as? [AnyHashable: Any] else {
            return nil
        }

        return IntValueParser.parse(summary["appBadgeCount"]) ??
            IntValueParser.parse(summary["badge"]) ??
            IntValueParser.parse(summary["count"])
    }

    static func apply(_ count: Int, logger: LoggingServicing? = nil) {
        let clamped = max(0, count)
        let logger = logger
        Task { @MainActor in
            UNUserNotificationCenter.current().setBadgeCount(clamped) { error in
                if let error {
                    logger?.error("Failed to apply app icon badge: \(error.localizedDescription)", category: .push)
                }
            }
        }
    }

    static func laterItems(from later: LaterServicing) async -> [SynaraLaterListItem] {
        guard case .success(let (items, _)) = await later.loadItems() else {
            return []
        }
        return items
    }

    /// The app owns the icon while it runs: activation, room-list updates and
    /// entering the background apply Core's count. A snapshot that is not
    /// ready keeps the current icon.
    static func applyCurrentSummary(
        roomList: RoomListServicing,
        later: LaterServicing,
        push: PushServicing,
        defaults: UserDefaults? = SynaraSharedConstants.appGroupDefaults(),
        now: Date = Date()
    ) async {
        let state = await roomList.loadRooms()
        let laterItems = await laterItems(from: later)
        guard let summary = NotificationBadgeSummary.appIconBadge(
            roomListState: state,
            laterItems: laterItems,
            now: now
        ) else {
            return
        }
        let listedRooms: [RoomSummary]
        if case .loaded(let rooms) = state {
            listedRooms = rooms
        } else {
            listedRooms = []
        }
        apply(summary, listedRooms: listedRooms, push: push, defaults: defaults)
    }

    static func applyCurrentSummary(
        rooms: [RoomSummary],
        later: LaterServicing,
        push: PushServicing,
        defaults: UserDefaults? = SynaraSharedConstants.appGroupDefaults(),
        now: Date = Date()
    ) async {
        let laterItems = await laterItems(from: later)
        let summary = NotificationBadgeSummary.appIconBadge(
            from: rooms,
            dueReminderCount: NotificationBadgeSummary.dueReminderCount(from: laterItems, now: now)
        )
        apply(summary, listedRooms: rooms, push: push, defaults: defaults)
    }

    /// Stores the count and counted rooms for the notification extension and
    /// removes delivered notifications of listed rooms that needed attention
    /// before and no longer do.
    static func apply(
        _ summary: AppIconBadgeSummary,
        listedRooms: [RoomSummary],
        push: PushServicing,
        defaults: UserDefaults?
    ) {
        let count = Int(clamping: summary.count)
        let attention = Set(summary.attentionRoomIds)
        let previous = SynaraAppIconBadgeStore.replace(
            count: count,
            roomIDs: summary.attentionRoomIds,
            defaults: defaults
        )
        // Only rooms the list shows as read: a room missing from a partial
        // list has not been read.
        let read = previous.subtracting(attention)
            .intersection(listedRooms.map(\.id))
        if read.isEmpty == false {
            push.removeDeliveredNotifications(forRoomIDs: read)
        }
        push.applyAppIconBadge(count)
    }

    /// A background push whose payload badge is 0 means the server counts
    /// nothing unread: clear the icon, the stored rooms, and delivered room
    /// notifications (preserving local failure notices). Other payload
    /// badges are in the gateway's per-message unit and are ignored.
    static func applyBackgroundPayloadBadge(
        _ payloadBadge: Int?,
        push: PushServicing?,
        defaults: UserDefaults? = SynaraSharedConstants.appGroupDefaults()
    ) {
        guard payloadBadge == 0 else {
            return
        }
        SynaraAppIconBadgeStore.clear(defaults: defaults)
        if let push {
            push.removeAllDeliveredRoomNotifications()
            push.applyAppIconBadge(0)
        } else {
            removeAllDeliveredRoomNotifications()
            apply(0)
        }
    }

    /// Removes delivered room notifications while keeping local notices such
    /// as failed background approval decisions.
    static func removeAllDeliveredRoomNotifications(
        center: UNUserNotificationCenter = .current()
    ) {
        center.getDeliveredNotifications { notifications in
            let identifiers = deliveredRoomNotificationIdentifiers(
                notifications.map { ($0.request.identifier, $0.request.content) }
            )
            if identifiers.isEmpty == false {
                center.removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }
    }

    static func deliveredRoomNotificationIdentifiers(
        _ notifications: [(identifier: String, content: UNNotificationContent)]
    ) -> [String] {
        notifications.compactMap { notification in
            notification.identifier.hasPrefix(localApprovalNotSentIdentifierPrefix)
                ? nil
                : notification.identifier
        }
    }

    /// Delivered notifications carry the gateway payload, whose `room_id`
    /// the shared parser reads; `threadIdentifier` is checked too.
    static func removeDeliveredNotifications(
        forRoomIDs roomIDs: Set<String>,
        center: UNUserNotificationCenter = .current()
    ) {
        guard roomIDs.isEmpty == false else {
            return
        }
        center.getDeliveredNotifications { notifications in
            let identifiers = deliveredNotificationIdentifiers(
                notifications.map { ($0.request.identifier, $0.request.content) },
                forRoomIDs: roomIDs
            )
            if identifiers.isEmpty == false {
                center.removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }
    }

    static func deliveredNotificationIdentifiers(
        _ notifications: [(identifier: String, content: UNNotificationContent)],
        forRoomIDs roomIDs: Set<String>
    ) -> [String] {
        notifications.compactMap { notification in
            if roomIDs.contains(notification.content.threadIdentifier) {
                return notification.identifier
            }
            guard let roomID = try? SynaraNotificationPreviewPayloadParser
                .reference(from: notification.content.userInfo, trimWhitespace: true).get().roomID,
                  roomIDs.contains(roomID) else {
                return nil
            }
            return notification.identifier
        }
    }

    /// Removes delivered notifications matching any of `eventIDs` (e.g. an
    /// agent approval request after it has been approved, denied, or expired).
    static func removeDeliveredNotifications(
        forEventIDs eventIDs: Set<String>,
        center: UNUserNotificationCenter = .current()
    ) {
        guard eventIDs.isEmpty == false else {
            return
        }
        center.getDeliveredNotifications { notifications in
            let identifiers = deliveredNotificationIdentifiers(
                notifications.map { ($0.request.identifier, $0.request.content) },
                forEventIDs: eventIDs
            )
            if identifiers.isEmpty == false {
                center.removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }
    }

    static func deliveredNotificationIdentifiers(
        _ notifications: [(identifier: String, content: UNNotificationContent)],
        forEventIDs eventIDs: Set<String>
    ) -> [String] {
        guard eventIDs.isEmpty == false else {
            return []
        }
        return notifications.compactMap { notification in
            if let eventID = try? SynaraNotificationPreviewPayloadParser
                .reference(from: notification.content.userInfo, trimWhitespace: true).get().eventID,
               eventIDs.contains(eventID) {
                return notification.identifier
            }
            let candidates = NotificationPushRouteParser.flattenPayload(notification.content.userInfo)
            for key in ["event_id", "eventId"] {
                if let raw = candidates[key] as? String {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty == false, eventIDs.contains(trimmed) {
                        return notification.identifier
                    }
                }
            }
            return nil
        }
    }
}

enum IntValueParser {
    static func parse(_ value: Any?) -> Int? {
        switch value {
        case let intValue as Int:
            return intValue
        case let stringValue as String:
            return Int(stringValue)
        case let number as NSNumber:
            return number.intValue
        case let doubleValue as Double:
            return Int(doubleValue)
        default:
            return nil
        }
    }
}

struct NotificationPayloadAlertShape: Equatable {
    let alertKind: String
    let hasTitle: Bool
    let titleLength: Int
    let hasBody: Bool
    let bodyLength: Int
    let category: String?
    let hasRoomID: Bool
    let hasEventID: Bool
    let synaraKind: String?
    let contentAvailable: Bool
    let mutableContent: Bool

    var logSummary: String {
        [
            "alert=\(alertKind)",
            "title=\(hasTitle ? "present:\(titleLength)" : "missing")",
            "body=\(hasBody ? "present:\(bodyLength)" : "missing")",
            "category=\(category ?? "none")",
            "room_id=\(hasRoomID ? "present" : "missing")",
            "event_id=\(hasEventID ? "present" : "missing")",
            "synara_kind=\(synaraKind ?? "none")",
            "content_available=\(contentAvailable)",
            "mutable_content=\(mutableContent)"
        ].joined(separator: " ")
    }
}

private struct DisabledMatrixPusherService: MatrixPusherServicing {
    var isGatewayConfigured: Bool { false }
    var configuredGatewayURL: URL? { nil }

    func bindPusher(to session: AuthenticatedSession) throws -> MatrixPusherAccountServicing {
        _ = session
        return DisabledMatrixPusherAccountService()
    }
}

private final class DisabledMatrixPusherAccountService: MatrixPusherAccountServicing {
    func registerPusher(pushKey: String) async throws -> String? {
        _ = pushKey
        return nil
    }

    func unregisterPusher(pushKey: String) async throws {
        _ = pushKey
    }

    func unregisterAllPushersForDevice(lastPushKey: String?) async throws {
        _ = lastPushKey
    }
}

enum NotificationPushRouteParser {
    static func alertShape(from payload: [AnyHashable: Any]) -> NotificationPayloadAlertShape {
        let aps = payload["aps"] as? [AnyHashable: Any]
        let alertValue = aps?["alert"]
        let alertKind: String
        let title: String?
        let body: String?

        if let alert = alertValue as? String {
            alertKind = "string"
            title = nil
            body = alert
        } else if let alert = alertValue as? [AnyHashable: Any] {
            alertKind = "dictionary"
            title = alert["title"] as? String
            body = alert["body"] as? String
        } else if alertValue == nil {
            alertKind = "missing"
            title = nil
            body = nil
        } else {
            alertKind = "other"
            title = nil
            body = nil
        }

        let normalizedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedBody = body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidates = flattenPayload(payload)
        let synara = payload["synara"] as? [AnyHashable: Any]

        return NotificationPayloadAlertShape(
            alertKind: alertKind,
            hasTitle: normalizedTitle.isEmpty == false,
            titleLength: normalizedTitle.count,
            hasBody: normalizedBody.isEmpty == false,
            bodyLength: normalizedBody.count,
            category: aps?["category"] as? String,
            hasRoomID: (candidates["room_id"] as? String)?.isEmpty == false || (candidates["roomId"] as? String)?.isEmpty == false,
            hasEventID: (candidates["event_id"] as? String)?.isEmpty == false || (candidates["eventId"] as? String)?.isEmpty == false,
            synaraKind: synara?["kind"] as? String,
            contentAvailable: IntValueParser.parse(aps?["content-available"]) == 1,
            mutableContent: IntValueParser.parse(aps?["mutable-content"]) == 1
        )
    }

    static func route(from payload: [AnyHashable: Any]) -> AppRoute? {
        let candidates = flattenPayload(payload)

        if let roomID = candidates["room_id"] as? String {
            let eventID = candidates["event_id"] as? String
            return AppRoute.room(id: roomID, eventID: eventID)
        }

        if let route = candidates["route"] as? String,
           let parsed = parseRoute(route) {
            return parsed
        }

        if let routePath = candidates["synara.route"] as? String,
           let parsed = parseRoute(routePath) {
            return parsed
        }

        if let route = candidates["roomId"] as? String,
           let eventID = candidates["eventId"] as? String {
            return AppRoute.room(id: route, eventID: eventID)
        }

        if let route = candidates["roomId"] as? String {
            return AppRoute.room(id: route)
        }

        return nil
    }

    static func sparseEventID(from payload: [AnyHashable: Any]) -> String? {
        let candidates = flattenPayload(payload)
        if let roomID = candidates["room_id"] as? String, roomID.isEmpty == false {
            return nil
        }
        if let roomID = candidates["roomId"] as? String, roomID.isEmpty == false {
            return nil
        }

        let eventCandidates: [Any?] = [
            payload["event_id"],
            payload["eventId"],
            candidates["event_id"],
            candidates["eventId"]
        ]

        for value in eventCandidates {
            if let eventID = value as? String, eventID.isEmpty == false {
                return eventID
            }
        }

        return nil
    }

    static func flattenPayload(_ payload: [AnyHashable: Any]) -> [String: Any] {
        var result: [String: Any] = [:]

        for (key, value) in payload {
            let keyString = key as? String

            if let keyString {
                result[keyString] = value
            }

            if let keyString,
               keyStringIsContainer(keyString),
               let nested = value as? [AnyHashable: Any] {
                result.merge(flattenPayload(nested)) { _, new in new }
            }
        }

        return result
    }

    private static func parseRoute(_ route: String) -> AppRoute? {
        if let routeURL = URL(string: route),
           let direct = directRoute(from: routeURL) {
            return direct
        }

        if let parsed = parseRoutePath(route) {
            return parsed
        }

        return nil
    }

    private static func directRoute(from routeURL: URL) -> AppRoute? {
        if let parsed = AppDeepLink(url: routeURL) {
            return parsed.toAppRoute()
        }

        guard let host = routeURL.host?.lowercased() else {
            return nil
        }

        if host == "route" {
            let encodedPath = String(routeURL.path.dropFirst())
           
            return parseRoutePath(encodedPath)
        }

        if host == "synara.app" {
            let pathSegments = routeURL.path.split(separator: "/").map(String.init)
            if pathSegments.first == "r", pathSegments.count > 1 {
                return parseRoutePath(pathSegments.dropFirst().joined(separator: "/"))
            }
        }

        return nil
    }

    private static func parseRoutePath(_ routePath: String) -> AppRoute? {
        let normalized = routePath.hasPrefix("/") ? routePath : "/\(routePath)"
        let decoded = normalized.removingPercentEncoding ?? normalized
        let routeURL = URL(string: "synara://host\(decoded)")
        if let parsed = routeURL.flatMap({ AppDeepLink(url: $0)?.toAppRoute() }) {
            return parsed
        }

        return nil
    }

    private static func keyStringIsContainer(_ keyString: String) -> Bool {
        let containerKeys: Set<String> = ["content", "synara", "notification", "room"]
        return containerKeys.contains(keyString)
    }
}

private extension AppDeepLink {
    func toAppRoute() -> AppRoute {
        switch self {
        case .room(let id, let eventID):
            return .room(id: id, eventID: eventID)
        case .settings, .settingsPage:
            return .settings
        case .activity:
            return .activity
        case .later:
            return .later
        }
    }
}
