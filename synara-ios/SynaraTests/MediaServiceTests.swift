import UIKit
import XCTest
@testable import Synara

final class MediaServiceTests: XCTestCase {
    func testMediaLoaderBlocksEncryptedMedia() async throws {
        let resource = MediaResource(
            id: "$encrypted-media",
            filename: "secret.png",
            authenticatedURL: try XCTUnwrap(URL(string: "mxc://matrix.org/secret")),
            requiresAuthentication: true,
            isEncrypted: true
        )

        let state = await MockMediaLoader().loadThumbnail(for: resource)

        XCTAssertEqual(state, .failed("Encrypted media requires recovered keys before it can be opened."))
    }

    func testMediaLoaderDoesNotExposeAuthenticatedURLInDescription() async throws {
        let resource = MediaResource(
            id: "$media:matrix.org",
            filename: "private.png",
            authenticatedURL: try XCTUnwrap(URL(string: "mxc://matrix.org/private-id")),
            requiresAuthentication: true
        )

        let state = await MockMediaLoader().loadThumbnail(for: resource)

        XCTAssertEqual(state, .thumbnail(resource))
        XCTAssertFalse(resource.safeDescription.contains("matrix.org"))
    }

    func testMediaResourceDetectsImageFromFilename() throws {
        let resource = MediaResource(
            id: "$image",
            filename: "photo.jpg",
            authenticatedURL: try XCTUnwrap(URL(string: "mxc://matrix.org/photo")),
            requiresAuthentication: true
        )

        XCTAssertTrue(resource.isImageMedia)
        XCTAssertEqual(resource.resolvedMimeType, "image/jpeg")
    }

    func testMediaFormattingOmitsMissingFileSize() {
        XCTAssertNil(MediaFormatting.formattedFileSize(nil))
    }

    func testMediaFormattingFormatsFileSize() {
        XCTAssertEqual(MediaFormatting.formattedFileSize(1_024), "1 KB")
    }

    func testMediaAttachmentSupportResolvesMimeTypeFromExtension() throws {
        let url = try XCTUnwrap(URL(fileURLWithPath: "/tmp/report.pdf"))
        XCTAssertEqual(MediaAttachmentSupport.mimeType(for: url), "application/pdf")
        XCTAssertEqual(MediaAttachmentSupport.displayName(for: url), "report.pdf")
    }

    func testUploadSanitizesLocalFilePath() async {
        let request = MediaUploadRequest(
            roomID: "!room:matrix.org",
            source: .file,
            displayName: "/private/tmp/photo.png",
            data: Data("image".utf8),
            mimeType: "image/png",
            caption: "A cat",
            formattedCaption: "<strong>A cat</strong>",
            replyToEventID: "$reply:matrix.org",
            threadRootEventID: "$root:matrix.org",
            transactionID: "stable-media-transaction",
            mentionUserIDs: ["@alice:matrix.org"],
            mentionRoom: true
        )

        XCTAssertEqual(request.transactionID, "stable-media-transaction")
        XCTAssertEqual(request.mentionUserIDs, ["@alice:matrix.org"])
        XCTAssertEqual(request.mentionRoom, true)

        let state = await MockMediaUploadService().upload(request)

        guard case .uploaded(let item) = state, case .mediaPlaceholder(let resource) = item.kind else {
            XCTFail("Expected uploaded media item")
            return
        }

        XCTAssertEqual(resource.safeDescription, "photo.png")
        XCTAssertEqual(resource.caption, "A cat")
        XCTAssertEqual(resource.formattedCaption, "<strong>A cat</strong>")
        XCTAssertEqual(item.replyToEventID, "$reply:matrix.org")
        XCTAssertEqual(item.threadRootEventID, "$root:matrix.org")
        XCTAssertFalse(resource.safeDescription.contains("/private/tmp"))
    }

    func testQueuedUploadIsPendingUnderItsTransactionIDAndShowsLocalBytes() throws {
        let previews = LocalUploadPreviewStore()
        let request = imageUploadRequest(transactionID: "synara-attachment-a")

        let item = MediaUploadAcknowledgement.item(
            eventID: "",
            transactionID: "synara-attachment-a",
            isQueued: true,
            request: request,
            senderID: "@alice:matrix.org",
            previews: previews
        )

        XCTAssertEqual(item.id, "$pending-synara-attachment-a")
        XCTAssertEqual(item.eventID, item.id)
        XCTAssertNil(item.serverEventID, "a queued upload has no server event to receipt")
        XCTAssertEqual(item.deliveryStatus, .sending)
        XCTAssertTrue(item.isLocalPending)
        XCTAssertEqual(item.transactionID, "synara-attachment-a")
        guard case let .mediaPlaceholder(resource) = item.kind else {
            return XCTFail("Expected a media row")
        }
        let url = try XCTUnwrap(resource.authenticatedURL)
        XCTAssertEqual(url.scheme, LocalUploadPreviewStore.urlScheme)
        XCTAssertNotEqual(url.scheme, "mxc", "a pending row must never request a server thumbnail")
        XCTAssertEqual(previews.data(for: url), request.data)
    }

    func testQueuedUploadsNeverShareAnEmptyIdentity() {
        let previews = LocalUploadPreviewStore()
        let first = MediaUploadAcknowledgement.item(
            eventID: "", transactionID: "synara-attachment-a", isQueued: true,
            request: imageUploadRequest(transactionID: "synara-attachment-a"),
            senderID: "@alice:matrix.org", previews: previews
        )
        let second = MediaUploadAcknowledgement.item(
            eventID: "", transactionID: "synara-attachment-b", isQueued: true,
            request: imageUploadRequest(transactionID: "synara-attachment-b"),
            senderID: "@alice:matrix.org", previews: previews
        )
        // Core omitted the transaction id: fall back to the request's, then
        // to a generated one. An empty id is never a row identity.
        let fromRequest = MediaUploadAcknowledgement.item(
            eventID: "", transactionID: "", isQueued: true,
            request: imageUploadRequest(transactionID: "synara-attachment-c"),
            senderID: "@alice:matrix.org", previews: previews
        )
        let generated = MediaUploadAcknowledgement.item(
            eventID: "", transactionID: "", isQueued: false,
            request: imageUploadRequest(transactionID: nil),
            senderID: "@alice:matrix.org", previews: previews
        )

        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(fromRequest.id, "$pending-synara-attachment-c")
        XCTAssertTrue(generated.id.hasPrefix("$pending-synara-attachment-"))
        XCTAssertEqual(generated.deliveryStatus, .sending, "an empty event id is pending whatever the status")
        for item in [first, second, fromRequest, generated] {
            XCTAssertFalse(item.id.isEmpty)
            XCTAssertFalse(item.eventID.isEmpty)
            XCTAssertNotEqual(item.transactionID ?? "", "")
        }
    }

    func testSentUploadKeepsItsServerEventAndTransactionID() throws {
        let item = MediaUploadAcknowledgement.item(
            eventID: "$sent:matrix.org",
            transactionID: "synara-attachment-a",
            isQueued: false,
            request: imageUploadRequest(transactionID: "synara-attachment-a"),
            senderID: "@alice:matrix.org",
            previews: LocalUploadPreviewStore()
        )

        XCTAssertEqual(item.id, "$sent:matrix.org")
        XCTAssertEqual(item.serverEventID, "$sent:matrix.org")
        XCTAssertEqual(item.deliveryStatus, .sent)
        XCTAssertEqual(item.transactionID, "synara-attachment-a")
        guard case let .mediaPlaceholder(resource) = item.kind else {
            return XCTFail("Expected a media row")
        }
        XCTAssertNotEqual(try XCTUnwrap(resource.authenticatedURL).scheme, "mxc")
    }

    func testLocalUploadPreviewsAreBoundedOldestFirst() throws {
        let previews = LocalUploadPreviewStore(maxEntries: 2, maxBytes: 10)
        previews.store(Data("aaaa".utf8), key: "a")
        previews.store(Data("bbbb".utf8), key: "b")
        previews.store(Data("cccc".utf8), key: "c")
        previews.store(Data(repeating: 0, count: 11), key: "too-large")

        XCTAssertNil(previews.data(for: LocalUploadPreviewStore.url(for: "a")))
        XCTAssertEqual(previews.data(for: LocalUploadPreviewStore.url(for: "b")), Data("bbbb".utf8))
        XCTAssertEqual(previews.data(for: LocalUploadPreviewStore.url(for: "c")), Data("cccc".utf8))
        XCTAssertNil(previews.data(for: LocalUploadPreviewStore.url(for: "too-large")))
        XCTAssertNil(previews.data(for: try XCTUnwrap(URL(string: "mxc://matrix.org/b"))))
    }

    func testLocalUploadPreviewsClearOnRemoveAllAndMemoryWarning() throws {
        let previews = LocalUploadPreviewStore()
        let first = try XCTUnwrap(LocalUploadPreviewStore.url(for: "a"))
        previews.store(Data("aaaa".utf8), key: "a")
        previews.removeAll()
        XCTAssertNil(previews.data(for: first))

        // Byte accounting restarts at zero: a full-budget preview fits again.
        let bounded = LocalUploadPreviewStore(maxEntries: 2, maxBytes: 8)
        bounded.store(Data("aaaa".utf8), key: "a")
        bounded.removeAll()
        bounded.store(Data("bbbbbbbb".utf8), key: "b")
        XCTAssertEqual(bounded.data(for: LocalUploadPreviewStore.url(for: "b")), Data("bbbbbbbb".utf8))

        bounded.store(Data("cc".utf8), key: "c")
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertNil(bounded.data(for: LocalUploadPreviewStore.url(for: "c")))
    }

    private func imageUploadRequest(transactionID: String?) -> MediaUploadRequest {
        MediaUploadRequest(
            roomID: "!room:matrix.org",
            source: .photoLibrary,
            displayName: "photo.jpg",
            data: Data("jpeg bytes".utf8),
            mimeType: "image/jpeg",
            transactionID: transactionID
        )
    }

    private func makeSession() throws -> AuthenticatedSession {
        AuthenticatedSession(
            userID: "@alice:matrix.org",
            deviceID: "DEVICE",
            homeserverURL: try XCTUnwrap(URL(string: "https://matrix.org")),
            accessToken: "token"
        )
    }

    func testAttachmentNamesDropPathsAndUnsafeCharacters() {
        let clean = SynaraAttachmentName.sanitized
        XCTAssertEqual(clean("../secret.txt", "Attachment"), "secret.txt")
        XCTAssertEqual(clean("/private/tmp/photo.png", "Attachment"), "photo.png")
        XCTAssertEqual(clean("folder/", "Attachment"), "folder")
        XCTAssertEqual(clean("bad:name?.txt", "Attachment"), "bad_name_.txt")
        XCTAssertEqual(clean(#"a\b*c"d<e>f|g.txt"#, "Attachment"), "a_b_c_d_e_f_g.txt")
        XCTAssertEqual(clean("tab\there\u{0}\u{7F}\u{85}.txt", "Attachment"), "tab_here___.txt")
        XCTAssertEqual(clean("  report.pdf  ", "Attachment"), "report.pdf")
        XCTAssertEqual(clean(".hidden.", "Attachment"), "hidden")
        // Nothing left falls back.
        for empty in ["", "...", "..", "/", " . ", "a/.."] {
            XCTAssertEqual(clean(empty, "Attachment"), "Attachment", empty)
        }
        XCTAssertEqual(SynaraAttachmentName.sanitized(""), "Attachment")
        XCTAssertEqual(SynaraAttachmentName.sanitized("...", fallback: "File"), "File")
    }

    func testAttachmentNamesCannotDisguiseTheirExtension() {
        let clean = { SynaraAttachmentName.sanitized($0) }
        // Bidirectional controls.
        XCTAssertEqual(clean("invoice\u{202E}fdp.exe"), "invoice_fdp.exe")
        XCTAssertEqual(clean("a\u{2066}b\u{2069}.txt"), "a_b_.txt")
        XCTAssertEqual(clean("a\u{061C}b\u{200E}c\u{200F}d\u{202A}e.txt"), "a_b_c_d_e.txt")
        // Invisible characters and line separators cannot pad a name.
        XCTAssertEqual(clean("report\u{200B}.pdf\u{2028}.exe"), "report_.pdf_.exe")
        XCTAssertEqual(clean("report.pdf\u{2029}.exe"), "report.pdf_.exe")
        XCTAssertEqual(clean("\u{FEFF}a\u{2060}.txt"), "_a_.txt")
        XCTAssertEqual(clean("a\u{2065}b.txt"), "a_b.txt")
        // Emoji sequences and scripts keep their joiners.
        XCTAssertEqual(clean("\u{1F469}\u{200D}\u{1F4BB}.png"), "\u{1F469}\u{200D}\u{1F4BB}.png")
        XCTAssertEqual(clean("a\u{200C}b.txt"), "a\u{200C}b.txt")
    }

    func testLongAttachmentNamesAreCutBetweenCharactersKeepingTheExtension() {
        let clean = { SynaraAttachmentName.sanitized($0) }
        let ascii = String(repeating: "a", count: 300) + ".docx"
        XCTAssertEqual(clean(ascii), String(repeating: "a", count: 175) + ".docx")
        // Cut by bytes when the characters are wide.
        let cjk = String(repeating: "\u{6587}", count: 200) + ".pdf"
        XCTAssertEqual(clean(cjk), String(repeating: "\u{6587}", count: 78) + ".pdf")
        let emoji = String(repeating: "\u{1F600}", count: 120) + ".tar.gz"
        XCTAssertEqual(clean(emoji), String(repeating: "\u{1F600}", count: 59) + ".gz")
        // A joined emoji is one character and is never split.
        let coder = "\u{1F469}\u{200D}\u{1F4BB}"
        let joined = String(repeating: coder, count: 40) + ".png"
        XCTAssertEqual(clean(joined), String(repeating: coder, count: 21) + ".png")
        // An overlong "extension" is not one.
        let noExtension = "a." + String(repeating: "b", count: 300)
        XCTAssertEqual(clean(noExtension), "a." + String(repeating: "b", count: 178))
        let longExtension = String(repeating: "a", count: 200) + "." + String(repeating: "b", count: 17)
        XCTAssertEqual(clean(longExtension), String(repeating: "a", count: 180))
        let shortExtension = String(repeating: "a", count: 200) + "." + String(repeating: "b", count: 16)
        XCTAssertEqual(
            clean(shortExtension),
            String(repeating: "a", count: 163) + "." + String(repeating: "b", count: 16)
        )
        // A stem that ends on a space or dot after the cut is trimmed.
        let spaced = String(repeating: "a", count: 175) + " " + String(repeating: "b", count: 50) + ".pdf"
        XCTAssertEqual(clean(spaced), String(repeating: "a", count: 175) + ".pdf")
        let tail = String(repeating: "a", count: 179) + " .tail"
        XCTAssertEqual(clean(tail), String(repeating: "a", count: 175) + ".tail")
        // Sanitizing is stable and always within both limits.
        for name in [
            ascii, cjk, emoji, joined, noExtension, longExtension, shortExtension, spaced, tail,
            "invoice\u{202E}fdp.exe", "...", ". .a", " . a . ",
        ] {
            let once = clean(name)
            XCTAssertEqual(clean(once), once, name)
            XCTAssertLessThanOrEqual(once.count, 180, name)
            XCTAssertLessThanOrEqual(once.utf8.count, 240, name)
            XCTAssertFalse(once.isEmpty, name)
        }
    }

    func testMediaDescriptionsAndUploadRowsUseTheSanitizedName() throws {
        let resource = MediaResource(
            id: "$spoof",
            filename: "invoice\u{202E}fdp.exe",
            authenticatedURL: nil,
            requiresAuthentication: true
        )
        XCTAssertEqual(resource.safeDescription, "invoice_fdp.exe")
        XCTAssertEqual(
            MediaAttachmentSupport.displayName(for: URL(fileURLWithPath: "/tmp/a\u{202E}b.txt")),
            "a_b.txt"
        )
    }
}
