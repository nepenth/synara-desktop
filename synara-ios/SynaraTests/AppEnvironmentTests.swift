import XCTest
import UserNotifications
import SynaraCore
@testable import Synara

final class AppEnvironmentTests: XCTestCase {
    func testMockEnvironmentInstallsExpectedServices() {
        let router = AppRouter()
        let environment = AppEnvironment.mock(router: router)

        XCTAssertTrue(environment.session.currentState == .signedOut)
        XCTAssertEqual(environment.matrix.syncStatusDescription, "Not connected")
        XCTAssertFalse(environment.push.isRegistrationAvailable)
        XCTAssertTrue(environment.router === router)
        XCTAssertTrue(environment.auth is MockAuthService)
        XCTAssertTrue(environment.notificationPermission is MockNotificationPermissionService)
    }

    func testMockEnvironmentInstallsLaterService() {
        let environment = AppEnvironment.mock()

        XCTAssertTrue(environment.later is MockLaterService)
        XCTAssertTrue(environment.roomNotes is MockRoomNotesService)
        XCTAssertTrue(environment.agentApprovalHistory is MockAgentApprovalHistoryService)
    }

    func testMatrixClientCoreSessionIdentityDefaultsToNilForMock() async {
        let matrix: any MatrixClientServicing = MockMatrixClientService()

        let identity = await matrix.coreSessionIdentity()

        XCTAssertNil(identity)
    }

    func testSessionDevicePresentationMapsTrustAndLastActivity() {
        let device = SharedCoreDevicesLive.devices(
            deviceId: "DEVICEABC",
            displayName: "  MacBook  ",
            isCurrent: false,
            trust: .verified,
            lastSeenTs: 1_700_000_000_000
        )

        XCTAssertEqual(device.id, "DEVICEABC")
        XCTAssertEqual(device.displayName, "MacBook")
        XCTAssertEqual(SharedCoreDevicesLive.trustDisplayName(device.trust), "Verified")
        XCTAssertEqual(SharedCoreDevicesLive.trustDisplayName(.verifiedLocallyOnly), "Not verified")
        XCTAssertEqual(SharedCoreDevicesLive.trustDisplayName(.verifiedByCertificate), "Verified (certificate)")
        XCTAssertEqual(SharedCoreDevicesLive.trustDisplayName(.unverified), "Unverified")
        XCTAssertEqual(SharedCoreDevicesLive.trustDisplayName(.noEncryption), "Not encrypted")
        XCTAssertEqual(SharedCoreDevicesLive.trustDisplayName(.dehydrated), "Backup device")
        XCTAssertEqual(
            RoomManagementError.directoryFailed(
                "The room directory is rate-limited. Try again in a moment."
            ).errorDescription,
            "The room directory is rate-limited. Try again in a moment."
        )
        XCTAssertNil(SharedCoreDevicesLive.lastActivityDisplay(lastSeenTs: nil))
        XCTAssertNotNil(
            SharedCoreDevicesLive.lastActivityDisplay(
                lastSeenTs: device.lastSeenTs,
                now: Date(timeIntervalSince1970: 1_700_000_360)
            )
        )
        let detailed = SharedCoreDevicesLive.devices(
            deviceId: "DEVICEABC",
            displayName: "MacBook",
            isCurrent: false,
            trust: .verified,
            lastSeenTs: 1_700_000_000_000,
            isCrossSignedByOwner: true,
            firstSeenTs: 1_699_000_000_000,
            ed25519Fingerprint: "  ABCD EFGH  "
        )
        XCTAssertTrue(detailed.isCrossSignedByOwner)
        XCTAssertEqual(detailed.ed25519Fingerprint, "ABCD EFGH")
        XCTAssertNotNil(
            SharedCoreDevicesLive.firstSeenDisplay(
                firstSeenTs: detailed.firstSeenTs,
                now: Date(timeIntervalSince1970: 1_700_000_360)
            )
        )
    }

    /// Only cross-signed reads Verified; the current row follows the
    /// snapshot's own verification, as Security does.
    func testSessionRowsTellCrossSignedFromLocalAndStaleTrust() {
        let local = SharedCoreDevicesLive.devices(
            deviceId: "MAC", displayName: "Mac", isCurrent: false, trust: .verifiedLocallyOnly
        )
        XCTAssertEqual(local.trustDisplayName, "Not verified")
        XCTAssertEqual(
            local.trustDetail,
            "Codes matched on this device, but this session is not signed by your identity."
        )
        let signed = SharedCoreDevicesLive.devices(
            deviceId: "MAC", displayName: "Mac", isCurrent: false, trust: .verified, isCrossSignedByOwner: true
        )
        XCTAssertEqual(signed.trustDisplayName, "Verified")
        XCTAssertNil(signed.trustDetail)

        // A device always trusts itself locally; that is not verification.
        let current = SharedCoreDevicesLive.devices(
            deviceId: "PHONE", displayName: "iPhone", isCurrent: true, trust: .verifiedLocallyOnly,
            ownVerification: .unverified
        )
        XCTAssertEqual(current.trustDisplayName, "Unverified")
        XCTAssertNil(current.trustDetail)
        let currentVerified = SharedCoreDevicesLive.devices(
            deviceId: "PHONE", displayName: "iPhone", isCurrent: true, trust: .verifiedLocallyOnly,
            ownVerification: .verified
        )
        XCTAssertEqual(currentVerified.trustDisplayName, "Verified")
        let other = SharedCoreDevicesLive.devices(
            deviceId: "MAC", displayName: "Mac", isCurrent: false, trust: .verifiedLocallyOnly,
            ownVerification: .verified
        )
        XCTAssertEqual(other.trustDisplayName, "Not verified", "other rows keep their own trust")

        let staleOther = SharedCoreDevicesLive.devices(
            deviceId: "TABLET", displayName: "iPad", isCurrent: false, trust: .unverified, staleSignature: true
        )
        XCTAssertEqual(staleOther.trustDisplayName, "Not verified")
        XCTAssertEqual(
            staleOther.trustDetail,
            "Your homeserver holds an outdated signature for this session. Sign it out and sign in again there."
        )
        let staleCurrent = SharedCoreDevicesLive.devices(
            deviceId: "PHONE", displayName: "iPhone", isCurrent: true, trust: .verifiedLocallyOnly,
            staleSignature: true, ownVerification: .unverified
        )
        XCTAssertEqual(staleCurrent.trustDisplayName, "Not verified")
        XCTAssertEqual(
            staleCurrent.trustDetail,
            "This session can't be verified. Your homeserver holds an outdated signature for it."
                + " Sign out and sign in again to create a new session."
        )
    }

    func testSettingsCoreIdentitySelectionRequiresExactSwiftSessionMatch() throws {
        let session = AuthenticatedSession(
            userID: "@alice:matrix.org",
            deviceID: "SYNARA-IOS-DEVICE",
            homeserverURL: try XCTUnwrap(URL(string: "https://matrix.org")),
            accessToken: "token"
        )
        let matching = CoreSessionIdentity(
            userID: session.userID,
            deviceID: session.deviceID,
            homeserverURL: session.homeserverURL.absoluteString
        )
        let differentDevice = CoreSessionIdentity(
            userID: session.userID,
            deviceID: "OTHER-DEVICE",
            homeserverURL: session.homeserverURL.absoluteString
        )

        XCTAssertEqual(
            SettingsAccountIdentitySelection.matchingCoreIdentity(matching, for: session),
            matching
        )
        XCTAssertNil(SettingsAccountIdentitySelection.matchingCoreIdentity(differentDevice, for: session))
        XCTAssertNil(SettingsAccountIdentitySelection.matchingCoreIdentity(nil, for: session))
        XCTAssertEqual(
            SettingsAccountIdentitySelection.homeserverDisplayValue(for: matching, fallback: session.homeserverURL),
            "matrix.org"
        )
        XCTAssertEqual(
            SettingsAccountIdentitySelection.homeserverDisplayValue(for: nil, fallback: session.homeserverURL),
            "matrix.org"
        )
    }

    func testSettingsAccountAvatarURLParsingTrimsAndRejectsEmpty() {
        XCTAssertEqual(
            SettingsAccountIdentitySelection.avatarURL(from: " mxc://example.org/abc123 "),
            URL(string: "mxc://example.org/abc123")
        )
        XCTAssertNil(SettingsAccountIdentitySelection.avatarURL(from: ""))
        XCTAssertNil(SettingsAccountIdentitySelection.avatarURL(from: "   "))
        XCTAssertNil(SettingsAccountIdentitySelection.avatarURL(from: nil))
    }

    func testLiveHomeserverDiscoveryConstructorUsesCoreService() {
        XCTAssertTrue(AppEnvironment.makeLiveHomeserverDiscovery() is CoreHomeserverDiscoveryService)
    }

    func testSharedCoreLaunchResetCompletesBeforeCoreConstruction() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("synara-launch-reset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let staleFile = root.appendingPathComponent("stale-store-marker")
        try Data("stale".utf8).write(to: staleFile)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertTrue(try SharedCoreLaunchReset.resetStoreRootIfRequested(
            root,
            environment: ["SYNARA_RESET_SESSION_ON_LAUNCH": "1"]
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleFile.path))
        XCTAssertFalse(try SharedCoreLaunchReset.resetStoreRootIfRequested(root, environment: [:]))
    }

    func testSharedCoreLaunchResetDeletesCredentialsBeforeSessionRestore() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("synara-session-reset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let persistedSession = AuthenticatedSession(
            userID: "@alice:example.org",
            deviceID: "STALE-DEVICE",
            homeserverURL: try XCTUnwrap(URL(string: "https://example.org")),
            accessToken: "stale-token"
        )
        let secureStore = InMemorySecureSessionStore(session: persistedSession)

        let session = SharedCoreLaunchReset.prepareSessionStore(
            storeRoot: root,
            environment: ["SYNARA_RESET_SESSION_ON_LAUNCH": "1"],
            secureStore: secureStore
        )

        XCTAssertEqual(session.currentState, .signedOut)
        XCTAssertEqual(secureStore.deleteCallCount, 1)
        XCTAssertEqual(secureStore.loadCallCount, 1)
        XCTAssertNil(try secureStore.load())
    }

    func testSharedCoreLoginErrorMappingDoesNotMislabelVaultFailureAsBadCredentials() {
        XCTAssertEqual(
            SharedCoreLoginErrorMapping.loginError(for: SessionLoginError.Failed(
                kind: .terminal,
                code: "p4-s3c-secret-vault-unavailable",
                description: "The secret store is unavailable."
            )),
            .sessionPersistenceFailed
        )
        // Unclassified is a generic failure, not "incorrect password" (L8).
        XCTAssertEqual(
            SharedCoreLoginErrorMapping.loginError(for: SessionLoginError.Failed(
                kind: .terminal,
                code: "p4-s3c-login-failed",
                description: "The session could not be authenticated."
            )),
            .signInFailed
        )
    }

    func testSharedCoreLoginErrorMappingNamesEachSignInFailure() {
        let cases: [(String, LoginError)] = [
            ("p4-s3c-credentials-rejected", .invalidCredentials),
            ("p4-s3c-network-unavailable", .networkFailure),
            ("p4-s3c-server-unavailable", .serverUnavailable),
            ("p4-s3c-rate-limited", .rateLimited),
            ("p4-s3c-user-deactivated", .accountDeactivated),
            ("p4-s3c-login-unsupported", .unsupported),
            ("p4-s3c-store-reset-required", .localDataUnreadable),
            ("p4-s3c-store-locked", .localDataInUse),
            ("p4-s3c-sliding-sync-unsupported", .slidingSyncUnsupported),
            ("p4-s3c-something-new", .signInFailed),
        ]
        for (code, expected) in cases {
            let error = SharedCoreLoginErrorMapping.loginError(
                for: SessionLoginError.Failed(kind: .terminal, code: code, description: "static")
            )
            XCTAssertEqual(error, expected, code)
            if expected != .invalidCredentials {
                XCTAssertNotEqual(
                    error.errorDescription,
                    LoginError.invalidCredentials.errorDescription,
                    code
                )
            }
        }
        struct NotACoreError: Error {}
        XCTAssertEqual(SharedCoreLoginErrorMapping.loginError(for: NotACoreError()), .signInFailed)
    }

    func testSharedCoreLoginErrorMappingNamesAServerWithoutSlidingSync() {
        let error = SharedCoreLoginErrorMapping.loginError(for: SessionLoginError.Failed(
                kind: .terminal,
            code: "p4-s3c-sliding-sync-unsupported",
            description: "The homeserver does not support simplified sliding sync (MSC4186)."
        ))
        XCTAssertEqual(error, .slidingSyncUnsupported)
        XCTAssertEqual(error.errorDescription, ServerCompatibilityCopy.slidingSyncUnsupported)
        XCTAssertTrue(error.errorDescription?.contains("MSC4186") == true)
        XCTAssertNotEqual(error.errorDescription, LoginError.invalidCredentials.errorDescription)
    }

    @MainActor
    func testLiveEnvironmentUsesSharedCoreServices() {
        let environment = AppEnvironment.live()

        XCTAssertTrue(environment.auth is SharedCoreAuthService)
        XCTAssertTrue(environment.roomList is SharedCoreRoomListService)
        XCTAssertTrue(environment.roomMembership is SharedCoreRoomMembershipService)
        XCTAssertTrue(environment.timeline is SharedCoreTimelineService)
        XCTAssertTrue(environment.later is SharedCoreLaterService)
        XCTAssertTrue(environment.messageSender is SharedCoreMessageSendService)
        XCTAssertTrue(environment.eventActions is SharedCoreEventActionService)
        XCTAssertTrue(environment.agentApprovals is SharedCoreAgentApprovalService)
        XCTAssertTrue(environment.agentApprovalHistory is SharedCoreAgentApprovalHistoryService)
        XCTAssertTrue(environment.crypto is SharedCoreCryptoStatusService)
        XCTAssertTrue(environment.roomManagement is SharedCoreRoomManagementService)
    }

    func testRoomCryptoStatusFlagsRecoveryAttentionForEncryptedProblems() {
        let status = RoomCryptoStatus(
            encryption: .encrypted,
            verification: .unverified,
            recovery: .incomplete,
            backup: .unavailable,
            unableToDecryptCount: 1
        )

        XCTAssertTrue(status.isEncrypted)
        XCTAssertTrue(status.needsRecoveryAttention)
        XCTAssertTrue(status.needsCryptoActionBanner)
        XCTAssertEqual(status.roomHeaderLabel, "Recovery Needed")
        XCTAssertEqual(status.roomHeaderSystemImage, "lock.trianglebadge.exclamationmark")
    }

    func testRoomCryptoStatusOmitsCryptoActionBannerWhenHealthy() {
        let status = RoomCryptoStatus(
            encryption: .encrypted,
            verification: .verified,
            recovery: .enabled,
            backup: .enabled,
            unableToDecryptCount: 0
        )

        XCTAssertFalse(status.needsCryptoActionBanner)
        XCTAssertEqual(status.roomHeaderLabel, "Encrypted")
        XCTAssertEqual(status.roomHeaderSystemImage, "lock.fill")
    }

    func testMockCryptoRecoverRejectsEmptyRecoveryKey() async {
        let result = await MockCryptoStatusService().recover(recoveryKey: "   ")

        XCTAssertEqual(result, .failed("Enter a recovery key before recovering keys."))
    }

    func testCryptoVerificationLogLabelsOmitVerificationPayloadValues() {
        let request = CryptoVerificationRequest(
            userID: "@alice:example.org",
            displayName: "Alice",
            deviceID: "DEVICE123",
            deviceDisplayName: "Alice Phone",
            flowID: "flow-123"
        )
        let emojiState = CryptoVerificationState.emojis([
            CryptoVerificationEmoji(symbol: "key-symbol", description: "Key")
        ])
        let decimalState = CryptoVerificationState.decimals([1234, 5678, 9012])

        XCTAssertEqual(CryptoVerificationState.requestReceived(request).logLabel, "request_received")
        XCTAssertEqual(emojiState.logLabel, "emojis:1")
        XCTAssertEqual(decimalState.logLabel, "decimals:3")
        XCTAssertFalse(emojiState.logLabel.contains("key-symbol"))
        XCTAssertFalse(decimalState.logLabel.contains("1234"))
        XCTAssertFalse(CryptoVerificationState.requestReceived(request).logLabel.contains("@alice"))
    }

    func testMockRoomManagementCreatesEncryptedPrivateRoom() async throws {
        let service = MockRoomManagementService()

        let result = try await service.createRoom(
            RoomCreateRequest(
                name: "Incident Room",
                topic: "Operational response",
                visibility: .private,
                isEncrypted: true
            )
        )
        let details = await service.roomDetails(roomID: result.roomID)

        XCTAssertEqual(result.name, "Incident Room")
        XCTAssertEqual(details?.name, "Incident Room")
        XCTAssertEqual(details?.topic, "Operational response")
        XCTAssertEqual(details?.isEncrypted, true)
        XCTAssertEqual(details?.isPublic, false)
        XCTAssertEqual(details?.powerLevels?.ownUserLevel, 100)
        XCTAssertEqual(details?.powerLevels?.canEditTopic, true)
    }

    func testMockRoomManagementValidatesMatrixIDs() async throws {
        let service = MockRoomManagementService()

        do {
            _ = try await service.createDirectMessage(DirectMessageCreateRequest(userID: "alice", isEncrypted: true))
            XCTFail("Expected invalid Matrix ID to fail.")
        } catch let error as RoomManagementError {
            XCTAssertEqual(error, .invalidMatrixID)
        }
    }

    func testMockRoomManagementKicksAndBansMembers() async throws {
        let service = MockRoomManagementService()
        let details = await service.roomDetails(roomID: "!project:matrix.org")
        XCTAssertEqual(
            details?.members.map(\.userID),
            ["@alice:matrix.org", "@bob:matrix.org", "@carol:matrix.org", "@mina:matrix.org"]
        )

        try await service.kickUser(roomID: "!project:matrix.org", userID: "@bob:matrix.org", reason: "spam")
        try await service.banUser(roomID: "!project:matrix.org", userID: "@carol:matrix.org", reason: "abuse")
        try await service.unbanUser(roomID: "!project:matrix.org", userID: "@carol:matrix.org")
        try await service.setMemberPowerLevel(roomID: "!project:matrix.org", userID: "@bob:matrix.org", powerLevel: 50)

        let updated = await service.roomDetails(roomID: "!project:matrix.org")
        XCTAssertEqual(service.kickedUsers.map(\.userID), ["@bob:matrix.org"])
        XCTAssertEqual(service.bannedUsers.map(\.reason), ["abuse"])
        XCTAssertEqual(updated?.members.first(where: { $0.userID == "@bob:matrix.org" })?.membership, .leave)
        XCTAssertEqual(updated?.members.first(where: { $0.userID == "@bob:matrix.org" })?.powerLevel, 50)
        XCTAssertEqual(updated?.members.first(where: { $0.userID == "@carol:matrix.org" })?.membership, .leave)
    }

    func testMockRoomManagementUpdatesRoomProfile() async throws {
        let service = MockRoomManagementService()
        let result = try await service.createRoom(
            RoomCreateRequest(
                name: "Incident Room",
                topic: "Operational response",
                visibility: .private,
                isEncrypted: true
            )
        )

        try await service.updateRoomProfile(
            RoomProfileUpdateRequest(
                roomID: result.roomID,
                name: "Incident Review",
                topic: "Post-incident follow-up"
            )
        )
        let details = await service.roomDetails(roomID: result.roomID)

        XCTAssertEqual(details?.name, "Incident Review")
        XCTAssertEqual(details?.topic, "Post-incident follow-up")
    }

    func testMockRoomManagementUpdatesAliasesAndAvatar() async throws {
        let service = MockRoomManagementService()
        let result = try await service.createRoom(
            RoomCreateRequest(
                name: "Incident Room",
                topic: "Operational response",
                visibility: .private,
                isEncrypted: true
            )
        )

        try await service.updateRoomProfile(
            RoomProfileUpdateRequest(
                roomID: result.roomID,
                name: nil,
                topic: nil,
                canonicalAlias: "#incident:matrix.org",
                alternativeAliases: ["#incident-review:matrix.org"],
                avatar: .upload(data: Data("avatar".utf8), mimeType: "image/jpeg")
            )
        )
        let details = await service.roomDetails(roomID: result.roomID)

        XCTAssertEqual(details?.aliases, ["#incident:matrix.org", "#incident-review:matrix.org"])
        XCTAssertEqual(details?.avatarURL, "mxc://mock/room-avatar")
    }

    func testMockRoomManagementSearchesPublicRooms() async throws {
        let service = MockRoomManagementService()

        let results = try await service.searchPublicRooms(query: "alerts")

        XCTAssertEqual(results.first?.name, "alerts Public")
        XCTAssertEqual(results.first?.joinReference, "#alerts:matrix.org")
    }

    func testMockRoomManagementRejectsEmptyProfileUpdate() async throws {
        let service = MockRoomManagementService()

        do {
            try await service.updateRoomProfile(RoomProfileUpdateRequest(roomID: "!room:matrix.org", name: nil, topic: nil))
            XCTFail("Expected empty profile update to fail.")
        } catch let error as RoomManagementError {
            XCTAssertEqual(error, .noProfileChanges)
        }
    }

    func testUserDefaultsSettingsStorePersistsAcrossInstances() {
        let suiteName = "synara.settings.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let first = UserDefaultsSettingsStore(defaults: defaults)
        first.set(true, for: "largeText")

        let second = UserDefaultsSettingsStore(defaults: defaults)
        XCTAssertTrue(second.bool(for: "largeText"))
    }

    func testUserDefaultsSettingsStorePersistsThemeBaseColor() {
        let suiteName = "synara.settings.theme.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let first = UserDefaultsSettingsStore(defaults: defaults)
        first.setString("#5865f2", for: SynaraThemeRamp.storageKey)

        let second = UserDefaultsSettingsStore(defaults: defaults)
        XCTAssertEqual(second.string(for: SynaraThemeRamp.storageKey), "#5865f2")

        second.setString(nil, for: SynaraThemeRamp.storageKey)
        XCTAssertNil(second.string(for: SynaraThemeRamp.storageKey))
    }

    func testSettingsStorePersistsBooleansInMemory() {
        let settings = InMemorySettingsStore()

        XCTAssertFalse(settings.bool(for: "largeText"))

        settings.set(true, for: "largeText")

        XCTAssertTrue(settings.bool(for: "largeText"))

        settings.setString("#2b2d31", for: SynaraThemeRamp.storageKey)
        XCTAssertEqual(settings.string(for: SynaraThemeRamp.storageKey), "#2b2d31")
    }

    func testNotificationPermissionStatusMapsAuthorizationStates() {
        XCTAssertEqual(NotificationPermissionStatus.map(.notDetermined), .notDetermined)
        XCTAssertEqual(NotificationPermissionStatus.map(.denied), .denied)
        XCTAssertEqual(NotificationPermissionStatus.map(.authorized), .authorized)
        XCTAssertEqual(NotificationPermissionStatus.map(.provisional), .provisional)
        XCTAssertEqual(NotificationPermissionStatus.map(.ephemeral), .ephemeral)
    }

    @MainActor
    func testLiveEnvironmentReadsPushGatewayFromEnvironment() {
        let variable = "SYNARA_PUSH_GATEWAY_URL"
        setenv(variable, "https://push.example.internal", 1)

        let environment = AppEnvironment.live()

        unsetenv(variable)

        XCTAssertEqual((environment.push as? SynaraPushService)?.pushGatewayURL, "https://push.example.internal")
    }

    func testPushGatewayConfigurationPrefersEnvironmentValue() {
        let url = AppEnvironment.configuredPushGatewayURL(
            environmentValue: "https://push.example.internal/_matrix/push/v1/notify",
            bundleValue: "https://push.example.com/_matrix/push/v1/notify"
        )

        XCTAssertEqual(url?.absoluteString, "https://push.example.internal/_matrix/push/v1/notify")
    }

    func testPushGatewayConfigurationFallsBackToBundleValue() {
        let url = AppEnvironment.configuredPushGatewayURL(
            environmentValue: nil,
            bundleValue: "https://push.example.com/_matrix/push/v1/notify"
        )

        XCTAssertEqual(url?.absoluteString, "https://push.example.com/_matrix/push/v1/notify")
    }

    func testPushGatewayConfigurationRejectsInvalidValues() {
        let url = AppEnvironment.configuredPushGatewayURL(
            environmentValue: "not a url",
            bundleValue: "http://push.example.com/_matrix/push/v1/notify"
        )

        XCTAssertNil(url)
    }

    @MainActor
    func testLiveEnvironmentIgnoresInvalidPushGatewayEnvironmentValue() {
        let variable = "SYNARA_PUSH_GATEWAY_URL"
        setenv(variable, "not a url", 1)

        let environment = AppEnvironment.live()

        unsetenv(variable)

        XCTAssertNil((environment.push as? SynaraPushService)?.pushGatewayURL)
    }
    func testVerificationAdvisoryDoesNotClaimDecryptionFailure() {
        let status = RoomCryptoStatus(encryption: .encrypted, verification: .unverified,
            recovery: .enabled, backup: .enabled, unableToDecryptCount: 0)
        XCTAssertTrue(status.needsCryptoActionBanner)
        XCTAssertFalse(status.needsRecoveryAttention)
        XCTAssertEqual(status.cryptoBannerTitle, "Verify this device")
        XCTAssertEqual(status.roomHeaderLabel, "Unverified")
        XCTAssertEqual(status.observing([]).unableToDecryptCount, 0)
        XCTAssertEqual(SessionCryptoStatus.unknown.decryptionIssuesLabel, "Check room history")
    }

    func testDecryptionBannerUsesObservedRowsRatherThanSessionMetadata() {
        let status = RoomCryptoStatus(encryption: .unknown, verification: .unknown,
            recovery: .unknown, backup: .unknown, unableToDecryptCount: 0)
        let missing = TimelineItem(id: "encrypted", eventID: "$fixture", senderID: "@fixture:example.org",
            timestamp: Date(), kind: .encryptedPlaceholder, replyToEventID: nil,
            isEdited: false, reactions: [:], isEncrypted: true)
        let observed = status.observing([missing])
        XCTAssertTrue(observed.needsCryptoActionBanner)
        XCTAssertEqual(observed.unableToDecryptCount, 1)
        XCTAssertEqual(observed.cryptoBannerTitle, "Encrypted history needs attention")
        XCTAssertFalse(observed.observing([]).needsCryptoActionBanner)
        let clear = RoomCryptoStatus(encryption: .notEncrypted, verification: .unverified,
            recovery: .incomplete, backup: .unavailable, unableToDecryptCount: 0)
        XCTAssertFalse(clear.needsCryptoActionBanner)
    }

    func testOnlyNewlyVerifiedDevicesWithMissingKeysAutomaticallyRequestDecryption() {
        let unverified = RoomCryptoStatus(encryption: .encrypted, verification: .unverified,
            recovery: .enabled, backup: .enabled, unableToDecryptCount: 0)
        let verifiedWithMissingKeys = RoomCryptoStatus(encryption: .encrypted, verification: .verified,
            recovery: .enabled, backup: .enabled, unableToDecryptCount: 1)
        XCTAssertTrue(verifiedWithMissingKeys.shouldRetryAfterVerification(previous: unverified))
        XCTAssertFalse(verifiedWithMissingKeys.shouldRetryAfterVerification(previous: .unknown))
        XCTAssertFalse(verifiedWithMissingKeys.shouldRetryAfterVerification(previous: verifiedWithMissingKeys))
        XCTAssertFalse(verifiedWithMissingKeys.observing([]).shouldRetryAfterVerification(previous: unverified))
    }

}
