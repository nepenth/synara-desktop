import Foundation
import SynaraCore

struct FacebookVideo: Equatable {
    let id: String
    let url: String
    let canonicalURL: String
    let authorName: String?
    let avatarURL: String?
    let text: String
    let videoSrc: String
    let posterURL: String?
    let width: Double?
    let height: Double?
    let aspectRatio: Double?

    var resolvedAspectRatio: Double? {
        if let width, let height, width > 0, height > 0 {
            return width / height
        }
        if let aspectRatio, aspectRatio >= 0.1, aspectRatio <= 10 {
            return aspectRatio
        }
        return nil
    }

    init(
        id: String,
        url: String,
        canonicalURL: String,
        authorName: String?,
        avatarURL: String?,
        text: String,
        videoSrc: String,
        posterURL: String?,
        width: Double?,
        height: Double?,
        aspectRatio: Double?
    ) {
        self.id = id
        self.url = url
        self.canonicalURL = canonicalURL
        self.authorName = authorName
        self.avatarURL = avatarURL
        self.text = text
        self.videoSrc = videoSrc
        self.posterURL = posterURL
        self.width = width
        self.height = height
        self.aspectRatio = aspectRatio
    }

    fileprivate init(dto: FacebookVideoEmbedDto) {
        self.id = dto.id
        self.url = dto.url
        self.canonicalURL = dto.canonicalUrl
        self.authorName = dto.authorName
        self.avatarURL = dto.avatarUrl
        self.text = dto.text
        self.videoSrc = dto.videoSrc
        self.posterURL = dto.posterUrl
        self.width = dto.width.map(Double.init)
        self.height = dto.height.map(Double.init)
        self.aspectRatio = dto.aspectRatio
    }
}

/// Thin Swift projection over shared `synara-embeds` Rust logic exposed by
/// `SynaraCore`: URL classification, redirect/allowlist validation,
/// `plugins/video.php` HTML parsing, `*.fbcdn.net` pinning, and SSRF-guarded
/// production fetching all live in Rust.
enum FacebookVideoEmbed {
    enum Target: Equatable {
        case share(String)
        case canonical(id: String, url: String)

        var cacheKey: String {
            switch self {
            case let .share(url), let .canonical(_, url):
                return url
            }
        }
    }

    private static let pluginBaseURL = "https://www.facebook.com/plugins/video.php"
    static let previewUserAgent = "Mozilla/5.0 (compatible; link preview)"
    private static let maxShareRedirects = 2
    private static let maxBodyBytes = 1024 * 1024
    private static let requestTimeout: TimeInterval = 10

    // MARK: URL classification

    static func classify(_ value: String) -> Target? {
        guard let dto = SynaraCore.facebookVideoClassifyUrl(rawUrl: value) else {
            return nil
        }
        switch dto {
        case let .share(url):
            return .share(url)
        case let .canonical(id, url):
            return .canonical(id: id, url: url)
        }
    }

    static func normalizedURL(_ value: String) -> String? {
        SynaraCore.facebookVideoNormalizeUrl(rawUrl: value)
    }

    /// The first link of a message when it is a supported Facebook video, reel,
    /// or share link (matching desktop's first-link embed rule).
    static func firstVideoLink(in body: String, html: String? = nil) -> String? {
        guard let first = LinkPreviewPolicy.firstLink(body: body, html: html) else {
            return nil
        }
        let url = first.absoluteString
        return classify(url) == nil ? nil : url
    }

    static func pluginRequestURL(canonicalURL: String) -> URL? {
        var components = URLComponents(string: pluginBaseURL)
        components?.queryItems = [
            URLQueryItem(name: "href", value: canonicalURL),
            URLQueryItem(name: "show_text", value: "true"),
        ]
        return components?.url
    }

    /// Whether `value` is a safe HTTPS URL hosted on `*.fbcdn.net`.
    static func isFbCDN(_ value: String) -> Bool {
        SynaraCore.facebookVideoIsFbcdnUrl(rawUrl: value)
    }

    // MARK: Parsing

    static func parsePluginHTML(
        _ html: String,
        canonicalID: String,
        canonicalURL: String
    ) -> FacebookVideo? {
        SynaraCore.facebookVideoParsePluginHtml(
            html: html,
            canonicalId: canonicalID,
            canonicalUrl: canonicalURL
        )
        .map(FacebookVideo.init(dto:))
    }

    // MARK: Fetching

    /// Production fetch delegates to `synara-embeds` (SSRF-guarded, public-IP
    /// pinned, no proxy/cookies/Referer).
    static func fetch(_ url: String) async -> FacebookVideo? {
        await SynaraCore.facebookVideoFetchEmbed(rawUrl: url).map(FacebookVideo.init(dto:))
    }

    /// Unit-test seam accepting an injected `URLSession` stub; URL validation
    /// and HTML parsing still delegate exclusively to `synara-embeds`.
    static func fetch(_ url: String, session: URLSession) async -> FacebookVideo? {
        guard let target = classify(url) else {
            return nil
        }
        let canonical: (id: String, url: String)
        switch target {
        case let .canonical(id, canonicalURL):
            canonical = (id, canonicalURL)
        case let .share(shareURL):
            guard let resolved = await resolveShareTarget(shareURL, session: session) else {
                return nil
            }
            canonical = resolved
        }

        guard let pluginURL = pluginRequestURL(canonicalURL: canonical.url),
              let html = await fetchPluginHTML(from: pluginURL, session: session)
        else {
            return nil
        }
        return parsePluginHTML(
            html,
            canonicalID: canonical.id,
            canonicalURL: canonical.url
        )
    }

    private static func makeHTMLRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = requestTimeout
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue(previewUserAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func resolveShareTarget(
        _ initialURL: String,
        session: URLSession
    ) async -> (id: String, url: String)? {
        var current = initialURL
        for _ in 0 ..< maxShareRedirects {
            guard RemoteContentURL.isSafeHTTPS(current),
                  let requestURL = URL(string: current)
            else {
                return nil
            }
            let request = makeHTMLRequest(for: requestURL)
            guard let (_, response) = try? await session.bytes(for: request),
                  let http = response as? HTTPURLResponse,
                  (300 ..< 400).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location"),
                  let resolvedURL = URL(string: location, relativeTo: requestURL)?.absoluteURL,
                  let nextTarget = classify(resolvedURL.absoluteString)
            else {
                return nil
            }
            switch nextTarget {
            case let .canonical(id, canonicalURL):
                return (id, canonicalURL)
            case let .share(nextShare):
                guard nextShare != current else { return nil }
                current = nextShare
            }
        }
        return nil
    }

    private static func fetchPluginHTML(from url: URL, session: URLSession) async -> String? {
        guard RemoteContentURL.isSafeHTTPS(url.absoluteString) else {
            return nil
        }
        let request = makeHTMLRequest(for: url)
        guard let (bytes, response) = try? await session.bytes(for: request),
              let http = response as? HTTPURLResponse,
              (200 ..< 300).contains(http.statusCode)
        else {
            return nil
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard contentType.hasPrefix("text/html"),
              http.expectedContentLength <= Int64(maxBodyBytes)
        else {
            return nil
        }
        var data = Data()
        data.reserveCapacity(Int(max(0, min(http.expectedContentLength, Int64(maxBodyBytes)))))
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBodyBytes {
                    return nil
                }
            }
        } catch {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

/// Public Facebook videos cached by normalized URL for this session with a
/// bounded TTL so signed `fbcdn.net` URLs refresh after long idle periods.
actor FacebookVideoStore {
    static let shared = FacebookVideoStore()

    private struct CachedEntry {
        let video: FacebookVideo
        let fetchedAt: Date
    }

    private static let cacheTTL: TimeInterval = 2 * 60 * 60
    private let fetcher: @Sendable (String) async -> FacebookVideo?
    private var videos = BoundedLRUCache<String, CachedEntry>(capacity: 200)
    private var inFlight: [String: Task<FacebookVideo?, Never>] = [:]

    init(fetcher: @escaping @Sendable (String) async -> FacebookVideo? = { await FacebookVideoEmbed.fetch($0) }) {
        self.fetcher = fetcher
    }

    func video(for url: String, force: Bool = false) async -> FacebookVideo? {
        guard let key = FacebookVideoEmbed.normalizedURL(url) else {
            return nil
        }
        let now = Date()
        if force == false,
           let cached = videos.value(forKey: key),
           now.timeIntervalSince(cached.fetchedAt) < Self.cacheTTL
        {
            return cached.video
        }
        if force == false, let task = inFlight[key] {
            return await task.value
        }
        let fetcher = self.fetcher
        let task = Task { await fetcher(key) }
        inFlight[key] = task
        let video = await task.value
        let isLatest = inFlight[key] == task
        if isLatest {
            inFlight[key] = nil
        }
        if isLatest, let video {
            videos.insert(CachedEntry(video: video, fetchedAt: Date()), forKey: key)
        }
        return video
    }
}
