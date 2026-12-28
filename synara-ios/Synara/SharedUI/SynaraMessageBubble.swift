import SwiftUI

enum SynaraMessageBubbleAlignment {
    case own
    case other
}

enum SynaraMessageBubbleVariant {
    case standard
    case agent
    /// An agent request that needs a decision: one neutral plane with a
    /// softened critical edge, so the risk reads once.
    case critical
    case encrypted
}

struct SynaraMessageBubble<Content: View>: View {
    let alignment: SynaraMessageBubbleAlignment
    let variant: SynaraMessageBubbleVariant
    var depth: SynaraDepthLevel = SynaraSurfaceDepthRole.standardMessage
    let isGrouped: Bool
    let showsBackground: Bool
    let deliveryStatus: TimelineDeliveryStatus?
    var statusEventID: String? = nil
    var onRetryFailedSend: (() -> Void)? = nil
    /// Discard for a failed own message; shown beside Retry, or alone when
    /// the cause cannot succeed on retry (too large, not joined).
    var onDiscardFailedSend: (() -> Void)? = nil
    /// SDK authenticity shield for a message in an encrypted room.
    var encryptionShield: TimelineEncryptionShield? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        // Status never covers text: the clock, check and spinner sit in a
        // reserved trailing lane, and Retry / Discard get a row of their own.
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            content()
                .padding(.trailing, statusLane.reservesTrailingLane ? trailingLaneInset : 0)
            if statusLane.showsFailedRow {
                deliveryStatusIndicator
            }
        }
        .padding(showsBackground ? SynaraSpacing.small : 0)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .background {
            if showsBackground {
                bubbleShape
                    .fill(resolvedFillColor)
            }
        }
        .modifier(SynaraMessageBubbleClipModifier(showsBackground: showsBackground, shape: bubbleShape))
        .synaraDepth(
            showsBackground ? depth : .content,
            shape: bubbleShape,
            boundaryColor: boundaryColor
        )
        .opacity(deliveryStatusOpacity)
        .overlay(alignment: .bottomTrailing) {
            if statusLane.showsCompactIndicator {
                deliveryStatusIndicator
                    .frame(
                        width: SynaraMessageBubbleMetrics.statusIndicatorSize,
                        height: SynaraMessageBubbleMetrics.statusIndicatorSize
                    )
                    .padding(SynaraSpacing.xSmall)
            }
        }
        .overlay(alignment: .topTrailing) {
            encryptionShieldBadge
                .frame(
                    width: SynaraMessageBubbleMetrics.statusIndicatorSize,
                    height: SynaraMessageBubbleMetrics.statusIndicatorSize
                )
                .padding(SynaraSpacing.xSmall)
        }
    }

    private var statusLane: SynaraMessageBubbleStatusLane {
        SynaraMessageBubbleMetrics.statusLane(
            deliveryStatus: deliveryStatus,
            alignment: alignment,
            hasEncryptionShield: encryptionShield != nil
        )
    }

    /// Text stops short of the indicators, which sit `xSmall` in from the
    /// bubble edge while the content sits `small` in.
    private var trailingLaneInset: CGFloat {
        SynaraMessageBubbleMetrics.trailingLaneInset(contentPadding: showsBackground ? SynaraSpacing.small : 0)
    }

    @ViewBuilder
    private var encryptionShieldBadge: some View {
        if let encryptionShield {
            Image(systemName: encryptionShield.systemImageName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(
                    encryptionShield.tone == .red ? SynaraColor.critical : SynaraColor.secondaryText
                )
                .accessibilityLabel(encryptionShield.label)
                .accessibilityIdentifier(statusIdentifier("TimelineItemShield"))
                .help(encryptionShield.label)
        }
    }

    private var deliveryStatusOpacity: Double {
        switch deliveryStatus {
        case .sending, .queued:
            return 0.72
        default:
            return 1
        }
    }

    @ViewBuilder
    private var deliveryStatusIndicator: some View {
        switch deliveryStatus {
        case .sending where alignment == .own:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Sending")
                .accessibilityIdentifier(statusIdentifier("TimelineItemSending"))
                .allowsHitTesting(false)
        case .queued where alignment == .own:
            Image(systemName: "clock")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityLabel("Queued")
                .accessibilityIdentifier(statusIdentifier("TimelineItemQueued"))
                .allowsHitTesting(false)
        case .sent where alignment == .own:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityLabel("Sent")
                .allowsHitTesting(false)
        case .failed where alignment == .own:
            HStack(spacing: SynaraSpacing.xSmall) {
                if onRetryFailedSend != nil || onDiscardFailedSend == nil {
                    retryChip
                }
                if let onDiscardFailedSend {
                    discardChip(onDiscardFailedSend)
                }
            }
        default:
            EmptyView()
        }
    }

    private func discardChip(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Discard", systemImage: "trash")
                .font(SynaraTypography.chipLabel)
                .foregroundStyle(SynaraColor.secondaryText)
                .padding(.horizontal, SynaraSpacing.small)
                .padding(.vertical, SynaraSpacing.xSmall)
                .background(SynaraColor.secondaryText.opacity(0.12))
                .clipShape(Capsule())
                .frame(minHeight: SynaraHitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Discard unsent message")
        .accessibilityIdentifier(statusIdentifier("TimelineItemDiscard"))
    }

    @ViewBuilder
    private var retryChip: some View {
        let chip = Label("Retry", systemImage: "arrow.clockwise")
            .font(SynaraTypography.chipLabel)
            .foregroundStyle(SynaraColor.criticalText)
            .padding(.horizontal, SynaraSpacing.small)
            .padding(.vertical, SynaraSpacing.xSmall)
            .background(SynaraColor.critical.opacity(0.12))
            .clipShape(Capsule())

        if let onRetryFailedSend {
            Button(action: onRetryFailedSend) {
                chip
                    .frame(minHeight: SynaraHitTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Failed to send. Tap to retry.")
            .accessibilityIdentifier(statusIdentifier("TimelineItemRetry"))
        } else {
            chip
                .accessibilityLabel("Failed to send. Tap to retry.")
                .accessibilityIdentifier(statusIdentifier("TimelineItemRetry"))
                .allowsHitTesting(false)
        }
    }

    private func statusIdentifier(_ prefix: String) -> String {
        if let statusEventID, statusEventID.isEmpty == false {
            return "\(prefix)-\(statusEventID)"
        }
        return prefix
    }

    private var frameAlignment: Alignment {
        SynaraMessageBubbleMetrics.usesLeadingContentColumn(alignment: alignment)
            ? .leading
            : .trailing
    }

    private var bubbleShape: UnevenRoundedRectangle {
        let corners = SynaraMessageBubbleMetrics.cornerRadii(
            alignment: alignment,
            isGrouped: isGrouped
        )
        return UnevenRoundedRectangle(
            topLeadingRadius: corners.topLeading,
            bottomLeadingRadius: corners.bottomLeading,
            bottomTrailingRadius: corners.bottomTrailing,
            topTrailingRadius: corners.topTrailing,
            style: .continuous
        )
    }

    private var fillColor: Color {
        switch variant {
        case .standard:
            switch alignment {
            case .own:
                return SynaraColor.accent.opacity(0.12)
            case .other:
                return SynaraColor.secondarySurface
            }
        case .agent:
            return SynaraColor.agent.opacity(0.08)
        case .critical:
            return SynaraColor.secondarySurface
        case .encrypted:
            return SynaraColor.mutedControl.opacity(0.55)
        }
    }

    private var resolvedFillColor: Color {
        guard reduceTransparency else {
            return fillColor
        }

        switch variant {
        case .standard:
            return alignment == .own ? SynaraColor.elevatedSurface : SynaraColor.secondarySurface
        case .agent:
            return SynaraColor.agentReviewSurface
        case .critical:
            return SynaraColor.secondarySurface
        case .encrypted:
            return SynaraColor.mutedControl
        }
    }

    private var boundaryColor: Color {
        switch variant {
        case .standard:
            switch alignment {
            case .own:
                return SynaraColor.accent
            case .other:
                return SynaraColor.separator
            }
        case .agent:
            return SynaraColor.agent
        case .critical:
            return SynaraColor.critical.opacity(0.6)
        case .encrypted:
            return SynaraColor.separator
        }
    }

}

enum SynaraMessageBubbleStatusLane: Equatable {
    case none
    /// Encryption shield at the top-trailing corner; no delivery status.
    case shieldOnly
    /// Clock, spinner or check at the bottom-trailing corner.
    case compactTrailing
    /// Retry / Discard chips on their own row under the content.
    case failedRow
    case failedRowWithShield

    var reservesTrailingLane: Bool {
        self == .shieldOnly || self == .compactTrailing || self == .failedRowWithShield
    }

    var showsCompactIndicator: Bool {
        self == .compactTrailing
    }

    var showsFailedRow: Bool {
        self == .failedRow || self == .failedRowWithShield
    }
}

enum SynaraMessageBubbleMetrics {
    static let largeRadius: CGFloat = 16
    static let groupedRadius: CGFloat = 6

    struct CornerRadii: Equatable {
        let topLeading: CGFloat
        let bottomLeading: CGFloat
        let bottomTrailing: CGFloat
        let topTrailing: CGFloat
    }

    static func usesLeadingContentColumn(alignment _: SynaraMessageBubbleAlignment) -> Bool {
        true
    }

    /// The box the clock, check, spinner and shield are drawn in.
    static let statusIndicatorSize: CGFloat = 16

    /// Where a bubble shows its delivery status. Own messages only; the
    /// shield shares the trailing lane at the top corner.
    static func statusLane(
        deliveryStatus: TimelineDeliveryStatus?,
        alignment: SynaraMessageBubbleAlignment,
        hasEncryptionShield: Bool
    ) -> SynaraMessageBubbleStatusLane {
        if alignment == .own {
            switch deliveryStatus {
            case .sending, .queued, .sent:
                return .compactTrailing
            case .failed:
                return hasEncryptionShield ? .failedRowWithShield : .failedRow
            default:
                break
            }
        }
        return hasEncryptionShield ? .shieldOnly : .none
    }

    /// Extra trailing inset for content so it ends before an indicator that
    /// sits `xSmall` in from the bubble edge, with an `xSmall` gap.
    static func trailingLaneInset(contentPadding: CGFloat) -> CGFloat {
        max(0, SynaraSpacing.xSmall + statusIndicatorSize + SynaraSpacing.xSmall - contentPadding)
    }

    static func cornerRadii(
        alignment: SynaraMessageBubbleAlignment,
        isGrouped: Bool
    ) -> CornerRadii {
        guard isGrouped else {
            return CornerRadii(
                topLeading: largeRadius,
                bottomLeading: largeRadius,
                bottomTrailing: largeRadius,
                topTrailing: largeRadius
            )
        }

        return CornerRadii(
            topLeading: groupedRadius,
            bottomLeading: groupedRadius,
            bottomTrailing: largeRadius,
            topTrailing: largeRadius
        )
    }
}

private struct SynaraMessageBubbleClipModifier: ViewModifier {
    let showsBackground: Bool
    let shape: UnevenRoundedRectangle

    func body(content: Content) -> some View {
        if showsBackground {
            content.clipShape(shape)
        } else {
            content
        }
    }
}

/// Bare web links and email addresses in a plain-text body, made tappable.
/// HTML bodies keep the links their sender wrote.
enum SynaraPlainTextLinks {
    static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let cache: NSCache<NSString, CachedText> = {
        let cache = NSCache<NSString, CachedText>()
        cache.countLimit = 512
        return cache
    }()

    private final class CachedText {
        let value: AttributedString

        init(_ value: AttributedString) {
            self.value = value
        }
    }

    /// The links in `text`, in order, as (UTF-16 range, URL).
    static func links(in text: String) -> [(range: NSRange, url: URL)] {
        guard let detector, text.isEmpty == false else {
            return []
        }
        let ns = text as NSString
        let matches = detector.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.compactMap { match in
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(),
                  allowedSchemes.contains(scheme),
                  scheme == "mailto" || isIntendedLink(ns.substring(with: match.range), in: ns, at: match.range.location)
            else {
                return nil
            }
            return (match.range, url)
        }
    }

    /// Endings that are real top-level domains but, written bare, almost
    /// always name a file (`README.md`, `setup.py`). Desktop uses the same list.
    static let fileLikeBareTLDs: Set<String> = ["md", "py", "rs", "sh", "zip", "mov"]

    /// Whether the text before `location` ends in a Matrix ID's sigil and
    /// localpart with its colon: `@alex:`, `#general:`, `!room:`, `$event:`,
    /// `+group:`. What follows is the ID's server name. A formatted mention's
    /// plain body spells the user ID out, and its server name was linked and
    /// given a preview card.
    static func followsMatrixIdentifierLocalpart(in text: NSString, at location: Int) -> Bool {
        guard location > 1, text.character(at: location - 1) == 0x3A else {
            return false
        }
        // A localpart is at most 255 bytes; look no further back.
        let start = max(0, location - 257)
        let before = text.substring(with: NSRange(location: start, length: location - start))
        return before.range(
            of: #"(?:^|[^\p{L}\p{N}])[@#!+$][^\s:]+:$"#,
            options: .regularExpression
        ) != nil
    }

    /// Whether a detected web address is one a reader meant: not a piece of a
    /// longer word, path or file name (`/Users/me/README_SUBMISSION.md` once
    /// linked `SUBMISSION.md`), and not a bare file name with a file-like ending.
    static func isIntendedLink(_ written: String, in text: NSString, at location: Int) -> Bool {
        // The server name of a Matrix ID (`@alex:example.org`) is not a link.
        if written.contains("://") == false, followsMatrixIdentifierLocalpart(in: text, at: location) {
            return false
        }
        // Written with a scheme (`...https://example.org`), it is meant as a link.
        if written.lowercased().range(of: "^[a-z][a-z0-9+.-]*:", options: .regularExpression) != nil {
            return true
        }
        if location > 0 {
            let before = text.substring(with: NSRange(location: location - 1, length: 1))
            if before.unicodeScalars.contains(where: { scalar in
                CharacterSet.alphanumerics.contains(scalar) || "_-./\\~".unicodeScalars.contains(scalar)
            }) {
                return false
            }
        }
        let lowered = written.lowercased()
        if lowered.range(of: "^[a-z][a-z0-9+.-]*:", options: .regularExpression) != nil || lowered.hasPrefix("www.") {
            return true
        }
        let host = lowered.split(whereSeparator: { "/?#:".contains($0) }).first.map(String.init) ?? lowered
        let tld = host.split(separator: ".").last.map(String.init) ?? ""
        return fileLikeBareTLDs.contains(tld) == false
    }

    /// `text` with a `.link` on each detected link, and with a long bare
    /// address shown as its short label when `shortensLinks`; cached by body.
    static func attributedText(_ text: String, shortensLinks: Bool = false) -> AttributedString {
        let key = "\(shortensLinks ? "s" : "f")\(text)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
        }
        var attributed = AttributedString(text)
        // Last link first, so a shortened label leaves earlier ranges valid.
        for link in links(in: text).reversed() {
            guard let stringRange = Range(link.range, in: text),
                  let lower = AttributedString.Index(stringRange.lowerBound, within: attributed),
                  let upper = AttributedString.Index(stringRange.upperBound, within: attributed)
            else {
                continue
            }
            if shortensLinks, let label = SynaraShortLinks.label(text: String(text[stringRange]), url: link.url) {
                var replacement = AttributedString(label)
                replacement.link = link.url
                attributed.replaceSubrange(lower ..< upper, with: replacement)
            } else {
                attributed[lower ..< upper].link = link.url
            }
        }
        cache.setObject(CachedText(attributed), forKey: key)
        return attributed
    }
}

/// A long web address written out as a link's own text, shown short: the site
/// (never cut, so the reader always sees where it goes), then as much of the
/// path as fits. The query and fragment, mostly tracking, are left out and
/// marked with an ellipsis. The link still opens the whole address. Matches
/// desktop's `shortLinkLabel`.
enum SynaraShortLinks {
    static let maxLength = 50
    static let settingKey = "synara.settings.shortenLinks"

    /// The short label, or nil when the link keeps its text: written words, a
    /// short address, or anything but a plain http(s) address.
    static func label(text: String, url: URL) -> String? {
        let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard shown.count > maxLength,
              withoutScheme(shown).lowercased() == withoutScheme(url.absoluteString).lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              var host = components.host, host.isEmpty == false
        else {
            return nil
        }
        if host.lowercased().hasPrefix("www.") {
            host.removeFirst(4)
        }
        if let port = components.port {
            host += ":\(port)"
        }
        let segments = components.percentEncodedPath.split(separator: "/").map(String.init)
        let dropped = (components.percentEncodedQuery?.isEmpty == false)
            || (components.percentEncodedFragment?.isEmpty == false)
        let full = segments.isEmpty ? host : "\(host)/\(segments.joined(separator: "/"))"
        var label = full
        if full.count > maxLength, let last = segments.last {
            let prefix = segments.count > 1 ? "\(host)/…/" : "\(host)/"
            // A site too long to leave room for the path shows alone.
            label = maxLength - 1 - prefix.count < 8
                ? "\(host)/…"
                : cut("\(prefix)\(last)", keep: prefix.count + 1)
        }
        if dropped, label.hasSuffix("…") == false {
            label += "…"
        }
        return label
    }

    private static func withoutScheme(_ value: String) -> String {
        guard let range = value.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) else {
            return value
        }
        return String(value[range.upperBound...])
    }

    /// `value` cut to `maxLength` with an ellipsis, at a word break in the last
    /// few characters when there is one, never before `keep` characters.
    private static func cut(_ value: String, keep: Int) -> String {
        let chars = Array(value)
        guard chars.count > maxLength else {
            return value
        }
        let breaks: Set<Character> = ["-", "_", ".", "~", "/"]
        var end = maxLength - 1
        var index = end - 1
        while index >= max(keep, end - 12) {
            if breaks.contains(chars[index]) {
                end = index + 1
                break
            }
            index -= 1
        }
        return String(chars[..<end]) + "…"
    }
}

/// What a link in a sender's formatted message may open, and where it really
/// goes. A sender writes both a link's text and its address, so
/// `<a href="https://evil.example">https://bank.example</a>` reads as the
/// bank. Matches desktop's `isNativeOpenableHref` and `nativeLinkHostMismatch`.
enum SynaraLinkHostHint {
    /// The schemes a tap on message text may open: web and mail (matrix.to
    /// is https). `ftp:`, `magnet:` and app schemes would hand a sender's
    /// address to whichever app claims them.
    static let openableSchemes: Set<String> = ["http", "https", "mailto"]

    static func isOpenable(_ url: URL) -> Bool {
        url.scheme.map { openableSchemes.contains($0.lowercased()) } ?? false
    }

    /// Endings common enough that a bare `name.ending` among other words
    /// reads as a site ("bank.com sign in"). Endings that are mostly file
    /// types or product names (`.js`, `.md`, `.py`, `.rs`, `.sh`) are left out.
    static let commonSiteEndings: Set<String> = Set(
        ("com org net edu gov mil int io co app dev ai me info biz xyz online site "
            + "bank us uk ca au de fr es it nl ch at be se no dk fi ie pl pt cz eu ru jp cn in br mx")
            .split(separator: " ").map(String.init)
    )

    /// An address written with its scheme, anywhere in the text.
    private static let writtenWebAddress = try? NSRegularExpression(
        pattern: #"https?://\S*"#,
        options: [.caseInsensitive]
    )
    /// A bare host (any script), with an optional port, path, query or
    /// fragment: (labels)(ending)(port)(rest).
    private static let bareAddress = try? NSRegularExpression(
        pattern: #"^((?:[\p{L}\p{N}-]+\.)+)(\p{L}{2,}|xn--[a-z0-9-]+)\.?(:[0-9]+)?([/?#]\S*)?\z"#,
        options: [.caseInsensitive]
    )
    private static let surroundingPunctuation = try? NSRegularExpression(
        pattern: #"^[(<\["']+|[)>\]"',;:!?]+\z"#
    )

    /// The host a web address opens, lowercased, in its ASCII form, without
    /// a trailing dot or a leading `www.`; nil for anything but http(s).
    static func host(of value: String) -> String? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var host = components.encodedHost?.lowercased()
        else {
            return nil
        }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        if host.hasPrefix("www.") {
            host.removeFirst(4)
        }
        return host.isEmpty ? nil : host
    }

    /// The real destination host when a link's visible text is itself a web
    /// address for a different host. Nil when the text is ordinary words or
    /// names the same host.
    static func mismatchedHost(text: String, href: String) -> String? {
        guard let destination = host(of: href) else {
            return nil
        }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where isInvisible(scalar) == false {
            // Dots other scripts write, which a browser reads as the host's dots.
            scalars.append([0x3002, 0xFF0E, 0xFF61].contains(scalar.value) ? "." : scalar)
        }
        let shown = trimmed(String(scalars))
        // An address written with its scheme counts wherever it stands in the
        // text. One that does not parse still reads as an address to the
        // person, so the real host is named.
        if let written = firstMatch(writtenWebAddress, in: shown) {
            return host(of: written) == destination ? nil : destination
        }
        // The whole text as one bare address, with any ending; else a word
        // among other words that reads as one.
        guard let bare = bareAddressParts(shown) != nil ? shown : bareAddressAmongWords(shown) else {
            return nil
        }
        return host(of: "https://" + strippingPunctuation(bare)) == destination ? nil : destination
    }

    /// Zero-width and direction marks, which hide inside a look-alike address.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00AD, 0x061C, 0x200B ... 0x200F, 0x202A ... 0x202E, 0x2060 ... 0x2069, 0xFEFF:
            return true
        default:
            return false
        }
    }

    private static func trimmed(_ value: String) -> String {
        var scalars = Substring(value).unicodeScalars
        while let first = scalars.first, first.properties.isWhitespace {
            scalars.removeFirst()
        }
        while let last = scalars.last, last.properties.isWhitespace {
            scalars.removeLast()
        }
        return String(scalars)
    }

    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> String? {
        let ns = text as NSString
        guard let match = regex?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return ns.substring(with: match.range)
    }

    private static func strippingPunctuation(_ word: String) -> String {
        guard let surroundingPunctuation else {
            return word
        }
        let ns = word as NSString
        return surroundingPunctuation.stringByReplacingMatches(
            in: word,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
    }

    private static func bareAddressParts(
        _ candidate: String
    ) -> (labels: String, ending: String, port: String?, rest: String?)? {
        let ns = candidate as NSString
        guard let match = bareAddress?.firstMatch(in: candidate, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges == 5
        else {
            return nil
        }
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        guard let labels = group(1), let ending = group(2) else {
            return nil
        }
        return (labels, ending, group(3), group(4))
    }

    /// A word among other words that reads as a web address without its
    /// scheme: it has a port, path or query, starts with `www.`, or ends in a
    /// common site ending. "Node.js docs" and "README.md" are not;
    /// "bank.example/login now" and "bank.com sign in" are.
    private static func bareAddressAmongWords(_ shown: String) -> String? {
        let words = shown.unicodeScalars
            .split(whereSeparator: { $0.properties.isWhitespace })
            .map { String(String.UnicodeScalarView($0)) }
        return words.first { word in
            guard let parts = bareAddressParts(strippingPunctuation(word)) else {
                return false
            }
            return parts.port != nil
                || (parts.rest.map { $0.count > 1 } ?? false)
                || parts.labels.lowercased().hasPrefix("www.")
                || commonSiteEndings.contains(parts.ending.lowercased())
        }
    }
}

private func synaraMessageBubbleTextColor(for variant: SynaraMessageBubbleVariant) -> Color {
    switch variant {
    case .standard, .agent, .critical:
        return SynaraColor.primaryText
    case .encrypted:
        return SynaraColor.secondaryText
    }
}

extension SynaraMessageBubble where Content == AnyView {
    init(
        text: String,
        /// A quiet marker after the body, such as "(edited)".
        trailingMarker: String? = nil,
        alignment: SynaraMessageBubbleAlignment,
        variant: SynaraMessageBubbleVariant = .standard,
        isGrouped: Bool = false,
        showsBackground: Bool = SynaraSurfaceDepthRole.standardMessageShowsBackground,
        deliveryStatus: TimelineDeliveryStatus? = nil,
        statusEventID: String? = nil,
        onRetryFailedSend: (() -> Void)? = nil,
        onDiscardFailedSend: (() -> Void)? = nil,
        encryptionShield: TimelineEncryptionShield? = nil,
        shortensLinks: Bool = false
    ) {
        self.alignment = alignment
        self.variant = variant
        self.isGrouped = isGrouped
        self.showsBackground = showsBackground
        self.deliveryStatus = deliveryStatus
        self.statusEventID = statusEventID
        self.onRetryFailedSend = onRetryFailedSend
        self.onDiscardFailedSend = onDiscardFailedSend
        self.encryptionShield = encryptionShield
        self.content = {
            var body = Text(SynaraPlainTextLinks.attributedText(text, shortensLinks: shortensLinks))
            if let trailingMarker {
                body = body + Text(" ") + Text(trailingMarker)
                    .font(SynaraTypography.messageMeta)
                    .foregroundColor(SynaraColor.tertiaryText)
            }
            return AnyView(
                body
                    .font(SynaraTypography.messageBody)
                    .foregroundStyle(synaraMessageBubbleTextColor(for: variant))
                    .lineSpacing(SynaraTypography.messageLineSpacing)
                    .lineLimit(nil)
                    .frame(
                        maxWidth: .infinity,
                        alignment: SynaraMessageBubbleMetrics.usesLeadingContentColumn(alignment: alignment)
                            ? .leading
                            : .trailing
                    )
                    .fixedSize(horizontal: false, vertical: true)
            )
        }
    }
}
