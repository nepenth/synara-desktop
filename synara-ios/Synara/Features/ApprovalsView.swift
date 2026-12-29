import SwiftUI

struct ApprovalsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var filter: ApprovalsFilter = .pending
    @State private var inboxItems: [AgentApprovalInboxRecord] = []
    @State private var historyItems: [AgentApprovalHistoryRecord] = []
    @State private var roomNames: [String: String] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var historyUpdatesTask: Task<Void, Never>?
    @State private var dismissedNotificationEventIDs: Set<String> = []

    private var pendingItems: [AgentApprovalInboxRecord] {
        inboxItems
            .filter { $0.status == .pending }
            .sorted { $0.expiresAt < $1.expiresAt }
    }

    private var recentItems: [AgentApprovalInboxRecord] {
        AgentApprovalHistoryProjection.unionRecent(
            inboxItems: inboxItems,
            historyItems: historyItems
        )
    }

    private var visibleItems: [AgentApprovalInboxRecord] {
        filter == .pending ? pendingItems : recentItems
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Approval request filter", selection: $filter) {
                Text("Pending · \(pendingItems.count)").tag(ApprovalsFilter.pending)
                Text("Recent · \(recentItems.count)").tag(ApprovalsFilter.recent)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, SynaraSpacing.large)
            .padding(.vertical, SynaraSpacing.small)
            .accessibilityIdentifier("ApprovalsFilter")

            approvalsContent
        }
        .navigationTitle("Approvals")
        .task {
            load(discoveryActive: true)
            startHistoryUpdates()
        }
        .task {
            // Core's inbox is a snapshot, not a stream: the first call only
            // starts room discovery, and the lease lapses unless renewed. Poll
            // while visible, like desktop, so new prompts appear promptly.
            while Task.isCancelled == false {
                try? await Task.sleep(nanoseconds: Self.inboxRefreshNanoseconds)
                guard Task.isCancelled == false else {
                    return
                }
                await refreshInbox()
            }
        }
        .onDisappear {
            historyUpdatesTask?.cancel()
            historyUpdatesTask = nil
            Task {
                _ = await environment.agentApprovalHistory.loadInbox(discoveryActive: false)
            }
        }
    }

    @ViewBuilder
    private var approvalsContent: some View {
        if isLoading && inboxItems.isEmpty && historyItems.isEmpty && errorMessage == nil {
                List {
                    Section {
                        SynaraSkeletonList(rowCount: 6, showsAvatar: false)
                            .listRowSeparator(.hidden)
                            .listRowInsets(
                                EdgeInsets(
                                    top: SynaraSpacing.xSmall,
                                    leading: SynaraSpacing.large,
                                    bottom: SynaraSpacing.xSmall,
                                    trailing: SynaraSpacing.large
                                )
                            )
                    }
                }
                .listStyle(.insetGrouped)
                .accessibilityIdentifier("ApprovalsLoading")
            } else if let errorMessage, visibleItems.isEmpty {
                SynaraErrorState(title: String(localized: "Could Not Load Approvals"), message: errorMessage) {
                    load(discoveryActive: true)
                }
            } else if visibleItems.isEmpty {
                SynaraEmptyState(
                    title: filter == .pending
                        ? String(localized: "No pending approvals")
                        : String(localized: "No recent requests"),
                    systemImage: filter == .pending ? "checkmark.shield" : "clock",
                    message: filter == .pending
                        ? String(localized: "New approval requests from agents will appear here.")
                        : String(localized: "Decided approvals will appear here after you approve or deny a request.")
                )
            } else {
                List {
                    if filter == .recent {
                        Section {
                            Text("Decisions made from your account on any device.")
                                .font(SynaraTypography.supporting)
                                .foregroundStyle(SynaraColor.secondaryText)
                                .listRowBackground(Color.clear)
                        }
                    }
                    Section {
                        ForEach(visibleItems, id: \.identity) { item in
                            ApprovalsRow(
                                item: item,
                                roomName: roomDisplayName(for: item.roomId),
                                showsDecision: filter == .recent
                            )
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable {
                    await loadAsync(discoveryActive: true)
                }
                .accessibilityIdentifier("ApprovalsList")
        }
    }

    private func roomDisplayName(for roomID: String) -> String {
        RoomDisplayNameLookup.resolve(roomID: roomID, names: roomNames)
    }

    private func load(discoveryActive: Bool) {
        isLoading = true
        Task {
            await loadAsync(discoveryActive: discoveryActive)
        }
    }

    private func loadAsync(discoveryActive: Bool) async {
        async let inboxResult = environment.agentApprovalHistory.loadInbox(discoveryActive: discoveryActive)
        async let historyResult = environment.agentApprovalHistory.loadHistory()
        async let roomListState = environment.roomList.loadRooms()
        let inbox = await inboxResult
        let history = await historyResult
        let rooms = await roomListState

        await MainActor.run {
            roomNames = RoomDisplayNameLookup.names(from: rooms)
            var nextError: String?
            switch inbox {
            case .success(let items):
                inboxItems = items
            case .failure(let error):
                inboxItems = []
                nextError = error.errorDescription
            }
            switch history {
            case .success(let items):
                historyItems = items
            case .failure(let error):
                historyItems = []
                if nextError == nil {
                    nextError = error.errorDescription
                }
            }
            errorMessage = visibleItems.isEmpty ? nextError : nil
            isLoading = false
            dismissResolvedApprovalNotifications()
        }
    }

    static let inboxRefreshNanoseconds: UInt64 = 5_000_000_000

    /// Inbox-only renewal. Keeps the last good list on a transient failure.
    private func refreshInbox() async {
        guard case .success(let items) = await environment.agentApprovalHistory.loadInbox(
            discoveryActive: true
        ) else {
            return
        }
        await MainActor.run {
            // An unchanged poll must not re-render the rows a tap may be on.
            if inboxItems != items {
                inboxItems = items
            }
            if visibleItems.isEmpty == false, errorMessage != nil {
                errorMessage = nil
            }
            dismissResolvedApprovalNotifications()
        }
    }

    private func dismissResolvedApprovalNotifications() {
        var resolved = Set(inboxItems.filter { $0.status != .pending }.map(\.eventId))
        resolved.formUnion(historyItems.map(\.eventId))
        let newlyResolved = resolved.subtracting(dismissedNotificationEventIDs)
        guard newlyResolved.isEmpty == false else {
            return
        }
        dismissedNotificationEventIDs.formUnion(newlyResolved)
        environment.push.removeDeliveredNotifications(forEventIDs: newlyResolved)
    }

    private func startHistoryUpdates() {
        historyUpdatesTask?.cancel()
        historyUpdatesTask = Task {
            for await _ in environment.agentApprovalHistory.historyUpdates() {
                guard Task.isCancelled == false else {
                    return
                }
                await loadAsync(discoveryActive: true)
            }
        }
    }
}

private enum ApprovalsFilter: Hashable {
    case pending
    case recent
}

private struct ApprovalsRow: View {
    @Environment(\.appEnvironment) private var environment
    let item: AgentApprovalInboxRecord
    let roomName: String
    let showsDecision: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: showsDecision ? 60 : 1)) { context in
            let nowMs = context.date.timeIntervalSince1970 * 1000
            let isExpiredLive = !showsDecision && item.status == .pending && nowMs >= item.expiresAt
            Button {
                environment.router.route(
                    to: .room(id: item.roomId, eventID: item.eventId, title: roomName)
                )
            } label: {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    HStack {
                        Text(roomName)
                            .font(SynaraTypography.body.weight(.semibold))
                            .foregroundStyle(SynaraColor.headingText)
                            .lineLimit(1)
                        Spacer(minLength: SynaraSpacing.small)
                        Label(
                            liveStatusLabel(nowMs: nowMs, isExpiredLive: isExpiredLive),
                            systemImage: liveStatusSystemImage(isExpiredLive: isExpiredLive)
                        )
                            .font(SynaraTypography.supporting.weight(.semibold))
                            .foregroundStyle(
                                (item.status == .expired || isExpiredLive)
                                    ? SynaraColor.secondaryText
                                    : SynaraColor.primaryText
                            )
                    }
                    Text(item.sender)
                        .font(SynaraTypography.monoBody)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(1)
                    if let summary = item.summary, summary.isEmpty == false {
                        Text(summary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(SynaraColor.primaryText)
                            .lineLimit(3)
                    } else {
                        Text(item.body)
                            .font(SynaraTypography.roomPreview)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(3)
                    }
                    if let decidedAt = item.decidedAt {
                        Text("Decided \(formatted(decidedAt))")
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.tertiaryText)
                    }
                    Text("Open message")
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, SynaraSpacing.xSmall)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Opens the original message")
            .accessibilityIdentifier("ApprovalsRow-\(item.roomId)-\(item.eventId)")
        }
    }

    private func liveStatusLabel(nowMs: Double, isExpiredLive: Bool) -> String {
        if showsDecision {
            return statusLabel
        }
        if isExpiredLive || item.status == .expired {
            return String(localized: "Expired")
        }
        let seconds = max(0, Int(ceil((item.expiresAt - nowMs) / 1000)))
        if seconds == 0 {
            return String(localized: "Expired")
        }
        if seconds < 60 {
            return String(localized: "\(seconds)s left")
        }
        let minutes = seconds / 60
        let rem = seconds % 60
        return rem == 0
            ? String(localized: "\(minutes)m left")
            : String(localized: "\(minutes)m \(rem)s left")
    }

    private func liveStatusSystemImage(isExpiredLive: Bool) -> String {
        if isExpiredLive {
            return "clock.badge.xmark"
        }
        return statusSystemImage
    }

    private var statusLabel: String {
        if showsDecision {
            return AgentApprovalHistoryProjection.decisionLabel(
                decision: item.decision,
                status: item.status
            )
        }
        return String(localized: "Pending")
    }

    private var statusTint: Color {
        item.status == .expired ? SynaraColor.secondaryText : SynaraColor.primaryText
    }

    private var statusSystemImage: String {
        if showsDecision {
            switch item.status {
            case .expired:
                return "clock.badge.xmark"
            case .decided:
                switch item.decision {
                case .deny:
                    return "xmark.circle.fill"
                case .approveOnce, .approveSession, .approveAlways:
                    return "checkmark.circle.fill"
                case nil:
                    return "checkmark.circle"
                }
            case .pending:
                return "clock"
            }
        }
        return "clock"
    }

    private var accessibilityLabel: String {
        let summary = item.summary?.isEmpty == false ? item.summary ?? item.body : item.body
        return String(localized: "\(statusLabel) from \(item.sender) in \(roomName). \(summary)")
    }

    private func formatted(_ milliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1000)
        return SynaraTimeFormatting.dateTime(date)
    }
}
