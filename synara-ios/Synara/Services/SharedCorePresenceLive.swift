import Foundation

/// P4-S37 map of privacy-safe SharedCore presence snapshots to product rows.
///
/// Uses the existing presence snapshot only. No tokens. This is not
/// iOS-on-engine and not P4 acceptance.
struct SharedCorePresence: Equatable, Identifiable {
    let userID: String
    let state: String
    let currentlyActive: Bool
    let statusMessage: String?

    var id: String { userID }

    var displayName: String {
        let trimmed = state.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "unknown" {
            return currentlyActive ? String(localized: "Active") : String(localized: "Unknown")
        }
        // The same words as the desktop: Matrix's `unavailable` is "Away".
        switch trimmed.lowercased() {
        case "online":
            return String(localized: "Online")
        case "unavailable":
            return String(localized: "Away")
        case "offline":
            return String(localized: "Offline")
        default:
            return trimmed.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

/// The presence the signed-in user chose, kept across launches.
///
/// A new session is Online on the homeserver until told otherwise, so Away
/// or Appear offline is written again when the session starts. Online needs
/// no entry. The desktop keeps the same choice under the same key name.
enum OwnPresencePreference {
    static let states = ["online", "unavailable", "offline"]

    static func key(userID: String) -> String {
        "synara.ownPresence.\(userID)"
    }

    /// The remembered state to write at session start; nil for Online.
    static func stored(userID: String, defaults: UserDefaults = .standard) -> String? {
        guard let state = defaults.string(forKey: key(userID: userID)),
              state != "online",
              states.contains(state)
        else {
            return nil
        }
        return state
    }

    static func remember(_ state: String, userID: String, defaults: UserDefaults = .standard) {
        if state == "online" || states.contains(state) == false {
            defaults.removeObject(forKey: key(userID: userID))
        } else {
            defaults.set(state, forKey: key(userID: userID))
        }
    }
}

enum SharedCorePresenceLive {
    static func presence(
        userId: String,
        state: String?,
        currentlyActive: Bool,
        statusMsg: String?
    ) -> SharedCorePresence {
        let normalized = state?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return SharedCorePresence(
            userID: userId,
            state: normalized.isEmpty ? "unknown" : normalized,
            currentlyActive: currentlyActive,
            statusMessage: statusMsg?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
