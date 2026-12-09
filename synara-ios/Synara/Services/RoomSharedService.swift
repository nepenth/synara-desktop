import Foundation
import SynaraCore

/// How far back the Links & Files list looks. Ranges end now.
enum RoomSharedRange: String, CaseIterable, Identifiable, Equatable {
    case week
    case month
    case quarter
    case year
    case all

    static let `default`: RoomSharedRange = .month

    var id: String { rawValue }

    /// Calendar days, today included; none for the whole history.
    var days: Int? {
        switch self {
        case .week: return 7
        case .month: return 30
        case .quarter: return 90
        case .year: return 365
        case .all: return nil
        }
    }

    var title: String {
        switch self {
        case .week: return String(localized: "7 days")
        case .month: return String(localized: "30 days")
        case .quarter: return String(localized: "3 months")
        case .year: return String(localized: "1 year")
        case .all: return String(localized: "All time")
        }
    }

    /// The range's first moment in epoch milliseconds: local midnight
    /// `days - 1` days ago, or 0 for all time.
    func fromTimestamp(now: Date = Date(), calendar: Calendar = .current) -> UInt64 {
        guard let days else { return 0 }
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        return UInt64(max(0, start.timeIntervalSince1970 * 1000))
    }
}

/// Which rows the list shows. A captioned photo with a link in it is both a
/// link and media.
enum RoomSharedKind: String, CaseIterable, Identifiable, Equatable {
    case all
    case links
    case media
    case files

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return String(localized: "All")
        case .links: return String(localized: "Links")
        case .media: return String(localized: "Media")
        case .files: return String(localized: "Files")
        }
    }

    func includes(_ item: RoomSharedItem) -> Bool {
        switch self {
        case .all:
            return true
        case .links:
            return item.links.isEmpty == false
        case .media:
            return item.attachment?.kind == .image || item.attachment?.kind == .video
        case .files:
            return item.attachment?.kind == .audio || item.attachment?.kind == .file
        }
    }
}

struct RoomSharedAttachment: Equatable {
    enum Kind: Equatable {
        case image
        case video
        case audio
        case file
    }

    let kind: Kind
    let filename: String
    let size: UInt64?
    let mimeType: String?
    let durationMs: UInt64?
    /// Opaque Core media handle for a small picture of an image or video.
    let previewHandle: String?
    /// False when the preview is the image file itself.
    let previewIsThumbnail: Bool

    /// An image without a thumbnail is downloaded whole to draw its preview,
    /// so only small ones are; larger ones show an icon.
    static let maxOriginalPreviewBytes: UInt64 = 4 * 1024 * 1024

    var loadablePreviewHandle: String? {
        guard let previewHandle else { return nil }
        if previewIsThumbnail { return previewHandle }
        guard let size, size <= Self.maxOriginalPreviewBytes else { return nil }
        return previewHandle
    }

    var systemImage: String {
        switch kind {
        case .image: return "photo"
        case .video: return "play.rectangle"
        case .audio: return "waveform"
        case .file: return "doc"
        }
    }

    var displayName: String {
        if filename.isEmpty == false { return filename }
        switch kind {
        case .image: return String(localized: "Image")
        case .video: return String(localized: "Video")
        case .audio: return String(localized: "Audio")
        case .file: return String(localized: "File")
        }
    }
}

/// One message that carries links, an attachment, or both.
struct RoomSharedItem: Identifiable, Equatable {
    let eventID: String
    let senderID: String
    let senderName: String
    let timestamp: Date
    let links: [String]
    let attachment: RoomSharedAttachment?
    /// The message text around what it shares; empty when there is none.
    let context: String

    var id: String { eventID }
}

struct RoomSharedBatch: Equatable {
    let items: [RoomSharedItem]
    /// Where the next batch carries on; nil once the range is covered.
    let nextToken: String?
    /// The oldest message time this batch read.
    let scannedTo: Date?
}

enum RoomSharedError: Error, LocalizedError, Equatable {
    case noSession
    case unavailable

    var errorDescription: String? {
        switch self {
        case .noSession:
            return String(localized: "Sign in to see what was shared in this room.")
        case .unavailable:
            return String(localized: "Links and files could not be loaded. Try again.")
        }
    }
}

protocol RoomSharedServicing {
    /// One batch of the room's links and attachments since `fromTimestamp`
    /// (epoch milliseconds), newest first. Core reads a bounded stretch of
    /// history per call.
    func loadBatch(
        roomID: String,
        fromTimestamp: UInt64,
        nextToken: String?
    ) async -> Result<RoomSharedBatch, RoomSharedError>
}

/// The one Core call the list needs, so tests can stand in for `SharedCore`.
protocol RoomSharedCore: AnyObject {
    func roomSharedListing(roomId: String, fromTs: UInt64, nextToken: String?) async throws -> RoomSharedListingDto
}

extension SharedCore: RoomSharedCore {}

final class SharedCoreRoomSharedService: RoomSharedServicing {
    private let core: RoomSharedCore
    private let isSignedIn: () -> Bool

    init(core: RoomSharedCore, isSignedIn: @escaping () -> Bool) {
        self.core = core
        self.isSignedIn = isSignedIn
    }

    func loadBatch(
        roomID: String,
        fromTimestamp: UInt64,
        nextToken: String?
    ) async -> Result<RoomSharedBatch, RoomSharedError> {
        guard isSignedIn() else {
            return .failure(.noSession)
        }
        do {
            let listing = try await core.roomSharedListing(
                roomId: roomID,
                fromTs: fromTimestamp,
                nextToken: nextToken
            )
            return .success(RoomSharedPresentation.batch(from: listing))
        } catch {
            return .failure(.unavailable)
        }
    }
}

/// Pure shaping of Core's listing into rows, shared with desktop's rules
/// (`roomShared.ts`): links shown site first, the context line cut down to
/// sites, one row per message.
enum RoomSharedPresentation {
    /// Batches fetched without asking; after that the list offers to keep looking.
    static let autoBatches = 8

    static func batch(from listing: RoomSharedListingDto) -> RoomSharedBatch {
        RoomSharedBatch(
            items: listing.items.compactMap(item(from:)),
            nextToken: listing.nextToken.flatMap { $0.isEmpty ? nil : $0 },
            scannedTo: listing.scannedToTs.flatMap { $0 > 0 ? date(milliseconds: $0) : nil }
        )
    }

    static func item(from dto: RoomSharedItemDto) -> RoomSharedItem? {
        let links = dto.links.filter(isWebLink)
        let attachment = dto.attachment.map(attachment(from:))
        guard links.isEmpty == false || attachment != nil else { return nil }
        return RoomSharedItem(
            eventID: dto.eventId,
            senderID: dto.sender,
            senderName: senderName(displayName: dto.senderDisplayName, userID: dto.sender),
            timestamp: date(milliseconds: dto.originServerTs),
            links: links,
            attachment: attachment,
            context: context(body: dto.body, links: links)
        )
    }

    static func attachment(from dto: RoomSharedAttachmentDto) -> RoomSharedAttachment {
        let kind: RoomSharedAttachment.Kind
        switch dto.kind {
        case .image: kind = .image
        case .video: kind = .video
        case .audio: kind = .audio
        case .file: kind = .file
        }
        return RoomSharedAttachment(
            kind: kind,
            filename: dto.filename.trimmingCharacters(in: .whitespacesAndNewlines),
            size: dto.size.flatMap { $0 > 0 ? $0 : nil },
            mimeType: dto.mimeType,
            durationMs: dto.durationMs.flatMap { $0 > 0 ? $0 : nil },
            previewHandle: dto.previewHandle.flatMap { $0.isEmpty ? nil : $0 },
            previewIsThumbnail: dto.previewIsThumbnail
        )
    }

    static func senderName(displayName: String?, userID: String) -> String {
        if let displayName {
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty == false { return trimmed }
        }
        let withoutSigil = userID.hasPrefix("@") ? String(userID.dropFirst()) : userID
        return withoutSigil.split(separator: ":", maxSplits: 1).first.map(String.init) ?? userID
    }

    static func isWebLink(_ link: String) -> Bool {
        let lowered = link.lowercased()
        return lowered.hasPrefix("https://") || lowered.hasPrefix("http://")
    }

    /// `example.org` and `/the/rest?of=it`, for a link shown site first.
    static func linkParts(_ link: String) -> (host: String, rest: String) {
        guard let components = URLComponents(string: link),
              let host = components.host, host.isEmpty == false,
              let hostRange = link.range(of: host, options: .caseInsensitive)
        else {
            return (link, "")
        }
        var site = host.lowercased()
        if site.hasPrefix("www.") {
            site = String(site.dropFirst(4))
        }
        var rest = String(link[hostRange.upperBound...])
        if let port = components.port, rest.hasPrefix(":\(port)") {
            site += ":\(port)"
            rest = String(rest.dropFirst(":\(port)".count))
        }
        return (site, rest == "/" ? "" : rest)
    }

    /// What the message says around its links, on one line, each link cut
    /// down to its site. Empty when the links are all the message says.
    static func context(body: String, links: [String]) -> String {
        let collapsed = body
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let without = links.reduce(collapsed) { text, link in
            text.replacingOccurrences(of: link, with: " ")
        }
        let punctuation = CharacterSet(charactersIn: "()[]<>.,;:!?*_~`'\"-").union(.whitespacesAndNewlines)
        if without.unicodeScalars.allSatisfy({ punctuation.contains($0) }) {
            return ""
        }
        return links.reduce(collapsed) { text, link in
            text.replacingOccurrences(of: link, with: linkParts(link).host)
        }
    }

    /// Every batch's rows as one newest-first list. A message met twice (an
    /// edit in one batch, the original in the next) keeps its first, newest form.
    static func merging(_ existing: [RoomSharedItem], with batch: [RoomSharedItem]) -> [RoomSharedItem] {
        var seen = Set(existing.map(\.eventID))
        var merged = existing
        for item in batch where seen.insert(item.eventID).inserted {
            merged.append(item)
        }
        return merged.sorted { $0.timestamp > $1.timestamp }
    }

    /// `PDF · 1.2 MB`, `MP4 · 1:01 · 8.6 MB`: its type, length and size.
    static func attachmentMeta(_ attachment: RoomSharedAttachment) -> String {
        var parts: [String] = [attachmentType(attachment)]
        if let durationMs = attachment.durationMs {
            parts.append(duration(milliseconds: durationMs))
        }
        if let size = attachment.size {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    static func attachmentType(_ attachment: RoomSharedAttachment) -> String {
        let allowed = CharacterSet.alphanumerics
        let fileExtension = (attachment.filename as NSString).pathExtension
        if (1 ... 5).contains(fileExtension.count),
           fileExtension.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) })
        {
            return fileExtension.uppercased()
        }
        if let subtype = attachment.mimeType?
            .split(separator: "/").dropFirst().first?
            .split(whereSeparator: { $0 == ";" || $0 == "+" }).first,
            (1 ... 8).contains(subtype.count),
            subtype.unicodeScalars.allSatisfy({ $0.isASCII && (allowed.contains($0) || $0 == "-") })
        {
            return subtype.uppercased()
        }
        switch attachment.kind {
        case .image: return String(localized: "Image")
        case .video: return String(localized: "Video")
        case .audio: return String(localized: "Audio")
        case .file: return String(localized: "File")
        }
    }

    /// `1:01`, `1:02:03`.
    static func duration(milliseconds: UInt64) -> String {
        let total = Int(clamping: milliseconds / 1000)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Rows whose link, file name, text or sender holds every word of the query.
    static func filtering(_ items: [RoomSharedItem], query: String) -> [RoomSharedItem] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.isEmpty == false else { return items }
        return items.filter { item in
            let haystack = (item.links + [
                item.attachment?.filename ?? "",
                item.context,
                item.senderID,
                item.senderName,
            ])
            .joined(separator: "\n")
            .lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private static func date(milliseconds: UInt64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
    }
}

/// Fixture-backed list for previews and UI tests. `pageSize` splits the
/// fixture into batches so the "looking further back" path can be exercised.
final class MockRoomSharedService: RoomSharedServicing {
    private let itemsForRoom: (String) -> [RoomSharedItem]
    private let pageSize: Int
    private let error: RoomSharedError?

    init(items: [RoomSharedItem] = [], pageSize: Int = 50, error: RoomSharedError? = nil) {
        self.itemsForRoom = { _ in items }
        self.pageSize = max(1, pageSize)
        self.error = error
    }

    init(pageSize: Int = 50, itemsForRoom: @escaping (String) -> [RoomSharedItem]) {
        self.itemsForRoom = itemsForRoom
        self.pageSize = max(1, pageSize)
        self.error = nil
    }

    /// A room with a mix of links, pictures and files over the last year,
    /// pointing at the mock timeline's own messages where it has them.
    static func uiTestFixture(now: @escaping () -> Date = Date.init) -> MockRoomSharedService {
        MockRoomSharedService(pageSize: 4) { roomID in
            let now = now()
            func ago(days: Double, minutes: Double = 0) -> Date {
                now.addingTimeInterval(-(days * 86_400) - (minutes * 60))
            }
            func link(
                _ eventID: String, _ sender: String, _ name: String, _ date: Date, _ body: String, _ links: [String]
            ) -> RoomSharedItem {
                RoomSharedItem(
                    eventID: eventID,
                    senderID: sender,
                    senderName: name,
                    timestamp: date,
                    links: links,
                    attachment: nil,
                    context: RoomSharedPresentation.context(body: body, links: links)
                )
            }
            func file(
                _ eventID: String, _ sender: String, _ name: String, _ date: Date,
                _ kind: RoomSharedAttachment.Kind, _ filename: String, _ size: UInt64, _ mimeType: String,
                durationMs: UInt64? = nil, caption: String = "", links: [String] = []
            ) -> RoomSharedItem {
                RoomSharedItem(
                    eventID: eventID,
                    senderID: sender,
                    senderName: name,
                    timestamp: date,
                    links: links,
                    attachment: RoomSharedAttachment(
                        kind: kind,
                        filename: filename,
                        size: size,
                        mimeType: mimeType,
                        durationMs: durationMs,
                        previewHandle: nil,
                        previewIsThumbnail: false
                    ),
                    context: RoomSharedPresentation.context(body: caption, links: links)
                )
            }
            return [
                link(
                    "$text:\(roomID)", "@mina:matrix.org", "Mina", ago(days: 0, minutes: 42),
                    "Here's the latest spec for the new permissions model: https://docs.example.org/specs/permissions-v2",
                    ["https://docs.example.org/specs/permissions-v2"]
                ),
                file(
                    "$media:\(roomID)", "@mina:matrix.org", "Mina", ago(days: 0, minutes: 50),
                    .file, "permissions-spec.pdf", 1_258_291, "application/pdf",
                    caption: "The same thing as a PDF"
                ),
                link(
                    "$alex:\(roomID)", "@alex:matrix.org", "Alex", ago(days: 1, minutes: 5),
                    "https://github.com/example/synara/pull/1311 and https://ci.example.org/runs/88213 are both green",
                    ["https://github.com/example/synara/pull/1311", "https://ci.example.org/runs/88213"]
                ),
                file(
                    "$shared-photo:\(roomID)", "@ravi:matrix.org", "Ravi", ago(days: 3),
                    .image, "whiteboard.jpg", 2_412_800, "image/jpeg",
                    caption: "Whiteboard from the planning call"
                ),
                file(
                    "$shared-video:\(roomID)", "@sam:matrix.org", "Sam", ago(days: 6),
                    .video, "demo-walkthrough.mp4", 9_017_753, "video/mp4", durationMs: 61_000
                ),
                link(
                    "$shared-link-2:\(roomID)", "@ravi:matrix.org", "Ravi", ago(days: 12),
                    "https://www.example.com/blog/2026/matrix-2-rollout",
                    ["https://www.example.com/blog/2026/matrix-2-rollout"]
                ),
                file(
                    "$shared-audio:\(roomID)", "@alex:matrix.org", "Alex", ago(days: 20),
                    .audio, "standup-notes.m4a", 734_003, "audio/mp4", durationMs: 185_000
                ),
                link(
                    "$shared-link-3:\(roomID)", "@sam:matrix.org", "Sam", ago(days: 45),
                    "Budget sheet for Q1 lives at https://sheets.example.org/d/q1-budget — please don't share outside the team",
                    ["https://sheets.example.org/d/q1-budget"]
                ),
                file(
                    "$shared-zip:\(roomID)", "@mina:matrix.org", "Mina", ago(days: 120),
                    .file, "brand-assets.zip", 48_234_496, "application/zip",
                    caption: "Logos and colours"
                ),
                link(
                    "$shared-link-4:\(roomID)", "@mina:matrix.org", "Mina", ago(days: 300),
                    "Kickoff recording: https://video.example.org/w/kickoff-2026",
                    ["https://video.example.org/w/kickoff-2026"]
                ),
            ]
        }
    }

    func loadBatch(
        roomID: String,
        fromTimestamp: UInt64,
        nextToken: String?
    ) async -> Result<RoomSharedBatch, RoomSharedError> {
        if let error {
            return .failure(error)
        }
        let from = Date(timeIntervalSince1970: TimeInterval(fromTimestamp) / 1000)
        let inRange = itemsForRoom(roomID)
            .filter { $0.timestamp >= from }
            .sorted { $0.timestamp > $1.timestamp }
        let start = min(nextToken.flatMap(Int.init) ?? 0, inRange.count)
        let end = min(start + pageSize, inRange.count)
        let page = Array(inRange[start ..< end])
        return .success(RoomSharedBatch(
            items: page,
            nextToken: end < inRange.count ? String(end) : nil,
            scannedTo: page.last?.timestamp
        ))
    }
}
