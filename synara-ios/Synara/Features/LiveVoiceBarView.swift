import SwiftUI
import SynaraCore

private let liveVoiceCyan = Color(red: 0.13, green: 0.83, blue: 0.93)
private let liveVoiceIndigo = Color(red: 0.51, green: 0.55, blue: 0.97)
private let liveVoiceTeal = Color(red: 0.18, green: 0.83, blue: 0.75)

/// Compact waveform button embedded in `TimelineHeader` when Live Voice is configured.
/// Keeps idle rooms completely clear of any persistent top/bottom voice bar.
struct LiveVoiceHeaderButton: View {
    let roomID: String
    let onDelegateTask: @MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult

    @Environment(\.appEnvironment) private var environment
    @ObservedObject private var service = LiveVoiceService.shared
    @State private var settingsVersion = 0

    private var isConfigured: Bool {
        _ = settingsVersion
        return LiveVoiceSettings.isConfigured(in: environment.settings)
    }

    private var isActiveHere: Bool {
        service.activeRoomID == roomID && service.state != .disconnected
    }

    private var isActiveElsewhere: Bool {
        service.state != .disconnected && (
            service.isStandaloneSession
                || (service.activeRoomID != nil && service.activeRoomID != roomID)
        )
    }

    var body: some View {
        Group {
            if isConfigured || isActiveHere || isActiveElsewhere {
                Button {
                    SynaraHaptics.trigger(.lightImpact)
                    if isActiveHere {
                        service.endSession()
                    } else {
                        Task {
                            await service.connect(
                                roomID: roomID,
                                mode: .delegation,
                                settings: environment.settings,
                                onDelegateTask: onDelegateTask
                            )
                        }
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "waveform")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(
                                isActiveHere
                                    ? liveVoiceCyan
                                    : (isActiveElsewhere ? SynaraColor.warningText : SynaraColor.primaryText)
                            )
                            .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                            .contentShape(Rectangle())

                        if isActiveHere || isActiveElsewhere {
                            Circle()
                                .fill(isActiveHere ? liveVoiceCyan : SynaraColor.warningText)
                                .frame(width: 7, height: 7)
                                .offset(x: -9, y: 10)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isActiveHere
                        ? String(localized: "End Live Voice")
                        : (isActiveElsewhere
                            ? String(localized: "Move Live Voice here")
                            : String(localized: "Start Live Voice"))
                )
                .accessibilityIdentifier("LiveVoiceHeaderButton")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsVersion &+= 1
        }
    }
}

/// Active-only futuristic floating HUD for Live Voice (AmphionLive `/ws/amphionlive`).
///
/// Renders NOTHING when idle so unengaged rooms stay clean. Surfaces automatically
/// when connecting, live, reading a Voice Summary, active in another room, or on error.
struct LiveVoiceBarView: View {
    let roomID: String
    let onDelegateTask: @MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult

    @Environment(\.appEnvironment) private var environment
    @ObservedObject private var service = LiveVoiceService.shared
    @State private var settingsVersion = 0
    @State private var isHoldingPushToTalk = false

    private var isConfigured: Bool {
        _ = settingsVersion
        return LiveVoiceSettings.isConfigured(in: environment.settings)
    }

    private var autoSpeakReplies: Bool {
        _ = settingsVersion
        return LiveVoiceSettings.autoSpeakAgentReplies(in: environment.settings)
    }

    private var replyDetailLabel: String {
        _ = settingsVersion
        switch LiveVoiceSettings.roomReplyDetail(in: environment.settings) {
        case .brief: return String(localized: "Brief")
        case .balanced: return String(localized: "Balanced")
        case .detailed: return String(localized: "Detailed")
        }
    }

    private var isActiveInThisRoom: Bool {
        service.activeRoomID == roomID && service.state != .disconnected
    }

    private var isActiveInAnotherRoom: Bool {
        service.state != .disconnected && (
            service.isStandaloneSession
                || (service.activeRoomID != nil && service.activeRoomID != roomID)
        )
    }

    private var hasVisibleError: Bool {
        if case .error = service.state {
            return (service.errorMessage ?? "").isEmpty == false
        }
        return false
    }

    private var accentColor: Color {
        if hasVisibleError { return SynaraColor.critical }
        if isActiveInAnotherRoom { return SynaraColor.warningText }
        if service.activeMode == .qa { return liveVoiceTeal }
        if service.isDownlinkPlaying { return liveVoiceIndigo }
        if service.isPushToTalk == false && service.isMuted { return SynaraColor.secondaryText }
        return liveVoiceCyan
    }

    var body: some View {
        Group {
            if isActiveInThisRoom || isActiveInAnotherRoom || hasVisibleError {
                VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                    if isActiveInThisRoom {
                        activeSessionContent
                    } else if isActiveInAnotherRoom {
                        activeElsewhereBanner
                    } else if hasVisibleError {
                        errorBanner
                    }
                }
                .padding(.horizontal, SynaraSpacing.medium)
                .padding(.vertical, SynaraSpacing.small + 2)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: accentColor.opacity(0.18), radius: 14, y: 4)
                .padding(.horizontal, SynaraSpacing.medium)
                .padding(.bottom, SynaraSpacing.xSmall)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("LiveVoiceBar")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsVersion &+= 1
        }
        .onDisappear {
            if isHoldingPushToTalk {
                isHoldingPushToTalk = false
                service.setPushToTalkPressed(false)
            }
        }
        .task {
            await hydrateSyncedConfigAndToken()
            for await family in environment.matrix.liveVoiceAccountDataUpdates() {
                if family == "live_voice_settings" {
                    if let synced = await environment.matrix.liveVoiceSettingsSnapshot() {
                        LiveVoiceSettings.applySyncedSettings(synced, to: environment.settings)
                        settingsVersion &+= 1
                    }
                } else if family == "live_voice_token" {
                    await service.syncBearerToken(using: environment.matrix, boundOrigin: configuredOriginKey())
                }
            }
        }
    }

    private func configuredOriginKey() -> String? {
        let url = LiveVoiceSettings.endpointURLString(in: environment.settings)
        let validation = LiveVoiceSettings.validateEndpointURL(url)
        guard validation.valid, validation.normalizedUrl.isEmpty == false else { return nil }
        return SynaraCore.liveVoiceEndpointOriginKey(
            protocol: LiveVoiceSettings.voiceProtocol(in: environment.settings),
            endpointUrl: validation.normalizedUrl
        )
    }

    private func hydrateSyncedConfigAndToken() async {
        if let synced = await environment.matrix.liveVoiceSettingsSnapshot() {
            LiveVoiceSettings.applySyncedSettings(synced, to: environment.settings)
            settingsVersion &+= 1
        }
        await service.syncBearerToken(using: environment.matrix, boundOrigin: configuredOriginKey())
    }

    private var activeElsewhereBanner: some View {
        HStack(spacing: SynaraSpacing.small) {
            waveformOrb(animated: false)

            Text(
                service.isStandaloneSession
                    ? String(localized: "General Live Voice active")
                    : String(localized: "Live Voice active in another room")
            )
                .font(SynaraTypography.supporting.weight(.semibold))
                .foregroundStyle(SynaraColor.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            if isConfigured {
                Button {
                    SynaraHaptics.trigger(.lightImpact)
                    Task {
                        await service.connect(
                            roomID: roomID,
                            mode: .delegation,
                            settings: environment.settings,
                            onDelegateTask: onDelegateTask
                        )
                    }
                } label: {
                    Text("Move here")
                        .font(SynaraTypography.chipLabel)
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(liveVoiceCyan)
                        .clipShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("LiveVoiceStartButton")
            }

            Button {
                SynaraHaptics.trigger(.lightImpact)
                service.endSession()
            } label: {
                Text("End")
                    .font(SynaraTypography.chipLabel)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(SynaraColor.critical)
                    .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End Live Voice")
            .accessibilityIdentifier("LiveVoiceOtherRoomEndButton")
        }
    }

    private var errorBanner: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SynaraColor.critical)
            Text(service.errorMessage ?? String(localized: "Live Voice error"))
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.criticalText)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Dismiss") {
                service.endSession()
            }
            .font(SynaraTypography.chipLabel)
            .foregroundStyle(SynaraColor.primaryText)
        }
    }

    @ViewBuilder
    private var activeSessionContent: some View {
        let isSummarySession = service.activeMode == .qa

        HStack(spacing: SynaraSpacing.small) {
            waveformOrb(animated: service.state == .connecting || service.isDownlinkPlaying || isSummarySession)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(statusTitle)
                        .font(SynaraTypography.supporting.weight(.semibold))
                        .foregroundStyle(SynaraColor.primaryText)
                        .lineLimit(1)

                    if isSummarySession == false {
                        Text("Facilitator")
                            .font(SynaraTypography.fineMetaBold)
                            .foregroundStyle(liveVoiceCyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(liveVoiceCyan.opacity(0.14))
                            .clipShape(Capsule(style: .continuous))
                    }

                    if autoSpeakReplies && isSummarySession == false {
                        Text(replyDetailLabel)
                            .font(SynaraTypography.fineMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SynaraColor.surface.opacity(0.75))
                            .clipShape(Capsule(style: .continuous))
                    }

                    if let routeLabel = service.audioRouteLabel {
                        Text(routeLabel)
                            .font(SynaraTypography.fineMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SynaraColor.surface.opacity(0.75))
                            .clipShape(Capsule(style: .continuous))
                            .lineLimit(1)
                    }

                    if service.hardwareAECActive && isSummarySession == false {
                        Text("AEC")
                            .font(SynaraTypography.fineMetaBold)
                            .foregroundStyle(SynaraColor.successText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(SynaraColor.success.opacity(0.16))
                            .clipShape(Capsule(style: .continuous))
                            .accessibilityLabel("Hardware echo cancellation active")
                    }
                }

                if service.liveCaption.isEmpty == false {
                    Text(service.liveCaption)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(2)
                        .truncationMode(.head)
                        .accessibilityIdentifier("LiveVoiceCaptionText")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                SynaraHaptics.trigger(.lightImpact)
                isHoldingPushToTalk = false
                service.endSession()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("End")
                        .font(SynaraTypography.chipLabel)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(SynaraColor.critical)
                .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End Live Voice")
            .accessibilityIdentifier("LiveVoiceEndButton")
        }

        if let notice = service.lastDelegateNotice, notice.isEmpty == false {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(SynaraColor.success)
                Text(notice)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.successText)
            }
            .accessibilityIdentifier("LiveVoiceDelegateNotice")
        }

        if let errorMessage = service.errorMessage, errorMessage.isEmpty == false {
            HStack(spacing: SynaraSpacing.xSmall) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(SynaraColor.critical)
                Text(errorMessage)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.criticalText)
                    .lineLimit(2)
            }
            .accessibilityIdentifier("LiveVoiceErrorText")
        }

        if isSummarySession == false {
            HStack(spacing: SynaraSpacing.xSmall) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SynaraSpacing.xSmall) {
                        // Segmented Hold to talk / Open mic mode switch
                        HStack(spacing: 2) {
                            modeSegmentButton(title: String(localized: "Hold to talk"), isSelected: service.isPushToTalk) {
                                updateMicMode(ptt: true)
                            }
                            modeSegmentButton(title: String(localized: "Open mic"), isSelected: service.isPushToTalk == false) {
                                updateMicMode(ptt: false)
                            }
                        }
                        .padding(2)
                        .background(SynaraColor.surface.opacity(0.8))
                        .clipShape(Capsule(style: .continuous))
                        .accessibilityIdentifier("LiveVoiceModeToggleButton")

                        // Read agent replies aloud toggle pill
                        Button {
                            SynaraHaptics.trigger(.selection)
                            let next = !autoSpeakReplies
                            environment.settings.set(next, for: LiveVoiceSettings.autoSpeakAgentRepliesKey)
                            settingsVersion &+= 1
                            Task {
                                let synced = LiveVoiceSettings.syncedSettings(from: environment.settings)
                                _ = try? await environment.matrix.setLiveVoiceSettings(synced)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: autoSpeakReplies ? "speaker.wave.2.fill" : "speaker.slash")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Read replies")
                                    .font(SynaraTypography.fineMetaBold)
                            }
                            .foregroundStyle(autoSpeakReplies ? liveVoiceCyan : SynaraColor.secondaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                autoSpeakReplies
                                    ? liveVoiceCyan.opacity(0.16)
                                    : SynaraColor.surface.opacity(0.8)
                            )
                            .clipShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Read agent replies aloud")
                        .accessibilityIdentifier("LiveVoiceReadRepliesButton")
                    }
                }

                // Contextual primary mic action pinned on the trailing edge so it never clips.
                if service.isPushToTalk {
                    holdToTalkControl
                        .fixedSize()
                } else {
                    Button {
                        SynaraHaptics.trigger(.selection)
                        service.toggleMute()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: service.isMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text(service.isMuted ? String(localized: "Muted") : String(localized: "Mute"))
                                .font(SynaraTypography.chipLabel)
                        }
                        .foregroundStyle(service.isMuted ? SynaraColor.warningText : SynaraColor.primaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            service.isMuted
                                ? SynaraColor.warningText.opacity(0.16)
                                : SynaraColor.surface.opacity(0.85)
                        )
                        .clipShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel(service.isMuted ? "Unmute microphone" : "Mute microphone")
                    .accessibilityIdentifier("LiveVoiceMuteButton")
                }
            }
        }
    }

    private func modeSegmentButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            SynaraHaptics.trigger(.selection)
            action()
        } label: {
            Text(title)
                .font(SynaraTypography.fineMetaBold)
                .foregroundStyle(isSelected ? SynaraColor.primaryText : SynaraColor.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(isSelected ? liveVoiceCyan.opacity(0.22) : Color.clear)
                .clipShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func updateMicMode(ptt: Bool) {
        service.setPushToTalk(ptt, settings: environment.settings)
        if ptt && service.isMuted {
            service.toggleMute()
        }
        Task {
            let synced = LiveVoiceSettings.syncedSettings(from: environment.settings)
            _ = try? await environment.matrix.setLiveVoiceSettings(synced)
        }
    }

    private var statusTitle: String {
        switch service.state {
        case .disconnected:
            return String(localized: "Live Voice")
        case .connecting:
            return String(localized: "Connecting…")
        case .connected:
            if service.activeMode == .qa {
                return service.isDownlinkPlaying
                    ? String(localized: "Reading summary")
                    : String(localized: "Summarizing…")
            }
            if service.isDownlinkPlaying {
                return String(localized: "Speaking")
            }
            if service.isPushToTalk {
                return service.isPushToTalkPressed
                    ? String(localized: "Listening")
                    : String(localized: "Ready — hold to talk")
            }
            return service.isMuted
                ? String(localized: "Muted")
                : String(localized: "Listening")
        case .paused:
            return String(localized: "Paused")
        case .error:
            return String(localized: "Live Voice error")
        }
    }

    private func waveformOrb(animated: Bool) -> some View {
        let level = CGFloat(min(1, max(0, service.isMuted ? 0 : service.micLevel)))
        let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.8, 0.5]
        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [accentColor.opacity(0.28), accentColor.opacity(0.06), Color.clear],
                        center: .center,
                        startRadius: 4,
                        endRadius: 20
                    )
                )
                .frame(width: 40, height: 40)

            Circle()
                .fill(accentColor.opacity(0.18))
                .frame(width: 34, height: 34)
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [accentColor.opacity(0.75), accentColor.opacity(0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
                )

            HStack(spacing: 2.5) {
                ForEach(0..<weights.count, id: \.self) { index in
                    let height: CGFloat = animated
                        ? (7 + weights[index] * 9)
                        : max(4, 4 + level * weights[index] * 14)
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: 2.5, height: height)
                        .animation(.easeOut(duration: 0.09), value: level)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var holdToTalkControl: some View {
        let active = isHoldingPushToTalk || service.isPushToTalkPressed
        return HStack(spacing: 5) {
            Image(systemName: active ? "waveform" : "mic.fill")
                .font(.system(size: 12, weight: .semibold))
            Text(active ? String(localized: "Talking") : String(localized: "Hold to talk"))
                .font(SynaraTypography.chipLabel)
        }
        .foregroundStyle(active ? Color.black : liveVoiceCyan)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(active ? liveVoiceCyan : liveVoiceCyan.opacity(0.16))
        .clipShape(Capsule(style: .continuous))
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard isHoldingPushToTalk == false else { return }
                    isHoldingPushToTalk = true
                    SynaraHaptics.trigger(.lightImpact)
                    service.setPushToTalkPressed(true)
                }
                .onEnded { _ in
                    isHoldingPushToTalk = false
                    service.setPushToTalkPressed(false)
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(active ? "Release to stop talking" : "Hold to talk")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("LiveVoicePushToTalkButton")
    }
}

/// Dedicated standalone voice conversation sheet for talking directly with the
/// configured Live Voice endpoint outside any Matrix room or server.
struct GeneralLiveVoiceSheet: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var service = LiveVoiceService.shared
    @State private var settingsVersion = 0
    @State private var isHoldingPushToTalk = false
    @State private var didAutoConnect = false
    @State private var pulseAura = false

    private var isConfigured: Bool {
        _ = settingsVersion
        return LiveVoiceSettings.isConfigured(in: environment.settings)
    }

    private var configuredProtocol: LiveVoiceProtocol {
        _ = settingsVersion
        return LiveVoiceSettings.voiceProtocol(in: environment.settings)
    }

    private var endpointHostLabel: String {
        _ = settingsVersion
        let raw = LiveVoiceSettings.endpointURLString(in: environment.settings)
        if let host = URL(string: raw)?.host, host.isEmpty == false {
            return host
        }
        return configuredProtocol.displayTitle
    }

    private var isGeneralActive: Bool {
        service.isStandaloneSession
    }

    private var hasError: Bool {
        if case .error = service.state {
            return (service.errorMessage ?? "").isEmpty == false
        }
        return false
    }

    private var accentColor: Color {
        if hasError { return SynaraColor.critical }
        if service.isDownlinkPlaying { return liveVoiceIndigo }
        if service.isPushToTalk == false && service.isMuted { return SynaraColor.secondaryText }
        return liveVoiceCyan
    }

    private var statusTitle: String {
        switch service.state {
        case .disconnected:
            return isConfigured
                ? String(localized: "Ready to talk")
                : String(localized: "Voice endpoint not configured")
        case .connecting:
            return String(localized: "Connecting…")
        case .connected:
            if service.isDownlinkPlaying {
                return String(localized: "Speaking")
            }
            if service.isPushToTalk {
                return service.isPushToTalkPressed
                    ? String(localized: "Listening")
                    : String(localized: "Ready — hold to talk")
            }
            return service.isMuted
                ? String(localized: "Muted")
                : String(localized: "Listening")
        case .paused:
            return String(localized: "Paused")
        case .error:
            return String(localized: "Connection error")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: SynaraSpacing.medium) {
                    headerBadges

                    heroOrb
                        .padding(.top, SynaraSpacing.small)

                    VStack(spacing: SynaraSpacing.xSmall) {
                        Text(statusTitle)
                            .font(SynaraTypography.screenTitle)
                            .foregroundStyle(SynaraColor.primaryText)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("GeneralLiveVoiceStatusText")

                        Text(endpointHostLabel)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if service.liveCaption.isEmpty == false {
                        Text(service.liveCaption)
                            .font(SynaraTypography.body)
                            .foregroundStyle(SynaraColor.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(SynaraSpacing.medium)
                            .background(
                                SynaraColor.secondarySurface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(accentColor.opacity(0.22), lineWidth: 1)
                            )
                            .accessibilityIdentifier("GeneralLiveVoiceCaptionText")
                    }

                    if let errorMessage = service.errorMessage, errorMessage.isEmpty == false {
                        HStack(spacing: SynaraSpacing.small) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(SynaraColor.critical)
                            Text(errorMessage)
                                .font(SynaraTypography.supporting)
                                .foregroundStyle(SynaraColor.criticalText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(SynaraSpacing.medium)
                        .background(
                            SynaraColor.critical.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .accessibilityIdentifier("GeneralLiveVoiceErrorText")
                    }

                    if isConfigured == false {
                        Text("Configure a Live Voice endpoint in Settings › Voice to start a direct conversation.")
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, SynaraSpacing.medium)
                    }
                }
                .padding(.horizontal, SynaraSpacing.large)
                .padding(.top, SynaraSpacing.small)
                .padding(.bottom, SynaraSpacing.medium)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                controlsFooter
                    .padding(.horizontal, SynaraSpacing.large)
                    .padding(.top, SynaraSpacing.small + 4)
                    .padding(.bottom, SynaraSpacing.medium)
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .top) {
                        Divider().opacity(0.45)
                    }
            }
            .background(SynaraColor.surface.ignoresSafeArea())
            .navigationTitle("Omni Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isGeneralActive ? String(localized: "Minimize") : String(localized: "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("GeneralLiveVoiceCloseButton")
                }
            }
        }
        .presentationDetents([.fraction(0.68), .large])
        .presentationDragIndicator(.visible)
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsVersion &+= 1
        }
        .onDisappear {
            if isHoldingPushToTalk {
                isHoldingPushToTalk = false
                service.setPushToTalkPressed(false)
            }
        }
        .task {
            if reduceMotion == false {
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                    pulseAura = true
                }
            }
            guard didAutoConnect == false else { return }
            didAutoConnect = true
            if isConfigured && service.isStandaloneSession == false {
                await service.connectGeneral(settings: environment.settings)
            }
        }
        .accessibilityIdentifier("GeneralLiveVoiceSheet")
    }

    private var headerBadges: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynaraSpacing.small) {
                badgePill(text: String(localized: "Direct"), color: liveVoiceCyan)
                badgePill(text: String(localized: "Tools enabled"), color: liveVoiceIndigo)
                badgePill(text: configuredProtocol.displayTitle, color: SynaraColor.secondaryText)

                if let routeLabel = service.audioRouteLabel {
                    badgePill(text: routeLabel, color: SynaraColor.secondaryText)
                }

                if service.hardwareAECActive {
                    badgePill(text: "AEC", color: SynaraColor.successText)
                        .accessibilityLabel("Hardware echo cancellation active")
                }
            }
        }
    }

    private func badgePill(text: String, color: Color) -> some View {
        Text(text)
            .font(SynaraTypography.fineMetaBold)
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.14))
            .clipShape(Capsule(style: .continuous))
            .fixedSize()
    }

    private var heroOrb: some View {
        let level = CGFloat(min(1, max(0, service.isMuted ? 0 : service.micLevel)))
        let weights: [CGFloat] = [0.38, 0.72, 1.0, 0.86, 0.62, 0.9, 0.44]
        let animated = service.state == .connecting || service.isDownlinkPlaying
        let haloScale: CGFloat = reduceMotion
            ? 1.0
            : (animated ? (pulseAura ? 1.12 : 0.94) : (0.96 + level * 0.22))

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accentColor.opacity(0.32),
                            liveVoiceIndigo.opacity(service.isDownlinkPlaying ? 0.22 : 0.08),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 18,
                        endRadius: 76
                    )
                )
                .frame(width: 152, height: 152)
                .scaleEffect(haloScale)
                .animation(.easeOut(duration: 0.12), value: level)

            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            accentColor.opacity(0.85),
                            liveVoiceIndigo.opacity(0.45),
                            accentColor.opacity(0.18),
                            accentColor.opacity(0.85),
                        ],
                        center: .center
                    ),
                    lineWidth: 2
                )
                .frame(width: 124, height: 124)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accentColor.opacity(0.24),
                            SynaraColor.secondarySurface.opacity(0.85),
                        ],
                        center: .topLeading,
                        startRadius: 8,
                        endRadius: 68
                    )
                )
                .frame(width: 114, height: 114)
                .shadow(color: accentColor.opacity(0.26), radius: 18, y: 4)

            HStack(spacing: 5) {
                ForEach(0..<weights.count, id: \.self) { index in
                    let height: CGFloat = animated
                        ? (14 + weights[index] * (pulseAura ? 28 : 16))
                        : max(8, 8 + level * weights[index] * 38)
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accentColor.opacity(0.95), accentColor.opacity(0.7)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 4.5, height: height)
                        .animation(.easeOut(duration: 0.09), value: level)
                }
            }
        }
        .frame(height: 152)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var controlsFooter: some View {
        VStack(spacing: SynaraSpacing.small + 2) {
            if isGeneralActive {
                // Hold to talk / Open mic switch
                HStack(spacing: 4) {
                    modeButton(title: String(localized: "Hold to talk"), isSelected: service.isPushToTalk) {
                        updateMicMode(ptt: true)
                    }
                    modeButton(title: String(localized: "Open mic"), isSelected: service.isPushToTalk == false) {
                        updateMicMode(ptt: false)
                    }
                }
                .padding(3)
                .background(SynaraColor.secondarySurface)
                .clipShape(Capsule(style: .continuous))
                .accessibilityIdentifier("GeneralLiveVoiceModeToggle")

                // Side-by-side primary action + End keeps the dock compact and never clipped.
                HStack(spacing: SynaraSpacing.small) {
                    if service.state == .paused {
                        Button {
                            SynaraHaptics.trigger(.lightImpact)
                            service.resumeAfterInterruption()
                        } label: {
                            Label("Resume", systemImage: "play.fill")
                                .font(SynaraTypography.body.weight(.semibold))
                                .foregroundStyle(Color.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(liveVoiceCyan)
                                .clipShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("GeneralLiveVoiceResumeButton")
                    } else if service.isPushToTalk {
                        generalHoldToTalkButton
                    } else {
                        Button {
                            SynaraHaptics.trigger(.selection)
                            service.toggleMute()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: service.isMuted ? "mic.slash.fill" : "mic.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                Text(service.isMuted ? String(localized: "Muted") : String(localized: "Mute"))
                                    .font(SynaraTypography.body.weight(.semibold))
                            }
                            .foregroundStyle(service.isMuted ? SynaraColor.warningText : SynaraColor.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                service.isMuted
                                    ? SynaraColor.warningText.opacity(0.18)
                                    : SynaraColor.secondarySurface
                            )
                            .clipShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("GeneralLiveVoiceMuteButton")
                    }

                    Button {
                        SynaraHaptics.trigger(.lightImpact)
                        isHoldingPushToTalk = false
                        service.endSession()
                        dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text("End")
                                .font(SynaraTypography.body.weight(.semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .background(SynaraColor.critical)
                        .clipShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel("End Conversation")
                    .accessibilityIdentifier("GeneralLiveVoiceEndButton")
                }
            } else if isConfigured {
                Button {
                    SynaraHaptics.trigger(.lightImpact)
                    Task {
                        await service.connectGeneral(settings: environment.settings)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 16, weight: .semibold))
                        Text(hasError ? String(localized: "Try Again") : String(localized: "Start Conversation"))
                            .font(SynaraTypography.body.weight(.semibold))
                    }
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(liveVoiceCyan)
                    .clipShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("GeneralLiveVoiceStartButton")
            }
        }
    }

    private func modeButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            SynaraHaptics.trigger(.selection)
            action()
        } label: {
            Text(title)
                .font(SynaraTypography.supporting.weight(.semibold))
                .foregroundStyle(isSelected ? SynaraColor.primaryText : SynaraColor.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isSelected ? liveVoiceCyan.opacity(0.22) : Color.clear)
                .clipShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var generalHoldToTalkButton: some View {
        let active = isHoldingPushToTalk || service.isPushToTalkPressed
        return HStack(spacing: 8) {
            Image(systemName: active ? "waveform" : "mic.fill")
                .font(.system(size: 16, weight: .semibold))
            Text(active ? String(localized: "Talking…") : String(localized: "Hold to Talk"))
                .font(SynaraTypography.body.weight(.semibold))
        }
        .foregroundStyle(active ? Color.black : liveVoiceCyan)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(active ? liveVoiceCyan : liveVoiceCyan.opacity(0.16))
        .clipShape(Capsule(style: .continuous))
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard isHoldingPushToTalk == false else { return }
                    isHoldingPushToTalk = true
                    SynaraHaptics.trigger(.lightImpact)
                    service.setPushToTalkPressed(true)
                }
                .onEnded { _ in
                    isHoldingPushToTalk = false
                    service.setPushToTalkPressed(false)
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(active ? "Release to stop talking" : "Hold to talk")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("GeneralLiveVoicePushToTalkButton")
    }

    private func updateMicMode(ptt: Bool) {
        service.setPushToTalk(ptt, settings: environment.settings)
        if ptt && service.isMuted {
            service.toggleMute()
        }
        if case .signedIn = environment.session.currentState {
            Task {
                let synced = LiveVoiceSettings.syncedSettings(from: environment.settings)
                _ = try? await environment.matrix.setLiveVoiceSettings(synced)
            }
        }
    }
}

/// Compact floating pill shown while a standalone General Live Voice session
/// is active and its sheet has been minimized, so the user can return or end
/// the call from anywhere in the app.
struct ActiveGeneralLiveVoicePill: View {
    let onOpen: () -> Void
    @ObservedObject private var service = LiveVoiceService.shared

    var body: some View {
        let accent = service.isDownlinkPlaying ? liveVoiceIndigo : liveVoiceCyan
        HStack(spacing: SynaraSpacing.small) {
            Button(action: onOpen) {
                HStack(spacing: SynaraSpacing.small) {
                    ZStack {
                        Circle()
                            .fill(accent.opacity(0.18))
                            .frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(accent.opacity(0.55), lineWidth: 1))
                        Image(systemName: "waveform")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Omni Voice")
                            .font(SynaraTypography.supporting.weight(.semibold))
                            .foregroundStyle(SynaraColor.primaryText)
                            .lineLimit(1)
                        Text(service.isDownlinkPlaying
                             ? String(localized: "Speaking · Direct")
                             : (service.state == .connecting
                                ? String(localized: "Connecting…")
                                : String(localized: "Direct · Tap to open")))
                            .font(SynaraTypography.fineMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ActiveGeneralLiveVoiceOpenButton")

            Spacer(minLength: 4)

            Button {
                SynaraHaptics.trigger(.lightImpact)
                service.endSession()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("End")
                        .font(SynaraTypography.chipLabel)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(SynaraColor.critical)
                .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End Voice Conversation")
            .accessibilityIdentifier("ActiveGeneralLiveVoiceEndButton")
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.small)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: accent.opacity(0.2), radius: 14, y: 4)
        .padding(.horizontal, SynaraSpacing.large)
        .accessibilityIdentifier("ActiveGeneralLiveVoicePill")
    }
}
