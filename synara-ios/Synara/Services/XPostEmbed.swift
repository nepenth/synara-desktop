import Foundation
import SynaraCore

/// One photo, video or GIF of an X post. X's "GIFs" are short MP4s.
enum XPostMedia: Equatable, Hashable {
    case photo(url: String, width: Double?, height: Double?)
    case video(src: String, poster: String?, width: Double?, height: Double?)
    case gif(src: String, poster: String?, width: Double?, height: Double?)

    var aspectRatio: Double? {
        let size: (Double?, Double?)
        switch self {
        case let .photo(_, width, height),
             let .video(_, _, width, height),
             let .gif(_, _, width, height):
            size = (width, height)
        }
        guard let width = size.0, let height = size.1, width > 0, height > 0 else {
            return nil
        }
        return width / height
    }

    var isPhoto: Bool {
        if case .photo = self { return true }
        return false
    }
}

struct XPost: Equatable {
    let id: String
    let url: String
    let authorName: String
    let authorHandle: String
    let avatarURL: String?
    let text: String
    let createdAt: String?
    let media: [XPostMedia]

    /// What the card draws: up to four photos, or the one video.
    var cardMedia: [XPostMedia] {
        Array(media.prefix(media.first?.isPhoto == true ? 4 : 1))
    }

    fileprivate init(dto: XPostEmbedDto) {
        self.id = dto.id
        self.url = dto.url
        self.authorName = dto.authorName
        self.authorHandle = dto.authorHandle
        self.avatarURL = dto.avatarUrl
        self.text = dto.text
        self.createdAt = dto.createdAt
        self.media = dto.media.map { item in
            switch item.kind {
            case .photo:
                return .photo(url: item.url, width: item.width, height: item.height)
            case .video:
                return .video(src: item.url, poster: item.posterUrl, width: item.width, height: item.height)
            case .gif:
                return .gif(src: item.url, poster: item.posterUrl, width: item.width, height: item.height)
            }
        }
    }
}

/// Thin Swift projection over shared `synara-embeds` Rust logic exposed by
/// `SynaraCore`: URL classification, token derivation, syndication JSON parsing,
/// CDN pinning, and SSRF-guarded production fetching all live in Rust.
enum XPostEmbed {
    static let videoHost = "video.twimg.com"
    static let imageHost = "pbs.twimg.com"
    static let syndicationURL = "https://cdn.syndication.twimg.com/tweet-result"
    private static let maxBodyBytes = 1024 * 1024
    private static let requestTimeout: TimeInterval = 10

    /// The post id of an x.com or twitter.com status link.
    static func statusID(_ value: String) -> String? {
        SynaraCore.xPostExtractTarget(rawUrl: value)?.id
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

    /// The token X's embed endpoint expects, derived by `synara-embeds`.
    static func syndicationToken(_ id: String) -> String {
        SynaraCore.xPostDeriveToken(id: id)
    }

    static func syndicationRequestURL(id: String, token: String) -> URL? {
        SynaraCore.xPostSyndicationUrl(id: id, token: token).flatMap(URL.init(string:))
    }

    static func javaScriptRadixString(_ input: Double, radix: Int) -> String {
        guard radix >= 0, let value = UInt32(exactly: radix) else { return "NaN" }
        return SynaraCore.xPostJsRadixString(input: input, radix: value)
    }

    // MARK: Parsing

    static func parse(_ json: Any, url: String) -> XPost? {
        guard JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json),
              let raw = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return parseJSONString(raw, url: url)
    }

    static func parseJSONString(_ raw: String, url: String) -> XPost? {
        SynaraCore.xPostParseSyndicationJson(rawJson: raw, canonicalUrl: url).map(XPost.init(dto:))
    }

    // MARK: Fetching

    /// Production fetch delegates to `synara-embeds` (SSRF-guarded, public-IP
    /// pinned, no proxy/cookies/Referer).
    static func fetch(_ url: String) async -> XPost? {
        await SynaraCore.xPostFetchEmbed(rawUrl: url).map(XPost.init(dto:))
    }

    /// Unit-test seam accepting an injected `URLSession` stub; parsing still
    /// delegates exclusively to `synara-embeds`.
    static func fetch(_ url: String, session: URLSession) async -> XPost? {
        guard let target = SynaraCore.xPostExtractTarget(rawUrl: url),
              let requestURL = syndicationRequestURL(id: target.id, token: target.token),
              let data = try? await RemoteFetch.data(
                  from: requestURL,
                  maxBytes: maxBodyBytes,
                  accept: "application/json",
                  acceptedTypes: ["application/json"],
                  timeout: requestTimeout,
                  session: session
              ),
              let raw = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return parseJSONString(raw, url: url)
    }
}

/// Posts by id for this session, so scrolling past a link never refetches
/// it. A failed fetch may succeed later, so only parsed posts stay.
actor XPostStore {
    static let shared = XPostStore()

    private var posts = BoundedLRUCache<String, XPost>(capacity: 200)
    private var inFlight: [String: Task<XPost?, Never>] = [:]

    func post(for url: String) async -> XPost? {
        guard let id = XPostEmbed.statusID(url) else {
            return nil
        }
        if let cached = posts.value(forKey: id) {
            return cached
        }
        if let task = inFlight[id] {
            return await task.value
        }
        let task = Task { await XPostEmbed.fetch(url) }
        inFlight[id] = task
        let post = await task.value
        inFlight[id] = nil
        if let post {
            posts.insert(post, forKey: id)
        }
        return post
    }
}
