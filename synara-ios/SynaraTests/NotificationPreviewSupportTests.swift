import XCTest
import UserNotifications
@testable import Synara

final class NotificationPreviewSupportTests: XCTestCase {
    func testPreviewReferenceRejectsConflictsWithoutFlatteningThemAway() throws {
        XCTAssertEqual(
            try SynaraNotificationPreviewPayloadParser.parse(["room_id": "!Nhcu5BS-UMnFX7hBVfVSoXiD7OgH6iRT-xyIuqDnpYQ", "event_id": "$event"]).get().roomID,
            "!Nhcu5BS-UMnFX7hBVfVSoXiD7OgH6iRT-xyIuqDnpYQ"
        )
        let same: [AnyHashable: Any] = [
            "room_id": "!room:example.org", "event_id": "$event",
            "synara.room_id": "!room:example.org",
            "synara": ["room_id": " !room:example.org ", "event_id": "$event"]
        ]
        XCTAssertEqual(try SynaraNotificationPreviewPayloadParser.parse(same).get().roomID, "!room:example.org")
        for payload: [AnyHashable: Any] in [
            ["room_id": "!one:example.org", "event_id": "$event", "synara": ["room_id": "!two:example.org"]],
            ["room_id": "!room:example.org", "synara.event_id": "$one", "synara": ["event_id": "$two"]],
            ["room_id": "!room:example.org", "event_id": 42, "synara": ["event_id": "$event"]]
        ] {
            XCTAssertNil(SynaraNotificationPreviewPayloadParser.payload(from: payload))
        }
    }

    func testPayloadFailuresExposeOnlyFixedReasonsAndBoundTraversal() {
        func stage(_ payload: [AnyHashable: Any]) -> SynaraNotificationDiagnostics.Stage? {
            guard case .failure(let failure) = SynaraNotificationPreviewPayloadParser.parse(payload) else { return nil }
            return failure.stage
        }
        XCTAssertEqual(stage(["aps": ["badge": 3]]), .payloadNoEventReference)
        XCTAssertEqual(stage(["event_id": "$event"]), .payloadMissingRoom)
        XCTAssertEqual(stage(["room_id": "!room:example.org"]), .payloadMissingEvent)
        XCTAssertEqual(stage(["room_id": "!room:example.org", "event_id": 42]), .payloadIdentifierTypeInvalid)
        XCTAssertEqual(stage(["room_id": "!room:example.org", "event_id": "event"]), .payloadIdentifiersInvalid)
        XCTAssertEqual(stage(["room_id": "!room:example.org", "event_id": "$event\u{202e}"]), .payloadIdentifiersInvalid)
        var nested: [AnyHashable: Any] = ["room_id": "!room:example.org", "event_id": "$event"]
        for _ in 0..<14 { nested = ["wrapper": nested] }
        XCTAssertEqual(stage(nested), .payloadComplexityExceeded)
        var wide: [AnyHashable: Any] = ["room_id": "!room:example.org", "event_id": "$event"]
        for index in 0..<513 { wide["field\(index)"] = false }
        XCTAssertEqual(stage(wide), .payloadComplexityExceeded)
    }

    func testTypedCoreFailureStagesKeepInitializationAndFetchCausesDistinct() {
        for (code, stage): (String, SynaraNotificationDiagnostics.Stage) in [
            ("p4-s11-nse-client-init-failed", .coreClientInitFailed),
            ("p4-s11-nse-event-fetch-failed", .coreFetchFailed),
            ("p4-s11-nse-session-rejected", .coreSessionRejected),
            ("p4-s11-nse-network-timeout", .coreNetworkTimeout),
            ("p4-s11-nse-store-lock-failed", .coreStoreLockFailed),
            ("p4-s11-nse-sliding-sync-version-missing", .coreSlidingSyncVersionMissing),
            ("p4-s11-nse-invalid-response", .coreInvalidResponse)
        ] {
            XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: code), stage)
        }
        XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: "token-secret"), .coreResolutionFailed)
    }

    func testSuppressionRequiresExplicitPolicyResultAndSupportedBuild() {
        XCTAssertNil(SynaraAgentNotificationSuppressionPolicy.content(for: .agentPolicyFiltered, filteringEnabled: false))
        for stage in [SynaraNotificationDiagnostics.Stage.coreFetchFailed, .coreDecryptionUnavailable, .coreEventFiltered, .resolvedApproval] {
            XCTAssertNil(SynaraAgentNotificationSuppressionPolicy.content(for: stage, filteringEnabled: true))
        }
        let content = SynaraAgentNotificationSuppressionPolicy.content(for: .agentPolicyFiltered, filteringEnabled: true)
        XCTAssertEqual(content?.title, "")
        XCTAssertEqual(content?.body, "")
        XCTAssertNil(content?.sound)
        XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: "p4-s11-nse-agent-policy-filtered"), .agentPolicyFiltered)
    }

    func testCriticalPermissionIsRequestedOnlyWhenAvailableToTheApp() {
        let unsupported = SynaraNotificationAuthorizationPolicy.options(criticalAlertsSupported: false)
        XCTAssertTrue(unsupported.contains([.alert, .badge, .sound]))
        XCTAssertFalse(unsupported.contains(.criticalAlert))
        XCTAssertTrue(SynaraNotificationAuthorizationPolicy.options(criticalAlertsSupported: true)
            .contains(.criticalAlert))
    }

    func testGatewayHintsCannotGrantActionsUrgencyOrPreviewDisclosure() {
        let gateway = UNMutableNotificationContent()
        gateway.title = "Private sender"
        gateway.body = "Private command"
        gateway.categoryIdentifier = "synara.agent-approval"
        gateway.interruptionLevel = .critical
        gateway.sound = .defaultCritical
        gateway.userInfo = ["room_id": "!room:example.org", "event_id": "$event"]
        gateway.badge = 3
        let fallback = SynaraNotificationPresentationPolicy.fallback(from: gateway)
        XCTAssertEqual(fallback.title, "Synara")
        XCTAssertEqual(fallback.body, "New activity")
        XCTAssertEqual(fallback.categoryIdentifier, "")
        XCTAssertEqual(fallback.interruptionLevel, .active)
        XCTAssertEqual(fallback.userInfo["event_id"] as? String, "$event")
        XCTAssertEqual(fallback.badge, 3)
    }

    func testFreshApprovalShowsCoreSummaryEvenWithPreviewsOff() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let summary = SynaraAgentApprovalSummary(
            sender: "Forge",
            reason: "find -delete",
            command: "find /tmp/forge-approval-test-dir -delete"
        )
        for showPreview in [false, true] {
            let content = SynaraNotificationPresentationPolicy.fallback(from: UNMutableNotificationContent())
            let stage = SynaraNotificationPresentationPolicy.applyResolvedEvent(
                to: content, preview: .init(title: "Forge", body: "⚠️ **Dangerous command"),
                showPreview: showPreview, approvalAlertsEnabled: true, isAgentApproval: true,
                originServerTimestampMS: 2_000_000_000, criticalAlertsAuthorized: false,
                approvalSummary: summary, now: now
            )
            XCTAssertEqual(stage, .resolvedApproval)
            XCTAssertEqual(content.title, "Forge: find -delete")
            XCTAssertEqual(content.body, "find /tmp/forge-approval-test-dir -delete")
            XCTAssertEqual(content.categoryIdentifier, "synara.agent-approval")
        }
    }

    func testApprovalSummaryIsIgnoredWhenExpiredOrEmpty() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let expired = SynaraNotificationPresentationPolicy.fallback(from: UNMutableNotificationContent())
        _ = SynaraNotificationPresentationPolicy.applyResolvedEvent(
            to: expired, preview: nil, showPreview: false,
            approvalAlertsEnabled: true, isAgentApproval: true,
            originServerTimestampMS: 1_000, criticalAlertsAuthorized: false,
            approvalSummary: .init(sender: "Forge", reason: "find -delete", command: "rm x"), now: now
        )
        XCTAssertEqual(expired.title, "Synara")
        XCTAssertEqual(expired.body, "New activity")

        let empty = SynaraNotificationPresentationPolicy.fallback(from: UNMutableNotificationContent())
        _ = SynaraNotificationPresentationPolicy.applyResolvedEvent(
            to: empty, preview: nil, showPreview: false,
            approvalAlertsEnabled: true, isAgentApproval: true,
            originServerTimestampMS: 2_000_000_000, criticalAlertsAuthorized: false,
            approvalSummary: .init(sender: "Forge", reason: " ", command: nil), now: now
        )
        XCTAssertEqual(empty.title, "Agent approval needed")

        let partial = SynaraAgentApprovalSummary(sender: nil, reason: nil, command: "rm -rf build")
        XCTAssertEqual(partial.title, "Agent: Approval required")
        XCTAssertEqual(partial.body, "rm -rf build")
    }

    func testApprovalDetailsPreferenceDefaultsOn() throws {
        let suite = "synara.tests.approval-details.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(SynaraApprovalNotificationDetailsPreference.isEnabled(defaults: defaults))
        defaults.set(false, forKey: SynaraSharedConstants.approvalNotificationDetailsKey)
        XCTAssertFalse(SynaraApprovalNotificationDetailsPreference.isEnabled(defaults: defaults))
    }

    func testUrgentApprovalAlertsAreRateLimitedPerRoomAcrossExtensionRuns() throws {
        let suite = "synara.tests.approval-rate.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 2_000_000)
        for second in 0..<SynaraApprovalAlertRateLimit.alertsPerRoomPerWindow {
            XCTAssertTrue(SynaraApprovalAlertRateLimit.reserve(
                roomID: "!ops:example.org",
                now: start.addingTimeInterval(TimeInterval(second)),
                defaults: defaults
            ))
        }
        XCTAssertFalse(SynaraApprovalAlertRateLimit.reserve(
            roomID: "!ops:example.org", now: start.addingTimeInterval(10), defaults: defaults
        ))
        XCTAssertTrue(SynaraApprovalAlertRateLimit.reserve(
            roomID: "!other:example.org", now: start.addingTimeInterval(10), defaults: defaults
        ))
        // The first alert leaves the one-minute window and frees one slot.
        let later = start.addingTimeInterval(SynaraApprovalAlertRateLimit.windowSeconds + 0.5)
        XCTAssertTrue(SynaraApprovalAlertRateLimit.reserve(roomID: "!ops:example.org", now: later, defaults: defaults))
        XCTAssertFalse(SynaraApprovalAlertRateLimit.reserve(roomID: "!ops:example.org", now: later, defaults: defaults))
    }

    func testVerifiedFreshApprovalUsesCriticalOnlyWithOSAuthorization() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        for authorized in [false, true] {
            let content = SynaraNotificationPresentationPolicy.fallback(from: UNMutableNotificationContent())
            let stage = SynaraNotificationPresentationPolicy.applyResolvedEvent(
                to: content, preview: nil, showPreview: false,
                approvalAlertsEnabled: true, isAgentApproval: true,
                originServerTimestampMS: 2_000_000_000,
                criticalAlertsAuthorized: authorized, now: now
            )
            XCTAssertEqual(content.categoryIdentifier, "synara.agent-approval")
            XCTAssertEqual(content.interruptionLevel, authorized ? .critical : .timeSensitive)
            XCTAssertEqual(content.title, "Agent approval needed")
            XCTAssertEqual(stage, authorized ? .resolvedCriticalApproval : .resolvedApproval)
        }
    }

    func testSilentEventPreviewAndExpiredApprovalPreserveZeroBadge() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        for (approval, timestamp) in [
            (false, UInt64(2_000_000_000)),
            (true, UInt64(1_999_700_000))
        ] {
            let gateway = UNMutableNotificationContent()
            gateway.badge = 0
            gateway.sound = nil
            let content = SynaraNotificationPresentationPolicy.fallback(from: gateway)
            XCTAssertEqual(content.badge, 0)
            XCTAssertNil(content.sound)

            let stage = SynaraNotificationPresentationPolicy.applyResolvedEvent(
                to: content, preview: .init(title: "Sender", body: "Message"), showPreview: true,
                approvalAlertsEnabled: true, isAgentApproval: approval,
                originServerTimestampMS: timestamp, criticalAlertsAuthorized: true, now: now
            )
            XCTAssertEqual(stage, .resolvedPreview)
            XCTAssertEqual(content.title, "Sender")
            XCTAssertEqual(content.body, "Message")
            XCTAssertEqual(content.badge, 0)
            XCTAssertNil(content.sound)
            XCTAssertEqual(content.categoryIdentifier, "")
            XCTAssertEqual(content.interruptionLevel, .active)
        }
    }

    func testOrdinaryExpiredAndDisabledApprovalAlertsNeverEscalate() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        for (enabled, approval, timestamp) in [
            (true, false, UInt64(2_000_000_000)),
            (false, true, UInt64(2_000_000_000)),
            (true, true, UInt64(1_999_700_000))
        ] {
            let content = SynaraNotificationPresentationPolicy.fallback(from: UNMutableNotificationContent())
            let stage = SynaraNotificationPresentationPolicy.applyResolvedEvent(
                to: content, preview: .init(title: "Sender", body: "Message"), showPreview: true,
                approvalAlertsEnabled: enabled, isAgentApproval: approval,
                originServerTimestampMS: timestamp, criticalAlertsAuthorized: true, now: now
            )
            XCTAssertEqual(content.interruptionLevel, .active)
            XCTAssertEqual(content.categoryIdentifier, "")
            XCTAssertEqual(content.body, "Message")
            XCTAssertEqual(stage, .resolvedPreview)
        }
    }

    func testPreviewOptOutRetainsGenericContentAfterResolution() {
        let content = SynaraNotificationPresentationPolicy.fallback(from: UNMutableNotificationContent())
        let stage = SynaraNotificationPresentationPolicy.applyResolvedEvent(
            to: content, preview: .init(title: "Sender", body: "Secret message"), showPreview: false,
            approvalAlertsEnabled: true, isAgentApproval: false,
            originServerTimestampMS: 0, criticalAlertsAuthorized: true
        )
        XCTAssertEqual(content.title, "Synara")
        XCTAssertEqual(content.body, "New activity")
        XCTAssertEqual(stage, .resolvedWithoutPreview)
    }

    /// The extension computes the push's badge in the app's unit (from the
    /// shared store) instead of passing the gateway's count through, previews
    /// without mutating before suppression, and only commits on non-suppressed
    /// delivery or deadline expiry. It never writes the icon itself.
    func testNotificationServiceExtensionComputesBadgeFromSharedStoreOnly() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SynaraNotificationService/NotificationService.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(source.contains("setBadgeCount"))
        XCTAssertFalse(source.contains("applyAppIconBadge"))
        XCTAssertTrue(source.contains("SynaraAppIconBadgeStore.previewBadgeForIncomingPush("))
        XCTAssertTrue(source.contains("SynaraAppIconBadgeStore.badgeForIncomingPush("))
        XCTAssertTrue(source.contains("onExpire: commitBadge"))
        XCTAssertTrue(source.contains("finalizeContent: commitBadge"))
    }

    func testExtensionBadgePreviewDoesNotMutateStoredState() throws {
        let (defaults, cleanup) = try badgeDefaults()
        defer { cleanup() }

        XCTAssertEqual(
            SynaraAppIconBadgeStore.previewBadgeForIncomingPush(roomID: "!a:x", payloadBadge: 23, defaults: defaults),
            23
        )
        XCTAssertNil(SynaraAppIconBadgeStore.load(defaults: defaults))

        SynaraAppIconBadgeStore.replace(count: 2, roomIDs: ["!a:x"], defaults: defaults)
        XCTAssertEqual(
            SynaraAppIconBadgeStore.previewBadgeForIncomingPush(roomID: "!a:x", payloadBadge: 23, defaults: defaults),
            2
        )
        XCTAssertEqual(
            SynaraAppIconBadgeStore.previewBadgeForIncomingPush(roomID: "!b:x", payloadBadge: 24, defaults: defaults),
            3
        )
        XCTAssertEqual(
            SynaraAppIconBadgeStore.previewBadgeForIncomingPush(roomID: "!b:x", payloadBadge: 0, defaults: defaults),
            0
        )
        XCTAssertEqual(
            SynaraAppIconBadgeStore.load(defaults: defaults),
            .init(count: 2, roomIDs: ["!a:x"])
        )
    }

    private func badgeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "SynaraAppIconBadgeStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    func testExtensionBadgePassesGatewayBadgeThroughWithoutStoredState() throws {
        let (defaults, cleanup) = try badgeDefaults()
        defer { cleanup() }
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!a:x", payloadBadge: 23, defaults: defaults),
            23
        )
        XCTAssertNil(SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!a:x", payloadBadge: nil, defaults: defaults))
        XCTAssertNil(SynaraAppIconBadgeStore.load(defaults: defaults))
    }

    func testExtensionBadgeAddsOnePerNewRoomAndAccumulates() throws {
        let (defaults, cleanup) = try badgeDefaults()
        defer { cleanup() }
        SynaraAppIconBadgeStore.replace(count: 2, roomIDs: ["!a:x"], defaults: defaults)

        // A room the app already counted keeps the count; the gateway's
        // per-message badge is not used.
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!a:x", payloadBadge: 23, defaults: defaults),
            2
        )
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!b:x", payloadBadge: 24, defaults: defaults),
            3
        )
        // A second push for the same new room does not add again.
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!b:x", payloadBadge: 25, defaults: defaults),
            3
        )
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!c:x", payloadBadge: nil, defaults: defaults),
            4
        )
        // Without a room id the count stays.
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: nil, payloadBadge: 26, defaults: defaults),
            4
        )
        XCTAssertEqual(
            SynaraAppIconBadgeStore.load(defaults: defaults),
            .init(count: 4, roomIDs: ["!a:x", "!b:x", "!c:x"])
        )
    }

    func testExtensionBadgeZeroClearsCountAndRooms() throws {
        let (defaults, cleanup) = try badgeDefaults()
        defer { cleanup() }
        SynaraAppIconBadgeStore.replace(count: 3, roomIDs: ["!a:x", "!b:x"], defaults: defaults)

        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!a:x", payloadBadge: 0, defaults: defaults),
            0
        )
        XCTAssertEqual(SynaraAppIconBadgeStore.load(defaults: defaults), .init(count: 0, roomIDs: []))
        // Later pushes accumulate from zero.
        XCTAssertEqual(
            SynaraAppIconBadgeStore.badgeForIncomingPush(roomID: "!a:x", payloadBadge: 5, defaults: defaults),
            1
        )
    }

    func testReplaceReturnsPreviouslyCountedRooms() throws {
        let (defaults, cleanup) = try badgeDefaults()
        defer { cleanup() }
        XCTAssertEqual(SynaraAppIconBadgeStore.replace(count: 1, roomIDs: ["!a:x"], defaults: defaults), [])
        XCTAssertEqual(
            SynaraAppIconBadgeStore.replace(count: 0, roomIDs: [], defaults: defaults),
            ["!a:x"]
        )
    }

    func testPreviewFailureDiagnosticsKeepOnlyAllowlistedReasons() {
        XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: "p4-s11-nse-decryption-unavailable"), .coreDecryptionUnavailable)
        XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: "p4-s11-nse-event-filtered"), .coreEventFiltered)
        XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: "p4-s11-nse-resolution-timeout"), .coreResolutionTimedOut)
        XCTAssertEqual(SynaraNotificationDiagnostics.previewFailureStage(coreCode: "secret-token @user:example.org event-body"), .coreResolutionFailed)
    }

    func testPreviewFailureDiagnosticsRecognizeNseCoreVaultAdapterCode() {
        // NseSecretVault translates the Swift vault error before it crosses
        // the Core FFI boundary; classify the code that actually arrives.
        XCTAssertEqual(
            SynaraNotificationDiagnostics.previewFailureStage(coreCode: "nse-secret-vault-unavailable"),
            .coreStoreUnavailable
        )
    }

    func testPreviewPayloadParserReadsFlatAndNestedRouteFields() throws {
        let payload = try XCTUnwrap(
            SynaraNotificationPreviewPayloadParser.payload(
                from: [
                    "aps": [
                        "category": "synara.agent-approval"
                    ],
                    "synara": [
                        "kind": "agent-approval",
                        "room_id": " !room:matrix.example.com ",
                        "event_id": " $event:matrix.example.com "
                    ]
                ]
            )
        )

        XCTAssertEqual(payload.roomID, "!room:matrix.example.com")
        XCTAssertEqual(payload.eventID, "$event:matrix.example.com")
        XCTAssertTrue(payload.isAgentApproval)
    }

    func testPreviewPreferenceDefaultsOffAndPersistsOptIn() {
        let suiteName = "synara.notification-preview.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        XCTAssertFalse(SynaraNotificationPreviewPreference.isEnabled(defaults: defaults))

        defaults.set(true, forKey: SynaraSharedConstants.lockScreenMessagePreviewsKey)

        XCTAssertTrue(SynaraNotificationPreviewPreference.isEnabled(defaults: defaults))
    }

    func testTimeSensitiveApprovalPreferenceDefaultsOnAndPersistsOptOut() {
        let suiteName = "synara.agent-approval-alert.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(SynaraTimeSensitiveAgentApprovalPreference.isEnabled(defaults: defaults))
        defaults.set(false, forKey: SynaraSharedConstants.timeSensitiveAgentApprovalsKey)
        XCTAssertFalse(SynaraTimeSensitiveAgentApprovalPreference.isEnabled(defaults: defaults))
    }

    /// Core owns these rules but the NSE mirrors them in Swift; the Rust tests
    /// in agent_approvals.rs and nse_error.rs read the same vector file.
    private func sharedNotificationPolicyVectors() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("crates/synara-core/tests/support/notification-policy-vectors.json")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testAgentApprovalFreshnessMatchesCoreVectors() throws {
        let vectors = try sharedNotificationPolicyVectors()
        let freshness = try XCTUnwrap(vectors["agentApprovalFreshness"] as? [String: Any])
        XCTAssertEqual(
            (freshness["ttlMs"] as? NSNumber)?.uint64Value,
            SynaraAgentApprovalFreshness.ttlMilliseconds
        )
        XCTAssertEqual(
            (freshness["futureToleranceMs"] as? NSNumber)?.uint64Value,
            SynaraAgentApprovalFreshness.futureToleranceMilliseconds
        )
        let nowMS = try XCTUnwrap((freshness["nowMs"] as? NSNumber)?.uint64Value)
        let now = Date(timeIntervalSince1970: Double(nowMS) / 1_000)
        let cases = try XCTUnwrap(freshness["cases"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let name = try XCTUnwrap(vector["name"] as? String)
            let origin = try XCTUnwrap((vector["originServerTs"] as? NSNumber)?.uint64Value)
            let fresh = try XCTUnwrap(vector["fresh"] as? Bool)
            XCTAssertEqual(
                SynaraAgentApprovalFreshness.isFresh(originServerTimestampMS: origin, now: now),
                fresh,
                name
            )
        }
    }

    func testPreviewFailureStagesMatchCoreVectors() throws {
        let vectors = try sharedNotificationPolicyVectors()
        let stages = try XCTUnwrap(vectors["nsePreviewFailureStages"] as? [String: Any])
        let fallback = try XCTUnwrap(stages["fallbackStage"] as? String)
        let codes = try XCTUnwrap(stages["codes"] as? [String: String])
        XCTAssertFalse(codes.isEmpty)
        for (code, stage) in codes {
            XCTAssertEqual(
                SynaraNotificationDiagnostics.previewFailureStage(coreCode: code).rawValue,
                stage,
                code
            )
        }
        XCTAssertEqual(
            SynaraNotificationDiagnostics.previewFailureStage(coreCode: "p4-s11-nse-not-a-real-code").rawValue,
            fallback
        )
    }

    func testAgentApprovalFreshnessFailsClosedAtFiveMinuteBoundary() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let nowMS = UInt64(now.timeIntervalSince1970 * 1_000)

        XCTAssertTrue(
            SynaraAgentApprovalFreshness.isFresh(
                originServerTimestampMS: nowMS - (5 * 60 * 1_000 - 1),
                now: now
            )
        )
        XCTAssertFalse(
            SynaraAgentApprovalFreshness.isFresh(
                originServerTimestampMS: nowMS - 5 * 60 * 1_000,
                now: now
            )
        )
        XCTAssertFalse(
            SynaraAgentApprovalFreshness.isFresh(originServerTimestampMS: 0, now: now)
        )
    }

    func testAgentApprovalFreshnessRejectsImplausibleFutureTimestamp() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let nowMS = UInt64(now.timeIntervalSince1970 * 1_000)

        XCTAssertFalse(
            SynaraAgentApprovalFreshness.isFresh(
                originServerTimestampMS: nowMS + 60_001,
                now: now
            )
        )
    }

    func testPreviewComposerBuildsBoundedCleartextPreview() throws {
        let body = String(repeating: "message ", count: 80)
        let preview = try XCTUnwrap(
            SynaraMatrixEventPreviewComposer.preview(
                from: SynaraMatrixEventPreviewInput(
                    senderID: "@alice:matrix.example.com",
                    body: body,
                    messageType: "m.text"
                )
            )
        )

        XCTAssertEqual(preview.title, "alice")
        XCTAssertLessThanOrEqual(preview.body.count, 240)
        XCTAssertTrue(preview.body.hasSuffix("..."))
    }

    func testPreviewComposerLeavesEncryptedEventsGeneric() {
        XCTAssertNil(
            SynaraMatrixEventPreviewComposer.preview(
                from: SynaraMatrixEventPreviewInput(
                    eventType: "m.room.encrypted",
                    senderID: "@alice:matrix.example.com",
                    body: "ciphertext",
                    messageType: nil
                )
            )
        )
    }

    func testAppGroupUnavailableStageIsAFixedDecodableCode() throws {
        XCTAssertEqual(
            SynaraNotificationDiagnostics.Stage.appGroupUnavailable.rawValue,
            "app-group-unavailable"
        )
        let suiteName = "synara.notification-diagnostics.app-group.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let runID = UUID()

        SynaraNotificationDiagnostics.record(.appGroupUnavailable, runID: runID, defaults: defaults)

        let entries = SynaraNotificationDiagnostics.entries(defaults: defaults)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.runID, runID)
        XCTAssertEqual(entries.first?.stage, "app-group-unavailable")
        XCTAssertEqual(
            SynaraNotificationDiagnostics.Stage(rawValue: entries.first?.stage ?? ""),
            .appGroupUnavailable
        )
    }

    func testNotificationDiagnosticsAreBoundedStageOnlyAndClearable() throws {
        let suiteName = "synara.notification-diagnostics.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let start = Date(timeIntervalSince1970: 2_000_000)
        let runID = UUID()

        for offset in 0 ..< SynaraNotificationDiagnostics.maximumEntries + 5 {
            SynaraNotificationDiagnostics.record(
                offset.isMultiple(of: 2) ? .received : .payloadInvalid,
                runID: runID,
                now: start.addingTimeInterval(TimeInterval(offset)),
                defaults: defaults
            )
        }

        let entries = SynaraNotificationDiagnostics.entries(defaults: defaults)
        XCTAssertEqual(entries.count, SynaraNotificationDiagnostics.maximumEntries)
        XCTAssertEqual(entries.first?.timestamp, start.addingTimeInterval(5))
        XCTAssertEqual(entries.last?.stage, SynaraNotificationDiagnostics.Stage.received.rawValue)
        XCTAssertTrue(entries.allSatisfy { $0.runID == runID })
        XCTAssertTrue(entries.allSatisfy { SynaraNotificationDiagnostics.Stage(rawValue: $0.stage) != nil })

        let encoded = try XCTUnwrap(
            defaults.data(forKey: SynaraSharedConstants.notificationDiagnosticsKey)
        )
        let storedText = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(storedText.contains("room_id"))
        XCTAssertFalse(storedText.contains("event_id"))
        XCTAssertFalse(storedText.contains("body"))
        XCTAssertFalse(storedText.contains("token"))
        XCTAssertFalse(storedText.contains("matrix.org"))

        SynaraNotificationDiagnostics.clear(defaults: defaults)
        XCTAssertTrue(SynaraNotificationDiagnostics.entries(defaults: defaults).isEmpty)
    }

    func testSessionRejectedCountSurvivesRecordRolloverAndClears() throws {
        let suiteName = "synara.notification-diagnostics.session-rejected.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertEqual(SynaraNotificationDiagnostics.sessionRejectedCount(defaults: defaults), 0)

        for _ in 0 ..< 3 {
            SynaraNotificationDiagnostics.record(
                SynaraNotificationDiagnostics.previewFailureStage(coreCode: "p4-s11-nse-session-rejected"),
                runID: UUID(),
                defaults: defaults
            )
        }
        SynaraNotificationDiagnostics.record(.coreNetworkTimeout, runID: UUID(), defaults: defaults)
        for _ in 0 ..< SynaraNotificationDiagnostics.maximumEntries {
            SynaraNotificationDiagnostics.record(.received, runID: UUID(), defaults: defaults)
        }

        XCTAssertFalse(SynaraNotificationDiagnostics.entries(defaults: defaults).contains {
            $0.stage == SynaraNotificationDiagnostics.Stage.coreSessionRejected.rawValue
        })
        XCTAssertEqual(SynaraNotificationDiagnostics.sessionRejectedCount(defaults: defaults), 3)

        SynaraNotificationDiagnostics.clear(defaults: defaults)
        XCTAssertEqual(SynaraNotificationDiagnostics.sessionRejectedCount(defaults: defaults), 0)
    }

    func testNotificationDiagnosticsDecodeRecordsFromBeforeCorrelationIDs() throws {
        let suiteName = "synara.notification-diagnostics.legacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let legacyEntry = LegacyNotificationDiagnosticEntry(
            id: UUID(),
            timestamp: Date(timeIntervalSince1970: 2_000_000),
            stage: SynaraNotificationDiagnostics.Stage.received.rawValue
        )
        defaults.set(
            try JSONEncoder().encode([legacyEntry]),
            forKey: SynaraSharedConstants.notificationDiagnosticsKey
        )

        let decoded = try XCTUnwrap(SynaraNotificationDiagnostics.entries(defaults: defaults).first)
        XCTAssertEqual(decoded.id, legacyEntry.id)
        XCTAssertNil(decoded.runID)
        XCTAssertEqual(decoded.stage, legacyEntry.stage)
    }

    func testEmptyDeadlineExpirationDoesNotCreateUncorrelatedDiagnostic() throws {
        let suiteName = "synara.notification-diagnostics.empty-deadline.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        SynaraNotificationDiagnostics.recordDeadlineDeliveries(for: [], defaults: defaults)

        XCTAssertTrue(SynaraNotificationDiagnostics.entries(defaults: defaults).isEmpty)
    }

    func testDeadlineDiagnosticsAreCorrelatedOnlyToWinningRequestIDs() throws {
        let suiteName = "synara.notification-diagnostics.deadline.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let requestID = UUID()

        SynaraNotificationDiagnostics.recordDeadlineDeliveries(
            for: [requestID],
            defaults: defaults
        )

        let entries = SynaraNotificationDiagnostics.entries(defaults: defaults)
        XCTAssertEqual(entries.map(\.runID), [requestID, requestID])
        XCTAssertEqual(
            entries.map(\.stage),
            [
                SynaraNotificationDiagnostics.Stage.systemDeadline.rawValue,
                SynaraNotificationDiagnostics.Stage.delivered.rawValue
            ]
        )
    }
}

private struct LegacyNotificationDiagnosticEntry: Codable {
    let id: UUID
    let timestamp: Date
    let stage: String
}
