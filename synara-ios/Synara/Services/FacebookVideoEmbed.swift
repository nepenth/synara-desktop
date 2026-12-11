import Foundation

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
}

/// Matches desktop `facebookEmbed.ts` and `desktop_facebook_embed.rs`: finds
/// public Facebook video, reel, and share links, resolves share redirects on
/// allowlisted Facebook hosts, fetches Facebook's lightweight
/// `plugins/video.php` page without cookies, and keeps only validated
/// `*.fbcdn.net` media and card metadata.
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

    private static let facebookHosts: Set<String> = [
        "facebook.com",
        "www.facebook.com",
        "m.facebook.com",
        "mobile.facebook.com",
        "web.facebook.com",
    ]
    private static let fbWatchHosts: Set<String> = [
        "fb.watch",
        "www.fb.watch",
    ]
    private static let pluginBaseURL = "https://www.facebook.com/plugins/video.php"
    /// Generic preview User-Agent matching Core's `PREVIEW_USER_AGENT` so
    /// Facebook never sees the app name or version.
    static let previewUserAgent = "Mozilla/5.0 (compatible; link preview)"
    private static let maxShareRedirects = 2
    private static let maxBodyBytes = 1024 * 1024
    private static let requestTimeout: TimeInterval = 10
    private static let maxTextCharacters = 1000
    private static let maxAuthorCharacters = 120

    private static let numericID = try? NSRegularExpression(pattern: #"^[0-9]{1,25}$"#)
    private static let shareToken = try? NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{1,64}$"#)
    private static let ownerSegment = try? NSRegularExpression(pattern: #"^[A-Za-z0-9._-]{1,100}$"#)
    private static let slugSegment = try? NSRegularExpression(pattern: #"^[A-Za-z0-9._%-]{1,200}$"#)
    private static let imgTagRegex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive])
    private static let authorLinkRegex = try? NSRegularExpression(
        pattern: #"<a\b[^>]*title="([^"]+)"[^>]*href="[^"]*ref=embed_video[^"]*""#,
        options: [.caseInsensitive]
    )
    private static let textHideRegex = try? NSRegularExpression(
        pattern: #"<span\b[^>]*class="text_exposed_hide"[^>]*>.*?</span>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let textLinkRegex = try? NSRegularExpression(
        pattern: #"<span\b[^>]*class="text_exposed_link"[^>]*>.*?</span>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let breakTagRegex = try? NSRegularExpression(
        pattern: #"</p\s*>|<br\s*/?>|</div\s*>"#,
        options: [.caseInsensitive]
    )
    private static let htmlTagRegex = try? NSRegularExpression(
        pattern: #"<[^>]+>"#,
        options: [.dotMatchesLineSeparators]
    )

    // MARK: URL classification

    static func classify(_ value: String) -> Target? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              components.port == nil,
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty,
              let host = components.host?.lowercased()
        else {
            return nil
        }

        let segments = components.path
            .split(separator: "/")
            .map(String.init)
            .filter { $0.isEmpty == false }

        if fbWatchHosts.contains(host) {
            guard segments.count == 1, isShareToken(segments[0]) else {
                return nil
            }
            return .share("https://fb.watch/\(segments[0])/")
        }

        guard facebookHosts.contains(host) else {
            return nil
        }

        if segments.count == 3,
           segments[0] == "share",
           segments[1] == "v" || segments[1] == "r",
           isShareToken(segments[2])
        {
            return .share("https://www.facebook.com/share/\(segments[1])/\(segments[2])/")
        }

        if segments.count == 2,
           segments[0] == "reel" || segments[0] == "reels",
           isNumericID(segments[1])
        {
            return .canonical(id: segments[1], url: "https://www.facebook.com/reel/\(segments[1])/")
        }

        if (segments.count == 1 && (segments[0] == "watch" || segments[0] == "video.php"))
            || (segments.count == 2 && segments[0] == "watch" && segments[1] == "live")
        {
            guard let id = components.queryItems?.first(where: { $0.name == "v" })?.value,
                  isNumericID(id)
            else {
                return nil
            }
            return .canonical(id: id, url: "https://www.facebook.com/watch/?v=\(id)")
        }

        if segments.count == 2, segments[0] == "videos", isNumericID(segments[1]) {
            return .canonical(id: segments[1], url: "https://www.facebook.com/watch/?v=\(segments[1])")
        }

        if segments.count == 3,
           isOwnerSegment(segments[0]),
           segments[1] == "videos",
           isNumericID(segments[2])
        {
            return .canonical(
                id: segments[2],
                url: "https://www.facebook.com/\(segments[0])/videos/\(segments[2])/"
            )
        }

        if segments.count == 4,
           isOwnerSegment(segments[0]),
           segments[1] == "videos",
           isSlugSegment(segments[2]),
           isNumericID(segments[3])
        {
            return .canonical(
                id: segments[3],
                url: "https://www.facebook.com/\(segments[0])/videos/\(segments[3])/"
            )
        }

        return nil
    }

    static func normalizedURL(_ value: String) -> String? {
        classify(value)?.cacheKey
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
        guard let host = RemoteContentURL.safeHost(value) else {
            return false
        }
        return host.hasSuffix(".fbcdn.net") && host.count > ".fbcdn.net".count
    }

    // MARK: Parsing

    static func parsePluginHTML(
        _ html: String,
        canonicalID: String,
        canonicalURL: String
    ) -> FacebookVideo? {
        guard case let .canonical(_, validatedCanonical)? = classify(canonicalURL) else {
            return nil
        }
        let hdSrc = extractJSONStringField(in: html, key: "hd_src").flatMap { isFbCDN($0) ? $0 : nil }
        let sdSrc = extractJSONStringField(in: html, key: "sd_src").flatMap { isFbCDN($0) ? $0 : nil }
        guard let videoSrc = hdSrc ?? sdSrc else {
            return nil
        }

        let id = extractJSONStringField(in: html, key: "video_id")
            .flatMap { isNumericID($0) ? $0 : nil }
            ?? canonicalID

        let rawWidth = extractJSONNumberField(in: html, key: "original_width")
            .flatMap { $0 <= 16_384 ? $0.rounded() : nil }
        let rawHeight = extractJSONNumberField(in: html, key: "original_height")
            .flatMap { $0 <= 16_384 ? $0.rounded() : nil }
        let width: Double?
        let height: Double?
        let aspectRatio: Double?
        if let rawWidth, let rawHeight, rawWidth > 0, rawHeight > 0 {
            let ratio = rawWidth / rawHeight
            if (0.1 ... 10.0).contains(ratio) {
                width = rawWidth
                height = rawHeight
                aspectRatio = ratio
            } else {
                width = nil
                height = nil
                aspectRatio = nil
            }
        } else {
            width = nil
            height = nil
            aspectRatio = extractJSONNumberField(in: html, key: "aspect_ratio")
                .flatMap { (0.1 ... 10.0).contains($0) ? $0 : nil }
        }

        let (posterURL, avatarURL, authorName) = extractImagesAndAuthor(in: html)
        let text = extractCaptionText(in: html)

        return FacebookVideo(
            id: id,
            url: validatedCanonical,
            canonicalURL: validatedCanonical,
            authorName: authorName,
            avatarURL: avatarURL,
            text: text,
            videoSrc: videoSrc,
            posterURL: posterURL,
            width: width,
            height: height,
            aspectRatio: aspectRatio
        )
    }

    // MARK: Fetching

    static func fetch(_ url: String, session: URLSession = RemoteFetch.session) async -> FacebookVideo? {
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
            // Read response headers only without buffering any redirect body.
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

    // MARK: Helpers

    private static func matches(_ regex: NSRegularExpression?, _ value: String) -> Bool {
        guard let regex else { return false }
        let ns = value as NSString
        return regex.firstMatch(in: value, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func isNumericID(_ value: String) -> Bool { matches(numericID, value) }
    private static func isShareToken(_ value: String) -> Bool { matches(shareToken, value) }
    private static func isOwnerSegment(_ value: String) -> Bool { matches(ownerSegment, value) }
    private static func isSlugSegment(_ value: String) -> Bool { matches(slugSegment, value) }

    private static func extractJSONStringField(in html: String, key: String) -> String? {
        let needle = "\"\(key)\":\""
        guard let keyRange = html.range(of: needle) else {
            return nil
        }
        let quoteStart = html.index(before: keyRange.upperBound)
        var cursor = keyRange.upperBound
        var escaped = false
        while cursor < html.endIndex {
            let ch = html[cursor]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                let literal = String(html[quoteStart ... cursor])
                guard let data = literal.data(using: .utf8),
                      let decoded = try? JSONDecoder().decode(String.self, from: data)
                else {
                    return nil
                }
                return decoded.isEmpty ? nil : decoded
            }
            cursor = html.index(after: cursor)
        }
        return nil
    }

    private static func extractJSONNumberField(in html: String, key: String) -> Double? {
        let needle = "\"\(key)\":"
        guard let keyRange = html.range(of: needle) else {
            return nil
        }
        var cursor = keyRange.upperBound
        while cursor < html.endIndex {
            let ch = html[cursor]
            if ch.isASCII && (ch.isNumber || ch == ".") {
                cursor = html.index(after: cursor)
            } else {
                break
            }
        }
        guard cursor > keyRange.upperBound,
              let value = Double(html[keyRange.upperBound ..< cursor]),
              value.isFinite,
              value > 0
        else {
            return nil
        }
        return value
    }

    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var output = ""
        output.reserveCapacity(input.count)
        var index = input.startIndex
        while index < input.endIndex {
            guard let amp = input[index...].firstIndex(of: "&") else {
                output.append(contentsOf: input[index...])
                break
            }
            output.append(contentsOf: input[index ..< amp])
            let searchLimit = input.index(amp, offsetBy: 12, limitedBy: input.endIndex) ?? input.endIndex
            guard let semi = input[amp ..< searchLimit].firstIndex(of: ";") else {
                output.append("&")
                index = input.index(after: amp)
                continue
            }
            let entity = String(input[input.index(after: amp) ..< semi])
            let replacement: String?
            switch entity {
            case "amp": replacement = "&"
            case "lt": replacement = "<"
            case "gt": replacement = ">"
            case "quot": replacement = "\""
            case "apos": replacement = "'"
            case "nbsp": replacement = " "
            default:
                if entity.hasPrefix("#x") || entity.hasPrefix("#X"),
                   let code = UInt32(entity.dropFirst(2), radix: 16),
                   let scalar = UnicodeScalar(code)
                {
                    replacement = String(scalar)
                } else if entity.hasPrefix("#"),
                          let code = UInt32(entity.dropFirst(1), radix: 10),
                          let scalar = UnicodeScalar(code)
                {
                    replacement = String(scalar)
                } else {
                    replacement = nil
                }
            }
            if let replacement {
                output.append(replacement)
                index = input.index(after: semi)
            } else {
                output.append("&")
                index = input.index(after: amp)
            }
        }
        return output
    }

    private static func extractAttribute(_ name: String, from tag: String) -> String? {
        let needle = "\(name)=\""
        guard let startRange = tag.range(of: needle) else {
            return nil
        }
        let valueStart = startRange.upperBound
        guard let valueEnd = tag[valueStart...].firstIndex(of: "\"") else {
            return nil
        }
        return decodeHTMLEntities(String(tag[valueStart ..< valueEnd]))
    }

    private static func extractImagesAndAuthor(
        in html: String
    ) -> (posterURL: String?, avatarURL: String?, authorName: String?) {
        var posterURL: String?
        var avatarURL: String?
        var authorName: String?

        if let imgTagRegex {
            let ns = html as NSString
            let matches = imgTagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                let tag = ns.substring(with: match.range)
                guard let src = extractAttribute("src", from: tag), isFbCDN(src) else {
                    continue
                }
                let ariaLabel = extractAttribute("aria-label", from: tag)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let isAvatar = tag.contains("role=\"img\"") && (ariaLabel?.isEmpty == false)
                if isAvatar {
                    if avatarURL == nil { avatarURL = src }
                    if authorName == nil { authorName = ariaLabel }
                } else if posterURL == nil, isChromeAsset(src) == false {
                    posterURL = src
                }
            }
        }

        if authorName == nil, let authorLinkRegex {
            let ns = html as NSString
            if let match = authorLinkRegex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1
            {
                let candidate = decodeHTMLEntities(ns.substring(with: match.range(at: 1)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.isEmpty == false {
                    authorName = candidate
                }
            }
        }

        return (
            posterURL,
            avatarURL,
            authorName.map { clipCharacters($0, maxCount: maxAuthorCharacters) }
        )
    }

    private static func isChromeAsset(_ url: String) -> Bool {
        if url.contains("/images/emoji.php/") || url.contains("/rsrc.php/") {
            return true
        }
        return RemoteContentURL.safeHost(url)?.hasPrefix("static.") == true
    }

    private static func extractBalancedDivInner(in html: String, marker: String) -> String? {
        guard let markerRange = html.range(of: marker),
              let openClose = html[markerRange.lowerBound...].firstIndex(of: ">")
        else {
            return nil
        }
        let contentStart = html.index(after: openClose)
        var depth = 1
        var cursor = contentStart
        while cursor < html.endIndex {
            guard let tagStart = html[cursor...].firstIndex(of: "<") else {
                break
            }
            let slice = html[tagStart...]
            if slice.hasPrefix("<div") {
                let afterDiv = html.index(tagStart, offsetBy: 4, limitedBy: html.endIndex) ?? html.endIndex
                if afterDiv < html.endIndex {
                    let nextChar = html[afterDiv]
                    if nextChar == ">" || nextChar.isWhitespace {
                        depth += 1
                        cursor = afterDiv
                        continue
                    }
                }
            } else if slice.hasPrefix("</div>") {
                depth -= 1
                if depth == 0 {
                    return String(html[contentStart ..< tagStart])
                }
                cursor = html.index(tagStart, offsetBy: 6, limitedBy: html.endIndex) ?? html.endIndex
                continue
            }
            cursor = html.index(after: tagStart)
        }
        return nil
    }

    private static func extractCaptionText(in html: String) -> String {
        guard let raw = extractBalancedDivInner(in: html, marker: "class=\"text_exposed_root\"")
            ?? extractBalancedDivInner(in: html, marker: "userContent")
        else {
            return ""
        }
        var cleaned = replaceAll(textHideRegex, in: raw, with: "")
        cleaned = replaceAll(textLinkRegex, in: cleaned, with: "")
        cleaned = replaceAll(breakTagRegex, in: cleaned, with: "\n")
        cleaned = replaceAll(htmlTagRegex, in: cleaned, with: "")
        let decoded = decodeHTMLEntities(cleaned)

        var lines: [String] = []
        for rawLine in decoded.components(separatedBy: .newlines) {
            let collapsed = rawLine
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
            if collapsed.isEmpty {
                if lines.last?.isEmpty == false {
                    lines.append("")
                }
            } else {
                lines.append(collapsed)
            }
        }
        while lines.last?.isEmpty == true {
            lines.removeLast()
        }
        return clipCharacters(lines.joined(separator: "\n"), maxCount: maxTextCharacters)
    }

    private static func replaceAll(
        _ regex: NSRegularExpression?,
        in value: String,
        with template: String
    ) -> String {
        guard let regex else { return value }
        let ns = value as NSString
        return regex.stringByReplacingMatches(
            in: value,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: template
        )
    }

    private static func clipCharacters(_ value: String, maxCount: Int) -> String {
        guard value.count > maxCount else { return value }
        return String(value.prefix(maxCount)) + "…"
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
