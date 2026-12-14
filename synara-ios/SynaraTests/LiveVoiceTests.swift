@testable import Synara
import XCTest

final class LiveVoiceTests: XCTestCase {
    // MARK: - URL Validation

    func testEndpointURLValidationEnforcesWssWithLoopbackAndOptInLanExceptions() {
        switch LiveVoiceLogic.validateEndpointURL(
            "wss://voice.example.com/ws/amphionlive",
            allowInsecureLanWs: false
        ) {
        case let .success(url):
            XCTAssertEqual(url.absoluteString, "wss://voice.example.com/ws/amphionlive")
        case let .failure(error):
            XCTFail("Expected valid wss URL, got \(error)")
        }

        // Loopback plaintext ws:// is always allowed without opt-in.
        for loopback in [
            "ws://127.0.0.1:8765/ws/amphionlive",
            "ws://localhost:8765/ws/amphionlive",
            "ws://[::1]:8765/ws/amphionlive",
        ] {
            if case let .failure(error) = LiveVoiceLogic.validateEndpointURL(loopback, allowInsecureLanWs: false) {
                XCTFail("Expected loopback \(loopback) to be allowed, got \(error)")
            }
        }

        // Private LAN ws:// requires explicit opt-in.
        for lanURL in [
            "ws://192.168.1.42:8765/ws/amphionlive",
            "ws://voice-gateway.local:8765/ws/amphionlive",
        ] {
            XCTAssertEqual(
                LiveVoiceLogic.validateEndpointURL(lanURL, allowInsecureLanWs: false),
                .failure(.insecureSchemeRequiresOptIn)
            )
            if case let .failure(error) = LiveVoiceLogic.validateEndpointURL(lanURL, allowInsecureLanWs: true) {
                XCTFail("Expected opt-in LAN URL \(lanURL) to succeed, got \(error)")
            }
        }

        // Public plaintext ws:// is rejected even when LAN opt-in is enabled.
        XCTAssertEqual(
            LiveVoiceLogic.validateEndpointURL("ws://voice.example.com/ws/amphionlive", allowInsecureLanWs: true),
            .failure(.insecurePublicHostNotAllowed)
        )

        // Embedded credentials and non-WebSocket schemes are rejected.
        XCTAssertEqual(
            LiveVoiceLogic.validateEndpointURL(
                "wss://user:secret@voice.example.com/ws/amphionlive",
                allowInsecureLanWs: false
            ),
            .failure(.embeddedCredentialsNotAllowed)
        )
        XCTAssertEqual(
            LiveVoiceLogic.validateEndpointURL("https://voice.example.com/ws/amphionlive", allowInsecureLanWs: false),
            .failure(.unsupportedScheme)
        )
        XCTAssertEqual(
            LiveVoiceLogic.validateEndpointURL("   ", allowInsecureLanWs: false),
            .failure(.empty)
        )
    }

    // MARK: - Local Voice Summary Sanitization

    func testSanitizeForVoiceSummaryStripsCodeURLsSecretsAndCapsLength() {
        let syntheticJWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.dummysignature12345"
        let syntheticAPIKey = "sk-proj-syntheticTestKey1234567890"
        let syntheticGitHubToken = "ghp_syntheticTokenValue1234567890abcd"
        let syntheticMatrixToken = "syt_syntheticMatrixTokenValue123456"
        let raw = """
        Deployment completed for release 2.4.
        ```swift
        let secret = "should-not-be-spoken"
        print(secret)
        ```
        Check details at https://status.example.com/builds/42 or wss://voice.example.com/ws/amphionlive.
        Authorization: Bearer syntheticBearerToken987654321
        token=\(syntheticAPIKey)
        jwt: \(syntheticJWT)
        gh: \(syntheticGitHubToken)
        matrix: \(syntheticMatrixToken)
        All health checks are green.
        """

        let sanitized = LiveVoiceLogic.sanitizeForVoiceSummary(raw)

        XCTAssertTrue(sanitized.contains("Deployment completed for release 2.4."))
        XCTAssertTrue(sanitized.contains("All health checks are green."))
        XCTAssertTrue(sanitized.contains("[code omitted]"))
        XCTAssertTrue(sanitized.contains("[link omitted]"))
        XCTAssertTrue(sanitized.contains("[redacted]"))
        XCTAssertFalse(sanitized.contains("should-not-be-spoken"))
        XCTAssertFalse(sanitized.contains("status.example.com"))
        XCTAssertFalse(sanitized.contains("syntheticBearerToken987654321"))
        XCTAssertFalse(sanitized.contains(syntheticAPIKey))
        XCTAssertFalse(sanitized.contains(syntheticJWT))
        XCTAssertFalse(sanitized.contains(syntheticGitHubToken))
        XCTAssertFalse(sanitized.contains(syntheticMatrixToken))

        // Length cap defaults to 2,000 characters.
        let longBody = String(repeating: "status update ", count: 300)
        let capped = LiveVoiceLogic.sanitizeForVoiceSummary(longBody)
        XCTAssertLessThanOrEqual(capped.count, LiveVoiceLogic.maxSummaryCharacters)
        XCTAssertTrue(capped.hasSuffix("…"))
    }

    // MARK: - Protocol & Delegate Tool-Call Parsing

    func testProtocolEncodesSessionControlMessages() throws {
        let startJSON = try LiveVoiceProtocol.encodeSessionStart(mode: .delegation, voice: "default")
        let startData = try XCTUnwrap(startJSON.data(using: .utf8))
        let startObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: startData) as? [String: Any])
        XCTAssertEqual(startObj["type"] as? String, "session.start")
        XCTAssertEqual(startObj["mode"] as? String, "delegation")
        XCTAssertEqual(startObj["voice"] as? String, "default")
        XCTAssertEqual(startObj["input_sample_rate"] as? Int, 16_000)
        XCTAssertEqual(startObj["output_sample_rate"] as? Int, 48_000)

        let toolJSON = try LiveVoiceProtocol.encodeInputText(
            role: "tool",
            text: "Sent task to room.",
            callID: "call-42"
        )
        let toolData = try XCTUnwrap(toolJSON.data(using: .utf8))
        let toolObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: toolData) as? [String: Any])
        XCTAssertEqual(toolObj["type"] as? String, "input.text")
        XCTAssertEqual(toolObj["role"] as? String, "tool")
        XCTAssertEqual(toolObj["call_id"] as? String, "call-42")
        XCTAssertEqual(toolObj["text"] as? String, "Sent task to room.")

        let endJSON = try LiveVoiceProtocol.encodeSessionEnd()
        let endData = try XCTUnwrap(endJSON.data(using: .utf8))
        let endObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: endData) as? [String: Any])
        XCTAssertEqual(endObj["type"] as? String, "session.end")
    }

    func testProtocolParsesDelegateToolCallObjectAndStringifiedArguments() throws {
        let objectEventJSON = """
        {
          "type": "tool_call",
          "name": "delegate",
          "call_id": "call-1",
          "arguments": {
            "task": "Summarize the latest build failures",
            "room_id": "!room:example.org"
          }
        }
        """
        guard case let .toolCall(objectToolCall) = LiveVoiceProtocol.decodeServerEvent(from: objectEventJSON) else {
            return XCTFail("Expected toolCall event")
        }
        let parsedObject = try XCTUnwrap(LiveVoiceProtocol.parseDelegateCall(from: objectToolCall))
        XCTAssertEqual(parsedObject.callID, "call-1")
        XCTAssertEqual(parsedObject.taskText, "Summarize the latest build failures")
        XCTAssertEqual(parsedObject.targetRoomID, "!room:example.org")

        let stringifiedEventJSON = """
        {
          "type": "tool_call",
          "name": "delegate",
          "id": "call-2",
          "arguments": "{\\"prompt\\": \\"Draft release notes for v3.15\\"}"
        }
        """
        guard case let .toolCall(stringToolCall) = LiveVoiceProtocol.decodeServerEvent(from: stringifiedEventJSON) else {
            return XCTFail("Expected stringified toolCall event")
        }
        let parsedString = try XCTUnwrap(LiveVoiceProtocol.parseDelegateCall(from: stringToolCall))
        XCTAssertEqual(parsedString.callID, "call-2")
        XCTAssertEqual(parsedString.taskText, "Draft release notes for v3.15")
        XCTAssertNil(parsedString.targetRoomID)

        // Unknown tool names and blank tasks are ignored safely.
        let unknownTool = LiveVoiceToolCall(name: "shell", callID: "call-3", rawArguments: ["task": "rm -rf"])
        XCTAssertNil(LiveVoiceProtocol.parseDelegateCall(from: unknownTool))

        let blankDelegate = LiveVoiceToolCall(name: "delegate", callID: "call-4", rawArguments: ["task": "   "])
        XCTAssertNil(LiveVoiceProtocol.parseDelegateCall(from: blankDelegate))
    }

    func testProtocolDecodesLifecycleAndReplyEvents() {
        XCTAssertEqual(
            LiveVoiceProtocol.decodeServerEvent(from: #"{"type":"session.ready","session_id":"sess-1"}"#),
            .sessionReady(sessionID: "sess-1")
        )
        XCTAssertEqual(
            LiveVoiceProtocol.decodeServerEvent(from: #"{"type":"reply.text","delta":"Hello "}"#),
            .replyText(delta: "Hello ")
        )
        XCTAssertEqual(
            LiveVoiceProtocol.decodeServerEvent(from: #"{"type":"reply.done"}"#),
            .replyDone
        )
    }

    // MARK: - Anti-Howl Uplink Mute Gate

    func testAntiHowlMuteGateEnforcesPushToTalkPlaybackGuardAndAEC() {
        var gate = LiveVoiceUplinkGate()
        // Default is Push-to-Talk, not pressed -> blocked.
        XCTAssertTrue(gate.pushToTalkEnabled)
        XCTAssertFalse(gate.shouldTransmitUplink)

        // Holding PTT opens uplink when silent.
        gate.isPushToTalkPressed = true
        XCTAssertTrue(gate.shouldTransmitUplink)

        // Downlink playback engages the anti-howl mute guard even while holding PTT.
        gate.isDownlinkPlaying = true
        XCTAssertFalse(gate.shouldTransmitUplink)

        // Switching to hands-free still mutes during playback while playbackMuteGuardEnabled is true.
        gate.pushToTalkEnabled = false
        gate.isPushToTalkPressed = false
        gate.hardwareAECActive = true
        XCTAssertFalse(gate.shouldTransmitUplink)

        // Full-duplex hands-free barge-in requires both relaxed playback guard AND active hardware VPIO AEC.
        gate.playbackMuteGuardEnabled = false
        XCTAssertTrue(gate.shouldTransmitUplink)
        gate.hardwareAECActive = false
        XCTAssertFalse(gate.shouldTransmitUplink)

        // Playback finishes -> hands-free transmits again.
        gate.isDownlinkPlaying = false
        XCTAssertTrue(gate.shouldTransmitUplink)

        // Explicit mute or audio interruption always closes the gate.
        gate.isMuted = true
        XCTAssertFalse(gate.shouldTransmitUplink)
        gate.isMuted = false
        gate.isInterrupted = true
        XCTAssertFalse(gate.shouldTransmitUplink)
    }

    // MARK: - 80 ms PCM16 Framing

    func testPCM16FramerEmitsExact80ms2560ByteFrames() {
        var framer = LiveVoicePCM16Framer()
        XCTAssertEqual(LiveVoicePCM16Framer.frameByteCount, 2_560)

        // Partial chunk below 2,560 bytes stays buffered.
        let chunkA = Data(repeating: 0x11, count: 1_000)
        XCTAssertTrue(framer.append(chunkA).isEmpty)
        XCTAssertEqual(framer.bufferedByteCount, 1_000)

        // Next chunk crosses two full frames (1,000 + 4,500 = 5,500 -> 2 frames + 380 remainder).
        let chunkB = Data(repeating: 0x22, count: 4_500)
        let frames = framer.append(chunkB)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0].count, 2_560)
        XCTAssertEqual(frames[1].count, 2_560)
        XCTAssertEqual(frames[0].prefix(1_000), chunkA)
        XCTAssertEqual(frames[0].dropFirst(1_000), Data(repeating: 0x22, count: 1_560))
        XCTAssertEqual(framer.bufferedByteCount, 380)

        // Flush zero-pads the remainder to an exact 2,560-byte frame.
        let flushed = framer.flushPadded()
        XCTAssertEqual(flushed?.count, 2_560)
        XCTAssertEqual(flushed?.prefix(380), Data(repeating: 0x22, count: 380))
        XCTAssertEqual(flushed?.dropFirst(380), Data(count: 2_560 - 380))
        XCTAssertEqual(framer.bufferedByteCount, 0)
        XCTAssertNil(framer.flushPadded())

        // Reset discards buffered remainder without emitting.
        _ = framer.append(Data(repeating: 0x33, count: 512))
        framer.reset()
        XCTAssertEqual(framer.bufferedByteCount, 0)
        XCTAssertNil(framer.flushPadded())
    }

    func testPCM16RMSLevelHandlesSilenceAndUnalignedSlices() {
        XCTAssertEqual(LiveVoicePCM16Framer.rmsLevel(pcm16LE: Data(count: 64)), 0)

        // Build an unaligned Data slice containing constant amplitude 8192 (0x2000 LE).
        var raw = Data([0xFF])
        for _ in 0..<16 {
            raw.append(contentsOf: [0x00, 0x20])
        }
        let unalignedSlice = raw.dropFirst(1)
        let level = LiveVoicePCM16Framer.rmsLevel(pcm16LE: unalignedSlice)
        XCTAssertGreaterThan(level, 0.5)
        XCTAssertLessThanOrEqual(level, 1.0)
    }

    // MARK: - Settings Defaults & Write-Only Token Store

    @MainActor
    func testSettingsDefaultsAndWriteOnlyTokenStoreLifecycle() throws {
        let settings = InMemorySettingsStore()
        XCTAssertTrue(LiveVoiceSettings.isPushToTalk(in: settings))
        XCTAssertFalse(LiveVoiceSettings.allowInsecureLanWs(in: settings))
        XCTAssertFalse(LiveVoiceSettings.isConfigured(in: settings))

        settings.setString("wss://voice.example.com/ws/amphionlive", for: LiveVoiceSettings.endpointURLKey)
        XCTAssertTrue(LiveVoiceSettings.isConfigured(in: settings))

        let tokenStore = InMemoryLiveVoiceTokenStore()
        let service = LiveVoiceService(tokenStore: tokenStore, logger: MockLoggingService())
        XCTAssertFalse(service.hasStoredToken)

        try service.saveBearerToken("synthetic-bearer-token-value")
        XCTAssertTrue(service.hasStoredToken)
        XCTAssertEqual(try tokenStore.loadToken(), "synthetic-bearer-token-value")

        try service.clearBearerToken()
        XCTAssertFalse(service.hasStoredToken)
        XCTAssertNil(try tokenStore.loadToken())
    }
}
