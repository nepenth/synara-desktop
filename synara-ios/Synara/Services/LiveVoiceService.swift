import AVFoundation
import Combine
import Foundation
import os
import Security
import SynaraCore

// MARK: - Constants

private enum LiveVoiceClock {
    static let frameMilliseconds = 80
    static let maxDownlinkSeconds: Double = 30.0
    static let playbackTailSeconds: TimeInterval = 0.25
    static let scheduleAheadSeconds: Double = 0.50
    static let prebufferSeconds: Double = 0.32
    static let prebufferMaxWaitSeconds: TimeInterval = 0.36
    static let readyTimeoutNanoseconds: UInt64 = 12_000_000_000
    static let probeHelloTimeoutNanoseconds: UInt64 = 6_000_000_000
    static let probeCapabilitiesTimeoutNanoseconds: UInt64 = 1_200_000_000
    static let sendTimeout: TimeInterval = 8
    static let routeDebounceNanoseconds: UInt64 = 200_000_000
    static let routeEchoIgnoreSeconds: TimeInterval = 0.75
    static let summaryDrainMinimum: TimeInterval = 1.2
    static let summaryDrainTimeout: TimeInterval = 20
    static let summaryDrainPollNanoseconds: UInt64 = 80_000_000
    static let delegateDedupeWindowMs: UInt64 = 30_000
    static let delegateDedupeCap = 32
    static let preferredIOBufferSeconds: TimeInterval = 0.02
    static let maxMessageBytes = 1_048_576
}

/// Pure, unit-tested audio stability policies backed by `synara-live-voice` via `SynaraCore`.
enum LiveVoicePlaybackPolicy {
    static let prebufferSeconds: Double = LiveVoiceClock.prebufferSeconds
    static let prebufferMaxWaitSeconds: TimeInterval = LiveVoiceClock.prebufferMaxWaitSeconds
    static let summaryQuietDrainSeconds: TimeInterval = LiveVoiceClock.summaryDrainMinimum

    private static func clampedSampleRate(_ sampleRate: Double) -> UInt32 {
        guard sampleRate.isFinite, sampleRate > 0 else { return 0 }
        let rounded = sampleRate.rounded()
        guard rounded < Double(UInt32.max) else { return UInt32.max }
        return UInt32(rounded)
    }

    private static func clampedSampleCount(_ samples: Int) -> UInt32 {
        guard samples > 0 else { return 0 }
        return samples >= Int(UInt32.max) ? UInt32.max : UInt32(samples)
    }

    private static func clampedMilliseconds(_ seconds: TimeInterval) -> UInt64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let ms = (seconds * 1_000.0).rounded()
        guard ms < Double(UInt64.max) else { return UInt64.max }
        return UInt64(ms)
    }

    static func prebufferSamples(forSampleRate sampleRate: Double) -> Int {
        Int(SynaraCore.liveVoicePrebufferSamples(sampleRate: clampedSampleRate(sampleRate)))
    }

    static func shouldFlushPlaybackOnYield(pttMode: Bool, pttPressed: Bool) -> Bool {
        SynaraCore.liveVoiceShouldFlushPlaybackOnYield(pttMode: pttMode, pttPressed: pttPressed)
    }

    static func shouldCloseSummaryAfterDrain(
        queuedSamples: Int,
        sinceReplyDone: TimeInterval,
        sinceLastAudio: TimeInterval,
        maxDrainTimeout: TimeInterval
    ) -> Bool {
        SynaraCore.liveVoiceShouldCloseSummaryAfterDrain(
            queuedSamples: clampedSampleCount(queuedSamples),
            nowMonoMs: 0,
            playbackUntilMonoMs: 0,
            sinceReplyDoneMs: clampedMilliseconds(sinceReplyDone),
            sinceLastAudioMs: clampedMilliseconds(sinceLastAudio),
            maxDrainTimeoutMs: clampedMilliseconds(maxDrainTimeout)
        )
    }

    static func shouldStartPrebufferedPlayback(
        pendingSamples: Int,
        scheduledSamples: Int,
        primed: Bool,
        unprimedWait: TimeInterval,
        sampleRate: Double
    ) -> Bool {
        SynaraCore.liveVoiceShouldStartPrebufferedPlayback(
            pendingSamples: clampedSampleCount(pendingSamples),
            scheduledSamples: clampedSampleCount(scheduledSamples),
            primed: primed,
            unprimedWaitMs: clampedMilliseconds(unprimedWait),
            sampleRate: clampedSampleRate(sampleRate)
        )
    }
}

// MARK: - State, Errors & Types

enum LiveVoiceConnectionState: Equatable {
    case disconnected
    case connecting
    case connected
    case paused
    case error(String)
}

enum LiveVoiceServiceError: LocalizedError, Equatable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message):
            return message
        }
    }
}

enum LiveVoiceToolUpdateKind: Equatable {
    case reply
    case approval
}

struct LiveVoiceDelegateCall: Equatable {
    let roomID: String
    let kind: LiveVoiceDelegateKind
    let body: String
    let callID: String?
}

struct LiveVoiceDelegateResult: Equatable {
    let accepted: Bool
    let summary: String
}

struct LiveVoiceProbeResult: Equatable {
    let ok: Bool
    let voiceProtocol: LiveVoiceProtocol
    let capabilities: LiveVoiceCapabilities
    let message: String
}

extension LiveVoiceReplyDetail {
    var storageValue: String {
        switch self {
        case .brief: return "brief"
        case .balanced: return "balanced"
        case .detailed: return "detailed"
        }
    }

    static func fromStorage(_ raw: String?) -> LiveVoiceReplyDetail {
        let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "brief", "short", "concise":
            return .brief
        case "detailed", "full", "thorough":
            return .detailed
        default:
            return .balanced
        }
    }
}

extension LiveVoiceProtocol {
    var storageValue: String {
        switch self {
        case .openaiRealtime: return "openai_realtime"
        case .geminiLive: return "gemini_live"
        }
    }

    static func fromStorage(_ raw: String?) -> LiveVoiceProtocol {
        let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "gemini_live", "gemini", "google_live":
            return .geminiLive
        default:
            return .openaiRealtime
        }
    }

    var displayTitle: String {
        switch self {
        case .openaiRealtime: return String(localized: "OpenAI Realtime")
        case .geminiLive: return String(localized: "Gemini Live")
        }
    }
}

// MARK: - Bearer Token / API Key (App-Private Keychain Only)

protocol LiveVoiceTokenStoring: AnyObject {
    func loadToken() throws -> String?
    func saveToken(_ token: String) throws
    func deleteToken() throws
}

final class InMemoryLiveVoiceTokenStore: LiveVoiceTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    func loadToken() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return token
    }

    func saveToken(_ token: String) throws {
        lock.lock()
        self.token = token
        lock.unlock()
    }

    func deleteToken() throws {
        lock.lock()
        token = nil
        lock.unlock()
    }
}

/// Stores the Live Voice API key / bearer token in the app-private Keychain access group
/// (`$(AppIdentifierPrefix)com.whylandcreative.synara`), NEVER the shared NSE
/// Keychain group and NEVER in unencrypted Matrix account data.
final class KeychainLiveVoiceTokenStore: LiveVoiceTokenStoring, @unchecked Sendable {
    static let privateAccessGroupInfoKey = "SynaraPrivateKeychainAccessGroup"
    static let service = "com.whylandcreative.synara.live-voice"
    // Keep existing account key so upgrades seamlessly reuse stored credentials.
    static let account = "amphion-bearer-token"

    private let accessGroup: String?

    init(bundle: Bundle = .main) {
        accessGroup = Self.privateAccessGroup(in: bundle)
    }

    static func privateAccessGroup(in bundle: Bundle) -> String? {
        guard let value = bundle.object(forInfoDictionaryKey: privateAccessGroupInfoKey) as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false, trimmed.contains("$(") == false else {
            return nil
        }
        return trimmed
    }

    func loadToken() throws -> String? {
        if let accessGroup {
            return try read(accessGroup: accessGroup)
        }
        return try read(accessGroup: nil)
    }

    func saveToken(_ token: String) throws {
        let data = Data(token.utf8)
        if let accessGroup {
            try write(data, accessGroup: accessGroup)
            return
        }
        try write(data, accessGroup: nil)
    }

    func deleteToken() throws {
        let group = accessGroup
        let status = SecItemDelete(query(accessGroup: group) as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw LiveVoiceKeychainError.status(status)
    }

    private func query(accessGroup: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    private func read(accessGroup: String?) throws -> String? {
        var query = self.query(accessGroup: accessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw LiveVoiceKeychainError.status(status)
        }
        guard let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              token.isEmpty == false else {
            return nil
        }
        return token
    }

    private func write(_ data: Data, accessGroup: String?) throws {
        let query = self.query(accessGroup: accessGroup)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw LiveVoiceKeychainError.status(updateStatus)
        }
        var add = query
        for (key, value) in attributes {
            add[key] = value
        }
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw LiveVoiceKeychainError.status(addStatus)
        }
    }
}

private enum LiveVoiceKeychainError: Error {
    case status(OSStatus)
}

// MARK: - Settings Mirror & Matrix `in.synara.live_voice` Sync

enum LiveVoiceSettings {
    static let protocolKey = "synara.settings.liveVoiceProtocol"
    static let endpointURLKey = "synara.settings.liveVoiceEndpointURL"
    static let modelKey = "synara.settings.liveVoiceModel"
    static let voicePresetKey = "synara.settings.liveVoicePreset"
    static let pushToTalkKey = "synara.settings.liveVoicePushToTalk"
    static let autoSpeakAgentRepliesKey = "synara.settings.liveVoiceAutoSpeakAgentReplies"
    static let roomReplyDetailKey = "synara.settings.liveVoiceRoomReplyDetail"
    static let roomInstructionsKey = "synara.settings.liveVoiceRoomInstructions"
    static let accountDataType = "in.synara.live_voice"
    static let syncedSchemaVersion: UInt32 = 2

    static let registeredDefaults: [String: Bool] = [
        pushToTalkKey: true,
        autoSpeakAgentRepliesKey: false,
    ]

    static func voiceProtocol(in store: SettingsStoring) -> LiveVoiceProtocol {
        LiveVoiceProtocol.fromStorage(store.string(for: protocolKey))
    }

    static func endpointURLString(in store: SettingsStoring) -> String {
        store.string(for: endpointURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func modelString(in store: SettingsStoring) -> String {
        SynaraCore.liveVoiceNormalizeModel(raw: store.string(for: modelKey))
    }

    /// Returns `""` for Server default, or a validated voice identifier.
    static func voiceID(in store: SettingsStoring) -> String {
        SynaraCore.liveVoiceNormalizeVoiceId(raw: store.string(for: voicePresetKey))
    }

    static func isPushToTalk(in store: SettingsStoring) -> Bool {
        store.bool(for: pushToTalkKey)
    }

    static func autoSpeakAgentReplies(in store: SettingsStoring) -> Bool {
        store.bool(for: autoSpeakAgentRepliesKey)
    }

    static func roomReplyDetail(in store: SettingsStoring) -> LiveVoiceReplyDetail {
        LiveVoiceReplyDetail.fromStorage(store.string(for: roomReplyDetailKey))
    }

    static func roomInstructions(in store: SettingsStoring) -> String {
        SynaraCore.liveVoiceNormalizeRoomInstructions(raw: store.string(for: roomInstructionsKey))
    }

    static func validateEndpointURL(_ raw: String) -> LiveVoiceUrlValidationDto {
        SynaraCore.liveVoiceValidateEndpoint(raw: raw)
    }

    static func defaultEndpoint(for proto: LiveVoiceProtocol) -> String {
        SynaraCore.liveVoiceDefaultEndpoint(protocol: proto)
    }

    static func isConfigured(in store: SettingsStoring) -> Bool {
        let raw = endpointURLString(in: store)
        guard raw.isEmpty == false else { return false }
        let validation = validateEndpointURL(raw)
        return validation.valid && validation.normalizedUrl.isEmpty == false
    }

    static func syncedSettings(from store: SettingsStoring) -> LiveVoiceSyncedSettings {
        let rawURL = endpointURLString(in: store)
        let validation = validateEndpointURL(rawURL)
        let normalizedURL = validation.valid ? validation.normalizedUrl : ""
        return LiveVoiceSyncedSettings(
            version: syncedSchemaVersion,
            protocol: voiceProtocol(in: store),
            endpointUrl: normalizedURL,
            model: modelString(in: store),
            voice: voiceID(in: store),
            pttMode: isPushToTalk(in: store),
            autoSpeakAgentReplies: autoSpeakAgentReplies(in: store),
            roomReplyDetail: roomReplyDetail(in: store),
            roomInstructions: roomInstructions(in: store)
        )
    }

    static func applySyncedSettings(_ settings: LiveVoiceSyncedSettings, to store: SettingsStoring) {
        let validation = validateEndpointURL(settings.endpointUrl)
        let normalizedURL = validation.valid ? validation.normalizedUrl : ""
        let normalizedModel = SynaraCore.liveVoiceNormalizeModel(raw: settings.model)
        let normalizedVoice = SynaraCore.liveVoiceNormalizeVoiceId(raw: settings.voice)
        let normalizedInstructions = SynaraCore.liveVoiceNormalizeRoomInstructions(raw: settings.roomInstructions)
        store.setString(settings.protocol.storageValue, for: protocolKey)
        store.setString(normalizedURL.isEmpty ? nil : normalizedURL, for: endpointURLKey)
        store.setString(normalizedModel.isEmpty ? nil : normalizedModel, for: modelKey)
        store.setString(normalizedVoice.isEmpty ? nil : normalizedVoice, for: voicePresetKey)
        store.set(settings.pttMode, for: pushToTalkKey)
        store.set(settings.autoSpeakAgentReplies, for: autoSpeakAgentRepliesKey)
        store.setString(settings.roomReplyDetail.storageValue, for: roomReplyDetailKey)
        store.setString(normalizedInstructions.isEmpty ? nil : normalizedInstructions, for: roomInstructionsKey)
    }
}

// MARK: - Closed-Loop Auto-Speak Filter

struct LiveVoiceAutoSpeakUpdate: Equatable {
    let eventID: String
    let kind: LiveVoiceToolUpdateKind
    let text: String
    let senderName: String?
}

enum LiveVoiceAutoSpeakLogic {
    static func selectUpdates(
        items: [TimelineItem],
        seenEventIDs: inout Set<String>,
        baselineTimestamp: Date,
        ownUserID: String?,
        configuredAgentIDs: [String],
        isDirect: Bool
    ) -> [LiveVoiceAutoSpeakUpdate] {
        let agentSet: Set<String>? = configuredAgentIDs.isEmpty
            ? nil
            : Set(configuredAgentIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        var updates: [LiveVoiceAutoSpeakUpdate] = []

        for item in items {
            let key = item.serverEventID ?? item.eventID
            guard seenEventIDs.contains(key) == false else { continue }
            seenEventIDs.insert(key)

            guard item.localEcho == nil, item.serverEventID != nil else { continue }
            guard item.timestamp > baselineTimestamp else { continue }
            if let ownUserID, item.senderID == ownUserID { continue }

            if let agentSet {
                guard agentSet.contains(item.senderID) else { continue }
            } else if isDirect == false {
                continue
            }

            let plainText: String?
            switch item.kind {
            case .text(let body):
                plainText = body
            case .formattedText(let body, _):
                plainText = body
            default:
                plainText = nil
            }
            guard let body = plainText?.trimmingCharacters(in: .whitespacesAndNewlines),
                  body.isEmpty == false else {
                continue
            }

            let senderName = item.senderProfileDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.isAgentApproval {
                guard item.agentApprovalDecision == nil else { continue }
                updates.append(LiveVoiceAutoSpeakUpdate(
                    eventID: key,
                    kind: .approval,
                    text: body,
                    senderName: senderName
                ))
            } else {
                updates.append(LiveVoiceAutoSpeakUpdate(
                    eventID: key,
                    kind: .reply,
                    text: body,
                    senderName: senderName
                ))
            }
        }
        return updates
    }
}

// MARK: - 30-Second Delegation Deduplicator

final class LiveVoiceDelegateDeduplicator {
    private struct Entry {
        var timestampMs: UInt64
        var roomID: String
        var kind: LiveVoiceDelegateKind
        var text: String
    }

    private var recent: [Entry] = []

    func accept(nowMonoMs: UInt64, roomID: String, kind: LiveVoiceDelegateKind, text: String) -> Bool {
        let cutoff = nowMonoMs >= LiveVoiceClock.delegateDedupeWindowMs
            ? nowMonoMs - LiveVoiceClock.delegateDedupeWindowMs
            : 0
        while let first = recent.first, first.timestampMs < cutoff {
            recent.removeFirst()
        }
        let normalized = Self.normalize(text)
        if recent.contains(where: { $0.roomID == roomID && $0.kind == kind && $0.text == normalized }) {
            return false
        }
        if recent.count >= LiveVoiceClock.delegateDedupeCap {
            recent.removeFirst()
        }
        recent.append(Entry(timestampMs: nowMonoMs, roomID: roomID, kind: kind, text: normalized))
        return true
    }

    func clear() {
        recent.removeAll(keepingCapacity: false)
    }

    private static func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }
}

// MARK: - Dynamic-Rate PCM16 LE Uplink Framer (No Silence Clock)

struct LiveVoiceUplinkFramer {
    private var frameBytes: Int
    private var buffer = Data()
    private var dangling: UInt8?
    private var gateOpen = false

    init(sampleRate: Double = 24_000) {
        let samples = max(160, Int((sampleRate * Double(LiveVoiceClock.frameMilliseconds)) / 1_000.0))
        self.frameBytes = samples * 2
    }

    var chunkBytes: Int { frameBytes }
    var bufferedBytes: Int { buffer.count }

    mutating func configure(sampleRate: Double) {
        let samples = max(160, Int((sampleRate * Double(LiveVoiceClock.frameMilliseconds)) / 1_000.0))
        frameBytes = samples * 2
        reset()
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        dangling = nil
        gateOpen = false
    }

    /// Emits PCM16 LE chunks ONLY while `transmitMic` is `true`. Dropping the gate
    /// clears any partial open-gate mic samples immediately and emits nothing.
    mutating func push(pcm16LE: Data, transmitMic: Bool) -> [Data] {
        guard transmitMic else {
            if gateOpen || buffer.isEmpty == false {
                buffer.removeAll(keepingCapacity: true)
                dangling = nil
            }
            gateOpen = false
            return []
        }
        gateOpen = true
        guard pcm16LE.isEmpty == false else { return [] }

        if let carry = dangling {
            buffer.append(carry)
            dangling = nil
        }
        buffer.append(pcm16LE)
        if buffer.count % 2 == 1, buffer.isEmpty == false {
            dangling = buffer.removeLast()
        }

        var frames: [Data] = []
        while buffer.count >= frameBytes {
            frames.append(Data(buffer.prefix(frameBytes)))
            buffer.removeFirst(frameBytes)
        }
        return frames
    }

    /// Drains any remaining even-length buffered samples on PTT release before
    /// signalling `input_audio_buffer.commit` / `activityEnd`.
    mutating func flushRemaining() -> Data? {
        dangling = nil
        gateOpen = false
        let even = buffer.count & ~1
        guard even > 0 else {
            buffer.removeAll(keepingCapacity: true)
            return nil
        }
        let chunk = Data(buffer.prefix(even))
        buffer.removeAll(keepingCapacity: true)
        return chunk
    }
}

// MARK: - Thread-Safe Audio Pipeline

private final class LiveVoiceSocketBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?

    func setTask(_ task: URLSessionWebSocketTask?) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    func sendText(_ text: String) {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.send(.string(text)) { _ in }
    }
}

private final class LiveVoiceCaptureRing: @unchecked Sendable {
    private var lock = os_unfair_lock_s()
    private var storage: [Float]
    private var readIndex = 0
    private var writeIndex = 0
    private var count = 0
    private var sampleRate: Double = 0
    private let capacity: Int

    init(capacity: Int = 32_768) {
        self.capacity = capacity
        self.storage = [Float](repeating: 0, count: capacity)
    }

    func reset() {
        os_unfair_lock_lock(&lock)
        readIndex = 0
        writeIndex = 0
        count = 0
        sampleRate = 0
        os_unfair_lock_unlock(&lock)
    }

    @discardableResult
    func tryWrite(from buffer: AVAudioPCMBuffer) -> Bool {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let rate = buffer.format.sampleRate
        guard frames > 0, frames <= capacity, channels > 0, rate > 0 else { return false }
        guard os_unfair_lock_trylock(&lock) else { return false }
        defer { os_unfair_lock_unlock(&lock) }

        if sampleRate != 0 && sampleRate != rate {
            readIndex = 0
            writeIndex = 0
            count = 0
        }
        sampleRate = rate

        let drop = max(0, count + frames - capacity)
        if drop > 0 {
            readIndex = (readIndex + drop) % capacity
            count -= drop
        }

        if let source = buffer.floatChannelData {
            if channels == 1 {
                let src = source[0]
                for i in 0..<frames {
                    storage[writeIndex] = src[i]
                    writeIndex += 1
                    if writeIndex == capacity { writeIndex = 0 }
                }
            } else {
                let scale = 1 / Float(channels)
                for i in 0..<frames {
                    var sum: Float = 0
                    for ch in 0..<channels {
                        sum += source[ch][i]
                    }
                    storage[writeIndex] = sum * scale
                    writeIndex += 1
                    if writeIndex == capacity { writeIndex = 0 }
                }
            }
            count += frames
            return true
        }
        if let source = buffer.int16ChannelData {
            let scale = Float(1) / 32_768
            if channels == 1 {
                let src = source[0]
                for i in 0..<frames {
                    storage[writeIndex] = Float(src[i]) * scale
                    writeIndex += 1
                    if writeIndex == capacity { writeIndex = 0 }
                }
            } else {
                let channelScale = scale / Float(channels)
                for i in 0..<frames {
                    var sum: Float = 0
                    for ch in 0..<channels {
                        sum += Float(source[ch][i])
                    }
                    storage[writeIndex] = sum * channelScale
                    writeIndex += 1
                    if writeIndex == capacity { writeIndex = 0 }
                }
            }
            count += frames
            return true
        }
        return false
    }

    func drain(into output: inout [Float]) -> Double {
        output.removeAll(keepingCapacity: true)
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard count > 0 else { return 0 }
        let rate = sampleRate
        while count > 0 {
            output.append(storage[readIndex])
            readIndex += 1
            if readIndex == capacity { readIndex = 0 }
            count -= 1
        }
        return rate
    }
}

private final class LiveVoiceAudioPipeline {
    let audioQueue = DispatchQueue(label: "com.whylandcreative.synara.live-voice.audio")
    let socket: LiveVoiceSocketBox

    var onDownlinkPlaying: ((Bool) -> Void)?
    var onInputLevel: ((Float) -> Void)?
    var onHardwareAEC: ((Bool) -> Void)?
    var onAudioRouteLabel: ((String?) -> Void)?
    var onConfigurationChange: (() -> Void)?
    var onAudioFailed: ((String) -> Void)?
    var onCommitSent: (() -> Void)?

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var voiceProtocol: LiveVoiceProtocol = .openaiRealtime
    private var geminiVadDisabled = true
    private var usesMicrophoneSession = true
    private var audioSessionGeneration: UInt64?
    private var targetInputRate: Double = 24_000
    private var targetOutputRate: Double = 24_000
    private var downlinkFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0
    private var converterOutputRate: Double = 0
    private var framer = LiveVoiceUplinkFramer(sampleRate: 24_000)
    private let captureRing = LiveVoiceCaptureRing()
    private var captureDrainScratch: [Float] = []
    private var configObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?

    private var uplinkEnabled = false
    private var captureMicRequested = false
    private var captureMicRunning = false
    private var tapInstalled = false
    private var playerAttached = false
    private var sessionConfigured = false
    private var pttMode = true
    private var pttPressed = false
    private var muted = false
    private var interrupted = false
    private var hardwareAECActive = false
    private var downlinkPlaying = false
    private var playbackMuteUntil: TimeInterval = 0
    private var pendingDownlink: [Float] = []
    private var scheduledDownlinkSamples = 0
    private var downlinkPrimed = false
    private var downlinkUnprimedSince: TimeInterval?
    private var playbackGeneration: UInt64 = 0
    private var ignoreConfigUntil: TimeInterval = 0
    private var lastLevelUptime: TimeInterval = 0
    private let sampleLock = NSLock()
    private var queuedDownlinkSamples = 0

    init(socket: LiveVoiceSocketBox) {
        self.socket = socket
        downlinkFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetOutputRate,
            channels: 1,
            interleaved: false
        )
    }

    func queuedSampleCount() -> Int {
        sampleLock.lock()
        defer { sampleLock.unlock() }
        return queuedDownlinkSamples
    }

    func setPushToTalkMode(_ enabled: Bool) {
        audioQueue.async { self.pttMode = enabled }
    }

    func setPushToTalkPressed(_ pressed: Bool) {
        audioQueue.async {
            let wasPressed = self.pttPressed
            self.pttPressed = pressed
            if self.pttMode && wasPressed == false && pressed {
                let wasPlaying = self.downlinkPlaying || ProcessInfo.processInfo.systemUptime < self.playbackMuteUntil
                if wasPlaying {
                    self.playbackGeneration &+= 1
                    self.playerNode?.stop()
                    self.pendingDownlink.removeAll(keepingCapacity: true)
                    self.scheduledDownlinkSamples = 0
                    self.downlinkPrimed = false
                    self.downlinkUnprimedSince = nil
                    self.downlinkPlaying = false
                    self.playbackMuteUntil = 0
                    self.rememberQueueCount()
                    self.onDownlinkPlaying?(false)
                    if self.engine?.isRunning == true {
                        self.playerNode?.play()
                    }
                    if self.voiceProtocol == .openaiRealtime {
                        self.socket.sendText(SynaraCore.liveVoiceEncodeOpenaiResponseCancel())
                    }
                }
                if self.voiceProtocol == .geminiLive && self.geminiVadDisabled {
                    self.socket.sendText(SynaraCore.liveVoiceEncodeGeminiActivityStart())
                }
            } else if self.pttMode && wasPressed && pressed == false {
                if let tail = self.framer.flushRemaining() {
                    self.sendEncodedAudioChunk(tail)
                }
                switch self.voiceProtocol {
                case .openaiRealtime:
                    self.onCommitSent?()
                    self.socket.sendText(SynaraCore.liveVoiceEncodeOpenaiAudioCommit())
                case .geminiLive:
                    if self.geminiVadDisabled {
                        self.socket.sendText(SynaraCore.liveVoiceEncodeGeminiActivityEnd())
                    }
                }
            }
        }
    }

    func setMuted(_ muted: Bool) {
        audioQueue.async { self.muted = muted }
    }

    func setInterrupted(_ interrupted: Bool) {
        audioQueue.async {
            self.interrupted = interrupted
            if interrupted {
                self.removeTap()
            } else if self.uplinkEnabled {
                if self.engine?.isRunning != true {
                    try? self.startGraph(installMic: self.captureMicRequested)
                } else if self.captureMicRequested {
                    self.installTap()
                }
            }
        }
    }

    func startUplink(
        voiceProtocol: LiveVoiceProtocol,
        geminiVadDisabled: Bool,
        inputSampleRate: UInt32,
        outputSampleRate: UInt32,
        usesMicrophone: Bool,
        captureMic: Bool,
        pushToTalk: Bool
    ) {
        audioQueue.async {
            self.voiceProtocol = voiceProtocol
            self.geminiVadDisabled = geminiVadDisabled
            self.usesMicrophoneSession = usesMicrophone
            self.targetInputRate = Double(inputSampleRate)
            self.targetOutputRate = Double(outputSampleRate)
            self.downlinkFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: self.targetOutputRate,
                channels: 1,
                interleaved: false
            )
            self.converter = nil
            self.converterInputRate = 0
            self.converterOutputRate = 0
            self.framer.configure(sampleRate: self.targetInputRate)
            self.captureMicRequested = captureMic
            self.pttMode = pushToTalk
            self.pttPressed = false
            self.muted = false
            self.uplinkEnabled = true
            do {
                try self.startGraph(installMic: captureMic && self.interrupted == false)
            } catch {
                self.reportFailure(String(localized: "Audio hardware is unavailable right now."))
            }
        }
    }

    func enableMicrophone() {
        audioQueue.async {
            guard self.uplinkEnabled, self.interrupted == false else { return }
            self.captureMicRequested = true
            self.installTap()
        }
    }

    func rebuildGraphAndWait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                guard self.uplinkEnabled else {
                    continuation.resume()
                    return
                }
                self.ignoreConfigUntil = ProcessInfo.processInfo.systemUptime + LiveVoiceClock.routeEchoIgnoreSeconds
                self.captureMicRunning = false
                self.stopGraph(releaseEngine: false)
                do {
                    try self.startGraph(installMic: self.captureMicRequested && self.interrupted == false)
                } catch {
                    self.reportFailure(String(localized: "Audio hardware is unavailable right now."))
                }
                continuation.resume()
            }
        }
    }

    func enqueueDownlink(_ data: Data, sampleRate: UInt32) {
        let samples = Self.floatSamples(fromPCM16LE: data)
        guard samples.isEmpty == false else { return }
        audioQueue.async {
            guard self.uplinkEnabled else { return }
            let incomingRate = Double(sampleRate)
            if incomingRate > 0 && abs(incomingRate - self.targetOutputRate) > 1 {
                self.targetOutputRate = incomingRate
                self.downlinkFormat = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: incomingRate,
                    channels: 1,
                    interleaved: false
                )
                if let engine = self.engine, engine.isRunning, let fmt = self.downlinkFormat,
                   let playerNode = self.playerNode, self.playerAttached {
                    playerNode.stop()
                    engine.disconnectNodeOutput(playerNode)
                    engine.connect(playerNode, to: engine.mainMixerNode, format: fmt)
                    playerNode.play()
                }
            }
            self.pendingDownlink.append(contentsOf: samples)
            self.trimDownlinkToCap()
            self.pumpDownlink()
            self.rememberQueueCount()
            self.publishPlaying(naturalCompletion: false)
        }
    }

    func flushDownlink() {
        audioQueue.async {
            self.playbackGeneration &+= 1
            self.playerNode?.stop()
            self.pendingDownlink.removeAll(keepingCapacity: true)
            self.scheduledDownlinkSamples = 0
            self.downlinkPrimed = false
            self.downlinkUnprimedSince = nil
            self.downlinkPlaying = false
            self.playbackMuteUntil = 0
            self.rememberQueueCount()
            self.onDownlinkPlaying?(false)
            if self.engine?.isRunning == true {
                self.playerNode?.play()
            }
        }
    }

    func stopAndWait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                self.shutdownAudio()
                continuation.resume()
            }
        }
    }

    func shutdownFromAnyThread() {
        audioQueue.async { self.shutdownAudio() }
    }

    // MARK: Graph

    private func startGraph(installMic: Bool) throws {
        guard let downlinkFormat else {
            throw LiveVoiceServiceError.message(String(localized: "Audio hardware is unavailable right now."))
        }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if sessionConfigured == false {
            let gen = SynaraAudioSessionLifecycle.shared.beginExclusiveUse()
            audioSessionGeneration = gen
            do {
                if usesMicrophoneSession {
                    try session.setCategory(
                        .playAndRecord,
                        mode: .voiceChat,
                        options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
                    )
                } else {
                    try session.setCategory(
                        .playback,
                        mode: .spokenAudio,
                        options: []
                    )
                }
                try? session.setPreferredSampleRate(max(24_000, targetOutputRate))
                try? session.setPreferredIOBufferDuration(LiveVoiceClock.preferredIOBufferSeconds)
                try session.setActive(true)
                sessionConfigured = true
            } catch {
                if usesMicrophoneSession {
                    SynaraAudioSessionLifecycle.shared.releaseVoiceInputSession(expectedGeneration: gen)
                } else {
                    SynaraAudioSessionLifecycle.shared.releasePlaybackSession(expectedGeneration: gen)
                }
                audioSessionGeneration = nil
                throw error
            }
        }
        onAudioRouteLabel?(Self.currentRouteLabel(session.currentRoute))
        #endif

        let activeEngine: AVAudioEngine
        if let existing = engine {
            activeEngine = existing
        } else {
            activeEngine = AVAudioEngine()
            engine = activeEngine
        }
        let activePlayer: AVAudioPlayerNode
        if let existing = playerNode {
            activePlayer = existing
        } else {
            activePlayer = AVAudioPlayerNode()
            playerNode = activePlayer
            playerAttached = false
        }

        if playerAttached == false {
            activeEngine.attach(activePlayer)
            playerAttached = true
        }
        activeEngine.connect(activePlayer, to: activeEngine.mainMixerNode, format: downlinkFormat)
        hardwareAECActive = usesMicrophoneSession ? enableVoiceProcessing(on: activeEngine) : false
        onHardwareAEC?(hardwareAECActive)
        activeEngine.prepare()
        try activeEngine.start()
        activePlayer.play()
        observeRouteChangesIfNeeded(engine: activeEngine)
        if installMic {
            installTap()
        } else {
            captureMicRunning = false
        }
    }

    private func enableVoiceProcessing(on engine: AVAudioEngine) -> Bool {
        do {
            if engine.inputNode.isVoiceProcessingEnabled == false {
                try engine.inputNode.setVoiceProcessingEnabled(true)
            }
            if engine.outputNode.isVoiceProcessingEnabled == false {
                try engine.outputNode.setVoiceProcessingEnabled(true)
            }
            return engine.inputNode.isVoiceProcessingEnabled && engine.outputNode.isVoiceProcessingEnabled
        } catch {
            return false
        }
    }

    private func installTap() {
        removeTap()
        guard let engine, engine.isRunning else {
            captureMicRunning = false
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            captureMicRunning = false
            return
        }
        let bufferSize = AVAudioFrameCount(max(64, min(4_096, format.sampleRate * LiveVoiceClock.preferredIOBufferSeconds)))
        captureRing.reset()
        input.installTap(onBus: 0, bufferSize: bufferSize, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            if self.captureRing.tryWrite(from: buffer) {
                self.audioQueue.async {
                    self.drainCapturedRing()
                }
            }
        }
        tapInstalled = true
        captureMicRunning = true
    }

    private func removeTap() {
        if tapInstalled {
            engine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        captureMicRunning = false
    }

    private func stopGraph(releaseEngine: Bool) {
        playbackGeneration &+= 1
        removeTap()
        if playerAttached {
            playerNode?.stop()
        }
        pendingDownlink.removeAll(keepingCapacity: true)
        scheduledDownlinkSamples = 0
        downlinkPrimed = false
        downlinkUnprimedSince = nil
        downlinkPlaying = false
        rememberQueueCount()
        if let engine {
            if engine.isRunning {
                engine.stop()
            }
            if let playerNode, playerAttached {
                engine.disconnectNodeOutput(playerNode)
                if releaseEngine {
                    engine.detach(playerNode)
                }
            }
            if releaseEngine {
                if engine.inputNode.isVoiceProcessingEnabled {
                    try? engine.inputNode.setVoiceProcessingEnabled(false)
                }
                if engine.outputNode.isVoiceProcessingEnabled {
                    try? engine.outputNode.setVoiceProcessingEnabled(false)
                }
                engine.reset()
            }
        }
        if releaseEngine {
            if let configObserver {
                NotificationCenter.default.removeObserver(configObserver)
                self.configObserver = nil
            }
            playerAttached = false
            playerNode = nil
            engine = nil
        }
        converter = nil
        converterInputRate = 0
        converterOutputRate = 0
    }

    private func shutdownAudio() {
        uplinkEnabled = false
        captureMicRequested = false
        captureMicRunning = false
        // Tear down and release AVAudioEngine (including VoiceProcessingIO)
        // BEFORE resetting/deactivating AVAudioSession so iOS drops the
        // Bluetooth HFP SCO ("vehicle call") link cleanly without isBusy errors.
        stopGraph(releaseEngine: true)
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
        #if os(iOS)
        if sessionConfigured {
            let gen = audioSessionGeneration
            let hadMic = usesMicrophoneSession
            sessionConfigured = false
            audioSessionGeneration = nil
            if hadMic {
                SynaraAudioSessionLifecycle.shared.releaseVoiceInputSession(expectedGeneration: gen)
            } else {
                SynaraAudioSessionLifecycle.shared.releasePlaybackSession(expectedGeneration: gen)
            }
        }
        #endif
        framer.reset()
        captureRing.reset()
        hardwareAECActive = false
        playbackMuteUntil = 0
        onDownlinkPlaying?(false)
        onHardwareAEC?(false)
        onAudioRouteLabel?(nil)
    }

    private func observeRouteChangesIfNeeded(engine: AVAudioEngine) {
        if configObserver == nil {
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: nil
            ) { [weak self] _ in
                self?.noteRouteNotification()
            }
        }
        #if os(iOS)
        if routeObserver == nil {
            routeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: nil
            ) { [weak self] _ in
                self?.noteRouteNotification()
            }
        }
        #endif
    }

    private func noteRouteNotification() {
        audioQueue.async {
            guard self.uplinkEnabled else { return }
            #if os(iOS)
            self.onAudioRouteLabel?(Self.currentRouteLabel(AVAudioSession.sharedInstance().currentRoute))
            #endif
            guard ProcessInfo.processInfo.systemUptime >= self.ignoreConfigUntil else { return }
            self.onConfigurationChange?()
        }
    }

    #if os(iOS)
    private static func currentRouteLabel(_ route: AVAudioSessionRouteDescription) -> String? {
        for output in route.outputs {
            switch output.portType {
            case .carAudio:
                return String(localized: "CarPlay")
            case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE:
                return String(localized: "Bluetooth")
            case .headphones, .headsetMic, .usbAudio:
                return String(localized: "Headphones")
            case .builtInSpeaker:
                return String(localized: "Speaker")
            default:
                continue
            }
        }
        return nil
    }
    #endif

    // MARK: Uplink

    private func sendEncodedAudioChunk(_ pcm16LE: Data) {
        guard pcm16LE.isEmpty == false else { return }
        let frame: String
        switch voiceProtocol {
        case .openaiRealtime:
            frame = SynaraCore.liveVoiceEncodeOpenaiAudioAppend(pcm16Le: pcm16LE)
        case .geminiLive:
            frame = SynaraCore.liveVoiceEncodeGeminiAudioChunk(
                pcm16Le: pcm16LE,
                inputSampleRate: UInt32(targetInputRate)
            )
        }
        socket.sendText(frame)
    }

    private func drainCapturedRing() {
        guard uplinkEnabled, captureMicRunning else { return }
        let sampleRate = captureRing.drain(into: &captureDrainScratch)
        guard sampleRate > 0, captureDrainScratch.isEmpty == false else { return }
        let transmit = transmitMicNow()
        guard let pcm = resampleToPCM16(captureDrainScratch, sampleRate: sampleRate) else {
            return
        }
        let frames = framer.push(pcm16LE: pcm, transmitMic: transmit)
        for frame in frames {
            sendEncodedAudioChunk(frame)
        }
        publishLevel(pcm, transmitting: transmit)
    }

    private func transmitMicNow() -> Bool {
        let playing = downlinkPlaying || ProcessInfo.processInfo.systemUptime < playbackMuteUntil
        let allowBargeIn = pttMode == false && hardwareAECActive
        return SynaraCore.liveVoiceShouldTransmitMic(
            pttMode: pttMode,
            pttPressed: pttPressed,
            muted: muted,
            playbackActive: playing,
            hardwareAecActive: hardwareAECActive,
            allowBargeIn: allowBargeIn,
            interrupted: interrupted
        )
    }

    private func resampleToPCM16(_ mono: [Float], sampleRate: Double) -> Data? {
        guard sampleRate > 0, mono.isEmpty == false,
              let inputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: false
              ),
              let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: targetInputRate,
                channels: 1,
                interleaved: false
              ) else {
            return nil
        }
        if converter == nil || converterInputRate != sampleRate || converterOutputRate != targetInputRate {
            converter = AVAudioConverter(from: inputFormat, to: outputFormat)
            converterInputRate = sampleRate
            converterOutputRate = targetInputRate
        }
        guard let converter,
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(mono.count)) else {
            return nil
        }
        inputBuffer.frameLength = AVAudioFrameCount(mono.count)
        if let channel = inputBuffer.floatChannelData?[0] {
            for index in mono.indices {
                channel[index] = mono[index]
            }
        }
        let ratio = targetInputRate / sampleRate
        let capacity = AVAudioFrameCount(Double(mono.count) * ratio + 64)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: max(capacity, 1)) else {
            return nil
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return inputBuffer
        }
        guard error == nil,
              status != .error,
              outputBuffer.frameLength > 0,
              let channel = outputBuffer.int16ChannelData?[0] else {
            return nil
        }
        let frames = Int(outputBuffer.frameLength)
        var data = Data(count: frames * 2)
        data.withUnsafeMutableBytes { raw in
            guard let destination = raw.bindMemory(to: Int16.self).baseAddress else { return }
            for index in 0..<frames {
                destination[index] = Int16(littleEndian: channel[index])
            }
        }
        return data
    }

    private func publishLevel(_ pcm: Data, transmitting: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelUptime >= 0.08 else { return }
        lastLevelUptime = now
        let level = transmitting ? Self.peakLevel(pcm) : 0
        onInputLevel?(level)
    }

    // MARK: Downlink

    private func trimDownlinkToCap() {
        let maxSamples = max(16_000, Int(targetOutputRate * LiveVoiceClock.maxDownlinkSeconds))
        let total = pendingDownlink.count + scheduledDownlinkSamples
        guard total > maxSamples else { return }
        if pendingDownlink.count > maxSamples {
            playbackGeneration &+= 1
            playerNode?.stop()
            scheduledDownlinkSamples = 0
            pendingDownlink.removeFirst(pendingDownlink.count - maxSamples)
            if engine?.isRunning == true {
                playerNode?.play()
            }
            return
        }
        let overflow = total - maxSamples
        if overflow > 0, overflow <= pendingDownlink.count {
            pendingDownlink.removeFirst(overflow)
        }
    }

    private func pumpDownlink() {
        guard let engine, engine.isRunning, let playerNode, let downlinkFormat else { return }
        let generation = playbackGeneration
        if downlinkPrimed == false && scheduledDownlinkSamples == 0 {
            guard pendingDownlink.isEmpty == false else {
                downlinkUnprimedSince = nil
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if downlinkUnprimedSince == nil {
                downlinkUnprimedSince = now
                // Schedule a one-shot release so short (< 320 ms) replies never stall.
                audioQueue.asyncAfter(deadline: .now() + LiveVoiceClock.prebufferMaxWaitSeconds + 0.01) { [weak self] in
                    guard let self, self.playbackGeneration == generation,
                          self.downlinkPrimed == false, self.pendingDownlink.isEmpty == false else {
                        return
                    }
                    self.pumpDownlink()
                }
            }
            let wait = max(0, now - (downlinkUnprimedSince ?? now))
            guard LiveVoicePlaybackPolicy.shouldStartPrebufferedPlayback(
                pendingSamples: pendingDownlink.count,
                scheduledSamples: scheduledDownlinkSamples,
                primed: false,
                unprimedWait: wait,
                sampleRate: targetOutputRate
            ) else {
                return
            }
            downlinkPrimed = true
            downlinkUnprimedSince = nil
        }
        let scheduleAhead = max(1_920, Int(targetOutputRate * LiveVoiceClock.scheduleAheadSeconds))
        while scheduledDownlinkSamples < scheduleAhead && pendingDownlink.isEmpty == false {
            let count = min(3_840, pendingDownlink.count)
            let chunk = Array(pendingDownlink.prefix(count))
            pendingDownlink.removeFirst(count)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: downlinkFormat, frameCapacity: AVAudioFrameCount(count)),
                  let channel = buffer.floatChannelData?[0] else {
                continue
            }
            buffer.frameLength = AVAudioFrameCount(count)
            for index in chunk.indices {
                channel[index] = chunk[index]
            }
            scheduledDownlinkSamples += count
            playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                self?.audioQueue.async {
                    guard let self, self.playbackGeneration == generation else { return }
                    self.scheduledDownlinkSamples = max(0, self.scheduledDownlinkSamples - count)
                    self.pumpDownlink()
                    if self.scheduledDownlinkSamples == 0 && self.pendingDownlink.isEmpty {
                        self.downlinkPrimed = false
                        self.downlinkUnprimedSince = nil
                    }
                    self.rememberQueueCount()
                    self.publishPlaying(naturalCompletion: true)
                }
            }
        }
        if scheduledDownlinkSamples > 0 && playerNode.isPlaying == false {
            playerNode.play()
        }
    }

    private func publishPlaying(naturalCompletion: Bool) {
        let playing = scheduledDownlinkSamples > 0 || pendingDownlink.isEmpty == false
        if playing {
            if downlinkPlaying == false {
                downlinkPlaying = true
                onDownlinkPlaying?(true)
            }
        } else if downlinkPlaying {
            downlinkPlaying = false
            if naturalCompletion {
                playbackMuteUntil = ProcessInfo.processInfo.systemUptime + LiveVoiceClock.playbackTailSeconds
            }
            onDownlinkPlaying?(false)
        }
        rememberQueueCount()
    }

    private func rememberQueueCount() {
        let count = pendingDownlink.count + scheduledDownlinkSamples
        sampleLock.lock()
        queuedDownlinkSamples = count
        sampleLock.unlock()
    }

    private func reportFailure(_ message: String) {
        onAudioFailed?(message)
    }

    private static func floatSamples(fromPCM16LE data: Data) -> [Float] {
        let count = data.count / 2
        guard count > 0 else { return [] }
        var samples = [Float]()
        samples.reserveCapacity(count)
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var index = 0
            while index + 1 < bytes.count {
                let sample = Int16(bitPattern: UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8))
                let unit = Float(sample) / 32_768
                samples.append(min(1, max(-1, unit)))
                index += 2
            }
        }
        return samples
    }

    private static func peakLevel(_ pcm: Data) -> Float {
        var peak: Float = 0
        pcm.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var index = 0
            while index + 1 < bytes.count {
                let sample = Int16(bitPattern: UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8))
                peak = max(peak, abs(Float(sample) / 32_768))
                index += 2
            }
        }
        return min(1, peak)
    }
}

// MARK: - LiveVoiceService

@MainActor
final class LiveVoiceService: ObservableObject {
    static let shared = LiveVoiceService()

    @Published private(set) var state: LiveVoiceConnectionState = .disconnected
    @Published private(set) var isSessionActive = false
    @Published private(set) var isDownlinkPlaying = false
    @Published private(set) var hardwareAECActive = false
    @Published private(set) var audioRouteLabel: String?
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var isPushToTalk = true
    @Published private(set) var isPushToTalkPressed = false
    @Published private(set) var isMuted = false
    @Published private(set) var hasStoredToken = false
    @Published private(set) var tokenSyncState: LiveVoiceTokenSyncState = .none
    @Published private(set) var activeRoomID: String?
    @Published private(set) var activeMode: LiveVoiceMode?
    @Published private(set) var liveCaption = ""

    /// True while a standalone direct Live Voice conversation (outside any Matrix
    /// room) is connecting, connected, or paused.
    var isStandaloneSession: Bool {
        activeMode == .general && activeRoomID == nil && state != .disconnected
    }
    /// True while an active Gemini Live session locks microphone mode until reconnect.
    var isMicModeLocked: Bool {
        isSessionActive && activeProtocol == .geminiLive
    }
    @Published private(set) var visibleRoomBarCount = 0
    @Published private(set) var lastDelegateNotice: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastErrorMode: LiveVoiceMode?
    @Published private(set) var lastErrorRoomID: String?
    @Published private(set) var discoveredCapabilities: LiveVoiceCapabilities?

    func roomBarDidAppear() {
        visibleRoomBarCount += 1
    }

    func roomBarDidDisappear() {
        visibleRoomBarCount = max(0, visibleRoomBarCount - 1)
    }

    func setRoomReplyDetail(_ detail: LiveVoiceReplyDetail) {
        activeRoomReplyDetail = detail
    }

    private var delegateHandler: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)?
    private var activeThreadRootByRoom: [String: String] = [:]

    func setActiveThreadRoot(_ rootEventID: String?, for roomID: String) {
        if let rootEventID, rootEventID.isEmpty == false {
            activeThreadRootByRoom[roomID] = rootEventID
        } else {
            activeThreadRootByRoom.removeValue(forKey: roomID)
        }
    }

    func activeThreadRoot(for roomID: String) -> String? {
        activeThreadRootByRoom[roomID]
    }

    private let tokenStore: LiveVoiceTokenStoring
    private let socket = LiveVoiceSocketBox()
    private let audio: LiveVoiceAudioPipeline
    private let deduplicator = LiveVoiceDelegateDeduplicator()

    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var sessionGeneration: UInt64 = 0
    private var activeProtocol: LiveVoiceProtocol = .openaiRealtime
    private var activeDialect: OpenAiRealtimeDialect = .ga
    private var activeEndpointURL = ""
    private var activeVoiceID = ""
    private var activeRoomInstructions = ""
    private var activeRoomReplyDetail: LiveVoiceReplyDetail = .balanced
    private var activeInputRate: UInt32 = 24_000
    private var activeOutputRate: UInt32 = 24_000
    private var activeGeminiVadDisabled = true
    private var activeSecretForScrub: String?
    private var dialectFlippedOnce = false
    private let commitLock = NSLock()
    private var pendingCommitResponse = false
    private var pendingOpenAIToolOutputs: [String] = []
    private var cancelledGeminiCallIDs: Set<String> = []
    private var captionTurnComplete = false

    private var intentionalClose = false
    private var readyReceived = false
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var handshakeFailure: String?
    private var handshakeTimedOut = false
    private var pendingSummaryPrompt: String?
    private var autoCloseAfterReply = false
    private var lastDownlinkAudioUptime: TimeInterval = 0
    private var audioInterrupted = false
    private var lifecycleTail: Task<Void, Never>?
    private var drainTask: Task<Void, Never>?
    private var routeRebuildTask: Task<Void, Never>?
    private var rebuildInProgress = false
    private var tokenSyncTail: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?

    init(tokenStore: LiveVoiceTokenStoring = KeychainLiveVoiceTokenStore()) {
        self.tokenStore = tokenStore
        audio = LiveVoiceAudioPipeline(socket: socket)
        hasStoredToken = ((try? tokenStore.loadToken()) ?? "").isEmpty == false
        tokenSyncState = hasStoredToken ? .localOnly : .none
        bindAudio()
        observeInterruptions()
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        audio.shutdownFromAnyThread()
    }

    // MARK: - Credentials & Settings

    func refreshTokenPresence(forOrigin expectedOrigin: String? = nil) {
        if let expectedOrigin, expectedOrigin.isEmpty == false {
            hasStoredToken = loadTokenForOrigin(expectedOrigin) != nil
        } else {
            hasStoredToken = ((try? tokenStore.loadToken()) ?? "").isEmpty == false
        }
        if hasStoredToken == false {
            tokenSyncState = .none
        } else if tokenSyncState == .none {
            tokenSyncState = .localOnly
        }
    }

    private func setPendingCommit(_ value: Bool) {
        commitLock.lock()
        pendingCommitResponse = value
        commitLock.unlock()
    }

    private func takePendingCommit() -> Bool {
        commitLock.lock()
        let wasSet = pendingCommitResponse
        pendingCommitResponse = false
        commitLock.unlock()
        return wasSet
    }

    private struct BoundStoredSecret: Codable {
        let origin: String
        let token: String
    }

    private func encodeBoundSecret(_ token: String, origin: String?) -> String {
        guard let origin, origin.isEmpty == false,
              let data = try? JSONEncoder().encode(BoundStoredSecret(origin: origin, token: token)),
              let encoded = String(data: data, encoding: .utf8) else {
            return token
        }
        return encoded
    }

    private func decodeBoundSecret(_ raw: String) -> (origin: String?, token: String) {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
           let data = raw.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(BoundStoredSecret.self, from: data) {
            let trimmed = parsed.token.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty == false {
                let origin = parsed.origin.trimmingCharacters(in: .whitespacesAndNewlines)
                return (origin.isEmpty ? nil : origin, trimmed)
            }
        }
        return (nil, raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func loadTokenForOrigin(_ expectedOrigin: String?) -> String? {
        guard let expectedOrigin, expectedOrigin.isEmpty == false,
              let raw = try? tokenStore.loadToken(), raw.isEmpty == false else {
            return nil
        }
        let parsed = decodeBoundSecret(raw)
        if let bound = parsed.origin {
            if bound != expectedOrigin {
                return nil
            }
        } else if expectedOrigin.hasPrefix("gemini_live|") {
            // Unbound legacy secrets predating v3.16 must never be sent to Gemini Live.
            return nil
        }
        return parsed.token.isEmpty ? nil : parsed.token
    }

    func saveBearerToken(_ raw: String, boundOrigin: String? = nil) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            throw LiveVoiceServiceError.message(String(localized: "Enter an API key or access token before saving."))
        }
        guard trimmed.utf8.count <= 4096 else {
            throw LiveVoiceServiceError.message(String(localized: "Access token is too long."))
        }
        guard trimmed.utf8.allSatisfy({ $0 >= 0x20 && $0 != 0x7f }) else {
            throw LiveVoiceServiceError.message(String(localized: "Access token cannot contain control characters."))
        }
        do {
            try tokenStore.saveToken(encodeBoundSecret(trimmed, origin: boundOrigin))
            hasStoredToken = true
            tokenSyncState = .localOnly
        } catch {
            throw LiveVoiceServiceError.message(String(localized: "Could not update Live Voice token in Keychain."))
        }
    }

    private func serializeTokenOp<T>(_ body: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tokenSyncTail
        var result: Result<T, Error>?
        let next = Task { @MainActor in
            await previous?.value
            do {
                result = .success(try await body())
            } catch {
                result = .failure(error)
            }
        }
        tokenSyncTail = next
        await next.value
        switch result! {
        case .success(let value): return value
        case .failure(let error): throw error
        }
    }

    func saveBearerToken(_ raw: String, boundOrigin: String? = nil, matrix: MatrixClientServicing) async throws -> LiveVoiceTokenSyncState {
        try await serializeTokenOp {
            try self.saveBearerToken(raw, boundOrigin: boundOrigin)
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let syncedState = (try? await matrix.liveVoiceTokenSave(trimmed)) ?? .localOnly
            self.tokenSyncState = syncedState
            return syncedState
        }
    }

    func clearBearerToken() throws {
        do {
            try tokenStore.deleteToken()
            hasStoredToken = false
            tokenSyncState = .none
        } catch {
            throw LiveVoiceServiceError.message(String(localized: "Could not update Live Voice token in Keychain."))
        }
    }

    func clearBearerToken(matrix: MatrixClientServicing) async throws {
        try await serializeTokenOp {
            try self.clearBearerToken()
            _ = try? await matrix.liveVoiceTokenClear()
            self.tokenSyncState = .none
        }
    }

    func syncBearerToken(using matrix: MatrixClientServicing, boundOrigin: String? = nil) async {
        _ = try? await serializeTokenOp {
            self.refreshTokenPresence(forOrigin: boundOrigin)
            guard let pull = await matrix.liveVoiceTokenPull() else { return }
            switch pull.status {
            case .token:
                if let remoteToken = pull.token, remoteToken.isEmpty == false {
                    if (try? self.tokenStore.saveToken(self.encodeBoundSecret(remoteToken, origin: boundOrigin))) != nil {
                        self.hasStoredToken = true
                        self.tokenSyncState = .synced
                    }
                }
            case .cleared:
                if (try? self.tokenStore.deleteToken()) != nil {
                    self.hasStoredToken = false
                    self.tokenSyncState = .none
                }
            case .remoteEmpty:
                if let rawLocal = (try? self.tokenStore.loadToken()) ?? nil, rawLocal.isEmpty == false {
                    let parsed = self.decodeBoundSecret(rawLocal)
                    let matchesOrigin = boundOrigin == nil || parsed.origin == nil || parsed.origin == boundOrigin
                    if matchesOrigin, parsed.token.isEmpty == false {
                        let state = (try? await matrix.liveVoiceTokenSave(parsed.token)) ?? .localOnly
                        self.hasStoredToken = true
                        self.tokenSyncState = state
                    }
                } else {
                    self.hasStoredToken = false
                    self.tokenSyncState = .none
                }
            case .unchanged:
                break
            case .needsKey, .unknownKey, .invalid:
                self.tokenSyncState = self.hasStoredToken ? .localOnly : .none
            }
        }
    }

    func clearDiscoveredCapabilities() {
        discoveredCapabilities = nil
    }

    /// Ephemeral native WebSocket capability probe (`session.created` + optional
    /// `capabilities.get` on OpenAI Realtime; `setupComplete` on Gemini Live).
    func probeCapabilities(
        voiceProtocol: LiveVoiceProtocol,
        endpointURL: String,
        model: String,
        tokenOverride: String? = nil
    ) async throws -> LiveVoiceProbeResult {
        let validation = LiveVoiceSettings.validateEndpointURL(endpointURL)
        guard validation.valid, validation.normalizedUrl.isEmpty == false else {
            throw LiveVoiceServiceError.message(
                validation.errorMessage ?? String(localized: "Enter a Live Voice WebSocket URL.")
            )
        }
        let normalizedURL = validation.normalizedUrl
        let cleanModel = SynaraCore.liveVoiceNormalizeModel(raw: model)
        let expectedOrigin = SynaraCore.liveVoiceEndpointOriginKey(protocol: voiceProtocol, endpointUrl: normalizedURL)
        let rawToken = (tokenOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? loadTokenForOrigin(expectedOrigin)
        guard let dial = SynaraCore.liveVoiceBuildDialRequest(
            protocol: voiceProtocol,
            endpointUrl: normalizedURL,
            model: cleanModel,
            token: rawToken
        ), let url = URL(string: dial.dialUrl) else {
            throw LiveVoiceServiceError.message(String(localized: "Enter a valid Live Voice WebSocket URL."))
        }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        if let auth = dial.authorizationHeader {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = LiveVoiceClock.maxMessageBytes
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        let defaultOut = SynaraCore.liveVoiceDefaultOutputSampleRate(protocol: voiceProtocol)

        if voiceProtocol == .geminiLive {
            let setup = SynaraCore.liveVoiceEncodeGeminiProbeSetup(model: cleanModel)
            guard await send(task, text: setup, timeout: 6) else {
                let raw = (task.response as? HTTPURLResponse).map { "HTTP \($0.statusCode)" }
                    ?? String(localized: "Could not connect to Gemini Live endpoint.")
                throw LiveVoiceServiceError.message(SynaraCore.liveVoiceScrubError(raw: raw, token: rawToken))
            }
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline {
                let remaining = max(0.2, deadline.timeIntervalSinceNow)
                guard let text = await receiveString(task, timeout: remaining) else {
                    let closeReason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                    let msg = closeReason?.isEmpty == false
                        ? closeReason!
                        : String(localized: "Gemini Live closed before setupComplete (check API key and model).")
                    throw LiveVoiceServiceError.message(SynaraCore.liveVoiceScrubError(raw: msg, token: rawToken))
                }
                for ev in SynaraCore.liveVoiceDecodeProtocolEvents(
                    protocol: voiceProtocol,
                    endpointUrl: normalizedURL,
                    rawJson: text,
                    defaultOutputRate: defaultOut
                ) {
                    switch ev {
                    case .sessionCreated(_, let caps):
                        discoveredCapabilities = caps
                        let message = caps.voices.isEmpty
                            ? String(localized: "Connected · enter any voice ID or use Server default.")
                            : String(localized: "Connected · discovered \(caps.voices.count) voices.")
                        return LiveVoiceProbeResult(ok: true, voiceProtocol: voiceProtocol, capabilities: caps, message: message)
                    case .error(_, _, let message, _, _):
                        throw LiveVoiceServiceError.message(SynaraCore.liveVoiceScrubError(raw: message, token: rawToken))
                    default:
                        break
                    }
                }
            }
            throw LiveVoiceServiceError.message(String(localized: "Timed out waiting for Gemini Live setupComplete."))
        }

        // OpenAI Realtime family: wait for `session.created`, then optionally probe `capabilities.get`.
        var caps = LiveVoiceCapabilities(
            dialect: nil,
            model: nil,
            defaultVoice: nil,
            voices: [],
            inputSampleRate: nil,
            outputSampleRate: nil
        )
        var gotHello = false
        let helloDeadline = Date().addingTimeInterval(6)
        while gotHello == false && Date() < helloDeadline {
            let remaining = max(0.2, helloDeadline.timeIntervalSinceNow)
            guard let text = await receiveString(task, timeout: remaining) else {
                let closeReason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                let msg = closeReason?.isEmpty == false
                    ? closeReason!
                    : String(localized: "Endpoint closed before session.created (check credentials or model).")
                throw LiveVoiceServiceError.message(SynaraCore.liveVoiceScrubError(raw: msg, token: rawToken))
            }
            for ev in SynaraCore.liveVoiceDecodeProtocolEvents(
                protocol: voiceProtocol,
                endpointUrl: normalizedURL,
                rawJson: text,
                defaultOutputRate: defaultOut
            ) {
                switch ev {
                case .sessionCreated(_, let createdCaps):
                    caps = createdCaps
                    gotHello = true
                case .error(_, _, let message, _, _):
                    throw LiveVoiceServiceError.message(SynaraCore.liveVoiceScrubError(raw: message, token: rawToken))
                default:
                    break
                }
            }
        }
        guard gotHello else {
            throw LiveVoiceServiceError.message(String(localized: "Timed out waiting for session.created."))
        }

        if caps.voices.isEmpty {
            let probeFrame = SynaraCore.liveVoiceEncodeOpenaiCapabilitiesGet()
            if await send(task, text: probeFrame, timeout: 1.5),
               let reply = await receiveString(task, timeout: 1.2) {
                for ev in SynaraCore.liveVoiceDecodeProtocolEvents(
                    protocol: voiceProtocol,
                    endpointUrl: normalizedURL,
                    rawJson: reply,
                    defaultOutputRate: defaultOut
                ) {
                    if case .capabilities(let discovered) = ev {
                        caps = LiveVoiceCapabilities(
                            dialect: caps.dialect,
                            model: caps.model ?? discovered.model,
                            defaultVoice: caps.defaultVoice ?? discovered.defaultVoice,
                            voices: discovered.voices.isEmpty ? caps.voices : discovered.voices,
                            inputSampleRate: caps.inputSampleRate ?? discovered.inputSampleRate,
                            outputSampleRate: caps.outputSampleRate ?? discovered.outputSampleRate
                        )
                    }
                }
            }
        }

        discoveredCapabilities = caps
        let message = caps.voices.isEmpty
            ? String(localized: "Connected · enter any voice ID or use Server default.")
            : String(localized: "Connected · discovered \(caps.voices.count) voices.")
        return LiveVoiceProbeResult(ok: true, voiceProtocol: voiceProtocol, capabilities: caps, message: message)
    }

    func setPushToTalk(_ enabled: Bool, settings: SettingsStoring? = nil) {
        settings?.set(enabled, for: LiveVoiceSettings.pushToTalkKey)
        // Gemini Live freezes `automaticActivityDetection` at initial `setup`,
        // so keep the live session locked to its negotiated mode until reconnect.
        if state == .connected && activeProtocol == .geminiLive && enabled != activeGeminiVadDisabled {
            return
        }
        let changed = isPushToTalk != enabled
        isPushToTalk = enabled
        if enabled {
            isPushToTalkPressed = false
            audio.setPushToTalkPressed(false)
        }
        audio.setPushToTalkMode(enabled)
        if changed, state == .connected, activeProtocol == .openaiRealtime,
           let mode = activeMode, let task = webSocketTask {
            let update = SynaraCore.liveVoiceEncodeOpenaiSessionUpdateWithInstructions(
                dialect: activeDialect,
                mode: mode,
                voice: activeVoiceID,
                pttMode: enabled,
                inputSampleRate: activeInputRate,
                outputSampleRate: activeOutputRate,
                customRoomInstructions: activeRoomInstructions
            )
            task.send(.string(update)) { _ in }
        }
    }

    func setPushToTalkPressed(_ pressed: Bool) {
        isPushToTalkPressed = pressed
        audio.setPushToTalkPressed(pressed)
    }

    func toggleMute() {
        setMuted(!isMuted)
    }

    func setMuted(_ muted: Bool) {
        let changed = isMuted != muted
        isMuted = muted
        audio.setMuted(muted)
        if changed && muted && activeProtocol == .geminiLive && activeGeminiVadDisabled == false && state == .connected,
           let task = webSocketTask {
            task.send(.string(SynaraCore.liveVoiceEncodeGeminiAudioStreamEnd())) { _ in }
        }
    }

    func dismissError() {
        errorMessage = nil
        lastErrorMode = nil
        lastErrorRoomID = nil
        if case .error = state {
            state = .disconnected
        }
    }

    func resumeAfterInterruption() {
        guard state == .paused else { return }
        audioInterrupted = false
        audio.setInterrupted(false)
        state = .connected
    }

    // MARK: - Session Lifecycle

    func connect(
        roomID: String,
        mode: LiveVoiceMode = .delegation,
        settings: SettingsStoring,
        onDelegateTask: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)? = nil
    ) async {
        await performSerialized {
            do {
                try await self.connectUnlocked(
                    roomID: roomID,
                    mode: mode,
                    captureMic: mode != .qa,
                    summaryPrompt: nil,
                    settings: settings,
                    onDelegateTask: onDelegateTask
                )
            } catch {
                // Error already published into `errorMessage` and `state`.
            }
        }
    }

    /// Starts a general standalone voice conversation directly with the
    /// configured voice endpoint, completely outside any Matrix room or server.
    func connectGeneral(settings: SettingsStoring) async {
        await performSerialized {
            do {
                try await self.connectUnlocked(
                    roomID: nil,
                    mode: .general,
                    captureMic: true,
                    summaryPrompt: nil,
                    settings: settings,
                    onDelegateTask: nil
                )
            } catch {
                // Error already published into `errorMessage` and `state`.
            }
        }
    }

    func summarizeMessage(
        _ text: String,
        senderName: String? = nil,
        in roomID: String,
        settings: SettingsStoring
    ) async {
        await performSerialized {
            if (self.activeMode == .delegation || self.activeMode == .general) && self.isSessionActive {
                self.lastErrorMode = self.activeMode
                self.lastErrorRoomID = roomID
                self.errorMessage = String(localized: "End the active Live Voice call before playing a Voice Summary.")
                return
            }
            guard let prompt = SynaraCore.liveVoiceSanitizeForSummary(raw: text, senderName: senderName) else {
                self.lastErrorMode = .qa
                self.lastErrorRoomID = roomID
                self.errorMessage = String(localized: "Nothing to summarize in this message.")
                return
            }
            do {
                try await self.connectUnlocked(
                    roomID: roomID,
                    mode: .qa,
                    captureMic: false,
                    summaryPrompt: prompt,
                    settings: settings,
                    onDelegateTask: nil
                )
            } catch {
                // Error already published into `errorMessage` and `state`.
            }
        }
    }

    func sendToolUpdate(
        roomID: String,
        kind: LiveVoiceToolUpdateKind,
        text: String,
        senderName: String? = nil
    ) async -> Bool {
        let trimmedRoom = roomID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state == .connected,
              activeMode == .delegation,
              activeRoomID == trimmedRoom,
              let task = webSocketTask else {
            return false
        }
        let prompt: String
        switch kind {
        case .reply:
            guard let formatted = SynaraCore.liveVoiceFormatAgentReplyPromptWithDetail(
                senderName: senderName,
                rawReply: text,
                detail: activeRoomReplyDetail
            ) else {
                return false
            }
            prompt = formatted
        case .approval:
            prompt = SynaraCore.liveVoiceFormatAgentApprovalPrompt(rawApprovalBody: text)
        }
        let frames: [String]
        switch activeProtocol {
        case .openaiRealtime:
            frames = SynaraCore.liveVoiceEncodeOpenaiUserTextFrames(text: prompt, toolChoiceNone: true)
        case .geminiLive:
            frames = SynaraCore.liveVoiceEncodeGeminiUserText(text: prompt).map { [$0] } ?? []
        }
        guard frames.isEmpty == false else { return false }
        for frame in frames {
            if await send(task, text: frame, timeout: LiveVoiceClock.sendTimeout) == false {
                return false
            }
        }
        return true
    }

    func endSession() {
        requestStop()
        Task { [weak self] in
            guard let self else { return }
            await self.performSerialized {
                await self.teardownUnlocked(
                    clearPrompt: true,
                    releaseSession: true,
                    finalState: .disconnected
                )
            }
        }
    }

    func teardownForLogout(clearToken: Bool) async {
        requestStop()
        await performSerialized {
            await self.teardownUnlocked(
                clearPrompt: true,
                releaseSession: true,
                finalState: .disconnected
            )
            self.resetInMemoryState()
            if clearToken {
                try? self.tokenStore.deleteToken()
                self.hasStoredToken = ((try? self.tokenStore.loadToken()) ?? "").isEmpty == false
                self.discoveredCapabilities = nil
            }
        }
    }

    // MARK: - Internal Connect / Teardown

    private func connectUnlocked(
        roomID: String?,
        mode: LiveVoiceMode,
        captureMic: Bool,
        summaryPrompt: String?,
        settings: SettingsStoring,
        onDelegateTask: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)?
    ) async throws {
        let resolvedRoomID: String?
        if mode == .general {
            resolvedRoomID = nil
        } else {
            let trimmedRoom = roomID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard trimmedRoom.isEmpty == false else {
                throw LiveVoiceServiceError.message(String(localized: "Choose a room before starting Live Voice."))
            }
            resolvedRoomID = trimmedRoom
        }
        let hadSession = isSessionActive || state == .paused
        isSessionActive = true
        if hadSession {
            await teardownUnlocked(clearPrompt: true, releaseSession: false, finalState: .disconnected)
            isSessionActive = true
        }

        let voiceProtocol = LiveVoiceSettings.voiceProtocol(in: settings)
        let model = LiveVoiceSettings.modelString(in: settings)
        let ptt = LiveVoiceSettings.isPushToTalk(in: settings)
        let voice = LiveVoiceSettings.voiceID(in: settings)
        let roomInstructions = LiveVoiceSettings.roomInstructions(in: settings)
        let roomReplyDetail = LiveVoiceSettings.roomReplyDetail(in: settings)

        delegateHandler = onDelegateTask
        activeProtocol = voiceProtocol
        activeDialect = .ga
        activeVoiceID = voice
        activeRoomInstructions = roomInstructions
        activeRoomReplyDetail = roomReplyDetail
        activeInputRate = SynaraCore.liveVoiceDefaultInputSampleRate(protocol: voiceProtocol)
        activeOutputRate = SynaraCore.liveVoiceDefaultOutputSampleRate(protocol: voiceProtocol)
        activeGeminiVadDisabled = ptt || mode == .qa
        dialectFlippedOnce = false
        setPendingCommit(false)
        pendingOpenAIToolOutputs.removeAll()
        cancelledGeminiCallIDs.removeAll()
        captionTurnComplete = false
        isPushToTalk = ptt
        isPushToTalkPressed = false
        isMuted = false
        lastDelegateNotice = nil
        errorMessage = nil
        lastErrorMode = nil
        lastErrorRoomID = nil
        liveCaption = ""
        micLevel = 0
        audioInterrupted = false
        handshakeFailure = nil
        handshakeTimedOut = false
        readyReceived = false
        intentionalClose = false
        pendingSummaryPrompt = summaryPrompt
        autoCloseAfterReply = summaryPrompt != nil
        activeRoomID = resolvedRoomID
        activeMode = mode
        state = .connecting
        RoomVoiceCoordinator.shared.stopPlayback(deactivateSession: false)

        do {
            let rawURL = LiveVoiceSettings.endpointURLString(in: settings)
            let validation = LiveVoiceSettings.validateEndpointURL(rawURL)
            guard validation.valid, validation.normalizedUrl.isEmpty == false else {
                let message = validation.errorMessage
                    ?? String(localized: "Enter a Live Voice WebSocket URL.")
                throw LiveVoiceServiceError.message(
                    rawURL.isEmpty
                        ? String(localized: "Enter a Live Voice WebSocket URL.")
                        : message
                )
            }
            let normalizedURL = validation.normalizedUrl
            activeEndpointURL = normalizedURL

            let expectedOrigin = SynaraCore.liveVoiceEndpointOriginKey(protocol: voiceProtocol, endpointUrl: normalizedURL)
            let storedToken = loadTokenForOrigin(expectedOrigin)
            activeSecretForScrub = storedToken
            if let storedToken, storedToken.contains(where: { $0.isNewline }) {
                throw LiveVoiceServiceError.message(String(localized: "Access token cannot contain line breaks."))
            }
            guard let dial = SynaraCore.liveVoiceBuildDialRequest(
                protocol: voiceProtocol,
                endpointUrl: normalizedURL,
                model: model,
                token: storedToken
            ), let dialURL = URL(string: dial.dialUrl) else {
                throw LiveVoiceServiceError.message(String(localized: "Enter a valid Live Voice WebSocket URL."))
            }

            if captureMic {
                guard VoiceMessageRecorder.isAnyRecorderActive == false else {
                    throw LiveVoiceServiceError.message(
                        String(localized: "Stop voice message recording before starting Live Voice.")
                    )
                }
                let granted = await requestMicrophonePermission()
                guard granted else {
                    throw LiveVoiceServiceError.message(
                        String(localized: "Microphone access is off. Enable Microphone for Synara in Settings to use Live Voice.")
                    )
                }
            }

            sessionGeneration &+= 1
            let generation = sessionGeneration
            let handshake = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: LiveVoiceClock.readyTimeoutNanoseconds)
                guard let self, self.sessionGeneration == generation, self.readyReceived == false else { return }
                self.handshakeTimedOut = true
                self.failReadyWaiter(
                    LiveVoiceServiceError.message(String(localized: "Timed out waiting for Live Voice server."))
                )
            }
            defer { handshake.cancel() }

            let session = URLSession(configuration: .default)
            var request = URLRequest(url: dialURL)
            if let auth = dial.authorizationHeader {
                request.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            let task = session.webSocketTask(with: request)
            task.maximumMessageSize = LiveVoiceClock.maxMessageBytes
            urlSession = session
            webSocketTask = task
            socket.setTask(task)
            task.resume()
            receiveNext(generation: generation)

            if voiceProtocol == .geminiLive {
                let setup = SynaraCore.liveVoiceEncodeGeminiSetupWithInstructions(
                    mode: mode,
                    model: model,
                    voice: voice,
                    pttMode: ptt,
                    customRoomInstructions: activeRoomInstructions
                )
                guard await send(task, text: setup, timeout: LiveVoiceClock.sendTimeout) else {
                    if let handshakeFailure {
                        throw LiveVoiceServiceError.message(handshakeFailure)
                    }
                    throw LiveVoiceServiceError.message(String(localized: "Could not connect to Live Voice."))
                }
            }

            try await waitForSessionReady()
            guard sessionGeneration == generation else {
                throw LiveVoiceServiceError.message(handshakeFailure ?? String(localized: "Live Voice disconnected."))
            }

            audio.startUplink(
                voiceProtocol: voiceProtocol,
                geminiVadDisabled: activeGeminiVadDisabled,
                inputSampleRate: activeInputRate,
                outputSampleRate: activeOutputRate,
                usesMicrophone: captureMic,
                captureMic: false,
                pushToTalk: ptt
            )
            if let prompt = pendingSummaryPrompt {
                pendingSummaryPrompt = nil
                let frames: [String]
                switch voiceProtocol {
                case .openaiRealtime:
                    frames = SynaraCore.liveVoiceEncodeOpenaiUserTextFrames(text: prompt, toolChoiceNone: true)
                case .geminiLive:
                    frames = SynaraCore.liveVoiceEncodeGeminiUserText(text: prompt).map { [$0] } ?? []
                }
                for frame in frames {
                    guard await send(task, text: frame, timeout: LiveVoiceClock.sendTimeout) else {
                        throw LiveVoiceServiceError.message(String(localized: "Could not connect to Live Voice."))
                    }
                }
            }
            if captureMic && audioInterrupted == false {
                audio.enableMicrophone()
            }
            state = audioInterrupted ? .paused : .connected
        } catch {
            pendingSummaryPrompt = nil
            autoCloseAfterReply = false
            lastDownlinkAudioUptime = 0
            let rawMessage = (error as? LocalizedError)?.errorDescription ?? String(localized: "Could not connect to Live Voice.")
            let message = SynaraCore.liveVoiceScrubError(raw: rawMessage, token: activeSecretForScrub)
            lastErrorMode = mode
            lastErrorRoomID = resolvedRoomID
            errorMessage = message
            await teardownUnlocked(
                clearPrompt: true,
                releaseSession: true,
                finalState: .error(message)
            )
            throw error
        }
    }

    private func teardownUnlocked(
        clearPrompt: Bool,
        releaseSession: Bool,
        finalState: LiveVoiceConnectionState
    ) async {
        drainTask?.cancel()
        drainTask = nil
        routeRebuildTask?.cancel()
        routeRebuildTask = nil
        let task = webSocketTask
        let session = urlSession
        readyReceived = false
        intentionalClose = true
        sessionGeneration &+= 1
        webSocketTask = nil
        urlSession = nil
        socket.setTask(nil)
        delegateHandler = nil
        activeSecretForScrub = nil
        setPendingCommit(false)
        pendingOpenAIToolOutputs.removeAll()
        cancelledGeminiCallIDs.removeAll()
        if clearPrompt {
            pendingSummaryPrompt = nil
        }
        autoCloseAfterReply = false
        lastDownlinkAudioUptime = 0
        if readyWaiter != nil {
            failReadyWaiter(LiveVoiceServiceError.message(String(localized: "Live Voice disconnected.")))
        }
        await audio.stopAndWait()
        isDownlinkPlaying = false
        hardwareAECActive = false
        audioRouteLabel = nil
        micLevel = 0
        isPushToTalkPressed = false
        isMuted = false
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        activeRoomID = nil
        activeMode = nil
        audioInterrupted = false
        deduplicator.clear()
        if finalState == .disconnected {
            errorMessage = nil
            lastErrorMode = nil
            lastErrorRoomID = nil
        }
        state = finalState
        if releaseSession {
            isSessionActive = false
        }
    }

    private func requestStop() {
        intentionalClose = true
        if readyReceived == false {
            failReadyWaiter(LiveVoiceServiceError.message(String(localized: "Live Voice disconnected.")))
        }
    }

    private func resetInMemoryState() {
        liveCaption = ""
        lastDelegateNotice = nil
        errorMessage = nil
        lastErrorMode = nil
        lastErrorRoomID = nil
        micLevel = 0
        isPushToTalkPressed = false
        isMuted = false
        isDownlinkPlaying = false
        pendingSummaryPrompt = nil
        autoCloseAfterReply = false
        lastDownlinkAudioUptime = 0
        deduplicator.clear()
    }

    private func waitForSessionReady() async throws {
        if readyReceived {
            return
        }
        if handshakeTimedOut {
            throw LiveVoiceServiceError.message(String(localized: "Timed out waiting for Live Voice server."))
        }
        if let handshakeFailure {
            throw LiveVoiceServiceError.message(handshakeFailure)
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if self.readyReceived {
                continuation.resume()
                return
            }
            if let handshakeFailure = self.handshakeFailure {
                continuation.resume(throwing: LiveVoiceServiceError.message(handshakeFailure))
                return
            }
            self.readyWaiter = continuation
        }
    }

    private func failReadyWaiter(_ error: Error) {
        if readyReceived == false, handshakeFailure == nil {
            let raw = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            handshakeFailure = SynaraCore.liveVoiceScrubError(raw: raw, token: activeSecretForScrub)
        }
        let waiter = readyWaiter
        readyWaiter = nil
        waiter?.resume(throwing: error)
    }

    // MARK: - Socket

    private func receiveNext(generation: UInt64) {
        guard let task = webSocketTask, generation == sessionGeneration, intentionalClose == false else { return }
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.sessionGeneration == generation, self.intentionalClose == false else { return }
                switch result {
                case .success(let message):
                    self.handle(message, generation: generation)
                    self.receiveNext(generation: generation)
                case .failure:
                    self.handleSocketClosed(generation: generation, task: task)
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message, generation: UInt64) {
        switch message {
        case .string(let text):
            handleServerText(text, generation: generation)
        case .data(let data):
            if let text = String(data: data, encoding: .utf8) {
                handleServerText(text, generation: generation)
            }
        @unknown default:
            break
        }
    }

    private func handleServerText(_ text: String, generation: UInt64) {
        let events = SynaraCore.liveVoiceDecodeProtocolEvents(
            protocol: activeProtocol,
            endpointUrl: activeEndpointURL,
            rawJson: text,
            defaultOutputRate: activeOutputRate
        )
        for event in events {
            switch event {
            case .sessionCreated(let dialect, let capabilities):
                if let dialect {
                    activeDialect = dialect
                }
                if let inRate = capabilities.inputSampleRate {
                    activeInputRate = inRate
                }
                if let outRate = capabilities.outputSampleRate {
                    activeOutputRate = outRate
                }
                if capabilities.voices.isEmpty == false || capabilities.model != nil {
                    discoveredCapabilities = capabilities
                }
                if activeProtocol == .geminiLive {
                    markReady()
                } else if readyReceived == false, let mode = activeMode, let task = webSocketTask {
                    let update = SynaraCore.liveVoiceEncodeOpenaiSessionUpdateWithInstructions(
                        dialect: activeDialect,
                        mode: mode,
                        voice: activeVoiceID,
                        pttMode: isPushToTalk,
                        inputSampleRate: activeInputRate,
                        outputSampleRate: activeOutputRate,
                        customRoomInstructions: activeRoomInstructions
                    )
                    task.send(.string(update)) { _ in }
                }
            case .sessionUpdated:
                markReady()
            case .capabilities(let capabilities):
                if let inRate = capabilities.inputSampleRate {
                    activeInputRate = inRate
                }
                if let outRate = capabilities.outputSampleRate {
                    activeOutputRate = outRate
                }
                if capabilities.voices.isEmpty == false || capabilities.model != nil {
                    discoveredCapabilities = capabilities
                }
            case .inputCommitted:
                if takePendingCommit(), let task = webSocketTask {
                    task.send(.string(SynaraCore.liveVoiceEncodeOpenaiResponseCreate(toolChoiceNone: false))) { _ in }
                }
            case .speechStarted:
                if LiveVoicePlaybackPolicy.shouldFlushPlaybackOnYield(
                    pttMode: isPushToTalk,
                    pttPressed: isPushToTalkPressed
                ) {
                    audio.flushDownlink()
                    isDownlinkPlaying = false
                }
            case .audioDelta(let pcm16Le, let sampleRate):
                guard readyReceived else { continue }
                lastDownlinkAudioUptime = ProcessInfo.processInfo.systemUptime
                audio.enqueueDownlink(pcm16Le, sampleRate: sampleRate)
            case .transcriptDelta(let delta):
                if delta.isEmpty == false {
                    let base = captionTurnComplete ? "" : liveCaption
                    captionTurnComplete = false
                    liveCaption = String((base + delta).suffix(240))
                }
            case .responseDone(let cancelled, _):
                captionTurnComplete = true
                if cancelled, LiveVoicePlaybackPolicy.shouldFlushPlaybackOnYield(
                    pttMode: isPushToTalk,
                    pttPressed: isPushToTalkPressed
                ) {
                    audio.flushDownlink()
                    isDownlinkPlaying = false
                }
                if activeProtocol == .openaiRealtime,
                   pendingOpenAIToolOutputs.isEmpty == false,
                   let task = webSocketTask {
                    let outputs = pendingOpenAIToolOutputs
                    pendingOpenAIToolOutputs.removeAll()
                    for outputFrame in outputs {
                        task.send(.string(outputFrame)) { _ in }
                    }
                    if cancelled == false {
                        task.send(.string(SynaraCore.liveVoiceEncodeOpenaiResponseCreate(toolChoiceNone: true))) { _ in }
                    }
                }
                if autoCloseAfterReply {
                    armSummaryDrain(generation: generation)
                }
            case .toolCallCancelled(let ids):
                for id in ids {
                    cancelledGeminiCallIDs.insert(id)
                }
            case .toolCall(let name, let callId, let argumentsJson):
                if activeProtocol == .geminiLive && cancelledGeminiCallIDs.remove(callId) != nil {
                    continue
                }
                handleDelegateCall(name: name, callId: callId, argumentsJson: argumentsJson)
            case .error(_, let param, let message, let nonFatal, let commitEmpty):
                if readyReceived == false,
                   activeProtocol == .openaiRealtime,
                   dialectFlippedOnce == false,
                   let mode = activeMode,
                   let task = webSocketTask,
                   let nextDialect = SynaraCore.liveVoiceFallbackOpenaiDialect(current: activeDialect, param: param) {
                    dialectFlippedOnce = true
                    activeDialect = nextDialect
                    let retry = SynaraCore.liveVoiceEncodeOpenaiSessionUpdateWithInstructions(
                        dialect: activeDialect,
                        mode: mode,
                        voice: activeVoiceID,
                        pttMode: isPushToTalk,
                        inputSampleRate: activeInputRate,
                        outputSampleRate: activeOutputRate,
                        customRoomInstructions: activeRoomInstructions
                    )
                    task.send(.string(retry)) { _ in }
                    continue
                }
                if nonFatal && readyReceived {
                    if commitEmpty {
                        setPendingCommit(false)
                    }
                    continue
                }
                let scrubbed = SynaraCore.liveVoiceScrubError(raw: message, token: activeSecretForScrub)
                errorMessage = scrubbed
                if readyReceived == false {
                    failReadyWaiter(LiveVoiceServiceError.message(scrubbed))
                } else {
                    Task { [weak self] in
                        await self?.failConnectedSession(generation: generation, message: scrubbed)
                    }
                }
            }
        }
    }

    private func markReady() {
        readyReceived = true
        handshakeFailure = nil
        let waiter = readyWaiter
        readyWaiter = nil
        waiter?.resume()
    }

    private func handleSocketClosed(generation: UInt64, task: URLSessionWebSocketTask) {
        let closeReasonText = task.closeReason
            .flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyCloseReason = (closeReasonText?.isEmpty == false) ? closeReasonText : nil

        if readyReceived == false {
            let authError: String?
            if let http = task.response as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403 {
                authError = String(localized: "Authentication failed. Check your Live Voice API key or access token.")
            } else {
                authError = nil
            }
            let raw = handshakeFailure
                ?? nonEmptyCloseReason
                ?? authError
                ?? String(localized: "Could not connect to Live Voice.")
            let message = SynaraCore.liveVoiceScrubError(raw: raw, token: activeSecretForScrub)
            handshakeFailure = message
            failReadyWaiter(LiveVoiceServiceError.message(message))
            return
        }
        let raw = nonEmptyCloseReason ?? String(localized: "Live Voice disconnected.")
        let message = SynaraCore.liveVoiceScrubError(raw: raw, token: activeSecretForScrub)
        errorMessage = message
        Task { [weak self] in
            await self?.failConnectedSession(generation: generation, message: message)
        }
    }

    private func sendToolResult(callId: String, name: String, status: String, message: String) {
        guard callId.isEmpty == false else { return }
        switch activeProtocol {
        case .openaiRealtime:
            let output = SynaraCore.liveVoiceEncodeOpenaiFunctionCallOutput(
                callId: callId,
                status: status,
                message: message
            )
            pendingOpenAIToolOutputs.append(output)
        case .geminiLive:
            if let task = webSocketTask {
                let response = SynaraCore.liveVoiceEncodeGeminiToolResponse(
                    callId: callId,
                    name: name,
                    status: status,
                    message: message
                )
                task.send(.string(response)) { _ in }
            }
        }
    }

    private func handleDelegateCall(name: String, callId: String, argumentsJson: String) {
        guard activeMode == .delegation, let roomID = activeRoomID else {
            let message = activeMode == .general
                ? "Room delegation is unavailable in General Live Voice mode."
                : "Tools are disabled in Voice Summary mode."
            sendToolResult(callId: callId, name: name, status: "rejected", message: message)
            return
        }
        let decision = SynaraCore.liveVoiceEvaluateDelegateCall(
            roomId: roomID,
            name: name,
            callId: callId.isEmpty ? nil : callId,
            argumentsJson: argumentsJson
        )
        let now = monotonicMilliseconds()
        let call: LiveVoiceDelegateCall
        switch decision {
        case .sendTask(let targetRoom, let text, let resolvedCallID):
            guard deduplicator.accept(nowMonoMs: now, roomID: targetRoom, kind: .task, text: text) else {
                sendToolResult(callId: callId, name: name, status: "duplicate", message: "Already sent that request to the room.")
                return
            }
            call = LiveVoiceDelegateCall(roomID: targetRoom, kind: .task, body: text, callID: resolvedCallID)
        case .steerTask(let targetRoom, let text, let resolvedCallID):
            guard deduplicator.accept(nowMonoMs: now, roomID: targetRoom, kind: .interrupt, text: text) else {
                sendToolResult(callId: callId, name: name, status: "duplicate", message: "Already sent that follow-up to the room.")
                return
            }
            call = LiveVoiceDelegateCall(roomID: targetRoom, kind: .interrupt, body: text, callID: resolvedCallID)
        case .cancelTurn(let targetRoom, let resolvedCallID):
            guard deduplicator.accept(nowMonoMs: now, roomID: targetRoom, kind: .cancel, text: "") else {
                sendToolResult(callId: callId, name: name, status: "duplicate", message: "Cancel request already sent.")
                return
            }
            call = LiveVoiceDelegateCall(roomID: targetRoom, kind: .cancel, body: "", callID: resolvedCallID)
        case .blockedCommand:
            lastDelegateNotice = String(localized: "Blocked unsafe voice command.")
            sendToolResult(
                callId: callId,
                name: name,
                status: "rejected",
                message: "Slash and bang chat commands cannot be run by voice. Ask the user to confirm or type them on screen."
            )
            return
        case .ignored:
            sendToolResult(callId: callId, name: name, status: "ignored", message: "Unsupported tool call.")
            return
        }

        // Acknowledge immediately so the voice model stays unstalled while Matrix dispatches.
        let dispatchMessage: String
        switch call.kind {
        case .task:
            dispatchMessage = "Posted to the Matrix room for the room agent. Briefly confirm what you sent and wait for their reply without answering on their behalf."
        case .interrupt:
            dispatchMessage = "Posted follow-up to the Matrix room for the room agent. Confirm briefly and wait for their reply."
        case .cancel:
            dispatchMessage = "Posted stop request to the Matrix room for the room agent. Confirm briefly."
        }
        sendToolResult(callId: callId, name: name, status: "dispatched", message: dispatchMessage)

        guard let handler = delegateHandler else { return }
        let generation = sessionGeneration
        Task { @MainActor [weak self] in
            let result = await handler(call)
            guard let self, self.sessionGeneration == generation else { return }
            if result.accepted {
                self.lastDelegateNotice = result.summary
            } else {
                self.errorMessage = result.summary
            }
        }
    }

    private func failConnectedSession(generation: UInt64, message: String) async {
        await performSerialized {
            guard self.sessionGeneration == generation else { return }
            self.lastErrorMode = self.activeMode
            self.lastErrorRoomID = self.activeRoomID
            self.errorMessage = message
            await self.teardownUnlocked(
                clearPrompt: true,
                releaseSession: true,
                finalState: .error(message)
            )
        }
    }

    private func armSummaryDrain(generation: UInt64) {
        guard autoCloseAfterReply, drainTask == nil else { return }
        let startedUptime = ProcessInfo.processInfo.systemUptime
        drainTask = Task { @MainActor [weak self] in
            while Task.isCancelled == false {
                try? await Task.sleep(nanoseconds: LiveVoiceClock.summaryDrainPollNanoseconds)
                guard let self, self.sessionGeneration == generation, self.autoCloseAfterReply else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let sinceReplyDone = max(0, now - startedUptime)
                let sinceLastAudio = self.lastDownlinkAudioUptime > 0
                    ? max(0, now - self.lastDownlinkAudioUptime)
                    : sinceReplyDone
                let queued = self.audio.queuedSampleCount()
                if LiveVoicePlaybackPolicy.shouldCloseSummaryAfterDrain(
                    queuedSamples: queued,
                    sinceReplyDone: sinceReplyDone,
                    sinceLastAudio: sinceLastAudio,
                    maxDrainTimeout: LiveVoiceClock.summaryDrainTimeout
                ) {
                    self.drainTask = nil
                    self.requestStop()
                    await self.performSerialized {
                        guard self.sessionGeneration == generation else { return }
                        await self.teardownUnlocked(
                            clearPrompt: true,
                            releaseSession: true,
                            finalState: .disconnected
                        )
                    }
                    return
                }
            }
        }
    }

    private func send(_ task: URLSessionWebSocketTask, text: String, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let gate = LiveVoiceOnce(continuation)
            task.send(.string(text)) { error in
                gate.resume(returning: error == nil)
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                gate.resume(returning: false)
            }
        }
    }

    private func receiveString(_ task: URLSessionWebSocketTask, timeout: TimeInterval) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let gate = LiveVoiceOnce(continuation)
            task.receive { result in
                switch result {
                case .success(.string(let text)):
                    gate.resume(returning: text)
                case .success(.data(let data)):
                    gate.resume(returning: String(data: data, encoding: .utf8))
                default:
                    gate.resume(returning: nil)
                }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                gate.resume(returning: nil)
            }
        }
    }

    // MARK: - Route Changes & Interruptions

    private func bindAudio() {
        audio.onDownlinkPlaying = { [weak self] playing in
            Task { @MainActor in
                self?.isDownlinkPlaying = playing
            }
        }
        audio.onInputLevel = { [weak self] level in
            Task { @MainActor in
                self?.micLevel = level
            }
        }
        audio.onHardwareAEC = { [weak self] active in
            Task { @MainActor in
                self?.hardwareAECActive = active
            }
        }
        audio.onAudioRouteLabel = { [weak self] label in
            Task { @MainActor in
                self?.audioRouteLabel = label
            }
        }
        audio.onConfigurationChange = { [weak self] in
            Task { @MainActor in
                self?.scheduleRouteRebuild()
            }
        }
        audio.onAudioFailed = { [weak self] message in
            Task { @MainActor in
                guard let self, self.isSessionActive else { return }
                self.errorMessage = message
                let generation = self.sessionGeneration
                await self.failConnectedSession(generation: generation, message: message)
            }
        }
        audio.onCommitSent = { [weak self] in
            self?.setPendingCommit(true)
        }
    }

    private func scheduleRouteRebuild() {
        guard isSessionActive else { return }
        routeRebuildTask?.cancel()
        routeRebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: LiveVoiceClock.routeDebounceNanoseconds)
            guard let self, Task.isCancelled == false, self.isSessionActive, self.rebuildInProgress == false else { return }
            self.rebuildInProgress = true
            await self.audio.rebuildGraphAndWait()
            self.rebuildInProgress = false
        }
    }

    private func observeInterruptions() {
        #if os(iOS)
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleInterruption(notification)
            }
        }
        #endif
    }

    #if os(iOS)
    private func handleInterruption(_ notification: Notification) {
        guard isSessionActive,
              let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else {
            return
        }
        switch type {
        case .began:
            audioInterrupted = true
            audio.setInterrupted(true)
            if state == .connected {
                state = .paused
            }
        case .ended:
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            guard options.contains(.shouldResume) else { return }
            audioInterrupted = false
            audio.setInterrupted(false)
            if state == .paused {
                state = .connected
            }
        @unknown default:
            break
        }
    }
    #endif

    private func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                session.requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
        @unknown default:
            return false
        }
        #else
        return true
        #endif
    }

    private func monotonicMilliseconds() -> UInt64 {
        let seconds = ProcessInfo.processInfo.systemUptime
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return UInt64(seconds * 1_000)
    }

    private func performSerialized(_ work: @escaping () async -> Void) async {
        let previous = lifecycleTail
        let task = Task {
            await previous?.value
            await work()
        }
        lifecycleTail = task
        await task.value
    }
}

private final class LiveVoiceOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }
}
