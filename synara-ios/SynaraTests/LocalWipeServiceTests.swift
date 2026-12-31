import XCTest
@testable import Synara

final class LocalWipeServiceTests: XCTestCase {
    func testLogoutFailurePresentationPreservesActionableKindsAndRedactsUnknownErrors() {
        XCTAssertEqual(
            LocalWipeError.displayMessage(for: LocalWipeError.pusherCleanupFailed),
            "Could not remove this device's push registration. Try logging out again."
        )
        XCTAssertEqual(
            LocalWipeError.displayMessage(for: LocalWipeError.sessionDeleteFailed),
            "Could not clear local session state."
        )

        let unknown = LocalizedSecretFailure()
        let message = LocalWipeError.displayMessage(for: unknown)
        XCTAssertEqual(message, "Could not clear local session state.")
        XCTAssertFalse(message.contains(unknown.errorDescription ?? ""))
    }

    func testTimedOutSignOutHasRetryCopy() {
        XCTAssertEqual(
            LocalWipeError.displayMessage(for: LocalWipeError.timedOut),
            "Logging out is taking too long. Try logging out again."
        )
    }

    /// FR-4: the bound holds even when the logout never checks cancellation.
    func testBoundedSignOutTimesOutOnANonCooperativeLogout() async {
        let release = DispatchSemaphore(value: 0)
        let work = Task<Void, Error> {
            // Blocks a thread and ignores cancellation, like a stuck FFI call.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    release.wait()
                    continuation.resume()
                }
            }
        }
        let started = Date()

        do {
            try await BoundedSignOut.wait(for: work, timeoutNanoseconds: 50_000_000)
            XCTFail("A logout that never returns must not report success")
        } catch {
            XCTAssertEqual(error as? LocalWipeError, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        release.signal()
        _ = try? await work.value
    }

    func testBoundedSignOutPassesThroughCompletionAndFailure() async throws {
        try await BoundedSignOut.wait(for: Task {}, timeoutNanoseconds: 5_000_000_000)

        do {
            try await BoundedSignOut.wait(
                for: Task { throw LocalWipeError.pusherCleanupFailed },
                timeoutNanoseconds: 5_000_000_000
            )
            XCTFail("A failed logout must surface its failure")
        } catch {
            XCTAssertEqual(error as? LocalWipeError, .pusherCleanupFailed)
        }
    }

    /// A retry after a timeout waits on the same logout instead of starting another.
    func testBoundedSignOutCanWaitAgainOnTheSameLogout() async throws {
        let release = DispatchSemaphore(value: 0)
        let work = Task<Void, Error> {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    release.wait()
                    continuation.resume()
                }
            }
        }
        do {
            try await BoundedSignOut.wait(for: work, timeoutNanoseconds: 20_000_000)
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? LocalWipeError, .timedOut)
        }
        release.signal()
        try await BoundedSignOut.wait(for: work, timeoutNanoseconds: 5_000_000_000)
    }

    func testLogoutWipeCallsAllRegisteredStores() async throws {
        let secureStore = InMemorySecureSessionStore(session: try makeSession())
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let matrix = MockMatrixClientService(syncStatus: .syncing)
        let roomList = MockRoomListService()
        let timeline = MockTimelineService()
        let drafts = DraftStore()
        drafts.setDraft("draft text", roomID: "!room:matrix.org")
        let push = MockPushService()
        let router = AppRouter()
        router.route(to: .settings)
        router.present(.accountSwitcher)
        let outgoingSends = OutgoingSendCoordinator(
            messageSender: MockMessageSendService(),
            connectionStatus: ConnectionStatusStore(reconnectingHold: 0)
        )
        outgoingSends.enqueue(
            localID: "$pending-wipe",
            roomID: "!room:matrix.org",
            body: "queued",
            formattedBody: nil,
            replyToEventID: nil,
            senderID: "@alice:matrix.org",
            timestamp: Date()
        )
        let previewURL = try XCTUnwrap(LocalUploadPreviewStore.url(for: "synara-attachment-wipe"))
        LocalUploadPreviewStore.shared.store(Data("photo".utf8), key: "synara-attachment-wipe")
        XCTAssertNotNil(LocalUploadPreviewStore.shared.data(for: previewURL))
        let wipe = AppLocalWipeService(
            session: session,
            matrix: matrix,
            roomList: roomList,
            timeline: timeline,
            drafts: drafts,
            push: push,
            router: router,
            outgoingSends: outgoingSends
        )

        try await wipe.logoutAndWipe(.forTesting)

        XCTAssertEqual(session.currentState, .signedOut)
        XCTAssertEqual(matrix.stopCallCount, 1)
        XCTAssertEqual(matrix.revokedSessions.map(\.userID), ["@alice:matrix.org"])
        XCTAssertEqual(matrix.resetCallCount, 1)
        XCTAssertEqual(matrix.resetSessions.count, 1)
        XCTAssertEqual(matrix.resetSessions.first??.userID, "@alice:matrix.org")
        XCTAssertEqual(roomList.clearCallCount, 1)
        XCTAssertEqual(push.lastAppIconBadgeCount, 0)
        XCTAssertEqual(push.removeAllDeliveredRoomNotificationsCallCount, 1)
        XCTAssertEqual(timeline.clearSessionCachesCallCount, 1)
        XCTAssertEqual(push.clearCallCount, 1)
        XCTAssertEqual(push.cancelRegistrationTeardownCallCount, 0)
        XCTAssertEqual(push.completeRegistrationTeardownCallCount, 1)
        XCTAssertEqual(secureStore.deleteCallCount, 1)
        XCTAssertEqual(drafts.draft(roomID: "!room:matrix.org"), "")
        XCTAssertTrue(outgoingSends.queue.currentItems.isEmpty)
        XCTAssertNil(
            LocalUploadPreviewStore.shared.data(for: previewURL),
            "picked attachment bytes must not outlive the account"
        )
        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertTrue(router.settingsPath.isEmpty)
        XCTAssertNil(router.sheetDestination)
    }

    func testLogoutPreservesSDKStoreWhenSecureSessionDeleteFails() async throws {
        let persistedSession = try makeSession()
        let secureStore = DeleteFailingSecureSessionStore(session: persistedSession)
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let matrix = MockMatrixClientService(syncStatus: .syncing)
        let roomList = MockRoomListService()
        let timeline = MockTimelineService()
        let drafts = DraftStore()
        drafts.setDraft("preserve", roomID: "!room:matrix.org")
        let push = MockPushService()
        let router = AppRouter()
        router.route(to: .settings)
        let wipe = AppLocalWipeService(
            session: session,
            matrix: matrix,
            roomList: roomList,
            timeline: timeline,
            drafts: drafts,
            push: push,
            router: router
        )

        do {
            try await wipe.logoutAndWipe(.forTesting)
            XCTFail("Expected secure session deletion to fail")
        } catch {
            XCTAssertEqual(error as? LocalWipeError, .sessionDeleteFailed)
        }

        XCTAssertEqual(session.currentState, .signedIn(persistedSession))
        XCTAssertEqual(matrix.stopCallCount, 0)
        XCTAssertEqual(matrix.revokedSessions.count, 1)
        XCTAssertEqual(matrix.resetCallCount, 0)
        XCTAssertEqual(push.clearCallCount, 1)
        XCTAssertEqual(push.cancelRegistrationTeardownCallCount, 1)
        XCTAssertEqual(push.completeRegistrationTeardownCallCount, 0)
        XCTAssertEqual(roomList.clearCallCount, 0)
        XCTAssertNil(push.lastAppIconBadgeCount)
        XCTAssertEqual(push.removeAllDeliveredRoomNotificationsCallCount, 0)
        XCTAssertEqual(timeline.clearSessionCachesCallCount, 0)
        XCTAssertEqual(drafts.draft(roomID: "!room:matrix.org"), "preserve")
        XCTAssertEqual(router.selectedTab, .settings)
    }

    func testPusherCleanupPrecedesDurableSessionDeletionAndTeardown() async throws {
        let persistedSession = try makeSession()
        let recorder = WipeOperationRecorder()
        let secureStore = RecordingSecureSessionStore(session: persistedSession) {
            recorder.record("session-delete")
        }
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let matrix = MockMatrixClientService(syncStatus: .syncing)
        matrix.onOperation = recorder.record
        let push = MockPushService()
        push.onOperation = recorder.record
        let wipe = AppLocalWipeService(
            session: session,
            matrix: matrix,
            roomList: MockRoomListService(),
            timeline: MockTimelineService(),
            drafts: DraftStore(),
            push: push,
            router: AppRouter()
        )

        try await wipe.logoutAndWipe(.forTesting)

        XCTAssertEqual(
            recorder.events,
            [
                "push-clear",
                "server-revoke",
                "session-delete",
                "push-finish",
                "matrix-stop",
                "matrix-reset"
            ]
        )
        XCTAssertEqual(
            recorder.wasRecordedOnMainThread("session-delete"),
            true,
            "Deleting the durable session also publishes signed-out state and must remain MainActor-owned"
        )
    }

    func testFailedRestoreAndRemoteCleanupStillSignOutOnFirstAttemptAndColdLaunch() async throws {
        let persistedSession = try makeSession()
        let secureStore = InMemorySecureSessionStore(session: persistedSession)
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let matrix = MockMatrixClientService(syncStatus: .restoreFailed)
        matrix.serverRevocationResult = false
        let push = MockPushService()
        push.clearRegistrationResult = false
        let wipe = AppLocalWipeService(
            session: session, matrix: matrix,
            roomList: MockRoomListService(), timeline: MockTimelineService(),
            drafts: DraftStore(), push: push, router: AppRouter()
        )
        try await wipe.logoutAndWipe(.forTesting)
        XCTAssertEqual(push.clearCallCount, 1)
        XCTAssertEqual(push.completeRegistrationTeardownCallCount, 1)
        XCTAssertEqual(session.currentState, .signedOut)
        XCTAssertNil(try secureStore.load())
        let relaunched = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        XCTAssertEqual(relaunched.currentState, .signedOut)
    }

    /// Sign-out wipes exactly the signed-out account's store and key
    /// (`resetLocalAccountStore`), never the whole store root that other
    /// accounts and the notification extension's ready marker live in.
    func testProductResetLocalStateWipesOnlyTheSignedOutAccountStore() throws {
        let services = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Synara/Services/SharedCoreProductServices.swift")
        let source = try String(contentsOf: services, encoding: .utf8)
        let reset = source
            .components(separatedBy: "func deleteAccountLocalData(")
            .dropFirst()
            .first?
            .components(separatedBy: "func coreSessionIdentity()")
            .first ?? ""
        XCTAssertFalse(reset.isEmpty)
        XCTAssertTrue(reset.contains("confirmation: ConfirmedSignOut"))
        XCTAssertTrue(reset.contains("SharedCoreLeftovers.logout"))
        XCTAssertTrue(reset.contains("SharedCoreAccountLocalData.delete("))
        XCTAssertTrue(reset.contains("reason: .signOut(confirmation)"))
        XCTAssertTrue(reset.contains("userID: session.userID"))
        XCTAssertFalse(reset.contains("wipePersistedStores"))
        // The local teardown runs before the wipe, so no client holds the store.
        let teardown = try XCTUnwrap(reset.range(of: "SharedCoreLeftovers.logout"))
        let wipe = try XCTUnwrap(reset.range(of: "SharedCoreAccountLocalData.delete("))
        XCTAssertLessThan(teardown.lowerBound, wipe.lowerBound)
    }

    /// Core's `replacedLeftoverStore` becomes one notice, shown once by the
    /// signed-in shell; any other sign-in shows none.
    func testSignInNoticeIsShownOnceAndOnlyForAReplacedLeftover() throws {
        SignInNotice.record(replacedLeftoverStore: false)
        XCTAssertNil(SignInNotice.take())
        SignInNotice.record(replacedLeftoverStore: true)
        XCTAssertEqual(SignInNotice.take(), SignInNotice.replacedLeftoverStoreMessage)
        XCTAssertNil(SignInNotice.take(), "once")
        SignInNotice.record(replacedLeftoverStore: true)
        SignInNotice.record(replacedLeftoverStore: false)
        XCTAssertNil(SignInNotice.take(), "a later ordinary sign-in replaces the notice")

        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Synara")
        let shell = try String(
            contentsOf: app.appendingPathComponent("App/RootShellView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(shell.contains(".synaraTransientNotice($signInNotice"))
        XCTAssertTrue(shell.contains("SignInNotice.take()"))
        let services = try String(
            contentsOf: app.appendingPathComponent("Services/SharedCoreProductServices.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(services.contains("SignInNotice.record(replacedLeftoverStore: dto.replacedLeftoverStore)"))
    }

    /// The function that deletes local data cannot be reached without the
    /// proof of a confirmed dialog: Core's `resetLocalAccountStore` is called
    /// only from `SharedCoreAccountLocalData.delete`, whose every reason
    /// carries a token that only a confirmation dialog can create.
    func testTheLocalDataWipeNeedsAConfirmationToken() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Synara")
        var callers: [String] = []
        let enumerator = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: url, encoding: .utf8)
            if source.contains(".resetLocalAccountStore(") {
                callers.append(url.lastPathComponent)
            }
            if url.lastPathComponent != "SettingsView.swift" {
                XCTAssertFalse(source.contains("ConfirmedSignOut()"), url.lastPathComponent)
            }
            if url.lastPathComponent != "LoginView.swift" {
                XCTAssertFalse(source.contains("ConfirmedStoreReset()"), url.lastPathComponent)
            }
        }
        XCTAssertEqual(callers, ["SharedCoreProductServices.swift"])
        let services = try String(
            contentsOf: app.appendingPathComponent("Services/SharedCoreProductServices.swift"),
            encoding: .utf8
        )
        XCTAssertEqual(services.components(separatedBy: ".resetLocalAccountStore(").count, 2)
        let wrapper = try XCTUnwrap(
            services.components(separatedBy: "enum SharedCoreAccountLocalData {").dropFirst().first
        )
        XCTAssertTrue(wrapper.contains("case signOut(ConfirmedSignOut)"))
        XCTAssertTrue(wrapper.contains("case storeReset(ConfirmedStoreReset)"))
        XCTAssertTrue(wrapper.contains("core.resetLocalAccountStore("))
    }

    /// The store wipe needs the signed-out account, even when the homeserver
    /// could not be reached for `/logout`.
    func testSignOutWipesTheSignedOutAccountEvenWhenTheServerIsUnreachable() async throws {
        let persisted = try makeSession()
        let secureStore = InMemorySecureSessionStore(session: persisted)
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let matrix = MockMatrixClientService(syncStatus: .syncing)
        matrix.serverRevocationResult = false
        let wipe = AppLocalWipeService(
            session: session, matrix: matrix,
            roomList: MockRoomListService(), timeline: MockTimelineService(),
            drafts: DraftStore(), push: MockPushService(), router: AppRouter()
        )
        try await wipe.logoutAndWipe(.forTesting)
        XCTAssertEqual(matrix.resetSessions.count, 1)
        XCTAssertEqual(matrix.resetSessions.first??.userID, persisted.userID)
        XCTAssertEqual(matrix.resetSessions.first??.homeserverURL, persisted.homeserverURL)
    }

    func testServerRevocationFailureStillCompletesLocalWipe() async throws {
        let secureStore = InMemorySecureSessionStore(session: try makeSession())
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let matrix = MockMatrixClientService(syncStatus: .syncing)
        matrix.serverRevocationResult = false
        let roomList = MockRoomListService()
        let timeline = MockTimelineService()
        let drafts = DraftStore()
        drafts.setDraft("remove", roomID: "!room:matrix.org")
        let wipe = AppLocalWipeService(
            session: session,
            matrix: matrix,
            roomList: roomList,
            timeline: timeline,
            drafts: drafts,
            push: MockPushService(),
            router: AppRouter()
        )

        try await wipe.logoutAndWipe(.forTesting)

        XCTAssertEqual(session.currentState, .signedOut)
        XCTAssertEqual(matrix.revokedSessions.count, 1)
        XCTAssertEqual(matrix.stopCallCount, 1)
        XCTAssertEqual(matrix.resetCallCount, 1)
        XCTAssertEqual(roomList.clearCallCount, 1)
        XCTAssertEqual(timeline.clearSessionCachesCallCount, 1)
        XCTAssertEqual(drafts.draft(roomID: "!room:matrix.org"), "")
    }

    func testLogoutResetsSignedInReadinessSoTheSameDeviceCanStartAgain() async throws {
        let persistedSession = try makeSession()
        let secureStore = InMemorySecureSessionStore(session: persistedSession)
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let readiness = SignedInSessionReadiness()
        let claimed = await readiness.claimPreparation(for: persistedSession)
        let marked = await readiness.markPrepared(for: persistedSession)
        XCTAssertTrue(claimed)
        XCTAssertTrue(marked)
        let wipe = AppLocalWipeService(
            session: session,
            matrix: MockMatrixClientService(syncStatus: .syncing),
            roomList: MockRoomListService(),
            timeline: MockTimelineService(),
            drafts: DraftStore(),
            push: MockPushService(),
            router: AppRouter(),
            sessionReadiness: readiness
        )

        try await wipe.logoutAndWipe(.forTesting)

        let reclaimed = await readiness.claimPreparation(for: persistedSession)
        XCTAssertTrue(
            reclaimed,
            "A same-device re-login must be able to own startup again, otherwise matrix.start is skipped."
        )
    }

    func testFailedLocalSignOutKeepsReadinessPrepared() async throws {
        let persistedSession = try makeSession()
        let secureStore = DeleteFailingSecureSessionStore(session: persistedSession)
        let session = AppSessionStore(secureStore: secureStore, restorePersistedSession: true)
        let readiness = SignedInSessionReadiness()
        let claimed = await readiness.claimPreparation(for: persistedSession)
        let marked = await readiness.markPrepared(for: persistedSession)
        XCTAssertTrue(claimed)
        XCTAssertTrue(marked)
        let wipe = AppLocalWipeService(
            session: session,
            matrix: MockMatrixClientService(syncStatus: .syncing),
            roomList: MockRoomListService(),
            timeline: MockTimelineService(),
            drafts: DraftStore(),
            push: MockPushService(),
            router: AppRouter(),
            sessionReadiness: readiness
        )

        do {
            try await wipe.logoutAndWipe(.forTesting)
            XCTFail("expected sessionDeleteFailed")
        } catch {
            XCTAssertEqual(error as? LocalWipeError, .sessionDeleteFailed)
        }

        // The user is still signed in; the running Matrix owner stays prepared.
        let stillPrepared = await readiness.waitUntilPrepared(for: persistedSession)
        let claimWhileSignedIn = await readiness.claimPreparation(for: persistedSession)
        XCTAssertTrue(stillPrepared)
        XCTAssertFalse(claimWhileSignedIn)
    }

    private func makeSession() throws -> AuthenticatedSession {
        AuthenticatedSession(
            userID: "@alice:matrix.org",
            deviceID: "DEVICE",
            homeserverURL: try XCTUnwrap(URL(string: "https://matrix.org")),
            accessToken: "token"
        )
    }
}

private struct LocalizedSecretFailure: LocalizedError {
    let errorDescription: String? = "token=do-not-display"
}

private final class WipeOperationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedEvents: [String] = []
    private var mainThreadByEvent: [String: Bool] = [:]

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedEvents
    }

    func record(_ event: String) {
        lock.lock()
        recordedEvents.append(event)
        mainThreadByEvent[event] = Thread.isMainThread
        lock.unlock()
    }

    func wasRecordedOnMainThread(_ event: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadByEvent[event]
    }
}

private final class RecordingSecureSessionStore: SecureSessionStoring {
    private var session: AuthenticatedSession?
    private let onDelete: () -> Void

    init(session: AuthenticatedSession, onDelete: @escaping () -> Void) {
        self.session = session
        self.onDelete = onDelete
    }

    func save(_ session: AuthenticatedSession) throws {
        self.session = session
    }

    func load() throws -> AuthenticatedSession? { session }

    func delete() throws {
        onDelete()
        session = nil
    }

    func migrateIfNeeded() throws -> SessionMigrationResult { .notNeeded }
}

private final class DeleteFailingSecureSessionStore: SecureSessionStoring {
    private let session: AuthenticatedSession

    init(session: AuthenticatedSession) {
        self.session = session
    }

    func save(_: AuthenticatedSession) throws {}
    func load() throws -> AuthenticatedSession? { session }
    func delete() throws { throw SecureSessionStoreError.keychainFailure(status: -1) }
    func migrateIfNeeded() throws -> SessionMigrationResult { .notNeeded }
}
