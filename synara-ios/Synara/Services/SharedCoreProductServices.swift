import Foundation
import Network
import SynaraCore
#if canImport(UIKit)
import UIKit
#endif

/// Hands rebuildable memory back to Core when iOS warns about memory: the
/// decrypted media cache, which Core refills from its encrypted store.
enum SharedCoreMemoryPressure {
    static func observe(
        center: NotificationCenter = .default,
        release: @escaping @Sendable () -> Void
    ) -> NSObjectProtocol {
        #if canImport(UIKit)
        let name = UIApplication.didReceiveMemoryWarningNotification
        #else
        let name = Notification.Name("SynaraMemoryWarning")
        #endif
        return center.addObserver(forName: name, object: nil, queue: nil) { _ in
            release()
        }
    }
}

/// Caller-owned SharedCore used by live product services after S10 leftover retirement.
/// UniFFI must not construct-and-drop this instance.
final class SharedCoreProductHost {
    let core: SharedCore
    let storeRoot: URL
    let sessionStore: AppSessionStore
    let livePoller: SharedCoreLivePoller

    init(
        core: SharedCore,
        storeRoot: URL,
        sessionStore: AppSessionStore
    ) {
        self.core = core
        self.storeRoot = storeRoot
        self.sessionStore = sessionStore
        self.livePoller = SharedCoreLivePoller(core: core)
    }

    static func liveStoreRoot() -> URL {
        let fileManager = FileManager.default
        let legacyRoot = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SynaraCore", isDirectory: true)
        guard let sharedContainer = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: SynaraSharedConstants.appGroupIdentifier
        ) else {
            try? fileManager.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
            return legacyRoot
        }

        let sharedRoot = sharedContainer.appendingPathComponent(
            SynaraSharedConstants.sharedCoreStoreDirectory,
            isDirectory: true
        )
        return resolvedLiveStoreRoot(
            legacyRoot: legacyRoot,
            sharedRoot: sharedRoot,
            fileManager: fileManager
        )
    }

    static func resolvedLiveStoreRoot(
        legacyRoot: URL,
        sharedRoot: URL,
        fileManager: FileManager
    ) -> URL {
        let readyMarker = sharedRoot.appendingPathComponent(
            SynaraSharedConstants.sharedCoreStoreReadyMarker
        )
        if fileManager.fileExists(atPath: readyMarker.path) {
            return sharedRoot
        }

        let legacyExists = fileManager.fileExists(atPath: legacyRoot.path)
        let sharedExists = fileManager.fileExists(atPath: sharedRoot.path)

        if legacyExists, sharedExists {
            let sharedContents = try? fileManager.contentsOfDirectory(
                at: sharedRoot,
                includingPropertiesForKeys: nil
            )
            guard sharedContents?.isEmpty == true else {
                // Never guess between two populated SDK stores.
                return legacyRoot
            }
            do {
                try fileManager.removeItem(at: sharedRoot)
            } catch {
                return legacyRoot
            }
        }

        if legacyExists {
            do {
                try fileManager.createDirectory(
                    at: sharedRoot.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fileManager.moveItem(at: legacyRoot, to: sharedRoot)
            } catch {
                return legacyRoot
            }
        }

        do {
            try fileManager.createDirectory(at: sharedRoot, withIntermediateDirectories: true)
        } catch {
            try? fileManager.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
            return legacyRoot
        }

        return sharedRoot
    }

    /// Publish only after product session restore has successfully opened the
    /// shared SDK store and migrated its key into the shared Keychain group.
    @discardableResult
    static func publishNseStoreReady(
        at storeRoot: URL,
        fileManager: FileManager = .default,
        expectedSharedRoot: URL? = nil
    ) throws -> Bool {
        guard let expectedRoot = expectedSharedRoot
                ?? SynaraSharedConstants.sharedCoreStoreRoot(fileManager: fileManager),
              expectedRoot.standardizedFileURL == storeRoot.standardizedFileURL,
              fileManager.fileExists(atPath: storeRoot.path) else {
            return false
        }
        let readyMarker = storeRoot.appendingPathComponent(
            SynaraSharedConstants.sharedCoreStoreReadyMarker
        )
        try Data("ready-v1".utf8).write(to: readyMarker, options: .atomic)
        return true
    }
}

/// Core's sign-in codes (`session_lifecycle.rs` `login_auth_error`). Only a
/// homeserver rejection reads as wrong credentials; anything unclassified is
/// a generic failure rather than "incorrect password".
enum SharedCoreLoginErrorMapping {
    static func loginError(for error: Error) -> LoginError {
        guard let code = (error as? SessionLoginError)?.coreErrorCode else {
            return .signInFailed
        }
        switch code {
        case "p4-s3c-credentials-rejected":
            return .invalidCredentials
        case "p4-s3c-network-unavailable":
            return .networkFailure
        case "p4-s3c-server-unavailable":
            return .serverUnavailable
        case "p4-s3c-rate-limited":
            return .rateLimited
        case "p4-s3c-user-deactivated":
            return .accountDeactivated
        case "p4-s3c-login-unsupported", "p4-s3c-identity-invalid":
            return .unsupported
        case "p4-s3c-secret-vault-unavailable", "p4-s3c-store-root-invalid":
            return .sessionPersistenceFailed
        case "p4-s3c-sliding-sync-unsupported":
            return .slidingSyncUnsupported
        case "p4-s3c-store-reset-required":
            return .localDataUnreadable
        case "p4-s3c-store-locked":
            return .localDataInUse
        default:
            return .signInFailed
        }
    }
}

struct SharedCoreAuthService: AuthServicing {
    let host: SharedCoreProductHost

    func login(_ request: LoginRequest) async throws -> AuthenticatedSession {
        let username = request.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard username.isEmpty == false else {
            throw LoginError.missingUsername
        }
        guard request.password.isEmpty == false else {
            throw LoginError.missingPassword
        }
        do {
            let dto = try await SharedCoreSessionLogin.loginWithPassword(
                user: request.loginUser,
                homeserverURL: request.homeserverURL.absoluteString,
                storeRoot: host.storeRoot,
                password: request.password,
                serverName: request.serverName,
                core: host.core
            )
            // Core reports when this sign-in removed an earlier session's
            // local data; the signed-in shell tells the user once.
            SignInNotice.record(replacedLeftoverStore: dto.replacedLeftoverStore)
            return AuthenticatedSession(
                userID: dto.userId,
                deviceID: dto.deviceId,
                homeserverURL: URL(string: dto.homeserverUrl) ?? request.homeserverURL,
                accessToken: ""
            )
        } catch {
            throw SharedCoreLoginErrorMapping.loginError(for: error)
        }
    }

    func resetLocalData(for request: LoginRequest, confirmation: ConfirmedStoreReset) async throws {
        let homeserverURL = request.homeserverURL.absoluteString
        // The store the failed sign-in opened: behind a proxy host that is
        // the account the server named, not the guessed `request.userID`.
        let userID = host.core.loginAccountUserId(
            user: request.loginUser,
            homeserverUrl: homeserverURL,
            storeRoot: host.storeRoot.path,
            serverName: request.serverName
        ) ?? request.userID
        _ = try await SharedCoreAccountLocalData.delete(
            core: host.core,
            userID: userID,
            homeserverURL: homeserverURL,
            storeRoot: host.storeRoot.path,
            reason: .storeReset(confirmation)
        )
    }

    func startOAuthLogin(homeserverURL: URL) async throws -> OAuthLoginStart {
        do {
            let dto = try await host.core.oauthLoginStart(
                homeserverUrl: homeserverURL.absoluteString,
                storeRoot: host.storeRoot.path
            )
            guard let authorizeURL = URL(string: dto.authorizeUrl) else {
                throw LoginError.signInFailed
            }
            return OAuthLoginStart(
                authorizeURL: authorizeURL,
                callbackScheme: dto.callbackScheme
            )
        } catch let error as LoginError {
            throw error
        } catch {
            throw SharedCoreLoginErrorMapping.loginError(for: error)
        }
    }

    func finishOAuthLogin(callbackURL: URL, homeserverURL: URL) async throws -> AuthenticatedSession {
        do {
            let dto = try await host.core.oauthLoginFinish(
                callbackUrl: callbackURL.absoluteString,
                storeRoot: host.storeRoot.path
            )
            SignInNotice.record(replacedLeftoverStore: dto.replacedLeftoverStore)
            return AuthenticatedSession(
                userID: dto.userId,
                deviceID: dto.deviceId,
                homeserverURL: URL(string: dto.homeserverUrl) ?? homeserverURL,
                accessToken: ""
            )
        } catch {
            throw SharedCoreLoginErrorMapping.loginError(for: error)
        }
    }

    func cancelOAuthLogin() async {
        await host.core.oauthLoginCancel()
    }

    func accountManagementURL(action: String?, deviceID: String?) async -> URL? {
        guard let raw = await host.core.accountManagementUrl(action: action, deviceId: deviceID),
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https"
        else {
            return nil
        }
        return url
    }
}

/// One-time notice about how the last sign-in went, shown by the signed-in
/// shell after it appears. Only Core's `replacedLeftoverStore` sets it: a
/// sign-in that replaced local data an earlier session left on the device
/// (not finishing a confirmed log out, not a fresh device, not a reused one).
enum SignInNotice {
    static let replacedLeftoverStoreMessage = String(localized: "Local data from an earlier session on this device was removed. Encrypted messages come back from your key backup.")

    private final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var message: String?

        func set(_ value: String?) {
            lock.withLock { message = value }
        }

        func take() -> String? {
            lock.withLock {
                defer { message = nil }
                return message
            }
        }
    }

    private static let pending = Pending()

    static func record(replacedLeftoverStore: Bool) {
        pending.set(replacedLeftoverStore ? replacedLeftoverStoreMessage : nil)
    }

    /// The notice to show, once: a second call returns nil.
    static func take() -> String? {
        pending.take()
    }
}

/// The only caller of Core's `resetLocalAccountStore`, which deletes one
/// account's store, store key and session material from this device. Each
/// reason carries the proof that the user confirmed it in a dialog.
enum SharedCoreAccountLocalData {
    enum Reason {
        /// The confirmed Log Out dialog.
        case signOut(ConfirmedSignOut)
        /// The confirmed "Reset local data for this account?" dialog.
        case storeReset(ConfirmedStoreReset)
    }

    static func delete(
        core: SharedCore,
        userID: String,
        homeserverURL: String,
        storeRoot: String,
        reason: Reason
    ) async throws -> LeftoverAckDto {
        _ = reason
        return try await core.resetLocalAccountStore(
            userId: userID,
            homeserverUrl: homeserverURL,
            storeRoot: storeRoot
        )
    }
}

enum RejectedAuthenticationRetirement {
    static let diagnosticID = "p4.1-session-authentication-rejected"

    static func shouldRetire(failureDiagnosticID: String?) -> Bool {
        failureDiagnosticID == diagnosticID
    }
}

/// Local retirement for a rejected refresh (spec FR-3).
///
/// The only effects are the injected ones: retire the generation in Core
/// (`retireRejectedSession`, which forgets the vault credentials locally),
/// note the expiry, and sign the app shell out. There is no remote `/logout`,
/// no refresh, and no store wipe. Signing the shell out deletes the app session
/// record that drives launch restore, so the retired generation cannot come
/// back on the next launch even if the vault forget keeps failing.
struct RejectedAuthenticationRetirer {
    enum Outcome: Equatable {
        /// Vault credentials forgotten and the shell signed out.
        case retired
        /// Shell signed out; the vault forget failed every attempt. The next
        /// login replaces those credentials.
        case signedOutCredentialsKept
        /// The shell could not be signed out. The caller retries on a later poll.
        case signOutFailed
    }

    var forgetCredentials: () async throws -> Void
    var noteSessionExpired: @MainActor () -> Void
    var signOut: @MainActor () throws -> Void
    var maxAttempts = 3
    var retryDelayNanoseconds: UInt64 = 1_000_000_000

    func run() async -> Outcome {
        let forgot = await attempt { try await forgetCredentials() }
        await noteSessionExpired()
        let signedOut = await attempt { try await signOut() }
        guard signedOut else {
            return .signOutFailed
        }
        return forgot ? .retired : .signedOutCredentialsKept
    }

    private func attempt(_ body: () async throws -> Void) async -> Bool {
        for index in 0..<max(maxAttempts, 1) {
            do {
                try await body()
                return true
            } catch {
                if index + 1 < maxAttempts {
                    try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
                }
            }
        }
        return false
    }
}

enum ExplicitRoomReadReceipt {
    static let failureCopy = String(localized: "Couldn't mark this room as read.")

    /// Fixed copy for the room menu when explicit mark-read did not publish
    /// a fully-read marker. Nil means the mark-read landed.
    static func failureMessage(acknowledgedEventID: String?) -> String? {
        acknowledgedEventID == nil ? failureCopy : nil
    }

    static func acknowledgedEventID(receiptSent: Bool?, acknowledgedEventID: String?) -> String? {
        guard receiptSent == true else {
            return nil
        }
        return acknowledgedEventID
    }
}

/// The parts of an `NWPath` that decide whether sync must reconnect.
struct ConnectionPathSnapshot: Equatable, Sendable {
    var isSatisfied: Bool
    /// The interface the system routes through first, e.g. "wifi".
    var primaryInterface: String?
    var isExpensive: Bool
    var isConstrained: Bool

    init(isSatisfied: Bool, primaryInterface: String?, isExpensive: Bool = false, isConstrained: Bool = false) {
        self.isSatisfied = isSatisfied
        self.primaryInterface = primaryInterface
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
    }

    init(_ path: NWPath) {
        let primary: String?
        switch path.availableInterfaces.first?.type {
        case .wifi: primary = "wifi"
        case .cellular: primary = "cellular"
        case .wiredEthernet: primary = "wiredEthernet"
        case .loopback: primary = "loopback"
        case .other: primary = "other"
        case nil: primary = nil
        @unknown default: primary = "unknown"
        }
        self.init(
            isSatisfied: path.status == .satisfied,
            primaryInterface: primary,
            isExpensive: path.isExpensive,
            isConstrained: path.isConstrained
        )
    }

    /// Same reachability, different route: a long-poll opened on the old
    /// route is dead even though nothing reported an error.
    func changedRoute(from previous: ConnectionPathSnapshot) -> Bool {
        primaryInterface != previous.primaryInterface
            || isExpensive != previous.isExpensive
            || isConstrained != previous.isConstrained
    }
}

enum ConnectionPathPolicy {
    enum Action: Equatable {
        case none
        case markReconnecting
        case restartSync
    }

    /// What one path update means for a session in `status`. The first
    /// update after the monitor starts only describes the current route.
    static func action(
        previous: ConnectionPathSnapshot?,
        current: ConnectionPathSnapshot,
        status: MatrixSyncStatus
    ) -> Action {
        guard mayRestart(status) else {
            return .none
        }
        guard current.isSatisfied else {
            switch status {
            case .connected, .syncing, .starting:
                return .markReconnecting
            default:
                return .none
            }
        }
        if status == .reconnecting {
            return .restartSync
        }
        guard let previous else {
            return .none
        }
        if previous.isSatisfied == false || current.changedRoute(from: previous) {
            return .restartSync
        }
        return .none
    }

    /// Stopped (background, sign-out) and failed-restore sessions have
    /// nothing a path change could restart.
    static func mayRestart(_ status: MatrixSyncStatus) -> Bool {
        switch status {
        case .stopped, .restoreFailed:
            return false
        case .starting, .syncing, .connected, .reconnecting, .disconnected, .failed:
            return true
        }
    }
}

/// Hands path updates to one consumer, in delivery order, together with the
/// update it applied before. A `Task` per update ran in any order and let a
/// restart overlap the next update.
final class ConnectionPathSequencer: @unchecked Sendable {
    private let continuation: AsyncStream<ConnectionPathSnapshot>.Continuation
    private let consumer: Task<Void, Never>

    init(handle: @escaping (_ previous: ConnectionPathSnapshot?, _ current: ConnectionPathSnapshot) async -> Void) {
        var captured: AsyncStream<ConnectionPathSnapshot>.Continuation?
        let stream = AsyncStream<ConnectionPathSnapshot>(bufferingPolicy: .unbounded) {
            captured = $0
        }
        // The build closure runs synchronously inside `AsyncStream.init`.
        continuation = captured!
        consumer = Task {
            var previous: ConnectionPathSnapshot?
            for await path in stream {
                await handle(previous, path)
                previous = path
            }
        }
    }

    func receive(_ path: ConnectionPathSnapshot) {
        continuation.yield(path)
    }

    func finish() {
        continuation.finish()
        consumer.cancel()
    }
}

/// Reconnect after a path change: restart sync in place, and run the full
/// restore → attach → start only when Core has nothing to restart.
enum SharedCoreSyncReconnect {
    enum Outcome: Equatable {
        case restarted(SyncReadinessDto)
        case fullStart
    }

    static func run(
        restartSync: () async throws -> SyncReadinessDto,
        fullStart: () async -> Void
    ) async -> Outcome {
        do {
            return .restarted(try await restartSync())
        } catch {
            await fullStart()
            return .fullStart
        }
    }
}

final class SharedCoreMatrixClientService: MatrixClientServicing {
    private let host: SharedCoreProductHost
    private let connectionStatus: ConnectionStatusStore
    /// Guards every mutable property below. The apply chain, the status
    /// watch, path updates, retirement and the main thread all read and write
    /// them; none of them holds the lock across an `await`.
    private let applyLock = NSLock()
    private var applyChain: Task<Void, Never> = Task {}
    /// Fail closed until the app delegate binds UIKit's actual state. This
    /// prevents the signed-in SwiftUI shell from starting live SQLite owners
    /// during a notification-driven background launch.
    private var foregroundActive = false
    private var lastSession: AuthenticatedSession?
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "com.whylandcreative.synara.connection-path")
    private var statusWatchTask: Task<Void, Never>?
    /// Set under `applyLock` while a retirement for that generation is running
    /// or has finished. Cleared only after a failed sign-out so a later poll
    /// may retry.
    private var retiringAuthenticationGeneration: UInt64?
    private var currentSyncStatus: MatrixSyncStatus = .stopped
    /// Suspended while the stores are closed for background, so rooms and
    /// timelines opened meanwhile wait for the resume instead of failing.
    private let sessionReadiness: SignedInSessionReadinessServicing
    /// Applies path updates one at a time, in delivery order.
    private var pathSequencer: ConnectionPathSequencer?

    /// Read on the main thread (session coordinator, app shell) while the
    /// apply chain and the status watch publish it, so it is read under
    /// `applyLock`: a torn `.failed(String)` could crash.
    var syncStatus: MatrixSyncStatus {
        applyLock.withLock { currentSyncStatus }
    }

    var syncStatusDescription: String {
        syncStatus.description
    }

    private func setLastSession(_ session: AuthenticatedSession?) {
        applyLock.withLock { lastSession = session }
    }

    private var memoryWarningObserver: NSObjectProtocol?

    init(
        host: SharedCoreProductHost,
        connectionStatus: ConnectionStatusStore = ConnectionStatusStore(),
        sessionReadiness: SignedInSessionReadinessServicing = ImmediateSignedInSessionReadiness()
    ) {
        self.host = host
        self.connectionStatus = connectionStatus
        self.sessionReadiness = sessionReadiness
        let core = host.core
        memoryWarningObserver = SharedCoreMemoryPressure.observe {
            core.releaseCachedMemory()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func start(session: AuthenticatedSession) async {
        await enqueueLiveSession(session)
    }

    func warmSync(session: AuthenticatedSession) async {
        _ = session
    }

    func revokeServerSession(_ session: AuthenticatedSession) async -> Bool {
        do {
            return try await host.core.revokeServerSession(
                userId: session.userID,
                deviceId: session.deviceID,
                homeserverUrl: session.homeserverURL.absoluteString
            )
        } catch {
            return false
        }
    }

    func forgetPersistedSession(_ session: AuthenticatedSession) async throws {
        await stop()
        _ = try await host.core.forgetSession(
            userId: session.userID,
            homeserverUrl: session.homeserverURL.absoluteString
        )
    }

    func stop() async {
        await enqueueBackgroundPause(clearLastSession: true)
    }

    func setForegroundActive(_ active: Bool) {
        applyLock.withLock {
            foregroundActive = active
        }
    }

    func pauseForBackground() async {
        setForegroundActive(false)
        await enqueueBackgroundPause(clearLastSession: false)
    }

    func resumeFromForeground(session: AuthenticatedSession) async {
        setForegroundActive(true)
        await enqueueLiveSession(session)
    }

    private func enqueueLiveSession(_ session: AuthenticatedSession) async {
        let queued: Task<Void, Never> = applyLock.withLock {
            lastSession = session
            let previous = applyChain
            let next = Task { [weak self] in
                await previous.value
                guard let self else {
                    return
                }
                let mayStart = self.applyLock.withLock { self.foregroundActive }
                guard mayStart else {
                    PerformanceTrace.event("MatrixStoreOpenSuppressed")
                    await self.publish(.stopped)
                    return
                }
                PerformanceTrace.event("MatrixStoreOpenAuthorized")
                await self.applyLiveSession(session)
            }
            applyChain = next
            return next
        }
        await queued.value
    }

    private func enqueueBackgroundPause(clearLastSession: Bool) async {
        stopStatusWatch()
        stopPathMonitor()
        let queued: Task<Void, Never> = applyLock.withLock {
            let previous = applyChain
            let next = Task { [weak self] in
                await previous.value
                await self?.applyBackgroundPause(clearLastSession: clearLastSession)
            }
            applyChain = next
            return next
        }
        await queued.value
    }

    private func applyBackgroundPause(clearLastSession: Bool) async {
        PerformanceTrace.event("MatrixStoreCloseBegin")
        defer { PerformanceTrace.event("MatrixStoreCloseComplete") }
        if clearLastSession == false {
            // Before the stores close, so nothing new is opened against them.
            await sessionReadiness.suspend()
        }
        do {
            let stopped = try await SharedCoreSyncStop.stopSync(core: host.core)
            if clearLastSession {
                setLastSession(nil)
            }
            await publish(stopped.stopped ? .stopped : .failed("Native sync did not stop"))
        } catch let error as SyncStopError where error.coreErrorKind == .notReady {
            if clearLastSession {
                setLastSession(nil)
            }
            // A cold background launch has no native owners or open stores to
            // quiesce. Preserve the fail-closed state instead of inventing a
            // connection failure that could trigger recovery work.
            await publish(.stopped)
        } catch {
            if clearLastSession {
                setLastSession(nil)
            }
            await publish(.failed("Native sync stop failed"))
        }
    }

    private func applyLiveSession(_ session: AuthenticatedSession) async {
        setLastSession(session)
        await publish(.starting)
        let outcome = await SharedCoreSessionBootstrap.prepareLiveSession(
            userID: session.userID,
            homeserverURL: session.homeserverURL.absoluteString,
            storeRoot: host.storeRoot,
            core: host.core
        )
        if outcome.hasLiveClient {
            _ = try? SharedCoreProductHost.publishNseStoreReady(at: host.storeRoot)
        }
        // Release opens parked since the pause. A background mutation pauses
        // again right after its one operation, so it releases nothing.
        if applyLock.withLock({ foregroundActive }) {
            await sessionReadiness.resume(for: session)
        }
        if let failure = outcome.failure {
            await publish(failure.syncStatus)
            if failure == .restoreFailed || failure == .attachFailed {
                stopStatusWatch()
                stopPathMonitor()
            } else {
                startStatusWatch()
                startPathMonitor()
            }
            return
        }
        await publish(ConnectionStatusCopy.fromReadiness(outcome.readiness, previous: .starting))
        startStatusWatch()
        startPathMonitor()
    }

    private func startStatusWatch() {
        applyLock.withLock {
            guard statusWatchTask == nil else {
                return
            }
            statusWatchTask = Task { [weak self] in
                while Task.isCancelled == false {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard Task.isCancelled == false else {
                        return
                    }
                    await self?.refreshLiveSyncStatus()
                }
            }
        }
    }

    private func stopStatusWatch() {
        let watch: Task<Void, Never>? = applyLock.withLock {
            defer { statusWatchTask = nil }
            return statusWatchTask
        }
        watch?.cancel()
    }

    private func refreshLiveSyncStatus() async {
        guard let dto = try? await SharedCoreSessionStatus.syncStatus(core: host.core) else {
            return
        }
        if RejectedAuthenticationRetirement.shouldRetire(failureDiagnosticID: dto.failureDiagnosticId) {
            beginRejectedAuthenticationRetirement(generation: dto.sessionGeneration)
            return
        }
        connectionStatus.updateSlidingSyncCapability(dto.slidingSyncCapable)
        let previous = syncStatus
        switch previous {
        case .restoreFailed, .stopped:
            return
        default:
            break
        }
        await publish(
            ConnectionStatusCopy.fromReadiness(
                dto.readiness,
                previous: previous,
                commandGate: dto.commandGate
            )
        )
    }

    /// Local retirement for a rejected refresh. Does not POST /logout, refresh
    /// the rejected token, or delete the crypto store. One retirement runs per
    /// generation; a later poll may start another only after a failed sign-out.
    private func beginRejectedAuthenticationRetirement(generation: UInt64) {
        let start: Bool = applyLock.withLock {
            if retiringAuthenticationGeneration == generation {
                return false
            }
            retiringAuthenticationGeneration = generation
            return true
        }
        guard start else {
            return
        }
        let host = host
        let retirer = RejectedAuthenticationRetirer(
            forgetCredentials: { [weak self] in
                // Stop the shell's sync bookkeeping (and this watch), then let
                // Core retire exactly this generation: local teardown and a
                // vault forget, never a remote /logout, never a store wipe.
                // Core latched the rejection when the poll saw it, so the
                // order of stop and retire does not matter.
                await self?.stop()
                _ = try await host.core.retireRejectedSession(sessionGeneration: generation)
            },
            noteSessionExpired: { host.sessionStore.noteSessionExpired() },
            signOut: { try host.sessionStore.signOut() }
        )
        // Unstructured on purpose, not a child of `statusWatchTask`: retiring
        // stops that watch, and a retirement it owned would cancel its own
        // credential forget part way through.
        Task { [weak self] in
            let outcome = await retirer.run()
            guard let self else {
                return
            }
            self.setLastSession(nil)
            switch outcome {
            case .retired, .signedOutCredentialsKept:
                self.stopStatusWatch()
                self.stopPathMonitor()
            case .signOutFailed:
                // Forgetting stopped the watch. Restart it so a later poll that
                // still reports the rejection retries this generation.
                self.applyLock.withLock {
                    self.retiringAuthenticationGeneration = nil
                }
                self.startStatusWatch()
            }
        }
    }

    private func publish(_ status: MatrixSyncStatus) async {
        applyLock.withLock { currentSyncStatus = status }
        await MainActor.run {
            connectionStatus.update(status)
        }
    }

    /// Started and stopped from the apply chain, background pause, the
    /// retirement task and background mutations, so the monitor and its
    /// sequencer are installed and removed together under `applyLock`.
    private func startPathMonitor() {
        applyLock.withLock {
            guard pathMonitor == nil else {
                return
            }
            // One consumer, so updates apply in delivery order and a restart
            // finishes before the next update is judged against it.
            let sequencer = ConnectionPathSequencer { [weak self] previous, path in
                await self?.handlePath(path, previous: previous)
            }
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                sequencer.receive(ConnectionPathSnapshot(path))
            }
            pathMonitor = monitor
            pathSequencer = sequencer
            monitor.start(queue: pathQueue)
        }
    }

    private func stopPathMonitor() {
        let (monitor, sequencer): (NWPathMonitor?, ConnectionPathSequencer?) = applyLock.withLock {
            defer {
                pathMonitor = nil
                pathSequencer = nil
            }
            return (pathMonitor, pathSequencer)
        }
        monitor?.cancel()
        sequencer?.finish()
    }

    /// Whether a path monitor is installed. Tests only.
    var isMonitoringPath: Bool {
        applyLock.withLock { pathMonitor != nil && pathSequencer != nil }
    }

    private func handlePath(_ path: ConnectionPathSnapshot, previous: ConnectionPathSnapshot?) async {
        switch ConnectionPathPolicy.action(previous: previous, current: path, status: syncStatus) {
        case .none:
            break
        case .markReconnecting:
            await publish(.reconnecting)
        case .restartSync:
            await enqueueSyncRestart()
        }
    }

    /// Replaces the sync connection after a path change, on the same chain as
    /// pause and resume so it never races them. Only a session Core cannot
    /// restart in place (owners not attached) runs the full bootstrap again.
    private func enqueueSyncRestart() async {
        let queued: Task<Void, Never> = applyLock.withLock {
            let previous = applyChain
            let next = Task { [weak self] in
                await previous.value
                guard let self else {
                    return
                }
                let session = self.applyLock.withLock {
                    self.foregroundActive ? self.lastSession : nil
                }
                guard let session, ConnectionPathPolicy.mayRestart(self.syncStatus) else {
                    return
                }
                PerformanceTrace.event("MatrixSyncRestartForPath")
                let core = self.host.core
                let outcome = await SharedCoreSyncReconnect.run(
                    restartSync: { try await SharedCoreSyncRestart.restartSync(core: core).readiness },
                    fullStart: { await self.applyLiveSession(session) }
                )
                if case let .restarted(readiness) = outcome {
                    await self.publish(
                        ConnectionStatusCopy.fromReadiness(readiness, previous: self.syncStatus)
                    )
                }
            }
            applyChain = next
            return next
        }
        await queued.value
    }

    func syncForBackgroundNotification(session: AuthenticatedSession) async -> Bool {
        _ = session
        return false
    }

    /// One bounded store transaction for a background notification action
    /// (for example Approve once tapped on a mirrored Apple Watch alert). It
    /// joins the same serialized chain as foreground resume and background
    /// pause, opens the session only for `operation`, and re-quiesces every
    /// SQLite owner before returning unless UIKit became foreground meanwhile.
    /// The caller must hold a UIKit background-task assertion throughout.
    func performBackgroundMutation(
        session: AuthenticatedSession,
        _ operation: @escaping () async -> Bool
    ) async -> Bool {
        let queued: Task<Bool, Never> = applyLock.withLock {
            let previous = applyChain
            let next = Task<Bool, Never> { [weak self] in
                await previous.value
                guard let self else {
                    return false
                }
                PerformanceTrace.event("MatrixBackgroundMutationBegin")
                let alreadyLive = self.applyLock.withLock { self.foregroundActive }
                    && Self.isLive(self.syncStatus)
                if alreadyLive == false {
                    await self.applyLiveSession(session)
                }
                let succeeded = Self.isLive(self.syncStatus) ? await operation() : false
                if self.applyLock.withLock({ self.foregroundActive }) == false {
                    self.stopStatusWatch()
                    self.stopPathMonitor()
                    await self.applyBackgroundPause(clearLastSession: false)
                }
                PerformanceTrace.event("MatrixBackgroundMutationComplete")
                return succeeded
            }
            applyChain = Task { _ = await next.value }
            return next
        }
        return await queued.value
    }

    private static func isLive(_ status: MatrixSyncStatus) -> Bool {
        switch status {
        case .starting, .syncing, .connected, .reconnecting:
            return true
        case .stopped, .disconnected, .restoreFailed, .failed:
            return false
        }
    }

    func deleteAccountLocalData(
        for session: AuthenticatedSession?,
        confirmation: ConfirmedSignOut
    ) async {
        _ = try? await SharedCoreLeftovers.logout(core: host.core)
        guard let session else {
            return
        }
        // Signing out removes this account's store and its key from this
        // device: message keys, cached history, media and search index. The
        // next sign-in gets a new device from the homeserver, so the old
        // device ID (and any server-side trust on it) is never reused. Other
        // accounts' stores stay. A wipe that cannot finish now (the
        // notification extension still holds a file) is finished before
        // anything opens this store again.
        _ = try? await SharedCoreAccountLocalData.delete(
            core: host.core,
            userID: session.userID,
            homeserverURL: session.homeserverURL.absoluteString,
            storeRoot: host.storeRoot.path,
            reason: .signOut(confirmation)
        )
    }

    func coreSessionIdentity() async -> CoreSessionIdentity? {
        guard let snapshot = try? await SharedCoreSessionStatus.sessionSnapshot(core: host.core),
              snapshot.status == .loggedIn,
              let userID = snapshot.userId,
              let deviceID = snapshot.deviceId,
              let homeserver = snapshot.homeserverUrl
        else {
            return nil
        }
        return CoreSessionIdentity(
            userID: userID,
            deviceID: deviceID,
            homeserverURL: homeserver
        )
    }

    func presence(userID: String) async -> SharedCorePresence? {
        guard let snapshot = try? await SharedCoreTypingPresence.presenceSnapshot(
            core: host.core,
            userId: userID
        ) else {
            return nil
        }
        return SharedCorePresenceLive.presence(
            userId: snapshot.userId,
            state: snapshot.state,
            currentlyActive: snapshot.currentlyActive,
            statusMsg: snapshot.statusMsg
        )
    }

    func rtcTransportsSnapshot() async -> SharedCoreRtcTransportsSnapshot? {
        guard let dto = try? await SharedCoreRtcTransports.snapshot(core: host.core) else {
            return nil
        }
        return SharedCoreRtcTransports.product(from: dto)
    }

    func rtcTransportsRefresh() async -> SharedCoreRtcTransportsSnapshot? {
        guard let dto = try? await SharedCoreRtcTransports.refresh(core: host.core) else {
            return nil
        }
        return SharedCoreRtcTransports.product(from: dto)
    }

    func userStatus(userID: String) async -> SharedCoreUserStatusSnapshot? {
        guard let dto = try? await SharedCoreUserStatus.snapshot(core: host.core, userId: userID) else {
            return nil
        }
        return SharedCoreUserStatus.product(from: dto)
    }

    func setOwnUserStatus(emoji: String, text: String) async -> Bool {
        do {
            _ = try await SharedCoreUserStatus.set(core: host.core, emoji: emoji, text: text)
            return true
        } catch {
            return false
        }
    }

    func clearOwnUserStatus() async -> Bool {
        do {
            _ = try await SharedCoreUserStatus.clear(core: host.core)
            return true
        } catch {
            return false
        }
    }

    func setOwnPresence(_ state: String) async -> Bool {
        do {
            _ = try await SharedCoreTypingPresence.presenceSet(
                core: host.core,
                state: state,
                statusMsg: nil
            )
            return true
        } catch {
            return false
        }
    }

    func ownProfile() async -> SharedCoreOwnProfileInfo? {
        guard let dto = try? await SharedCoreOwnProfile.getOwnProfile(core: host.core) else {
            return nil
        }
        return SharedCoreOwnProfileInfo(
            userID: dto.userId,
            displayName: dto.displayName,
            avatarURL: dto.avatarUrl
        )
    }

    func setOwnDisplayName(_ displayName: String) async -> Bool {
        await setOwnDisplayNameStatus(displayName) == .updated
    }

    func setOwnDisplayNameStatus(_ displayName: String) async -> OwnProfileWriteStatus {
        do {
            _ = try await SharedCoreOwnProfile.setOwnDisplayName(
                core: host.core,
                displayName: displayName
            )
            return .updated
        } catch {
            return SharedCoreOwnProfile.writeStatus(for: error)
        }
    }

    func uploadOwnAvatar(payload: Data, mimeType: String) async -> Bool {
        await uploadOwnAvatarStatus(payload: payload, mimeType: mimeType) == .updated
    }

    func uploadOwnAvatarStatus(payload: Data, mimeType: String) async -> OwnProfileWriteStatus {
        do {
            let uploaded = try await SharedCoreOwnProfile.uploadAvatar(
                core: host.core,
                payload: payload,
                mimeType: mimeType
            )
            _ = try await SharedCoreOwnProfile.setOwnAvatar(core: host.core, mxc: uploaded.mxc)
            return .updated
        } catch {
            return SharedCoreOwnProfile.writeStatus(for: error)
        }
    }

    func setOutgoingTyping(roomID: String, typing: Bool) async {
        _ = try? await SharedCoreTypingPresence.typingSet(
            core: host.core,
            roomId: roomID,
            typing: typing
        )
    }

    func recentEmoji() async -> [SharedCoreRecentEmojiEntry]? {
        try? await SharedCoreRecentEmoji.snapshot(core: host.core)
    }

    func recordRecentEmoji(_ emoji: String) async -> [SharedCoreRecentEmojiEntry]? {
        try? await SharedCoreRecentEmoji.record(core: host.core, emoji: emoji)
    }

    func ignoredUserIDs() async -> [String] {
        (try? await SharedCoreAccountSettings.ignoredUsersSnapshot(core: host.core))?.userIds ?? []
    }

    func ignoreUser(_ userID: String) async -> Bool {
        do {
            try await SharedCoreAccountSettings.ignoredUsersIgnore(core: host.core, userId: userID)
            return true
        } catch {
            return false
        }
    }

    func unignoreUser(_ userID: String) async -> Bool {
        do {
            try await SharedCoreAccountSettings.ignoredUsersUnignore(core: host.core, userId: userID)
            return true
        } catch {
            return false
        }
    }

    func pushRulesSnapshot() async -> SynaraPushRulesSnapshot? {
        guard let snapshot = try? await SharedCoreAccountSettings.pushRulesSnapshot(core: host.core) else {
            return nil
        }
        return SynaraPushRulesSnapshot(
            dm: snapshot.dm,
            dmEncrypted: snapshot.dmEncrypted,
            group: snapshot.group,
            groupEncrypted: snapshot.groupEncrypted,
            mentions: SynaraPushRuleMentions(
                userMention: snapshot.mentions.userMention,
                displayName: snapshot.mentions.displayName,
                userName: snapshot.mentions.userName,
                roomMention: snapshot.mentions.roomMention,
                atRoom: snapshot.mentions.atRoom
            ),
            keywords: snapshot.keywords
        )
    }

    func agentNotificationPreferences() async throws -> SynaraAgentNotificationPreferences {
        try await SharedCoreAgentNotificationPreferences.snapshot(core: host.core)
    }

    func agentNotificationEventAllowed(
        roomID: String,
        eventID: String,
        session: AuthenticatedSession
    ) async -> Bool {
        // Read only the existing foreground owner. Never prepare a session,
        // reopen a store, or run sync from a presentation callback.
        func readyOwner() -> Bool {
            guard applyLock.withLock({ foregroundActive && lastSession == session }) else { return false }
            switch syncStatus {
            case .connected, .syncing: return true
            default: return false
            }
        }
        let accountEpoch = await MainActor.run { host.sessionStore.sessionEpoch }
        guard readyOwner(),
              await MainActor.run(body: { host.sessionStore.currentState == .signedIn(session) }),
              let before = try? await SharedCoreSessionStatus.sessionSnapshot(core: host.core),
              before.status == .loggedIn, before.userId == session.userID,
              before.deviceId == session.deviceID,
              URL(string: before.homeserverUrl ?? "") == session.homeserverURL,
              let generation = before.sessionGeneration,
              let allowed = try? await host.core.agentNotificationEventAllowed(roomId: roomID, eventId: eventID)
        else { return true }
        guard readyOwner(),
              await MainActor.run(body: {
                  host.sessionStore.sessionEpoch == accountEpoch && host.sessionStore.currentState == .signedIn(session)
              }),
              let after = try? await SharedCoreSessionStatus.sessionSnapshot(core: host.core),
              after.status == .loggedIn, after.sessionGeneration == generation,
              after.userId == before.userId, after.deviceId == before.deviceId,
              after.homeserverUrl == before.homeserverUrl
        else { return true }
        guard readyOwner(), await MainActor.run(body: {
            host.sessionStore.sessionEpoch == accountEpoch && host.sessionStore.currentState == .signedIn(session)
        }) else { return true }
        return allowed
    }

    func agentNotificationPreferenceUpdates() -> AsyncStream<Void> {
        SharedCoreAgentNotificationPreferences.invalidations(
            host.livePoller.ownerSignals(
                families: ["agent_notification_preferences"],
                bufferingPolicy: .bufferingNewest(1)
            )
        )
    }

    func setAgentNotificationPreferences(
        _ preferences: SynaraAgentNotificationPreferences
    ) async throws -> SynaraAgentNotificationPreferences {
        try await SharedCoreAgentNotificationPreferences.set(core: host.core, preferences: preferences)
    }

    func liveVoiceSettingsSnapshot() async -> LiveVoiceSyncedSettings? {
        try? await host.core.liveVoiceSettingsSnapshot()
    }

    func setLiveVoiceSettings(_ settings: LiveVoiceSyncedSettings) async throws -> LiveVoiceSyncedSettings {
        try await host.core.liveVoiceSettingsSet(settings: settings)
    }

    func liveVoiceTokenSave(_ token: String) async throws -> LiveVoiceTokenSyncState {
        try await host.core.liveVoiceTokenSave(token: token)
    }

    func liveVoiceTokenClear() async throws -> LiveVoiceTokenSyncState {
        try await host.core.liveVoiceTokenClear()
    }

    func liveVoiceTokenPull() async -> LiveVoiceTokenPullDto? {
        try? await host.core.liveVoiceTokenPull()
    }

    func liveVoiceAccountDataUpdates() -> AsyncStream<String> {
        let signals = host.livePoller.ownerSignals(
            families: ["live_voice_settings", "live_voice_token"],
            bufferingPolicy: .bufferingNewest(4)
        )
        return AsyncStream { continuation in
            let task = Task {
                for await signal in signals {
                    continuation.yield(signal.family)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func setPushRuleDefault(encrypted: Bool, oneToOne: Bool, mode: String) async -> Bool {
        do {
            try await SharedCoreAccountSettings.pushRulesSetDefault(
                core: host.core,
                encrypted: encrypted,
                oneToOne: oneToOne,
                mode: mode
            )
            return true
        } catch {
            return false
        }
    }

    func setPushRuleMention(ruleID: String, enabled: Bool) async -> Bool {
        do {
            try await SharedCoreAccountSettings.pushRulesSetMention(
                core: host.core,
                ruleId: ruleID,
                enabled: enabled
            )
            return true
        } catch {
            return false
        }
    }

    func addPushKeyword(_ keyword: String) async -> Bool {
        do {
            try await SharedCoreAccountSettings.pushRulesAddKeyword(core: host.core, keyword: keyword)
            return true
        } catch {
            return false
        }
    }

    func removePushKeyword(_ keyword: String) async -> Bool {
        do {
            try await SharedCoreAccountSettings.pushRulesRemoveKeyword(core: host.core, keyword: keyword)
            return true
        } catch {
            return false
        }
    }

    func threepidEmails() async -> [String] {
        (try? await SharedCoreAccountSettings.threepidSnapshot(core: host.core))?.emails.map(\.address) ?? []
    }

    func deleteThreepidEmail(_ address: String) async -> Bool {
        do {
            try await SharedCoreAccountSettings.threepidDelete(core: host.core, address: address)
            return true
        } catch {
            return false
        }
    }

    func requestThreepidEmailToken(_ email: String) async -> Bool {
        do {
            _ = try await SharedCoreAccountSettings.threepidRequestEmailToken(core: host.core, email: email)
            return true
        } catch {
            return false
        }
    }

    func addThreepidEmail() async -> ThreepidAddStatusDto? {
        try? await SharedCoreAccountSettings.threepidAddEmail(core: host.core).status
    }

    func addThreepidEmailPassword(_ password: String) async -> ThreepidAddStatusDto? {
        try? await SharedCoreAccountSettings.threepidAddEmailPassword(core: host.core, password: password).status
    }
}

final class SharedCoreRoomListService: RoomListServicing {
    private let host: SharedCoreProductHost
    private let stateLock = NSLock()
    private var cachedNames: [String: String] = [:]
    private var cachedRooms: [String: RoomSummary] = [:]
    private var cachedFolderSections: [RoomFolderSection] = []
    private var latestState: RoomListState?
    private var updateContinuations: [UUID: AsyncStream<RoomListState>.Continuation] = [:]
    private var updatesTask: Task<Void, Never>?

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func loadRooms() async -> RoomListState {
        do {
            let snapshot = try await SharedCoreRoomList.roomListSnapshot(core: host.core)
            let invites = (try? await SharedCoreInvites.invitesSnapshot(core: host.core))?.invites ?? []
            // The room-list snapshot carries the parent-space graph Core
            // already built for it; no second graph scan per refresh.
            let spaceParents = snapshot.spaceParents
            let rooms = SharedCoreRoomListRows.rooms(
                rooms: snapshot.rooms.map {
                    SharedCoreRoomListRows.RoomRow(
                        roomId: $0.roomId,
                        name: $0.name,
                        avatarUrl: $0.avatarUrl,
                        membership: $0.membership,
                        isDirect: $0.isDirect,
                        unreadCount: Int($0.unreadCount),
                        highlightCount: Int($0.highlightCount),
                        markedUnread: $0.markedUnread,
                        lastActivityTs: $0.lastActivityTs,
                        lastMessagePreview: $0.lastMessagePreview,
                        lastMessageIsAgentApproval: $0.lastMessageIsAgentApproval,
                        isFavorite: $0.isFavorite,
                        isCall: $0.isCall,
                        hasActiveCall: $0.hasActiveCall,
                        activeCallParticipantCount: Int($0.activeCallParticipantCount),
                        directUserId: $0.directUserId,
                        encryptionStatus: SharedCoreRoomListRows.encryptionStatus($0.encryptionStatus),
                        isSpace: $0.isSpace,
                        isLowPriority: $0.isLowPriority,
                        isAgentRoom: $0.isAgentRoom,
                        notificationMode: $0.notificationMode,
                        notificationCount: Int($0.notificationCount),
                        folderId: $0.folderId
                    )
                },
                invites: invites.map {
                    SharedCoreRoomListRows.InviteRow(
                        roomId: $0.roomId,
                        roomName: $0.roomName,
                        roomTopic: $0.roomTopic,
                        senderName: $0.senderName,
                        reason: $0.reason,
                        isDirect: $0.isDirect,
                        isEncrypted: $0.isEncrypted,
                        inviteTs: $0.inviteTs
                    )
                },
                spaceParents: spaceParents.map {
                    SharedCoreRoomListRows.SpaceParentRow(
                        roomId: $0.roomId,
                        parentIds: $0.parentIds
                    )
                }
            )
            let state = Self.state(rooms: rooms, loading: snapshot.loading)
            let folderSections = snapshot.folders.map(RoomFolderSection.init)
            stateLock.withLock {
                cachedNames = Dictionary(uniqueKeysWithValues: rooms.map { ($0.id, $0.name) })
                cachedRooms = Dictionary(uniqueKeysWithValues: rooms.map { ($0.id, $0) })
                cachedFolderSections = folderSections
                latestState = state
            }
            return state
        } catch {
            return Self.state(afterLoadError: error, lastGood: stateLock.withLock { latestState })
        }
    }

    static let loadFailedMessage = String(localized: "Rooms could not be loaded. Try again.")

    /// An empty list before the first room-list response means "not synced
    /// yet" (fresh login, cold start with an empty store): keep loading
    /// rather than claiming the account has no rooms.
    static func state(rooms: [RoomSummary], loading: RoomListLoadingDto) -> RoomListState {
        if rooms.isEmpty == false {
            return .loaded(rooms)
        }
        switch loading {
        case .notLoaded:
            return .loading
        case .loaded:
            return .empty
        }
    }

    /// A failed read must not look like an account without rooms, which also
    /// zeroed every unread badge: keep the last good list. Without one, a
    /// read that waited out a suspension stays loading (the next room-list
    /// signal reloads it), and other failures show Retry.
    static func state(afterLoadError error: Error, lastGood: RoomListState?) -> RoomListState {
        guard case let RoomListSnapshotError.Failed(code, _) = error else {
            return lastGood ?? .failed(loadFailedMessage)
        }
        if code == "p2-room-list-snapshot-no-session" {
            return .empty
        }
        if let lastGood {
            return lastGood
        }
        return code == SharedCoreSessionSuspension.code ? .loading : .failed(loadFailedMessage)
    }

    func roomDisplayName(roomID: String) -> String? {
        stateLock.withLock {
            cachedNames[roomID]
        }
    }

    func isAgentRoom(roomID: String) -> Bool {
        stateLock.withLock {
            cachedRooms[roomID]?.isAgentRoom ?? false
        }
    }

    func roomSummary(roomID: String) -> RoomSummary? {
        stateLock.withLock {
            cachedRooms[roomID]
        }
    }

    func roomFolderSections() -> [RoomFolderSection] {
        stateLock.withLock {
            cachedFolderSections
        }
    }

    func hasUnreadMessages(roomID: String) -> Bool {
        stateLock.withLock {
            guard let room = cachedRooms[roomID] else {
                return false
            }
            return SharedCoreRoomListRows.hasUnreadMessages(
                unreadCount: room.unreadCount,
                hasHighlight: room.hasHighlight,
                isMarkedUnread: room.isMarkedUnread
            )
        }
    }

    func clearCache() {
        let reset = stateLock.withLock {
            cachedNames.removeAll()
            cachedRooms.removeAll()
            cachedFolderSections.removeAll()
            latestState = nil
            let task = updatesTask
            let continuations = Array(updateContinuations.values)
            updatesTask = nil
            updateContinuations.removeAll()
            return (task, continuations)
        }
        reset.0?.cancel()
        for continuation in reset.1 {
            continuation.finish()
        }
    }

    func roomUpdates() -> AsyncStream<RoomListState> {
        AsyncStream { continuation in
            let id = UUID()
            let initialState: RoomListState? = stateLock.withLock {
                updateContinuations[id] = continuation
                if updatesTask == nil {
                    updatesTask = Task { [weak self] in
                        await self?.publishRoomUpdates()
                    }
                }
                return latestState
            }
            if let initialState {
                continuation.yield(initialState)
            }
            continuation.onTermination = { [weak self] _ in
                self?.removeRoomUpdateContinuation(id)
            }
        }
    }

    private func publishRoomUpdates() async {
        await refreshAndPublishRoomList()
        for await _ in host.livePoller.roomListSignals() {
            guard Task.isCancelled == false else {
                break
            }
            await refreshAndPublishRoomList()
        }
    }

    private func refreshAndPublishRoomList() async {
        let state = await loadRooms()
        guard Task.isCancelled == false else {
            return
        }
        let continuations = stateLock.withLock {
            Array(updateContinuations.values)
        }
        for continuation in continuations {
            continuation.yield(state)
        }
    }

    private func removeRoomUpdateContinuation(_ id: UUID) {
        stateLock.withLock {
            updateContinuations.removeValue(forKey: id)
            if updateContinuations.isEmpty {
                updatesTask?.cancel()
                updatesTask = nil
            }
        }
    }
}

final class SharedCoreRoomMembershipService: RoomMembershipServicing {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func acceptInvite(roomID: String) async throws {
        do {
            _ = try await SharedCoreInviteActions.invitesAccept(core: host.core, roomId: roomID)
        } catch {
            throw RoomMembershipError.failed
        }
    }

    func rejectInvite(roomID: String) async throws {
        do {
            _ = try await SharedCoreInviteActions.invitesDecline(core: host.core, roomId: roomID)
        } catch {
            throw RoomMembershipError.failed
        }
    }
}

struct SharedCoreTimelinePaginationProgress {
    static let maximumPageRequests = 8
    static let maximumConsecutiveNoProgressPages = 2

    private(set) var pageRequestCount = 0
    private(set) var consecutiveNoProgressPages = 0
    private var lastRowIDs: Set<String>?

    mutating func observeInitial(rowIDs: Set<String>) {
        lastRowIDs = rowIDs
    }

    var canRequestPage: Bool {
        pageRequestCount < Self.maximumPageRequests
            && consecutiveNoProgressPages < Self.maximumConsecutiveNoProgressPages
    }

    /// Backwards, unchanged rows are not a stall: Core pages lazily through
    /// hidden events before it reaches the server, and its own state ends the
    /// run. Only the page count bounds it.
    var hasPageBudget: Bool {
        pageRequestCount < Self.maximumPageRequests
    }

    /// Consecutive pages left the rows unchanged: there is nothing further in
    /// that direction right now.
    var stoppedMakingProgress: Bool {
        consecutiveNoProgressPages >= Self.maximumConsecutiveNoProgressPages
    }

    mutating func recordPage(rowIDs: Set<String>) {
        pageRequestCount += 1
        if let lastRowIDs, lastRowIDs == rowIDs {
            consecutiveNoProgressPages += 1
        } else {
            consecutiveNoProgressPages = 0
        }
        lastRowIDs = rowIDs
    }
}

actor SharedCoreTimelineRecoveryGate {
    private struct Entry {
        let id: UUID
        let task: Task<TimelineLoadOutcome, Never>
    }

    private var entries: [String: Entry] = [:]

    func run(
        roomID: String,
        operation: @escaping () async -> TimelineLoadOutcome
    ) async -> TimelineLoadOutcome {
        if let existing = entries[roomID] {
            return await existing.task.value
        }

        let id = UUID()
        let task = Task { await operation() }
        entries[roomID] = Entry(id: id, task: task)
        let outcome = await task.value
        if entries[roomID]?.id == id {
            entries.removeValue(forKey: roomID)
        }
        return outcome
    }
}

final class SharedCoreTimelineService: TimelineServicing {
    private struct OpenStreamState {
        let streamID: String
        /// The event an event-focused window opened at; nil for live and
        /// thread streams. Pages must name the window they extend.
        let focusedEventID: String?
        var visibleItemIDs: Set<String>
        var backwardPagination: TimelineBackwardPagination = .unknown
        /// Revision of the newest snapshot handed to this stream's consumer.
        var revision: UInt64?
    }

    /// The native stream an update subscription last read.
    private final class WatchedStream: @unchecked Sendable {
        private let lock = NSLock()
        private var streamID: String?

        init(_ streamID: String?) {
            self.streamID = streamID
        }

        var value: String? {
            lock.lock()
            defer { lock.unlock() }
            return streamID
        }

        func set(_ streamID: String?) {
            guard let streamID else {
                return
            }
            lock.lock()
            self.streamID = streamID
            lock.unlock()
        }
    }

    private let host: SharedCoreProductHost
    private let streamLock = NSLock()
    private let recoveryGate = SharedCoreTimelineRecoveryGate()
    /// Keyed by `SharedCoreTimelineStreamKey`: a room's own stream and each of
    /// its open thread streams live side by side and never evict each other.
    private var streams: [String: OpenStreamState] = [:]
    /// Converted rows per native stream id.
    private var rowCaches: [String: SharedCoreTimelineRowCache] = [:]
    private var subscriptions = SharedCoreTimelineSubscriptions()

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func loadInitialTimeline(roomID: String, focusedEventID: String?) async -> TimelineLoadOutcome {
        let outcome = await openStream(
            roomID: roomID,
            key: SharedCoreTimelineStreamKey.room(roomID, focusedEventID: focusedEventID),
            position: SharedCoreTimelineStreamKey.roomPosition(focusedEventID: focusedEventID)
        )
        if focusedEventID == nil, case .loaded = outcome {
            // Back on the live room: the event-focused window it replaced is done.
            closeStream(for: SharedCoreTimelineStreamKey.focused(roomID))
        }
        return outcome
    }

    func loadThreadTimeline(roomID: String, rootEventID: String) async -> TimelineLoadOutcome {
        await openStream(
            roomID: roomID,
            key: SharedCoreTimelineStreamKey.thread(roomID: roomID, rootEventID: rootEventID),
            position: SharedCoreTimelineStreamKey.threadPosition(rootEventID: rootEventID)
        )
    }

    func loadOlderTimeline(roomID: String, before eventID: String) async -> TimelineLoadOutcome {
        await loadOlderTimeline(roomID: roomID, before: eventID, focusedEventID: nil)
    }

    func loadOlderTimeline(roomID: String, before eventID: String, focusedEventID: String?) async -> TimelineLoadOutcome {
        _ = eventID
        return await paginate(
            key: SharedCoreTimelineStreamKey.room(roomID, focusedEventID: focusedEventID),
            focusedEventID: focusedEventID,
            direction: .backwards
        )
    }

    func loadNewerTimeline(roomID: String, focusedEventID: String) async -> TimelineLoadOutcome {
        await paginate(
            key: SharedCoreTimelineStreamKey.room(roomID, focusedEventID: focusedEventID),
            focusedEventID: focusedEventID,
            direction: .forwards
        )
    }

    func backwardPagination(roomID: String, focusedEventID: String?) -> TimelineBackwardPagination {
        stream(for: SharedCoreTimelineStreamKey.room(roomID, focusedEventID: focusedEventID))?
            .backwardPagination ?? .unknown
    }

    func loadOlderThreadTimeline(roomID: String, rootEventID: String) async -> TimelineLoadOutcome {
        await paginate(
            key: SharedCoreTimelineStreamKey.thread(roomID: roomID, rootEventID: rootEventID),
            focusedEventID: nil,
            direction: .backwards
        )
    }

    func resolveEventRoute(roomID: String, eventID: String) async -> TimelineEventRoute {
        do {
            return SharedCoreTimeline.eventRoute(
                from: try await SharedCoreTimeline.timelineEventRoute(
                    core: host.core,
                    roomId: roomID,
                    eventId: eventID
                )
            )
        } catch {
            // No route lookup: keep placing the event in the room.
            return .room
        }
    }

    func closeThreadTimeline(roomID: String, rootEventID: String) {
        closeStream(for: SharedCoreTimelineStreamKey.thread(roomID: roomID, rootEventID: rootEventID))
    }

    func closeFocusedTimeline(roomID: String) {
        closeStream(for: SharedCoreTimelineStreamKey.focused(roomID))
    }

    private func closeStream(for key: String) {
        guard let streamID = takeStream(for: key) else {
            return
        }
        release(streamID: streamID)
    }

    /// Closes a native stream this service no longer tracks.
    private func release(streamID: String) {
        host.livePoller.forgetTimelineStream(streamId: streamID)
        Task {
            _ = try? await SharedCoreTimeline.timelineClose(core: host.core, streamId: streamID)
        }
    }

    func timelineUpdates(roomID: String, focusedEventID: String?) -> AsyncStream<TimelineLoadOutcome> {
        streamUpdates(
            roomID: roomID,
            key: SharedCoreTimelineStreamKey.room(roomID, focusedEventID: focusedEventID),
            position: SharedCoreTimelineStreamKey.roomPosition(focusedEventID: focusedEventID),
            refreshOnAttach: SharedCoreTimelineUpdateBootstrap.shouldRefreshOpenStream(
                focusedEventID: focusedEventID
            )
        )
    }

    func threadTimelineUpdates(roomID: String, rootEventID: String) -> AsyncStream<TimelineLoadOutcome> {
        streamUpdates(
            roomID: roomID,
            key: SharedCoreTimelineStreamKey.thread(roomID: roomID, rootEventID: rootEventID),
            position: SharedCoreTimelineStreamKey.threadPosition(rootEventID: rootEventID),
            refreshOnAttach: SharedCoreTimelineUpdateBootstrap.shouldRefreshThreadStream
        )
    }

    func typingUsers(roomID: String) -> AsyncStream<[String]> {
        AsyncStream { continuation in
            let task = Task {
                continuation.yield(await typingUsersInRoom(roomID))
                for await update in host.livePoller.ownerSignals(families: ["typing"]) {
                    guard Task.isCancelled == false else {
                        break
                    }
                    guard SharedCoreTypingLive.shouldRefresh(
                        watchingRoomID: roomID,
                        updateRoomId: update.roomId
                    ) else {
                        continue
                    }
                    continuation.yield(await typingUsersInRoom(roomID))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func retryDecryption(roomID: String) async -> CryptoActionResult {
        // The live stream closes while an event-focused window replaces it.
        guard let streamID = (
            stream(for: SharedCoreTimelineStreamKey.room(roomID))
                ?? stream(for: SharedCoreTimelineStreamKey.focused(roomID))
        )?.streamID else {
            return .unavailable(String(localized: "Open this room to retry decryption."))
        }
        do {
            let requested = try await SharedCoreTimeline.timelineRetryDecryption(core: host.core, streamId: streamID)
            return requested ? .completed(String(localized: "Decryption requested. Messages update when keys are available."))
                : .failed(String(localized: "Decryption could not be retried."))
        } catch {
            return .failed(String(localized: "Decryption could not be retried. Reopen the room and try again."))
        }
    }

    func clearSessionCaches() {
        let streamIds = takeAllStreams()
        for streamId in streamIds {
            host.livePoller.forgetTimelineStream(streamId: streamId)
        }
        Task {
            for streamId in streamIds {
                _ = try? await SharedCoreTimeline.timelineClose(core: host.core, streamId: streamId)
            }
        }
    }

    private func openStream(
        roomID: String,
        key: String,
        position: TimelineOpenPositionDto
    ) async -> TimelineLoadOutcome {
        do {
            if let previous = takeStream(for: key) {
                host.livePoller.forgetTimelineStream(streamId: previous)
                _ = try? await SharedCoreTimeline.timelineClose(core: host.core, streamId: previous)
            }
            let opened = try await SharedCoreTimeline.timelineOpen(
                core: host.core,
                roomId: roomID,
                position: position
            )
            storeStream(
                opened.streamId,
                focusedEventID: position.kind == .focused ? position.eventId : nil,
                for: key
            )
            return await resolveInitialSnapshot(
                opened.snapshot,
                key: key,
                streamID: opened.streamId
            )
        } catch {
            return .failed(Self.failure(from: error))
        }
    }

    /// Pages a provider in `direction` until Core delivers rows this stream
    /// has not shown before. Backwards, `.empty` only when Core reports the
    /// start of the room. Forwards (event-focused windows), `.empty` when
    /// Core reports the window reaches the present. `focusedEventID` names
    /// the window the caller extends; a different window is not paged.
    private func paginate(
        key: String,
        focusedEventID: String?,
        direction: TimelineDirectionDto
    ) async -> TimelineLoadOutcome {
        guard let initialState = stream(for: key),
              initialState.focusedEventID == focusedEventID
        else {
            return .failed(Self.viewUnavailableFailure)
        }
        var knownItemIDs = initialState.visibleItemIDs
        var paginationProgress = SharedCoreTimelinePaginationProgress()
        var lastItems: [TimelineItem]?
        while Task.isCancelled == false {
            guard paginationProgress.hasPageBudget else {
                if let lastItems {
                    // Still more behind a long hidden run: no new rows yet,
                    // not a failure and not the end. The caller may ask
                    // again.
                    return .loaded(lastItems)
                }
                return .failed(Self.temporarilyUnavailableFailure)
            }
            do {
                let snapshot = try await SharedCoreTimeline.timelinePaginate(
                    core: host.core,
                    streamId: initialState.streamID,
                    direction: direction
                )
                paginationProgress.recordPage(rowIDs: Self.nativeRowIDs(snapshot.rows))
                let items = convert(snapshot, streamID: initialState.streamID)
                let itemIDs = Self.stableItemIDs(items)
                let containsNewItems = itemIDs.isSubset(of: knownItemIDs) == false
                knownItemIDs.formUnion(itemIDs)
                lastItems = items
                updateVisibleItemIDs(
                    knownItemIDs,
                    snapshot: snapshot,
                    key: key,
                    streamID: initialState.streamID
                )
                if containsNewItems {
                    return .loaded(items)
                }
                guard direction == .backwards else {
                    switch SharedCoreTimelineForwardPagination.next(after: snapshot.paginationForward) {
                    case .reachedPresent:
                        return .empty
                    case .pageAgain:
                        continue
                    }
                }
                if snapshot.paginationBackward == .exhausted {
                    return .empty
                }
                guard snapshot.paginationBackward == .available else {
                    return .failed(Self.temporarilyUnavailableFailure)
                }
            } catch {
                return .failed(Self.failure(from: error))
            }
        }
        return .failed(Self.temporarilyUnavailableFailure)
    }

    private func streamUpdates(
        roomID: String,
        key: String,
        position: TimelineOpenPositionDto,
        refreshOnAttach: Bool
    ) -> AsyncStream<TimelineLoadOutcome> {
        // Register before the task begins so an SDK update cannot be lost
        // between the initial snapshot and the first live readback.
        let signals = host.livePoller.timelineSignals(roomId: roomID)
        let watched = WatchedStream(stream(for: key)?.streamID)
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            beginSubscription(key: key)
            let task = Task {
                if refreshOnAttach {
                    continuation.yield(
                        await refreshOpenTimeline(roomID: roomID, key: key, position: position)
                    )
                    watched.set(stream(for: key)?.streamID)
                }
                for await _ in signals {
                    guard Task.isCancelled == false else {
                        break
                    }
                    // The signal may come from another stream of the room.
                    guard needsRefresh(key: key) else {
                        continue
                    }
                    continuation.yield(
                        await refreshOpenTimeline(roomID: roomID, key: key, position: position)
                    )
                    watched.set(stream(for: key)?.streamID)
                }
                continuation.finish()
            }
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                self?.endSubscription(key: key, watchedStreamID: watched.value)
            }
        }
    }

    private func needsRefresh(key: String) -> Bool {
        guard let state = stream(for: key) else {
            return true
        }
        return SharedCoreTimelineRefreshPolicy.shouldRefresh(
            shownRevision: state.revision,
            announcedRevision: host.livePoller.latestTimelineRevision(streamId: state.streamID)
        )
    }

    private func beginSubscription(key: String) {
        streamLock.lock()
        subscriptions.begin(key: key)
        streamLock.unlock()
    }

    /// The view stopped listening (it disappeared, or moved to another
    /// provider). When no subscription is left for the key, release the
    /// stream it watched; a stream a newer open stored meanwhile stays.
    private func endSubscription(key: String, watchedStreamID: String?) {
        streamLock.lock()
        var released: String?
        if subscriptions.end(key: key),
           let watchedStreamID,
           streams[key]?.streamID == watchedStreamID {
            streams.removeValue(forKey: key)
            rowCaches.removeValue(forKey: watchedStreamID)
            released = watchedStreamID
        }
        streamLock.unlock()
        if let released {
            release(streamID: released)
        }
    }

    /// Product items for a snapshot, reusing rows this stream already
    /// converted.
    private func convert(_ snapshot: TimelineSnapshotDto, streamID: String) -> [TimelineItem] {
        streamLock.lock()
        var cache = rowCaches[streamID] ?? SharedCoreTimelineRowCache()
        streamLock.unlock()
        let items = cache.items(
            from: snapshot.rows,
            visibleTailEventID: snapshot.visibleTailEventId,
            receiptTailEventID: snapshot.receiptTailEventId
        )
        streamLock.lock()
        if streams.values.contains(where: { $0.streamID == streamID }) {
            rowCaches[streamID] = cache
        }
        streamLock.unlock()
        return items
    }

    private func refreshOpenTimeline(
        roomID: String,
        key: String,
        position: TimelineOpenPositionDto
    ) async -> TimelineLoadOutcome {
        let traceID = PerformanceTrace.begin("TimelineSnapshotRefresh")
        defer { PerformanceTrace.end("TimelineSnapshotRefresh", id: traceID) }
        if let streamId = stream(for: key)?.streamID {
            do {
                let snapshot = try await SharedCoreTimeline.timelineSnapshot(
                    core: host.core,
                    streamId: streamId
                )
                return await resolveInitialSnapshot(
                    snapshot,
                    key: key,
                    streamID: streamId
                )
            } catch {
                let failure = Self.failure(from: error)
                if failure.kind == .viewUnavailable {
                    return await recoveryGate.run(roomID: key) { [weak self] in
                        guard let self else {
                            return .failed(Self.temporarilyUnavailableFailure)
                        }
                        guard let staleStreamID = self.takeStream(
                            for: key,
                            ifMatching: streamId
                        ) else {
                            return await self.refreshCurrentTimelineAfterRecoveryRace(key: key)
                        }
                        self.host.livePoller.forgetTimelineStream(streamId: staleStreamID)
                        _ = try? await SharedCoreTimeline.timelineClose(
                            core: self.host.core,
                            streamId: staleStreamID
                        )
                        return await self.openStream(roomID: roomID, key: key, position: position)
                    }
                }
                return .failed(failure)
            }
        }
        return await openStream(roomID: roomID, key: key, position: position)
    }

    private func resolveInitialSnapshot(
        _ initialSnapshot: TimelineSnapshotDto,
        key: String,
        streamID: String
    ) async -> TimelineLoadOutcome {
        var snapshot = initialSnapshot
        var paginationProgress = SharedCoreTimelinePaginationProgress()
        paginationProgress.observeInitial(rowIDs: Self.nativeRowIDs(snapshot.rows))
        while Task.isCancelled == false {
            let items = convert(snapshot, streamID: streamID)
            updateVisibleItemIDs(
                Self.stableItemIDs(items),
                snapshot: snapshot,
                key: key,
                streamID: streamID
            )
            if let outcome = SharedCoreTimelineRows.authoritativeOutcome(
                items: items,
                paginationBackward: snapshot.paginationBackward
            ) {
                return outcome
            }
            guard snapshot.paginationBackward == .available else {
                return .failed(Self.temporarilyUnavailableFailure)
            }
            guard paginationProgress.canRequestPage else {
                return .failed(Self.temporarilyUnavailableFailure)
            }
            do {
                snapshot = try await SharedCoreTimeline.timelinePaginate(
                    core: host.core,
                    streamId: streamID,
                    direction: .backwards
                )
                paginationProgress.recordPage(rowIDs: Self.nativeRowIDs(snapshot.rows))
            } catch {
                return .failed(Self.failure(from: error))
            }
        }
        return .failed(Self.temporarilyUnavailableFailure)
    }

    private func stream(for key: String) -> OpenStreamState? {
        streamLock.lock()
        defer { streamLock.unlock() }
        return streams[key]
    }

    private func storeStream(
        _ streamID: String,
        focusedEventID: String?,
        for key: String
    ) {
        streamLock.lock()
        streams[key] = OpenStreamState(
            streamID: streamID,
            focusedEventID: focusedEventID,
            visibleItemIDs: []
        )
        streamLock.unlock()
    }

    private func updateVisibleItemIDs(
        _ itemIDs: Set<String>,
        snapshot: TimelineSnapshotDto,
        key: String,
        streamID: String
    ) {
        streamLock.lock()
        defer { streamLock.unlock() }
        guard var state = streams[key], state.streamID == streamID else {
            return
        }
        state.visibleItemIDs.formUnion(itemIDs)
        state.backwardPagination = SharedCoreTimelineRows.backwardPagination(from: snapshot.paginationBackward)
        state.revision = max(state.revision ?? 0, snapshot.revision)
        streams[key] = state
    }

    private func takeStream(for key: String) -> String? {
        streamLock.lock()
        defer { streamLock.unlock() }
        let streamID = streams.removeValue(forKey: key)?.streamID
        if let streamID {
            rowCaches.removeValue(forKey: streamID)
        }
        return streamID
    }

    private func takeStream(for key: String, ifMatching expectedStreamID: String) -> String? {
        streamLock.lock()
        defer { streamLock.unlock() }
        guard streams[key]?.streamID == expectedStreamID else {
            return nil
        }
        rowCaches.removeValue(forKey: expectedStreamID)
        return streams.removeValue(forKey: key)?.streamID
    }

    private func refreshCurrentTimelineAfterRecoveryRace(key: String) async -> TimelineLoadOutcome {
        guard let current = stream(for: key) else {
            return .failed(Self.temporarilyUnavailableFailure)
        }
        do {
            let snapshot = try await SharedCoreTimeline.timelineSnapshot(
                core: host.core,
                streamId: current.streamID
            )
            return await resolveInitialSnapshot(
                snapshot,
                key: key,
                streamID: current.streamID
            )
        } catch {
            return .failed(Self.failure(from: error))
        }
    }

    private func takeAllStreams() -> [String] {
        streamLock.lock()
        defer { streamLock.unlock() }
        let values = streams.values.map(\.streamID)
        streams.removeAll()
        rowCaches.removeAll()
        return values
    }

    private static func stableItemIDs(_ items: [TimelineItem]) -> Set<String> {
        Set(items.map { $0.eventID.isEmpty ? $0.id : $0.eventID })
    }

    private static func nativeRowIDs(_ rows: [TimelineViewRowDto]) -> Set<String> {
        Set(rows.map(\.itemId))
    }

    private static let viewUnavailableFailure = TimelineLoadFailure(
        kind: .viewUnavailable,
        diagnosticCode: "timeline-view-unavailable"
    )

    private static let temporarilyUnavailableFailure = TimelineLoadFailure(
        kind: .temporarilyUnavailable,
        diagnosticCode: "timeline-temporarily-unavailable"
    )

    static func failure(from error: Error) -> TimelineLoadFailure {
        guard let timelineError = error as? TimelineError else {
            return temporarilyUnavailableFailure
        }
        switch timelineError {
        case let .Failed(code, _):
            let kind: TimelineLoadFailure.Kind
            switch code {
            case "p2-timeline-open-no-session", "p2-timeline-snapshot-no-session",
                 "p2-timeline-paginate-no-session":
                kind = .sessionUnavailable
            case "v-timeline-normal-room-not-found", "d0.3-timeline-room-not-found",
                 "d0.3-timeline-invalid-room-id":
                kind = .roomUnavailable
            case "v-timeline-view-not-open":
                kind = .viewUnavailable
            case SharedCoreSessionSuspension.code:
                kind = .waitingToReconnect
            default:
                kind = .temporarilyUnavailable
            }
            return TimelineLoadFailure(kind: kind, diagnosticCode: code)
        }
    }

    private func typingUsersInRoom(_ roomID: String) async -> [String] {
        guard let snapshot = try? await SharedCoreTypingPresence.typingSnapshot(core: host.core) else {
            return []
        }
        return SharedCoreTypingLive.users(roomID: roomID, from: snapshot)
    }
}

final class SharedCoreLaterService: LaterServicing {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func loadItems() async -> Result<([SynaraLaterListItem], LaterInboxError?), Never> {
        guard case .signedIn = host.sessionStore.currentState else {
            return .success(([], .noSession))
        }
        do {
            let snapshot = try await SharedCoreLater.laterSnapshot(core: host.core)
            let items = snapshot.items.map { item in
                SynaraLaterListItem(
                    id: item.id,
                    roomID: item.roomId,
                    eventID: item.eventId,
                    kind: item.kind == .reminder ? .reminder : .saved,
                    dueTs: item.dueTs.map { Int($0) },
                    completedAt: item.completedAt.map { Int($0) },
                    createdAt: Int(item.createdAt),
                    isCompleted: item.completedAt != nil
                )
            }
            return .success((items, nil))
        } catch {
            return .success(([], .networkFailure))
        }
    }

    func completeItem(id: String) async -> Result<Bool, LaterInboxError> {
        do {
            _ = try await SharedCoreLater.laterComplete(
                core: host.core,
                itemId: id,
                completedAt: Date().timeIntervalSince1970 * 1000
            )
            return .success(true)
        } catch {
            return .failure(.networkFailure)
        }
    }

    func saveItem(roomID: String, eventID: String) async -> Result<Void, LaterInboxError> {
        guard case .signedIn = host.sessionStore.currentState else {
            return .failure(.noSession)
        }
        do {
            _ = try await SharedCoreLater.laterUpsert(
                core: host.core,
                item: SharedCoreLater.savedItem(roomID: roomID, eventID: eventID)
            )
            return .success(())
        } catch {
            return .failure(.saveFailed)
        }
    }
}

final class SharedCoreMessageSendService: MessageSending {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func send(_ request: MessageSendRequest) async throws -> TimelineItem {
        let body = request.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.isEmpty == false else {
            throw MessageSendError.emptyMessage
        }
        do {
            if let editEventID = request.editEventID {
                _ = try await SharedCoreEditMessage.editMessage(
                    core: host.core,
                    roomId: request.roomID,
                    eventId: editEventID,
                    body: body,
                    msgType: nil,
                    formattedBody: request.formattedBody,
                    mentionUserIds: request.mentionUserIDs,
                    mentionRoom: nil,
                    txnId: nil
                )
            } else {
                _ = try await SharedCoreSendText.sendText(
                    core: host.core,
                    roomId: request.roomID,
                    body: body,
                    msgType: request.msgType,
                    formattedBody: request.formattedBody,
                    mentionUserIds: request.mentionUserIDs,
                    mentionRoom: nil,
                    replyTo: request.replyToEventID,
                    threadRoot: request.threadRootEventID,
                    txnId: nil
                )
            }
            return TimelineItem(
                id: request.editEventID ?? "$local-\(UUID().uuidString)",
                eventID: request.editEventID ?? "$local-\(UUID().uuidString)",
                senderID: signedInUserID(),
                timestamp: Date(),
                kind: request.formattedBody.map { .formattedText(body: body, html: $0) } ?? .text(body),
                replyToEventID: request.replyToEventID,
                threadRootEventID: request.threadRootEventID,
                isEdited: request.editEventID != nil,
                reactions: [:]
            )
        } catch {
            throw MessageSendError.failed
        }
    }

    func sendText(_ request: MessageSendRequest) async throws -> MessageSendReceipt {
        let body = request.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.isEmpty == false else {
            throw MessageSendError.emptyMessage
        }
        do {
            let result = try await SharedCoreSendText.sendText(
                core: host.core,
                roomId: request.roomID,
                body: body,
                msgType: request.msgType,
                formattedBody: request.formattedBody,
                mentionUserIds: request.mentionUserIDs,
                mentionRoom: nil,
                replyTo: request.replyToEventID,
                threadRoot: request.threadRootEventID,
                txnId: request.transactionID
            )
            // `queued` is the normal answer: the SDK's persisted queue holds
            // the message and its timeline row shows the send state.
            return MessageSendReceipt(
                transactionID: result.localTxnId.isEmpty ? nil : result.localTxnId,
                eventID: result.eventId.isEmpty ? nil : result.eventId,
                isQueued: result.status == .queued
            )
        } catch {
            throw SharedCoreSendText.isNotReady(error) ? MessageSendError.notReady : MessageSendError.failed
        }
    }

    func retryLocalEcho(roomID: String, transactionID: String) async throws {
        do {
            try await SharedCoreSendText.retryLocalEcho(
                core: host.core,
                roomId: roomID,
                transactionId: transactionID
            )
        } catch {
            throw MessageSendError.failed
        }
    }

    func discardLocalEcho(roomID: String, transactionID: String) async throws -> Bool {
        do {
            return try await SharedCoreSendText.discardLocalEcho(
                core: host.core,
                roomId: roomID,
                transactionId: transactionID
            )
        } catch {
            throw MessageSendError.failed
        }
    }

    private func signedInUserID() -> String {
        if case .signedIn(let session) = host.sessionStore.currentState {
            return session.userID
        }
        return "@local:matrix.org"
    }
}

final class SharedCoreEventActionService: EventActionServicing {
    private let host: SharedCoreProductHost
    private let inFlight = TimelineActionInFlightCoordinator()

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func availability(for item: TimelineItem, currentUserID: String) -> EventActionAvailability {
        MockEventActionService().availability(for: item, currentUserID: currentUserID)
    }

    func availability(
        for item: TimelineItem,
        currentUserID: String,
        roomID: String
    ) -> EventActionAvailability {
        let sessionEpoch = host.sessionStore.sessionEpoch
        inFlight.bindSession(epoch: sessionEpoch)
        let pollKey = actionKey(
            sessionEpoch: sessionEpoch,
            roomID: roomID,
            eventID: item.eventID,
            actionKey: "poll-vote"
        )
        if let poll = item.poll {
            inFlight.observePollProjection(
                pollKey,
                ownAnswerIDs: poll.answers.filter(\.isOwn).map(\.id)
            )
        }
        let reactionPrefix = actionKey(
            sessionEpoch: sessionEpoch,
            roomID: roomID,
            eventID: item.eventID,
            actionKey: "react:"
        )
        inFlight.observeReactionProjection(
            reactionPrefix,
            ownership: item.reactionOwnership
        )
        let projected = availability(for: item, currentUserID: currentUserID)
        let ownsReactionState: Bool
        if case .known = item.reactionOwnership {
            ownsReactionState = true
        } else {
            ownsReactionState = false
        }
        let pollPending = inFlight.contains(pollKey) && projected.canVote
        let reactionPending = inFlight.contains(prefix: reactionPrefix) && projected.canReact
        guard pollPending || reactionPending || (projected.canReact && !ownsReactionState) else {
            return projected
        }
        return EventActionAvailability(
            canReply: projected.canReply,
            canEdit: projected.canEdit,
            canRedact: projected.canRedact,
            canReact: projected.canReact && ownsReactionState && !reactionPending,
            canReport: projected.canReport,
            canForward: projected.canForward,
            canVote: projected.canVote && !pollPending,
            canDeclineCall: projected.canDeclineCall
        )
    }

    func apply(
        _ action: EventActionType,
        to item: TimelineItem,
        currentUserID: String,
        roomID: String
    ) async throws -> TimelineItem {
        let sessionEpoch = host.sessionStore.sessionEpoch
        inFlight.bindSession(epoch: sessionEpoch)
        let key = actionKey(
            sessionEpoch: sessionEpoch,
            roomID: roomID,
            eventID: item.eventID,
            actionKey: action.inFlightKey
        )
        let claimed: Bool
        if case .pollVote(let answerIDs) = action {
            claimed = inFlight.beginPoll(key, answerIDs: answerIDs)
        } else if case .react(let reaction) = action {
            guard case let .known(ownKeys) = item.reactionOwnership else {
                throw EventActionError.failed
            }
            claimed = inFlight.beginReaction(
                key,
                reactionKey: reaction,
                expectedOwn: !ownKeys.contains(reaction)
            )
        } else {
            claimed = inFlight.begin(key)
        }
        guard claimed else {
            throw EventActionError.alreadyInProgress
        }
        do {
            let updated = try await applyUnlocked(
                action,
                to: item,
                currentUserID: currentUserID,
                roomID: roomID
            )
            if case .pollVote = action {
                inFlight.settlePollDispatch(key)
            } else if case .react = action {
                inFlight.settleReactionDispatch(key)
            } else {
                inFlight.end(key)
            }
            return updated
        } catch {
            inFlight.end(key)
            throw error
        }
    }

    private func actionKey(
        sessionEpoch: Int,
        roomID: String,
        eventID: String,
        actionKey: String
    ) -> String {
        "\(sessionEpoch)\u{0}\(roomID)\u{0}\(eventID)\u{0}\(actionKey)"
    }

    private func applyUnlocked(
        _ action: EventActionType,
        to item: TimelineItem,
        currentUserID: String,
        roomID: String
    ) async throws -> TimelineItem {
        _ = currentUserID
        switch action {
        case .reply, .edit:
            return item
        case .redact:
            do {
                let readback = try await SharedCoreTimelineMutate.timelineRedact(
                    core: host.core,
                    roomId: roomID,
                    eventId: item.eventID,
                    reason: nil
                )
                guard TimelineActionReadbackPolicy.accepts(
                    schemaVersion: readback.schemaVersion,
                    action: readback.action,
                    roomID: readback.roomId,
                    eventID: readback.eventId,
                    status: readback.status,
                    expectedAction: .redact,
                    expectedRoomID: roomID,
                    expectedStatus: .redacted,
                    expectedEventID: item.eventID
                ) else {
                    throw EventActionError.failed
                }
            } catch {
                throw EventActionError.failed
            }
            return item
        case .react(let reaction):
            do {
                guard case let .known(ownKeys) = item.reactionOwnership else {
                    throw EventActionError.failed
                }
                let expectedOwn = !ownKeys.contains(reaction)
                let readback = try await SharedCoreTimelineReactions.timelineReactionToggle(
                    core: host.core,
                    roomId: roomID,
                    eventId: item.eventID,
                    key: reaction
                )
                guard TimelineReactionReadbackPolicy.acceptsToggle(
                          roomID: readback.roomId,
                          targetEventID: readback.targetEventId,
                          key: readback.key,
                          mutation: readback.mutation,
                          readbackKey: readback.readback?.key,
                          readbackOwnsReaction: readback.readback?.me,
                          expectedRoomID: roomID,
                          expectedTargetEventID: item.eventID,
                          expectedKey: reaction,
                          expectedOwn: expectedOwn
                      )
                else {
                    throw EventActionError.failed
                }
            } catch {
                throw EventActionError.failed
            }
            return item
        case .report(let reason):
            do {
                let readback = try await SharedCoreTimelineMutate.timelineReport(
                    core: host.core,
                    roomId: roomID,
                    eventId: item.eventID,
                    reason: reason
                )
                guard TimelineActionReadbackPolicy.accepts(
                    schemaVersion: readback.schemaVersion,
                    action: readback.action,
                    roomID: readback.roomId,
                    eventID: readback.eventId,
                    status: readback.status,
                    expectedAction: .report,
                    expectedRoomID: roomID,
                    expectedStatus: .reported,
                    expectedEventID: item.eventID
                ) else {
                    throw EventActionError.failed
                }
            } catch {
                throw EventActionError.failed
            }
            return item
        case let .forward(targetRoomID, asQuote, confirmedEncryptionDowngrade):
            do {
                switch item.forwardTransport {
                case .text:
                    let readback = try await SharedCoreTimelineForward.timelineForwardText(
                        core: host.core,
                        sourceRoomId: roomID,
                        eventId: item.eventID,
                        targetRoomId: targetRoomID,
                        asQuote: asQuote,
                        confirmedEncryptionDowngrade: confirmedEncryptionDowngrade
                    )
                    guard TimelineActionReadbackPolicy.accepts(
                        schemaVersion: readback.schemaVersion,
                        action: readback.action,
                        roomID: readback.roomId,
                        eventID: readback.eventId,
                        status: readback.status,
                        expectedAction: .forwardText,
                        expectedRoomID: targetRoomID,
                        expectedStatus: .sent
                    ) else {
                        throw EventActionError.failed
                    }
                case .media:
                    let readback = try await SharedCoreTimelineForward.timelineForwardMedia(
                        core: host.core,
                        sourceRoomId: roomID,
                        eventId: item.eventID,
                        targetRoomId: targetRoomID,
                        confirmedEncryptionDowngrade: confirmedEncryptionDowngrade
                    )
                    guard TimelineActionReadbackPolicy.accepts(
                        schemaVersion: readback.schemaVersion,
                        action: readback.action,
                        roomID: readback.roomId,
                        eventID: readback.eventId,
                        status: readback.status,
                        expectedAction: .forwardMedia,
                        expectedRoomID: targetRoomID,
                        expectedStatus: .sent
                    ) else {
                        throw EventActionError.failed
                    }
                case .unavailable:
                    throw EventActionError.failed
                }
            } catch let error as EventActionError {
                throw error
            } catch let error as TimelineForwardError {
                if case let .Failed(code, _) = error {
                    throw TimelineForwardErrorPolicy.map(coreCode: code)
                }
                throw EventActionError.failed
            } catch {
                throw EventActionError.failed
            }
            return item
        case .pollVote(let answerIDs):
            do {
                let readback = try await SharedCoreTimelineVoteDecline.timelinePollVote(
                    core: host.core,
                    roomId: roomID,
                    eventId: item.eventID,
                    answerIds: answerIDs
                )
                guard TimelineActionReadbackPolicy.accepts(
                    schemaVersion: readback.schemaVersion,
                    action: readback.action,
                    roomID: readback.roomId,
                    eventID: readback.eventId,
                    status: readback.status,
                    expectedAction: .pollVote,
                    expectedRoomID: roomID,
                    expectedStatus: .voted,
                    expectedEventID: item.eventID
                ) else {
                    throw EventActionError.failed
                }
            } catch {
                throw EventActionError.failed
            }
            return item
        case .declineCall:
            do {
                let readback = try await SharedCoreTimelineVoteDecline.timelineCallDecline(
                    core: host.core,
                    roomId: roomID,
                    eventId: item.eventID
                )
                guard TimelineActionReadbackPolicy.accepts(
                    schemaVersion: readback.schemaVersion,
                    action: readback.action,
                    roomID: readback.roomId,
                    eventID: readback.eventId,
                    status: readback.status,
                    expectedAction: .callDecline,
                    expectedRoomID: roomID,
                    expectedStatus: .declined,
                    expectedEventID: item.eventID
                ) else {
                    throw EventActionError.failed
                }
            } catch {
                throw EventActionError.failed
            }
            return item
        }
    }
}

final class SharedCoreAgentApprovalService: AgentApprovalServicing {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func submit(_ request: SynaraAgentApprovalRequest) async throws {
        guard case .signedIn = host.sessionStore.currentState else {
            throw SynaraAgentApprovalError.signedOut
        }
        guard request.action.id.isEmpty == false else {
            throw SynaraAgentApprovalError.unsupportedAction
        }
        do {
            _ = try await SharedCoreAgentApprovals.send(
                core: host.core,
                roomId: request.roomID,
                actionId: request.action.id,
                actionTitle: request.action.title,
                decision: request.decision.rawValue,
                sourceEventId: request.sourceEventID,
                createdAt: UInt64(max(0, Date().timeIntervalSince1970 * 1000))
            )
        } catch let error as SynaraAgentApprovalError {
            throw error
        } catch {
            throw SynaraAgentApprovalError.failed
        }
    }
}

final class SharedCoreAgentApprovalDecisionService: AgentApprovalDecisionServicing {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func submitDecision(
        _ request: SynaraAgentApprovalPromptDecisionRequest
    ) async throws -> SynaraAgentApprovalPromptDecisionOutcome {
        guard case .signedIn = host.sessionStore.currentState else {
            throw SynaraAgentApprovalError.signedOut
        }
        do {
            let result = try await host.core.agentApprovalDecide(
                roomId: request.roomID,
                eventId: request.sourceEventID,
                actionId: request.actionIdentifier
            )
            switch result.status {
            case .applied:
                return .applied
            case .alreadyDecided:
                return .alreadyDecided
            }
        } catch {
            throw SynaraAgentApprovalError.failed
        }
    }
}

final class SharedCoreCryptoStatusService: CryptoStatusServicing {
    struct JoinedRoomEncryptionRow: Equatable {
        let roomID: String
        let membership: RoomMembershipDto
        let encryption: SynaraRoomEncryptionStatus
    }

    private let host: SharedCoreProductHost
    private let timeline: SharedCoreTimelineService?
    private let flowLock = NSLock()
    private var flowId: String?

    init(host: SharedCoreProductHost, timeline: SharedCoreTimelineService? = nil) {
        self.timeline = timeline
        self.host = host
    }

    func setExcludeUnverifiedDevices(_ enabled: Bool) async -> Bool {
        do {
            _ = try await host.core.setExcludeUnverifiedDevices(enabled: enabled)
            return true
        } catch {
            return false
        }
    }

    func roomIdentityWarnings(roomID: String) async -> [RoomIdentityWarning] {
        guard let dto = try? await host.core.roomIdentityWarnings(roomId: roomID) else {
            return []
        }
        return Self.identityWarnings(from: dto, roomID: roomID)
    }

    func resolveRoomIdentityWarning(
        roomID: String,
        warning: RoomIdentityWarning
    ) async -> [RoomIdentityWarning]? {
        do {
            let dto = try await host.core.resolveRoomIdentityWarning(
                roomId: roomID,
                userId: warning.userID,
                action: warning.resolveAction
            )
            return Self.identityWarnings(from: dto, roomID: roomID)
        } catch {
            return nil
        }
    }

    static func identityWarnings(
        from dto: RoomIdentityWarningsDto,
        roomID: String
    ) -> [RoomIdentityWarning] {
        guard dto.roomId == roomID else { return [] }
        return dto.warnings.compactMap {
            RoomIdentityWarning(userID: $0.userId, displayName: $0.displayName, kind: $0.kind)
        }
    }

    func roomStatus(roomID: String) async -> RoomCryptoStatus {
        await roomStatus(roomID: roomID, session: await sessionStatus())
    }

    func roomStatus(roomID: String, session: SessionCryptoStatus) async -> RoomCryptoStatus {
        // Timeline actions address joined rooms. Their encryption authority is
        // the joined-room Core snapshot only; an invite Bool is not a valid
        // fallback when that snapshot is missing or failed.
        let encryption = await listEncryption(roomID: roomID)
        guard session != .unknown || encryption != .unknown else {
            return .unknown
        }
        return SharedCoreSessionCrypto.roomStatus(
            encryption: encryption,
            session: session
        )
    }

    func sessionStatus() async -> SessionCryptoStatus {
        // Core answers cross-signing through the attached device owner (L11):
        // the local identity, and at most one own-user key query a session.
        let crossSigning = try? await SharedCoreLeftovers.crossSigningStatus(core: host.core)
        let backup = try? await SharedCoreLeftovers.backupStatus(core: host.core)
        let secretStorage = try? await SharedCoreSessionStatus.secretStorageStatus(core: host.core)
        let deviceSnapshot = try? await SharedCoreDevices.deviceSnapshot(core: host.core)
        let devices = deviceSnapshot?.devices ?? []
        guard crossSigning != nil || backup != nil || secretStorage != nil || deviceSnapshot != nil else {
            return .unknown
        }
        let mapped = SharedCoreSessionCrypto.status(
            crossSigningState: nil,
            backupEnabled: backup?.enabled,
            backupAvailability: backup?.availability,
            backupDeviceState: backup?.deviceState,
            recoveryState: backup?.recoveryState,
            secretStorageState: secretStorage?.state
        )
        // A dehydrated device cannot sign back in, so it is not another
        // signed-in device (same rule as the SDK's `is_last_device`).
        let hasOtherDevices = devices.contains {
            SignOutCopy.isOtherSignedInDevice(isCurrent: $0.isCurrent, trust: $0.trust)
        }
        let verification: SynaraCryptoVerificationStatus
        switch deviceSnapshot?.ownVerification {
        case .verified:
            verification = .verified
        case .unverified:
            verification = .unverified
        case .unknown, nil:
            verification = .unknown
        }
        return SessionCryptoStatus(
            verification: verification,
            recovery: mapped.recovery,
            backup: mapped.backup,
            hasDevicesToVerifyAgainst: deviceSnapshot?.hasDevicesToVerifyAgainst,
            isLastDevice: devices.isEmpty ? nil : hasOtherDevices == false,
            unableToDecryptCount: mapped.unableToDecryptCount,
            crossSigning: SharedCoreSessionCrypto.crossSigning(crossSigning?.readiness),
            recoverySetupAvailable: SharedCoreSessionCrypto.recoverySetupAvailable(secretStorage?.action),
            verificationDetail: SharedCoreSessionCrypto.verificationDetail(
                deviceSnapshot?.ownVerificationDetail,
                verification: verification
            )
        )
    }

    func startCrossSigningSetup() async -> CrossSigningSetupResult {
        do {
            let dto = try await SharedCoreBackupRestore.crossSigningSetup(core: host.core)
            return Self.crossSigningSetupResult(dto.outcome)
        } catch {
            return Self.crossSigningSetupFailure(error)
        }
    }

    func authenticateCrossSigningSetup(password: String) async -> CrossSigningSetupResult {
        guard password.isEmpty == false else {
            return .failed(String(localized: "Enter your account password."))
        }
        do {
            let dto = try await SharedCoreBackupRestore.crossSigningSetupPassword(
                core: host.core,
                password: password
            )
            return Self.crossSigningSetupResult(dto.outcome)
        } catch {
            return Self.crossSigningSetupFailure(error)
        }
    }

    func enableRecovery(passphrase: String) async -> RecoveryEnrollmentResult {
        guard passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return .failed(String(localized: "Choose a recovery passphrase."))
        }
        do {
            let dto = try await SharedCoreBackupRestore.secretStorageBootstrap(
                core: host.core,
                passphrase: passphrase
            )
            guard let key = dto.recoveryKey else { return .alreadyEnabled }
            return .enabled(recoveryKey: key)
        } catch {
            return Self.recoveryEnrollmentFailure(error)
        }
    }

    func deviceVerificationPromptVisible() async -> Bool {
        (try? await SharedCoreBackupRestore.deviceVerificationPrompt(core: host.core).show) ?? false
    }

    func dismissDeviceVerificationPrompt() async {
        try? SharedCoreBackupRestore.dismissDeviceVerificationPrompt(core: host.core)
    }

    func startIdentityReset() async -> IdentityResetResult {
        do {
            let dto = try await SharedCoreBackupRestore.identityResetStart(core: host.core)
            let result = Self.identityResetResult(dto)
            // If Core created a pending OAuth handle whose approval URL we
            // refuse to open, cancel it right away so it does not linger.
            if dto.step == .approvalRequired, case .failed = result {
                try? await SharedCoreBackupRestore.identityResetCancel(core: host.core)
            }
            return result
        } catch {
            return Self.identityResetFailure(error)
        }
    }

    func authenticateIdentityReset(password: String) async -> IdentityResetResult {
        guard password.isEmpty == false else {
            return .failed(String(localized: "Enter your account password."))
        }
        do {
            return Self.identityResetResult(
                try await SharedCoreBackupRestore.identityResetPassword(core: host.core, password: password)
            )
        } catch {
            return Self.identityResetFailure(error)
        }
    }

    func continueIdentityReset() async -> IdentityResetResult {
        do {
            return Self.identityResetResult(try await SharedCoreBackupRestore.identityResetContinue(core: host.core))
        } catch {
            return Self.identityResetFailure(error)
        }
    }

    func cancelIdentityReset() async {
        try? await SharedCoreBackupRestore.identityResetCancel(core: host.core)
    }

    /// Only an http(s) account page is opened for approval.
    static func identityResetResult(_ dto: IdentityResetStateDto) -> IdentityResetResult {
        switch dto.step {
        case .complete:
            return .complete
        case .passwordRequired:
            return .passwordRequired
        case .approvalRequired:
            guard let raw = dto.approvalUrl,
                  let url = URL(string: raw),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else {
                return .failed(IdentityResetCopy.failed)
            }
            return .approvalRequired(url)
        }
    }

    static func identityResetFailure(_ error: Error) -> IdentityResetResult {
        guard let code = (error as? SessionStatusError)?.coreErrorCode else {
            return .failed(IdentityResetCopy.failed)
        }
        switch code {
        case "v-crypto.2-identity-reset-password-rejected":
            return .passwordRejected
        case "v-crypto.2-identity-reset-approval-pending":
            return .approvalPending
        case "v-crypto.2-identity-reset-network":
            return .failed(IdentityResetCopy.network)
        case "v-crypto.2-identity-reset-auth-unsupported":
            return .failed(IdentityResetCopy.authUnsupported)
        case "p2-identity-reset-no-session",
             "v-crypto.2-identity-reset-requires-session",
             "v-crypto.2-cross-signing-user-missing":
            return .failed(IdentityResetCopy.requiresSession)
        default:
            return .failed(IdentityResetCopy.failed)
        }
    }

    static func crossSigningSetupResult(_ outcome: CrossSigningSetupOutcomeDto) -> CrossSigningSetupResult {
        switch outcome {
        case .complete, .alreadyConfigured:
            return .ready
        case .authenticationRequired:
            return .passwordRequired
        }
    }

    static func crossSigningSetupFailure(_ error: Error) -> CrossSigningSetupResult {
        guard let code = (error as? SessionStatusError)?.coreErrorCode else {
            return .failed(RecoverySetupCopy.setupFailed)
        }
        switch code {
        case "v-crypto.2-cross-signing-password-rejected":
            return .passwordRejected
        case "v-crypto.2-cross-signing-auth-unsupported":
            return .failed(String(localized: "This homeserver asks for a sign-in step Synara cannot complete for device verification setup."))
        case "v-crypto.2-cross-signing-partial-private-identity":
            return .failed(String(localized: "This device has only part of your cross-signing identity. Verify it with another device or recover with your recovery key."))
        default:
            return .failed(RecoverySetupCopy.setupFailed)
        }
    }

    static func recoveryEnrollmentFailure(_ error: Error) -> RecoveryEnrollmentResult {
        guard let code = (error as? SessionStatusError)?.coreErrorCode else {
            return .failed(RecoverySetupCopy.enrollmentFailed)
        }
        switch code {
        case "v-crypto.4-bootstrap-existing-backup":
            return .failed(String(localized: "This account already has a key backup. Use Recover Keys with its recovery key instead."))
        case "v-crypto.4-bootstrap-cross-signing-required":
            return .failed(String(localized: "Set up device verification first so its identity can be protected by secret storage."))
        case "v-crypto.4-operation-incomplete", "v-crypto.4-passphrase-not-configured":
            return .failed(String(localized: "Recovery was only partly set up. Synara will not enrol again automatically; use Recover Keys or set it up from another device."))
        default:
            return .failed(RecoverySetupCopy.enrollmentFailed)
        }
    }

    func verificationUpdates() -> AsyncStream<CryptoVerificationSnapshot?> {
        AsyncStream { continuation in
            let task = Task {
                let updates = host.livePoller.ownerSignals(families: ["verification", "devices"])
                do {
                    continuation.yield(try await currentVerificationSnapshot())
                } catch {
                    // Keep the current presentation until an authoritative read succeeds.
                }
                for await _ in updates {
                    guard Task.isCancelled == false else {
                        break
                    }
                    // A failed read is not evidence that the active flow closed.
                    do {
                        continuation.yield(try await currentVerificationSnapshot())
                    } catch {
                        // A later owner signal will read again; do not synthesize a close.
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func retryDecryption(roomID: String) async -> CryptoActionResult {
        guard let timeline else { return .unavailable(String(localized: "Open this room to retry decryption.")) }
        return await timeline.retryDecryption(roomID: roomID)
    }

    func requestDeviceVerification(deviceId: String?) async -> CryptoActionResult {
        await runVerification {
            let dto = try await SharedCoreVerificationSas.verificationStart(
                core: host.core,
                // nil is semantically meaningful: it requests verification of
                // this device through the account's own cross-signing identity.
                // Explicit session-row IDs remain direct peer verification.
                deviceId: deviceId
            )
            storeFlow(dto.flowId)
            return String(localized: "Device verification request sent.")
        }
    }

    func dismissVerification(flowID: String) async -> CryptoActionResult {
        do {
            try await SharedCoreVerificationSas.verificationDismiss(
                core: host.core,
                flowId: flowID
            )
            clearFlow(matching: flowID)
            return .completed(String(localized: "Verification closed."))
        } catch let error as VerificationSasError {
            // An already-removed result is acknowledged. Other failures must
            // remain visible so the UI does not pretend it dismissed the flow.
            if case let .Failed(code, _) = error, code == "v-crypto.1-flow-not-found" {
                clearFlow(matching: flowID)
                return .completed(String(localized: "Verification closed."))
            }
            return .failed(String(localized: "Could not close verification. Try Done again."))
        } catch {
            return .failed(String(localized: "Could not close verification. Try Done again."))
        }
    }

    func acceptVerificationRequest() async -> CryptoActionResult {
        await runVerification(requiresFlow: true) { flowId in
            _ = try await SharedCoreVerificationSas.verificationAccept(
                core: host.core,
                flowId: flowId
            )
            return String(localized: "Verification request accepted.")
        }
    }

    func startSasVerification() async -> CryptoActionResult {
        await runVerification(requiresFlow: true) { flowId in
            _ = try await SharedCoreVerificationSas.verificationBeginSas(
                core: host.core,
                flowId: flowId
            )
            return String(localized: "Verification comparison started.")
        }
    }

    func approveVerification() async -> CryptoActionResult {
        await runVerification(requiresFlow: true) { flowId in
            _ = try await SharedCoreVerificationSas.verificationConfirm(
                core: host.core,
                flowId: flowId
            )
            return String(localized: "Codes confirmed. Waiting for the other device.")
        }
    }

    func declineVerification() async -> CryptoActionResult {
        await runVerification(requiresFlow: true) { flowId in
            _ = try await SharedCoreVerificationSas.verificationMismatch(
                core: host.core,
                flowId: flowId
            )
            return String(localized: "Verification declined.")
        }
    }

    func cancelVerification() async -> CryptoActionResult {
        await runVerification(requiresFlow: true) { flowId in
            _ = try await SharedCoreVerificationSas.verificationCancel(
                core: host.core,
                flowId: flowId
            )
            return String(localized: "Verification cancelled.")
        }
    }

    func recover(recoveryKey: String) async -> CryptoActionResult {
        let trimmed = recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return .failed(String(localized: "Enter your recovery key or passphrase."))
        }
        do {
            _ = try await SharedCoreBackupRestore.restoreBackup(
                core: host.core,
                recoverySecret: trimmed
            )
            return .completed(String(localized: "Recovery completed."))
        } catch {
            return Self.restoreBackupResult(for: error)
        }
    }

    private static func restoreBackupResult(for error: Error) -> CryptoActionResult {
        guard case let RestoreBackupError.Failed(code, _) = error else {
            return .failed(String(localized: "Could not restore encryption backup."))
        }
        switch code {
        case "v-crypto.3-restore-rejected":
            return .failed(String(localized: "The recovery key or passphrase was rejected. Check it and try again."))
        case "v-crypto.3-recovery-secret-empty":
            return .failed(String(localized: "Enter your recovery key or passphrase."))
        case "p2-restore-backup-no-session":
            return .failed(String(localized: "Sign in to restore encryption backup."))
        case "v-crypto.3-restore-incomplete":
            return .failed(String(localized: "Native encryption backup could not be activated."))
        default:
            return .failed(String(localized: "Could not restore encryption backup."))
        }
    }

    func sessionDevices() async -> [SharedCoreSessionDevice] {
        let snapshot: DeviceSnapshotDto
        do {
            snapshot = try await SharedCoreDevices.deviceSnapshot(core: host.core)
        } catch {
            AppLogger().error(
                "device snapshot failed: \(String(describing: error))",
                category: .matrix
            )
            return []
        }
        return snapshot.devices.map {
            SharedCoreDevicesLive.devices(
                deviceId: $0.deviceId,
                displayName: $0.displayName,
                isCurrent: $0.isCurrent,
                trust: $0.trust,
                lastSeenTs: $0.lastSeenTs,
                isCrossSignedByOwner: $0.isCrossSignedByOwner ?? false,
                firstSeenTs: $0.firstSeenTs,
                ed25519Fingerprint: $0.ed25519Fingerprint,
                staleSignature: $0.staleSignature,
                ownVerification: snapshot.ownVerification
            )
        }
    }

    func sessionDeviceUpdates() -> AsyncStream<Void> {
        let updates = host.livePoller.ownerSignals(
            families: ["devices", "verification"],
            bufferingPolicy: .bufferingNewest(1)
        )
        return SharedCoreSessionDeviceInvalidations.stream(updates)
    }

    func signOutSession(deviceId: String, password: String) async -> CryptoActionResult {
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard deviceId.isEmpty == false, trimmedPassword.isEmpty == false else {
            return .failed(String(localized: "Enter your account password to log out that session."))
        }
        do {
            let started = try await SharedCoreDevices.deviceDeleteStart(
                core: host.core,
                deviceIds: [deviceId]
            )
            if started.outcome == .complete {
                return .completed(String(localized: "Session logged out."))
            }
            guard started.outcome == .authenticationRequired,
                  let challenge = started.challenge
            else {
                return .failed(String(localized: "Could not log out that session."))
            }
            let finished = try await SharedCoreDevices.deviceDeletePassword(
                core: host.core,
                operationId: challenge.operationId,
                sessionGeneration: challenge.sessionGeneration,
                password: trimmedPassword
            )
            if finished.outcome == .complete {
                return .completed(String(localized: "Session logged out."))
            }
            if finished.challenge?.authenticationFailed == true {
                return .failed(String(localized: "Check your password and try again."))
            }
            return .failed(String(localized: "Could not log out that session."))
        } catch {
            return .failed(String(localized: "Could not log out that session."))
        }
    }

    static func joinedRoomEncryption(
        roomID: String,
        rows: [JoinedRoomEncryptionRow]?
    ) -> SynaraRoomEncryptionStatus {
        guard let row = rows?.first(where: {
            $0.roomID == roomID && $0.membership == .join
        }) else {
            return .unknown
        }
        return row.encryption
    }

    private func listEncryption(roomID: String) async -> SynaraRoomEncryptionStatus {
        guard let rooms = try? await SharedCoreRoomList.roomListSnapshot(core: host.core) else {
            // A failed joined-room read is not evidence that the room is clear;
            // preserve Unknown so callers cannot fall through to a Bool path.
            return .unknown
        }
        return Self.joinedRoomEncryption(
            roomID: roomID,
            rows: rooms.rooms.map {
                JoinedRoomEncryptionRow(
                    roomID: $0.roomId,
                    membership: $0.membership,
                    encryption: SharedCoreRoomListRows.encryptionStatus($0.encryptionStatus)
                )
            }
        )
    }

    private func currentVerificationSnapshot() async throws -> CryptoVerificationSnapshot? {
        let inbox = try await SharedCoreVerificationList.verificationList(core: host.core)
        guard let request = SharedCoreVerificationLive.selectRequest(
            from: inbox,
            preferring: resolvedFlowId()
        ) else {
            clearFlow()
            return nil
        }
        storeFlow(request.flowId)
        return CryptoVerificationSnapshot(
            id: .init(sessionGeneration: inbox.sessionGeneration, flowID: request.flowId),
            state: SharedCoreVerificationLive.state(from: request)
        )
    }

    private func runVerification(
        message: () async throws -> String
    ) async -> CryptoActionResult {
        do {
            return .completed(try await message())
        } catch {
            return .failed(String(localized: "Device verification is unavailable."))
        }
    }

    private func runVerification(
        requiresFlow: Bool,
        message: (String) async throws -> String
    ) async -> CryptoActionResult {
        _ = requiresFlow
        guard let flowId = resolvedFlowId() else {
            return .unavailable(String(localized: "Device verification is unavailable."))
        }
        do {
            return .completed(try await message(flowId))
        } catch {
            return .failed(String(localized: "Device verification is unavailable."))
        }
    }

    private func storeFlow(_ flowId: String) {
        flowLock.lock()
        self.flowId = flowId
        flowLock.unlock()
    }

    private func clearFlow(matching expectedFlowID: String? = nil) {
        flowLock.lock()
        if expectedFlowID == nil || flowId == expectedFlowID {
            flowId = nil
        }
        flowLock.unlock()
    }

    private func resolvedFlowId() -> String? {
        flowLock.lock()
        defer { flowLock.unlock() }
        return flowId
    }
}

final class SharedCoreRoomManagementService: RoomManagementServicing {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func createRoom(_ request: RoomCreateRequest) async throws -> RoomOperationResult {
        do {
            let dto = try await SharedCoreRoomCreate.roomCreate(
                core: host.core,
                request: RoomCreateRequestDto(
                    name: request.name,
                    topic: request.topic.isEmpty ? nil : request.topic,
                    roomAliasName: nil,
                    visibility: request.visibility == .public ? "public" : "private",
                    preset: nil,
                    isDirect: false,
                    encryption: request.isEncrypted,
                    invite: [],
                    roomVersion: nil,
                    joinRule: nil,
                    knock: false,
                    parentRoomId: nil
                )
            )
            return RoomOperationResult(roomID: dto.roomId, name: request.name)
        } catch {
            throw RoomManagementError.failed
        }
    }

    func createDirectMessage(_ request: DirectMessageCreateRequest) async throws -> RoomOperationResult {
        do {
            let dto = try await SharedCoreRoomCreate.roomCreate(
                core: host.core,
                request: RoomCreateRequestDto(
                    name: nil,
                    topic: nil,
                    roomAliasName: nil,
                    visibility: "private",
                    preset: "trusted_private_chat",
                    isDirect: true,
                    encryption: request.isEncrypted,
                    invite: [request.userID],
                    roomVersion: nil,
                    joinRule: nil,
                    knock: false,
                    parentRoomId: nil
                )
            )
            _ = try? await SharedCoreMDirect.mdirectAdd(
                core: host.core,
                roomId: dto.roomId,
                userId: request.userID
            )
            return RoomOperationResult(roomID: dto.roomId, name: request.userID)
        } catch {
            throw RoomManagementError.failed
        }
    }

    func joinRoom(_ request: RoomJoinRequest) async throws -> RoomOperationResult {
        do {
            _ = try await SharedCoreRoomLeaveJoin.roomJoin(
                core: host.core,
                roomIdOrAlias: request.reference,
                viaServers: nil
            )
            return RoomOperationResult(roomID: request.reference, name: nil)
        } catch {
            throw RoomManagementError.failed
        }
    }

    func leaveRoom(roomID: String) async throws {
        do {
            _ = try await SharedCoreRoomLeaveJoin.roomLeave(core: host.core, roomId: roomID)
        } catch {
            throw RoomManagementError.failed
        }
    }

    func setRoomFavorite(_ favorite: Bool, roomID: String) async throws {
        do {
            _ = try await SharedCoreRoomLeaveJoin.roomSetFavorite(
                core: host.core,
                roomId: roomID,
                favorite: favorite
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func setRoomLowPriority(_ lowPriority: Bool, roomID: String) async throws {
        do {
            _ = try await SharedCoreRoomLeaveJoin.roomSetLowPriority(
                core: host.core,
                roomId: roomID,
                lowPriority: lowPriority
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func inviteUser(roomID: String, userID: String) async throws {
        do {
            _ = try await SharedCoreRoomModeration.roomInvite(
                core: host.core,
                roomId: roomID,
                userId: userID,
                reason: nil
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func kickUser(roomID: String, userID: String, reason: String?) async throws {
        do {
            _ = try await SharedCoreRoomModeration.roomKick(
                core: host.core,
                roomId: roomID,
                userId: userID,
                reason: reason
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func banUser(roomID: String, userID: String, reason: String?) async throws {
        do {
            _ = try await SharedCoreRoomModeration.roomBan(
                core: host.core,
                roomId: roomID,
                userId: userID,
                reason: reason
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func unbanUser(roomID: String, userID: String) async throws {
        do {
            _ = try await SharedCoreRoomModeration.roomUnban(
                core: host.core,
                roomId: roomID,
                userId: userID
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func setMemberPowerLevel(roomID: String, userID: String, powerLevel: Int) async throws {
        do {
            _ = try await SharedCoreRoomPowerLevels.roomSetPowerLevel(
                core: host.core,
                roomId: roomID,
                userId: userID,
                powerLevel: Int64(powerLevel)
            )
        } catch {
            throw RoomManagementError.failed
        }
    }

    func searchPublicRooms(query: String) async throws -> [PublicRoomSummary] {
        do {
            let page = try await SharedCoreDirectorySearch.roomDirectorySearch(
                core: host.core,
                sessionGeneration: 0,
                requestId: 1,
                serverName: nil,
                term: query,
                roomType: nil,
                thirdPartyInstanceId: nil,
                limit: 20,
                since: nil
            )
            return (page.page?.chunk ?? []).map { room in
                PublicRoomSummary(
                    id: room.roomId,
                    name: room.name ?? room.roomId,
                    topic: room.topic,
                    alias: room.canonicalAlias,
                    memberCount: Int(room.memberCount),
                    isWorldReadable: room.worldReadable
                )
            }
        } catch let error as DirectorySearchCommandError {
            switch error {
            case let .Failed(_, description):
                throw RoomManagementError.directoryFailed(description)
            }
        } catch {
            throw RoomManagementError.failed
        }
    }

    func roomDetails(roomID: String) async -> RoomDetails? {
        let ownUserID = await coreSessionUserID()
        let list: RoomListSnapshotDto?
        let roomListReadFailed: Bool
        do {
            list = try await SharedCoreRoomList.roomListSnapshot(core: host.core)
            roomListReadFailed = false
        } catch {
            list = nil
            roomListReadFailed = true
        }
        let room = list?.rooms.first(where: {
            $0.roomId == roomID && $0.membership == .join
        })
        let members = try? await SharedCoreRoomMembersSnapshots.roomMembersSnapshot(
            core: host.core,
            roomId: roomID
        )
        let power = try? await SharedCoreRoomMembersSnapshots.roomPowerLevelsSnapshot(
            core: host.core,
            roomId: roomID
        )
        let generation = list?.sessionGeneration ?? members?.sessionGeneration ?? 0
        let join = try? await SharedCoreJoinRules.roomJoinRuleSnapshot(
            core: host.core,
            roomId: roomID,
            sessionGeneration: generation
        )
        let invite = (try? await SharedCoreInvites.invitesSnapshot(core: host.core))?
            .invites
            .first(where: { $0.roomId == roomID })
        let notification = try? await SharedCoreRoomNotification.snapshot(
            core: host.core,
            roomId: roomID
        )
        let encryptionStatus: SynaraRoomEncryptionStatus
        if let room {
            encryptionStatus = SharedCoreRoomListRows.encryptionStatus(room.encryptionStatus)
        } else if roomListReadFailed {
            encryptionStatus = .unavailable
        } else if let invite {
            encryptionStatus = SharedCoreSessionCrypto.encryption(invite.isEncrypted)
        } else {
            encryptionStatus = .unknown
        }
        return SharedCoreRoomDetails.details(
            roomID: roomID,
            ownUserID: ownUserID,
            room: room.map {
                SharedCoreRoomDetails.RoomRow(
                    roomId: $0.roomId,
                    name: $0.name,
                    canonicalAlias: $0.canonicalAlias,
                    avatarUrl: $0.avatarUrl
                )
            },
            members: members?.members.map {
                SharedCoreRoomDetails.MemberRow(
                    userId: $0.userId,
                    displayName: $0.displayName,
                    membership: $0.membership,
                    powerLevel: Int($0.powerLevel)
                )
            } ?? [],
            powerLevelsJSON: power?.contentJson,
            capabilities: power?.capabilities,
            joinRule: join?.joinRule,
            topic: invite?.roomTopic,
            encryptionStatus: encryptionStatus,
            notificationMode: SharedCoreRoomDetails.notificationMode(
                notification?.mode ?? room?.notificationMode
            )
        )
    }

    func stickers(roomID: String) async -> [SharedCoreSticker] {
        var rows: [SharedCoreSticker] = []
        if let user = try? await SharedCoreImagePacks.getUserImagePack(core: host.core),
           let pack = user.pack
        {
            rows.append(contentsOf: SharedCoreImagePackRows.stickers(
                packId: pack.id,
                packName: nil,
                contentJSON: pack.contentJson
            ))
        }
        if let room = try? await SharedCoreImagePacks.getRoomImagePacks(core: host.core, roomId: roomID) {
            for pack in room.packs {
                rows.append(contentsOf: SharedCoreImagePackRows.stickers(
                    packId: pack.id,
                    packName: nil,
                    contentJSON: pack.contentJson
                ))
            }
        }
        if let global = try? await SharedCoreImagePacks.getGlobalImagePacks(core: host.core) {
            for pack in global.packs {
                rows.append(contentsOf: SharedCoreImagePackRows.stickers(
                    packId: pack.id,
                    packName: nil,
                    contentJSON: pack.contentJson
                ))
            }
        }
        return rows
    }

    private func coreSessionUserID() async -> String? {
        guard let snapshot = try? await SharedCoreSessionStatus.sessionSnapshot(core: host.core) else {
            return nil
        }
        return snapshot.userId
    }

    func updateRoomProfile(_ request: RoomProfileUpdateRequest) async throws {
        if let name = request.name {
            _ = try await SharedCoreRoomProfile.setRoomName(
                core: host.core,
                roomId: request.roomID,
                name: name
            )
        }
        if let topic = request.topic {
            _ = try await SharedCoreRoomProfile.setRoomTopic(
                core: host.core,
                roomId: request.roomID,
                topic: topic
            )
        }
        switch request.avatar {
        case let .upload(data, mimeType):
            let uploaded = try await SharedCoreMediaSend.uploadContent(
                core: host.core,
                payload: data,
                mimeType: mimeType,
                filename: nil
            )
            _ = try await SharedCoreRoomProfile.setRoomAvatar(
                core: host.core,
                roomId: request.roomID,
                mxc: uploaded.mxc
            )
        case .remove:
            _ = try await SharedCoreRoomProfile.setRoomAvatar(
                core: host.core,
                roomId: request.roomID,
                mxc: ""
            )
        case nil:
            break
        }
    }

    func setNotificationMode(_ mode: SynaraRoomNotificationMode, roomID: String) async throws {
        do {
            try await SharedCoreRoomNotification.set(
                core: host.core,
                roomId: roomID,
                mode: SharedCoreRoomDetails.wireNotificationMode(mode)
            )
        } catch {
            throw RoomManagementError.failed
        }
    }
}

final class SharedCoreMediaLoader: MediaLoading {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func loadThumbnail(for resource: MediaResource) async -> MediaLoadState {
        guard resource.isEncrypted == false else {
            return .failed(String(localized: "Encrypted media requires recovered keys before it can be opened."))
        }
        if SharedCoreTimelineMedia.handleId(from: resource.authenticatedURL) != nil {
            return .thumbnail(resource)
        }
        if LocalUploadPreviewStore.isLocalPreview(resource.authenticatedURL) {
            return LocalUploadPreviewStore.shared.data(for: resource.authenticatedURL) == nil
                ? .failed(String(localized: "Media is unavailable."))
                : .thumbnail(resource)
        }
        guard let url = resource.authenticatedURL, url.scheme == "mxc" else {
            return .failed(String(localized: "Media is unavailable."))
        }
        do {
            let bytes = try await SharedCorePlainMedia.thumbnail(
                core: host.core,
                contentUri: url.absoluteString,
                width: 640,
                height: 480
            )
            guard bytes.isEmpty == false else {
                return .failed(String(localized: "Media could not be loaded."))
            }
            return .thumbnail(resource)
        } catch {
            return .failed(String(localized: "Media could not be loaded."))
        }
    }

    func loadThumbnailData(for resource: MediaResource, width: UInt64, height: UInt64) async -> Data? {
        guard resource.isEncrypted == false else {
            return nil
        }
        if LocalUploadPreviewStore.isLocalPreview(resource.authenticatedURL) {
            return LocalUploadPreviewStore.shared.data(for: resource.authenticatedURL)
        }
        if let handle = SharedCoreTimelineMedia.handleId(from: resource.authenticatedURL) {
            return try? await SharedCoreTimelineMedia.mediaBytes(core: host.core, handleId: handle)
        }
        guard let url = resource.authenticatedURL, url.scheme == "mxc" else {
            return nil
        }
        return try? await SharedCorePlainMedia.thumbnail(
            core: host.core,
            contentUri: url.absoluteString,
            width: width,
            height: height
        )
    }

    func loadMediaData(for resource: MediaResource) async -> Data? {
        guard resource.isEncrypted == false else {
            return nil
        }
        if LocalUploadPreviewStore.isLocalPreview(resource.authenticatedURL) {
            return LocalUploadPreviewStore.shared.data(for: resource.authenticatedURL)
        }
        if let handle = SharedCoreTimelineMedia.handleId(from: resource.authenticatedURL) {
            return try? await SharedCoreTimelineMedia.mediaBytes(core: host.core, handleId: handle)
        }
        guard let url = resource.authenticatedURL, url.scheme == "mxc" else {
            return nil
        }
        return try? await SharedCorePlainMedia.download(
            core: host.core,
            contentUri: url.absoluteString
        )
    }
}

final class SharedCoreMediaUploadService: MediaUploading {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func upload(_ request: MediaUploadRequest) async -> MediaUploadState {
        guard case .signedIn = host.sessionStore.currentState else {
            return .failed(String(localized: "Sign in before uploading media."))
        }
        guard request.data.isEmpty == false else {
            return .failed(String(localized: "Attachment is empty."))
        }
        do {
            let result = try await SharedCoreMediaSend.sendRoomAttachment(
                core: host.core,
                roomId: request.roomID,
                filename: request.displayName,
                mimeType: request.mimeType,
                payload: request.data,
                caption: request.caption,
                formattedCaption: request.formattedCaption,
                replyTo: request.replyToEventID,
                threadRoot: request.threadRootEventID,
                transactionId: request.transactionID,
                mentionUserIds: request.mentionUserIDs,
                mentionRoom: request.mentionRoom,
                isVoice: request.isVoiceMessage ? true : nil,
                voiceDurationMs: request.voiceDurationMilliseconds,
                voiceWaveform: request.voiceWaveform
            )
            let senderID = await coreSessionUserID() ?? ""
            // A queued result is still in the SDK send queue with no event id
            // yet; the builder keeps it pending under its transaction id.
            let item = MediaUploadAcknowledgement.item(
                eventID: result.eventId,
                transactionID: result.localTxnId,
                isQueued: result.status == .queued,
                request: request,
                senderID: senderID
            )
            return .uploaded(item)
        } catch {
            return .failed(String(localized: "Media could not be uploaded."))
        }
    }

    private func coreSessionUserID() async -> String? {
        guard let snapshot = try? await SharedCoreSessionStatus.sessionSnapshot(core: host.core) else {
            return nil
        }
        return snapshot.userId
    }
}

/// A sparse push carries an event id and no room. Core finds the joined room
/// whose local event cache holds the event; the room screen then resolves
/// where in the room it lives (a thread reply opens its thread).
struct SharedCoreSparsePushRouteResolver: SparsePushRouteResolving {
    typealias Lookup = @Sendable (String) async throws -> TimelineEventLocationDto?
    typealias Pause = @Sendable (UInt64) async -> Void

    private let lookup: Lookup
    private let isReady: @Sendable () async -> Bool
    private let pause: Pause
    /// The tap can arrive before sync has stored the event: look a few times.
    private let attempts: Int
    private let retryDelayNanoseconds: UInt64

    init(host: SharedCoreProductHost, sessionReadiness: SignedInSessionReadinessServicing) {
        self.init(
            lookup: { eventID in
                try await SharedCoreTimeline.timelineEventLocation(core: host.core, eventId: eventID)
            },
            isReady: {
                guard case let .signedIn(session) = host.sessionStore.currentState else {
                    return false
                }
                return await sessionReadiness.waitUntilPrepared(for: session)
            }
        )
    }

    init(
        lookup: @escaping Lookup,
        isReady: @escaping @Sendable () async -> Bool = { true },
        pause: @escaping Pause = { try? await Task.sleep(nanoseconds: $0) },
        attempts: Int = 4,
        retryDelayNanoseconds: UInt64 = 1_000_000_000
    ) {
        self.lookup = lookup
        self.isReady = isReady
        self.pause = pause
        self.attempts = max(1, attempts)
        self.retryDelayNanoseconds = retryDelayNanoseconds
    }

    func resolveRoute(eventID: String) async -> AppRoute? {
        guard eventID.isEmpty == false, await isReady() else {
            return nil
        }
        for attempt in 0 ..< attempts {
            if attempt > 0 {
                await pause(retryDelayNanoseconds)
            }
            guard Task.isCancelled == false else {
                return nil
            }
            // A failed lookup (stores suspended, owner not attached) counts
            // as not found yet.
            if let location = (try? await lookup(eventID)) ?? nil,
               let route = Self.route(eventID: eventID, location: location) {
                return route
            }
        }
        return nil
    }

    static func route(eventID: String, location: TimelineEventLocationDto) -> AppRoute? {
        guard location.roomId.isEmpty == false else {
            return nil
        }
        return .room(id: location.roomId, eventID: eventID)
    }
}

final class SharedCorePusherService: MatrixPusherServicing {
    typealias OwnerBinder = (AuthenticatedSession) throws -> SharedCoreHttpPusherOwning

    private let gatewayURL: URL?
    private let appID: String
    private let logger: LoggingServicing
    private let ownerBinder: OwnerBinder

    var isGatewayConfigured: Bool {
        gatewayURL != nil
    }

    var configuredGatewayURL: URL? {
        gatewayURL
    }

    init(
        host: SharedCoreProductHost,
        appID: String = "com.whylandcreative.synara",
        gatewayURL: URL? = nil,
        logger: LoggingServicing = AppLogger(),
        ownerBinder: OwnerBinder? = nil
    ) {
        self.appID = appID
        self.gatewayURL = gatewayURL
        self.logger = logger
        self.ownerBinder = ownerBinder ?? { session in
            try SharedCoreHttpPusher.bind(
                core: host.core,
                userID: session.userID,
                deviceID: session.deviceID,
                homeserverURL: session.homeserverURL.absoluteString
            )
        }
    }

    func bindPusher(to session: AuthenticatedSession) throws -> MatrixPusherAccountServicing {
        let owner = try ownerBinder(session)
        return SharedCoreBoundPusherService(
            owner: owner,
            appID: appID,
            gatewayURL: gatewayURL,
            logger: logger
        )
    }
}

private final class SharedCoreBoundPusherService: MatrixPusherAccountServicing {
    private let owner: SharedCoreHttpPusherOwning
    private let appID: String
    private let gatewayURL: URL?
    private let logger: LoggingServicing

    init(
        owner: SharedCoreHttpPusherOwning,
        appID: String,
        gatewayURL: URL?,
        logger: LoggingServicing
    ) {
        self.owner = owner
        self.appID = appID
        self.gatewayURL = gatewayURL
        self.logger = logger
    }

    func registerPusher(pushKey: String) async throws -> String? {
        guard let gatewayURL else {
            logger.info("Push gateway URL is not configured; skipping pusher registration", category: .push)
            return nil
        }
        return try await SharedCoreHttpPusher.register(
            owner: owner,
            pushKey: pushKey,
            appId: appID,
            gatewayUrl: gatewayURL.absoluteString,
            appDisplayName: "Synara",
            lang: "en-US"
        ).editSuppressionDiagnosticId
    }

    func unregisterPusher(pushKey: String) async throws {
        _ = try await SharedCoreHttpPusher.delete(
            owner: owner,
            pushKey: pushKey,
            appId: appID
        )
    }

    func unregisterAllPushersForDevice(lastPushKey: String?) async throws {
        _ = try await SharedCoreHttpPusher.deleteForDevice(
            owner: owner,
            appId: appID,
            lastPushKey: lastPushKey
        )
    }
}

final class SharedCoreRoomReadMarkerService: RoomReadMarkerServicing {
    private let host: SharedCoreProductHost

    init(host: SharedCoreProductHost) {
        self.host = host
    }

    func fullyReadEventID(roomID: String) async -> String? {
        await withOpenLive(roomID: roomID) { opened in
            SharedCoreReadMarkers.acknowledgedEventID(
                ownReadEventID: opened.snapshot.unreadAnchorEventId ?? opened.snapshot.ownReadEventId,
                rowEventIDs: opened.snapshot.rows.map(\.eventId)
            )
        }
    }

    func markFullyRead(roomID: String, eventID: String) async -> Bool {
        guard MatrixServerEventIDPolicy.canAcknowledge(eventID) else {
            return false
        }
        return await withOpenLive(roomID: roomID) { opened in
            let readback = try? await SharedCoreTimelineReadState.timelineSetReadState(
                core: self.host.core,
                streamId: opened.streamId,
                action: .markRead,
                intent: .automaticVisibility,
                observedLiveTailEventId: eventID
            )
            return readback?.receiptSent == true
                && readback?.acknowledgedEventId == eventID
        } ?? false
    }

    func markRoomAsRead(roomID: String) async -> String? {
        return await withOpenLive(roomID: roomID) { opened in
            do {
                let readback = try await SharedCoreTimelineReadState.timelineSetReadState(
                    core: host.core,
                    streamId: opened.streamId,
                    action: .markRead,
                    intent: .explicitUser
                )
                return ExplicitRoomReadReceipt.acknowledgedEventID(
                    receiptSent: readback.receiptSent,
                    acknowledgedEventID: readback.acknowledgedEventId
                )
            } catch {
                return nil
            }
        }
    }

    private func withOpenLive<T>(
        roomID: String,
        body: (TimelineOpenDto) async -> T?
    ) async -> T? {
        let position = TimelineOpenPositionDto(
            kind: .liveBottom,
            atBottom: true,
            restoredAnchorEventId: nil,
            liveTailEventId: nil,
            updatedAtMs: nil,
            eventId: nil
        )
        guard let opened = try? await SharedCoreTimeline.timelineOpen(
            core: host.core,
            roomId: roomID,
            position: position
        ) else {
            return nil
        }
        let result = await body(opened)
        _ = try? await SharedCoreTimeline.timelineClose(core: host.core, streamId: opened.streamId)
        return result
    }
}


/// Device updates invalidate the entire session snapshot, so only one pending
/// wakeup is useful while a consumer awaits its authority readback.
enum SharedCoreSessionDeviceInvalidations {
    static func stream<Element>(_ updates: AsyncStream<Element>) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                for await _ in updates {
                    guard Task.isCancelled == false else { break }
                    continuation.yield(())
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
