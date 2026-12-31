import XCTest
import UIKit
import UserNotifications
@testable import Synara

final class AppRouteTests: XCTestCase {
    func testAppDelegateAppliesSummaryInsteadOfClearingBadgeToZero() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Synara/App/SynaraApp.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(source.contains("clearBadgeToZero"))
        XCTAssertFalse(source.contains("setBadgeCount(0)"))
        XCTAssertTrue(source.contains("applyCurrentAppIconBadge"))
        XCTAssertTrue(source.contains("AppIconBadge.applyCurrentSummary"))
    }

    /// While the app runs it is the only owner of the icon: a foreground
    /// presentation must not let iOS apply the payload's `aps.badge`, and a
    /// tap or approval action must not apply the payload badge either.
    func testForegroundPresentationAndTapDoNotApplyPayloadBadge() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Synara/App/SynaraApp.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("return [.banner, .sound, .list]"))
        XCTAssertFalse(source.contains(".badge, .list"))
        XCTAssertFalse(source.contains("applyIncomingBadge"))
        XCTAssertTrue(source.contains("AppIconBadge.applyBackgroundPayloadBadge("))
    }

    @MainActor
    func testNotificationDelegateIsInstalledBeforeLaunchReturnsWithoutSwiftUIBinding() {
        let center = UNUserNotificationCenter.current()
        let originalDelegate = center.delegate
        defer { center.delegate = originalDelegate }
        let delegate = SynaraAppDelegate()

        XCTAssertTrue(delegate.application(UIApplication.shared, didFinishLaunchingWithOptions: nil))
        XCTAssertTrue(center.delegate === delegate)
    }

    @MainActor
    func testBecomingActiveAppliesRoomListSummaryInsteadOfClearingBadge() async {
        let push = MockPushService()
        let rooms = [
            RoomSummary(
                id: "!unread:matrix.org",
                name: "Unread",
                lastMessagePreview: "hello",
                unreadCount: 4,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: Date(),
                unreadNotificationCount: 4
            )
        ]
        let later = MockLaterService(
            items: [
                SynaraLaterListItem(
                    id: "reminder",
                    roomID: "!unread:matrix.org",
                    eventID: "$one",
                    kind: .reminder,
                    dueTs: 1,
                    completedAt: nil,
                    createdAt: 1,
                    isCompleted: false
                )
            ]
        )
        let environment = AppEnvironment.mock(
            push: push,
            roomList: MockRoomListService(state: .loaded(rooms)),
            later: later
        )
        let delegate = SynaraAppDelegate()
        delegate.bind(to: environment)
        delegate.applicationDidBecomeActive(UIApplication.shared)

        // One room plus one due reminder.
        let expected = NotificationBadgeSummary.appBadgeCount(from: rooms, dueReminderCount: 1)
        XCTAssertEqual(expected, 2)
        await waitUntil { push.lastAppIconBadgeCount == expected }
        XCTAssertEqual(push.lastAppIconBadgeCount, expected)
    }

    @MainActor
    func testBecomingActiveDoesNotForceIconToZeroWhileRoomListIsLoading() async {
        let push = MockPushService()
        push.applyAppIconBadge(9)
        let environment = AppEnvironment.mock(
            push: push,
            roomList: MockRoomListService(state: .loading)
        )
        let delegate = SynaraAppDelegate()
        delegate.bind(to: environment)
        delegate.applicationDidBecomeActive(UIApplication.shared)

        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(push.lastAppIconBadgeCount, 9)
        XCTAssertEqual(push.appIconBadgeApplyCallCount, 1)
    }

    @MainActor
    func testApplyCurrentAppIconBadgeClearsOnlyWhenSummaryIsZero() async {
        let push = MockPushService()
        let environment = AppEnvironment.mock(
            push: push,
            roomList: MockRoomListService(state: .empty)
        )
        let delegate = SynaraAppDelegate()
        delegate.bind(to: environment)
        await delegate.applyCurrentAppIconBadge()
        XCTAssertEqual(push.lastAppIconBadgeCount, 0)
    }

    @MainActor
    func testUnboundBackgroundRemoteNotificationHandlesBadgeZeroAndIgnoresNonzero() async {
        let delegate = SynaraAppDelegate()

        let zeroExpectation = expectation(description: "zero badge returns newData")
        var zeroResult: UIBackgroundFetchResult?
        delegate.application(
            UIApplication.shared,
            didReceiveRemoteNotification: ["aps": ["badge": 0]]
        ) { result in
            zeroResult = result
            zeroExpectation.fulfill()
        }
        await fulfillment(of: [zeroExpectation], timeout: 5)
        XCTAssertEqual(zeroResult, .newData)

        let nonzeroExpectation = expectation(description: "nonzero badge returns noData")
        var nonzeroResult: UIBackgroundFetchResult?
        delegate.application(
            UIApplication.shared,
            didReceiveRemoteNotification: ["aps": ["badge": 3]]
        ) { result in
            nonzeroResult = result
            nonzeroExpectation.fulfill()
        }
        await fulfillment(of: [nonzeroExpectation], timeout: 5)
        XCTAssertEqual(nonzeroResult, .noData)
    }

    func testTabsExposeExpectedDestinations() {
        XCTAssertEqual(AppTab.allCases.map(\.rawValue), ["rooms", "later", "activity", "settings"])
    }

    func testSheetDestinationHasStableIdentifier() {
        XCTAssertEqual(SheetDestination.accountSwitcher.id, "accountSwitcher")
    }

    func testDeepLinkRoutesSettings() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://settings"))
        let opened = router.open(url: url, sessionIsSignedIn: true)

        XCTAssertTrue(opened)
        XCTAssertEqual(router.selectedTab, .settings)
        XCTAssertTrue(router.settingsPath.isEmpty)
    }

    /// The phone Settings rows push `SettingsPage` values. A stack bound to a
    /// typed `[AppRoute]` path cannot append them, so every row did nothing
    /// (2.8.0 to 3.1.0). Keep the path typed by the values the rows push.
    func testSettingsStackHoldsThePagesItsRowsPush() throws {
        let router = AppRouter()
        router.settingsPath.append(.notifications)
        router.settingsPath.append(.about)
        XCTAssertEqual(router.settingsPath, [.notifications, .about])

        router.selectedTab = .settings
        router.popSelectedTabToRoot()
        XCTAssertTrue(router.settingsPath.isEmpty)

        router.settingsPath = [.privacy]
        let opened = router.open(url: try XCTUnwrap(URL(string: "synara://settings")), sessionIsSignedIn: true)
        XCTAssertTrue(opened)
        XCTAssertTrue(router.settingsPath.isEmpty)
        XCTAssertFalse(router.holdsRoom(id: "!roomid:example.org", eventID: nil, in: .settings))
    }

    func testDeepLinkRoutesRoom() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://room/!roomid:example.org"))
        let opened = router.open(url: url, sessionIsSignedIn: true)

        XCTAssertTrue(opened)
        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertEqual(router.roomsPath, [.room(id: "!roomid:example.org", title: nil)])
    }

    func testDeepLinkRoutesRoomWithEventAnchor() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://route/%2Froom%2F!roomid%3Aexample.org%2F%24evt123"))
        let opened = router.open(url: url, sessionIsSignedIn: true)

        XCTAssertTrue(opened)
        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertEqual(router.roomsPath, [.room(id: "!roomid:example.org", eventID: "$evt123", title: nil)])
    }

    func testUniversalLinkRoutesRoomWithEventAnchor() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "https://synara.app/r/%2Froom%2F!roomid%3Aexample.org%2F%24evt123"))
        let opened = router.open(url: url, sessionIsSignedIn: true)

        XCTAssertTrue(opened)
        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertEqual(router.roomsPath, [.room(id: "!roomid:example.org", eventID: "$evt123", title: nil)])
    }

    func testDeepLinkRejectsUnsafeSchemesAndHosts() throws {
        let router = AppRouter()
        let originalTab = router.selectedTab

        XCTAssertFalse(router.open(url: try XCTUnwrap(URL(string: "https://settings")), sessionIsSignedIn: true))
        XCTAssertFalse(router.open(url: try XCTUnwrap(URL(string: "https://evil.example/r/%2Fsettings")), sessionIsSignedIn: true))
        XCTAssertFalse(router.open(url: try XCTUnwrap(URL(string: "http://synara.app/r/%2Fsettings")), sessionIsSignedIn: true))
        XCTAssertEqual(router.selectedTab, originalTab)
        XCTAssertTrue(router.settingsPath.isEmpty)
    }

    func testDeepLinkRoutesNotificationsFallbackSurface() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://inbox/later"))
        let opened = router.open(url: url, sessionIsSignedIn: true)

        XCTAssertTrue(opened)
        XCTAssertEqual(router.selectedTab, .later)
        XCTAssertTrue(router.laterPath.isEmpty)
    }

    func testDeepLinkRoutesNotificationsSurface() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://notifications"))
        let opened = router.open(url: url, sessionIsSignedIn: true)

        XCTAssertTrue(opened)
        XCTAssertEqual(router.selectedTab, .activity)
        XCTAssertTrue(router.activityPath.isEmpty)
    }

    func testDeepLinkAcceptsActivityAndLegacyNotificationsSlugs() throws {
        for link in ["synara://activity", "synara://notifications", "synara://host/activity", "synara://inbox/notifications"] {
            let url = try XCTUnwrap(URL(string: link))
            XCTAssertEqual(AppDeepLink(url: url), .activity, link)
        }
    }

    func testRouterCanCarryRoomTitleFromRoomList() {
        let router = AppRouter()

        router.route(to: .room(id: "!roomid:example.org", title: "Alerts"))

        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertEqual(router.roomsPath, [.room(id: "!roomid:example.org", title: "Alerts")])
    }

    func testRouterRoutesRoomOnActiveLaterTabStack() {
        let router = AppRouter()
        router.selectedTab = .later

        router.route(to: .room(id: "!roomid:example.org", eventID: "$evt", title: "Product"))

        XCTAssertEqual(router.selectedTab, .later)
        XCTAssertEqual(
            router.laterPath,
            [.room(id: "!roomid:example.org", eventID: "$evt", title: "Product")]
        )
        XCTAssertTrue(router.roomsPath.isEmpty)
    }

    func testRouterRoutesRoomOnActiveNotificationsTabStack() {
        let router = AppRouter()
        router.selectedTab = .activity

        router.route(to: .room(id: "!roomid:example.org", title: "Alerts"))

        XCTAssertEqual(router.selectedTab, .activity)
        XCTAssertEqual(router.activityPath, [.room(id: "!roomid:example.org", title: "Alerts")])
        XCTAssertTrue(router.roomsPath.isEmpty)
    }

    func testRouterPopsSelectedTabToRoot() {
        let router = AppRouter()
        router.selectedTab = .activity
        router.route(to: .room(id: "!roomid:example.org", title: "Alerts"))
        router.roomsPath = [.room(id: "!other:example.org", title: "Other")]

        router.popSelectedTabToRoot()

        XCTAssertTrue(router.activityPath.isEmpty)
        XCTAssertEqual(router.roomsPath, [.room(id: "!other:example.org", title: "Other")])
    }

    func testRouterCanRouteToThreadSurface() {
        let router = AppRouter()

        router.route(
            to: .thread(
                roomID: "!roomid:example.org",
                rootEventID: "$event:example.org",
                roomTitle: "Alerts",
                rootTitle: "Root message"
            )
        )

        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertEqual(
            router.roomsPath,
            [
                .thread(
                    roomID: "!roomid:example.org",
                    rootEventID: "$event:example.org",
                    roomTitle: "Alerts",
                    rootTitle: "Root message"
                )
            ]
        )
    }

    func testRouterAppendsThreadWhenRoomAlreadyInPath() {
        let router = AppRouter()
        router.route(to: .room(id: "!roomid:example.org", title: "Alerts"))
        router.route(
            to: .thread(
                roomID: "!roomid:example.org",
                rootEventID: "$event:example.org",
                roomTitle: "Alerts",
                rootTitle: "Root message"
            )
        )

        XCTAssertEqual(
            router.roomsPath,
            [
                .room(id: "!roomid:example.org", title: "Alerts"),
                .thread(
                    roomID: "!roomid:example.org",
                    rootEventID: "$event:example.org",
                    roomTitle: "Alerts",
                    rootTitle: "Root message"
                )
            ]
        )
    }

    func testDeepLinkDefersRouteWhileSignedOut() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://room/!roomid:example.org"))

        XCTAssertTrue(router.open(url: url, sessionIsSignedIn: false))
        XCTAssertEqual(router.pendingDeepLink, .room(id: "!roomid:example.org", title: nil))
        XCTAssertTrue(router.roomsPath.isEmpty)
        XCTAssertEqual(router.selectedTab, .rooms)
    }

    func testReplayPendingDeepLinkRoutesAfterSignIn() throws {
        let router = AppRouter()
        let url = try XCTUnwrap(URL(string: "synara://room/!roomid:example.org"))

        XCTAssertTrue(router.open(url: url, sessionIsSignedIn: false))
        router.replayPendingDeepLinkIfNeeded(sessionIsSignedIn: true)

        XCTAssertNil(router.pendingDeepLink)
        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertEqual(router.roomsPath, [.room(id: "!roomid:example.org", title: nil)])
    }

    @MainActor
    func testRouterResetClearsNavigationAndSheets() {
        let router = AppRouter()
        router.route(to: .settings)
        router.present(.accountSwitcher)

        router.resetNavigationPathsForAccountChange()

        XCTAssertEqual(router.selectedTab, .rooms)
        XCTAssertTrue(router.roomsPath.isEmpty)
        XCTAssertTrue(router.settingsPath.isEmpty)
        XCTAssertNil(router.sheetDestination)
    }
}

@MainActor
private func waitUntil(
    timeoutNanoseconds: UInt64 = 1_000_000_000,
    condition: @escaping () -> Bool
) async {
    let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
    while DispatchTime.now().uptimeNanoseconds < deadline {
        if condition() {
            return
        }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}
