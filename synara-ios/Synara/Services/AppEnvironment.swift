import SwiftUI
import SynaraCore

/// Launch switches read once per process. `ProcessInfo.environment` builds a
/// new dictionary on every access, and these are read on row, scroll and
/// keystroke paths.
enum SynaraLaunchEnvironment {
    static let isUITest = ProcessInfo.processInfo.environment["SYNARA_UI_TESTS"] == "1"
}

enum SharedCoreLaunchReset {
    static func resetStoreRootIfRequested(
        _ storeRoot: URL,
        environment: [String: String]
    ) throws -> Bool {
        guard environment["SYNARA_RESET_SESSION_ON_LAUNCH"] == "1" else {
            return false
        }
        if FileManager.default.fileExists(atPath: storeRoot.path) {
            try FileManager.default.removeItem(at: storeRoot)
        }
        try FileManager.default.createDirectory(
            at: storeRoot,
            withIntermediateDirectories: true
        )
        return true
    }

    static func prepareSessionStore(
        storeRoot: URL,
        environment: [String: String],
        secureStore: SecureSessionStoring
    ) -> AppSessionStore {
        if (try? resetStoreRootIfRequested(storeRoot, environment: environment)) == true {
            try? secureStore.delete()
        }

        return AppSessionStore(
            secureStore: secureStore,
            restorePersistedSession: true
        )
    }
}

struct AppEnvironment {
    let session: AppSessionStore
    let matrix: MatrixClientServicing
    let push: PushServicing
    let logger: LoggingServicing
    let settings: SettingsStoring
    let router: AppRouter
    let homeserverDiscovery: HomeserverDiscovering
    let auth: AuthServicing
    let roomList: RoomListServicing
    let roomMembership: RoomMembershipServicing
    let notificationPermission: NotificationPermissionServicing
    let wipe: LocalWiping
    let timeline: TimelineServicing
    let later: LaterServicing
    let roomNotes: RoomNotesServicing
    let messageSender: MessageSending
    let drafts: DraftStore
    let eventActions: EventActionServicing
    let agentApprovals: AgentApprovalServicing
    let agentApprovalDecisions: AgentApprovalDecisionServicing
    let agentApprovalHistory: AgentApprovalHistoryServicing
    let readMarkers: RoomReadMarkerServicing
    let mediaLoader: MediaLoading
    let mediaUploader: MediaUploading
    /// Link previews fetched by Core on this device (Settings → Link previews).
    let linkPreviews: LinkPreviewFetching
    let crypto: CryptoStatusServicing
    /// Shared, read-coalescing session crypto status over `crypto`.
    let sessionCrypto: SessionCryptoStore
    let roomManagement: RoomManagementServicing
    let sessionReadiness: SignedInSessionReadinessServicing
    let connectionStatus: ConnectionStatusStore
    let outgoingSends: OutgoingSendCoordinator
    /// Encrypted cross-device composer drafts (Settings → Sync drafts).
    var draftSync: DraftSyncServicing = NoDraftSync()
    /// Answers Hermes clarifying questions (question cards) through Core.
    var agentQuestions: AgentQuestionAnswering = UnavailableAgentQuestionService()
    /// Slash commands, their suggestions and typed "@Name" mentions, run by Core.
    /// The default sends every text as typed.
    var composerCommands: ComposerCommandServicing = MockComposerCommandService()
    /// User room folders (Rooms list sections), written through Core.
    var roomFolders: RoomFoldersServicing = MockRoomFoldersService()
    /// Links and attachments posted in a room (Room Details → Links & Files).
    var roomShared: RoomSharedServicing = MockRoomSharedService()

    @MainActor
    static func live() -> AppEnvironment {
        let logger = AppLogger()
        let secureStore = KeychainSecureSessionStore()
        let storeRoot = SharedCoreProductHost.liveStoreRoot()
        // A requested clean start must remove persisted state before the
        // session store restores it into memory. Restoring first briefly
        // presents a stale signed-in shell while deleting the credentials that
        // a subsequent deep-link relaunch needs.
        //
        // Otherwise load/migrate the session into the shared Keychain before
        // any NSE readiness can be published by a successful core restore.
        let session = SharedCoreLaunchReset.prepareSessionStore(
            storeRoot: storeRoot,
            environment: ProcessInfo.processInfo.environment,
            secureStore: secureStore,
        )
        let settings = UserDefaultsSettingsStore(
            defaults: SynaraSharedConstants.appGroupDefaults() ?? .standard
        )
        // The bundle's short version names the app in every request
        // (`Synara-iOS/<version>`), which the homeserver's device list shows.
        let core = SharedCore.newForApp(
            store: KeychainIosSecretVault(),
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        )
        core.configureExcludeUnverifiedDevices(
            enabled: settings.bool(for: EncryptionPolicySettings.excludeUnverifiedDevicesKey)
        )
        if let restoreFailure = session.restoreFailureLogDescription {
            logger.error("Session restore failed: \(restoreFailure)", category: .auth)
        } else if case .signedIn = session.currentState {
            logger.info("Session restore succeeded", category: .auth)
        }
        let host = SharedCoreProductHost(
            core: core,
            storeRoot: storeRoot,
            sessionStore: session
        )
        let connectionStatus = ConnectionStatusStore()
        let sessionReadiness = SignedInSessionReadiness()
        let matrix = SharedCoreMatrixClientService(
            host: host,
            connectionStatus: connectionStatus,
            sessionReadiness: sessionReadiness
        )
        let pusherService = SharedCorePusherService(
            host: host,
            gatewayURL: resolvedPushGatewayURL(),
            logger: logger
        )
        let push = SynaraPushService(
            logger: logger,
            pusherService: pusherService,
            sparseRouteResolver: SharedCoreSparsePushRouteResolver(host: host, sessionReadiness: sessionReadiness)
        )
        let router = AppRouter()
        // Drafts and messages Core has not accepted yet survive termination.
        let composerStore = ComposerLocalStore.live()
        let drafts = DraftStore(store: composerStore)
        let timeline = SharedCoreTimelineService(host: host)
        let roomList = SharedCoreRoomListService(host: host)
        let roomMembership = SharedCoreRoomMembershipService(host: host)
        let crypto = SharedCoreCryptoStatusService(host: host, timeline: timeline)
        let roomManagement = SharedCoreRoomManagementService(host: host)
        let messageSender = SharedCoreMessageSendService(host: host)
        let outgoingSends = OutgoingSendCoordinator(
            messageSender: messageSender,
            connectionStatus: connectionStatus,
            queue: OutgoingMessageQueue(store: composerStore)
        )
        return AppEnvironment(
            session: session,
            matrix: matrix,
            push: push,
            logger: logger,
            settings: settings,
            router: router,
            homeserverDiscovery: makeLiveHomeserverDiscovery(),
            auth: SharedCoreAuthService(host: host),
            roomList: roomList,
            roomMembership: roomMembership,
            notificationPermission: UserNotificationPermissionService(),
            wipe: AppLocalWipeService(
                session: session,
                matrix: matrix,
                roomList: roomList,
                timeline: timeline,
                drafts: drafts,
                push: push,
                router: router,
                outgoingSends: outgoingSends,
                sessionReadiness: sessionReadiness
            ),
            timeline: timeline,
            later: SharedCoreLaterService(host: host),
            roomNotes: SharedCoreRoomNotesService(host: host),
            messageSender: messageSender,
            drafts: drafts,
            eventActions: SharedCoreEventActionService(host: host),
            agentApprovals: SharedCoreAgentApprovalService(host: host),
            agentApprovalDecisions: SharedCoreAgentApprovalDecisionService(host: host),
            agentApprovalHistory: SharedCoreAgentApprovalHistoryService(host: host),
            readMarkers: SharedCoreRoomReadMarkerService(host: host),
            mediaLoader: SharedCoreMediaLoader(host: host),
            mediaUploader: SharedCoreMediaUploadService(host: host),
            linkPreviews: SharedCoreLinkPreviewService(core: core),
            crypto: crypto,
            sessionCrypto: SessionCryptoStore(crypto: crypto),
            roomManagement: roomManagement,
            sessionReadiness: sessionReadiness,
            connectionStatus: connectionStatus,
            outgoingSends: outgoingSends,
            draftSync: SharedCoreDraftSyncService(host: host),
            agentQuestions: SharedCoreAgentQuestionService(host: host),
            composerCommands: SharedCoreComposerCommandService(host: host),
            roomFolders: SharedCoreRoomFoldersService(core: core),
            roomShared: SharedCoreRoomSharedService(core: core) {
                if case .signedIn = session.currentState { return true }
                return false
            }
        )
    }

    static func makeLiveHomeserverDiscovery() -> HomeserverDiscovering {
        CoreHomeserverDiscoveryService()
    }

    static func mock(
        router: AppRouter = AppRouter(),
        session: AppSessionStore = AppSessionStore(),
        homeserverDiscovery: HomeserverDiscovering = MockHomeserverDiscoveryService(),
        auth: AuthServicing = MockAuthService(),
        matrix: MatrixClientServicing = MockMatrixClientService(),
        push: PushServicing = MockPushService(),
        roomList: RoomListServicing = MockRoomListService(),
        roomMembership: RoomMembershipServicing = MockRoomMembershipService(),
        notificationPermission: NotificationPermissionServicing = MockNotificationPermissionService(),
        wipe: LocalWiping? = nil,
        timeline: TimelineServicing = MockTimelineService(),
        later: LaterServicing = MockLaterService(),
        roomNotes: RoomNotesServicing = MockRoomNotesService(),
        messageSender: MessageSending = MockMessageSendService(),
        drafts: DraftStore = DraftStore(),
        eventActions: EventActionServicing = MockEventActionService(),
        agentApprovals: AgentApprovalServicing = MockAgentApprovalService(),
        agentApprovalDecisions: AgentApprovalDecisionServicing = MockAgentApprovalDecisionService(),
        agentApprovalHistory: AgentApprovalHistoryServicing = MockAgentApprovalHistoryService(),
        readMarkers: RoomReadMarkerServicing = MockRoomReadMarkerService(),
        mediaLoader: MediaLoading = MockMediaLoader(),
        mediaUploader: MediaUploading = MockMediaUploadService(),
        linkPreviews: LinkPreviewFetching = MockLinkPreviewService(),
        crypto: CryptoStatusServicing = MockCryptoStatusService(),
        roomManagement: RoomManagementServicing = MockRoomManagementService(),
        sessionReadiness: SignedInSessionReadinessServicing = ImmediateSignedInSessionReadiness(),
        settings: SettingsStoring = InMemorySettingsStore(),
        connectionStatus: ConnectionStatusStore = ConnectionStatusStore(),
        outgoingSends: OutgoingSendCoordinator? = nil,
        agentQuestions: AgentQuestionAnswering = MockAgentQuestionService(),
        composerCommands: ComposerCommandServicing = MockComposerCommandService(),
        roomFolders: RoomFoldersServicing = MockRoomFoldersService(),
        roomShared: RoomSharedServicing = MockRoomSharedService()
    ) -> AppEnvironment {
        let resolvedOutgoingSends = outgoingSends ?? OutgoingSendCoordinator(
            messageSender: messageSender,
            connectionStatus: connectionStatus
        )
        return AppEnvironment(
            session: session,
            matrix: matrix,
            push: push,
            logger: MockLoggingService(),
            settings: settings,
            router: router,
            homeserverDiscovery: homeserverDiscovery,
            auth: auth,
            roomList: roomList,
            roomMembership: roomMembership,
            notificationPermission: notificationPermission,
            wipe: wipe ?? AppLocalWipeService(
                session: session,
                matrix: matrix,
                roomList: roomList,
                timeline: timeline,
                drafts: drafts,
                push: push,
                router: router,
                outgoingSends: resolvedOutgoingSends,
                sessionReadiness: sessionReadiness
            ),
            timeline: timeline,
            later: later,
            roomNotes: roomNotes,
            messageSender: messageSender,
            drafts: drafts,
            eventActions: eventActions,
            agentApprovals: agentApprovals,
            agentApprovalDecisions: agentApprovalDecisions,
            agentApprovalHistory: agentApprovalHistory,
            readMarkers: readMarkers,
            mediaLoader: mediaLoader,
            mediaUploader: mediaUploader,
            linkPreviews: linkPreviews,
            crypto: crypto,
            sessionCrypto: SessionCryptoStore(crypto: crypto),
            roomManagement: roomManagement,
            sessionReadiness: sessionReadiness,
            connectionStatus: connectionStatus,
            outgoingSends: resolvedOutgoingSends,
            agentQuestions: agentQuestions,
            composerCommands: composerCommands,
            roomFolders: roomFolders,
            roomShared: roomShared
        )
    }

    static func configuredPushGatewayURL(environmentValue: String?, bundleValue: String?) -> URL? {
        parsePushGatewayURL(environmentValue) ?? parsePushGatewayURL(bundleValue)
    }

    private static func resolvedPushGatewayURL() -> URL? {
        configuredPushGatewayURL(
            environmentValue: ProcessInfo.processInfo.environment["SYNARA_PUSH_GATEWAY_URL"],
            bundleValue: Bundle.main.object(forInfoDictionaryKey: "SynaraPushGatewayURL") as? String
        )
    }

    private static func parsePushGatewayURL(_ value: String?) -> URL? {
        guard
            let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            value.isEmpty == false,
            let url = URL(string: value),
            url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false
        else {
            return nil
        }

        return url
    }

}

private struct AppEnvironmentKey: EnvironmentKey {
    static let defaultValue = AppEnvironment.mock()
}

extension EnvironmentValues {
    var appEnvironment: AppEnvironment {
        get { self[AppEnvironmentKey.self] }
        set { self[AppEnvironmentKey.self] = newValue }
    }
}
