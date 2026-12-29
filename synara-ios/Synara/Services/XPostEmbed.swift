import CoreGraphics
import Foundation

/// Official first-party X post embeds matching desktop `xEmbed.ts` and
/// `desktop_navigation::is_allowed_x_embed_navigation`.
///
/// X's undocumented syndication JSON endpoint (`cdn.syndication.twimg.com/tweet-result`)
/// now refuses direct requests with HTTP 403, so posts render inside X's official
/// `platform.twitter.com/embed/Tweet.html` document with `dnt=true`.
enum XPostEmbed {
    private static let hosts: Set<String> = [
        "x.com",
        "www.x.com",
        "mobile.x.com",
        "twitter.com",
        "www.twitter.com",
        "mobile.twitter.com",
    ]
    private static let statusPath = try? NSRegularExpression(
        pattern: #"^/(?:[A-Za-z0-9_]{1,15}|i(?:/web)?)/status(?:es)?/([0-9]{1,20})(?:/|$)"#
    )
    private static let embedIDPattern = try? NSRegularExpression(pattern: #"^[A-Za-z0-9-]{1,64}$"#)
    private static let langPattern = try? NSRegularExpression(pattern: #"^[a-z]{2}(?:-[A-Za-z]{2,4})?$"#)
    private static let numericHost = try? NSRegularExpression(
        pattern: #"^(0x[0-9a-f]*|[0-9]+)(\.(0x[0-9a-f]*|[0-9]+)){0,3}\.?$"#
    )
    private static let dottedQuad = try? NSRegularExpression(
        pattern: #"^(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}$"#
    )

    static let embedOrigin = "https://platform.twitter.com"
    static let embedHost = "platform.twitter.com"
    static let embedPath = "/embed/Tweet.html"
    static let minHeight: CGFloat = 120
    static let maxHeight: CGFloat = 2400
    static let defaultHeight: CGFloat = 280
    static let loadTimeoutSeconds: UInt64 = 15

    enum Theme: String, Equatable {
        case light
        case dark
    }

    enum EmbedEvent: Equatable {
        case resize(height: CGFloat)
        case rendered
        case noResults
    }

    /// The post id of an x.com or twitter.com status link.
    static func statusID(_ value: String) -> String? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty,
              let host = components.host?.lowercased(),
              hosts.contains(host),
              let statusPath
        else {
            return nil
        }
        let path = components.percentEncodedPath
        guard let match = statusPath.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
              let range = Range(match.range(at: 1), in: path)
        else {
            return nil
        }
        return String(path[range])
    }

    /// The first X status link in a message body, as desktop picks the
    /// first link of a message for its preview.
    static func firstStatusLink(in body: String) -> String? {
        guard let first = SynaraPlainTextLinks.links(in: body).first else {
            return nil
        }
        let url = first.url.absoluteString
        return statusID(url) == nil ? nil : url
    }

    /// Official `platform.twitter.com/embed/Tweet.html` URL with `dnt=true`,
    /// or `nil` when any parameter fails strict validation.
    static func embedURL(
        id: String,
        embedID: String,
        theme: Theme,
        lang: String = "en"
    ) -> URL? {
        guard isValidPostID(id),
              isValidEmbedID(embedID),
              isValidLang(lang)
        else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = embedHost
        components.path = embedPath
        components.queryItems = [
            URLQueryItem(name: "dnt", value: "true"),
            URLQueryItem(name: "embedId", value: embedID),
            URLQueryItem(name: "hideThread", value: "true"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "lang", value: lang),
            URLQueryItem(name: "theme", value: theme.rawValue),
        ]
        return components.url
    }

    static func embedURL(
        for postURL: String,
        embedID: String,
        theme: Theme,
        lang: String = "en"
    ) -> URL? {
        guard let id = statusID(postURL) else {
            return nil
        }
        return embedURL(id: id, embedID: embedID, theme: theme, lang: lang)
    }

    /// Allows only `https://platform.twitter.com/embed/Tweet.html` with no port,
    /// no credentials, and a single ASCII numeric `id` query parameter (1...20 digits).
    static func isAllowedEmbedNavigation(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == embedHost,
              components.port == nil,
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty,
              components.percentEncodedPath == embedPath
        else {
            return false
        }
        let idValues = (components.queryItems ?? [])
            .filter { $0.name == "id" }
            .map { $0.value ?? "" }
        guard idValues.count == 1, let id = idValues.first else {
            return false
        }
        return isValidPostID(id)
    }

    /// Allows outbound `http`/`https` links with no credentials and a public,
    /// non-local host when a reader taps a link inside the X embed WebView.
    static func isSafeExternalLink(_ url: URL) -> Bool {
        let value = url.absoluteString
        guard value.isEmpty == false,
              value.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0)
                      || CharacterSet.controlCharacters.contains($0)
              }) == false,
              let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty,
              let rawHost = components.host,
              rawHost.isEmpty == false
        else {
            return false
        }
        let host = RemoteContentURL.normalizeHost(rawHost)
        guard host.isEmpty == false,
              RemoteContentURL.isLocalHostname(host) == false,
              RemoteContentURL.isPrivateIPv4(host) == false
        else {
            return false
        }
        if host.contains(":"), RemoteContentURL.isPrivateIPv6(host) {
            return false
        }
        if let numericHost, matches(numericHost, host) {
            guard let dottedQuad, matches(dottedQuad, host) else {
                return false
            }
        }
        return true
    }

    static func isIgnoredNavigationError(_ error: NSError) -> Bool {
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
            return true
        }
        return error.domain == "WebKitErrorDomain" && error.code == 102
    }

    static func isAllowedEmbedResponse(url: URL?, statusCode: Int?) -> Bool {
        guard let url, isAllowedEmbedNavigation(url) else {
            return false
        }
        if let statusCode {
            return (200 ..< 300).contains(statusCode)
        }
        return true
    }

    static func isAllowedScriptMessageOrigin(
        scheme: String,
        host: String,
        isMainFrame: Bool,
        requestURL: URL?
    ) -> Bool {
        guard isMainFrame,
              scheme.lowercased() == "https",
              host.lowercased() == embedHost,
              let requestURL
        else {
            return false
        }
        return isAllowedEmbedNavigation(requestURL)
    }

    /// Parses either a `twttr.embed` postMessage payload (dictionary or JSON string)
    /// or our injected `ResizeObserver` fallback payload matching `expectedEmbedID`.
    static func parseEmbedEvent(_ payload: Any, expectedEmbedID: String) -> EmbedEvent? {
        guard isValidEmbedID(expectedEmbedID) else {
            return nil
        }
        let root: [String: Any]
        if let dict = payload as? [String: Any] {
            root = dict
        } else if let text = payload as? String,
                  let data = text.data(using: .utf8),
                  let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            root = parsed
        } else {
            return nil
        }

        if let embed = JSONValue.object(root["twttr.embed"]) {
            guard JSONValue.string(embed["id"]) == expectedEmbedID,
                  let method = JSONValue.string(embed["method"])
            else {
                return nil
            }
            switch method {
            case "twttr.private.resize":
                let firstParam = (embed["params"] as? [Any]).flatMap { $0.first }
                guard let height = JSONValue.number(JSONValue.object(firstParam)?["height"]),
                      let clamped = clampedHeight(height)
                else {
                    return nil
                }
                return .resize(height: clamped)
            case "twttr.private.rendered":
                return .rendered
            case "twttr.private.no_results":
                return .noResults
            default:
                return nil
            }
        }

        if JSONValue.string(root["id"]) == expectedEmbedID,
           let height = JSONValue.number(root["synaraResize"]),
           let clamped = clampedHeight(height)
        {
            return .resize(height: clamped)
        }

        return nil
    }

    private static func clampedHeight(_ raw: Double) -> CGFloat? {
        guard raw.isFinite, raw > 0 else {
            return nil
        }
        let rounded = CGFloat(raw.rounded(.up))
        return min(maxHeight, max(minHeight, rounded))
    }

    private static func isValidPostID(_ value: String) -> Bool {
        value.isEmpty == false && value.count <= 20 && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isValidEmbedID(_ value: String) -> Bool {
        guard let embedIDPattern else { return false }
        return matches(embedIDPattern, value)
    }

    private static func isValidLang(_ value: String) -> Bool {
        guard let langPattern else { return false }
        return matches(langPattern, value)
    }

    private static func matches(_ expression: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        return expression.firstMatch(in: value, range: range) != nil
    }
}
