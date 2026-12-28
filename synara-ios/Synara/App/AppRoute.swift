import Foundation

enum AppRoute: Hashable {
    /// `homeserverURL` is the resolved client-API URL; `requestedAddress` is
    /// what the user typed, shown on the sign-in screen.
    case login(
        homeserverURL: String,
        requestedAddress: String? = nil,
        supportsOAuth: Bool = false,
        supportsPassword: Bool = true
    )
    case room(id: String, eventID: String? = nil, title: String? = nil)
    case thread(
        roomID: String,
        rootEventID: String,
        roomTitle: String? = nil,
        rootTitle: String? = nil,
        focusedEventID: String? = nil
    )
    case settings
    case activity
    case later

    var isConversation: Bool {
        switch self {
        case .room, .thread:
            return true
        case .login, .settings, .activity, .later:
            return false
        }
    }

    var conversationRoomID: String? {
        switch self {
        case .room(let id, _, _):
            return id
        case .thread(let roomID, _, _, _, _):
            return roomID
        case .login, .settings, .activity, .later:
            return nil
        }
    }
}

enum AppDeepLink: Equatable {
    case room(id: String, eventID: String? = nil)
    case settings
    case settingsPage(SettingsPage)
    case activity
    case later

    private static func parseSettingsPage(_ slug: String) -> SettingsPage? {
        switch slug.lowercased() {
        case "account": return .account
        case "general": return .general
        case "appearance": return .appearance
        case "notifications": return .notifications
        case "messages": return .messages
        case "media", "media-links", "medialinks": return .mediaLinks
        case "voice": return .voice
        case "privacy": return .privacy
        case "security", "recovery", "verification": return .security
        case "sessions", "devices": return .sessions
        case "advanced": return .advanced
        case "diagnostics": return .diagnostics
        case "about": return .about
        default: return nil
        }
    }

    init?(url: URL) {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        let pathComponents = url.pathComponents.filter { $0 != "/" }

        if scheme == "https" {
            guard host == "synara.app",
                  pathComponents.first?.lowercased() == "r",
                  pathComponents.count > 1 else {
                return nil
            }

            let encodedPath = pathComponents.dropFirst().joined(separator: "/")
            let decodedPath = encodedPath.removingPercentEncoding ?? encodedPath
            let normalizedPath = decodedPath.hasPrefix("/") ? decodedPath : "/\(decodedPath)"
            guard let routeURL = URL(string: "synara://host\(normalizedPath)"),
                  let parsed = AppDeepLink(url: routeURL) else {
                return nil
            }

            self = parsed
            return
        }

        guard scheme == "synara" else {
            return nil
        }

        if host == "settings" {
            if let slug = pathComponents.first, let page = Self.parseSettingsPage(slug) {
                self = .settingsPage(page)
            } else {
                self = .settings
            }
            return
        }
        if pathComponents.first?.lowercased() == "settings" {
            if let slug = pathComponents.dropFirst().first, let page = Self.parseSettingsPage(slug) {
                self = .settingsPage(page)
            } else {
                self = .settings
            }
            return
        }

        // "activity" is the canonical slug since the tab was renamed (review-2
        // IOSS-14); the older "notifications" links keep working.
        let activitySlugs: Set<String> = ["activity", "notifications", "notification"]
        if let host, activitySlugs.contains(host) {
            self = .activity
            return
        }
        if let first = pathComponents.first?.lowercased(), activitySlugs.contains(first) {
            self = .activity
            return
        }

        if host == "later" || pathComponents.first?.lowercased() == "later" {
            self = .later
            return
        }

        if host == "route" {
            let encodedPath = String(url.path.dropFirst())
            let decodedPath = encodedPath.removingPercentEncoding ?? encodedPath
            let normalizedPath = decodedPath.hasPrefix("/") ? decodedPath : "/\(decodedPath)"
            if let routeURL = URL(string: "synara://host\(normalizedPath)"),
               let parsed = AppDeepLink(url: routeURL) {
                self = parsed
                return
            }
        }

        if host == "inbox" || pathComponents.first?.lowercased() == "inbox" {
            let normalized = pathComponents.map { $0.lowercased() }
            if normalized.contains("later") {
                self = .later
            } else {
                // notifications, activity, invites, or the bare inbox.
                self = .activity
            }
            return
        }

        if host == "room", let id = pathComponents.first {
            let eventID = pathComponents.dropFirst().first
            self = .room(id: id, eventID: eventID)
            return
        }

        if pathComponents.first?.lowercased() == "room", let id = pathComponents.dropFirst().first {
            let eventID = pathComponents.dropFirst().dropFirst().first
            self = .room(id: id, eventID: eventID)
            return
        }

        return nil
    }
}

enum SheetDestination: String, Identifiable {
    case accountSwitcher
    case generalVoice

    var id: String { rawValue }
}
