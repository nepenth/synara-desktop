import Foundation
import OSLog
import Security
import SynaraNseCore
import UserNotifications
import Darwin.Mach

final class NotificationService: UNNotificationServiceExtension {
    private let logger = Logger(
        subsystem: "com.whylandcreative.synara.notification-service",
        category: "preview"
    )
    private let coordinator = NotificationDeliveryCoordinator()
    private let resolutionGate = NotificationResolutionGate()

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let content = SynaraNotificationPresentationPolicy.fallback(from: request.content)
        let incomingRoomID = try? SynaraNotificationPreviewPayloadParser
            .reference(from: request.content.userInfo, trimWhitespace: true).get().roomID
        let incomingPayloadBadge = request.content.badge
        // Preview the conversation-unit badge for the deadline fallback without
        // mutating SynaraAppIconBadgeStore yet; commit only if this push is
        // actually delivered (not suppressed by agent notification policy).
        content.badge = SynaraAppIconBadgeStore.previewBadgeForIncomingPush(
            roomID: incomingRoomID,
            payloadBadge: incomingPayloadBadge
        )
        let commitBadge: (UNMutableNotificationContent) -> Void = { mutable in
            mutable.badge = SynaraAppIconBadgeStore.badgeForIncomingPush(
                roomID: incomingRoomID,
                payloadBadge: incomingPayloadBadge
            )
        }
        let requestID = coordinator.begin(
            content: content,
            onExpire: commitBadge,
            handler: contentHandler
        )
        SynaraNotificationDiagnostics.record(.received, runID: requestID)

        let showPreview = SynaraNotificationPreviewPreference.isEnabled()
        let timeSensitiveApprovals = SynaraTimeSensitiveAgentApprovalPreference.isEnabled()
        let approvalDetails = SynaraApprovalNotificationDetailsPreference.isEnabled()
        let payload: SynaraNotificationPreviewPayload
        switch SynaraNotificationPreviewPayloadParser.parse(request.content.userInfo) {
        case .success(let reference):
            payload = reference
        case .failure(let failure):
            logger.info("preview stage=payload-invalid")
            SynaraNotificationDiagnostics.record(.payloadInvalid, runID: requestID)
            SynaraNotificationDiagnostics.record(failure.stage, runID: requestID)
            deliver(content, requestID: requestID, commitBadge: commitBadge)
            return
        }
        guard SynaraSharedConstants.appGroupDefaults() != nil else {
            logger.error("preview stage=app-group-unavailable")
            SynaraNotificationDiagnostics.record(.appGroupUnavailable, runID: requestID)
            deliver(content, requestID: requestID, commitBadge: commitBadge)
            return
        }
        guard showPreview || timeSensitiveApprovals || SynaraNotificationCapabilities.filteringEnabled() else {
            logger.info("preview stage=preferences-disabled")
            SynaraNotificationDiagnostics.record(.preferencesDisabled, runID: requestID)
            deliver(content, requestID: requestID, commitBadge: commitBadge)
            return
        }

        logger.info("preview stage=resolution-started")
        SynaraNotificationDiagnostics.record(.resolutionQueued, runID: requestID)
        let resolver = MatrixNotificationPreviewResolver()
        let logger = self.logger
        let enrichmentTask = Task { [coordinator, resolutionGate] in
            guard await resolutionGate.acquire() else {
                SynaraNotificationDiagnostics.record(.resolutionCancelled, runID: requestID)
                coordinator.deliver(content, requestID: requestID, finalizeContent: commitBadge) {
                    SynaraNotificationDiagnostics.record(.delivered, runID: requestID)
                }
                return
            }
            if Task.isCancelled {
                await resolutionGate.release()
                SynaraNotificationDiagnostics.record(.resolutionCancelled, runID: requestID)
                coordinator.deliver(content, requestID: requestID, finalizeContent: commitBadge) {
                    SynaraNotificationDiagnostics.record(.delivered, runID: requestID)
                }
                return
            }
            SynaraNotificationDiagnostics.record(.resolutionStarted, runID: requestID)
            let resolved = await resolver.resolve(
                for: payload,
                retainMessageBody: showPreview,
                retainApprovalDetails: approvalDetails,
                onRequest: { request in
                    coordinator.installCoreCancellation(
                        { request.cancel() },
                        requestID: requestID
                    )
                },
                recordStage: { stage in
                    SynaraNotificationDiagnostics.record(stage, runID: requestID)
                }
            )
            await resolutionGate.release()
            if case .event(let resolved) = resolved {
                // Ordinary previews do not wait on another OS settings lookup.
                // The Matrix owner is already dropped; release its gate before
                // querying notification authorization for a verified approval.
                // Same per-room budget as desktop: a flood of prompts in one
                // room cannot keep raising Focus-bypassing, actionable alerts.
                let urgentApproval = timeSensitiveApprovals && resolved.isAgentApproval
                    && SynaraAgentApprovalFreshness.isFresh(
                        originServerTimestampMS: resolved.originServerTimestampMS
                    )
                    && SynaraApprovalAlertRateLimit.reserve(roomID: payload.roomID)
                var criticalAlertsAuthorized = false
                if SynaraNotificationCapabilities.criticalAlertsEnabled(), urgentApproval {
                    let settings = await UNUserNotificationCenter.current().notificationSettings()
                    criticalAlertsAuthorized = settings.criticalAlertSetting == .enabled
                }
                guard Task.isCancelled == false else { return }
                let diagnosticStage = SynaraNotificationPresentationPolicy.applyResolvedEvent(
                    to: content,
                    preview: resolved.preview,
                    showPreview: showPreview,
                    approvalAlertsEnabled: timeSensitiveApprovals,
                    isAgentApproval: urgentApproval,
                    originServerTimestampMS: resolved.originServerTimestampMS,
                    criticalAlertsAuthorized: criticalAlertsAuthorized,
                    approvalSummary: resolved.approvalSummary
                )
                logger.info("preview stage=resolved")
                SynaraNotificationDiagnostics.record(diagnosticStage, runID: requestID)
            } else if case .agentPolicyFiltered = resolved {
                guard Task.isCancelled == false else { return }
                if let suppressed = SynaraAgentNotificationSuppressionPolicy.content(
                    for: .agentPolicyFiltered,
                    filteringEnabled: SynaraNotificationCapabilities.filteringEnabled()
                ) {
                    coordinator.deliver(suppressed, requestID: requestID) {
                        if incomingPayloadBadge?.intValue == 0 {
                            SynaraAppIconBadgeStore.clear()
                        }
                        SynaraNotificationDiagnostics.record(.agentPolicySuppressed, runID: requestID)
                        SynaraNotificationDiagnostics.record(.delivered, runID: requestID)
                    }
                    return
                }
            } else {
                logger.error("preview stage=resolution-failed")
            }
            coordinator.deliver(content, requestID: requestID, finalizeContent: commitBadge) {
                SynaraNotificationDiagnostics.record(.delivered, runID: requestID)
            }
        }
        coordinator.install(task: enrichmentTask, requestID: requestID)
    }

    override func serviceExtensionTimeWillExpire() {
        logger.error("preview stage=system-deadline")
        let expiredRequestIDs = coordinator.expireAll()
        SynaraNotificationDiagnostics.recordDeadlineDeliveries(for: expiredRequestIDs)
    }

    private func deliver(
        _ content: UNNotificationContent,
        requestID: UUID,
        commitBadge: ((UNMutableNotificationContent) -> Void)?
    ) {
        coordinator.deliver(content, requestID: requestID, finalizeContent: commitBadge) {
            SynaraNotificationDiagnostics.record(.delivered, runID: requestID)
        }
    }

}

private struct StoredSynaraSession: Decodable {
    let userID: String
    let homeserverURL: URL
}

private struct StoredSynaraSessionEnvelope: Decodable {
    let version: Int
    let session: StoredSynaraSession
}

private struct NotificationSessionStore {
    private let service = "com.whylandcreative.synara.session"
    private let account = "current"

    func load() -> StoredSynaraSession? {
        guard let accessGroup = Self.sharedAccessGroup() else {
            return nil
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }

        if let envelope = try? JSONDecoder().decode(StoredSynaraSessionEnvelope.self, from: data),
           envelope.version == 1 {
            return envelope.session
        }

        return try? JSONDecoder().decode(StoredSynaraSession.self, from: data)
    }

    static func sharedAccessGroup(bundle: Bundle = .main) -> String? {
        guard let value = bundle.object(forInfoDictionaryKey: SynaraSharedConstants.keychainAccessGroupInfoKey) as? String else {
            return nil
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false,
              trimmed.contains("$(") == false else {
            return nil
        }

        return trimmed
    }
}

private struct MatrixNotificationPreviewResolver {
    private let sessionStore: NotificationSessionStore
    private let logger = Logger(
        subsystem: "com.whylandcreative.synara.notification-service",
        category: "preview"
    )

    init(sessionStore: NotificationSessionStore = NotificationSessionStore()) {
        self.sessionStore = sessionStore
    }

    func resolve(
        for payload: SynaraNotificationPreviewPayload,
        retainMessageBody: Bool,
        retainApprovalDetails: Bool,
        onRequest: (NsePreviewRequest) -> Void,
        recordStage: (SynaraNotificationDiagnostics.Stage) -> Void
    ) async -> NotificationPreviewResolution {
        let fileManager = FileManager.default
        guard Task.isCancelled == false else {
            logger.info("preview stage=cancelled-before-restore")
            return .unavailable
        }
        guard let session = sessionStore.load() else {
            logger.error("preview stage=shared-session-missing")
            recordStage(.sharedSessionMissing)
            return .unavailable
        }
        guard let storeRoot = SynaraSharedConstants.sharedCoreStoreRoot(fileManager: fileManager),
              SynaraSharedConstants.sharedCoreStoreIsReady(at: storeRoot, fileManager: fileManager) else {
            logger.error("preview stage=shared-store-not-ready")
            recordStage(.sharedStoreNotReady)
            return .unavailable
        }

        let memorySampler = NotificationMemorySampler()
        await memorySampler.capture()
        let samplingTask = Task {
            while Task.isCancelled == false {
                await memorySampler.capture()
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer { samplingTask.cancel() }
        do {
            let request = NsePreviewRequest(
                store: NotificationKeychainNseSecretVault(),
                userId: session.userID,
                homeserverUrl: session.homeserverURL.absoluteString,
                storeRoot: storeRoot.path,
                roomId: payload.roomID,
                eventId: payload.eventID,
                // `Synara-iOS-NSE/<version>` in the extension's requests.
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            )
            onRequest(request)
            guard Task.isCancelled == false else {
                request.cancel()
                return .unavailable
            }
            recordStage(.coreResolutionStarted)
            let event = try await request.resolve()
            await memorySampler.capture()
            let peakKB = await memorySampler.peakFootprintKB
            logger.info("preview memory peak_footprint_kb=\(peakKB, privacy: .public)")
            guard Task.isCancelled == false else { return .unavailable }
            return .event(ResolvedNotificationEvent(
                preview: SynaraMatrixEventPreviewComposer.preview(from: SynaraMatrixEventPreviewInput(
                    eventType: event.eventType,
                    senderID: event.senderId,
                    body: retainMessageBody ? event.body : nil,
                    messageType: event.messageType
                )),
                isAgentApproval: event.isAgentApproval,
                approvalSummary: event.isAgentApproval && retainApprovalDetails
                    ? SynaraAgentApprovalSummary(
                        sender: event.senderId,
                        reason: event.approvalReason,
                        command: event.approvalCommand
                    )
                    : nil,
                originServerTimestampMS: event.originServerTs
            ))
        } catch {
            await memorySampler.capture()
            let peakKB = await memorySampler.peakFootprintKB
            logger.error("preview memory failed_peak_footprint_kb=\(peakKB, privacy: .public)")
            logger.error("preview stage=core-resolution-error")
            if let coreError = error as? NseCoreError,
               case let .Failed(code, _) = coreError {
                recordStage(SynaraNotificationDiagnostics.previewFailureStage(coreCode: code))
                if code == "p4-s11-nse-agent-policy-filtered" { return .agentPolicyFiltered }
            } else {
                recordStage(.coreResolutionFailed)
            }
            return .unavailable
        }
    }
}

private enum NotificationPreviewResolution {
    case event(ResolvedNotificationEvent)
    case agentPolicyFiltered
    case unavailable
}

private struct ResolvedNotificationEvent {
    let preview: SynaraNotificationPreview?
    let isAgentApproval: Bool
    let approvalSummary: SynaraAgentApprovalSummary?
    let originServerTimestampMS: UInt64
}

private actor NotificationMemorySampler {
    private(set) var peakFootprintKB: UInt64 = 0

    func capture() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard status == KERN_SUCCESS else { return }
        peakFootprintKB = max(peakFootprintKB, info.phys_footprint / 1_024)
    }
}

private final class NotificationKeychainNseSecretVault: NseSecretVault, @unchecked Sendable {
    private let service = "com.whylandcreative.synara.core-vault"
    private let accessGroup: String?

    init(bundle: Bundle = .main) {
        self.accessGroup = NotificationSessionStore.sharedAccessGroup(bundle: bundle)
    }

    func get(key: String) throws -> Data? {
        guard let accessGroup else { throw Self.unavailable }
        var query = baseQuery(key: key, accessGroup: accessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Self.unavailable }
        return item as? Data
    }

    /// Persist a rotated OAuth 2.0 session envelope back to the shared Keychain
    /// while the cross-process refresh lock is held. Refuses any non-session key
    /// so store encryption keys remain strictly read-only from the extension.
    func saveRotatedSession(key: String, value: Data) throws {
        guard key.hasPrefix("matrix-session:") else { throw Self.unavailable }
        guard let accessGroup else { throw Self.unavailable }
        let query = baseQuery(key: key, accessGroup: accessGroup)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: value,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = value
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw Self.unavailable }
            return
        }
        throw Self.unavailable
    }

    private func baseQuery(key: String, accessGroup: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: accessGroup,
        ]
    }

    private static var unavailable: NseSecretVaultError {
        .Unavailable(
            code: "p4-s3-secret-vault-unavailable",
            description: "The secret store is unavailable."
        )
    }
}
