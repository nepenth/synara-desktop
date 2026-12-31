import SwiftUI
import UIKit
import UserNotifications

@main
struct SynaraApp: App {
    @UIApplicationDelegateAdaptor(SynaraAppDelegate.self) private var appDelegate

    /// Process-wide so a notification action delivered to a background
    /// launch (no connected scene, so no `SynaraRootHost.onAppear`) can bind
    /// the delegate to the same services the UI later uses.
    static let sharedEnvironment: AppEnvironment = {
        PerformanceTrace.event("AppEnvironmentCreate")
        if ProcessInfo.processInfo.environment["SYNARA_UI_TESTS"] == "1" {
            return .uiTest()
        }
        return .live()
    }()

    private var environment: AppEnvironment { Self.sharedEnvironment }

    init() {
        PerformanceTrace.event("AppInit")
        let environment = ProcessInfo.processInfo.environment
        if environment["SYNARA_UI_TESTS"] == "1" || environment["SYNARA_DISABLE_ANIMATIONS"] == "1" {
            UIView.setAnimationsEnabled(false)
        }
    }

    var body: some Scene {
        WindowGroup {
            SynaraRootHost(environment: environment, appDelegate: appDelegate)
        }
    }
}

/// Structurally binds lifecycle authority before constructing RootShellView.
/// This removes any scheduler race between the shell's signed-in `.task` and
/// the app delegate's foreground/background gate.
private struct SynaraRootHost: View {
    let environment: AppEnvironment
    let appDelegate: SynaraAppDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var delegateBound = false
    @State private var shellReady = false

    var body: some View {
        Group {
            if shellReady {
                RootShellView(environment: environment)
            } else {
                Color.clear
            }
        }
        .onAppear {
            apply(phase: scenePhase)
        }
        .onChange(of: scenePhase) { phase in
            apply(phase: phase)
        }
    }

    private func apply(phase: ScenePhase) {
        // Bind services in every launch mode so push routing is available, but
        // do not construct RootShellView (and therefore its Matrix `.task`)
        // until both SwiftUI and UIKit say the process is foreground-active.
        appDelegate.updateScenePhase(phase)
        if delegateBound == false {
            appDelegate.bind(to: environment)
            delegateBound = true
        }
        if phase == .background {
            // A "What's New" card that was on screen counts as seen.
            WhatsNewPresentation.shared.sceneDidEnterBackground()
        }
        guard shellReady == false,
              phase == .active,
              UIApplication.shared.applicationState == .active
        else {
            return
        }
        PerformanceTrace.event("RootShellAppear")
        // Decided from the session restored at launch, before anyone can
        // sign in: a fresh install records its version without a card.
        WhatsNewPresentation.shared.evaluateAtLaunch(session: WhatsNewSessionState(environment.session))
        shellReady = true
    }
}

@MainActor
protocol SynaraBackgroundTaskManaging: AnyObject {
    func beginBackgroundTask(
        withName taskName: String?,
        expirationHandler handler: (@Sendable () -> Void)?
    ) -> UIBackgroundTaskIdentifier
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier)
}

extension UIApplication: SynaraBackgroundTaskManaging {}

/// One UIKit background-task assertion that is ended exactly once, from
/// either completion or the system expiration handler (both on main).
final class SynaraBackgroundAssertion: @unchecked Sendable {
    var identifier: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    func end(application: UIApplication) {
        guard identifier != .invalid else {
            return
        }
        let ending = identifier
        identifier = .invalid
        application.endBackgroundTask(ending)
    }
}

/// Approve once and Deny are background notification actions, so they finish
/// without foregrounding the app. Approve once asks for an iPhone unlock first
/// unless the user opted in to approving from the Lock Screen and Apple Watch;
/// either way the response arrives here in the background. Every other
/// response (body tap, Review, Approve always) still foregrounds the app.
enum SynaraBackgroundApprovalActionPolicy {
    static func runsInBackground(actionIdentifier: String) -> Bool {
        switch SynaraAgentApprovalNotificationActionID(rawValue: actionIdentifier) {
        case .approveOnce, .deny:
            return true
        case .review, .approveSession, .approveAlways, .none:
            return false
        }
    }
}

enum SynaraForegroundMatrixMutationPolicy {
    static func hasAuthority(
        lifecycleActive: Bool,
        applicationState: UIApplication.State
    ) -> Bool {
        lifecycleActive && applicationState == .active
    }

    static func allowsMutation(
        lifecycleActive: Bool,
        applicationState: UIApplication.State,
        syncStatus: MatrixSyncStatus
    ) -> Bool {
        guard hasAuthority(
            lifecycleActive: lifecycleActive,
            applicationState: applicationState
        ) else {
            return false
        }
        switch syncStatus {
        case .starting, .syncing, .connected, .reconnecting:
            return true
        case .stopped, .disconnected, .restoreFailed, .failed:
            return false
        }
    }
}

/// What a scene phase means for the Matrix stores. `.inactive` keeps the app
/// on screen and running, so it never quiesces; only background does.
enum SynaraScenePhasePolicy {
    enum Transition: Equatable {
        case foreground
        case inactive
        case background
    }

    static func transition(
        for phase: ScenePhase,
        applicationState: UIApplication.State
    ) -> Transition {
        // A SwiftUI scene sample cannot overrule process-level UIKit
        // background state during notification or restoration launches.
        if applicationState == .background {
            return .background
        }
        switch phase {
        case .active:
            return applicationState == .active ? .foreground : .inactive
        case .inactive:
            return .inactive
        case .background:
            return .background
        @unknown default:
            return .background
        }
    }
}

/// Owns the sole iOS suspension transition. Quiescence begins when the scene
/// enters the background, before UIKit can suspend the process. The
/// background assertion remains held until the native lifecycle transaction
/// has stopped SyncService, drained all in-flight store work, and released
/// every SQLite connection. Foreground activation serially reopens the stores
/// before restarting the same session owner.
@MainActor
final class SynaraBackgroundSyncCoordinator {
    private var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    private var pauseTask: Task<Void, Never>?
    private var needsForegroundResume = false
    private var isForeground = true

    var hasPendingPause: Bool {
        pauseTask != nil
    }

    func bind(
        application: SynaraBackgroundTaskManaging,
        matrix: MatrixClientServicing,
        foregroundActive: Bool
    ) {
        guard foregroundActive == false else {
            isForeground = true
            matrix.setForegroundActive(true)
            return
        }
        enterBackground(application: application, matrix: matrix)
    }

    func enterBackground(
        application: SynaraBackgroundTaskManaging,
        matrix: MatrixClientServicing
    ) {
        let wasForeground = isForeground
        isForeground = false
        needsForegroundResume = true
        matrix.setForegroundActive(false)

        // SwiftUI delivers `.inactive` before `.background`, and UIKit may
        // independently report the same transition. Once quiescence has
        // completed, later duplicate callbacks must not checkpoint closed
        // stores a second time.
        guard wasForeground || pauseTask != nil else {
            return
        }

        if backgroundTaskIdentifier == .invalid {
            backgroundTaskIdentifier = application.beginBackgroundTask(
                withName: "Quiesce Matrix stores before suspension"
            ) { [weak self, weak application] in
                Task { @MainActor [weak self, weak application] in
                    guard let self, let application else {
                        return
                    }
                    PerformanceTrace.event("BackgroundSyncAssertionExpired")
                    self.finishBackgroundTask(application: application)
                }
            }
        }

        guard pauseTask == nil else {
            return
        }
        PerformanceTrace.event("BackgroundSyncPauseBegin")

        pauseTask = Task { [weak self, weak application] in
            await matrix.pauseForBackground()
            guard let self, let application else {
                return
            }
            self.pauseTask = nil
            PerformanceTrace.event("BackgroundSyncPauseComplete")
            self.finishBackgroundTask(application: application)
        }
    }

    func enterForeground(
        matrix: MatrixClientServicing,
        session: AuthenticatedSession
    ) {
        isForeground = true
        matrix.setForegroundActive(true)
        guard needsForegroundResume else {
            return
        }
        needsForegroundResume = false
        let pendingPause = pauseTask
        Task { [weak self] in
            await pendingPause?.value
            guard let self, self.isForeground else {
                PerformanceTrace.event("ForegroundSyncResumeSuppressed")
                return
            }
            PerformanceTrace.event("ForegroundSyncResumeBegin")
            await matrix.resumeFromForeground(session: session)
        }
    }

    private func finishBackgroundTask(application: SynaraBackgroundTaskManaging) {
        guard backgroundTaskIdentifier != .invalid else {
            return
        }
        let identifier = backgroundTaskIdentifier
        backgroundTaskIdentifier = .invalid
        application.endBackgroundTask(identifier)
    }
}

/// Main-actor isolated: UIKit calls it on the main thread, but its async
/// notification-center callbacks used to run on whatever thread resumed
/// them and read and wrote `foregroundActive` and the pending response there.
@MainActor
final class SynaraAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private var push: PushServicing?
    private var matrix: MatrixClientServicing?
    private var session: AppSessionStore?
    private var roomList: RoomListServicing?
    private var later: LaterServicing?
    private var router: AppRouter?
    private var logger: LoggingServicing?
    private var agentApprovalDecisions: AgentApprovalDecisionServicing?
    private var pendingRoute: AppRoute?
    private var pendingNotificationPayload: [AnyHashable: Any]?
    private var pendingNotificationResponse: UNNotificationResponse?
    /// UIKit lifecycle callbacks can precede SwiftUI's `.onAppear`, where the
    /// shared environment is bound. Retain foreground authority independently
    /// so a callback is never lost merely because Matrix is not attached yet.
    private var foregroundActive = false
    private var isBound = false
    private let agentApprovalActionDedupe = SynaraAgentApprovalNotificationActionDedupeStore()
    private let backgroundSyncCoordinator = SynaraBackgroundSyncCoordinator()

    func bind(to environment: AppEnvironment) {
        // The scene host and a background notification action can both bind;
        // both use `SynaraApp.sharedEnvironment`, so the first bind wins.
        guard isBound == false else {
            return
        }
        isBound = true
        push = environment.push
        matrix = environment.matrix
        session = environment.session
        roomList = environment.roomList
        later = environment.later
        router = environment.router
        logger = environment.logger
        agentApprovalDecisions = environment.agentApprovalDecisions
        backgroundSyncCoordinator.bind(
            application: UIApplication.shared,
            matrix: environment.matrix,
            foregroundActive: foregroundActive
        )

        if let pendingRoute {
            routeToDestination(pendingRoute)
            self.pendingRoute = nil
        }

        if let pendingNotificationPayload {
            let payload = pendingNotificationPayload
            self.pendingNotificationPayload = nil
            Task { @MainActor in
                await self.resolveNotificationRoute(from: payload)
            }
        }
        drainPendingNotificationResponseIfReady()
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // iOS may deliver a cold-launch notification response before SwiftUI
        // appears. Install the delegate before launch completes; the existing
        // pending-response queue waits for service binding and foreground.
        UNUserNotificationCenter.current().delegate = self
        SynaraNotificationActionContract.registerCategories()

        if let remotePayload = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
            if let route = NotificationPushRouteParser.route(from: remotePayload) {
                routeToDestination(route)
            } else if NotificationPushRouteParser.sparseEventID(from: remotePayload) != nil {
                pendingNotificationPayload = remotePayload
            } else {
                routeToFallback()
            }
        }

        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        push?.handleDeviceToken(deviceToken)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError _: Error
    ) {
        push?.handleRegistrationFailure()
        logger?.error("APNs registration failed", category: .push)
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        SynaraNotificationDiagnostics.record(.backgroundReceived, runID: UUID())
        logNotificationPayloadShape(userInfo, context: "background")
        Task {
            let result = await handleBackgroundRemoteNotification(userInfo)
            completionHandler(result)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if foregroundActive == false,
           SynaraBackgroundApprovalActionPolicy.runsInBackground(actionIdentifier: response.actionIdentifier) {
            // Approve once / Deny from the lock screen or a mirrored Apple
            // Watch alert. iOS does not foreground the app for these, so the
            // decision must complete here before this callback returns.
            if isBound == false {
                bind(to: SynaraApp.sharedEnvironment)
            }
            await handleBackgroundAgentApprovalAction(response)
            return
        }
        guard push != nil, foregroundActive else {
            pendingNotificationResponse = response
            return
        }

        await handleNotificationResponse(response)
    }

    private func handleNotificationResponse(_ response: UNNotificationResponse) async {
        guard let push else {
            pendingNotificationResponse = response
            return
        }
        let userInfo = response.notification.request.content.userInfo
        SynaraNotificationDiagnostics.record(.responseReceived, runID: UUID())
        logNotificationPayloadShape(userInfo, context: "response")
        if SynaraAgentApprovalNotificationActionID(rawValue: response.actionIdentifier) != nil {
            await handleAgentApprovalNotificationAction(
                actionIdentifier: response.actionIdentifier,
                userInfo: userInfo
            )
            return
        }

        // The payload badge is the gateway's per-message count; routing
        // applies the app's own summary instead.
        if let route = await push.resolveRoute(from: userInfo) {
            routeToDestination(route)
        } else {
            routeToFallback()
        }
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        updateForegroundActive(true)
        Task { @MainActor in
            await applyCurrentAppIconBadge()
        }
    }

    func applicationWillResignActive(_ application: UIApplication) {
        resignForegroundActive()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        updateForegroundActive(false)
    }

    /// SwiftUI is the authoritative lifecycle source for the window scene.
    /// UIApplicationDelegate callbacks remain as a redundant early signal,
    /// while this bridge closes pre-bind and scene-only delivery gaps.
    func updateScenePhase(_ phase: ScenePhase) {
        switch SynaraScenePhasePolicy.transition(
            for: phase,
            applicationState: UIApplication.shared.applicationState
        ) {
        case .foreground:
            updateForegroundActive(true)
        case .inactive:
            resignForegroundActive()
        case .background:
            updateForegroundActive(false)
        }
    }

    /// Inactive is still on screen and running: Control Center, Notification
    /// Center, a system alert, the app-switcher peek, a permission prompt.
    /// The app stops acting on notification responses and approvals, but the
    /// stores stay open. Only background quiesces them, under the background
    /// assertion and before UIKit can suspend the process; while running, the
    /// NSE shares the stores through the same cross-process lock it uses when
    /// the app is active.
    private func resignForegroundActive() {
        foregroundActive = false
        PerformanceTrace.event("SceneInactive")
    }

    private func updateForegroundActive(_ active: Bool) {
        foregroundActive = active
        guard let matrix else {
            return
        }
        if active,
           let session,
           case .signedIn(let authenticatedSession) = session.currentState {
            PerformanceTrace.event("SceneActive")
            backgroundSyncCoordinator.enterForeground(
                matrix: matrix,
                session: authenticatedSession
            )
            drainPendingNotificationResponseIfReady()
            return
        }

        guard active == false else {
            matrix.setForegroundActive(true)
            drainPendingNotificationResponseIfReady()
            return
        }
        PerformanceTrace.event("SceneBackground")
        // Leave the icon and the extension's stored count in the app's unit.
        Task { @MainActor in
            await applyCurrentAppIconBadge()
        }
        // The coordinator takes the background assertion before it stops sync,
        // so an in-flight event-cache transaction finishes before UIKit can
        // suspend. It is idempotent across duplicate SwiftUI and
        // UIApplication lifecycle delivery.
        backgroundSyncCoordinator.enterBackground(
            application: UIApplication.shared,
            matrix: matrix
        )
    }

    private func drainPendingNotificationResponseIfReady() {
        guard foregroundActive, push != nil, let pendingNotificationResponse else {
            return
        }
        self.pendingNotificationResponse = nil
        Task { await self.handleNotificationResponse(pendingNotificationResponse) }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        SynaraNotificationDiagnostics.record(.foregroundReceived, runID: UUID())
        logNotificationPayloadShape(notification.request.content.userInfo, context: "foreground")

        if let target = SynaraForegroundNotificationPolicy.target(from: notification.request.content.userInfo) {
            let owner = await MainActor.run { () -> (MatrixClientServicing, AuthenticatedSession, Int)? in
                guard foregroundActive, UIApplication.shared.applicationState == .active,
                      let matrix, let session, case .signedIn(let signedIn) = session.currentState else { return nil }
                return (matrix, signedIn, session.sessionEpoch)
            }
            if let (ownerMatrix, signedIn, epoch) = owner {
                let allowed = await ownerMatrix.agentNotificationEventAllowed(
                    roomID: target.roomID, eventID: target.eventID, session: signedIn
                )
                let suppress = await MainActor.run {
                    SynaraForegroundNotificationPolicy.shouldSuppress(
                        eventAllowed: allowed,
                        foregroundActive: foregroundActive && UIApplication.shared.applicationState == .active,
                        sameSession: matrix === ownerMatrix && session?.currentState == .signedIn(signedIn),
                        initialAccountEpoch: epoch,
                        currentAccountEpoch: session?.sessionEpoch ?? -1
                    )
                }
                if suppress { return [] }
            }
        }

        // No `.badge`: while the app runs it owns the icon, and room-list
        // updates apply its count. The payload badge counts messages.
        return [.banner, .sound, .list]
    }

    private func handleBackgroundRemoteNotification(_ userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        let payloadBadge = push?.parseBadgeCount(from: userInfo) ?? AppIconBadge.parseBadgeCount(from: userInfo)
        if payloadBadge == 0 {
            await MainActor.run {
                AppIconBadge.applyBackgroundPayloadBadge(payloadBadge, push: push)
            }
            logger?.info("Background push cleared badge", category: .push)
        }

        guard let matrix, let session, case .signedIn(let authenticatedSession) = session.currentState else {
            return payloadBadge == 0 ? .newData : .noData
        }

        if await matrix.syncForBackgroundNotification(session: authenticatedSession) {
            logger?.info("Background push sync completed", category: .push)
            return .newData
        }

        return payloadBadge == 0 ? .newData : .noData
    }

    private func logNotificationPayloadShape(_ userInfo: [AnyHashable: Any], context: String) {
        let shape = NotificationPushRouteParser.alertShape(from: userInfo)
        logger?.info("Remote notification payload shape (\(context)): \(shape.logSummary)", category: .push)
    }

    private func resolveNotificationRoute(from payload: [AnyHashable: Any]) async {
        if let route = await push?.resolveRoute(from: payload)
            ?? NotificationPushRouteParser.route(from: payload) {
            routeToDestination(route)
        } else {
            routeToFallback()
        }
    }

    private func handleAgentApprovalNotificationAction(
        actionIdentifier: String,
        userInfo: [AnyHashable: Any]
    ) async {
        let plan = SynaraNotificationActionContract.planAgentApprovalNotificationAction(
            actionIdentifier: actionIdentifier,
            userInfo: userInfo
        )

        switch plan {
        case .ignore(let reason):
            logger?.info("Agent approval notification action ignored: \(reason)", category: .push)
            await resolveNotificationRoute(from: userInfo)
        case .openRoom(let roomID, let eventID, let reason):
            // Approve-always (and other open-only dispositions) require in-app confirmation.
            logger?.info("Agent approval notification action opening room: \(reason)", category: .push)
            routeToDestination(.room(id: roomID, eventID: eventID))
        case .submitDecision(let request):
            let dedupeKey = SynaraAgentApprovalNotificationActionDedupeStore.key(
                roomID: request.roomID,
                eventID: request.sourceEventID,
                actionIdentifier: actionIdentifier
            )
            guard agentApprovalActionDedupe.contains(dedupeKey) == false else {
                logger?.info("Agent approval notification action ignored: already-acted", category: .push)
                routeToDestination(.room(id: request.roomID, eventID: request.sourceEventID))
                return
            }

            // A foreground notification action may cold-launch the process,
            // and its delegate callback can beat asynchronous store resume.
            // Join the serialized lifecycle chain before touching Matrix.
            guard await prepareForegroundApprovalSessionIfNeeded() else {
                logger?.error("Agent approval notification action failed: signed-in Matrix owner unavailable", category: .push)
                await resolveNotificationRoute(from: userInfo)
                return
            }

            guard let agentApprovalDecisions else {
                routeToDestination(.room(id: request.roomID, eventID: request.sourceEventID))
                return
            }

            agentApprovalActionDedupe.insert(dedupeKey)
            do {
                _ = try await agentApprovalDecisions.submitDecision(request)
                await MainActor.run {
                    push?.removeDeliveredNotifications(forEventIDs: [request.sourceEventID])
                }
            } catch {
                agentApprovalActionDedupe.remove(dedupeKey)
                logger?.error("Agent approval notification action failed: \(error.localizedDescription)", category: .push)
                await resolveNotificationRoute(from: userInfo)
            }
        }
    }

    /// Sends one approval decision without foregrounding the app. Matrix
    /// stores are opened in a single serialized transaction under a UIKit
    /// background-task assertion and closed again before suspension. Failures
    /// post a local notice so a Watch user learns the decision was not sent.
    private func handleBackgroundAgentApprovalAction(_ response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        let actionIdentifier = response.actionIdentifier
        SynaraNotificationDiagnostics.record(.responseReceived, runID: UUID())
        let plan = SynaraNotificationActionContract.planAgentApprovalNotificationAction(
            actionIdentifier: actionIdentifier,
            userInfo: userInfo
        )
        guard case .submitDecision(let request) = plan else {
            logger?.info("Background agent approval action not submitted", category: .push)
            await postAgentApprovalNotSentNotice(userInfo: userInfo)
            return
        }
        let dedupeKey = SynaraAgentApprovalNotificationActionDedupeStore.key(
            roomID: request.roomID,
            eventID: request.sourceEventID,
            actionIdentifier: actionIdentifier
        )
        guard agentApprovalActionDedupe.contains(dedupeKey) == false else {
            logger?.info("Background agent approval action ignored: already-acted", category: .push)
            return
        }
        guard let matrix,
              let agentApprovalDecisions,
              let session,
              case let .signedIn(authenticatedSession) = session.currentState
        else {
            logger?.error("Background agent approval action failed: no signed-in session", category: .push)
            await postAgentApprovalNotSentNotice(userInfo: userInfo)
            return
        }

        let application = UIApplication.shared
        let assertion = SynaraBackgroundAssertion()
        await MainActor.run {
            assertion.identifier = application.beginBackgroundTask(
                withName: "Send agent approval decision"
            ) {
                // Ending on expiry avoids a watchdog termination; the
                // transaction's own pause still runs if time remains.
                PerformanceTrace.event("AgentApprovalBackgroundAssertionExpired")
                MainActor.assumeIsolated {
                    assertion.end(application: application)
                }
            }
        }
        defer {
            Task { @MainActor in assertion.end(application: application) }
        }

        agentApprovalActionDedupe.insert(dedupeKey)
        let logger = logger
        let sent = await matrix.performBackgroundMutation(session: authenticatedSession) {
            do {
                _ = try await agentApprovalDecisions.submitDecision(request)
                return true
            } catch {
                logger?.error(
                    "Background agent approval decision failed: \(error.localizedDescription)",
                    category: .push
                )
                return false
            }
        }
        if sent {
            await MainActor.run {
                push?.removeDeliveredNotifications(forEventIDs: [request.sourceEventID])
            }
            logger?.info("Background agent approval decision sent", category: .push)
        } else {
            agentApprovalActionDedupe.remove(dedupeKey)
            await postAgentApprovalNotSentNotice(userInfo: userInfo)
        }
    }

    private func postAgentApprovalNotSentNotice(userInfo: [AnyHashable: Any]) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Approval not sent")
        content.body = String(localized: "Open Synara to review the command. It may have expired.")
        content.sound = .default
        if let target = SynaraForegroundNotificationPolicy.target(from: userInfo) {
            content.userInfo = ["room_id": target.roomID, "event_id": target.eventID]
        }
        let request = UNNotificationRequest(
            identifier: "\(AppIconBadge.localApprovalNotSentIdentifierPrefix)\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func prepareForegroundApprovalSessionIfNeeded() async -> Bool {
        let applicationState = UIApplication.shared.applicationState
        guard SynaraForegroundMatrixMutationPolicy.hasAuthority(
            lifecycleActive: foregroundActive,
            applicationState: applicationState
        ),
              let matrix,
              let session,
              case let .signedIn(authenticatedSession) = session.currentState
        else {
            return false
        }

        await matrix.resumeFromForeground(session: authenticatedSession)
        return SynaraForegroundMatrixMutationPolicy.allowsMutation(
            lifecycleActive: foregroundActive,
            applicationState: UIApplication.shared.applicationState,
            syncStatus: matrix.syncStatus
        )
    }

    private func routeToDestination(_ route: AppRoute) {
        guard let router else {
            pendingRoute = route
            return
        }

        Task { @MainActor in
            router.route(to: route)
            await applyCurrentAppIconBadge()
        }
    }

    private func routeToFallback() {
        guard let router else {
            pendingRoute = .activity
            return
        }

        Task { @MainActor in
            router.routeToNotificationFallback()
            await applyCurrentAppIconBadge()
        }
    }

    func applyCurrentAppIconBadge() async {
        guard let push, let roomList, let later else {
            return
        }
        await AppIconBadge.applyCurrentSummary(
            roomList: roomList,
            later: later,
            push: push
        )
    }
}

private extension AppEnvironment {
    static func uiTest() -> AppEnvironment {
        let processEnvironment = ProcessInfo.processInfo.environment
        let shouldStartSignedIn = processEnvironment["SYNARA_UI_TEST_SIGNED_IN"] == "1"
            || processEnvironment["SYNARA_UI_TEST_ROOM_ID"] != nil

        guard shouldStartSignedIn else {
            return .mock()
        }

        let router = AppRouter()
        let session = AppSessionStore(
            currentState: .signedIn(
                AuthenticatedSession(
                    userID: "@alice:matrix.org",
                    deviceID: "UITEST",
                    homeserverURL: URL(string: "https://matrix.org")!,
                    accessToken: "ui-test-token"
                )
            )
        )

        let inviteTransitionService: MockInviteTransitionService?
        if processEnvironment["SYNARA_UI_TEST_INVITE"] == "1" {
            inviteTransitionService = MockInviteTransitionService()
        } else {
            inviteTransitionService = nil
        }

        if let roomID = processEnvironment["SYNARA_UI_TEST_ROOM_ID"] {
            let title = processEnvironment["SYNARA_UI_TEST_ROOM_TITLE"]
            router.route(to: .room(id: roomID, title: title))
        } else if processEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] == "settings" {
            router.selectedTab = .settings
        } else if processEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] == "later" {
            router.selectedTab = .later
        } else if ["activity", "notifications"].contains(processEnvironment["SYNARA_UI_TEST_SELECTED_TAB"]) {
            router.selectedTab = .activity
        }

        let timeline: TimelineServicing
        if processEnvironment["SYNARA_UI_TEST_AGENT_CARD"] == "1" {
            timeline = MockTimelineService(events: uiTestAgentCardEvents())
        } else if processEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_PROMPT"] == "decided" {
            timeline = MockTimelineService(items: uiTestDecidedAgentApprovalPromptItems())
        } else if processEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_PROMPT"] == "1" {
            timeline = MockTimelineService(events: uiTestAgentApprovalPromptEvents())
        } else if processEnvironment["SYNARA_UI_TEST_AGENT_QUESTION"] == "1" {
            timeline = MockTimelineService(items: uiTestAgentQuestionItems())
        } else if processEnvironment["SYNARA_UI_TEST_LINK_PREVIEW"] == "1" {
            timeline = MockTimelineService(events: uiTestLinkPreviewEvents())
        } else if processEnvironment["SYNARA_UI_TEST_TIMESTAMP_GESTURE"] == "1" {
            timeline = MockTimelineService(events: uiTestTimestampGestureEvents())
        } else if processEnvironment["SYNARA_UI_TEST_ENCRYPTED_TIMELINE"] == "1" {
            timeline = MockTimelineService(items: uiTestEncryptedTimelineItems())
        } else if processEnvironment["SYNARA_UI_TEST_LARGE_TIMELINE"] == "1" {
            let count = processEnvironment["SYNARA_UI_TEST_LARGE_TIMELINE_COUNT"]
                .flatMap(Int.init) ?? 10_000
            switch processEnvironment["SYNARA_UI_TEST_VIEWPORT_SCENARIO"] {
            case "busy-composer":
                let service = MockTimelineService(
                    items: TimelineFixtures.largeTimeline(indices: 0..<300, usesFormattedHTML: true)
                )
                service.updateIntervalNanoseconds = 25_000_000
                service.updateOutcomes = (300..<360).map { newestIndex in
                    .loaded(
                        TimelineFixtures.largeTimeline(
                            indices: (newestIndex - 299)..<(newestIndex + 1),
                            usesFormattedHTML: true
                        )
                    )
                }
                timeline = service
            case "height-change":
                let service = MockTimelineService(items: TimelineFixtures.largeTimeline(indices: 100..<140))
                service.updateDelayNanoseconds = 5_000_000_000
                service.updateOutcomes = [
                    .loaded(
                        TimelineFixtures.largeTimeline(
                            indices: 100..<140,
                            expandedMessageIndex: 137,
                            expandedLineCount: 180
                        )
                    )
                ]
                timeline = service
            case "prepend":
                let service = MockTimelineService(items: TimelineFixtures.largeTimeline(indices: 100..<140))
                service.updateDelayNanoseconds = 5_000_000_000
                service.updateOutcomes = [.loaded(TimelineFixtures.largeTimeline(indices: 50..<140))]
                timeline = service
            default:
                timeline = MockTimelineService(items: TimelineFixtures.largeTimeline(count: count))
            }
        } else {
            timeline = MockTimelineService()
        }

        // Room folders over the small fixture. `..._ROOM_FOLDERS_ERROR` (a
        // Core error id without its prefix) fails every create and rename.
        let folderStore: MockRoomFolderStore? = processEnvironment["SYNARA_UI_TEST_ROOM_FOLDERS"] == "1"
            ? MockRoomFolderStore.uiTestFixture(
                nameFailureCode: processEnvironment["SYNARA_UI_TEST_ROOM_FOLDERS_ERROR"].map { "v-room-folders.\($0)" },
                readOnly: processEnvironment["SYNARA_UI_TEST_ROOM_FOLDERS_READ_ONLY"] == "1"
            )
            : nil
        let roomList = folderStore != nil
            ? MockRoomListService(folderStore: folderStore)
            : processEnvironment["SYNARA_UI_TEST_FAVORITES"] == "1"
            ? MockRoomListService(state: .loaded([
                RoomSummary(id: "!project:matrix.org", name: "Product", lastMessagePreview: "Fixture message",
                    unreadCount: 1, hasHighlight: false, kind: .room, membership: .joined,
                    lastActivityAt: Date(), isFavorite: true)
            ]))
            : processEnvironment["SYNARA_UI_TEST_LARGE_ROOMS"] == "1"
            ? MockRoomListService(state: .loaded(RoomListFixtures.large()))
            : processEnvironment["SYNARA_UI_TEST_REVIEW_ROOMS"] == "1"
            ? MockRoomListService(state: .loaded(RoomListFixtures.review()))
            : MockRoomListService()
        let later = processEnvironment["SYNARA_UI_TEST_LATER_ITEMS"] == "1"
            ? MockLaterService(items: uiTestLaterItems())
            : MockLaterService()
        let roomNotes = processEnvironment["SYNARA_UI_TEST_ROOM_NOTES"] == "1"
            ? MockRoomNotesService(items: uiTestRoomNotesItems())
            : MockRoomNotesService()
        let approvalError: SynaraAgentApprovalError? = processEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_ERROR"] == "failed"
            ? .failed
            : nil
        let approvalDecisionOutcome: SynaraAgentApprovalPromptDecisionOutcome =
            processEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_DECISION_OUTCOME"] == "already-decided"
                ? .alreadyDecided
                : .applied
        let agentApprovals = MockAgentApprovalService(error: approvalError)
        let agentApprovalDecisions = MockAgentApprovalDecisionService(
            error: approvalError,
            outcome: approvalDecisionOutcome
        )
        let readMarkers = MockRoomReadMarkerService(eventID: processEnvironment["SYNARA_UI_TEST_READ_MARKER_EVENT_ID"])
        let crypto: CryptoStatusServicing = processEnvironment["SYNARA_UI_TEST_VERIFICATION"] != nil
            ? VerificationUITestService(
                verified: processEnvironment["SYNARA_UI_TEST_VERIFICATION"] == "verified",
                verificationDetail: processEnvironment["SYNARA_UI_TEST_VERIFICATION"] == "stale_signature"
                    ? .staleSignature : .none
            )
            : processEnvironment["SYNARA_UI_TEST_CRYPTO_VERIFICATION_ONLY"] == "1"
            ? MockCryptoStatusService(
                roomCryptoStatus: RoomCryptoStatus(encryption: .encrypted, verification: .unverified,
                    recovery: .enabled, backup: .enabled, unableToDecryptCount: 0)
            )
            : processEnvironment["SYNARA_UI_TEST_ENCRYPTED_TIMELINE"] == "1"
            ? MockCryptoStatusService(
                roomCryptoStatus: RoomCryptoStatus(
                    encryption: .encrypted,
                    verification: .unverified,
                    recovery: .incomplete,
                    backup: .unavailable,
                    unableToDecryptCount: 1
                ),
                sessionCryptoStatus: SessionCryptoStatus(
                    verification: .unverified,
                    recovery: .incomplete,
                    backup: .unavailable,
                    hasDevicesToVerifyAgainst: true,
                    isLastDevice: false,
                    unableToDecryptCount: 1
                )
            )
            : processEnvironment["SYNARA_UI_TEST_VERIFY_DEVICE_PROMPT"] == "1"
            ? MockCryptoStatusService(
                sessionCryptoStatus: SessionCryptoStatus(
                    verification: .unverified,
                    recovery: .incomplete,
                    backup: .unavailable,
                    hasDevicesToVerifyAgainst: true,
                    isLastDevice: false,
                    unableToDecryptCount: 0,
                    crossSigning: .needsVerification
                ),
                verifyDevicePrompt: true
            )
            : MockCryptoStatusService()

        if let inviteTransitionService {
            return .mock(
                router: router,
                session: session,
                roomList: inviteTransitionService,
                roomMembership: inviteTransitionService,
                timeline: timeline,
                later: later,
                roomNotes: roomNotes,
                agentApprovals: agentApprovals,
                agentApprovalDecisions: agentApprovalDecisions,
                readMarkers: readMarkers,
                crypto: crypto
            )
        }

        let matrix = MockMatrixClientService()
        if processEnvironment["SYNARA_UI_TEST_REVIEW_ROOMS"] == "1" {
            matrix.presenceByUserID = RoomListFixtures.reviewPresence()
        }
        switch processEnvironment["SYNARA_UI_TEST_CONNECTION_STATUS"] {
        case "restoreFailed":
            matrix.statusAfterStart = .restoreFailed
        case "disconnected":
            matrix.statusAfterStart = .disconnected
        default:
            break
        }

        return .mock(
            router: router,
            session: session,
            matrix: matrix,
            roomList: roomList,
            timeline: timeline,
            later: later,
            roomNotes: roomNotes,
            agentApprovals: agentApprovals,
            agentApprovalDecisions: agentApprovalDecisions,
            readMarkers: readMarkers,
            mediaUploader: MockMediaUploadService(shouldFail: processEnvironment["SYNARA_UI_TEST_UPLOAD_FAIL"] == "1"),
            linkPreviews: processEnvironment["SYNARA_UI_TEST_LINK_PREVIEW"] == "1"
                ? MockLinkPreviewService(previews: uiTestLinkPreviews())
                : MockLinkPreviewService(),
            crypto: crypto,
            settings: uiTestSettings(processEnvironment),
            composerCommands: processEnvironment["SYNARA_UI_TEST_COMPOSER_COMMANDS"] == "1"
                ? MockComposerCommandService.uiTestFixture()
                : MockComposerCommandService(),
            roomFolders: MockRoomFoldersService(store: folderStore ?? MockRoomFolderStore()),
            roomShared: MockRoomSharedService.uiTestFixture()
        )
    }

    static func uiTestSettings(_ processEnvironment: [String: String]) -> SettingsStoring {
        let settings = InMemorySettingsStore()
        if let threadDisplay = processEnvironment["SYNARA_UI_TEST_THREAD_DISPLAY"] {
            settings.setString(threadDisplay, for: ThreadDisplayMode.settingsKey)
        }
        return settings
    }

    static func uiTestLaterItems() -> [SynaraLaterListItem] {
        [
            SynaraLaterListItem(
                id: "saved-active",
                roomID: "!project:matrix.org",
                eventID: "$text:!project:matrix.org",
                kind: .saved,
                dueTs: nil,
                completedAt: nil,
                createdAt: 1_770_000_000_000,
                isCompleted: false
            ),
            SynaraLaterListItem(
                id: "reminder-missing-destination",
                roomID: "",
                eventID: "",
                kind: .reminder,
                dueTs: 1_700_000_000_000,
                completedAt: nil,
                createdAt: 1_769_999_000_000,
                isCompleted: false
            ),
            SynaraLaterListItem(
                id: "saved-completed",
                roomID: "!project:matrix.org",
                eventID: "$done",
                kind: .saved,
                dueTs: nil,
                completedAt: 1_770_000_100_000,
                createdAt: 1_769_998_000_000,
                isCompleted: true
            )
        ]
    }

    static func uiTestTimestampGestureEvents() -> [RawTimelineEvent] {
        // Older history, so the room is taller than the screen and a drag
        // has something to scroll even with compact flat rows.
        let earlier: [RawTimelineEvent] = (0 ..< 12).map { (index: Int) -> RawTimelineEvent in
            let sender: String = index % 2 == 0 ? "@ravi:matrix.org" : "@mina:matrix.org"
            let offset = TimeInterval(index * 120 - 3600)
            return RawTimelineEvent(
                eventID: "$gesture-earlier-\(index):!project:matrix.org",
                senderID: sender,
                timestamp: TimelineFixtures.baseDate.addingTimeInterval(offset),
                type: "m.room.message",
                body: "Earlier planning note \(index + 1) about the permissions rollout.",
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil
            )
        }
        return earlier + TimelineFixtures.commonEvents() + [
            RawTimelineEvent(
                eventID: "$gesture-b:!project:matrix.org",
                senderID: "@alex:matrix.org",
                timestamp: TimelineFixtures.baseDate.addingTimeInterval(370),
                type: "m.room.message",
                body: "Second grouped message for timestamp gesture regression.",
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil
            )
        ]
    }

    /// One message whose link has a preview, and one whose second link has
    /// one too but gets no card, because only a message's first link does.
    static func uiTestLinkPreviewEvents() -> [RawTimelineEvent] {
        TimelineFixtures.commonEvents() + [
            RawTimelineEvent(
                eventID: "$link-preview:!project:matrix.org",
                senderID: "@alex:matrix.org",
                timestamp: TimelineFixtures.baseDate.addingTimeInterval(370),
                type: "m.room.message",
                body: "Release notes are up: https://example.org/releases/2-7",
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil
            ),
            RawTimelineEvent(
                eventID: "$link-preview-second:!project:matrix.org",
                senderID: "@sam:matrix.org",
                timestamp: TimelineFixtures.baseDate.addingTimeInterval(400),
                type: "m.room.message",
                body: "Compare https://example.org/notes with https://example.org/releases/2-7",
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil
            ),
        ]
    }

    static func uiTestLinkPreviews() -> [URL: LinkPreviewContent] {
        guard let url = URL(string: "https://example.org/releases/2-7") else {
            return [:]
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
        }
        return [
            url: LinkPreviewContent(
                url: url,
                title: "Synara 2.7: calmer look, reaction senders and Windows fixes",
                description: "What changed in this release for desktop and iOS, and how to update.",
                siteName: "Example",
                imageData: image
            ),
        ]
    }

    static func uiTestRoomNotesItems() -> [SynaraRoomNoteItem] {
        let base = Date(timeIntervalSince1970: 1_770_000_000)
        return [
            SynaraRoomNoteItem(
                id: "todo-active",
                kind: .todo,
                roomID: "!project:matrix.org",
                createdAt: base,
                updatedAt: base.addingTimeInterval(60),
                body: "Review the launch checklist",
                completedAt: nil,
                order: 1_770_000_060_000,
                eventID: nil,
                eventTimestamp: nil,
                senderID: nil
            ),
            SynaraRoomNoteItem(
                id: "note-private",
                kind: .note,
                roomID: "!project:matrix.org",
                createdAt: base,
                updatedAt: base,
                body: "Discuss the migration privately",
                completedAt: nil,
                order: 1_770_000_000_000,
                eventID: nil,
                eventTimestamp: nil,
                senderID: nil
            ),
            SynaraRoomNoteItem(
                id: "note-follow-up",
                kind: .note,
                roomID: "!project:matrix.org",
                createdAt: base.addingTimeInterval(-120),
                updatedAt: base.addingTimeInterval(-120),
                body: "Capture the private follow-up",
                completedAt: nil,
                order: 1_769_999_880_000,
                eventID: nil,
                eventTimestamp: nil,
                senderID: nil
            ),
            SynaraRoomNoteItem(
                id: "message-anchor",
                kind: .message,
                roomID: "!project:matrix.org",
                createdAt: base,
                updatedAt: base.addingTimeInterval(-60),
                body: "Here's the latest spec for the new permissions model.",
                completedAt: nil,
                order: nil,
                eventID: "$text:!project:matrix.org",
                eventTimestamp: base,
                senderID: "@alice:matrix.org"
            )
        ]
    }

    static func uiTestEncryptedTimelineItems() -> [TimelineItem] {
        [
            TimelineItem(
                id: "$decrypted:matrix.org",
                eventID: "$decrypted:matrix.org",
                senderID: "@alice:matrix.org",
                timestamp: TimelineFixtures.baseDate,
                kind: .text("Decrypted encrypted-room message"),
                replyToEventID: nil,
                isEdited: false,
                reactions: [:],
                isEncrypted: true
            ),
            TimelineItem(
                id: "$utd:matrix.org",
                eventID: "$utd:matrix.org",
                senderID: "@bob:matrix.org",
                timestamp: TimelineFixtures.baseDate.addingTimeInterval(30),
                kind: .encryptedPlaceholder,
                replyToEventID: nil,
                isEdited: false,
                reactions: [:],
                isEncrypted: true
            )
        ]
    }

    static func uiTestAgentCardEvents() -> [RawTimelineEvent] {
        [
            RawTimelineEvent(
                eventID: "$agent-ui",
                senderID: "@agent:matrix.org",
                timestamp: Date(timeIntervalSince1970: 1_770_000_000),
                type: "in.synara.agent",
                body: nil,
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil,
                agentCard: try? uiTestAgentCard()
            )
        ]
    }

    static func uiTestAgentApprovalPromptEvents() -> [RawTimelineEvent] {
        [
            RawTimelineEvent(
                eventID: "$agent-approval-prompt",
                senderID: "@agent:matrix.example.com",
                timestamp: Date(),
                type: "m.room.message",
                body: uiTestAgentApprovalPromptBody(),
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil,
                isAgentApproval: true
            )
        ]
    }

    /// Hermes question cards (single and multiple choice), for UI tests and review.
    static func uiTestAgentQuestionItems() -> [TimelineItem] {
        let cards: [(String, String, [String], Bool)] = [
            ("$agent-question-single", "Which colour should the cover use?", ["Red", "Blue", "Green"], false),
            ("$agent-question-multi", "Which formats should I export?", ["PDF", "EPUB", "Print"], true),
        ]
        let mention = TimelineMapper.map(
            RawTimelineEvent(
                eventID: "$mention-message",
                senderID: "@agent:matrix.example.com",
                timestamp: Date(timeIntervalSince1970: 1_770_000_000),
                type: "m.room.message",
                body: "Ada: the cover is ready",
                formattedBody: #"<a href="https://matrix.to/#/@ada:matrix.example.com">Ada</a>: the cover is ready"#,
                replyToEventID: nil,
                isEdited: false,
                mediaURL: nil
            )
        )
        return [mention] + cards.enumerated().map { offset, card in
            var item = TimelineMapper.map(
                RawTimelineEvent(
                    eventID: card.0,
                    senderID: "@agent:matrix.example.com",
                    timestamp: Date(timeIntervalSince1970: 1_770_000_120 + Double(offset * 60)),
                    type: "m.room.message",
                    body: "❓ \(card.1)",
                    replyToEventID: nil,
                    isEdited: false,
                    mediaURL: nil
                )
            )
            item.agentQuestion = SynaraAgentQuestion(
                source: .structured,
                clarifyID: "fixture-\(offset)",
                question: card.1,
                choices: card.2.enumerated().map { index, label in
                    SynaraAgentQuestion.Choice(index: UInt32(index + 1), label: label, recommended: index == 0)
                },
                multiSelect: card.3,
                allowOther: true,
                allowSkip: true,
                requesterUserID: nil,
                expiresAt: nil,
                state: .pending,
                answer: nil,
                canAnswer: true,
                ownAnswer: nil
            )
            return item
        }
    }

    /// The same prompt after you approved it once, for visual review.
    static func uiTestDecidedAgentApprovalPromptItems() -> [TimelineItem] {
        uiTestAgentApprovalPromptEvents().map { event in
            var item = TimelineMapper.map(event)
            item.agentApprovalDecision = SynaraAgentApprovalCardDecision(
                coreDecision: "approve_once",
                decidedAtMilliseconds: 1_770_000_300_000
            )
            return item
        }
    }

    static func uiTestAgentApprovalPromptBody() -> String {
        """
        ⚠️ Dangerous command requires approval

        Code

        Copy
        set -euo pipefail
        curl -fsS http://browser-control.example.com:9377/openapi.json -o /tmp/browser_openapi.json

        Reason: Security scan - [HIGH] Plain HTTP URL in execution context.

        Reply !approve to execute, !approve session to approve this pattern for the session, !approve always to approve permanently, or !deny to cancel.

        You can also react to this prompt:
        ✅ = approve once
        ♾️ = approve always
        ❌ = deny
        """
    }

    static func uiTestAgentCard() throws -> SynaraAgentCard {
        let actions = [
            try? SynaraAgentCardAction(
                id: "approve-deploy",
                title: "Approve",
                kind: "approve",
                prompt: "approve deployment"
            ),
            try? SynaraAgentCardAction(
                id: "reject-deploy",
                title: "Reject",
                kind: "reject",
                prompt: "reject deployment"
            ),
            try? SynaraAgentCardAction(
                id: "copy-prompt",
                title: "Copy Prompt",
                kind: "copy_prompt",
                prompt: "deploy only service api"
            ),
            try? SynaraAgentCardAction(
                id: "view-changes",
                title: "View changes",
                kind: "open_url",
                url: "https://staging.synara.app/review/a1b2c3d"
            )
        ].compactMap { $0 }

        return try SynaraAgentCard(
            title: "Deploy to Production",
            status: "Pending approval",
            summary: "Includes user permissions update and audit log improvements.",
            actions: actions,
            artifacts: [
                try SynaraAgentCardArtifact(title: "api.synara.app", type: "deployment", summary: "Production target")
            ],
            logs: [
                try SynaraAgentCardCodeBlock(id: "build", title: "Build", language: "text", code: "Passed"),
                try SynaraAgentCardCodeBlock(id: "tests", title: "Tests", language: "text", code: "Passed"),
                try SynaraAgentCardCodeBlock(id: "security", title: "Security scan", language: "text", code: "Passed")
            ]
        )
    }
}
