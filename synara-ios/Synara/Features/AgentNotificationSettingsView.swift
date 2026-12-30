import SwiftUI

/// Agent notification preferences, saved to the account as they change, like
/// every other Settings toggle. The control moves at once; a refused save
/// rolls back to the last saved preferences and says so inline.
@MainActor
final class AgentNotificationPreferencesEditor: ObservableObject {
    typealias Preferences = SynaraAgentNotificationPreferences

    @Published private(set) var preferences: Preferences?
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var message: String?

    static let savedMessage = String(localized: "Saved to your account.")
    static let saveFailedMessage = String(localized: "Settings were not saved. Check your connection and agent IDs, then try again.")
    static let loadFailedMessage = String(localized: "Agent settings could not be loaded. Check your connection and try again.")

    /// The account's last confirmed preferences.
    private var saved: Preferences?

    var hasUnsavedChanges: Bool {
        preferences != saved
    }

    /// Skipped while a save is pending, so a refresh never undoes an edit.
    func refresh(load: () async throws -> Preferences) async {
        guard isLoading == false, isSaving == false, hasUnsavedChanges == false else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await load()
            guard isSaving == false, hasUnsavedChanges == false else { return }
            saved = loaded
            preferences = loaded
            message = nil
        } catch {
            message = Self.loadFailedMessage
        }
    }

    /// Applies the edit and saves. Edits made while a save is in flight are
    /// sent after it, newest last.
    func setValidationError(_ text: String) {
        message = text
    }

    @discardableResult
    func update(
        _ change: (inout Preferences) -> Void,
        save: @escaping (Preferences) async throws -> Preferences
    ) async -> Bool {
        guard var next = preferences else { return false }
        change(&next)
        guard next != preferences else { return true }
        preferences = next
        message = nil
        guard isSaving == false else { return false }
        isSaving = true
        defer { isSaving = false }
        while let target = preferences, target != saved {
            do {
                let confirmed = try await save(target)
                saved = confirmed
                if preferences == target {
                    preferences = confirmed
                }
                message = Self.savedMessage
            } catch {
                preferences = saved
                message = Self.saveFailedMessage
                return false
            }
        }
        return true
    }
}

/// Settings › Agents: canonical home for agent accounts, approval alerts,
/// and agent message notification filters.
struct AgentsSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var editor = AgentNotificationPreferencesEditor()
    @State private var agentID = ""
    @State private var timeSensitiveAgentApprovals = SynaraSharedConstants.defaultTimeSensitiveAgentApprovals
    @State private var approvalNotificationDetails = SynaraSharedConstants.defaultApprovalNotificationDetails
    @State private var approveOnceWithoutUnlock = SynaraSharedConstants.defaultApproveOnceWithoutUnlock

    private var hasAgents: Bool {
        (editor.preferences?.agentUserIDs.isEmpty == false)
    }

    var body: some View {
        Form {
            Section {
                if editor.isLoading && editor.preferences == nil { ProgressView("Loading settings…") }
                if let preferences = editor.preferences {
                    ForEach(preferences.agentUserIDs, id: \.self) { id in
                        SettingsRemovableRow(
                            title: id,
                            accessibilityLabel: "Remove \(id)",
                            isMonospaced: true
                        ) {
                            apply { $0.agentUserIDs.removeAll { $0 == id } }
                        }
                        .accessibilityIdentifier("AgentNotificationAgent-\(id)")
                    }
                    if preferences.agentUserIDs.isEmpty {
                        Text("No agent accounts added yet. Add an agent’s Matrix user ID to filter status updates, allow urgent approval alerts in muted rooms, or read replies aloud in Voice assistant.")
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                    TextField("@agent:example.org", text: $agentID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(addAgent)
                        .accessibilityLabel("Agent Matrix user ID")
                        .accessibilityIdentifier("AgentNotificationUserIDField")
                    Button("Add agent", action: addAgent)
                        .disabled(
                            editor.isSaving
                                || agentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                        .accessibilityIdentifier("AgentNotificationAddButton")
                }
            } header: {
                Text("Agent accounts")
            } footer: {
                Text("Add each agent’s full Matrix ID. Once you add one, only listed agents can raise urgent approval alerts, even in muted rooms. With none listed, approval alerts follow each room’s notification settings.")
            }

            Section {
                Toggle("Urgent agent approvals", isOn: $timeSensitiveAgentApprovals)
                    .accessibilityIdentifier("TimeSensitiveAgentApprovalsToggle")
                    .onChange(of: timeSensitiveAgentApprovals) { value in
                        environment.settings.set(
                            value,
                            for: SynaraSharedConstants.timeSensitiveAgentApprovalsKey
                        )
                    }
                Toggle("Show approval details", isOn: $approvalNotificationDetails)
                    .accessibilityIdentifier("ApprovalNotificationDetailsToggle")
                    .onChange(of: approvalNotificationDetails) { value in
                        environment.settings.set(
                            value,
                            for: SynaraSharedConstants.approvalNotificationDetailsKey
                        )
                    }
                Toggle(
                    SynaraApprovalNotificationSettingsCopy.approveOnceWithoutUnlockTitle,
                    isOn: $approveOnceWithoutUnlock
                )
                .accessibilityIdentifier("ApproveOnceWithoutUnlockToggle")
                .onChange(of: approveOnceWithoutUnlock) { value in
                    environment.settings.set(
                        value,
                        for: SynaraSharedConstants.approveOnceWithoutUnlockKey
                    )
                    SynaraNotificationActionContract.registerCategories(
                        approveOnceWithoutUnlock: value
                    )
                }
            } header: {
                Text("Approval alerts")
            } footer: {
                Text(
                    SynaraApprovalNotificationSettingsCopy.footer(
                        approveOnceWithoutUnlock: approveOnceWithoutUnlock
                    )
                )
                .accessibilityIdentifier("AgentApprovalsFooter")
            }

            if editor.preferences != nil {
                Section {
                    if hasAgents == false {
                        Text("Add at least one agent account above to filter notifications by message type.")
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                    Toggle(isOn: preference(\.notifyToolActivity)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notify for tool activity")
                            Text("Progress updates when an agent runs tools or commands.")
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                    }
                    .disabled(hasAgents == false)
                    .accessibilityIdentifier("AgentNotifyToolActivityToggle")

                    Toggle(isOn: preference(\.notifyCommentary)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notify for commentary")
                            Text("Intermediate status notes and reasoning updates.")
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                    }
                    .disabled(hasAgents == false)
                    .accessibilityIdentifier("AgentNotifyCommentaryToggle")

                    Toggle(isOn: preference(\.notifyFinalResponses)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notify for final responses")
                            Text("Completed replies and other messages from listed agents.")
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                    }
                    .disabled(hasAgents == false)
                    .accessibilityIdentifier("AgentNotifyFinalResponsesToggle")

                    if editor.isSaving {
                        HStack(spacing: SynaraSpacing.small) {
                            ProgressView()
                            Text("Saving…")
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Button("Refresh settings") {
                        Task { await refresh() }
                    }
                    .disabled(editor.isSaving || editor.isLoading)
                    .accessibilityIdentifier("RefreshAgentNotificationPreferencesButton")
                    if let message = editor.message {
                        let isError = message != AgentNotificationPreferencesEditor.savedMessage
                        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.xSmall) {
                            if isError {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(SynaraTypography.supporting)
                                    .foregroundStyle(SynaraColor.criticalText)
                                    .accessibilityHidden(true)
                            }
                            Text(message)
                                .foregroundStyle(
                                    isError
                                        ? SynaraColor.criticalText
                                        : SynaraColor.secondaryText
                                )
                        }
                        .accessibilityIdentifier("AgentNotificationPreferencesStatus")
                    }
                } header: {
                    Text("Message notifications")
                } footer: {
                    Text("Recognizes compatible agent status updates (🛠 Tool activity, 💬 Commentary). Turning a category off mutes its notifications while keeping messages in the room. Changes save to your account; some encrypted background alerts may still appear as generic activity.")
                }
            }
        }
        .navigationTitle(SettingsPage.agents.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.agents.screenIdentifier)
        .task {
            timeSensitiveAgentApprovals = environment.settings.bool(
                for: SynaraSharedConstants.timeSensitiveAgentApprovalsKey
            )
            approvalNotificationDetails = environment.settings.bool(
                for: SynaraSharedConstants.approvalNotificationDetailsKey
            )
            approveOnceWithoutUnlock = environment.settings.bool(
                for: SynaraSharedConstants.approveOnceWithoutUnlockKey
            )
            let updates = environment.matrix.agentNotificationPreferenceUpdates()
            await refresh()
            for await _ in updates {
                guard !Task.isCancelled else { break }
                await refresh()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func preference(_ keyPath: WritableKeyPath<SynaraAgentNotificationPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { editor.preferences?[keyPath: keyPath] ?? true },
            set: { value in
                apply { $0[keyPath: keyPath] = value }
            }
        )
    }

    private func addAgent() {
        guard editor.isSaving == false else { return }
        let id = agentID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.isEmpty == false else { return }
        guard id.hasPrefix("@"), id.contains(":"), id.count >= 4 else {
            editor.setValidationError(String(localized: "Enter a full Matrix user ID like @agent:example.org."))
            return
        }
        let matrix = environment.matrix
        Task {
            let saved = await editor.update({ preferences in
                if preferences.agentUserIDs.contains(id) == false {
                    preferences.agentUserIDs.append(id)
                }
            }) { try await matrix.setAgentNotificationPreferences($0) }
            if saved {
                agentID = ""
            }
        }
    }

    private func apply(_ change: @escaping (inout SynaraAgentNotificationPreferences) -> Void) {
        let matrix = environment.matrix
        Task {
            await editor.update(change) { try await matrix.setAgentNotificationPreferences($0) }
        }
    }

    private func refresh() async {
        let matrix = environment.matrix
        await editor.refresh { try await matrix.agentNotificationPreferences() }
    }
}
