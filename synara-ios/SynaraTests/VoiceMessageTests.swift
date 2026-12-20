import SynaraCore
@testable import Synara
import XCTest

final class VoiceMessageTests: XCTestCase {
    func testWaveformExtractionNormalizesAndSkipsNonFiniteValues() {
        XCTAssertEqual(VoiceMessageLogic.extractWaveformPeaks(from: []), [])
        XCTAssertEqual(VoiceMessageLogic.extractWaveformPeaks(from: [0, 0, 0, 0], bars: 4), [0, 0, 0, 0])

        let peaks = VoiceMessageLogic.extractWaveformPeaks(
            from: [0.1, -0.5, .nan, 0.25, -1.0, 0.0],
            bars: 3
        )
        XCTAssertEqual(peaks.count, 3)
        XCTAssertTrue(peaks.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertEqual(peaks[2], 1.0)
    }

    func testDisplayWaveformScalesMsc1767Samples() {
        XCTAssertEqual(VoiceMessageLogic.normalizeWaveformForDisplay(nil, targetBars: 8), [])
        XCTAssertEqual(VoiceMessageLogic.normalizeWaveformForDisplay([], targetBars: 8), [])

        let bars = VoiceMessageLogic.normalizeWaveformForDisplay([0, 512, 1024, 256], targetBars: 4)
        XCTAssertEqual(bars.count, 4)
        XCTAssertEqual(bars[0], 0.0, accuracy: 0.001)
        XCTAssertEqual(bars[1], 0.5, accuracy: 0.001)
        XCTAssertEqual(bars[2], 1.0, accuracy: 0.001)
        XCTAssertEqual(bars[3], 0.25, accuracy: 0.001)
    }

    func testDurationFormatting() {
        XCTAssertEqual(VoiceMessageLogic.formatDuration(milliseconds: nil), "0:00")
        XCTAssertEqual(VoiceMessageLogic.formatDuration(milliseconds: 0), "0:00")
        XCTAssertEqual(VoiceMessageLogic.formatDuration(milliseconds: 4_200), "0:04")
        XCTAssertEqual(VoiceMessageLogic.formatDuration(milliseconds: 65_000), "1:05")
        XCTAssertEqual(VoiceMessageLogic.formatDuration(milliseconds: 755_000), "12:35")
    }

    func testGroupVoiceMentionsSkipDirectRoomsAndHonorSelectedAgent() {
        let members = ["@alice:example.org", "@agent-a:example.org", "@agent-b:example.org"]
        let agents = ["@agent-a:example.org", "@agent-b:example.org", "@other:example.org"]

        XCTAssertEqual(
            VoiceMessageLogic.roomAgentUserIDs(
                roomMemberIDs: members,
                agentUserIDs: agents,
                currentUserID: "@alice:example.org"
            ),
            ["@agent-a:example.org", "@agent-b:example.org"]
        )

        XCTAssertEqual(
            VoiceMessageLogic.resolveMentionUserIDs(
                isDirect: true,
                roomMemberIDs: members,
                agentUserIDs: agents,
                currentUserID: "@alice:example.org",
                selectedAgentID: nil
            ),
            []
        )

        XCTAssertEqual(
            VoiceMessageLogic.resolveMentionUserIDs(
                isDirect: false,
                roomMemberIDs: members,
                agentUserIDs: agents,
                currentUserID: "@alice:example.org",
                selectedAgentID: nil
            ),
            ["@agent-a:example.org"]
        )

        XCTAssertEqual(
            VoiceMessageLogic.resolveMentionUserIDs(
                isDirect: false,
                roomMemberIDs: members,
                agentUserIDs: agents,
                currentUserID: "@alice:example.org",
                selectedAgentID: "@agent-b:example.org"
            ),
            ["@agent-b:example.org"]
        )
    }

    func testSharedCoreTimelineRowsProjectsVoiceMetadataOntoMediaResource() {
        let row = TimelineViewRowDto(
            kind: .message,
            itemId: "item-voice",
            eventId: "$voice:example.org",
            sender: "@agent:example.org",
            senderName: "Agent",
            senderAvatarUrl: nil,
            body: "voice-message.ogg",
            originServerTs: 1_700_000_000_000,
            edited: false,
            replyToEventId: nil,
            replyPreview: nil,
            threadRootEventId: nil,
            threadSummary: nil,
            poll: nil,
            capabilities: nil,
            decryptionState: nil,
            messageType: "audio",
            forwardTransport: "media",
            formattedBody: nil,
            agentCardJson: nil,
            isAgentApproval: false,
            agentApprovalDecision: nil,
            agentApprovalDecidedAt: nil,
            agentQuestion: nil,
            mediaFilename: "voice-message.ogg",
            mediaCaption: nil,
            reactions: [],
            mediaHandleId: "timeline-media-voice-1",
            mediaMimeType: "audio/ogg",
            mediaWidth: nil,
            mediaHeight: nil,
            mediaDurationMs: 4_200,
            mediaIsVoice: true,
            mediaWaveform: [12, 512, 1024],
            encryptionShield: nil,
            transactionId: nil,
            localEchoState: nil,
            sendFailure: nil,
            sendFailureRetryable: nil
        )

        let item = SharedCoreTimelineRows.item(from: row)
        guard case let .mediaPlaceholder(resource) = item?.kind else {
            return XCTFail("Expected audio mediaPlaceholder")
        }
        XCTAssertTrue(resource.isAudioMedia)
        XCTAssertTrue(resource.isVoiceMessage)
        XCTAssertEqual(resource.durationMilliseconds, 4_200)
        XCTAssertEqual(resource.waveform, [12, 512, 1024])
    }

    func testRustCafAndOggOpusContainerRemuxRoundTrip() throws {
        // Minimal valid CAF/Opus container with 2 synthetic 20 ms CELT Opus packets
        let pkt1 = Data([0x98, 0x01, 0x02, 0x03, 0x04])
        let pkt2 = Data([0x98, 0x05, 0x06, 0x07])
        var caf = Data("caff".utf8)
        caf.append(contentsOf: [0x00, 0x01, 0x00, 0x00])
        // desc chunk (32 bytes)
        caf.append(Data("desc".utf8))
        var descSize = Int64(32).bigEndian
        caf.append(Data(bytes: &descSize, count: 8))
        var sampleRateBits = Double(48_000.0).bitPattern.bigEndian
        caf.append(Data(bytes: &sampleRateBits, count: 8))
        caf.append(Data("opus".utf8))
        var zero32 = UInt32(0).bigEndian
        var framesPerPacket = UInt32(960).bigEndian
        var channels = UInt32(1).bigEndian
        caf.append(Data(bytes: &zero32, count: 4)) // formatFlags
        caf.append(Data(bytes: &zero32, count: 4)) // bytesPerPacket
        caf.append(Data(bytes: &framesPerPacket, count: 4))
        caf.append(Data(bytes: &channels, count: 4))
        caf.append(Data(bytes: &zero32, count: 4)) // bitsPerChannel
        // pakt chunk (24 + 2 bytes)
        caf.append(Data("pakt".utf8))
        var paktSize = Int64(26).bigEndian
        caf.append(Data(bytes: &paktSize, count: 8))
        var numPackets = Int64(2).bigEndian
        var validFrames = Int64(2 * 960 - 312).bigEndian
        var priming = Int32(312).bigEndian
        var remainder = Int32(0).bigEndian
        caf.append(Data(bytes: &numPackets, count: 8))
        caf.append(Data(bytes: &validFrames, count: 8))
        caf.append(Data(bytes: &priming, count: 4))
        caf.append(Data(bytes: &remainder, count: 4))
        caf.append(contentsOf: [UInt8(pkt1.count), UInt8(pkt2.count)])
        // data chunk
        caf.append(Data("data".utf8))
        var dataSize = Int64(4 + pkt1.count + pkt2.count).bigEndian
        caf.append(Data(bytes: &dataSize, count: 8))
        caf.append(Data(bytes: &zero32, count: 4)) // editCount
        caf.append(pkt1)
        caf.append(pkt2)

        let upload = try XCTUnwrap(
            VoiceAudioContainerSupport.prepareForUpload(
                data: caf,
                fallbackMimeType: "audio/mp4",
                fallbackFilename: "voice-message.m4a"
            )
        )
        XCTAssertEqual(upload.mimeType, "audio/ogg")
        XCTAssertEqual(upload.filename, "voice-message.ogg")
        XCTAssertTrue(VoiceAudioContainerSupport.isOggContainer(upload.data))

        let playable = VoiceAudioContainerSupport.prepareForPlayback(
            data: upload.data,
            mimeType: "audio/ogg"
        )
        XCTAssertTrue(VoiceAudioContainerSupport.isCafContainer(playable))

        // Corrupt CAF must fail closed (nil) instead of uploading `caff` bytes as `audio/ogg`.
        let corruptCaf = Data("caff\u{00}\u{01}\u{00}\u{00}broken".utf8)
        XCTAssertNil(
            VoiceAudioContainerSupport.prepareForUpload(
                data: corruptCaf,
                fallbackMimeType: "audio/ogg",
                fallbackFilename: "voice-message.ogg"
            )
        )
    }

    func testAudioSessionLifecycleResetsCategoryBeforeDeactivatingAndRetriesOnBusy() {
        final class FakeAudioSessionController: SynaraAudioSessionControlling, @unchecked Sendable {
            enum FakeError: Error { case busy }
            private let lock = NSLock()
            var events: [String] = []
            var remainingBusyFailures = 1
            var onDeactivateSuccess: (() -> Void)?

            func setCategoryAmbient() throws {
                lock.lock()
                events.append("ambient")
                lock.unlock()
            }

            func deactivateNotifyingOthers() throws {
                lock.lock()
                events.append("deactivate")
                if remainingBusyFailures > 0 {
                    remainingBusyFailures -= 1
                    lock.unlock()
                    throw FakeError.busy
                }
                let callback = onDeactivateSuccess
                lock.unlock()
                callback?()
            }
        }

        let controller = FakeAudioSessionController()
        let lifecycle = SynaraAudioSessionLifecycle(
            controller: controller,
            retryDelays: [0.01, 0.02]
        )
        let deactivated = expectation(description: "Deactivated after transient busy failure")
        controller.onDeactivateSuccess = { deactivated.fulfill() }

        let gen = lifecycle.beginExclusiveUse()
        lifecycle.releaseVoiceInputSession(expectedGeneration: gen)

        wait(for: [deactivated], timeout: 1.0)
        XCTAssertEqual(controller.events, ["ambient", "deactivate", "ambient", "deactivate"])
    }

    func testAudioSessionLifecycleIgnoresStaleReleaseAfterNewSessionBegins() {
        final class RecordingAudioSessionController: SynaraAudioSessionControlling, @unchecked Sendable {
            var events: [String] = []
            func setCategoryAmbient() throws { events.append("ambient") }
            func deactivateNotifyingOthers() throws { events.append("deactivate") }
        }

        let controller = RecordingAudioSessionController()
        let lifecycle = SynaraAudioSessionLifecycle(controller: controller, retryDelays: [0.01])

        let firstGen = lifecycle.beginExclusiveUse()
        let secondGen = lifecycle.beginExclusiveUse()
        XCTAssertNotEqual(firstGen, secondGen)

        // Stale release from first session must not touch AVAudioSession.
        lifecycle.releaseVoiceInputSession(expectedGeneration: firstGen)
        XCTAssertTrue(controller.events.isEmpty)

        // Matching release tears down cleanly.
        lifecycle.releaseVoiceInputSession(expectedGeneration: secondGen)
        XCTAssertEqual(controller.events, ["ambient", "deactivate"])
    }
}
