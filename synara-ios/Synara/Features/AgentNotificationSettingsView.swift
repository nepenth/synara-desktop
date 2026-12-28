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
    static let loadFailedMessage = String(localized: "Agent notification settings could not be loaded. Check your connection and try again.")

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

struct AgentNotificationSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var editor = AgentNotificationPreferencesEditor()
    @State private var agentID = ""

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
                        Text("No agents selected. All message categories continue to notify.")
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                    TextField("@hermes:example.org", text: $agentID)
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
                Text("Add each agent’s full Matrix ID. Once you add one, only listed agents can send urgent approval alerts, even in muted rooms. With none listed, approval alerts follow each room’s notification settings.")
            }

            if editor.preferences != nil {
                Section {
                    Toggle("Notify for tool activity", isOn: preference(\.notifyToolActivity))
                        .accessibilityIdentifier("AgentNotifyToolActivityToggle")
                    Toggle("Notify for commentary", isOn: preference(\.notifyCommentary))
                        .accessibilityIdentifier("AgentNotifyCommentaryToggle")
                    Toggle("Notify for final responses", isOn: preference(\.notifyFinalResponses))
                        .accessibilityIdentifier("AgentNotifyFinalResponsesToggle")
                } header: {
                    Text("Message categories")
                } footer: {
                    Text("Messages that start with 🛠 Tool activity or 💬 Commentary count as those categories. Other messages from these agents count as final responses. Approval requests can still send urgent alerts, and every message stays in the conversation.")
                }
            }

            Section {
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
            } footer: {
                Text("Changes save to your account as you make them. Some encrypted alerts may still show as generic activity, even with previews hidden.")
            }
        }
        .navigationTitle("Agent notifications")
        .synaraSettingsChrome()
        .accessibilityIdentifier("AgentNotificationSettingsScreen")
        .task {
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
