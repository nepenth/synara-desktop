import Foundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

struct MediaResource: Identifiable, Equatable {
    let id: String
    let filename: String
    let caption: String?
    let formattedCaption: String?
    let authenticatedURL: URL?
    let requiresAuthentication: Bool
    let isEncrypted: Bool
    let mimeType: String?
    let byteSize: UInt64?
    let durationMilliseconds: UInt64?
    let isVoiceMessage: Bool
    let waveform: [UInt16]?

    init(
        id: String,
        filename: String,
        caption: String? = nil,
        formattedCaption: String? = nil,
        authenticatedURL: URL?,
        requiresAuthentication: Bool,
        isEncrypted: Bool = false,
        mimeType: String? = nil,
        byteSize: UInt64? = nil,
        durationMilliseconds: UInt64? = nil,
        isVoiceMessage: Bool = false,
        waveform: [UInt16]? = nil
    ) {
        self.id = id
        self.filename = filename
        self.caption = caption
        self.formattedCaption = formattedCaption
        self.authenticatedURL = authenticatedURL
        self.requiresAuthentication = requiresAuthentication
        self.isEncrypted = isEncrypted
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.durationMilliseconds = durationMilliseconds
        self.isVoiceMessage = isVoiceMessage
        self.waveform = waveform
    }

    var safeDescription: String {
        SynaraAttachmentName.sanitized(filename, fallback: String(localized: "Attachment"))
    }

    var resolvedMimeType: String? {
        if let mimeType {
            return mimeType
        }

        let fileExtension = URL(fileURLWithPath: safeDescription).pathExtension
        guard fileExtension.isEmpty == false,
              let type = UTType(filenameExtension: fileExtension),
              let resolved = type.preferredMIMEType else {
            return nil
        }

        return resolved
    }

    var isImageMedia: Bool {
        resolvedMimeType?.hasPrefix("image/") == true
    }

    var isAudioMedia: Bool {
        isVoiceMessage || resolvedMimeType?.lowercased().hasPrefix("audio/") == true
    }

    /// GIFs and WebPs that may animate; the timeline plays them from the
    /// original file, since a server thumbnail is one still frame.
    var isAnimatedImageMedia: Bool {
        guard let type = resolvedMimeType?.lowercased() else {
            return false
        }
        return type == "image/gif" || type == "image/webp"
    }

    /// Larger GIF attachments show their still thumbnail in the timeline.
    static let maxAnimatedImageBytes: UInt64 = 15 * 1024 * 1024
}

enum MediaLoadState: Equatable {
    case idle
    case loading
    case thumbnail(MediaResource)
    case failed(String)
}

protocol MediaLoading {
    func loadThumbnail(for resource: MediaResource) async -> MediaLoadState
    func loadThumbnailData(for resource: MediaResource, width: UInt64, height: UInt64) async -> Data?
    func loadMediaData(for resource: MediaResource) async -> Data?
}

enum MediaUploadSource: Equatable {
    case photoLibrary
    case camera
    case file
    case voice
}

struct MediaUploadRequest: Equatable {
    let roomID: String
    let source: MediaUploadSource
    let displayName: String
    let data: Data
    let mimeType: String
    let caption: String?
    let formattedCaption: String?
    let replyToEventID: String?
    let threadRootEventID: String?
    let transactionID: String?
    let mentionUserIDs: [String]?
    let mentionRoom: Bool?
    let isVoiceMessage: Bool
    let voiceDurationMilliseconds: UInt64?
    let voiceWaveform: [Float]?

    init(
        roomID: String,
        source: MediaUploadSource,
        displayName: String,
        data: Data = Data("Synara attachment".utf8),
        mimeType: String = "application/octet-stream",
        caption: String? = nil,
        formattedCaption: String? = nil,
        replyToEventID: String? = nil,
        threadRootEventID: String? = nil,
        transactionID: String? = nil,
        mentionUserIDs: [String]? = nil,
        mentionRoom: Bool? = nil,
        isVoiceMessage: Bool = false,
        voiceDurationMilliseconds: UInt64? = nil,
        voiceWaveform: [Float]? = nil
    ) {
        self.roomID = roomID
        self.source = source
        self.displayName = displayName
        self.data = data
        self.mimeType = mimeType
        self.caption = caption
        self.formattedCaption = formattedCaption
        self.replyToEventID = replyToEventID
        self.threadRootEventID = threadRootEventID
        self.transactionID = transactionID
        self.mentionUserIDs = mentionUserIDs
        self.mentionRoom = mentionRoom
        self.isVoiceMessage = isVoiceMessage
        self.voiceDurationMilliseconds = voiceDurationMilliseconds
        self.voiceWaveform = voiceWaveform
    }
}

enum MediaUploadState: Equatable {
    case idle
    case uploading(progress: Double)
    case uploaded(TimelineItem)
    case failed(String)
}

protocol MediaUploading {
    func upload(_ request: MediaUploadRequest) async -> MediaUploadState
}

enum MediaFormatting {
    static func formattedFileSize(_ byteSize: UInt64?) -> String? {
        guard let byteSize else {
            return nil
        }

        return ByteCountFormatter.string(
            fromByteCount: Int64(byteSize),
            countStyle: .file
        )
    }
}

/// A file name taken from event content (or a picked file), made safe to
/// show, save and share. Matches desktop's `sanitize_download_filename`:
/// only the last path component is kept, and characters that a file system
/// refuses, that reorder the text around them (`invoice\u{202E}fdp.exe`
/// reads as `invoiceexe.pdf`) or that take no space become `_`. Zero-width
/// joiners stay; emoji and several scripts need them.
enum SynaraAttachmentName {
    static let fallback = "Attachment"
    static let maxCharacters = 180
    static let maxBytes = 240
    /// A longer "extension" is part of the name, not a file type to keep.
    static let maxExtensionBytes = 16

    static func sanitized(_ name: String, fallback: String = SynaraAttachmentName.fallback) -> String {
        let component = name.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        var scalars = String.UnicodeScalarView()
        for scalar in component.unicodeScalars {
            scalars.append(isUnsafe(scalar) ? "_" : scalar)
        }
        let cut = trimmed(cutToLimits(trimmed(String(scalars))))
        return cut.isEmpty ? fallback : cut
    }

    static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.generalCategory == .control {
            return true
        }
        switch scalar.value {
        case 0x2F, 0x5C, 0x3A, 0x2A, 0x3F, 0x22, 0x3C, 0x3E, 0x7C:
            // / \ : * ? " < > |
            return true
        case 0x061C, 0x200E, 0x200F, 0x202A ... 0x202E, 0x2066 ... 0x2069:
            // Bidirectional controls.
            return true
        case 0x200B, 0x2060 ... 0x2065, 0xFEFF, 0x2028, 0x2029:
            // Zero-width and invisible characters, line and paragraph separators.
            return true
        default:
            return false
        }
    }

    /// Without surrounding white space and dots, repeated until nothing
    /// more comes off, so sanitizing a sanitized name changes nothing.
    private static func trimmed(_ value: String) -> String {
        var scalars = Substring(value).unicodeScalars
        while let first = scalars.first, first.properties.isWhitespace || first == "." {
            scalars.removeFirst()
        }
        while let last = scalars.last, last.properties.isWhitespace || last == "." {
            scalars.removeLast()
        }
        return String(scalars)
    }

    /// At most `maxCharacters` characters and `maxBytes` UTF-8 bytes, never
    /// splitting a character. A short extension is kept and the stem is cut.
    private static func cutToLimits(_ value: String) -> String {
        guard value.count > maxCharacters || value.utf8.count > maxBytes else {
            return value
        }
        var stem = Substring(value)
        var suffix = ""
        if let dot = value.lastIndex(of: "."), dot != value.startIndex {
            let fileExtension = value[value.index(after: dot)...]
            if fileExtension.isEmpty == false, fileExtension.utf8.count <= maxExtensionBytes {
                stem = value[..<dot]
                suffix = "." + fileExtension
            }
        }
        let characterBudget = maxCharacters - suffix.count
        let byteBudget = maxBytes - suffix.utf8.count
        var characters = 0
        var bytes = 0
        var end = stem.startIndex
        while end < stem.endIndex {
            let size = String(stem[end]).utf8.count
            if characters + 1 > characterBudget || bytes + size > byteBudget {
                break
            }
            characters += 1
            bytes += size
            end = stem.index(after: end)
        }
        return trimmed(String(stem[..<end])) + suffix
    }
}

enum MediaAttachmentSupport {
    static func mimeType(for url: URL) -> String {
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
           let mimeType = type.preferredMIMEType {
            return mimeType
        }

        let fileExtension = url.pathExtension
        if fileExtension.isEmpty == false,
           let type = UTType(filenameExtension: fileExtension),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }

        return "application/octet-stream"
    }

    static func displayName(for url: URL) -> String {
        SynaraAttachmentName.sanitized(url.lastPathComponent)
    }

    #if canImport(UIKit)
    static func jpegData(from image: UIImage, compressionQuality: CGFloat = 0.85) -> Data? {
        image.jpegData(compressionQuality: compressionQuality)
    }
    #endif
}

/// Bytes of attachments the user just sent, shown by their own upload row
/// until the timeline delivers the event. Rows point here with a
/// `synara-local-upload` URL, which no loader ever sends to the homeserver
/// (an `mxc://` placeholder did, and failed with 403). Bounded; the oldest
/// previews go first, and a row without one shows the media placeholder.
final class LocalUploadPreviewStore: @unchecked Sendable {
    static let shared = LocalUploadPreviewStore()
    static let urlScheme = "synara-local-upload"

    private let lock = NSLock()
    private let maxEntries: Int
    private let maxBytes: Int
    private var entries: [String: Data] = [:]
    private var order: [String] = []
    private var totalBytes = 0
    private var memoryWarningObserver: NSObjectProtocol?

    // Kept small: these are full-size originals held in memory next to Core's
    // own media cache, and only rows still waiting for their event use them.
    init(maxEntries: Int = 12, maxBytes: Int = 24 * 1024 * 1024) {
        self.maxEntries = maxEntries
        self.maxBytes = maxBytes
        #if canImport(UIKit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }
        #endif
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    /// Drops every preview: on sign-out and under memory pressure. Rows that
    /// still point here fall back to the media placeholder.
    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        order.removeAll()
        totalBytes = 0
    }

    static func url(for key: String) -> URL? {
        guard key.isEmpty == false else {
            return nil
        }
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "upload"
        components.path = "/" + key
        return components.url
    }

    static func isLocalPreview(_ url: URL?) -> Bool {
        url?.scheme == urlScheme
    }

    func store(_ data: Data, key: String) {
        guard key.isEmpty == false, data.isEmpty == false, data.count <= maxBytes else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        if let previous = entries.removeValue(forKey: key) {
            totalBytes -= previous.count
            order.removeAll { $0 == key }
        }
        while order.isEmpty == false, order.count >= maxEntries || totalBytes + data.count > maxBytes {
            let oldest = order.removeFirst()
            totalBytes -= entries.removeValue(forKey: oldest)?.count ?? 0
        }
        entries[key] = data
        order.append(key)
        totalBytes += data.count
    }

    func data(for url: URL?) -> Data? {
        guard let url, Self.isLocalPreview(url) else {
            return nil
        }
        let key = String(url.path.dropFirst())
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }
}

/// Builds the timeline row for a finished `MediaUploading` call.
///
/// Core reports `queued` with an empty event id when the upload is still in
/// the SDK send queue (slow link, 5xx, 429). That row is pending, named by
/// its transaction id, and is replaced when the timeline shows the SDK local
/// echo or the server event for the same transaction. An empty id must never
/// become a row identity: two such rows crashed the timeline.
enum MediaUploadAcknowledgement {
    static func item(
        eventID: String,
        transactionID: String,
        isQueued: Bool,
        request: MediaUploadRequest,
        senderID: String,
        timestamp: Date = Date(),
        previews: LocalUploadPreviewStore = .shared
    ) -> TimelineItem {
        let transactionID = [transactionID, request.transactionID ?? ""]
            .first { $0.isEmpty == false }
            ?? "synara-attachment-\(UUID().uuidString.lowercased())"
        let isPending = isQueued || eventID.isEmpty
        let rowID = isPending ? "$pending-\(transactionID)" : eventID
        if request.mimeType.hasPrefix("image/") {
            previews.store(request.data, key: transactionID)
        }
        let safeName = SynaraAttachmentName.sanitized(request.displayName)
        let resource = MediaResource(
            id: rowID,
            filename: safeName,
            caption: request.caption,
            formattedCaption: request.formattedCaption,
            authenticatedURL: LocalUploadPreviewStore.url(for: transactionID),
            requiresAuthentication: false,
            mimeType: request.mimeType,
            byteSize: UInt64(request.data.count)
        )
        var item = TimelineItem(
            id: rowID,
            eventID: rowID,
            serverEventID: isPending ? nil : eventID,
            senderID: senderID,
            timestamp: timestamp,
            kind: .mediaPlaceholder(resource),
            replyToEventID: request.replyToEventID,
            threadRootEventID: request.threadRootEventID,
            isEdited: false,
            reactions: [:],
            deliveryStatus: isPending ? .sending : .sent
        )
        item.transactionID = transactionID
        return item
    }
}

struct MockMediaLoader: MediaLoading {
    func loadThumbnail(for resource: MediaResource) async -> MediaLoadState {
        guard resource.isEncrypted == false else {
            return .failed("Encrypted media requires recovered keys before it can be opened.")
        }

        if resource.authenticatedURL == nil {
            return .failed("Media is unavailable.")
        }

        return .thumbnail(resource)
    }

    func loadThumbnailData(for resource: MediaResource, width: UInt64, height: UInt64) async -> Data? {
        LocalUploadPreviewStore.shared.data(for: resource.authenticatedURL)
    }

    func loadMediaData(for resource: MediaResource) async -> Data? {
        LocalUploadPreviewStore.shared.data(for: resource.authenticatedURL)
    }
}

struct MockMediaUploadService: MediaUploading {
    var shouldFail = false

    func upload(_ request: MediaUploadRequest) async -> MediaUploadState {
        if shouldFail {
            return .failed("Media could not be uploaded.")
        }
        let safeName = SynaraAttachmentName.sanitized(request.displayName)
        let uploadID = "$upload-\(UUID().uuidString)"
        if request.mimeType.hasPrefix("image/") {
            LocalUploadPreviewStore.shared.store(request.data, key: uploadID)
        }
        let resource = MediaResource(
            id: uploadID,
            filename: safeName,
            caption: request.caption,
            formattedCaption: request.formattedCaption,
            authenticatedURL: LocalUploadPreviewStore.url(for: uploadID),
            requiresAuthentication: false,
            mimeType: request.mimeType,
            byteSize: UInt64(request.data.count)
        )
        let item = TimelineItem(
            id: resource.id,
            eventID: resource.id,
            senderID: "@local:matrix.org",
            timestamp: Date(),
            kind: .mediaPlaceholder(resource),
            replyToEventID: request.replyToEventID,
            threadRootEventID: request.threadRootEventID,
            isEdited: false,
            reactions: [:]
        )
        return .uploaded(item)
    }
}
