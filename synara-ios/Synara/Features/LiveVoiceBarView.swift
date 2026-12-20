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

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(statusTitle)
                        .font(SynaraTypography.supporting.weight(.semibold))
                        .foregroundStyle(SynaraColor.primaryText)
                        .lineLimit(1)

                    if let routeLabel = service.audioRouteLabel {
                        Text(routeLabel)
                            .font(SynaraTypography.fineMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SynaraColor.surface.opacity(0.75))
                            .clipShape(Capsule(style: .continuous))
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

                Spacer(minLength: 2)

                // Contextual primary mic action: Hold to talk OR Mute (never both!)
                if service.isPushToTalk {
                    holdToTalkControl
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
                .fill(accentColor.opacity(0.18))
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(accentColor.opacity(0.5), lineWidth: 1))

            HStack(spacing: 2.5) {
                ForEach(0..<weights.count, id: \.self) { index in
                    let height: CGFloat = animated
                        ? (6 + weights[index] * 9)
                        : max(4, 4 + level * weights[index] * 14)
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: 2.5, height: height)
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
    @ObservedObject private var service = LiveVoiceService.shared
    @State private var settingsVersion = 0
    @State private var isHoldingPushToTalk = false
    @State private var didAutoConnect = false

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
            VStack(spacing: SynaraSpacing.large) {
                headerBadges

                Spacer(minLength: SynaraSpacing.small)

                heroOrb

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
                    ScrollView {
                        Text(service.liveCaption)
                            .font(SynaraTypography.body)
                            .foregroundStyle(SynaraColor.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                    .padding(SynaraSpacing.medium)
                    .background(SynaraColor.secondarySurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                    .background(SynaraColor.critical.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityIdentifier("GeneralLiveVoiceErrorText")
                }

                if isConfigured == false {
                    Text("Configure a Live Voice endpoint in Settings › Voice to start a direct conversation.")
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, SynaraSpacing.medium)
                }

                Spacer(minLength: SynaraSpacing.small)

                controlsFooter
            }
            .padding(.horizontal, SynaraSpacing.large)
            .padding(.vertical, SynaraSpacing.medium)
            .background(SynaraColor.surface.ignoresSafeArea())
            .navigationTitle("Voice Conversation")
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
        .presentationDetents([.medium, .large])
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
            guard didAutoConnect == false else { return }
            didAutoConnect = true
            if isConfigured && service.isStandaloneSession == false {
                await service.connectGeneral(settings: environment.settings)
            }
        }
        .accessibilityIdentifier("GeneralLiveVoiceSheet")
    }

    private var headerBadges: some View {
        HStack(spacing: SynaraSpacing.small) {
            badgePill(text: configuredProtocol.displayTitle, color: liveVoiceCyan)

            if let routeLabel = service.audioRouteLabel {
                badgePill(text: routeLabel, color: SynaraColor.secondaryText)
            }

            if service.hardwareAECActive {
                badgePill(text: "AEC", color: SynaraColor.successText)
                    .accessibilityLabel("Hardware echo cancellation active")
            }

            Spacer(minLength: 0)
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
    }

    private var heroOrb: some View {
        let level = CGFloat(min(1, max(0, service.isMuted ? 0 : service.micLevel)))
        let weights: [CGFloat] = [0.4, 0.75, 1.0, 0.85, 0.55, 0.9, 0.45]
        let animated = service.state == .connecting || service.isDownlinkPlaying
        return ZStack {
            Circle()
                .fill(accentColor.opacity(0.14))
                .frame(width: 112, height: 112)
                .overlay(Circle().strokeBorder(accentColor.opacity(0.45), lineWidth: 1.5))
                .shadow(color: accentColor.opacity(0.22), radius: 18, y: 4)

            HStack(spacing: 5) {
                ForEach(0..<weights.count, id: \.self) { index in
                    let height: CGFloat = animated
                        ? (14 + weights[index] * 26)
                        : max(8, 8 + level * weights[index] * 38)
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: 4.5, height: height)
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var controlsFooter: some View {
        VStack(spacing: SynaraSpacing.medium) {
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
                            Text(service.isMuted ? String(localized: "Muted — Tap to Unmute") : String(localized: "Mute Microphone"))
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
                    HStack(spacing: 8) {
                        Image(systemName: "phone.down.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("End Conversation")
                            .font(SynaraTypography.body.weight(.semibold))
                    }
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(SynaraColor.critical)
                    .clipShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("GeneralLiveVoiceEndButton")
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
        HStack(spacing: SynaraSpacing.small) {
            Button(action: onOpen) {
                HStack(spacing: SynaraSpacing.small) {
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(liveVoiceCyan)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Voice Conversation")
                            .font(SynaraTypography.supporting.weight(.semibold))
                            .foregroundStyle(SynaraColor.primaryText)
                            .lineLimit(1)
                        Text(service.isDownlinkPlaying
                             ? String(localized: "Speaking")
                             : (service.state == .connecting
                                ? String(localized: "Connecting…")
                                : String(localized: "Tap to open")))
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
                .strokeBorder(liveVoiceCyan.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: liveVoiceCyan.opacity(0.18), radius: 12, y: 4)
        .padding(.horizontal, SynaraSpacing.large)
        .accessibilityIdentifier("ActiveGeneralLiveVoicePill")
    }
}
