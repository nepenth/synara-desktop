import Foundation

struct LoginRequest: Equatable {
    let homeserverURL: URL
    let username: String
    let password: String
    /// Server name for a bare username. With `.well-known` delegation this is
    /// the typed server, not the client-API host.
    var accountServerName: String? = nil

    /// What goes to `/login`: the username as typed. The homeserver completes
    /// a bare localpart with its own server name, which can differ from every
    /// host the app knows (a proxy in front of the server, say).
    var loginUser: String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Server chosen at sign-in. Core uses it only to find this account's
    /// store from an earlier sign-in; it is never added to the username.
    var serverName: String? {
        accountServerName ?? homeserverURL.host
    }

    /// Best guess at the account's Matrix ID, for local-store operations
    /// before the server has named the account. Matches the guess Core makes
    /// from `loginUser` and `serverName`; never sent to the server.
    var userID: String {
        if loginUser.hasPrefix("@") {
            return loginUser
        }
        return "@\(loginUser.lowercased()):\(serverName ?? "localhost")"
    }
}

enum LoginError: LocalizedError, Equatable {
    case missingUsername
    case missingPassword
    case invalidCredentials
    case networkFailure
    case cancelled
    case unsupported
    case slidingSyncUnsupported
    case sessionPersistenceFailed
    /// This account's encrypted data on the device exists but its key does
    /// not (for example after restoring a backup to a new iPhone).
    case localDataUnreadable
    /// The homeserver answered with an outage (5xx, endpoint missing).
    case serverUnavailable
    case rateLimited
    case accountDeactivated
    /// Another process holds this account's local store.
    case localDataInUse
    /// Unclassified: not reported as wrong credentials.
    case signInFailed

    var errorDescription: String? {
        switch self {
        case .missingUsername:
            return String(localized: "Enter your username.")
        case .missingPassword:
            return String(localized: "Enter your password.")
        case .invalidCredentials:
            return String(localized: "The username or password is incorrect.")
        case .networkFailure:
            return String(localized: "Could not reach the homeserver. Try again.")
        case .cancelled:
            return String(localized: "Login was cancelled.")
        case .unsupported:
            return String(localized: "Password login is not supported for this homeserver yet.")
        case .slidingSyncUnsupported:
            return ServerCompatibilityCopy.slidingSyncUnsupported
        case .sessionPersistenceFailed:
            return String(localized: "Could not save the session securely.")
        case .localDataUnreadable:
            return String(localized: "Synara can't open this account's saved data on this device, for example after restoring from a backup. Reset local data to sign in again.")
        case .serverUnavailable:
            return String(localized: "The homeserver is having problems. Try again later.")
        case .rateLimited:
            return String(localized: "Too many sign-in attempts. Wait a moment, then try again.")
        case .accountDeactivated:
            return String(localized: "This account has been deactivated.")
        case .localDataInUse:
            return String(localized: "This account's saved data is in use. Close other copies of Synara, then try again.")
        case .signInFailed:
            return String(localized: "Sign-in failed. Try again.")
        }
    }
}

struct OAuthLoginStart: Equatable {
    let authorizeURL: URL
    let callbackScheme: String
}

protocol AuthServicing {
    func login(_ request: LoginRequest) async throws -> AuthenticatedSession
    /// Delete this account's local store and its key after the user
    /// confirmed a `.localDataUnreadable` reset. Other accounts stay.
    func resetLocalData(for request: LoginRequest, confirmation: ConfirmedStoreReset) async throws
    func startOAuthLogin(homeserverURL: URL) async throws -> OAuthLoginStart
    func finishOAuthLogin(callbackURL: URL, homeserverURL: URL) async throws -> AuthenticatedSession
    func cancelOAuthLogin() async
    func accountManagementURL(action: String?, deviceID: String?) async -> URL?
}

extension AuthServicing {
    func resetLocalData(for request: LoginRequest, confirmation: ConfirmedStoreReset) async throws {
        _ = request
        _ = confirmation
        throw LoginError.unsupported
    }

    func startOAuthLogin(homeserverURL _: URL) async throws -> OAuthLoginStart {
        throw LoginError.unsupported
    }

    func finishOAuthLogin(callbackURL _: URL, homeserverURL _: URL) async throws -> AuthenticatedSession {
        throw LoginError.unsupported
    }

    func cancelOAuthLogin() async {}

    func accountManagementURL(action _: String?, deviceID _: String?) async -> URL? {
        nil
    }
}

struct PlaceholderAuthService: AuthServicing {
    func login(_ request: LoginRequest) async throws -> AuthenticatedSession {
        let username = request.username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard username.isEmpty == false else {
            throw LoginError.missingUsername
        }

        guard request.password.isEmpty == false else {
            throw LoginError.missingPassword
        }

        return AuthenticatedSession(
            userID: username.hasPrefix("@") ? username : "@\(username):\(request.homeserverURL.host ?? "localhost")",
            deviceID: "SYNARA-IOS-MOCK",
            homeserverURL: request.homeserverURL,
            accessToken: "mock-access-token"
        )
    }
}

final class MockAuthService: AuthServicing {
    var result: Result<AuthenticatedSession, LoginError>?
    private(set) var requests: [LoginRequest] = []

    init(result: Result<AuthenticatedSession, LoginError>? = nil) {
        self.result = result
    }

    func login(_ request: LoginRequest) async throws -> AuthenticatedSession {
        requests.append(request)

        if let result {
            switch result {
            case .success(let session):
                return session
            case .failure(let error):
                throw error
            }
        }

        return try await PlaceholderAuthService().login(request)
    }
}
