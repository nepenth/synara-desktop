import AVFoundation
import Foundation
import Security

enum LiveVoiceMode: String, Codable, Equatable, Sendable {
    case delegation
    case qa
}

enum LiveVoicePreset: String, CaseIterable, Identifiable, Equatable, Sendable {
    case `default`
    case alloy
    case echo
    case nova
    case shimmer

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .default:
            return String(localized: "Default")
        case .alloy:
            return "Alloy"
        case .echo:
            return "Echo"
        case .nova:
            return "Nova"
        case .shimmer:
            return "Shimmer"
        }
    }
}

/// Device-local settings for Beta Live Voice (AmphionLive `/ws/amphionlive`).
///
/// The bearer token is never stored in `UserDefaults`; it lives in a dedicated
/// app-only Keychain entry via `KeychainLiveVoiceTokenStore`.
enum LiveVoiceSettings {
    static let endpointURLKey = "synara.settings.liveVoice.endpointURL"
    static let voicePresetKey = "synara.settings.liveVoice.voicePreset"
    static let pushToTalkKey = "synara.settings.liveVoice.pushToTalk"
    static let allowInsecureLanWsKey = "synara.settings.liveVoice.allowInsecureLanWs"

    static var registeredDefaults: [String: Bool] {
        [
            pushToTalkKey: true,
        ]
    }

    static func endpointURLString(in settings: SettingsStoring) -> String {
        settings.string(for: endpointURLKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func voicePreset(in settings: SettingsStoring) -> LiveVoicePreset {
        guard let raw = settings.string(for: voicePresetKey),
              let preset = LiveVoicePreset(rawValue: raw) else {
            return .default
        }
        return preset
    }

    static func isPushToTalk(in settings: SettingsStoring) -> Bool {
        settings.bool(for: pushToTalkKey)
    }

    static func allowInsecureLanWs(in settings: SettingsStoring) -> Bool {
        settings.bool(for: allowInsecureLanWsKey)
    }

    static func validatedEndpointURL(in settings: SettingsStoring) -> URL? {
        let raw = endpointURLString(in: settings)
        let allowLan = allowInsecureLanWs(in: settings)
        if case let .success(url) = LiveVoiceLogic.validateEndpointURL(raw, allowInsecureLanWs: allowLan) {
            return url
        }
        return nil
    }

    static func isConfigured(in settings: SettingsStoring) -> Bool {
        validatedEndpointURL(in: settings) != nil
    }
}

// MARK: - Write-Only Keychain Token Storage

protocol LiveVoiceTokenStoring: Sendable {
    func hasToken() -> Bool
    func saveToken(_ token: String) throws
    func loadToken() throws -> String?
    func clearToken() throws
}

enum LiveVoiceTokenStoreError: LocalizedError, Equatable {
    case keychainFailure(status: Int32)

    var errorDescription: String? {
        switch self {
        case .keychainFailure:
            return String(localized: "Could not update Live Voice token in Keychain.")
        }
    }
}

/// App-only Keychain storage for the AmphionLive bearer token.
///
/// Uses a dedicated Keychain service (`app.synara.ios.live-voice`) and account
/// (`amphion-bearer-token`), separate from Matrix session credentials and never
/// shared with app extensions. The UI only observes `hasToken()`.
final class KeychainLiveVoiceTokenStore: LiveVoiceTokenStoring, @unchecked Sendable {
    static let serviceName = "app.synara.ios.live-voice"
    static let accountName = "amphion-bearer-token"

    private let service: String
    private let account: String

    init(
        service: String = KeychainLiveVoiceTokenStore.serviceName,
        account: String = KeychainLiveVoiceTokenStore.accountName
    ) {
        self.service = service
        self.account = account
    }

    func hasToken() -> Bool {
        var query = baseQuery()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    func saveToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            try clearToken()
            return
        }
        let data = Data(trimmed.utf8)
        let query = baseQuery()
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw LiveVoiceTokenStoreError.keychainFailure(status: updateStatus)
        }
        var addQuery = query
        for (key, value) in attributes {
            addQuery[key] = value
        }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw LiveVoiceTokenStoreError.keychainFailure(status: addStatus)
        }
    }

    func loadToken() throws -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw LiveVoiceTokenStoreError.keychainFailure(status: status)
        }
        guard let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              token.isEmpty == false else {
            return nil
        }
        return token
    }

    func clearToken() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LiveVoiceTokenStoreError.keychainFailure(status: status)
        }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

final class InMemoryLiveVoiceTokenStore: LiveVoiceTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    init(initialToken: String? = nil) {
        self.token = initialToken
    }

    func hasToken() -> Bool {
        lock.withLock { token?.isEmpty == false }
    }

    func saveToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.withLock {
            self.token = trimmed.isEmpty ? nil : trimmed
        }
    }

    func loadToken() throws -> String? {
        lock.withLock { token }
    }

    func clearToken() throws {
        lock.withLock { token = nil }
    }
}

// MARK: - Pure Validation, Sanitization, Anti-Howl Gate, Framing & Protocol

enum LiveVoiceURLValidationError: LocalizedError, Equatable, Sendable {
    case empty
    case invalidURL
    case embeddedCredentialsNotAllowed
    case unsupportedScheme
    case insecureSchemeRequiresOptIn
    case insecurePublicHostNotAllowed

    var errorDescription: String? {
        switch self {
        case .empty:
            return String(localized: "Enter a Live Voice WebSocket URL.")
        case .invalidURL:
            return String(localized: "Enter a valid WebSocket URL (for example, wss://voice.example.com/ws/amphionlive).")
        case .embeddedCredentialsNotAllowed:
            return String(localized: "Do not include credentials in the Live Voice URL. Use the Keychain bearer token field instead.")
        case .unsupportedScheme:
            return String(localized: "Live Voice requires a wss:// WebSocket URL.")
        case .insecureSchemeRequiresOptIn:
            return String(localized: "Plaintext ws:// on LAN hosts requires enabling Allow insecure LAN ws:// below.")
        case .insecurePublicHostNotAllowed:
            return String(localized: "Plaintext ws:// is only allowed on localhost or opt-in private LAN hosts. Use wss:// instead.")
        }
    }
}

/// Anti-howl microphone uplink gate.
///
/// Defaults to Push-to-Talk with playback mic-mute enabled so loudspeaker output
/// cannot feed back into the microphone. Hands-free full-duplex barge-in is only
/// permitted when hardware Voice-Processing I/O (VPIO) AEC is active and the
/// playback mute guard is explicitly relaxed.
struct LiveVoiceUplinkGate: Equatable, Sendable {
    var pushToTalkEnabled: Bool = true
    var isPushToTalkPressed: Bool = false
    var isMuted: Bool = false
    var isDownlinkPlaying: Bool = false
    var playbackMuteGuardEnabled: Bool = true
    var hardwareAECActive: Bool = false
    var isInterrupted: Bool = false

    var shouldTransmitUplink: Bool {
        guard isInterrupted == false, isMuted == false else {
            return false
        }
        if isDownlinkPlaying {
            if pushToTalkEnabled || playbackMuteGuardEnabled || hardwareAECActive == false {
                return false
            }
        }
        if pushToTalkEnabled {
            return isPushToTalkPressed
        }
        return true
    }
}

/// Accumulates 16 kHz mono Int16 LE PCM bytes into exact 80 ms (`2,560`-byte)
/// AmphionLive uplink frames.
struct LiveVoicePCM16Framer: Sendable {
    static let sampleRate = 16_000
    static let frameDurationMilliseconds = 80
    static let samplesPerFrame = 1_280
    static let frameByteCount = 2_560

    private var buffer = Data()

    var bufferedByteCount: Int {
        buffer.count
    }

    mutating func append(_ pcmBytes: Data) -> [Data] {
        guard pcmBytes.isEmpty == false else { return [] }
        buffer.append(pcmBytes)

        var frames: [Data] = []
        while buffer.count >= Self.frameByteCount {
            let frame = Data(buffer.prefix(Self.frameByteCount))
            buffer.removeFirst(Self.frameByteCount)
            frames.append(frame)
        }
        return frames
    }

    /// Flush any partial buffered PCM as a zero-padded `2,560`-byte frame.
    mutating func flushPadded() -> Data? {
        guard buffer.isEmpty == false else { return nil }
        var frame = Data(buffer.prefix(Self.frameByteCount))
        if frame.count < Self.frameByteCount {
            frame.append(Data(count: Self.frameByteCount - frame.count))
        }
        buffer.removeAll(keepingCapacity: true)
        return frame
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    /// Compute normalized RMS audio level (`0...1`) from little-endian Int16 PCM.
    static func rmsLevel(pcm16LE data: Data) -> Float {
        let sampleCount = data.count / 2
        guard sampleCount > 0 else { return 0 }
        var sumSquares: Double = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for index in 0..<sampleCount {
                let offset = index * 2
                let lo = UInt16(base.load(fromByteOffset: offset, as: UInt8.self))
                let hi = UInt16(base.load(fromByteOffset: offset + 1, as: UInt8.self))
                let sample = Int16(bitPattern: lo | (hi << 8))
                let normalized = Double(sample) / 32_768.0
                sumSquares += normalized * normalized
            }
        }
        let rms = sqrt(sumSquares / Double(sampleCount))
        let boosted = min(1.0, max(0.0, rms * 3.5))
        return Float(boosted)
    }
}

enum LiveVoiceLogic {
    static let inputSampleRate = 16_000
    static let outputSampleRate = 48_000
    static let maxSummaryCharacters = 2_000

    /// Validate an AmphionLive endpoint URL.
    ///
    /// - `wss://` is required for remote endpoints.
    /// - Plaintext `ws://` is allowed on loopback (`localhost`, `127.0.0.0/8`, `::1`).
    /// - Plaintext `ws://` on private LAN hosts requires `allowInsecureLanWs == true`.
    /// - Embedded `user:pass@` URL credentials are always rejected.
    static func validateEndpointURL(
        _ raw: String,
        allowInsecureLanWs: Bool
    ) -> Result<URL, LiveVoiceURLValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return .failure(.empty)
        }
        guard let components = URLComponents(string: trimmed),
              let url = components.url,
              let scheme = components.scheme?.lowercased(),
              let rawHost = components.host,
              rawHost.isEmpty == false else {
            return .failure(.invalidURL)
        }
        if components.user != nil || components.password != nil {
            return .failure(.embeddedCredentialsNotAllowed)
        }

        switch scheme {
        case "wss":
            return .success(url)
        case "ws":
            let normalizedHost = normalizeHost(rawHost)
            if isLoopbackHost(normalizedHost) {
                return .success(url)
            }
            if isPrivateOrLanHost(normalizedHost) {
                return allowInsecureLanWs
                    ? .success(url)
                    : .failure(.insecureSchemeRequiresOptIn)
            }
            return .failure(.insecurePublicHostNotAllowed)
        default:
            return .failure(.unsupportedScheme)
        }
    }

    /// Locally sanitize a timeline text message before sending it to AmphionLive
    /// for spoken summarization. Strips fenced code blocks, bare URLs, private
    /// keys, and common API keys/tokens, and caps the output to `maxLength` chars.
    static func sanitizeForVoiceSummary(
        _ raw: String,
        maxLength: Int = maxSummaryCharacters
    ) -> String {
        let limit = max(1, maxLength)
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")

        let rules: [(pattern: String, replacement: String)] = [
            // Fenced code blocks (``` or ~~~)
            ("(?s)```[^\\n]*\\n.*?```", " [code omitted] "),
            ("(?s)~~~[^\\n]*\\n.*?~~~", " [code omitted] "),
            ("```[^`]+```", " [code omitted] "),
            // PEM private keys
            ("(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----", "[redacted]"),
            // Bearer headers and JWTs
            ("(?i)\\bBearer\\s+[A-Za-z0-9._~+/=-]{8,}", "Bearer [redacted]"),
            ("\\beyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\b", "[redacted]"),
            // Provider API keys and Matrix tokens
            ("\\b(?:sk-ant-|sk-proj-|sk-)[A-Za-z0-9._-]{12,}\\b", "[redacted]"),
            ("\\b(?:gh[pousr]|github_pat|glpat|syt|syd|syn)_[A-Za-z0-9._-]{12,}\\b", "[redacted]"),
            ("\\bxox[baprs]-[A-Za-z0-9-]{10,}\\b", "[redacted]"),
            ("\\bAKIA[0-9A-Z]{16}\\b", "[redacted]"),
            ("\\bAIza[0-9A-Za-z_-]{30,}\\b", "[redacted]"),
            // Generic key=value / token: value secrets
            ("(?i)\\b(api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|secret[_-]?key|client[_-]?secret|password|token)\\s*([:=])\\s*[\"']?[A-Za-z0-9._~+/=-]{8,}[\"']?", "$1$2 [redacted]"),
            // Bare URLs
            ("(?i)\\b(?:https?|wss?|ftp)://[^\\s<>()\"']+", "[link omitted]"),
        ]

        for rule in rules {
            text = text.replacingOccurrences(
                of: rule.pattern,
                with: rule.replacement,
                options: .regularExpression
            )
        }

        // Collapse excessive whitespace while preserving sentence readability.
        text = text.replacingOccurrences(
            of: "[ \\t]{2,}",
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "\\n{3,}",
            with: "\n\n",
            options: .regularExpression
        )
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard text.count > limit else {
            return text
        }
        if limit == 1 {
            return "…"
        }
        let endIndex = text.index(text.startIndex, offsetBy: limit - 1)
        let prefix = String(text[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + "…"
    }

    private static func normalizeHost(_ host: String) -> String {
        var normalized = host.lowercased()
        if normalized.hasPrefix("["), normalized.hasSuffix("]"), normalized.count >= 2 {
            normalized.removeFirst()
            normalized.removeLast()
        }
        if normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        return normalized
    }

    static func isLoopbackHost(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" {
            return true
        }
        if let octets = parseIPv4(host), octets[0] == 127 {
            return true
        }
        return false
    }

    static func isPrivateOrLanHost(_ host: String) -> Bool {
        if let octets = parseIPv4(host) {
            if octets[0] == 10 { return true }
            if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
            if octets[0] == 192 && octets[1] == 168 { return true }
            if octets[0] == 169 && octets[1] == 254 { return true }
            if octets[0] == 100 && (64...127).contains(octets[1]) { return true }
            return false
        }
        if host.contains(":") {
            // Unique local (fc00::/7) and link-local (fe80::/10) IPv6
            if host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe8")
                || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb") {
                return true
            }
            return false
        }
        if host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") {
            return true
        }
        // Single-label local hostname without dots (for example, local mDNS/router host)
        return host.contains(".") == false
    }

    private static func parseIPv4(_ host: String) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt8] = []
        octets.reserveCapacity(4)
        for part in parts {
            guard part.isEmpty == false, let value = UInt8(part) else { return nil }
            octets.append(value)
        }
        return octets
    }
}

// MARK: - AmphionLive Wire Protocol

struct LiveVoiceToolCall: Equatable, Sendable {
    let name: String
    let callID: String?
    let rawArguments: [String: String]
}

struct LiveVoiceDelegateCall: Equatable, Sendable {
    let callID: String?
    let taskText: String
    let targetRoomID: String?
}

struct LiveVoiceDelegateResult: Equatable, Sendable {
    let accepted: Bool
    let summary: String
}

enum LiveVoiceServerEvent: Equatable, Sendable {
    case sessionReady(sessionID: String?)
    case replyText(delta: String)
    case replyDone
    case toolCall(LiveVoiceToolCall)
    case error(message: String)
    case unknown(type: String)
}

enum LiveVoiceProtocol {
    static func encodeSessionStart(
        mode: LiveVoiceMode,
        voice: String,
        inputSampleRate: Int = LiveVoiceLogic.inputSampleRate,
        outputSampleRate: Int = LiveVoiceLogic.outputSampleRate
    ) throws -> String {
        let payload: [String: Any] = [
            "type": "session.start",
            "mode": mode.rawValue,
            "voice": voice,
            "input_sample_rate": inputSampleRate,
            "output_sample_rate": outputSampleRate,
        ]
        return try encodeJSONObject(payload)
    }

    static func encodeInputText(
        role: String,
        text: String,
        callID: String? = nil
    ) throws -> String {
        var payload: [String: Any] = [
            "type": "input.text",
            "role": role,
            "text": text,
        ]
        if let callID, callID.isEmpty == false {
            payload["call_id"] = callID
        }
        return try encodeJSONObject(payload)
    }

    static func encodeSessionEnd() throws -> String {
        try encodeJSONObject(["type": "session.end"])
    }

    static func decodeServerEvent(from jsonString: String) -> LiveVoiceServerEvent? {
        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else {
            return nil
        }

        switch type {
        case "session.ready":
            let sessionID = (object["session_id"] as? String) ?? (object["sessionId"] as? String)
            return .sessionReady(sessionID: sessionID)
        case "reply.text":
            let delta = (object["delta"] as? String) ?? (object["text"] as? String) ?? ""
            return .replyText(delta: delta)
        case "reply.done":
            return .replyDone
        case "tool_call":
            guard let name = object["name"] as? String, name.isEmpty == false else {
                return .unknown(type: type)
            }
            let callID = (object["call_id"] as? String)
                ?? (object["callId"] as? String)
                ?? (object["id"] as? String)
            let args = extractStringArguments(from: object["arguments"] ?? object["args"])
            return .toolCall(LiveVoiceToolCall(name: name, callID: callID, rawArguments: args))
        case "error":
            let message = (object["message"] as? String)
                ?? (object["error"] as? String)
                ?? String(localized: "Live Voice session error.")
            return .error(message: message)
        default:
            return .unknown(type: type)
        }
    }

    /// Extract a validated Matrix-room `delegate` dispatch request from a server `tool_call`.
    static func parseDelegateCall(from toolCall: LiveVoiceToolCall) -> LiveVoiceDelegateCall? {
        guard toolCall.name == "delegate" else {
            return nil
        }
        let candidateKeys = ["task", "prompt", "message", "instruction", "text", "body"]
        let taskText = candidateKeys
            .compactMap { toolCall.rawArguments[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.isEmpty == false }
        guard let taskText else {
            return nil
        }
        let roomID = (toolCall.rawArguments["room_id"] ?? toolCall.rawArguments["roomId"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return LiveVoiceDelegateCall(
            callID: toolCall.callID,
            taskText: taskText,
            targetRoomID: roomID?.isEmpty == false ? roomID : nil
        )
    }

    private static func extractStringArguments(from raw: Any?) -> [String: String] {
        var dict: [String: Any]?
        if let direct = raw as? [String: Any] {
            dict = direct
        } else if let jsonString = raw as? String,
                  let data = jsonString.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = parsed
        }
        guard let dict else { return [:] }
        var result: [String: String] = [:]
        for (key, value) in dict {
            if let str = value as? String {
                result[key] = str
            }
        }
        return result
    }

    private static func encodeJSONObject(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [])
        guard let string = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "LiveVoiceProtocol", code: 1)
        }
        return string
    }
}

// MARK: - Thread-Safe Real-Time Audio Bridge

private final class LiveVoiceAudioBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var gate = LiveVoiceUplinkGate()
    private var framer = LiveVoicePCM16Framer()
    private var lastLevelDispatchTime: TimeInterval = 0
    private var pendingPlaybackBuffers: Int = 0

    let onUplinkFrame: @Sendable (Data) -> Void
    let onMicLevel: @Sendable (Float) -> Void
    let onDownlinkPlayingChanged: @Sendable (Bool) -> Void

    init(
        onUplinkFrame: @escaping @Sendable (Data) -> Void,
        onMicLevel: @escaping @Sendable (Float) -> Void,
        onDownlinkPlayingChanged: @escaping @Sendable (Bool) -> Void
    ) {
        self.onUplinkFrame = onUplinkFrame
        self.onMicLevel = onMicLevel
        self.onDownlinkPlayingChanged = onDownlinkPlayingChanged
    }

    func updateGate(_ mutate: (inout LiveVoiceUplinkGate) -> Void) -> (shouldFlush: Data?, isOpen: Bool) {
        lock.withLock {
            let wasOpen = gate.shouldTransmitUplink
            mutate(&gate)
            let isOpen = gate.shouldTransmitUplink
            if wasOpen && isOpen == false {
                let flushed = gate.isInterrupted || gate.isMuted ? nil : framer.flushPadded()
                if flushed == nil {
                    framer.reset()
                }
                return (flushed, false)
            }
            if isOpen == false {
                framer.reset()
            }
            return (nil, isOpen)
        }
    }

    func resetFramer() {
        lock.withLock {
            framer.reset()
        }
    }

    func handleCapturedPCM16(_ pcm16Data: Data) {
        let level = LiveVoicePCM16Framer.rmsLevel(pcm16LE: pcm16Data)
        let now = ProcessInfo.processInfo.systemUptime

        let (framesToSend, emitLevel): ([Data], Float?) = lock.withLock {
            guard gate.shouldTransmitUplink else {
                framer.reset()
                if now - lastLevelDispatchTime >= 0.08 {
                    lastLevelDispatchTime = now
                    return ([], 0)
                }
                return ([], nil)
            }

            let frames = framer.append(pcm16Data)
            var dispatchedLevel: Float?
            if now - lastLevelDispatchTime >= 0.06 {
                lastLevelDispatchTime = now
                dispatchedLevel = level
            }
            return (frames, dispatchedLevel)
        }

        if let emitLevel {
            onMicLevel(emitLevel)
        }
        for frame in framesToSend {
            onUplinkFrame(frame)
        }
    }

    func notePlaybackBufferScheduled() {
        let becamePlaying: Bool = lock.withLock {
            pendingPlaybackBuffers += 1
            let changed = pendingPlaybackBuffers == 1
            if changed {
                gate.isDownlinkPlaying = true
                if gate.shouldTransmitUplink == false {
                    framer.reset()
                }
            }
            return changed
        }
        if becamePlaying {
            onDownlinkPlayingChanged(true)
        }
    }

    func notePlaybackBufferCompleted() {
        let becameIdle: Bool = lock.withLock {
            pendingPlaybackBuffers = max(0, pendingPlaybackBuffers - 1)
            let changed = pendingPlaybackBuffers == 0
            if changed {
                gate.isDownlinkPlaying = false
            }
            return changed
        }
        if becameIdle {
            onDownlinkPlayingChanged(false)
        }
    }

    func resetPlaybackTracking() {
        let wasPlaying: Bool = lock.withLock {
            let previous = pendingPlaybackBuffers > 0
            pendingPlaybackBuffers = 0
            gate.isDownlinkPlaying = false
            return previous
        }
        if wasPlaying {
            onDownlinkPlayingChanged(false)
        }
    }
}

// MARK: - Live Voice Session State & Coordinator

enum LiveVoiceSessionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case paused
    case error
}

enum LiveVoiceError: LocalizedError {
    case microphonePermissionDenied
    case audioEngineUnavailable
    case notConfigured(String)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return String(localized: "Microphone access is off. Enable Microphone for Synara in Settings to use Live Voice.")
        case .audioEngineUnavailable:
            return String(localized: "Audio hardware is unavailable right now.")
        case let .notConfigured(reason):
            return reason
        }
    }
}

/// Native iOS AmphionLive `/ws/amphionlive` voice session coordinator.
///
/// Audio design:
/// - Configures `AVAudioSession` with `.playAndRecord`, mode `.voiceChat` (hardware
///   Voice-Processing I/O echo cancellation), and Bluetooth HFP / A2DP / speaker routing
///   for iPhone, AirPods, and CarPlay.
/// - Resamples hardware capture rate to 16 kHz mono PCM16 LE via `AVAudioConverter` in
///   exact 80 ms (`2,560`-byte) binary WebSocket frames.
/// - Plays incoming 48 kHz mono PCM16 LE binary frames through `AVAudioPlayerNode` with
///   zero PCM ever written to disk.
/// - Handles phone call / Siri interruptions and AirPods / CarPlay route changes cleanly.
@MainActor
final class LiveVoiceService: NSObject, ObservableObject {
    static let shared = LiveVoiceService()

    @Published private(set) var state: LiveVoiceSessionState = .disconnected
    @Published private(set) var activeRoomID: String?
    @Published private(set) var activeMode: LiveVoiceMode = .delegation
    @Published private(set) var isPushToTalk = true
    @Published private(set) var isPushToTalkPressed = false
    @Published private(set) var isMuted = false
    @Published private(set) var isDownlinkPlaying = false
    @Published private(set) var hardwareAECActive = false
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var liveCaption = ""
    @Published private(set) var lastDelegateNotice: String?
    @Published private(set) var audioRouteLabel: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasStoredToken = false

    private let tokenStore: LiveVoiceTokenStoring
    private let logger: LoggingServicing

    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var delegateHandler: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)?
    private var pendingSummaryPrompt: String?
    private var sessionReady = false

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var audioBridge: LiveVoiceAudioBridge?
    private var activeInputSampleRate: Double = 0
    private var notificationObservers: [NSObjectProtocol] = []

    private static let uplinkFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(LiveVoiceLogic.inputSampleRate),
        channels: 1,
        interleaved: true
    )!

    private static let downlinkPlaybackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(LiveVoiceLogic.outputSampleRate),
        channels: 1,
        interleaved: false
    )!

    init(
        tokenStore: LiveVoiceTokenStoring = KeychainLiveVoiceTokenStore(),
        logger: LoggingServicing = AppLogger()
    ) {
        self.tokenStore = tokenStore
        self.logger = logger
        super.init()
        self.hasStoredToken = tokenStore.hasToken()
    }

    // MARK: - Token Management (Write-Only for UI)

    func refreshTokenPresence() {
        hasStoredToken = tokenStore.hasToken()
    }

    func saveBearerToken(_ rawToken: String) throws {
        try tokenStore.saveToken(rawToken)
        hasStoredToken = tokenStore.hasToken()
    }

    func clearBearerToken() throws {
        try tokenStore.clearToken()
        hasStoredToken = tokenStore.hasToken()
    }

    // MARK: - Session Lifecycle

    func connect(
        roomID: String,
        mode: LiveVoiceMode = .delegation,
        settings: SettingsStoring,
        onDelegateTask: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)? = nil
    ) async {
        let rawEndpoint = LiveVoiceSettings.endpointURLString(in: settings)
        let allowLan = LiveVoiceSettings.allowInsecureLanWs(in: settings)

        let endpointURL: URL
        switch LiveVoiceLogic.validateEndpointURL(rawEndpoint, allowInsecureLanWs: allowLan) {
        case let .success(url):
            endpointURL = url
        case let .failure(error):
            state = .error
            errorMessage = error.localizedDescription
            return
        }

        if state == .connected || state == .connecting {
            endSession()
        }

        // Stop any timeline voice-note playback before taking the audio session.
        RoomVoiceCoordinator.shared.stopPlayback()

        let micGranted = await requestMicrophonePermission()
        guard micGranted else {
            state = .error
            errorMessage = LiveVoiceError.microphonePermissionDenied.localizedDescription
            return
        }

        activeRoomID = roomID
        activeMode = mode
        delegateHandler = onDelegateTask
        isPushToTalk = LiveVoiceSettings.isPushToTalk(in: settings)
        isPushToTalkPressed = false
        isMuted = false
        isDownlinkPlaying = false
        micLevel = 0
        liveCaption = ""
        lastDelegateNotice = nil
        errorMessage = nil
        sessionReady = false
        state = .connecting

        do {
            try startAudioPipeline()
        } catch {
            tearDownAudioPipeline()
            state = .error
            errorMessage = LiveVoiceError.audioEngineUnavailable.localizedDescription
            return
        }

        var request = URLRequest(url: endpointURL)
        if let token = try? tokenStore.loadToken(), token.isEmpty == false {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: request)
        urlSession = session
        webSocketTask = task
        task.resume()

        logger.info("Live Voice connecting", category: .app)

        let voice = LiveVoiceSettings.voicePreset(in: settings).rawValue
        do {
            let startPayload = try LiveVoiceProtocol.encodeSessionStart(
                mode: mode,
                voice: voice,
                inputSampleRate: LiveVoiceLogic.inputSampleRate,
                outputSampleRate: LiveVoiceLogic.outputSampleRate
            )
            try await task.send(.string(startPayload))
        } catch {
            logger.error("Live Voice handshake send failed", category: .app)
            tearDownConnection(sendEndEvent: false)
            tearDownAudioPipeline()
            state = .error
            errorMessage = String(localized: "Could not connect to Live Voice.")
            return
        }

        startReceiveLoop(task: task)
    }

    /// Locally sanitize a timeline text message and ask AmphionLive to speak a
    /// concise summary. Reuses an active session in this room or connects in `qa` mode.
    func summarizeMessage(
        _ rawText: String,
        in roomID: String,
        settings: SettingsStoring,
        onDelegateTask: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)? = nil
    ) async {
        let sanitized = LiveVoiceLogic.sanitizeForVoiceSummary(rawText)
        guard sanitized.isEmpty == false else {
            errorMessage = String(localized: "Nothing to summarize in this message.")
            return
        }

        let prompt = "Summarize this message concisely for voice playback:\n\n\(sanitized)"

        if activeRoomID == roomID, state == .connected, sessionReady {
            liveCaption = ""
            await sendUserText(prompt)
            return
        }

        pendingSummaryPrompt = prompt
        await connect(
            roomID: roomID,
            mode: .qa,
            settings: settings,
            onDelegateTask: onDelegateTask
        )
    }

    func setPushToTalk(_ enabled: Bool, settings: SettingsStoring? = nil) {
        isPushToTalk = enabled
        if enabled {
            isPushToTalkPressed = false
        }
        settings?.set(enabled, for: LiveVoiceSettings.pushToTalkKey)
        if let bridge = audioBridge {
            let (flushed, _) = bridge.updateGate { gate in
                gate.pushToTalkEnabled = enabled
                gate.isPushToTalkPressed = enabled ? false : gate.isPushToTalkPressed
            }
            if let flushed {
                sendUplinkPCMFrame(flushed)
            }
        }
    }

    func setPushToTalkPressed(_ pressed: Bool) {
        guard state == .connected, isPushToTalk else { return }
        guard isPushToTalkPressed != pressed else { return }
        isPushToTalkPressed = pressed
        if let bridge = audioBridge {
            let (flushed, _) = bridge.updateGate { gate in
                gate.isPushToTalkPressed = pressed
            }
            if let flushed {
                sendUplinkPCMFrame(flushed)
            }
        }
        if pressed == false {
            micLevel = 0
        }
    }

    func toggleMute() {
        isMuted.toggle()
        let muted = isMuted
        if let bridge = audioBridge {
            _ = bridge.updateGate { gate in
                gate.isMuted = muted
            }
        }
        if muted {
            micLevel = 0
        }
    }

    func resumeAfterInterruption() {
        guard state == .paused else { return }
        do {
            try restartAudioEngineForActiveSession()
            _ = audioBridge?.updateGate { gate in
                gate.isInterrupted = false
            }
            state = sessionReady ? .connected : .connecting
            errorMessage = nil
        } catch {
            state = .error
            errorMessage = LiveVoiceError.audioEngineUnavailable.localizedDescription
        }
    }

    func dismissError() {
        errorMessage = nil
        if state == .error {
            state = .disconnected
        }
    }

    func endSession() {
        let wasActive = state != .disconnected || webSocketTask != nil || audioEngine != nil
        pendingSummaryPrompt = nil
        sessionReady = false
        delegateHandler = nil

        tearDownConnection(sendEndEvent: true)
        tearDownAudioPipeline()

        state = .disconnected
        activeRoomID = nil
        isPushToTalkPressed = false
        isMuted = false
        isDownlinkPlaying = false
        hardwareAECActive = false
        micLevel = 0
        liveCaption = ""
        lastDelegateNotice = nil
        audioRouteLabel = nil
        errorMessage = nil

        if wasActive {
            logger.info("Live Voice ended", category: .app)
        }
    }

    // MARK: - WebSocket Receive & Outbound Helpers

    private func startReceiveLoop(task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while Task.isCancelled == false {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    switch message {
                    case let .data(pcm48k):
                        self.enqueueDownlinkPCM48k(pcm48k)
                    case let .string(text):
                        await self.handleServerTextMessage(text)
                    @unknown default:
                        break
                    }
                } catch {
                    guard let self else { return }
                    if Task.isCancelled || self.webSocketTask !== task {
                        return
                    }
                    self.logger.error("Live Voice socket closed unexpectedly", category: .app)
                    self.tearDownConnection(sendEndEvent: false)
                    self.tearDownAudioPipeline()
                    self.state = .error
                    self.errorMessage = String(localized: "Live Voice disconnected.")
                    return
                }
            }
        }
    }

    private func handleServerTextMessage(_ rawText: String) async {
        guard let event = LiveVoiceProtocol.decodeServerEvent(from: rawText) else {
            return
        }

        switch event {
        case .sessionReady:
            sessionReady = true
            if state == .connecting {
                state = .connected
            }
            logger.info("Live Voice ready", category: .app)
            if let prompt = pendingSummaryPrompt {
                pendingSummaryPrompt = nil
                await sendUserText(prompt)
            }

        case let .replyText(delta):
            guard delta.isEmpty == false else { return }
            liveCaption.append(delta)
            if liveCaption.count > 600 {
                liveCaption = String(liveCaption.suffix(600))
            }

        case .replyDone:
            break

        case let .toolCall(call):
            await handleToolCall(call)

        case let .error(message):
            errorMessage = message

        case .unknown:
            break
        }
    }

    private func handleToolCall(_ toolCall: LiveVoiceToolCall) async {
        guard let delegateCall = LiveVoiceProtocol.parseDelegateCall(from: toolCall) else {
            await sendToolResult(
                callID: toolCall.callID,
                text: "Unsupported tool request."
            )
            return
        }

        guard let handler = delegateHandler else {
            await sendToolResult(
                callID: delegateCall.callID,
                text: "No active room available for delegation."
            )
            return
        }

        let result = await handler(delegateCall)
        if result.accepted {
            lastDelegateNotice = String(localized: "Sent task to room.")
        } else {
            lastDelegateNotice = String(localized: "Could not send delegated task.")
        }
        await sendToolResult(callID: delegateCall.callID, text: result.summary)
    }

    private func sendUserText(_ text: String) async {
        guard let task = webSocketTask else { return }
        guard let payload = try? LiveVoiceProtocol.encodeInputText(role: "user", text: text) else {
            return
        }
        try? await task.send(.string(payload))
    }

    private func sendToolResult(callID: String?, text: String) async {
        guard let task = webSocketTask else { return }
        guard let payload = try? LiveVoiceProtocol.encodeInputText(
            role: "tool",
            text: text,
            callID: callID
        ) else {
            return
        }
        try? await task.send(.string(payload))
    }

    private func sendUplinkPCMFrame(_ frame: Data) {
        guard let task = webSocketTask, sessionReady else { return }
        task.send(.data(frame)) { _ in }
    }

    private func tearDownConnection(sendEndEvent: Bool) {
        receiveTask?.cancel()
        receiveTask = nil

        if let task = webSocketTask {
            if sendEndEvent, let endPayload = try? LiveVoiceProtocol.encodeSessionEnd() {
                task.send(.string(endPayload)) { _ in }
            }
            task.cancel(with: .normalClosure, reason: nil)
        }
        webSocketTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
    }

    // MARK: - iOS Audio Session, Hardware AEC (VPIO) & Resampling Pipeline

    private func startAudioPipeline() throws {
        tearDownAudioPipeline()

        let bridge = LiveVoiceAudioBridge(
            onUplinkFrame: { [weak self] frame in
                Task { @MainActor [weak self] in
                    self?.sendUplinkPCMFrame(frame)
                }
            },
            onMicLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    self?.micLevel = level
                }
            },
            onDownlinkPlayingChanged: { [weak self] playing in
                Task { @MainActor [weak self] in
                    self?.isDownlinkPlaying = playing
                }
            }
        )
        let initialPTT = isPushToTalk
        let initialPTTPressed = isPushToTalkPressed
        let initialMuted = isMuted
        _ = bridge.updateGate { gate in
            gate.pushToTalkEnabled = initialPTT
            gate.isPushToTalkPressed = initialPTTPressed
            gate.isMuted = initialMuted
            gate.playbackMuteGuardEnabled = true
            gate.isInterrupted = false
        }
        audioBridge = bridge

        try configureAudioSession()
        try buildAndStartAudioEngine(bridge: bridge)
        installAudioObservers()
        updateAudioRouteLabel()
    }

    private func configureAudioSession() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [
            .allowBluetoothA2DP,
            .defaultToSpeaker,
        ]
        #if compiler(>=6.2)
        options.insert(.allowBluetoothHFP)
        #else
        options.insert(.allowBluetooth)
        #endif
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
        try? session.setPreferredIOBufferDuration(0.02)
        try? session.setPreferredSampleRate(Double(LiveVoiceLogic.outputSampleRate))
        try session.setActive(true, options: [])
        #endif
    }

    private func buildAndStartAudioEngine(bridge: LiveVoiceAudioBridge) throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        // Enable Apple hardware Voice-Processing I/O (AEC + AGC + noise suppression).
        var aecEnabled = false
        #if os(iOS)
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            aecEnabled = engine.inputNode.isVoiceProcessingEnabled
        } catch {
            aecEnabled = false
        }
        #endif
        hardwareAECActive = aecEnabled
        _ = bridge.updateGate { gate in
            gate.hardwareAECActive = aecEnabled
        }

        engine.connect(player, to: engine.mainMixerNode, format: Self.downlinkPlaybackFormat)

        let inputFormat = engine.inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw LiveVoiceError.audioEngineUnavailable
        }
        activeInputSampleRate = inputFormat.sampleRate

        let targetFormat = Self.uplinkFormat
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw LiveVoiceError.audioEngineUnavailable
        }

        engine.inputNode.installTap(
            onBus: 0,
            bufferSize: 1024,
            format: inputFormat
        ) { buffer, _ in
            guard let pcm16 = Self.convertToUplinkPCM16(
                buffer: buffer,
                converter: converter,
                inputFormat: inputFormat,
                outputFormat: targetFormat
            ) else {
                return
            }
            bridge.handleCapturedPCM16(pcm16)
        }

        engine.prepare()
        try engine.start()
        player.play()

        audioEngine = engine
        playerNode = player
    }

    private func restartAudioEngineForActiveSession() throws {
        guard let bridge = audioBridge else {
            throw LiveVoiceError.audioEngineUnavailable
        }
        stopAudioEngineOnly()
        bridge.resetFramer()
        bridge.resetPlaybackTracking()
        try configureAudioSession()
        try buildAndStartAudioEngine(bridge: bridge)
        updateAudioRouteLabel()
    }

    private func stopAudioEngineOnly() {
        playerNode?.stop()
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        playerNode = nil
        audioEngine = nil
        activeInputSampleRate = 0
    }

    private func tearDownAudioPipeline() {
        removeAudioObservers()
        stopAudioEngineOnly()
        audioBridge?.resetFramer()
        audioBridge?.resetPlaybackTracking()
        audioBridge = nil

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    private func enqueueDownlinkPCM48k(_ pcm16LE: Data) {
        guard state != .paused,
              let engine = audioEngine,
              let player = playerNode,
              let bridge = audioBridge else {
            return
        }

        let sampleCount = pcm16LE.count / 2
        guard sampleCount > 0,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: Self.downlinkPlaybackFormat,
                  frameCapacity: AVAudioFrameCount(sampleCount)
              ),
              let dst = buffer.floatChannelData?[0] else {
            return
        }

        buffer.frameLength = AVAudioFrameCount(sampleCount)
        pcm16LE.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for index in 0..<sampleCount {
                let offset = index * 2
                let lo = UInt16(base.load(fromByteOffset: offset, as: UInt8.self))
                let hi = UInt16(base.load(fromByteOffset: offset + 1, as: UInt8.self))
                let sample = Int16(bitPattern: lo | (hi << 8))
                dst[index] = Float(sample) / 32_768.0
            }
        }

        if engine.isRunning == false {
            try? engine.start()
        }
        if player.isPlaying == false {
            player.play()
        }

        bridge.notePlaybackBufferScheduled()
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
            bridge.notePlaybackBufferCompleted()
        }
    }

    nonisolated private static func convertToUplinkPCM16(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        inputFormat: AVAudioFormat,
        outputFormat: AVAudioFormat
    ) -> Data? {
        guard buffer.frameLength > 0, inputFormat.sampleRate > 0 else { return nil }
        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 32
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: max(1, capacity)
        ) else {
            return nil
        }

        var suppliedInput = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if suppliedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            suppliedInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard conversionError == nil,
              status == .haveData || status == .inputRanDry,
              outputBuffer.frameLength > 0,
              let samples = outputBuffer.int16ChannelData?[0] else {
            return nil
        }
        let byteCount = Int(outputBuffer.frameLength) * MemoryLayout<Int16>.size
        return Data(bytes: samples, count: byteCount)
    }

    // MARK: - Audio Interruptions & Route Changes (AirPods / CarPlay / Phone Calls)

    private func installAudioObservers() {
        removeAudioObservers()
        let center = NotificationCenter.default

        #if os(iOS)
        let interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionValue = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleAudioInterruption(typeValue: typeValue, optionValue: optionValue)
            }
        }

        let routeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleAudioRouteChange(reasonValue: reasonValue)
            }
        }
        notificationObservers.append(contentsOf: [interruptionObserver, routeObserver])
        #endif

        let configObserver = center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAudioEngineConfigurationChange()
            }
        }
        notificationObservers.append(configObserver)
    }

    private func removeAudioObservers() {
        let center = NotificationCenter.default
        for observer in notificationObservers {
            center.removeObserver(observer)
        }
        notificationObservers.removeAll()
    }

    #if os(iOS)
    private func handleAudioInterruption(typeValue: UInt?, optionValue: UInt?) {
        guard state == .connected || state == .connecting || state == .paused,
              let typeValue,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            _ = audioBridge?.updateGate { gate in
                gate.isInterrupted = true
                gate.isPushToTalkPressed = false
            }
            isPushToTalkPressed = false
            micLevel = 0
            playerNode?.pause()
            audioEngine?.pause()
            state = .paused
            logger.info("Live Voice paused for audio interruption", category: .app)

        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionValue ?? 0)
            if options.contains(.shouldResume) {
                resumeAfterInterruption()
                logger.info("Live Voice resumed after audio interruption", category: .app)
            }
        @unknown default:
            break
        }
    }

    private func handleAudioRouteChange(reasonValue: UInt?) {
        guard state == .connected || state == .connecting else { return }
        updateAudioRouteLabel()

        guard let reasonValue,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .categoryChange, .override:
            logger.info("Live Voice audio route changed", category: .app)
            let currentRate = audioEngine?.inputNode.outputFormat(forBus: 0).sampleRate ?? 0
            if currentRate != activeInputSampleRate || audioEngine?.isRunning == false {
                try? restartAudioEngineForActiveSession()
            }
        default:
            break
        }
    }

    private func updateAudioRouteLabel() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if outputs.contains(where: { $0.portType == .carAudio }) {
            audioRouteLabel = String(localized: "CarPlay")
        } else if outputs.contains(where: {
            $0.portType == .bluetoothHFP || $0.portType == .bluetoothA2DP || $0.portType == .bluetoothLE
        }) {
            audioRouteLabel = String(localized: "Bluetooth")
        } else if outputs.contains(where: {
            $0.portType == .headphones || $0.portType == .usbAudio
        }) {
            audioRouteLabel = String(localized: "Headphones")
        } else if outputs.contains(where: { $0.portType == .builtInSpeaker }) {
            audioRouteLabel = String(localized: "Speaker")
        } else {
            audioRouteLabel = nil
        }
    }
    #else
    private func updateAudioRouteLabel() {
        audioRouteLabel = nil
    }
    #endif

    private func handleAudioEngineConfigurationChange() {
        guard state == .connected || state == .connecting else { return }
        try? restartAudioEngineForActiveSession()
    }

    private func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            let session = AVAudioSession.sharedInstance()
            switch session.recordPermission {
            case .granted:
                return true
            case .denied:
                return false
            case .undetermined:
                return await withCheckedContinuation { continuation in
                    session.requestRecordPermission { granted in
                        continuation.resume(returning: granted)
                    }
                }
            @unknown default:
                return false
            }
        }
        #else
        return true
        #endif
    }
}
