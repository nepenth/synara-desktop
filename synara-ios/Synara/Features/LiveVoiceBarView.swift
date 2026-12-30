import SwiftUI
import SynaraCore
#if canImport(UIKit)
import UIKit
#endif

/// Adaptive WCAG AA-compliant Live Voice status colors (clear ≥4.5:1 in both Light & Dark).
private let liveVoiceAccentText: Color = SynaraColor.agentText
private let liveVoiceAccentFill: Color = SynaraColor.accentFill
private let liveVoiceSpeakingText: Color = {
    #if canImport(UIKit)
    return Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.74, blue: 1.0, alpha: 1)
            : UIColor(red: 0.25, green: 0.22, blue: 0.68, alpha: 1)
    })
    #else
    return SynaraColor.design
    #endif
}()
private let liveVoiceSummaryText: Color = SynaraColor.successText

/// Compact waveform button embedded in `TimelineHeader` when Live Voice is configured.
/// Keeps idle rooms completely clear of any persistent top/bottom voice bar.
struct LiveVoiceHeaderButton: View {
    let roomID: String
    let onDelegateTask: @MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult

    @Environment(\.appEnvironment) private var environment
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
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
                            .font(.body.weight(.semibold))
                            .foregroundStyle(
                                isActiveHere
                                    ? liveVoiceAccentText
                                    : (isActiveElsewhere ? SynaraColor.warningText : SynaraColor.primaryText)
                            )
                            .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                            .contentShape(Rectangle())

                        if isActiveHere || isActiveElsewhere {
                            Group {
                                if isActiveElsewhere && differentiateWithoutColor {
                                    Rectangle()
                                        .fill(SynaraColor.warningText)
                                        .frame(width: 6, height: 6)
                                        .rotationEffect(.degrees(45))
                                } else {
                                    Circle()
                                        .fill(isActiveHere ? liveVoiceAccentText : SynaraColor.warningText)
                                        .frame(width: 8, height: 8)
                                }
                            }
                            .offset(x: -8, y: 8)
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

/// Active-only Live Voice HUD for Matrix rooms.
///
/// Renders NOTHING when idle so unengaged rooms stay clean. Surfaces automatically
/// when connecting, live, reading a Voice Summary, active elsewhere (while minimized),
/// or displaying a room-scoped voice error.
struct LiveVoiceBarView: View {
    let roomID: String
    let onDelegateTask: @MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult

    @Environment(\.appEnvironment) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private var replyDetail: LiveVoiceReplyDetail {
        _ = settingsVersion
        return LiveVoiceSettings.roomReplyDetail(in: environment.settings)
    }

    private var isActiveInThisRoom: Bool {
        service.activeRoomID == roomID && service.state != .disconnected
    }

    private var isActiveInAnotherRoom: Bool {
        guard service.state != .disconnected else { return false }
        if service.isStandaloneSession {
            return environment.router.sheetDestination != .generalVoice
        }
        return service.activeRoomID != nil && service.activeRoomID != roomID
    }

    /// Scope room errors so Direct Live Voice errors never bleed into rooms.
    private var hasVisibleRoomError: Bool {
        guard case .error = service.state,
              (service.errorMessage ?? "").isEmpty == false else {
            return false
        }
        if service.lastErrorMode == .general {
            return false
        }
        if let errRoom = service.lastErrorRoomID, errRoom != roomID {
            return false
        }
        return true
    }

    private var accentColor: Color {
        if hasVisibleRoomError { return SynaraColor.critical }
        if isActiveInAnotherRoom { return SynaraColor.warningText }
        if service.activeMode == .qa { return liveVoiceSummaryText }
        if service.isDownlinkPlaying { return liveVoiceSpeakingText }
        if service.isPushToTalk == false && service.isMuted { return SynaraColor.secondaryText }
        return liveVoiceAccentText
    }

    var body: some View {
        Group {
            if isActiveInThisRoom || isActiveInAnotherRoom || hasVisibleRoomError {
                VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                    if isActiveInThisRoom {
                        activeSessionContent
                    } else if isActiveInAnotherRoom {
                        activeElsewhereBanner
                    } else if hasVisibleRoomError {
                        errorBanner
                    }
                }
                .padding(.horizontal, SynaraSpacing.medium)
                .padding(.vertical, SynaraSpacing.medium)
                .background(SynaraColor.elevatedSurface, in: RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                        .strokeBorder(SynaraColor.controlOutline, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 12, y: 4)
                .padding(.horizontal, SynaraSpacing.medium)
                .padding(.bottom, SynaraSpacing.xSmall)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("LiveVoiceBar")
            }
        }
        .onAppear {
            service.roomBarDidAppear()
        }
        .onDisappear {
            service.roomBarDidDisappear()
            if isHoldingPushToTalk {
                isHoldingPushToTalk = false
                service.setPushToTalkPressed(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsVersion &+= 1
        }
        .task {
            await hydrateSyncedConfigAndToken()
            for await family in environment.matrix.liveVoiceAccountDataUpdates() {
                if family == "live_voice_settings" {
                    if let synced = await environment.matrix.liveVoiceSettingsSnapshot() {
                        LiveVoiceSettings.applySyncedSettings(synced, to: environment.settings)
                        service.setRoomReplyDetail(LiveVoiceSettings.roomReplyDetail(in: environment.settings))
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
            service.setRoomReplyDetail(LiveVoiceSettings.roomReplyDetail(in: environment.settings))
            settingsVersion &+= 1
        }
        await service.syncBearerToken(using: environment.matrix, boundOrigin: configuredOriginKey())
    }

    private var currentRoomDisplayName: String? {
        guard let name = environment.roomList.roomDisplayName(roomID: roomID)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            name.isEmpty == false else {
            return nil
        }
        return name
    }

    private var activeOtherRoomDisplayName: String? {
        guard let otherID = service.activeRoomID,
            let name = environment.roomList.roomDisplayName(roomID: otherID)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            name.isEmpty == false else {
            return nil
        }
        return name
    }

    @ViewBuilder
    private var activeElsewhereBanner: some View {
        let subtitle: String = {
            if service.isStandaloneSession {
                return String(localized: "Direct session active")
            }
            if let roomName = activeOtherRoomDisplayName {
                return String(localized: "Active in \(roomName)")
            }
            return String(localized: "Active in another room")
        }()

        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            HStack(spacing: SynaraSpacing.small) {
                waveformOrb(animated: service.isDownlinkPlaying)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Voice")
                        .font(SynaraTypography.supporting.weight(.semibold))
                        .foregroundStyle(SynaraColor.primaryText)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(SynaraTypography.fineMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    SynaraHaptics.trigger(.lightImpact)
                    service.endSession()
                } label: {
                    HStack(spacing: SynaraSpacing.xSmall) {
                        Image(systemName: "phone.down.fill")
                            .font(.caption2.weight(.semibold))
                        Text("End")
                            .font(SynaraTypography.chipLabel)
                    }
                    .foregroundStyle(SynaraColor.criticalText)
                    .padding(.horizontal, SynaraSpacing.medium)
                    .frame(minHeight: SynaraHitTarget.minimum)
                    .background(SynaraColor.critical.opacity(0.14))
                    .clipShape(Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(SynaraColor.criticalText, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("End Live Voice")
                .accessibilityIdentifier("LiveVoiceOtherRoomEndButton")
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    elsewhereActionButtons
                }
            } else {
                HStack(spacing: SynaraSpacing.small) {
                    elsewhereActionButtons
                }
            }
        }
    }

    @ViewBuilder
    private var elsewhereActionButtons: some View {
        if service.isStandaloneSession {
            Button {
                SynaraHaptics.trigger(.lightImpact)
                environment.router.present(.generalVoice)
            } label: {
                Text("Open")
                    .font(SynaraTypography.chipLabel)
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                    .padding(.horizontal, SynaraSpacing.medium)
                    .background(SynaraColor.pushButton)
                    .clipShape(Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(SynaraColor.controlOutline, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("LiveVoiceOpenGeneralButton")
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
                Text("Move here")
                    .font(SynaraTypography.chipLabel)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                    .padding(.horizontal, SynaraSpacing.medium)
                    .background(liveVoiceAccentFill)
                    .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("LiveVoiceStartButton")
        }
    }

    private var errorBanner: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SynaraColor.critical)
            Text(service.errorMessage ?? String(localized: "Live Voice error"))
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.criticalText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: SynaraSpacing.xSmall)
            Button("Dismiss") {
                service.dismissError()
            }
            .font(SynaraTypography.chipLabel)
            .foregroundStyle(SynaraColor.primaryText)
            .frame(minHeight: SynaraHitTarget.minimum)
        }
    }

    @ViewBuilder
    private var activeSessionContent: some View {
        let isSummarySession = service.activeMode == .qa

        // Row 1: Orb + concise status/caption + Overflow options menu + End
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                HStack(alignment: .top, spacing: SynaraSpacing.small) {
                    waveformOrb(animated: service.state == .connecting || service.isDownlinkPlaying || isSummarySession)
                    statusAndCaptionBlock
                }
                HStack(spacing: SynaraSpacing.small) {
                    if isSummarySession == false && service.state != .connecting {
                        optionsMenuButton
                    }
                    Spacer()
                    endCallButton
                }
            }
        } else {
            HStack(spacing: SynaraSpacing.small) {
                waveformOrb(animated: service.state == .connecting || service.isDownlinkPlaying || isSummarySession)
                statusAndCaptionBlock
                if isSummarySession == false && service.state != .connecting {
                    optionsMenuButton
                }
                endCallButton
            }
        }

        if let notice = service.lastDelegateNotice, notice.isEmpty == false {
            HStack(spacing: SynaraSpacing.xSmall) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(SynaraColor.success)
                Text(notice)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.successText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("LiveVoiceDelegateNotice")
        }

        // In-call transient error with explicit dismiss button so it never gets stuck.
        if let errorMessage = service.errorMessage, errorMessage.isEmpty == false {
            HStack(spacing: SynaraSpacing.xSmall) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(SynaraColor.critical)
                Text(errorMessage)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.criticalText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: SynaraSpacing.xSmall)
                Button {
                    service.dismissError()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss error")
                .accessibilityIdentifier("LiveVoiceDismissErrorButton")
            }
            .accessibilityIdentifier("LiveVoiceErrorText")
        }

        // Row 2: Clean, unclipped primary talk/mute control + Read replies toggle.
        if isSummarySession == false && service.state != .connecting {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    primaryMicControl
                    readRepliesToggleButton(expanded: true)
                }
            } else {
                HStack(spacing: SynaraSpacing.small) {
                    primaryMicControl
                    readRepliesToggleButton(expanded: false)
                }
            }
        }
    }

    private var statusAndCaptionBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(statusTitle)
                .font(SynaraTypography.supporting.weight(.semibold))
                .foregroundStyle(SynaraColor.primaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

            if service.liveCaption.isEmpty == false {
                Text(service.liveCaption)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .truncationMode(.head)
                    .accessibilityIdentifier("LiveVoiceCaptionText")
            } else if let routeLabel = service.audioRouteLabel {
                Text(service.isPushToTalk ? "\(routeLabel) · Push-to-talk" : "\(routeLabel) · Hands-free")
                    .font(SynaraTypography.fineMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var endCallButton: some View {
        Button {
            SynaraHaptics.trigger(.lightImpact)
            isHoldingPushToTalk = false
            service.endSession()
        } label: {
            HStack(spacing: SynaraSpacing.xSmall) {
                Image(systemName: "phone.down.fill")
                    .font(.caption2.weight(.semibold))
                Text("End")
                    .font(SynaraTypography.chipLabel)
            }
            .foregroundStyle(SynaraColor.criticalText)
            .padding(.horizontal, SynaraSpacing.medium)
            .frame(minHeight: SynaraHitTarget.minimum)
            .background(SynaraColor.critical.opacity(0.14))
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(SynaraColor.criticalText, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("End Live Voice")
        .accessibilityIdentifier("LiveVoiceEndButton")
    }

    private var optionsMenuButton: some View {
        Menu {
            Section(service.isMicModeLocked ? "Microphone mode (reconnect to change)" : "Microphone mode") {
                Button {
                    updateMicMode(ptt: true)
                } label: {
                    if service.isPushToTalk {
                        Label("Push-to-talk", systemImage: "checkmark")
                    } else {
                        Text("Push-to-talk")
                    }
                }
                .disabled(service.isMicModeLocked)

                Button {
                    updateMicMode(ptt: false)
                } label: {
                    if service.isPushToTalk == false {
                        Label("Hands-free", systemImage: "checkmark")
                    } else {
                        Text("Hands-free")
                    }
                }
                .disabled(service.isMicModeLocked)
            }

            Section("Reply summary depth") {
                ForEach([LiveVoiceReplyDetail.brief, .balanced, .detailed], id: \.self) { detail in
                    Button {
                        updateReplyDetail(detail)
                    } label: {
                        let label: String = switch detail {
                        case .brief: String(localized: "Brief")
                        case .balanced: String(localized: "Balanced")
                        case .detailed: String(localized: "Detailed")
                        }
                        if replyDetail == detail {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            }

            if let route = service.audioRouteLabel {
                Section("Audio") {
                    Label(
                        service.hardwareAECActive ? "\(route) (Echo cancellation)" : route,
                        systemImage: "speaker.wave.2"
                    )
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3.weight(.medium))
                .foregroundStyle(SynaraColor.secondaryText)
                .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Live Voice options")
        .accessibilityIdentifier("LiveVoiceOptionsMenuButton")
    }

    @ViewBuilder
    private var primaryMicControl: some View {
        if service.isPushToTalk {
            holdToSpeakControl
        } else {
            Button {
                SynaraHaptics.trigger(.selection)
                service.toggleMute()
            } label: {
                HStack(spacing: SynaraSpacing.small) {
                    Image(systemName: service.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.footnote.weight(.semibold))
                    Text(service.isMuted ? String(localized: "Muted") : String(localized: "Mute"))
                        .font(SynaraTypography.chipLabel)
                }
                .foregroundStyle(service.isMuted ? SynaraColor.warningText : SynaraColor.primaryText)
                .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                .padding(.horizontal, SynaraSpacing.medium)
                .background(
                    service.isMuted
                        ? SynaraColor.warning.opacity(0.16)
                        : SynaraColor.pushButton
                )
                .clipShape(Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            service.isMuted ? SynaraColor.warningText : SynaraColor.controlOutline,
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(service.isMuted ? "Unmute microphone" : "Mute microphone")
            .accessibilityIdentifier("LiveVoiceMuteButton")
        }
    }

    private func readRepliesToggleButton(expanded: Bool) -> some View {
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
            HStack(spacing: SynaraSpacing.xSmall) {
                Image(systemName: autoSpeakReplies ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.caption.weight(.semibold))
                Text("Read replies")
                    .font(SynaraTypography.chipLabel)
                    .lineLimit(1)
            }
            .foregroundStyle(autoSpeakReplies ? liveVoiceAccentText : SynaraColor.secondaryText)
            .frame(maxWidth: expanded ? .infinity : nil, minHeight: SynaraHitTarget.minimum)
            .padding(.horizontal, SynaraSpacing.medium)
            .background(
                autoSpeakReplies
                    ? liveVoiceAccentText.opacity(0.14)
                    : SynaraColor.pushButton
            )
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        autoSpeakReplies ? liveVoiceAccentText : SynaraColor.controlOutline,
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !expanded, vertical: false)
        .accessibilityLabel("Read agent replies aloud")
        .accessibilityValue(autoSpeakReplies ? "On" : "Off")
        .accessibilityIdentifier("LiveVoiceReadRepliesButton")
    }

    private func updateMicMode(ptt: Bool) {
        guard service.isMicModeLocked == false else { return }
        service.setPushToTalk(ptt, settings: environment.settings)
        if ptt && service.isMuted {
            service.toggleMute()
        }
        Task {
            let synced = LiveVoiceSettings.syncedSettings(from: environment.settings)
            _ = try? await environment.matrix.setLiveVoiceSettings(synced)
        }
    }

    private func updateReplyDetail(_ detail: LiveVoiceReplyDetail) {
        environment.settings.setString(detail.storageValue, for: LiveVoiceSettings.roomReplyDetailKey)
        service.setRoomReplyDetail(detail)
        settingsVersion &+= 1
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
            let base = String(localized: "Connecting…")
            if let roomName = currentRoomDisplayName {
                return "\(base) · \(roomName)"
            }
            return base
        case .connected:
            let base: String
            if service.activeMode == .qa {
                base = service.isDownlinkPlaying
                    ? String(localized: "Reading summary")
                    : String(localized: "Summarizing…")
            } else if service.isDownlinkPlaying {
                base = String(localized: "Speaking")
            } else if service.isPushToTalk {
                base = service.isPushToTalkPressed
                    ? String(localized: "Listening")
                    : String(localized: "Ready")
            } else {
                base = service.isMuted
                    ? String(localized: "Muted")
                    : String(localized: "Listening")
            }
            if let roomName = currentRoomDisplayName {
                return "\(base) · \(roomName)"
            }
            return base
        case .paused:
            let base = String(localized: "Paused")
            if let roomName = currentRoomDisplayName {
                return "\(base) · \(roomName)"
            }
            return base
        case .error:
            return String(localized: "Live Voice error")
        }
    }

    private func waveformOrb(animated: Bool) -> some View {
        let level = CGFloat(min(1, max(0, service.isMuted ? 0 : service.micLevel)))
        let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.8, 0.5]
        return ZStack {
            Circle()
                .fill(accentColor.opacity(0.16))
                .frame(width: 36, height: 36)
                .overlay(
                    Circle().strokeBorder(accentColor.opacity(0.55), lineWidth: 1)
                )

            HStack(spacing: 2) {
                ForEach(0..<weights.count, id: \.self) { index in
                    let height: CGFloat = animated
                        ? (8 + weights[index] * 8)
                        : max(4, 4 + level * weights[index] * 12)
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: 2, height: height)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: level)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var holdToSpeakControl: some View {
        let active = isHoldingPushToTalk || service.isPushToTalkPressed
        return HStack(spacing: SynaraSpacing.small) {
            Image(systemName: active ? "waveform" : "mic.fill")
                .font(.footnote.weight(.semibold))
            Text(active ? String(localized: "Speaking…") : String(localized: "Hold to speak"))
                .font(SynaraTypography.chipLabel)
                .lineLimit(1)
        }
        .foregroundStyle(active ? Color.white : liveVoiceAccentText)
        .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
        .padding(.horizontal, SynaraSpacing.medium)
        .background(active ? liveVoiceAccentFill : liveVoiceAccentText.opacity(0.14))
        .clipShape(Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(active ? Color.clear : SynaraColor.controlOutline, lineWidth: 1)
                .allowsHitTesting(false)
        )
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
        .accessibilityLabel(active ? "Stop speaking" : "Hold to speak")
        .accessibilityHint("Double tap to toggle speaking with VoiceOver, or touch and hold.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            let next = !(isHoldingPushToTalk || service.isPushToTalkPressed)
            isHoldingPushToTalk = next
            SynaraHaptics.trigger(.lightImpact)
            service.setPushToTalkPressed(next)
        }
        .accessibilityIdentifier("LiveVoicePushToTalkButton")
    }
}

/// Dedicated standalone Live Voice sheet for talking directly with the
/// configured voice endpoint outside any Matrix room.
struct GeneralLiveVoiceSheet: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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

    private var connectionMetaLabel: String {
        _ = settingsVersion
        let raw = LiveVoiceSettings.endpointURLString(in: environment.settings)
        if let host = URL(string: raw)?.host, host.isEmpty == false {
            return "\(configuredProtocol.displayTitle) · \(host)"
        }
        return configuredProtocol.displayTitle
    }

    private var isGeneralActive: Bool {
        service.isStandaloneSession
    }

    private var isGeneralConnecting: Bool {
        service.isStandaloneSession && service.state == .connecting
    }

    private var isGeneralError: Bool {
        guard case .error = service.state,
              (service.errorMessage ?? "").isEmpty == false else {
            return false
        }
        return service.lastErrorMode == nil || service.lastErrorMode == .general
    }

    private var accentColor: Color {
        if isGeneralError { return SynaraColor.critical }
        if service.isDownlinkPlaying { return liveVoiceSpeakingText }
        if service.isPushToTalk == false && service.isMuted { return SynaraColor.secondaryText }
        return liveVoiceAccentText
    }

    private var statusTitle: String {
        switch service.state {
        case .disconnected:
            return isConfigured
                ? String(localized: "Ready to connect")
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
                    : String(localized: "Ready to speak")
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
                VStack(spacing: dynamicTypeSize.isAccessibilitySize ? SynaraSpacing.small : SynaraSpacing.medium) {
                    headerBadges

                    heroOrb
                        .padding(.top, SynaraSpacing.xSmall)

                    VStack(spacing: SynaraSpacing.xSmall) {
                        Text(statusTitle)
                            .font(SynaraTypography.screenTitle)
                            .foregroundStyle(SynaraColor.primaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("GeneralLiveVoiceStatusText")

                        Text(connectionMetaLabel)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .truncationMode(.middle)
                    }

                    if service.liveCaption.isEmpty == false {
                        Text(service.liveCaption)
                            .font(SynaraTypography.body)
                            .foregroundStyle(SynaraColor.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(SynaraSpacing.medium)
                            .background(
                                SynaraColor.secondarySurface,
                                in: RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                                    .strokeBorder(accentColor.opacity(0.28), lineWidth: 1)
                            )
                            .accessibilityIdentifier("GeneralLiveVoiceCaptionText")
                    }

                    if isGeneralError, let errorMessage = service.errorMessage {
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
                            in: RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                        )
                        .accessibilityIdentifier("GeneralLiveVoiceErrorText")
                    }

                    if isConfigured == false {
                        VStack(spacing: SynaraSpacing.medium) {
                            Text("Configure a voice provider in Settings › Voice assistant to start a direct conversation.")
                                .font(SynaraTypography.supporting)
                                .foregroundStyle(SynaraColor.secondaryText)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, SynaraSpacing.medium)

                            Button {
                                SynaraHaptics.trigger(.lightImpact)
                                dismiss()
                                environment.router.openSettings(page: .voice)
                            } label: {
                                Label("Open Voice assistant settings", systemImage: "gearshape")
                                    .font(SynaraTypography.body.weight(.semibold))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, SynaraSpacing.large)
                                    .frame(minHeight: SynaraHitTarget.minimum)
                                    .background(liveVoiceAccentFill)
                                    .clipShape(Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("GeneralLiveVoiceOpenSettingsButton")
                        }
                    }
                }
                .frame(maxWidth: SynaraMetrics.readableSettingsWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, SynaraSpacing.large)
                .padding(.top, SynaraSpacing.small)
                .padding(.bottom, SynaraSpacing.large)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                controlsFooter
                    .frame(maxWidth: SynaraMetrics.readableSettingsWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, SynaraSpacing.large)
                    .padding(.top, SynaraSpacing.medium)
                    .padding(.bottom, SynaraSpacing.medium)
                    .background(SynaraColor.elevatedSurface)
                    .overlay(alignment: .top) {
                        Divider().opacity(0.45)
                    }
            }
            .background(SynaraColor.surface.ignoresSafeArea())
            .navigationTitle("Live Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isGeneralActive ? String(localized: "Minimize") : String(localized: "Done")) {
                        if isGeneralError {
                            service.dismissError()
                        }
                        dismiss()
                    }
                    .accessibilityIdentifier("GeneralLiveVoiceCloseButton")
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.72), .large])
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
            // Hydrate synced settings and token on mount before connecting so launching
            // from the Room List works even if no room timeline has opened yet.
            if case .signedIn = environment.session.currentState {
                if let synced = await environment.matrix.liveVoiceSettingsSnapshot() {
                    LiveVoiceSettings.applySyncedSettings(synced, to: environment.settings)
                    settingsVersion &+= 1
                }
                let raw = LiveVoiceSettings.endpointURLString(in: environment.settings)
                let validation = LiveVoiceSettings.validateEndpointURL(raw)
                let origin = (validation.valid && validation.normalizedUrl.isEmpty == false)
                    ? SynaraCore.liveVoiceEndpointOriginKey(
                        protocol: LiveVoiceSettings.voiceProtocol(in: environment.settings),
                        endpointUrl: validation.normalizedUrl
                    )
                    : nil
                await service.syncBearerToken(using: environment.matrix, boundOrigin: origin)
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
        HStack(spacing: SynaraSpacing.small) {
            badgePill(text: String(localized: "Direct"), color: liveVoiceAccentText)

            if let routeLabel = service.audioRouteLabel {
                badgePill(text: routeLabel, color: SynaraColor.secondaryText)
            }
        }
    }

    private func badgePill(text: String, color: Color) -> some View {
        Text(text)
            .font(SynaraTypography.fineMetaBold)
            .foregroundStyle(color)
            .padding(.horizontal, SynaraSpacing.medium)
            .padding(.vertical, SynaraSpacing.xSmall)
            .background(color.opacity(0.14))
            .clipShape(Capsule(style: .continuous))
            .lineLimit(1)
    }

    private var heroOrb: some View {
        let level = CGFloat(min(1, max(0, service.isMuted ? 0 : service.micLevel)))
        let weights: [CGFloat] = [0.38, 0.72, 1.0, 0.86, 0.62, 0.9, 0.44]
        let animated = service.state == .connecting || service.isDownlinkPlaying
        let isCompact = dynamicTypeSize.isAccessibilitySize
        let outerSize: CGFloat = isCompact ? 104 : 144
        let ringSize: CGFloat = isCompact ? 88 : 120
        let coreSize: CGFloat = isCompact ? 80 : 108
        let haloScale: CGFloat = reduceMotion
            ? 1.0
            : (animated ? (pulseAura ? 1.1 : 0.94) : (0.96 + level * 0.2))

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accentColor.opacity(0.28),
                            liveVoiceSpeakingText.opacity(service.isDownlinkPlaying ? 0.18 : 0.06),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 12,
                        endRadius: outerSize / 2
                    )
                )
                .frame(width: outerSize, height: outerSize)
                .scaleEffect(haloScale)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)

            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            accentColor.opacity(0.85),
                            liveVoiceSpeakingText.opacity(0.45),
                            accentColor.opacity(0.18),
                            accentColor.opacity(0.85),
                        ],
                        center: .center
                    ),
                    lineWidth: 2
                )
                .frame(width: ringSize, height: ringSize)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accentColor.opacity(0.18),
                            SynaraColor.secondarySurface,
                        ],
                        center: .topLeading,
                        startRadius: 8,
                        endRadius: coreSize * 0.6
                    )
                )
                .frame(width: coreSize, height: coreSize)
                .shadow(color: accentColor.opacity(0.2), radius: 12, y: 4)

            HStack(spacing: SynaraSpacing.xSmall) {
                ForEach(0..<weights.count, id: \.self) { index in
                    let maxBar: CGFloat = isCompact ? 24 : 36
                    let height: CGFloat = animated
                        ? (8 + weights[index] * (pulseAura && reduceMotion == false ? maxBar * 0.72 : maxBar * 0.44))
                        : max(8, 8 + level * weights[index] * maxBar)
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: 4, height: height)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: level)
                }
            }
        }
        .frame(height: outerSize)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var controlsFooter: some View {
        VStack(spacing: SynaraSpacing.medium) {
            if isGeneralConnecting {
                HStack(spacing: SynaraSpacing.small) {
                    HStack(spacing: SynaraSpacing.small) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Connecting…")
                            .font(SynaraTypography.body.weight(.semibold))
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                    .padding(.vertical, SynaraSpacing.small)
                    .background(SynaraColor.pushButton)
                    .clipShape(Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(SynaraColor.controlOutline, lineWidth: 1)
                            .allowsHitTesting(false)
                    )

                    Button {
                        SynaraHaptics.trigger(.lightImpact)
                        service.endSession()
                        dismiss()
                    } label: {
                        Text("Cancel")
                            .font(SynaraTypography.body.weight(.semibold))
                            .foregroundStyle(SynaraColor.criticalText)
                            .padding(.horizontal, SynaraSpacing.large)
                            .frame(minHeight: SynaraHitTarget.minimum)
                            .background(SynaraColor.critical.opacity(0.14))
                            .clipShape(Capsule(style: .continuous))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(SynaraColor.criticalText, lineWidth: 1)
                                    .allowsHitTesting(false)
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityIdentifier("GeneralLiveVoiceEndButton")
                }
            } else if isGeneralActive {
                // Push-to-talk / Hands-free native segmented control
                Picker(
                    "Microphone mode",
                    selection: Binding(
                        get: { service.isPushToTalk },
                        set: { next in
                            SynaraHaptics.trigger(.selection)
                            updateMicMode(ptt: next)
                        }
                    )
                ) {
                    Text("Push-to-talk").tag(true)
                    Text("Hands-free").tag(false)
                }
                .pickerStyle(.segmented)
                .disabled(service.isMicModeLocked)
                .accessibilityIdentifier("GeneralLiveVoiceModeToggle")

                if service.isMicModeLocked {
                    Text("Reconnect to switch microphone mode on Gemini Live.")
                        .font(SynaraTypography.fineMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .multilineTextAlignment(.center)
                }

                // Side-by-side primary action + End (stacks vertically at accessibility sizes).
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: SynaraSpacing.small) {
                        generalPrimaryActionButton
                        generalEndButton(fullWidth: true)
                    }
                } else {
                    HStack(spacing: SynaraSpacing.small) {
                        generalPrimaryActionButton
                        generalEndButton(fullWidth: false)
                    }
                }
            } else if isConfigured {
                Button {
                    SynaraHaptics.trigger(.lightImpact)
                    Task {
                        await service.connectGeneral(settings: environment.settings)
                    }
                } label: {
                    HStack(spacing: SynaraSpacing.small) {
                        Image(systemName: "waveform")
                            .font(.body.weight(.semibold))
                        Text(isGeneralError ? String(localized: "Try Again") : String(localized: "Start Live Voice"))
                            .font(SynaraTypography.body.weight(.semibold))
                    }
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                    .padding(.vertical, SynaraSpacing.small)
                    .background(liveVoiceAccentFill)
                    .clipShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("GeneralLiveVoiceStartButton")
            }
        }
    }

    @ViewBuilder
    private var generalPrimaryActionButton: some View {
        if service.state == .paused {
            Button {
                SynaraHaptics.trigger(.lightImpact)
                service.resumeAfterInterruption()
            } label: {
                Label("Resume", systemImage: "play.fill")
                    .font(SynaraTypography.body.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                    .padding(.vertical, SynaraSpacing.small)
                    .background(liveVoiceAccentFill)
                    .clipShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("GeneralLiveVoiceResumeButton")
        } else if service.isPushToTalk {
            generalHoldToSpeakButton
        } else {
            Button {
                SynaraHaptics.trigger(.selection)
                service.toggleMute()
            } label: {
                HStack(spacing: SynaraSpacing.small) {
                    Image(systemName: service.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.body.weight(.semibold))
                    Text(service.isMuted ? String(localized: "Muted") : String(localized: "Mute"))
                        .font(SynaraTypography.body.weight(.semibold))
                }
                .foregroundStyle(service.isMuted ? SynaraColor.warningText : SynaraColor.primaryText)
                .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
                .padding(.vertical, SynaraSpacing.small)
                .background(
                    service.isMuted
                        ? SynaraColor.warning.opacity(0.18)
                        : SynaraColor.pushButton
                )
                .clipShape(Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            service.isMuted ? SynaraColor.warningText : SynaraColor.controlOutline,
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("GeneralLiveVoiceMuteButton")
        }
    }

    private func generalEndButton(fullWidth: Bool) -> some View {
        Button {
            SynaraHaptics.trigger(.lightImpact)
            isHoldingPushToTalk = false
            service.endSession()
            dismiss()
        } label: {
            HStack(spacing: SynaraSpacing.small) {
                Image(systemName: "phone.down.fill")
                    .font(.callout.weight(.semibold))
                Text("End")
                    .font(SynaraTypography.body.weight(.semibold))
            }
            .foregroundStyle(SynaraColor.criticalText)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: SynaraHitTarget.minimum)
            .padding(.horizontal, SynaraSpacing.large)
            .padding(.vertical, SynaraSpacing.small)
            .background(SynaraColor.critical.opacity(0.14))
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(SynaraColor.criticalText, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fullWidth, vertical: false)
        .accessibilityLabel("End Live Voice")
        .accessibilityIdentifier("GeneralLiveVoiceEndButton")
    }

    private var generalHoldToSpeakButton: some View {
        let active = isHoldingPushToTalk || service.isPushToTalkPressed
        return HStack(spacing: SynaraSpacing.small) {
            Image(systemName: active ? "waveform" : "mic.fill")
                .font(.body.weight(.semibold))
            Text(active ? String(localized: "Speaking…") : String(localized: "Hold to speak"))
                .font(SynaraTypography.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(active ? Color.white : liveVoiceAccentText)
        .frame(maxWidth: .infinity, minHeight: SynaraHitTarget.minimum)
        .padding(.vertical, SynaraSpacing.small)
        .padding(.horizontal, SynaraSpacing.medium)
        .background(active ? liveVoiceAccentFill : liveVoiceAccentText.opacity(0.14))
        .clipShape(Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(active ? Color.clear : SynaraColor.controlOutline, lineWidth: 1)
                .allowsHitTesting(false)
        )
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
        .accessibilityLabel(active ? "Stop speaking" : "Hold to speak")
        .accessibilityHint("Double tap to toggle speaking with VoiceOver, or touch and hold.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            let next = !(isHoldingPushToTalk || service.isPushToTalkPressed)
            isHoldingPushToTalk = next
            SynaraHaptics.trigger(.lightImpact)
            service.setPushToTalkPressed(next)
        }
        .accessibilityIdentifier("GeneralLiveVoicePushToTalkButton")
    }

    private func updateMicMode(ptt: Bool) {
        guard service.isMicModeLocked == false else { return }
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

/// Compact floating pill shown while a standalone Direct Live Voice session
/// is active and its sheet has been minimized on non-room views (Room List,
/// Activity, Later, Settings). Suppressed while a Room's `LiveVoiceBarView`
/// is visible so the user never sees duplicate banners or stacked End buttons.
struct ActiveGeneralLiveVoicePill: View {
    let onOpen: () -> Void
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var service = LiveVoiceService.shared

    var body: some View {
        let accent = service.isDownlinkPlaying ? liveVoiceSpeakingText : liveVoiceAccentText
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                    openButton(accent: accent)
                    endButton(fullWidth: true)
                }
            } else {
                HStack(spacing: SynaraSpacing.small) {
                    openButton(accent: accent)
                    Spacer(minLength: SynaraSpacing.xSmall)
                    endButton(fullWidth: false)
                }
            }
        }
        .padding(.horizontal, SynaraSpacing.large)
        .padding(.vertical, SynaraSpacing.small)
        .background(
            SynaraColor.elevatedSurface,
            in: RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                .strokeBorder(SynaraColor.controlOutline, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
        .padding(.horizontal, SynaraSpacing.large)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ActiveGeneralLiveVoicePill")
    }

    private func openButton(accent: Color) -> some View {
        Button(action: onOpen) {
            HStack(spacing: SynaraSpacing.small) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.16))
                        .frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(accent.opacity(0.5), lineWidth: 1))
                    Image(systemName: "waveform")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Voice")
                        .font(SynaraTypography.supporting.weight(.semibold))
                        .foregroundStyle(SynaraColor.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    Text(pillStatusSubtitle)
                        .font(SynaraTypography.fineMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                }
            }
            .frame(minHeight: SynaraHitTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ActiveGeneralLiveVoiceOpenButton")
    }

    private var pillStatusSubtitle: String {
        let isRoom = service.isStandaloneSession == false && service.activeRoomID != nil
        let resolvedRoomName: String? = {
            guard isRoom, let roomID = service.activeRoomID,
                let name = environment.roomList.roomDisplayName(roomID: roomID)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                name.isEmpty == false else {
                return nil
            }
            return name
        }()
        let scope = isRoom ? (resolvedRoomName ?? String(localized: "Room")) : String(localized: "Direct")
        if service.state == .connecting {
            return String(localized: "Connecting · \(scope)")
        }
        if service.isDownlinkPlaying {
            return String(localized: "Speaking · \(scope)")
        }
        if service.isPushToTalk == false && service.isMuted {
            return String(localized: "Muted · \(scope)")
        }
        return isRoom
            ? String(localized: "\(scope) · Tap to return")
            : String(localized: "Direct · Tap to open")
    }

    private func endButton(fullWidth: Bool) -> some View {
        Button {
            SynaraHaptics.trigger(.lightImpact)
            service.endSession()
        } label: {
            HStack(spacing: SynaraSpacing.xSmall) {
                Image(systemName: "phone.down.fill")
                    .font(.caption2.weight(.semibold))
                Text("End")
                    .font(SynaraTypography.chipLabel)
            }
            .foregroundStyle(SynaraColor.criticalText)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: SynaraHitTarget.minimum)
            .padding(.horizontal, SynaraSpacing.medium)
            .background(SynaraColor.critical.opacity(0.14))
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(SynaraColor.criticalText, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("End Live Voice")
        .accessibilityIdentifier("ActiveGeneralLiveVoiceEndButton")
    }
}
