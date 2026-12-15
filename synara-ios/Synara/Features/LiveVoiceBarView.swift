import SwiftUI
import SynaraCore

/// Compact room bar for Beta Live Voice (AmphionLive `/ws/amphionlive`).
///
/// Renders only when a valid Live Voice endpoint is configured in Settings
/// (or while an active Live Voice session is running).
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

    private var isActiveInThisRoom: Bool {
        service.activeRoomID == roomID && service.state != .disconnected
    }

    private var isActiveInAnotherRoom: Bool {
        service.activeRoomID != nil && service.activeRoomID != roomID && service.state != .disconnected
    }

    var body: some View {
        Group {
            if isConfigured || isActiveInThisRoom || isActiveInAnotherRoom {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    if isActiveInThisRoom {
                        activeSessionContent
                    } else {
                        idleConfiguredBar
                    }
                }
                .padding(.horizontal, SynaraSpacing.medium)
                .padding(.vertical, SynaraSpacing.small)
                .background(SynaraColor.secondarySurface)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            if let synced = await environment.matrix.liveVoiceSettingsSnapshot() {
                await MainActor.run {
                    LiveVoiceSettings.applySyncedSettings(synced, to: environment.settings)
                    settingsVersion &+= 1
                }
            }
        }
    }

    private var idleConfiguredBar: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SynaraColor.accent)
                .accessibilityHidden(true)

            Text(isActiveInAnotherRoom ? String(localized: "Live Voice active elsewhere") : String(localized: "Live Voice"))
                .font(SynaraTypography.supporting.weight(.semibold))
                .foregroundStyle(SynaraColor.primaryText)
                .lineLimit(1)

            if isActiveInAnotherRoom == false {
                Text("Beta")
                    .font(SynaraTypography.fineMetaBold)
                    .foregroundStyle(SynaraColor.accentText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(SynaraColor.accent.opacity(0.14))
                    .clipShape(Capsule(style: .continuous))
            }

            Spacer(minLength: 4)

            if isActiveInAnotherRoom {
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
                    HStack(spacing: 5) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(isActiveInAnotherRoom ? String(localized: "Move here") : String(localized: "Start"))
                            .font(SynaraTypography.chipLabel)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(SynaraColor.accentFill)
                    .clipShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("LiveVoiceStartButton")
            }
        }
    }

    @ViewBuilder
    private var activeSessionContent: some View {
        let isSummarySession = service.activeMode == .qa

        HStack(spacing: SynaraSpacing.small) {
            statusBadge

            if let routeLabel = service.audioRouteLabel {
                Text(routeLabel)
                    .font(SynaraTypography.fineMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(SynaraColor.surface)
                    .clipShape(Capsule(style: .continuous))
            }

            if service.hardwareAECActive && isSummarySession == false {
                Text("AEC")
                    .font(SynaraTypography.fineMetaBold)
                    .foregroundStyle(SynaraColor.successText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(SynaraColor.success.opacity(0.14))
                    .clipShape(Capsule(style: .continuous))
                    .accessibilityLabel("Hardware echo cancellation active")
            }

            if isSummarySession == false {
                micLevelMeter
            }

            Spacer(minLength: 4)

            if isSummarySession == false {
                Button {
                    SynaraHaptics.trigger(.selection)
                    let nextPtt = !service.isPushToTalk
                    service.setPushToTalk(nextPtt, settings: environment.settings)
                    Task {
                        let synced = LiveVoiceSettings.syncedSettings(from: environment.settings)
                        _ = try? await environment.matrix.setLiveVoiceSettings(synced)
                    }
                } label: {
                    Text(service.isPushToTalk ? String(localized: "PTT") : String(localized: "Hands-free"))
                        .font(SynaraTypography.fineMetaBold)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(SynaraColor.surface)
                        .clipShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    service.isPushToTalk
                        ? "Switch Live Voice to hands-free"
                        : "Switch Live Voice to push-to-talk"
                )
                .accessibilityIdentifier("LiveVoiceModeToggleButton")
            }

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
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SynaraColor.critical)
                .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End Live Voice")
            .accessibilityIdentifier("LiveVoiceEndButton")
        }

        if service.liveCaption.isEmpty == false {
            Text(service.liveCaption)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("LiveVoiceCaptionText")
        }

        if let notice = service.lastDelegateNotice, notice.isEmpty == false {
            HStack(spacing: 4) {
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
                Spacer(minLength: 4)
                Button("Dismiss") {
                    service.dismissError()
                }
                .font(SynaraTypography.fineMetaBold)
                .foregroundStyle(SynaraColor.accentText)
                .buttonStyle(.plain)
            }
            .accessibilityIdentifier("LiveVoiceErrorBanner")
        }

        if service.state == .paused {
            Button {
                SynaraHaptics.trigger(.lightImpact)
                service.resumeAfterInterruption()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                    Text("Resume Live Voice")
                        .font(SynaraTypography.chipLabel)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(Color.white)
                .background(SynaraColor.accentFill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("LiveVoiceResumeButton")
        } else if service.state == .connected && isSummarySession == false {
            if service.isPushToTalk {
                holdToTalkControl
            } else {
                handsFreeControl
            }
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(statusText)
                .font(SynaraTypography.chipLabel)
                .foregroundStyle(SynaraColor.primaryText)
        }
        .accessibilityIdentifier("LiveVoiceStatusBadge")
    }

    private var statusDotColor: Color {
        switch service.state {
        case .disconnected:
            return SynaraColor.mutedControl
        case .connecting:
            return SynaraColor.warning
        case .connected:
            if service.isDownlinkPlaying || service.activeMode == .qa {
                return SynaraColor.accent
            }
            if service.isMuted {
                return SynaraColor.mutedControl
            }
            if service.isPushToTalk && service.isPushToTalkPressed == false {
                return SynaraColor.success
            }
            return SynaraColor.critical
        case .paused:
            return SynaraColor.warning
        case .error:
            return SynaraColor.critical
        }
    }

    private var statusText: String {
        switch service.state {
        case .disconnected:
            return String(localized: "Idle")
        case .connecting:
            return String(localized: "Connecting…")
        case .connected:
            if service.activeMode == .qa {
                return String(localized: "Summarizing")
            }
            if service.isDownlinkPlaying {
                return String(localized: "Speaking")
            }
            if service.isMuted {
                return String(localized: "Muted")
            }
            if service.isPushToTalk {
                return service.isPushToTalkPressed
                    ? String(localized: "Listening")
                    : String(localized: "Live")
            }
            return String(localized: "Listening")
        case .paused:
            return String(localized: "Paused")
        case .error:
            return String(localized: "Error")
        }
    }

    private var micLevelMeter: some View {
        let weights: [Float] = [0.45, 0.75, 1.0, 0.8, 0.5]
        return HStack(alignment: .center, spacing: 2) {
            ForEach(Array(weights.enumerated()), id: \.offset) { _, weight in
                let activeLevel = max(0.15, min(1.0, service.micLevel * weight))
                Capsule(style: .continuous)
                    .fill(service.micLevel > 0.02 ? SynaraColor.accent : SynaraColor.separator)
                    .frame(width: 3, height: CGFloat(4 + activeLevel * 12))
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private var holdToTalkControl: some View {
        let isBlockedByPlayback = service.isDownlinkPlaying
        let isPressed = service.isPushToTalkPressed && isBlockedByPlayback == false

        return HStack(spacing: 6) {
            Image(systemName: isBlockedByPlayback ? "speaker.wave.2.fill" : (isPressed ? "mic.fill" : "hand.tap.fill"))
                .font(.system(size: 13, weight: .semibold))
            Text(
                isBlockedByPlayback
                    ? String(localized: "Assistant speaking…")
                    : (isPressed ? String(localized: "Listening… release to stop") : String(localized: "Hold to Talk"))
            )
            .font(SynaraTypography.chipLabel)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .foregroundStyle(isPressed ? Color.white : SynaraColor.primaryText)
        .background(
            isBlockedByPlayback
                ? SynaraColor.surface
                : (isPressed ? SynaraColor.accentFill : SynaraColor.surface)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard isBlockedByPlayback == false else { return }
                    if isHoldingPushToTalk == false {
                        isHoldingPushToTalk = true
                        SynaraHaptics.trigger(.lightImpact)
                        service.setPushToTalkPressed(true)
                    }
                }
                .onEnded { _ in
                    if isHoldingPushToTalk {
                        isHoldingPushToTalk = false
                        service.setPushToTalkPressed(false)
                    }
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(isPressed ? "Stop talking" : "Hold to Talk")
        .accessibilityAction {
            guard isBlockedByPlayback == false else { return }
            service.setPushToTalkPressed(!service.isPushToTalkPressed)
        }
        .accessibilityIdentifier("LiveVoiceHoldToTalkButton")
    }

    private var handsFreeControl: some View {
        HStack(spacing: SynaraSpacing.small) {
            Button {
                SynaraHaptics.trigger(.selection)
                service.toggleMute()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: service.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(service.isMuted ? String(localized: "Unmute") : String(localized: "Mute"))
                        .font(SynaraTypography.chipLabel)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(service.isMuted ? SynaraColor.primaryText : Color.white)
                .background(service.isMuted ? SynaraColor.surface : SynaraColor.accentFill)
                .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("LiveVoiceMuteButton")

            Text(
                service.isDownlinkPlaying
                    ? (service.hardwareAECActive
                        ? String(localized: "Assistant speaking (interruptible)")
                        : String(localized: "Mic gated while assistant speaks"))
                    : (service.isMuted ? String(localized: "Microphone muted") : String(localized: "Hands-free live mic"))
            )
            .font(SynaraTypography.messageMeta)
            .foregroundStyle(SynaraColor.secondaryText)
            .lineLimit(1)

            Spacer(minLength: 0)
        }
    }
}
