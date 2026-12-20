import AVFoundation
import CoreGraphics
import Foundation
import SynaraCore

struct RecordedVoiceClip: Equatable {
    let data: Data
    let mimeType: String
    let filename: String
    let durationMilliseconds: UInt64
    let waveform: [Float]
}

struct RoomVoiceAgent: Identifiable, Equatable {
    let userID: String
    let displayName: String

    var id: String { userID }
}

/// Pure voice-message helpers shared by iOS UI and unit tests.
enum VoiceMessageLogic {
    static let outboundWaveformBars = 64
    static let minimumDurationMilliseconds: UInt64 = 250
    static let maximumDurationSeconds: TimeInterval = 600

    static let fallbackVoiceWaveform: [CGFloat] = [
        0.22, 0.36, 0.54, 0.42, 0.68, 0.82, 0.61, 0.45, 0.74, 0.58, 0.33, 0.48,
        0.79, 0.66, 0.41, 0.52, 0.86, 0.62, 0.39, 0.47, 0.72, 0.55, 0.34, 0.63,
        0.77, 0.51, 0.29, 0.44, 0.69, 0.57, 0.38, 0.64, 0.49, 0.31, 0.56, 0.71,
    ]

    /// Downsample recorded amplitude samples (`0...1`) into `bars` normalized
    /// MSC1767 waveform peaks (`0.0...1.0`).
    static func extractWaveformPeaks(from samples: [Float], bars: Int = outboundWaveformBars) -> [Float] {
        let count = max(1, min(256, bars))
        guard samples.isEmpty == false else { return [] }

        var rawPeaks = Array(repeating: Float(0), count: count)
        let blockSize = Double(samples.count) / Double(count)
        var maxPeak: Float = 0

        for index in 0..<count {
            let start = Int(floor(Double(index) * blockSize))
            let end = max(start + 1, min(samples.count, Int(floor(Double(index + 1) * blockSize))))
            var peak: Float = 0
            for cursor in start..<end {
                let value = samples[cursor]
                guard value.isFinite else { continue }
                let absValue = abs(value)
                if absValue > peak {
                    peak = absValue
                }
            }
            rawPeaks[index] = peak
            if peak > maxPeak {
                maxPeak = peak
            }
        }

        guard maxPeak > 0 else { return rawPeaks }
        let scale: Float = maxPeak < 0.85 ? (0.85 / maxPeak) : (1.0 / maxPeak)
        return rawPeaks.map { peak in
            let scaled = min(1.0, max(0.0, peak * scale))
            return (scaled * 1000).rounded() / 1000
        }
    }

    /// Resample MSC1767 `0...1024` integer waveform samples into `targetBars`
    /// normalized `0...1` values for SwiftUI waveform rendering.
    static func normalizeWaveformForDisplay(_ waveform: [UInt16]?, targetBars: Int = 36) -> [CGFloat] {
        guard let waveform, waveform.isEmpty == false else { return [] }
        let bars = max(1, min(128, targetBars))
        var result = Array(repeating: CGFloat(0), count: bars)
        let step = Double(waveform.count) / Double(bars)

        for index in 0..<bars {
            let start = Int(floor(Double(index) * step))
            let end = max(start + 1, min(waveform.count, Int(floor(Double(index + 1) * step))))
            var peak: UInt16 = 0
            for cursor in start..<end {
                if waveform[cursor] > peak {
                    peak = waveform[cursor]
                }
            }
            result[index] = min(1.0, max(0.0, CGFloat(peak) / 1024.0))
        }
        return result
    }

    static func formatDuration(milliseconds: UInt64?) -> String {
        guard let milliseconds else { return "0:00" }
        let totalSeconds = Int(milliseconds / 1000)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Return configured agent user IDs currently joined to the room (excluding self).
    static func roomAgentUserIDs(
        roomMemberIDs: [String],
        agentUserIDs: [String],
        currentUserID: String
    ) -> [String] {
        guard roomMemberIDs.isEmpty == false, agentUserIDs.isEmpty == false else { return [] }
        let memberSet = Set(roomMemberIDs)
        var seen = Set<String>()
        var result: [String] = []
        for rawAgent in agentUserIDs {
            let trimmed = rawAgent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty == false,
                  trimmed != currentUserID,
                  seen.insert(trimmed).inserted,
                  memberSet.contains(trimmed) else {
                continue
            }
            result.append(trimmed)
        }
        return result
    }

    /// In group rooms, attach `m.mentions` for the active configured agent so
    /// mention-gated agents process voice notes in one turn. DMs need no mention.
    static func resolveMentionUserIDs(
        isDirect: Bool,
        roomMemberIDs: [String],
        agentUserIDs: [String],
        currentUserID: String,
        selectedAgentID: String?
    ) -> [String] {
        guard isDirect == false else { return [] }
        let roomAgents = roomAgentUserIDs(
            roomMemberIDs: roomMemberIDs,
            agentUserIDs: agentUserIDs,
            currentUserID: currentUserID
        )
        guard roomAgents.isEmpty == false else { return [] }
        if let selectedAgentID, roomAgents.contains(selectedAgentID) {
            return [selectedAgentID]
        }
        return [roomAgents[0]]
    }

    /// Convert `AVAudioRecorder` average decibel power (`-160...0 dB`) to linear `0...1`.
    static func normalizedMeterLevel(decibels: Float) -> Float {
        guard decibels.isFinite else { return 0 }
        let minDb: Float = -55.0
        if decibels <= minDb { return 0.04 }
        if decibels >= 0 { return 1.0 }
        let linear = (decibels - minDb) / abs(minDb)
        return min(1.0, max(0.04, linear * linear))
    }
}

/// Bridges Matrix Ogg/Opus (and WebM/Opus) voice containers with Apple CAF/Opus
/// for native AVFoundation playback and recording on iOS.
enum VoiceAudioContainerSupport {
    private static let oggMagic = Data("OggS".utf8)
    private static let cafMagic = Data("caff".utf8)
    private static let webmMagic = Data([0x1A, 0x45, 0xDF, 0xA3])

    static func isOggContainer(_ data: Data) -> Bool {
        data.count >= 4 && data.prefix(4) == oggMagic
    }

    static func isCafContainer(_ data: Data) -> Bool {
        data.count >= 8 && data.prefix(4) == cafMagic
    }

    static func isWebmContainer(_ data: Data) -> Bool {
        data.count >= 4 && data.prefix(4) == webmMagic
    }

    /// Prepare downloaded Matrix audio bytes for `AVAudioPlayer`: remuxes
    /// Ogg/Opus and WebM/Opus into CAF/Opus losslessly, leaving `.m4a` / `.mp3`
    /// / `.wav` untouched.
    static func prepareForPlayback(data: Data, mimeType: String?) -> Data {
        let lowerMime = mimeType?.lowercased() ?? ""
        if isOggContainer(data)
            || isWebmContainer(data)
            || lowerMime.contains("ogg")
            || lowerMime.contains("opus")
            || lowerMime.contains("webm")
        {
            if let caf = remuxOggOpusToCaf(ogg: data) {
                return caf
            }
        }
        return data
    }

    /// Prepare a recorded iOS audio file for Matrix upload: remuxes CAF/Opus
    /// into standard RFC 7845 `audio/ogg` (`voice-message.ogg`), or keeps `.m4a`
    /// (`audio/mp4`) when recorded in AAC fallback mode. Returns `nil` when a
    /// CAF recording fails remuxing so raw `caff` bytes are never mislabeled as
    /// `audio/ogg`.
    static func prepareForUpload(
        data: Data,
        fallbackMimeType: String,
        fallbackFilename: String
    ) -> (data: Data, mimeType: String, filename: String)? {
        if isCafContainer(data) {
            guard let ogg = remuxCafOpusToOgg(caf: data) else {
                return nil
            }
            return (ogg, "audio/ogg", "voice-message.ogg")
        }
        return (data, fallbackMimeType, fallbackFilename)
    }
}

/// Abstraction over `AVAudioSession` teardown so voice memo recording,
/// Live Voice, and audio playback can cleanly release Bluetooth HFP SCO
/// ("vehicle call") links and be unit-tested deterministically.
protocol SynaraAudioSessionControlling: AnyObject, Sendable {
    func setCategoryAmbient() throws
    func deactivateNotifyingOthers() throws
}

final class SystemSynaraAudioSessionController: SynaraAudioSessionControlling, @unchecked Sendable {
    func setCategoryAmbient() throws {
        #if os(iOS)
        try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [])
        #endif
    }

    func deactivateNotifyingOthers() throws {
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }
}

/// Coordinates exclusive `AVAudioSession` activation/deactivation across
/// voice memo recording, Live Voice calls, and voice message playback.
///
/// On iOS with Bluetooth HFP vehicle head units, merely stopping `AVAudioRecorder`
/// or `AVAudioEngine` while leaving `.playAndRecord` + `.allowBluetooth` active
/// (or failing `setActive(false)` once with `isBusy`) leaves the car dashboard
/// stuck in an active "call" state. Releasing resets the category to `.ambient`
/// (dropping HFP SCO) and deactivates with `.notifyOthersOnDeactivation`,
/// retrying briefly if CoreAudio is still finishing teardown.
final class SynaraAudioSessionLifecycle: @unchecked Sendable {
    static let shared = SynaraAudioSessionLifecycle()

    private let lock = NSLock()
    private let controller: SynaraAudioSessionControlling
    private let retryQueue: DispatchQueue
    private let retryDelays: [TimeInterval]
    private var generation: UInt64 = 0

    init(
        controller: SynaraAudioSessionControlling = SystemSynaraAudioSessionController(),
        retryQueue: DispatchQueue = DispatchQueue(label: "com.whylandcreative.synara.audio-session-lifecycle"),
        retryDelays: [TimeInterval] = [0.12, 0.25, 0.5]
    ) {
        self.controller = controller
        self.retryQueue = retryQueue
        self.retryDelays = retryDelays
    }

    @discardableResult
    func beginExclusiveUse() -> UInt64 {
        lock.lock()
        generation &+= 1
        let current = generation
        lock.unlock()
        return current
    }

    func currentGeneration() -> UInt64 {
        lock.lock()
        let current = generation
        lock.unlock()
        return current
    }

    /// Releases a `.playAndRecord` / Bluetooth HFP voice-input audio session so
    /// iOS tears down the vehicle hands-free "call" state and resumes other audio.
    func releaseVoiceInputSession(
        expectedGeneration: UInt64? = nil,
        shouldKeepActive: @escaping @Sendable () -> Bool = { false }
    ) {
        let token = resolveReleaseGeneration(expectedGeneration: expectedGeneration)
        guard let token else { return }
        attemptRelease(
            resetCategoryToAmbient: true,
            expectedGeneration: token,
            retryIndex: 0,
            shouldKeepActive: shouldKeepActive
        )
    }

    /// Releases a `.playback` audio session so car/media audio resumes cleanly.
    func releasePlaybackSession(
        expectedGeneration: UInt64? = nil,
        shouldKeepActive: @escaping @Sendable () -> Bool = { false }
    ) {
        let token = resolveReleaseGeneration(expectedGeneration: expectedGeneration)
        guard let token else { return }
        attemptRelease(
            resetCategoryToAmbient: false,
            expectedGeneration: token,
            retryIndex: 0,
            shouldKeepActive: shouldKeepActive
        )
    }

    private func resolveReleaseGeneration(expectedGeneration: UInt64?) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        if let expectedGeneration, expectedGeneration != generation {
            return nil
        }
        return generation
    }

    private func isStillCurrent(_ expectedGeneration: UInt64) -> Bool {
        lock.lock()
        let matches = generation == expectedGeneration
        lock.unlock()
        return matches
    }

    private func attemptRelease(
        resetCategoryToAmbient: Bool,
        expectedGeneration: UInt64,
        retryIndex: Int,
        shouldKeepActive: @escaping @Sendable () -> Bool
    ) {
        guard isStillCurrent(expectedGeneration), shouldKeepActive() == false else {
            return
        }
        if resetCategoryToAmbient {
            try? controller.setCategoryAmbient()
        }
        do {
            try controller.deactivateNotifyingOthers()
        } catch {
            guard retryIndex < retryDelays.count else { return }
            let delay = retryDelays[retryIndex]
            retryQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.attemptRelease(
                    resetCategoryToAmbient: resetCategoryToAmbient,
                    expectedGeneration: expectedGeneration,
                    retryIndex: retryIndex + 1,
                    shouldKeepActive: shouldKeepActive
                )
            }
        }
    }
}

/// Shared coordinator for timeline audio playback and per-room hands-free
/// auto-play queues across `RoomTimelineView`.
@MainActor
final class RoomVoiceCoordinator: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = RoomVoiceCoordinator()

    static let playbackSpeeds: [Float] = [1.0, 1.25, 1.5]

    @Published var selectedAgentByRoom: [String: String] = [:]
    @Published private(set) var activeHandleID: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var playbackSpeedIndex = 0
    @Published private(set) var failedHandleIDs: Set<String> = []
    @Published private(set) var loadingHandleIDs: Set<String> = []

    var playbackRate: Float {
        Self.playbackSpeeds[playbackSpeedIndex]
    }

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?
    private var cachedPlayableData: [String: Data] = [:]
    private var activeRoomID: String?
    private var audioSessionGeneration: UInt64?

    override private init() {
        super.init()
    }

    func cyclePlaybackRate() {
        playbackSpeedIndex = (playbackSpeedIndex + 1) % Self.playbackSpeeds.count
        if let player {
            player.enableRate = true
            player.rate = playbackRate
        }
    }

    func togglePlay(
        roomID: String,
        handleID: String,
        mimeType: String?,
        loadData: @escaping () async -> Data?
    ) {
        if LiveVoiceService.shared.isSessionActive {
            stopPlayback()
            return
        }
        if activeHandleID == handleID, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                stopProgressTimer()
                releasePlaybackAudioSessionIfNeeded()
            } else {
                configurePlaybackAudioSession()
                player.enableRate = true
                player.rate = playbackRate
                if player.play() {
                    isPlaying = true
                    startProgressTimer()
                }
            }
            return
        }

        Task {
            await startPlayback(roomID: roomID, handleID: handleID, mimeType: mimeType, loadData: loadData)
        }
    }

    func seek(handleID: String, fraction: Double) {
        guard activeHandleID == handleID, let player, player.duration > 0 else { return }
        let clamped = min(1.0, max(0.0, fraction))
        let target = clamped * player.duration
        player.currentTime = target
        currentTime = target
    }

    func stopPlayback(deactivateSession: Bool = true) {
        stopProgressTimer()
        player?.stop()
        player = nil
        activeHandleID = nil
        activeRoomID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        if deactivateSession {
            releasePlaybackAudioSessionIfNeeded()
        } else {
            audioSessionGeneration = nil
        }
    }

    private func startPlayback(
        roomID: String,
        handleID: String,
        mimeType: String?,
        loadData: @escaping () async -> Data?
    ) async {
        guard LiveVoiceService.shared.isSessionActive == false else {
            stopPlayback()
            return
        }
        stopPlayback(deactivateSession: false)
        failedHandleIDs.remove(handleID)
        loadingHandleIDs.insert(handleID)
        defer { loadingHandleIDs.remove(handleID) }

        let playableData: Data?
        if let cached = cachedPlayableData[handleID] {
            playableData = cached
        } else if let raw = await loadData() {
            let prepared = VoiceAudioContainerSupport.prepareForPlayback(data: raw, mimeType: mimeType)
            if cachedPlayableData.count > 24 {
                cachedPlayableData.removeAll()
            }
            cachedPlayableData[handleID] = prepared
            playableData = prepared
        } else {
            playableData = nil
        }

        guard let playableData else {
            failedHandleIDs.insert(handleID)
            return
        }

        configurePlaybackAudioSession()
        do {
            let audioPlayer = try AVAudioPlayer(data: playableData)
            audioPlayer.delegate = self
            audioPlayer.enableRate = true
            audioPlayer.rate = playbackRate
            audioPlayer.prepareToPlay()
            player = audioPlayer
            activeHandleID = handleID
            activeRoomID = roomID
            duration = audioPlayer.duration
            currentTime = 0
            if audioPlayer.play() {
                isPlaying = true
                startProgressTimer()
            } else {
                failedHandleIDs.insert(handleID)
                stopPlayback()
            }
        } catch {
            failedHandleIDs.insert(handleID)
            stopPlayback()
        }
    }

    private func configurePlaybackAudioSession() {
        guard LiveVoiceService.shared.isSessionActive == false else { return }
        audioSessionGeneration = SynaraAudioSessionLifecycle.shared.beginExclusiveUse()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true, options: [])
        #endif
    }

    private func releasePlaybackAudioSessionIfNeeded() {
        guard let generation = audioSessionGeneration else { return }
        audioSessionGeneration = nil
        guard LiveVoiceService.shared.isSessionActive == false,
              VoiceMessageRecorder.isAnyRecorderActive == false else {
            return
        }
        SynaraAudioSessionLifecycle.shared.releasePlaybackSession(expectedGeneration: generation)
    }

    private func startProgressTimer() {
        stopProgressTimer()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
                self.duration = player.duration
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stopProgressTimer()
            self.isPlaying = false
            self.currentTime = 0
            self.activeHandleID = nil
            self.activeRoomID = nil
            self.player = nil
            self.releasePlaybackAudioSessionIfNeeded()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            if let handleID = self.activeHandleID {
                self.failedHandleIDs.insert(handleID)
            }
            self.stopPlayback()
        }
    }
}

/// Microphone recorder producing MSC3245 voice messages (Ogg/Opus via CAF
/// remux, with automatic AAC `.m4a` fallback).
@MainActor
final class VoiceMessageRecorder: NSObject, ObservableObject {
    enum RecordingError: LocalizedError {
        case permissionDenied
        case unavailable
        case tooShort
        case failed

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return String(localized: "Microphone access is off. Enable Microphone for Synara in Settings to send voice messages.")
            case .unavailable:
                return String(localized: "Microphone recording is unavailable on this device.")
            case .tooShort:
                return String(localized: "Voice message is too short.")
            case .failed:
                return String(localized: "Voice message could not be recorded. Try again.")
            }
        }
    }

    private static var activeRecorderCount = 0
    static var isAnyRecorderActive: Bool { activeRecorderCount > 0 }

    @Published private(set) var isRecording = false
    @Published private(set) var elapsedMilliseconds: UInt64 = 0
    @Published private(set) var liveLevels: [Float] = []

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var fallbackMimeType = "audio/mp4"
    private var fallbackFilename = "voice-message.m4a"
    private var startedAt: Date?
    private var meterTimer: Timer?
    private var allLevels: [Float] = []
    private var audioSessionGeneration: UInt64?

    deinit {
        meterTimer?.invalidate()
        recorder?.stop()
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        if let generation = audioSessionGeneration {
            SynaraAudioSessionLifecycle.shared.releaseVoiceInputSession(expectedGeneration: generation)
        }
    }

    func start() async throws {
        guard isRecording == false else { return }
        guard LiveVoiceService.shared.isSessionActive == false else {
            throw RecordingError.unavailable
        }

        // Stop any active timeline audio playback before configuring the mic
        // session (without deactivating, since we activate immediately below).
        RoomVoiceCoordinator.shared.stopPlayback(deactivateSession: false)

        #if os(iOS)
        let granted = await requestMicrophonePermission()
        guard granted else {
            throw RecordingError.permissionDenied
        }
        let sessionGen = SynaraAudioSessionLifecycle.shared.beginExclusiveUse()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetooth]
            )
            try session.setActive(true, options: [])
            audioSessionGeneration = sessionGen
        } catch {
            SynaraAudioSessionLifecycle.shared.releaseVoiceInputSession(expectedGeneration: sessionGen)
            throw RecordingError.unavailable
        }
        #endif

        let tempDir = FileManager.default.temporaryDirectory
        let cafURL = tempDir.appendingPathComponent("synara-voice-\(UUID().uuidString).caf")
        let opusSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatOpus),
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48_000,
        ]

        var activeRecorder: AVAudioRecorder?
        if let opusRecorder = try? AVAudioRecorder(url: cafURL, settings: opusSettings),
           opusRecorder.prepareToRecord() {
            activeRecorder = opusRecorder
            recordingURL = cafURL
            fallbackMimeType = "audio/ogg"
            fallbackFilename = "voice-message.ogg"
        } else {
            let m4aURL = tempDir.appendingPathComponent("synara-voice-\(UUID().uuidString).m4a")
            let aacSettings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            if let aacRecorder = try? AVAudioRecorder(url: m4aURL, settings: aacSettings),
               aacRecorder.prepareToRecord() {
                activeRecorder = aacRecorder
                recordingURL = m4aURL
                fallbackMimeType = "audio/mp4"
                fallbackFilename = "voice-message.m4a"
            }
        }

        guard let activeRecorder else {
            releaseAudioSessionIfNeeded()
            throw RecordingError.unavailable
        }
        activeRecorder.isMeteringEnabled = true
        guard activeRecorder.record(forDuration: VoiceMessageLogic.maximumDurationSeconds) else {
            cleanupTempFile()
            releaseAudioSessionIfNeeded()
            throw RecordingError.failed
        }

        recorder = activeRecorder
        startedAt = Date()
        elapsedMilliseconds = 0
        liveLevels = []
        allLevels = []
        isRecording = true
        Self.activeRecorderCount += 1

        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let recorder = self.recorder, recorder.isRecording else { return }
                recorder.updateMeters()
                let power = recorder.averagePower(forChannel: 0)
                let level = VoiceMessageLogic.normalizedMeterLevel(decibels: power)
                self.allLevels.append(level)
                if self.liveLevels.count >= 24 {
                    self.liveLevels.removeFirst(self.liveLevels.count - 23)
                }
                self.liveLevels.append(level)
                if let startedAt = self.startedAt {
                    self.elapsedMilliseconds = UInt64(max(0, Date().timeIntervalSince(startedAt) * 1000))
                }
            }
        }
    }

    func cancel() {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        cleanupTempFile()
        if isRecording {
            Self.activeRecorderCount = max(0, Self.activeRecorderCount - 1)
        }
        isRecording = false
        elapsedMilliseconds = 0
        liveLevels = []
        allLevels = []
        startedAt = nil
        releaseAudioSessionIfNeeded()
    }

    func stopAndFinalize() throws -> RecordedVoiceClip {
        meterTimer?.invalidate()
        meterTimer = nil

        let elapsedFromWall = startedAt.map { UInt64(max(0, Date().timeIntervalSince($0) * 1000)) } ?? elapsedMilliseconds
        let recorderDurationMs = recorder.map { UInt64(max(0, $0.currentTime * 1000)) } ?? 0
        recorder?.stop()
        recorder = nil

        let capturedLevels = allLevels
        let fileURL = recordingURL
        let mimeFallback = fallbackMimeType
        let nameFallback = fallbackFilename

        if isRecording {
            Self.activeRecorderCount = max(0, Self.activeRecorderCount - 1)
        }
        isRecording = false
        elapsedMilliseconds = 0
        liveLevels = []
        allLevels = []
        startedAt = nil

        defer {
            cleanupTempFile()
            releaseAudioSessionIfNeeded()
        }

        let finalDurationMs = max(elapsedFromWall, recorderDurationMs)
        guard finalDurationMs >= VoiceMessageLogic.minimumDurationMilliseconds,
              let fileURL,
              let rawData = try? Data(contentsOf: fileURL),
              rawData.isEmpty == false else {
            throw RecordingError.tooShort
        }

        guard let prepared = VoiceAudioContainerSupport.prepareForUpload(
            data: rawData,
            fallbackMimeType: mimeFallback,
            fallbackFilename: nameFallback
        ) else {
            throw RecordingError.failed
        }
        let waveform = VoiceMessageLogic.extractWaveformPeaks(
            from: capturedLevels.isEmpty ? [0.15, 0.25, 0.2] : capturedLevels
        )

        return RecordedVoiceClip(
            data: prepared.data,
            mimeType: prepared.mimeType,
            filename: prepared.filename,
            durationMilliseconds: finalDurationMs,
            waveform: waveform
        )
    }

    private func cleanupTempFile() {
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
    }

    private func releaseAudioSessionIfNeeded() {
        guard let generation = audioSessionGeneration else { return }
        audioSessionGeneration = nil
        guard LiveVoiceService.shared.isSessionActive == false,
              Self.isAnyRecorderActive == false else {
            return
        }
        SynaraAudioSessionLifecycle.shared.releaseVoiceInputSession(expectedGeneration: generation)
    }

    #if os(iOS)
    private func requestMicrophonePermission() async -> Bool {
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
    }
    #endif
}
