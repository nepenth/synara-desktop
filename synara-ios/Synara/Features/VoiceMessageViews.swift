import SwiftUI

/// Inline audio and MSC3245 voice message player rendered directly inside the
/// iOS room timeline. Supports interactive waveform/progress scrubbing,
/// 1x/1.25x/1.5x speed cycling, sharing/downloading, and sequential hands-free
/// auto-play for live incoming non-self voice replies.
struct TimelineAudioPlayerView: View {
    let resource: MediaResource
    let roomID: String
    let eventID: String?
    let senderID: String
    let currentUserID: String
    let messageTimestamp: Date
    let onOpenMedia: (MediaResource) -> Void

    @Environment(\.appEnvironment) private var environment
    @ObservedObject private var coordinator = RoomVoiceCoordinator.shared

    private var isActive: Bool {
        coordinator.activeHandleID == resource.id
    }

    private var isPlaying: Bool {
        isActive && coordinator.isPlaying
    }

    private var isLoading: Bool {
        coordinator.loadingHandleIDs.contains(resource.id)
    }

    private var hasFailed: Bool {
        coordinator.failedHandleIDs.contains(resource.id)
    }

    private var totalDurationMilliseconds: UInt64? {
        if isActive, coordinator.duration > 0 {
            return UInt64(coordinator.duration * 1000)
        }
        return resource.durationMilliseconds
    }

    private var currentMilliseconds: UInt64 {
        isActive ? UInt64(max(0, coordinator.currentTime * 1000)) : 0
    }

    private var progress: Double {
        guard let total = totalDurationMilliseconds, total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(currentMilliseconds) / Double(total)))
    }

    private var waveformBars: [CGFloat]? {
        let normalized = VoiceMessageLogic.normalizeWaveformForDisplay(resource.waveform, targetBars: 36)
        if normalized.isEmpty == false {
            return normalized
        }
        return resource.isVoiceMessage ? VoiceMessageLogic.fallbackVoiceWaveform : nil
    }

    private var timeLabel: String {
        if hasFailed {
            return String(localized: "Could not play audio")
        }
        let elapsed = VoiceMessageLogic.formatDuration(milliseconds: currentMilliseconds)
        let total = totalDurationMilliseconds.map { VoiceMessageLogic.formatDuration(milliseconds: $0) }
        if isPlaying || currentMilliseconds > 0 {
            if let total {
                return "\(elapsed) / \(total)"
            }
            return elapsed
        }
        return total ?? "0:00"
    }

    private var speedLabel: String {
        let rate = coordinator.playbackRate
        if rate == 1.0 { return "1×" }
        if rate == 1.25 { return "1.25×" }
        return "1.5×"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            HStack(spacing: SynaraSpacing.small) {
                Button {
                    coordinator.togglePlay(
                        roomID: roomID,
                        handleID: resource.id,
                        mimeType: resource.resolvedMimeType
                    ) {
                        await environment.mediaLoader.loadMediaData(for: resource)
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(SynaraColor.accent.opacity(0.16))
                            .frame(width: 36, height: 36)
                        if isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(SynaraColor.accent)
                        } else {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(SynaraColor.accent)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isPlaying
                        ? (resource.isVoiceMessage ? "Pause voice message" : "Pause audio")
                        : (resource.isVoiceMessage ? "Play voice message" : "Play audio")
                )

                VStack(alignment: .leading, spacing: 4) {
                    if resource.isVoiceMessage == false {
                        HStack(spacing: SynaraSpacing.small) {
                            Text(resource.safeDescription)
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(timeLabel)
                                .font(SynaraTypography.messageMeta.monospacedDigit())
                                .foregroundStyle(SynaraColor.tertiaryText)
                        }
                    }

                    scrubberView

                    if resource.isVoiceMessage {
                        Text(timeLabel)
                            .font(SynaraTypography.messageMeta.monospacedDigit())
                            .foregroundStyle(hasFailed ? SynaraColor.criticalText : SynaraColor.tertiaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    coordinator.cyclePlaybackRate()
                } label: {
                    Text(speedLabel)
                        .font(SynaraTypography.messageMeta.monospacedDigit().weight(.semibold))
                        .foregroundStyle(SynaraColor.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(SynaraColor.secondarySurface)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Playback speed \(speedLabel)")

                Button {
                    onOpenMedia(resource)
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(SynaraColor.secondaryText)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Download \(resource.safeDescription)")
            }

            if let caption = resource.caption, caption.isEmpty == false {
                if let html = resource.formattedCaption, html.isEmpty == false {
                    MatrixFormattedMessageView(
                        fallbackBody: caption,
                        html: html,
                        font: SynaraTypography.messageBody
                    )
                } else {
                    Text(caption)
                        .font(SynaraTypography.messageBody)
                        .foregroundStyle(SynaraColor.primaryText)
                }
            }
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.small)
        .synaraCard(fill: SynaraColor.surface)
        .task(id: "\(roomID)|\(eventID ?? resource.id)|\(coordinator.isHandsFreeEnabled(in: roomID))") {
            guard roomID.isEmpty == false else { return }
            coordinator.enqueueHandsFreeIfEligible(
                roomID: roomID,
                handleID: resource.id,
                mimeType: resource.resolvedMimeType,
                isVoice: resource.isVoiceMessage,
                eventID: eventID,
                senderID: senderID,
                currentUserID: currentUserID,
                messageTimestamp: messageTimestamp
            ) {
                await environment.mediaLoader.loadMediaData(for: resource)
            }
        }
    }

    @ViewBuilder
    private var scrubberView: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            Group {
                if let bars = waveformBars {
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { index, amp in
                            let barProgress = Double(index) / Double(max(1, bars.count))
                            let isPlayed = progress > 0 && barProgress <= progress
                            Capsule(style: .continuous)
                                .fill(isPlayed ? SynaraColor.accent : SynaraColor.separator)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, amp * 22))
                        }
                    }
                    .frame(height: 24, alignment: .center)
                } else {
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(SynaraColor.separator)
                            .frame(height: 4)
                        Capsule(style: .continuous)
                            .fill(SynaraColor.accent)
                            .frame(width: width * progress, height: 4)
                    }
                    .frame(height: 18, alignment: .center)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        let fraction = Double(value.location.x / width)
                        coordinator.seek(handleID: resource.id, fraction: fraction)
                    }
            )
        }
        .frame(height: waveformBars == nil ? 18 : 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(resource.isVoiceMessage ? "Voice message timeline" : "Audio timeline")
        .accessibilityValue(timeLabel)
    }
}

/// Inline recording bar shown in the iOS composer while recording a voice note.
struct VoiceRecorderComposerBar: View {
    let elapsedMilliseconds: UInt64
    let levels: [Float]
    let isSending: Bool
    let mentionTargetLabel: String?
    let onCancel: () -> Void
    let onSend: () -> Void

    private var paddedLevels: [Float] {
        let slots = 24
        if levels.count >= slots {
            return Array(levels.suffix(slots))
        }
        return Array(repeating: Float(0.08), count: slots - levels.count) + levels
    }

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Circle()
                .fill(SynaraColor.critical)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(VoiceMessageLogic.formatDuration(milliseconds: elapsedMilliseconds))
                .font(SynaraTypography.emphasis.monospacedDigit())
                .foregroundStyle(SynaraColor.primaryText)
                .frame(minWidth: 38, alignment: .leading)

            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(paddedLevels.enumerated()), id: \.offset) { _, level in
                    let clamped = CGFloat(min(1.0, max(0.12, level)))
                    Capsule(style: .continuous)
                        .fill(SynaraColor.accent.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, clamped * 22))
                }
            }
            .frame(height: 24)
            .accessibilityHidden(true)

            if let mentionTargetLabel, mentionTargetLabel.isEmpty == false {
                Text("@\(mentionTargetLabel)")
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(SynaraColor.surface)
                    .clipShape(Capsule(style: .continuous))
            }

            Button(action: onCancel) {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(SynaraColor.secondaryText)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(isSending)
            .accessibilityLabel("Discard voice message")
            .accessibilityIdentifier("VoiceRecorderDiscardButton")

            Button(action: onSend) {
                ZStack {
                    Circle()
                        .fill(SynaraColor.accent)
                        .frame(width: 34, height: 34)
                    if isSending {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.white)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(isSending)
            .accessibilityLabel("Send voice message")
            .accessibilityIdentifier("VoiceRecorderSendButton")
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.xSmall)
        .background(SynaraColor.secondarySurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("VoiceRecorderComposerBar")
    }
}

/// Room Voice Controls sheet: hands-free playback toggle, one-tap `/voice`
/// mode commands, and optional group-room target agent selector.
struct VoiceControlsSheet: View {
    let roomID: String
    let isDirect: Bool
    let roomAgents: [RoomVoiceAgent]
    let sendingMode: HermesVoiceMode?
    let onSendVoiceMode: (HermesVoiceMode) -> Void

    @ObservedObject private var coordinator = RoomVoiceCoordinator.shared
    @Environment(\.dismiss) private var dismiss

    private var handsFreeBinding: Binding<Bool> {
        Binding(
            get: { coordinator.isHandsFreeEnabled(in: roomID) },
            set: { coordinator.setHandsFreeEnabled($0, in: roomID) }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: handsFreeBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hands-free playback")
                                .font(SynaraTypography.body)
                            Text("Auto-play incoming voice replies in this room.")
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                    }
                    .accessibilityIdentifier("HandsFreeVoiceToggle")
                }

                Section {
                    LazyVGrid(
                        columns: [GridItem(.flexible()), GridItem(.flexible())],
                        spacing: SynaraSpacing.small
                    ) {
                        ForEach(HermesVoiceMode.allCases) { mode in
                            Button {
                                onSendVoiceMode(mode)
                            } label: {
                                Text(sendingMode == mode ? "…" : mode.displayTitle)
                                    .font(SynaraTypography.supporting.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(SynaraColor.secondarySurface)
                                    .foregroundStyle(SynaraColor.primaryText)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(sendingMode != nil)
                            .accessibilityLabel(mode.accessibilityActionLabel)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                } header: {
                    Text("Room voice replies")
                } footer: {
                    Text("Send a /voice mode command to voice-capable bots in this room.")
                }

                if isDirect == false && roomAgents.count > 1 {
                    Section("Voice mention target") {
                        ForEach(roomAgents) { agent in
                            let selectedID = coordinator.selectedAgentByRoom[roomID] ?? roomAgents.first?.userID
                            let isSelected = selectedID == agent.userID
                            Button {
                                coordinator.selectedAgentByRoom[roomID] = agent.userID
                            } label: {
                                HStack {
                                    Text(agent.displayName)
                                        .foregroundStyle(SynaraColor.primaryText)
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(SynaraColor.accent)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Voice controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
