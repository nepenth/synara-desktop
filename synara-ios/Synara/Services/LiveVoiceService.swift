import AVFoundation
import Combine
import Foundation
import os
import Security
import SynaraCore

// MARK: - Constants

private enum LiveVoiceClock {
    static let inputSampleRate: Double = 16_000
    static let outputSampleRate: Double = 48_000
    static let frameMilliseconds = 80
    static let frameSamples = 1_280
    static let frameBytes = 2_560
    static let maxDownlinkSamples = 1_440_000 // 30.0 s @ 48 kHz
    static let playbackTailSeconds: TimeInterval = 0.25
    static let scheduleAheadSamples = 24_000 // 500 ms @ 48 kHz
    static let prebufferSamples = 15_360 // 320 ms @ 48 kHz (2 x 160 ms Dots.TTS chunks)
    static let prebufferMaxWaitSeconds: TimeInterval = 0.36
    static let uplinkBackstopStallSeconds: TimeInterval = 0.24
    static let readyTimeoutNanoseconds: UInt64 = 8_000_000_000
    static let sendTimeout: TimeInterval = 8
    static let endSendTimeout: TimeInterval = 1.5
    static let routeDebounceNanoseconds: UInt64 = 200_000_000
    static let routeEchoIgnoreSeconds: TimeInterval = 0.75
    static let summaryDrainMinimum: TimeInterval = 1.2
    static let summaryDrainTimeout: TimeInterval = 20
    static let summaryDrainPollNanoseconds: UInt64 = 80_000_000
    static let delegateDedupeWindowMs: UInt64 = 30_000
    static let delegateDedupeCap = 32
    static let preferredIOBufferSeconds: TimeInterval = 0.02
    static let silenceFrame = Data(count: frameBytes)
}

/// Pure, unit-tested audio stability policies matching `synara-core` and Desktop.
enum LiveVoicePlaybackPolicy {
    static let uplinkFrameSeconds: TimeInterval = Double(LiveVoiceClock.frameMilliseconds) / 1_000.0
    static let uplinkBackstopStallSeconds: TimeInterval = LiveVoiceClock.uplinkBackstopStallSeconds
    static let prebufferSamples: Int = LiveVoiceClock.prebufferSamples
    static let prebufferMaxWaitSeconds: TimeInterval = LiveVoiceClock.prebufferMaxWaitSeconds
    static let summaryQuietDrainSeconds: TimeInterval = LiveVoiceClock.summaryDrainMinimum

    static func shouldEmitUplinkBackstop(
        captureMicRunning: Bool,
        micStallElapsed: TimeInterval,
        sinceLastFrame: TimeInterval
    ) -> Bool {
        if captureMicRunning == false {
            return true
        }
        return micStallElapsed >= uplinkBackstopStallSeconds && sinceLastFrame >= uplinkFrameSeconds
    }

    static func shouldFlushPlaybackOnYield(pttMode: Bool, pttPressed: Bool) -> Bool {
        !pttMode || pttPressed
    }

    static func shouldCloseSummaryAfterDrain(
        queuedSamples: Int,
        sinceReplyDone: TimeInterval,
        sinceLastAudio: TimeInterval,
        maxDrainTimeout: TimeInterval
    ) -> Bool {
        if sinceReplyDone >= maxDrainTimeout {
            return true
        }
        return queuedSamples == 0
            && sinceReplyDone >= summaryQuietDrainSeconds
            && sinceLastAudio >= summaryQuietDrainSeconds
    }

    static func shouldStartPrebufferedPlayback(
        pendingSamples: Int,
        scheduledSamples: Int,
        primed: Bool,
        unprimedWait: TimeInterval
    ) -> Bool {
        if primed || scheduledSamples > 0 {
            return pendingSamples > 0
        }
        guard pendingSamples > 0 else { return false }
        return pendingSamples >= prebufferSamples || unprimedWait >= prebufferMaxWaitSeconds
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

/// Pure preset wrapper backed by the five packaged AmphionLive voices.
enum LiveVoicePreset: String, CaseIterable, Identifiable, Equatable {
    case serena
    case vivian
    case sohee
    case onoAnna = "ono_anna"
    case ryan

    static let `default`: LiveVoicePreset = .serena

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .serena: return "Serena"
        case .vivian: return "Vivian"
        case .sohee: return "Sohee"
        case .onoAnna: return "Ono Anna"
        case .ryan: return "Ryan"
        }
    }

    static func normalized(_ raw: String?) -> LiveVoicePreset {
        let canonical = SynaraCore.liveVoiceNormalizePreset(raw: raw)
        return LiveVoicePreset(rawValue: canonical) ?? .default
    }
}

// MARK: - Bearer Token (App-Private Keychain Only)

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

/// Stores the AmphionLive bearer token in the app-private Keychain access group
/// (`$(AppIdentifierPrefix)com.whylandcreative.synara`), NEVER the shared NSE
/// Keychain group and NEVER in Matrix account data.
final class KeychainLiveVoiceTokenStore: LiveVoiceTokenStoring, @unchecked Sendable {
    static let privateAccessGroupInfoKey = "SynaraPrivateKeychainAccessGroup"
    static let service = "com.whylandcreative.synara.live-voice"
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

    /// Reads strictly from the app-private access group when configured in
    /// Info.plist (signed app builds). Only uses the process default group when
    /// `privateAccessGroup(in:)` is `nil` (unsigned unit-test hosts). Never falls
    /// back into the NSE-shared Keychain group.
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
    static let endpointURLKey = "synara.settings.liveVoiceEndpointURL"
    static let voicePresetKey = "synara.settings.liveVoicePreset"
    static let pushToTalkKey = "synara.settings.liveVoicePushToTalk"
    static let autoSpeakAgentRepliesKey = "synara.settings.liveVoiceAutoSpeakAgentReplies"
    static let accountDataType = "in.synara.live_voice"
    static let syncedSchemaVersion: UInt32 = 1

    static let registeredDefaults: [String: Bool] = [
        pushToTalkKey: true,
        autoSpeakAgentRepliesKey: false,
    ]

    static func endpointURLString(in store: SettingsStoring) -> String {
        store.string(for: endpointURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func voicePreset(in store: SettingsStoring) -> LiveVoicePreset {
        LiveVoicePreset.normalized(store.string(for: voicePresetKey))
    }

    static func isPushToTalk(in store: SettingsStoring) -> Bool {
        store.bool(for: pushToTalkKey)
    }

    static func autoSpeakAgentReplies(in store: SettingsStoring) -> Bool {
        store.bool(for: autoSpeakAgentRepliesKey)
    }

    static func validateEndpointURL(_ raw: String) -> LiveVoiceUrlValidationDto {
        SynaraCore.liveVoiceValidateEndpoint(raw: raw)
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
            endpointUrl: normalizedURL,
            voice: voicePreset(in: store).rawValue,
            pttMode: isPushToTalk(in: store),
            autoSpeakAgentReplies: autoSpeakAgentReplies(in: store)
        )
    }

    static func applySyncedSettings(_ settings: LiveVoiceSyncedSettings, to store: SettingsStoring) {
        let validation = validateEndpointURL(settings.endpointUrl)
        let normalizedURL = validation.valid ? validation.normalizedUrl : ""
        let normalizedVoice = LiveVoicePreset.normalized(settings.voice).rawValue
        store.setString(normalizedURL.isEmpty ? nil : normalizedURL, for: endpointURLKey)
        store.setString(normalizedVoice, for: voicePresetKey)
        store.set(settings.pttMode, for: pushToTalkKey)
        store.set(settings.autoSpeakAgentReplies, for: autoSpeakAgentRepliesKey)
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
    /// Selects newly arrived incoming timeline messages that should be forwarded
    /// as `role: "tool"` updates during an active Live Voice delegation call.
    ///
    /// - Never replays history, backfilled older pages (`timestamp <= baselineTimestamp`),
    ///   own messages, local echoes, or empty text.
    /// - When `configuredAgentIDs` is non-empty, restricts strictly to configured
    ///   agents so silent alert bots in 3-member rooms are never spoken aloud.
    /// - When `configuredAgentIDs` is empty, only forwards in 1:1 DMs (`isDirect`).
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

// MARK: - 16 kHz PCM16 LE 80 ms Uplink Framer

struct LiveVoiceUplinkFramer {
    private var buffer = Data()
    private var dangling: UInt8?
    private var gateOpen = false

    var bufferedBytes: Int { buffer.count }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        dangling = nil
        gateOpen = false
    }

    /// Always emits exact 2,560-byte (80 ms @ 16 kHz PCM16 LE) frames.
    /// Zeroes any partial open-gate mic samples immediately on gate close and
    /// emits zero-PCM silence frames while gated so AmphionLive's duplex clock
    /// never stalls.
    mutating func push(pcm16LE: Data, transmitMic: Bool) -> [Data] {
        if gateOpen && transmitMic == false {
            let count = buffer.count
            buffer.removeAll(keepingCapacity: true)
            if count > 0 {
                buffer.append(Data(count: count))
            }
            dangling = nil
        }
        gateOpen = transmitMic
        if pcm16LE.isEmpty {
            return []
        }
        if transmitMic {
            if let carry = dangling {
                buffer.append(carry)
                dangling = nil
            }
            buffer.append(pcm16LE)
            if buffer.count % 2 == 1, buffer.isEmpty == false {
                dangling = buffer.removeLast()
            }
        } else {
            dangling = nil
            let usable = pcm16LE.count & ~1
            if usable == 0 {
                return []
            }
            buffer.append(Data(count: usable))
        }

        var frames: [Data] = []
        while buffer.count >= LiveVoiceClock.frameBytes {
            if transmitMic {
                frames.append(Data(buffer.prefix(LiveVoiceClock.frameBytes)))
            } else {
                frames.append(LiveVoiceClock.silenceFrame)
            }
            buffer.removeFirst(LiveVoiceClock.frameBytes)
        }
        return frames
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

    func sendBinary(_ data: Data) {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.send(.data(data)) { _ in }
    }
}

/// Pre-allocated fixed-capacity capture ring so the realtime `AVAudioEngine`
/// input tap callback performs zero heap allocations and never blocks (`trylock`).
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

    /// Realtime-safe write called directly from `AVAudioEngine.installTap`.
    /// Drops the chunk if contended rather than blocking the audio render thread.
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

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let downlinkFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0
    private var framer = LiveVoiceUplinkFramer()
    private let captureRing = LiveVoiceCaptureRing()
    private var captureDrainScratch: [Float] = []
    private var lastFrameSentUptime: TimeInterval = 0
    private var lastMicSamplesUptime: TimeInterval = 0
    private var silenceTimer: DispatchSourceTimer?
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
            sampleRate: LiveVoiceClock.outputSampleRate,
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
        audioQueue.async { self.pttPressed = pressed }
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
                if self.engine.isRunning == false {
                    try? self.startGraph(installMic: self.captureMicRequested)
                } else if self.captureMicRequested {
                    self.installTap()
                }
            }
        }
    }

    func startUplink(captureMic: Bool, pushToTalk: Bool) {
        audioQueue.async {
            self.captureMicRequested = captureMic
            self.pttMode = pushToTalk
            self.pttPressed = false
            self.muted = false
            self.uplinkEnabled = true
            self.framer.reset()
            self.lastMicSamplesUptime = ProcessInfo.processInfo.systemUptime
            self.downlinkPrimed = false
            self.downlinkUnprimedSince = nil
            do {
                try self.startGraph(installMic: captureMic && self.interrupted == false)
                self.ensureSilenceTimer()
                self.sendSilenceFrame()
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
                self.stopGraph()
                do {
                    try self.startGraph(installMic: self.captureMicRequested && self.interrupted == false)
                } catch {
                    self.reportFailure(String(localized: "Audio hardware is unavailable right now."))
                }
                continuation.resume()
            }
        }
    }

    func enqueueDownlink(_ data: Data) {
        let samples = Self.floatSamples(fromPCM16LE: data)
        guard samples.isEmpty == false else { return }
        audioQueue.async {
            guard self.uplinkEnabled else { return }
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
            self.playerNode.stop()
            self.pendingDownlink.removeAll(keepingCapacity: true)
            self.scheduledDownlinkSamples = 0
            self.downlinkPrimed = false
            self.downlinkUnprimedSince = nil
            self.downlinkPlaying = false
            self.playbackMuteUntil = 0
            self.rememberQueueCount()
            self.onDownlinkPlaying?(false)
            if self.engine.isRunning {
                self.playerNode.play()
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
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
            )
            try? session.setPreferredSampleRate(LiveVoiceClock.outputSampleRate)
            try? session.setPreferredIOBufferDuration(LiveVoiceClock.preferredIOBufferSeconds)
            try session.setActive(true)
            sessionConfigured = true
        }
        onAudioRouteLabel?(Self.currentRouteLabel(session.currentRoute))
        #endif

        if playerAttached == false {
            engine.attach(playerNode)
            playerAttached = true
        }
        engine.connect(playerNode, to: engine.mainMixerNode, format: downlinkFormat)
        hardwareAECActive = enableVoiceProcessing()
        onHardwareAEC?(hardwareAECActive)
        engine.prepare()
        try engine.start()
        playerNode.play()
        observeRouteChangesIfNeeded()
        if installMic {
            installTap()
        } else {
            captureMicRunning = false
        }
    }

    private func enableVoiceProcessing() -> Bool {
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
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, engine.isRunning else {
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
        lastMicSamplesUptime = ProcessInfo.processInfo.systemUptime
    }

    private func removeTap() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        captureMicRunning = false
    }

    private func stopGraph() {
        playbackGeneration &+= 1
        removeTap()
        if playerAttached {
            playerNode.stop()
        }
        pendingDownlink.removeAll(keepingCapacity: true)
        scheduledDownlinkSamples = 0
        downlinkPrimed = false
        downlinkUnprimedSince = nil
        downlinkPlaying = false
        rememberQueueCount()
        if engine.isRunning {
            engine.stop()
        }
        if playerAttached {
            engine.disconnectNodeOutput(playerNode)
        }
        converter = nil
        converterInputRate = 0
    }

    private func shutdownAudio() {
        uplinkEnabled = false
        captureMicRequested = false
        captureMicRunning = false
        silenceTimer?.setEventHandler {}
        silenceTimer?.cancel()
        silenceTimer = nil
        stopGraph()
        #if os(iOS)
        if sessionConfigured {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            sessionConfigured = false
        }
        #endif
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
        framer.reset()
        captureRing.reset()
        lastFrameSentUptime = 0
        lastMicSamplesUptime = 0
        hardwareAECActive = false
        playbackMuteUntil = 0
        onDownlinkPlaying?(false)
        onHardwareAEC?(false)
        onAudioRouteLabel?(nil)
    }

    private func observeRouteChangesIfNeeded() {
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

    private func ensureSilenceTimer() {
        if silenceTimer != nil {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: audioQueue)
        timer.schedule(
            deadline: .now() + .milliseconds(LiveVoiceClock.frameMilliseconds),
            repeating: .milliseconds(LiveVoiceClock.frameMilliseconds),
            leeway: .milliseconds(1)
        )
        timer.setEventHandler { [weak self] in
            self?.silenceTick()
        }
        timer.resume()
        silenceTimer = timer
    }

    private func silenceTick() {
        guard uplinkEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Release any short (< 320 ms) utterance held in the playback pre-buffer
        // once the max-wait deadline elapses.
        if downlinkPrimed == false && pendingDownlink.isEmpty == false {
            pumpDownlink()
        }
        // Emit an 80 ms zero-PCM frame when the mic tap is not running, OR only
        // on a genuine hardware capture stall (>= 240 ms without mic samples) so
        // normal OS callback jitter never over-drives the server input queue.
        let micStall = max(0, now - lastMicSamplesUptime)
        let sinceLastFrame = max(0, now - lastFrameSentUptime)
        if LiveVoicePlaybackPolicy.shouldEmitUplinkBackstop(
            captureMicRunning: captureMicRunning,
            micStallElapsed: micStall,
            sinceLastFrame: sinceLastFrame
        ) {
            if captureMicRunning {
                framer.reset()
            }
            sendSilenceFrame()
        }
    }

    private func sendSilenceFrame() {
        lastFrameSentUptime = ProcessInfo.processInfo.systemUptime
        socket.sendBinary(LiveVoiceClock.silenceFrame)
    }

    private func drainCapturedRing() {
        guard uplinkEnabled, captureMicRunning else { return }
        let sampleRate = captureRing.drain(into: &captureDrainScratch)
        guard sampleRate > 0, captureDrainScratch.isEmpty == false else { return }
        lastMicSamplesUptime = ProcessInfo.processInfo.systemUptime
        let transmit = transmitMicNow()
        let pcm = resampleToPCM16(captureDrainScratch, sampleRate: sampleRate)
            ?? silenceCovering(captureDrainScratch, sampleRate: sampleRate)
        let frames = framer.push(pcm16LE: pcm, transmitMic: transmit)
        for frame in frames where frame.count == LiveVoiceClock.frameBytes {
            lastFrameSentUptime = ProcessInfo.processInfo.systemUptime
            socket.sendBinary(frame)
        }
        publishLevel(pcm, transmitting: transmit)
    }

    private func transmitMicNow() -> Bool {
        let playing = downlinkPlaying || ProcessInfo.processInfo.systemUptime < playbackMuteUntil
        // Hands-free iOS/CarPlay calls with active hardware VPIO AEC permit natural barge-in.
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
                sampleRate: LiveVoiceClock.inputSampleRate,
                channels: 1,
                interleaved: false
              ) else {
            return nil
        }
        if converter == nil || converterInputRate != sampleRate {
            converter = AVAudioConverter(from: inputFormat, to: outputFormat)
            converterInputRate = sampleRate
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
        let ratio = LiveVoiceClock.inputSampleRate / sampleRate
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

    private func silenceCovering(_ mono: [Float], sampleRate: Double) -> Data {
        guard sampleRate > 0, mono.isEmpty == false else { return Data() }
        let samples = Int((Double(mono.count) * LiveVoiceClock.inputSampleRate / sampleRate).rounded())
        return Data(count: max(0, samples) * 2)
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
        let maxSamples = LiveVoiceClock.maxDownlinkSamples
        let total = pendingDownlink.count + scheduledDownlinkSamples
        guard total > maxSamples else { return }
        if pendingDownlink.count > maxSamples {
            playbackGeneration &+= 1
            playerNode.stop()
            scheduledDownlinkSamples = 0
            pendingDownlink.removeFirst(pendingDownlink.count - maxSamples)
            if engine.isRunning {
                playerNode.play()
            }
            return
        }
        let overflow = total - maxSamples
        if overflow > 0, overflow <= pendingDownlink.count {
            pendingDownlink.removeFirst(overflow)
        }
    }

    private func pumpDownlink() {
        guard engine.isRunning, let downlinkFormat else { return }
        if downlinkPrimed == false && scheduledDownlinkSamples == 0 {
            guard pendingDownlink.isEmpty == false else {
                downlinkUnprimedSince = nil
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if downlinkUnprimedSince == nil {
                downlinkUnprimedSince = now
            }
            let wait = max(0, now - (downlinkUnprimedSince ?? now))
            guard LiveVoicePlaybackPolicy.shouldStartPrebufferedPlayback(
                pendingSamples: pendingDownlink.count,
                scheduledSamples: scheduledDownlinkSamples,
                primed: false,
                unprimedWait: wait
            ) else {
                return
            }
            downlinkPrimed = true
            downlinkUnprimedSince = nil
        }
        let generation = playbackGeneration
        while scheduledDownlinkSamples < LiveVoiceClock.scheduleAheadSamples && pendingDownlink.isEmpty == false {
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

    private static func copyOwnedMono(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, frames <= 48_000, channels > 0 else { return nil }
        var mono = [Float](repeating: 0, count: frames)
        if let source = buffer.floatChannelData {
            if channels == 1 {
                mono.withUnsafeMutableBufferPointer { destination in
                    destination.baseAddress?.update(from: source[0], count: frames)
                }
            } else {
                let scale = 1 / Float(channels)
                for index in 0..<frames {
                    var sum: Float = 0
                    for channel in 0..<channels {
                        sum += source[channel][index]
                    }
                    mono[index] = sum * scale
                }
            }
            return mono
        }
        if let source = buffer.int16ChannelData {
            let scale = Float(1) / 32_768
            if channels == 1 {
                for index in 0..<frames {
                    mono[index] = Float(source[0][index]) * scale
                }
            } else {
                let channelScale = scale / Float(channels)
                for index in 0..<frames {
                    var sum: Float = 0
                    for channel in 0..<channels {
                        sum += Float(source[channel][index])
                    }
                    mono[index] = sum * channelScale
                }
            }
            return mono
        }
        return nil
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
    @Published private(set) var lastDelegateNotice: String?
    @Published private(set) var errorMessage: String?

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

    func refreshTokenPresence() {
        hasStoredToken = ((try? tokenStore.loadToken()) ?? "").isEmpty == false
        if hasStoredToken == false {
            tokenSyncState = .none
        } else if tokenSyncState == .none {
            tokenSyncState = .localOnly
        }
    }

    func saveBearerToken(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            throw LiveVoiceServiceError.message(String(localized: "Enter a bearer token before saving."))
        }
        guard trimmed.utf8.count <= 4096 else {
            throw LiveVoiceServiceError.message(String(localized: "Bearer token is too long."))
        }
        guard trimmed.utf8.allSatisfy({ $0 >= 0x20 && $0 != 0x7f }) else {
            throw LiveVoiceServiceError.message(String(localized: "Bearer token cannot contain control characters."))
        }
        do {
            try tokenStore.saveToken(trimmed)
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

    func saveBearerToken(_ raw: String, matrix: MatrixClientServicing) async throws -> LiveVoiceTokenSyncState {
        try await serializeTokenOp {
            try self.saveBearerToken(raw)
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

    /// Reconcile the app-private Keychain token with the E2EE SSSS envelope in Matrix.
    /// Serialized FIFO with save/clear so wakeups are never dropped and stale pulls
    /// can never clobber a newer local save or clear.
    func syncBearerToken(using matrix: MatrixClientServicing) async {
        _ = try? await serializeTokenOp {
            self.refreshTokenPresence()
            guard let pull = await matrix.liveVoiceTokenPull() else { return }
            switch pull.status {
            case .token:
                if let remoteToken = pull.token, remoteToken.isEmpty == false {
                    if (try? self.tokenStore.saveToken(remoteToken)) != nil {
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
                if let local = (try? self.tokenStore.loadToken()) ?? nil, local.isEmpty == false {
                    let state = (try? await matrix.liveVoiceTokenSave(local)) ?? .localOnly
                    self.hasStoredToken = true
                    self.tokenSyncState = state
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

    func setPushToTalk(_ enabled: Bool, settings: SettingsStoring? = nil) {
        isPushToTalk = enabled
        if enabled {
            isPushToTalkPressed = false
            audio.setPushToTalkPressed(false)
        }
        audio.setPushToTalkMode(enabled)
        settings?.set(enabled, for: LiveVoiceSettings.pushToTalkKey)
    }

    func setPushToTalkPressed(_ pressed: Bool) {
        isPushToTalkPressed = pressed
        audio.setPushToTalkPressed(pressed)
    }

    func toggleMute() {
        setMuted(!isMuted)
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        audio.setMuted(muted)
    }

    func dismissError() {
        errorMessage = nil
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

    func summarizeMessage(
        _ text: String,
        senderName: String? = nil,
        in roomID: String,
        settings: SettingsStoring
    ) async {
        await performSerialized {
            if self.activeMode == .delegation && self.isSessionActive {
                self.errorMessage = String(localized: "End the active Live Voice call before playing a Voice Summary.")
                return
            }
            guard let prompt = SynaraCore.liveVoiceSanitizeForSummary(raw: text, senderName: senderName) else {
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
        let payload: String
        switch kind {
        case .reply:
            guard let formatted = SynaraCore.liveVoiceFormatAgentReply(senderName: senderName, rawReply: text) else {
                return false
            }
            payload = SynaraCore.liveVoiceEncodeInputToolResult(
                kind: formatted.kind,
                detail: formatted.text,
                spoken: formatted.spoken
            )
        case .approval:
            let formatted = SynaraCore.liveVoiceFormatAgentApproval(rawApprovalBody: text)
            payload = SynaraCore.liveVoiceEncodeInputToolResult(
                kind: formatted.kind,
                detail: formatted.text,
                spoken: nil
            )
        }
        return await send(task, text: payload, timeout: LiveVoiceClock.sendTimeout)
    }

    func endSession() {
        requestStop()
        Task { [weak self] in
            guard let self else { return }
            await self.performSerialized {
                await self.teardownUnlocked(
                    sendEnd: true,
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
                sendEnd: true,
                clearPrompt: true,
                releaseSession: true,
                finalState: .disconnected
            )
            self.resetInMemoryState()
            if clearToken {
                try? self.tokenStore.deleteToken()
                self.hasStoredToken = ((try? self.tokenStore.loadToken()) ?? "").isEmpty == false
            }
        }
    }

    // MARK: - Internal Connect / Teardown

    private func connectUnlocked(
        roomID: String,
        mode: LiveVoiceMode,
        captureMic: Bool,
        summaryPrompt: String?,
        settings: SettingsStoring,
        onDelegateTask: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)?
    ) async throws {
        let trimmedRoom = roomID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedRoom.isEmpty == false else {
            throw LiveVoiceServiceError.message(String(localized: "Choose a room before starting Live Voice."))
        }
        let hadSession = isSessionActive || state == .paused
        isSessionActive = true
        if hadSession {
            await teardownUnlocked(sendEnd: true, clearPrompt: true, releaseSession: false, finalState: .disconnected)
            isSessionActive = true
        }

        let ptt = LiveVoiceSettings.isPushToTalk(in: settings)
        let voice = LiveVoiceSettings.voicePreset(in: settings).rawValue

        delegateHandler = onDelegateTask
        isPushToTalk = ptt
        isPushToTalkPressed = false
        isMuted = false
        lastDelegateNotice = nil
        errorMessage = nil
        liveCaption = ""
        micLevel = 0
        audioInterrupted = false
        handshakeFailure = nil
        handshakeTimedOut = false
        readyReceived = false
        intentionalClose = false
        pendingSummaryPrompt = summaryPrompt
        autoCloseAfterReply = summaryPrompt != nil
        activeRoomID = trimmedRoom
        activeMode = mode
        state = .connecting
        RoomVoiceCoordinator.shared.stopPlayback()

        do {
            let rawURL = LiveVoiceSettings.endpointURLString(in: settings)
            let validation = LiveVoiceSettings.validateEndpointURL(rawURL)
            guard validation.valid, validation.normalizedUrl.isEmpty == false, let url = URL(string: validation.normalizedUrl) else {
                let message = validation.errorMessage
                    ?? String(localized: "Enter a Live Voice WebSocket URL.")
                throw LiveVoiceServiceError.message(
                    rawURL.isEmpty
                        ? String(localized: "Enter a Live Voice WebSocket URL.")
                        : message
                )
            }
            let storedToken = (try? tokenStore.loadToken())?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let storedToken, storedToken.contains(where: { $0.isNewline }) {
                throw LiveVoiceServiceError.message(String(localized: "Bearer token cannot contain line breaks."))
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
            var request = URLRequest(url: url)
            if let storedToken, storedToken.isEmpty == false {
                request.setValue("Bearer \(storedToken)", forHTTPHeaderField: "Authorization")
            }
            let task = session.webSocketTask(with: request)
            urlSession = session
            webSocketTask = task
            socket.setTask(task)
            task.resume()
            receiveNext(generation: generation)

            let start = SynaraCore.liveVoiceEncodeSessionStart(mode: mode, voice: voice)
            guard await send(task, text: start, timeout: LiveVoiceClock.sendTimeout) else {
                if let handshakeFailure {
                    throw LiveVoiceServiceError.message(handshakeFailure)
                }
                if let http = task.response as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403 {
                    throw LiveVoiceServiceError.message(String(localized: "Authentication failed. Check your Live Voice bearer token."))
                }
                throw LiveVoiceServiceError.message(String(localized: "Could not connect to Live Voice."))
            }
            try await waitForSessionReady()
            guard sessionGeneration == generation else {
                throw LiveVoiceServiceError.message(handshakeFailure ?? String(localized: "Live Voice disconnected."))
            }

            audio.startUplink(captureMic: false, pushToTalk: ptt)
            if let prompt = pendingSummaryPrompt {
                guard let encoded = SynaraCore.liveVoiceEncodeInputUserText(text: prompt) else {
                    throw LiveVoiceServiceError.message(String(localized: "Nothing to summarize in this message."))
                }
                pendingSummaryPrompt = nil
                guard await send(task, text: encoded, timeout: LiveVoiceClock.sendTimeout) else {
                    throw LiveVoiceServiceError.message(String(localized: "Could not connect to Live Voice."))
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
            let message = (error as? LocalizedError)?.errorDescription ?? String(localized: "Could not connect to Live Voice.")
            errorMessage = message
            await teardownUnlocked(
                sendEnd: readyReceived,
                clearPrompt: true,
                releaseSession: true,
                finalState: .error(message)
            )
            throw error
        }
    }

    private func teardownUnlocked(
        sendEnd: Bool,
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
        let shouldEnd = sendEnd && readyReceived && task != nil
        readyReceived = false
        intentionalClose = true
        sessionGeneration &+= 1
        webSocketTask = nil
        urlSession = nil
        socket.setTask(nil)
        delegateHandler = nil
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
        if shouldEnd, let task {
            let end = SynaraCore.liveVoiceEncodeSessionEnd()
            _ = await send(task, text: end, timeout: LiveVoiceClock.endSendTimeout)
        }
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        activeRoomID = nil
        activeMode = nil
        audioInterrupted = false
        deduplicator.clear()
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
            handshakeFailure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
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
        case .data(let data):
            guard readyReceived else { return }
            lastDownlinkAudioUptime = ProcessInfo.processInfo.systemUptime
            audio.enqueueDownlink(data)
        case .string(let text):
            handleServerText(text, generation: generation)
        @unknown default:
            break
        }
    }

    private func handleServerText(_ text: String, generation: UInt64) {
        guard let event = SynaraCore.liveVoiceDecodeServerEvent(rawJson: text) else { return }
        switch event {
        case .sessionReady:
            readyReceived = true
            handshakeFailure = nil
            let waiter = readyWaiter
            readyWaiter = nil
            waiter?.resume()
        case .replyStarted:
            liveCaption = ""
        case .replyText(let delta):
            if delta.isEmpty == false {
                liveCaption = String((liveCaption + delta).suffix(240))
            }
        case .replyDone(let reason, let finalText):
            if let finalText, finalText.isEmpty == false {
                liveCaption = String(finalText.suffix(240))
            }
            if reason == "yield", LiveVoicePlaybackPolicy.shouldFlushPlaybackOnYield(
                pttMode: isPushToTalk,
                pttPressed: isPushToTalkPressed
            ) {
                audio.flushDownlink()
                isDownlinkPlaying = false
            }
            if autoCloseAfterReply {
                armSummaryDrain(generation: generation)
            }
        case .yield:
            if LiveVoicePlaybackPolicy.shouldFlushPlaybackOnYield(
                pttMode: isPushToTalk,
                pttPressed: isPushToTalkPressed
            ) {
                audio.flushDownlink()
                isDownlinkPlaying = false
            }
        case .toolCall(let name, let callId, let argumentsJson):
            guard activeMode == .delegation, let roomID = activeRoomID else { return }
            handleDelegateCall(roomID: roomID, name: name, callId: callId, argumentsJson: argumentsJson)
        case .error(let message):
            errorMessage = message
            if readyReceived == false {
                failReadyWaiter(LiveVoiceServiceError.message(message))
            } else {
                Task { [weak self] in
                    await self?.failConnectedSession(generation: generation, message: message)
                }
            }
        case .stats, .unknown:
            break
        }
    }

    private func handleSocketClosed(generation: UInt64, task: URLSessionWebSocketTask) {
        let closeReasonText = task.closeReason
            .flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyCloseReason = (closeReasonText?.isEmpty == false) ? closeReasonText : nil

        if readyReceived == false {
            let authError: String?
            if let http = task.response as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403 {
                authError = String(localized: "Authentication failed. Check your Live Voice bearer token.")
            } else {
                authError = nil
            }
            let message = handshakeFailure
                ?? nonEmptyCloseReason
                ?? authError
                ?? String(localized: "Could not connect to Live Voice.")
            handshakeFailure = message
            failReadyWaiter(LiveVoiceServiceError.message(message))
            return
        }
        let message = nonEmptyCloseReason ?? String(localized: "Live Voice disconnected.")
        errorMessage = message
        Task { [weak self] in
            await self?.failConnectedSession(generation: generation, message: message)
        }
    }

    private func handleDelegateCall(roomID: String, name: String, callId: String?, argumentsJson: String) {
        let decision = SynaraCore.liveVoiceEvaluateDelegateCall(
            roomId: roomID,
            name: name,
            callId: callId,
            argumentsJson: argumentsJson
        )
        let now = monotonicMilliseconds()
        let call: LiveVoiceDelegateCall
        switch decision {
        case .sendTask(let targetRoom, let text, let resolvedCallID):
            guard deduplicator.accept(nowMonoMs: now, roomID: targetRoom, kind: .task, text: text) else { return }
            call = LiveVoiceDelegateCall(roomID: targetRoom, kind: .task, body: text, callID: resolvedCallID)
        case .steerTask(let targetRoom, let text, let resolvedCallID):
            guard deduplicator.accept(nowMonoMs: now, roomID: targetRoom, kind: .interrupt, text: text) else { return }
            call = LiveVoiceDelegateCall(roomID: targetRoom, kind: .interrupt, body: text, callID: resolvedCallID)
        case .cancelTurn(let targetRoom, let resolvedCallID):
            guard deduplicator.accept(nowMonoMs: now, roomID: targetRoom, kind: .cancel, text: "") else { return }
            call = LiveVoiceDelegateCall(roomID: targetRoom, kind: .cancel, body: "", callID: resolvedCallID)
        case .blockedCommand:
            lastDelegateNotice = String(localized: "Blocked unsafe voice command.")
            if let task = webSocketTask {
                let payload = SynaraCore.liveVoiceEncodeInputToolResult(
                    kind: .resultFailed,
                    detail: "Slash and bang commands cannot be sent by voice delegation.",
                    spoken: "I can't run chat commands by voice. Please confirm or type that command on screen."
                )
                task.send(.string(payload)) { _ in }
            }
            return
        case .ignored:
            return
        }

        guard let handler = delegateHandler else { return }
        let generation = sessionGeneration
        Task { @MainActor [weak self] in
            let result = await handler(call)
            guard let self, self.sessionGeneration == generation else { return }
            if result.accepted {
                self.lastDelegateNotice = result.summary
            } else {
                self.errorMessage = result.summary
                if let task = self.webSocketTask {
                    let payload = SynaraCore.liveVoiceEncodeInputToolResult(
                        kind: .resultFailed,
                        detail: result.summary,
                        spoken: result.summary
                    )
                    task.send(.string(payload)) { _ in }
                }
            }
        }
    }

    private func failConnectedSession(generation: UInt64, message: String) async {
        await performSerialized {
            guard self.sessionGeneration == generation else { return }
            self.errorMessage = message
            await self.teardownUnlocked(
                sendEnd: false,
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
                            sendEnd: true,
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
