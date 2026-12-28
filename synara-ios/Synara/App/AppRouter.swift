import Foundation
import SwiftUI

final class AppRouter: ObservableObject {
    @Published var selectedTab: AppTab = .rooms
    @Published var authPath: [AppRoute] = []
    @Published var roomsPath: [AppRoute] = []
    @Published var activityPath: [AppRoute] = []
    @Published var laterPath: [AppRoute] = []
    /// The phone Settings stack. Its rows push `SettingsPage` values, so the
    /// path holds pages rather than `AppRoute`s: a typed `[AppRoute]` path
    /// cannot append a `SettingsPage`, and every row would silently do nothing.
    @Published var settingsPath: [SettingsPage] = []
    @Published var sheetDestination: SheetDestination?
    @Published private(set) var pendingDeepLink: AppRoute?

    func binding(for tab: AppTab) -> Binding<[AppRoute]> {
        switch tab {
        case .rooms:
            return Binding(get: { self.roomsPath }, set: { self.roomsPath = $0 })
        case .activity:
            return Binding(get: { self.activityPath }, set: { self.activityPath = $0 })
        case .later:
            return Binding(get: { self.laterPath }, set: { self.laterPath = $0 })
        case .settings:
            // Settings never holds an `AppRoute`; its pages live in `settingsPath`.
            return .constant([])
        }
    }

    func route(to route: AppRoute, sessionIsSignedIn: Bool = true) {
        guard sessionIsSignedIn || route.mayRouteWhileSignedOut else {
            pendingDeepLink = route
            return
        }

        switch route {
        case .login:
            authPath = [route]
        case .room(let id, let eventID, let title):
            let destination: AppRoute = .room(id: id, eventID: eventID, title: title)
            switch selectedTab {
            case .activity:
                activityPath = [destination]
            case .later:
                laterPath = [destination]
            default:
                selectedTab = .rooms
                roomsPath = [destination]
            }
        case .thread:
            switch selectedTab {
            case .activity:
                if activityPath.isEmpty {
                    activityPath = [route]
                } else {
                    activityPath.append(route)
                }
            case .later:
                if laterPath.isEmpty {
                    laterPath = [route]
                } else {
                    laterPath.append(route)
                }
            default:
                selectedTab = .rooms
                if roomsPath.isEmpty {
                    roomsPath = [route]
                } else {
                    roomsPath.append(route)
                }
            }
        case .settings:
            selectedTab = .settings
            settingsPath = []
        case .activity:
            selectedTab = .activity
            activityPath = []
        case .later:
            selectedTab = .later
            laterPath = []
        }
    }

    func openSettings(page: SettingsPage, sessionIsSignedIn: Bool = true) {
        guard sessionIsSignedIn else {
            pendingDeepLink = .settings
            return
        }
        selectedTab = .settings
        settingsPath = [page]
    }

    func routeToNotificationFallback() {
        selectedTab = .activity
    }

    @discardableResult
    func open(url: URL, sessionIsSignedIn: Bool) -> Bool {
        guard let deepLink = AppDeepLink(url: url) else {
            return false
        }

        switch deepLink {
        case .room(let id, let eventID):
            if let eventID {
                route(to: .room(id: id, eventID: eventID, title: nil), sessionIsSignedIn: sessionIsSignedIn)
            } else {
                route(to: .room(id: id, title: nil), sessionIsSignedIn: sessionIsSignedIn)
            }
        case .settings:
            route(to: .settings, sessionIsSignedIn: sessionIsSignedIn)
        case .settingsPage(let page):
            openSettings(page: page, sessionIsSignedIn: sessionIsSignedIn)
        case .activity:
            route(to: .activity, sessionIsSignedIn: sessionIsSignedIn)
        case .later:
            route(to: .later, sessionIsSignedIn: sessionIsSignedIn)
        }

        return true
    }

    func replayPendingDeepLinkIfNeeded(sessionIsSignedIn: Bool) {
        guard sessionIsSignedIn, let pendingDeepLink else {
            return
        }

        self.pendingDeepLink = nil
        route(to: pendingDeepLink, sessionIsSignedIn: true)
    }

    /// Whether `tab`'s navigation still holds this room route. A room covered
    /// by a pushed thread, or in a tab that is not selected, is still open; a
    /// popped or replaced one is not. Without a known tab, nothing holds it.
    func holdsRoom(id: String, eventID: String?, in tab: AppTab?) -> Bool {
        guard let tab else {
            return false
        }
        return binding(for: tab).wrappedValue.contains { route in
            guard case let .room(routeID, routeEventID, _) = route else {
                return false
            }
            return routeID == id && routeEventID == eventID
        }
    }

    func present(_ destination: SheetDestination) {
        sheetDestination = destination
    }

    func dismissSheet() {
        sheetDestination = nil
    }

    func popSelectedTabToRoot() {
        switch selectedTab {
        case .rooms:
            roomsPath = []
        case .activity:
            activityPath = []
        case .later:
            laterPath = []
        case .settings:
            settingsPath = []
        }
    }

    @MainActor
    func resetNavigationPathsForAccountChange() {
        selectedTab = .rooms
        authPath = []
        roomsPath = []
        activityPath = []
        laterPath = []
        settingsPath = []
        sheetDestination = nil
    }
}

private extension AppRoute {
    var mayRouteWhileSignedOut: Bool {
        switch self {
        case .login:
            return true
        case .room, .thread, .settings, .activity, .later:
            return false
        }
    }
}
