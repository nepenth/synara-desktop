import SynaraCore
@testable import Synara
import XCTest

/// Room Details → Links & Files: the rows shaped from Core's listing, the
/// period and kind rules, and the batch-by-batch loading model.
final class RoomSharedTests: XCTestCase {
    // MARK: Periods

    func testRangeStartsAtLocalMidnightTodayIncluded() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 15, minute: 30)))

        let week = RoomSharedRange.week.fromTimestamp(now: now, calendar: calendar)
        let expected = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 29)))
        XCTAssertEqual(week, UInt64(expected.timeIntervalSince1970 * 1000), "7 days counts today and the six before")

        XCTAssertEqual(RoomSharedRange.all.fromTimestamp(now: now, calendar: calendar), 0)
        XCTAssertEqual(RoomSharedRange.default, .month)
        XCTAssertEqual(RoomSharedRange.allCases.map(\.days), [7, 30, 90, 365, nil])
    }

    // MARK: Rows

    func testLinkIsShownSiteFirst() {
        XCTAssertEqual(
            RoomSharedPresentation.linkParts("https://www.Example.org/a/b?c=1#d").host,
            "example.org"
        )
        XCTAssertEqual(
            RoomSharedPresentation.linkParts("https://www.Example.org/a/b?c=1#d").rest,
            "/a/b?c=1#d"
        )
        XCTAssertEqual(RoomSharedPresentation.linkParts("https://example.org/").rest, "")
        XCTAssertEqual(RoomSharedPresentation.linkParts("http://localhost:8080/x").host, "localhost:8080")
        XCTAssertEqual(RoomSharedPresentation.linkParts("http://localhost:8080/x").rest, "/x")
        XCTAssertEqual(RoomSharedPresentation.linkParts("not a link").host, "not a link")
    }

    func testContextCutsLinksToTheirSiteAndIsEmptyForLinkOnlyMessages() {
        let link = "https://docs.example.org/specs/permissions-v2"
        XCTAssertEqual(
            RoomSharedPresentation.context(body: "Latest spec:\n\(link)  please read", links: [link]),
            "Latest spec: docs.example.org please read"
        )
        XCTAssertEqual(RoomSharedPresentation.context(body: " \(link) ", links: [link]), "")
        XCTAssertEqual(RoomSharedPresentation.context(body: "(\(link)).", links: [link]), "")
        XCTAssertEqual(RoomSharedPresentation.context(body: "Whiteboard photo", links: []), "Whiteboard photo")
    }

    func testListingBecomesRowsAndDropsWhatCarriesNothing() {
        let listing = RoomSharedListingDto(
            items: [
                dto("$link", body: "see https://example.org/x", links: ["https://example.org/x", "mxc://example.org/abc"]),
                dto("$empty", body: "nothing", links: ["ftp://example.org/file"]),
                dto(
                    "$photo",
                    sender: "@ravi:example.org",
                    displayName: "  ",
                    body: "",
                    links: [],
                    attachment: RoomSharedAttachmentDto(
                        kind: .image,
                        filename: " whiteboard.jpg ",
                        size: 0,
                        mimeType: "image/jpeg",
                        durationMs: nil,
                        previewHandle: "timeline-media-abc",
                        previewIsThumbnail: true
                    )
                ),
            ],
            nextToken: "",
            scannedToTs: 1_770_000_000_000
        )

        let batch = RoomSharedPresentation.batch(from: listing)

        XCTAssertEqual(batch.items.map(\.eventID), ["$link", "$photo"])
        XCTAssertEqual(batch.items[0].links, ["https://example.org/x"], "only web links are listed")
        XCTAssertEqual(batch.items[0].senderName, "Mina")
        XCTAssertEqual(batch.items[0].context, "see example.org")
        XCTAssertEqual(batch.items[1].senderName, "ravi", "a blank display name falls back to the localpart")
        XCTAssertEqual(batch.items[1].attachment?.filename, "whiteboard.jpg")
        XCTAssertNil(batch.items[1].attachment?.size, "a zero size is no size")
        XCTAssertNil(batch.nextToken, "an empty token ends the list")
        XCTAssertEqual(batch.scannedTo, Date(timeIntervalSince1970: 1_770_000_000))
    }

    func testAnEditedMessageKeepsItsNewestFormAndTheListStaysNewestFirst() {
        let newer = item("$a", at: 300, links: ["https://example.org/edited"])
        let older = item("$b", at: 100, links: ["https://example.org/b"])
        let original = item("$a", at: 200, links: ["https://example.org/original"])
        let middle = item("$c", at: 200, links: ["https://example.org/c"])

        let merged = RoomSharedPresentation.merging([newer, older], with: [original, middle])

        XCTAssertEqual(merged.map(\.eventID), ["$a", "$c", "$b"])
        XCTAssertEqual(merged.first?.links, ["https://example.org/edited"])
    }

    func testKindsAndACaptionedPhotoWithALinkIsBoth() {
        let link = item("$link", at: 1, links: ["https://example.org"])
        let photoWithLink = item("$photo", at: 2, links: ["https://example.org/p"], attachment: attachment(.image, "a.png"))
        let video = item("$video", at: 3, attachment: attachment(.video, "b.mp4"))
        let audio = item("$audio", at: 4, attachment: attachment(.audio, "c.m4a"))
        let file = item("$file", at: 5, attachment: attachment(.file, "d.pdf"))
        let all = [link, photoWithLink, video, audio, file]

        XCTAssertEqual(all.filter(RoomSharedKind.all.includes).count, 5)
        XCTAssertEqual(all.filter(RoomSharedKind.links.includes).map(\.eventID), ["$link", "$photo"])
        XCTAssertEqual(all.filter(RoomSharedKind.media.includes).map(\.eventID), ["$photo", "$video"])
        XCTAssertEqual(all.filter(RoomSharedKind.files.includes).map(\.eventID), ["$audio", "$file"])
    }

    func testAttachmentMetaNamesTypeLengthAndSize() {
        XCTAssertEqual(
            RoomSharedPresentation.attachmentType(attachment(.file, "report.final.PDF")),
            "PDF"
        )
        XCTAssertEqual(
            RoomSharedPresentation.attachmentType(attachment(.image, "photo", mimeType: "image/svg+xml")),
            "SVG"
        )
        XCTAssertEqual(RoomSharedPresentation.attachmentType(attachment(.audio, "voice message")), "Audio")
        XCTAssertEqual(RoomSharedPresentation.duration(milliseconds: 61_000), "1:01")
        XCTAssertEqual(RoomSharedPresentation.duration(milliseconds: 3_723_000), "1:02:03")

        let meta = RoomSharedPresentation.attachmentMeta(
            attachment(.video, "demo.mp4", size: 9_000_000, durationMs: 61_000)
        )
        XCTAssertTrue(meta.hasPrefix("MP4 · 1:01 · "), meta)
        XCTAssertEqual(RoomSharedPresentation.attachmentMeta(attachment(.file, "notes.txt")), "TXT")
    }

    func testFilterNeedsEveryWordAcrossLinkFileTextAndSender() {
        let spec = item("$spec", at: 2, sender: "Mina", links: ["https://docs.example.org/spec"], context: "Latest spec")
        let pdf = item("$pdf", at: 1, sender: "Alex", attachment: attachment(.file, "Budget-Q1.pdf"))
        let all = [spec, pdf]

        XCTAssertEqual(RoomSharedPresentation.filtering(all, query: "  ").count, 2)
        XCTAssertEqual(RoomSharedPresentation.filtering(all, query: "DOCS mina").map(\.eventID), ["$spec"])
        XCTAssertEqual(RoomSharedPresentation.filtering(all, query: "budget alex").map(\.eventID), ["$pdf"])
        XCTAssertEqual(RoomSharedPresentation.filtering(all, query: "budget mina"), [])
    }

    func testOnlyAThumbnailOrASmallImageIsDownloadedForItsPreview() {
        XCTAssertEqual(attachment(.image, "a.jpg", size: 30_000_000, handle: "h", thumbnail: true).loadablePreviewHandle, "h")
        XCTAssertEqual(attachment(.image, "a.jpg", size: 1_000_000, handle: "h").loadablePreviewHandle, "h")
        XCTAssertNil(attachment(.image, "a.jpg", size: 30_000_000, handle: "h").loadablePreviewHandle)
        XCTAssertNil(attachment(.image, "a.jpg", handle: "h").loadablePreviewHandle, "an unknown size could be large")
        XCTAssertNil(attachment(.file, "a.pdf", size: 10).loadablePreviewHandle)
    }

    func testNothingSharedWordingFollowsKindAndPeriod() {
        XCTAssertEqual(
            RoomSharedText.nothing(of: .media, in: .year),
            "No photos or videos were shared in the last year."
        )
        XCTAssertEqual(
            RoomSharedText.nothing(of: .links, in: .all),
            "No links have been shared in this room."
        )
    }

    // MARK: Service

    func testServiceAsksCoreForTheRoomRangeAndToken() async throws {
        let core = FakeRoomSharedCore()
        core.listing = RoomSharedListingDto(
            items: [dto("$link", body: "https://example.org", links: ["https://example.org"])],
            nextToken: "t2",
            scannedToTs: 5_000
        )
        let service = SharedCoreRoomSharedService(core: core) { true }

        let batch = try await service.loadBatch(roomID: "!r:example.org", fromTimestamp: 42, nextToken: "t1").get()

        XCTAssertEqual(core.calls, [FakeRoomSharedCore.Call(roomID: "!r:example.org", fromTs: 42, nextToken: "t1")])
        XCTAssertEqual(batch.items.map(\.eventID), ["$link"])
        XCTAssertEqual(batch.nextToken, "t2")
    }

    func testServiceFailsClosedSignedOutAndWhenCoreFails() async {
        let core = FakeRoomSharedCore()
        let signedOut = SharedCoreRoomSharedService(core: core) { false }
        let signedOutResult = await signedOut.loadBatch(roomID: "!r:example.org", fromTimestamp: 0, nextToken: nil)
        XCTAssertEqual(signedOutResult, .failure(.noSession))
        XCTAssertEqual(core.calls, [], "Core is not asked without a session")

        core.error = MessageSearchError.Failed(code: "p4-s9-message-search-failed", description: "failed")
        let failing = SharedCoreRoomSharedService(core: core) { true }
        let failed = await failing.loadBatch(roomID: "!r:example.org", fromTimestamp: 0, nextToken: nil)
        XCTAssertEqual(failed, .failure(.unavailable))
    }

    // MARK: Loading model

    @MainActor
    func testModelKeepsAskingUntilTheRangeIsCovered() async {
        let service = ScriptedRoomSharedService(batches: [
            batch(["$a", "$b"], next: "1", scannedTo: 300),
            batch(["$c"], next: "2", scannedTo: 200),
            batch([], next: nil, scannedTo: 100),
        ])
        let model = RoomSharedListModel()

        model.start(roomID: "!r:example.org", service: service)
        await settle(model) { $0.phase == .complete }

        XCTAssertEqual(model.items.map(\.eventID), ["$a", "$b", "$c"])
        XCTAssertEqual(model.scannedTo, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(service.tokens, [nil, "1", "2"])
    }

    @MainActor
    func testModelPausesAfterItsBatchBudgetAndCarriesOnWhenAsked() async {
        let budget = RoomSharedPresentation.autoBatches
        let service = ScriptedRoomSharedService(endless: true)
        let model = RoomSharedListModel()

        model.start(roomID: "!r:example.org", service: service)
        await settle(model) { $0.phase == .paused }
        XCTAssertEqual(service.tokens.count, budget)

        model.keepLooking()
        await settle(model) { $0.phase == .paused && service.tokens.count == budget * 2 }
        XCTAssertEqual(service.tokens.count, budget * 2)
        XCTAssertEqual(service.tokens.last, String(budget * 2 - 1), "it carries on from the last token")
    }

    @MainActor
    func testChangingThePeriodStartsOverWithItsStart() async {
        let service = ScriptedRoomSharedService(batches: [
            batch(["$old"], next: nil, scannedTo: 100),
            batch(["$new"], next: nil, scannedTo: 100),
        ])
        let fixedNow = Date(timeIntervalSince1970: 1_780_000_000)
        let model = RoomSharedListModel()

        model.start(roomID: "!r:example.org", service: service, now: { fixedNow })
        await settle(model) { $0.phase == .complete }
        model.select(.all)
        await settle(model) { $0.phase == .complete && $0.items.first?.eventID == "$new" }

        XCTAssertEqual(model.range, .all)
        XCTAssertEqual(model.items.map(\.eventID), ["$new"], "the earlier period's rows are gone")
        XCTAssertEqual(service.fromTimestamps.first, RoomSharedRange.month.fromTimestamp(now: fixedNow))
        XCTAssertEqual(service.fromTimestamps.last, 0)
        XCTAssertEqual(service.tokens, [nil, nil])
    }

    @MainActor
    func testAFailedBatchKeepsWhatWasFoundAndRetryCarriesOn() async {
        let service = ScriptedRoomSharedService(batches: [
            batch(["$a"], next: "1", scannedTo: 300),
        ])
        service.failures = [1: .unavailable]
        service.batchesAfterScript = [batch(["$b"], next: nil, scannedTo: 100)]
        let model = RoomSharedListModel()

        model.start(roomID: "!r:example.org", service: service)
        await settle(model) { $0.phase == .failed(.unavailable) }
        XCTAssertEqual(model.items.map(\.eventID), ["$a"])

        model.retry()
        await settle(model) { $0.phase == .complete }
        XCTAssertEqual(model.items.map(\.eventID), ["$a", "$b"])
        XCTAssertEqual(service.tokens, [nil, "1", "1"], "retry asks for the failed batch again")
    }

    // MARK: Helpers

    @MainActor
    private func settle(
        _ model: RoomSharedListModel,
        file: StaticString = #filePath,
        line: UInt = #line,
        until done: (RoomSharedListModel) -> Bool
    ) async {
        for _ in 0 ..< 400 {
            if done(model) { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("the model did not settle; phase \(model.phase)", file: file, line: line)
    }

    private func dto(
        _ eventID: String,
        sender: String = "@mina:example.org",
        displayName: String? = "Mina",
        body: String,
        links: [String],
        attachment: RoomSharedAttachmentDto? = nil
    ) -> RoomSharedItemDto {
        RoomSharedItemDto(
            eventId: eventID,
            sender: sender,
            senderDisplayName: displayName,
            originServerTs: 1_770_000_000_000,
            body: body,
            links: links,
            attachment: attachment
        )
    }

    private func item(
        _ eventID: String,
        at seconds: TimeInterval,
        sender: String = "Mina",
        links: [String] = [],
        attachment: RoomSharedAttachment? = nil,
        context: String = ""
    ) -> RoomSharedItem {
        RoomSharedItem(
            eventID: eventID,
            senderID: "@\(sender.lowercased()):example.org",
            senderName: sender,
            timestamp: Date(timeIntervalSince1970: seconds),
            links: links,
            attachment: attachment,
            context: context
        )
    }

    private func attachment(
        _ kind: RoomSharedAttachment.Kind,
        _ filename: String,
        size: UInt64? = nil,
        mimeType: String? = nil,
        durationMs: UInt64? = nil,
        handle: String? = nil,
        thumbnail: Bool = false
    ) -> RoomSharedAttachment {
        RoomSharedAttachment(
            kind: kind,
            filename: filename,
            size: size,
            mimeType: mimeType,
            durationMs: durationMs,
            previewHandle: handle,
            previewIsThumbnail: thumbnail
        )
    }

    private func batch(_ eventIDs: [String], next: String?, scannedTo: TimeInterval) -> RoomSharedBatch {
        RoomSharedBatch(
            items: eventIDs.enumerated().map { index, eventID in
                item(eventID, at: scannedTo + TimeInterval(eventIDs.count - index), links: ["https://example.org/\(index)"])
            },
            nextToken: next,
            scannedTo: Date(timeIntervalSince1970: scannedTo)
        )
    }
}

private final class FakeRoomSharedCore: RoomSharedCore {
    struct Call: Equatable {
        let roomID: String
        let fromTs: UInt64
        let nextToken: String?
    }

    var listing = RoomSharedListingDto(items: [], nextToken: nil, scannedToTs: nil)
    var error: Error?
    private(set) var calls: [Call] = []

    func roomSharedListing(roomId: String, fromTs: UInt64, nextToken: String?) async throws -> RoomSharedListingDto {
        calls.append(Call(roomID: roomId, fromTs: fromTs, nextToken: nextToken))
        if let error {
            throw error
        }
        return listing
    }
}

/// Hands out scripted batches in order. `endless` never runs out: every
/// batch names the next one, so the model's batch budget is what stops it.
private final class ScriptedRoomSharedService: RoomSharedServicing {
    private var batches: [RoomSharedBatch]
    private let endless: Bool
    /// Call index → the error that call returns instead of a batch.
    var failures: [Int: RoomSharedError] = [:]
    var batchesAfterScript: [RoomSharedBatch] = []
    private(set) var tokens: [String?] = []
    private(set) var fromTimestamps: [UInt64] = []

    init(batches: [RoomSharedBatch] = [], endless: Bool = false) {
        self.batches = batches
        self.endless = endless
    }

    func loadBatch(
        roomID: String,
        fromTimestamp: UInt64,
        nextToken: String?
    ) async -> Result<RoomSharedBatch, RoomSharedError> {
        let call = tokens.count
        tokens.append(nextToken)
        fromTimestamps.append(fromTimestamp)
        if let failure = failures[call] {
            return .failure(failure)
        }
        if endless {
            return .success(RoomSharedBatch(
                items: [],
                nextToken: String(call + 1),
                scannedTo: Date(timeIntervalSince1970: TimeInterval(10_000 - call))
            ))
        }
        if batches.isEmpty == false {
            return .success(batches.removeFirst())
        }
        if batchesAfterScript.isEmpty == false {
            return .success(batchesAfterScript.removeFirst())
        }
        return .success(RoomSharedBatch(items: [], nextToken: nil, scannedTo: nil))
    }
}
