import PhotosUI
import SwiftUI
import SynaraCore
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Log Out confirmation copy, including the last-device warning.
enum SignOutCopy {
    /// Logging out wipes this account's store and its key from this device
    /// (D-LOGOUT-WIPE), so the copy must not promise that anything stays.
    static let standardMessage =
        String(localized: "Logging out deletes this account's message keys and other local data from this device. Your encrypted messages come back after you log in again only if key backup or recovery is set up. Synara also tries to end this session on the server and remove its push registration, which needs a connection.")
    static let lastDeviceWarning =
        String(localized: "This is your last signed-in device. Save your recovery key before logging out, or you will lose access to your encrypted messages.")

    /// `isLastDevice` is `nil` while the device list is unknown; only a
    /// confirmed last device shows the warning.
    static func message(isLastDevice: Bool?) -> String {
        isLastDevice == true ? "\(lastDeviceWarning)\n\n\(standardMessage)" : standardMessage
    }

    static func isOtherSignedInDevice(isCurrent: Bool, trust: DeviceTrustDto) -> Bool {
        isCurrent == false && trust != .dehydrated
    }
}

/// The one Log Out confirmation behind every sign-out entry point (Settings,
/// the account menu, the connection banner). A request only opens the dialog
/// and reads the device list for the last-device warning; nothing signs out
/// until `confirm`.
@MainActor
final class SignOutConfirmationModel: ObservableObject {
    @Published var isPresented = false
    @Published private(set) var isLastDevice: Bool?
    private var requestGeneration = 0

    var message: String {
        SignOutCopy.message(isLastDevice: isLastDevice)
    }

    /// `known` is the crypto status already on hand; `refresh` reads the
    /// current device list.
    func request(
        known: SessionCryptoStatus,
        refresh: @escaping () async -> SessionCryptoStatus
    ) {
        requestGeneration += 1
        let generation = requestGeneration
        isLastDevice = known.isLastDevice
        isPresented = true
        Task { @MainActor in
            let status = await refresh()
            guard generation == requestGeneration else { return }
            isLastDevice = status.isLastDevice
        }
    }

    func request(using store: SessionCryptoStore) {
        request(known: store.status, refresh: { await store.refresh() })
    }

    func confirm(_ signOut: (ConfirmedSignOut) -> Void) {
        isPresented = false
        signOut(ConfirmedSignOut())
    }
}

/// Proof that the user confirmed Log Out in the confirmation dialog.
///
/// Logging out deletes this account's message keys and local data from the
/// device (D-LOGOUT-WIPE), so `LocalWiping.logoutAndWipe` takes one. In the
/// app only `SignOutConfirmationModel.confirm` creates it: no error screen,
/// banner or retry can sign out (and wipe) without the dialog.
struct ConfirmedSignOut: Equatable {
    fileprivate init() {}

    #if DEBUG
    /// Tests only: stands in for a confirmed dialog.
    static let forTesting = ConfirmedSignOut()
    #endif
}

private struct SignOutConfirmationDialog: ViewModifier {
    @ObservedObject var model: SignOutConfirmationModel
    let confirmIdentifier: String
    let onConfirm: (ConfirmedSignOut) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Log out of Synara?",
            isPresented: $model.isPresented,
            titleVisibility: .visible
        ) {
            Button("Log Out", role: .destructive) {
                model.confirm(onConfirm)
            }
            .accessibilityIdentifier(confirmIdentifier)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.message)
        }
    }
}

extension View {
    /// Settings' Log Out confirmation, including the last-device warning.
    func signOutConfirmation(
        _ model: SignOutConfirmationModel,
        confirmIdentifier: String,
        onConfirm: @escaping (ConfirmedSignOut) -> Void
    ) -> some View {
        modifier(SignOutConfirmationDialog(model: model, confirmIdentifier: confirmIdentifier, onConfirm: onConfirm))
    }
}

/// Renders one Settings page; the split canvas' detail column and the phone
/// `navigationDestination` share it. The pages and their order are declared
/// in `SettingsInventory`.
struct SettingsPageView: View {
    let page: SettingsPage
    @Environment(\.appEnvironment) private var environment

    var body: some View {
        switch page {
        case .account:
            if case .signedIn(let session) = environment.session.currentState {
                AccountSettingsView(session: session)
            } else {
                notSignedIn
            }
        case .general:
            GeneralSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .notifications:
            NotificationSettingsView()
        case .messages:
            MessagesSettingsView()
        case .mediaLinks:
            RichLinkSettingsView()
        case .agents:
            AgentsSettingsView()
        case .voice:
            VoiceSettingsView()
        case .privacy:
            PrivacySettingsView()
        case .security:
            SecuritySettingsView()
        case .sessions:
            if case .signedIn = environment.session.currentState {
                SessionsSettingsView()
            } else {
                notSignedIn
            }
        case .advanced:
            AdvancedSettingsView()
        case .diagnostics:
            NotificationDiagnosticsSettingsView()
        case .about:
            AboutSettingsView()
        case .whatsNew:
            WhatsNewSettingsView()
        case .licenses:
            LicensesSettingsView()
        case .privacyPolicy:
            PrivacyPolicySettingsView()
        case .support:
            SupportSettingsView()
        }
    }

    private var notSignedIn: some View {
        Text("Not signed in")
            .foregroundStyle(SynaraColor.secondaryText)
            .synaraSettingsChrome()
    }
}

/// One surface for every Settings page and sheet: the theme's settings
/// plane behind an inline title, capping reading/form width at 720pt on
/// regular/large iPad windows per ADR 0006.
private struct SynaraSettingsChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .frame(maxWidth: SynaraMetrics.readableSettingsWidth)
            .frame(maxWidth: .infinity)
            .background(SynaraChrome.settings.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    func synaraSettingsChrome() -> some View {
        modifier(SynaraSettingsChrome())
    }
}

struct SettingsView: View {
    /// Split-canvas selection (iPad). Nil on iPhone, where rows push.
    var selection: Binding<SettingsPage?>? = nil
    @Environment(\.appEnvironment) private var environment
  @State private var state: SettingsState = .idle
    @State private var searchQuery = ""
    @State private var accountDisplayName: String?
    @State private var accountAvatarURL: URL?
    @State private var accountVerification: SynaraCryptoVerificationStatus = .unknown
    @State private var logoutAttempt = 0
    @State private var inFlightLogout: Task<Void, Error>?
    @StateObject private var logoutConfirmation = SignOutConfirmationModel()

    var body: some View {
        Group {
            if let selection {
                List(selection: selection) {
                    rows
                }
            } else {
                List {
                    rows
                }
                .navigationDestination(for: SettingsPage.self) { page in
                    SettingsPageView(page: page)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background {
            // Continue the settings plane behind translucent system chrome;
            // RootShellView owns the clear scroll tail above the tab bar.
            SynaraChrome.settings
                .ignoresSafeArea()
        }
        .navigationTitle("Settings")
        .searchable(text: $searchQuery, prompt: "Search settings")
        .task {
            await refreshAccountSummary()
        }
        .onReceive(NotificationCenter.default.publisher(for: .synaraOwnProfileDidUpdate)) { _ in
            Task {
                await refreshAccountSummary()
            }
        }
        .accessibilityIdentifier("SettingsScreen")
    }

    @MainActor
    private func refreshAccountSummary() async {
        guard case .signedIn = environment.session.currentState else {
            return
        }
        async let profile = environment.matrix.ownProfile()
        async let crypto = environment.sessionCrypto.refresh()
        let resolvedProfile = await profile
        let resolvedCrypto = await crypto
        let trimmed = resolvedProfile?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        accountDisplayName = (trimmed?.isEmpty == false) ? trimmed : nil
        accountAvatarURL = SettingsAccountIdentitySelection.avatarURL(from: resolvedProfile?.avatarURL)
        accountVerification = resolvedCrypto.verification
    }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matchingPages(in pages: [SettingsPage]) -> [SettingsPage] {
        guard trimmedSearchQuery.isEmpty == false else { return pages }
        return pages.filter { page in
            if page.title.localizedCaseInsensitiveContains(trimmedSearchQuery) {
                return true
            }
            guard let inventoryPage = SettingsInventory.pages.first(where: { $0.page == page }) else {
                return false
            }
            return inventoryPage.sections.contains { section in
                section.title.localizedCaseInsensitiveContains(trimmedSearchQuery)
                    || section.rows.contains { $0.title.localizedCaseInsensitiveContains(trimmedSearchQuery) }
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
            if trimmedSearchQuery.isEmpty {
                Section {
                    switch environment.session.currentState {
                    case .signedIn(let session):
                        NavigationLink(value: SettingsPage.account) {
                            let fallbackName = session.userID
                                .dropFirst(session.userID.hasPrefix("@") ? 1 : 0)
                                .split(separator: ":")
                                .first
                                .map(String.init) ?? session.userID
                            SettingsSummaryRow(
                                title: accountDisplayName ?? fallbackName,
                                subtitle: session.userID,
                                systemImage: SettingsPage.account.systemImage,
                                avatarInitial: SynaraRoomGlyph.initial(
                                    for: accountDisplayName ?? fallbackName,
                                    fallbackID: session.userID
                                ),
                                avatarURL: accountAvatarURL,
                                avatarSeed: session.userID,
                                verification: accountVerification
                            )
                        }
                        .accessibilityIdentifier(SettingsPage.account.linkIdentifier)
                    case .signedOut:
                        Text("Not signed in")
                            .foregroundStyle(SynaraColor.secondaryText)
                            .accessibilityIdentifier("SettingsAccountSignedOut")
                    }
                }
            }

            // App, Chat, Account, Advanced: built from the inventory, so the
            // list and `SettingsInventoryTests` cannot drift apart.
            let filteredGroups = SettingsInventory.rootGroups.compactMap { entry -> (group: SettingsGroup, pages: [SettingsPage])? in
                let matched = matchingPages(in: entry.pages)
                return matched.isEmpty ? nil : (entry.group, matched)
            }
            if filteredGroups.isEmpty && trimmedSearchQuery.isEmpty == false {
                Section {
                    VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                        Text("No matching settings")
                            .font(SynaraTypography.emphasis)
                            .foregroundStyle(SynaraColor.primaryText)
                        Text("Try a different term or clear your search.")
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                        Button("Clear search") {
                            searchQuery = ""
                        }
                        .buttonStyle(.bordered)
                        .frame(minHeight: SynaraHitTarget.minimum)
                    }
                    .padding(.vertical, SynaraSpacing.xSmall)
                }
            } else {
                ForEach(filteredGroups, id: \.group) { entry in
                    Section(entry.group.title) {
                        ForEach(entry.pages) { page in
                            SettingsPageLink(page: page)
                        }
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    logoutConfirmation.request(using: environment.sessionCrypto)
                } label: {
                    if state.isLoading {
                        ProgressView()
                    } else {
                        Text("Log out")
                    }
                }
                .disabled(state.isLoading)
                .accessibilityIdentifier("LogoutButton")
                .accessibilityHint("Requires confirmation and clears local session data from this device")
                .signOutConfirmation(logoutConfirmation, confirmIdentifier: "ConfirmLogoutButton") {
                    logout($0)
                }
            }

            if case .failed(let message) = state {
                Section {
                    Text(message)
                        .foregroundStyle(SynaraColor.criticalText)
                        .accessibilityIdentifier("LogoutErrorText")
                }
            }
    }

    private func logout(_ confirmation: ConfirmedSignOut) {
        state = .loading
        logoutAttempt += 1
        let attempt = logoutAttempt
        // Reuse a logout that outlived an earlier timeout instead of starting a
        // second one; Sign Out never adds a store wipe of its own here.
        let work: Task<Void, Error>
        if let inFlightLogout {
            work = inFlightLogout
        } else {
            let wipe = environment.wipe
            work = Task { try await wipe.logoutAndWipe(confirmation) }
            inFlightLogout = work
            // Forget the task once it settles, even after a timeout, so a later
            // tap starts a fresh attempt instead of rereading a stale failure.
            Task {
                _ = try? await work.value
                await MainActor.run {
                    if inFlightLogout == work {
                        inFlightLogout = nil
                    }
                }
            }
        }

        Task {
            let outcome: Result<Void, Error>
            do {
                try await BoundedSignOut.wait(for: work)
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            await MainActor.run {
                // A later attempt owns the screen state. A timeout leaves the
                // spinner with the retry copy while the logout keeps running.
                guard attempt == logoutAttempt else {
                    return
                }
                switch outcome {
                case .success:
                    state = .idle
                    environment.logger.info("Local logout completed", category: .auth)
                case .failure(let error):
                    state = .failed(LocalWipeError.displayMessage(for: error))
                    environment.logger.error("Local logout failed", category: .auth)
                }
            }
        }
    }
}

/// Account: who is signed in, and the profile other people see. Sessions,
/// Blocked users and Calls moved to Sessions, Privacy and Advanced.
private struct AccountSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    let session: AuthenticatedSession
    @State private var ownPresence: SharedCorePresence?
    @State private var presenceDraft = "online"
    @State private var isSettingPresence = false
    @State private var statusEmojiDraft = ""
    @State private var statusTextDraft = ""
    @State private var savedStatusEmoji = ""
    @State private var savedStatusText = ""
    @State private var isSettingStatus = false
    @State private var statusMessage: String?
    @State private var coreSessionIdentity: CoreSessionIdentity?
    @State private var displayNameDraft = ""
    @State private var savedDisplayName = ""
    @State private var isSavingDisplayName = false
    @State private var displayNameMessage: String?
    @State private var avatarURL: URL?
    @State private var uploadedAvatarImage: UIImage?
    @State private var selectedAvatarPhoto: PhotosPickerItem?
    @State private var isUploadingAvatar = false
    @State private var emails: [String] = []
    @State private var emailDraft = ""
    @State private var emailPassword = ""
    @State private var needsEmailPassword = false
    @State private var emailMessage: String?
    @State private var pendingEmailRemoval: String?
    @State private var accountManagementURL: URL?

    private var shownProfileName: String {
        let trimmed = savedDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty == false {
            return trimmed
        }
        return session.userID
            .dropFirst(session.userID.hasPrefix("@") ? 1 : 0)
            .split(separator: ":")
            .first
            .map(String.init) ?? session.userID
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: SynaraSpacing.medium) {
                    if let uploadedAvatarImage {
                        Image(uiImage: uploadedAvatarImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: SynaraAvatarSize.hero, height: SynaraAvatarSize.hero)
                            .clipShape(Circle())
                            .accessibilityHidden(true)
                    } else {
                        SynaraPersonGlyph(
                            initial: SynaraRoomGlyph.initial(
                                for: shownProfileName,
                                fallbackID: session.userID
                            ),
                            avatarURL: avatarURL,
                            size: SynaraAvatarSize.hero,
                            seed: session.userID
                        )
                    }
                    VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                        Text(shownProfileName)
                            .font(SynaraTypography.body.weight(.semibold))
                            .lineLimit(1)
                        Text(session.userID)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, SynaraSpacing.xSmall)
                .accessibilityIdentifier("SettingsAccountAvatarPreview")

                PhotosPicker(selection: $selectedAvatarPhoto, matching: .images) {
                    if isUploadingAvatar {
                        HStack(spacing: SynaraSpacing.small) {
                            ProgressView()
                            Text("Uploading photo...")
                        }
                    } else {
                        Label("Change photo", systemImage: "photo")
                    }
                }
                .disabled(isUploadingAvatar)
                .accessibilityIdentifier("SettingsAvatarUploadButton")

                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    Text("Display name")
                        .font(.caption)
                        .foregroundStyle(SynaraColor.secondaryText)
                    TextField("Enter your display name", text: $displayNameDraft)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit {
                            saveDisplayName()
                        }
                        .accessibilityIdentifier("SettingsDisplayNameField")
                }

                Button {
                    saveDisplayName()
                } label: {
                    if isSavingDisplayName {
                        ProgressView()
                    } else {
                        Text("Save display name")
                    }
                }
                .disabled(
                    isSavingDisplayName
                        || displayNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || displayNameDraft.trimmingCharacters(in: .whitespacesAndNewlines) == savedDisplayName
                )
                .accessibilityIdentifier("SettingsSaveDisplayNameButton")

                if let displayNameMessage {
                    Text(displayNameMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("SettingsDisplayNameMessage")
                }
            } header: {
                Text("Profile")
            } footer: {
                Text("Your photo and display name are stored on your homeserver and shown to other people in rooms.")
            }

            Section {
                let displayIdentity = SettingsAccountIdentitySelection.matchingCoreIdentity(
                    coreSessionIdentity,
                    for: session
                )
                SettingsInfoRow(
                    title: String(localized: "User"),
                    value: displayIdentity?.userID ?? session.userID,
                    isMonospaced: true
                )
                    .accessibilityIdentifier("SettingsAccountUser")
                SettingsInfoRow(
                    title: String(localized: "Device"),
                    value: displayIdentity?.deviceID ?? session.deviceID,
                    isMonospaced: true
                )
                    .accessibilityIdentifier("SettingsAccountDevice")
                SettingsInfoRow(
                    title: String(localized: "Homeserver"),
                    value: SettingsAccountIdentitySelection.homeserverDisplayValue(
                        for: displayIdentity,
                        fallback: session.homeserverURL
                    )
                )
                .accessibilityIdentifier("SettingsAccountHomeserver")
                if let accountManagementURL {
                    Link(destination: accountManagementURL) {
                        Label("Manage account in browser", systemImage: "arrow.up.right.square")
                    }
                    .accessibilityIdentifier("SettingsAccountManageInBrowser")
                }
            } header: {
                Text("Account details")
            } footer: {
                Text("Read-only details for this signed-in session. Long-press any value to copy it.")
            }

            Section {
                Picker("Availability", selection: $presenceDraft) {
                    Text("Online").tag("online")
                    Text("Away").tag("unavailable")
                    Text("Appear offline").tag("offline")
                }
                .disabled(isSettingPresence)
                .accessibilityIdentifier("SettingsPresenceStatus")
                .onChange(of: presenceDraft) { newValue in
                    applyPresence(newValue)
                }
                if let status = ownPresence?.statusMessage, status.isEmpty == false {
                    SettingsInfoRow(title: String(localized: "Message"), value: status)
                        .accessibilityIdentifier("SettingsPresenceMessage")
                }
            } header: {
                Text("Availability")
            } footer: {
                Text("Changes apply right away and control whether others see you as Online, Away, or Offline. Your choice is remembered when you reopen Synara.")
            }

            Section {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    Text("Emoji (optional)")
                        .font(.caption)
                        .foregroundStyle(SynaraColor.secondaryText)
                    TextField("e.g. ☕️ or 🏖️", text: $statusEmojiDraft)
                        .disabled(isSettingStatus)
                        .accessibilityIdentifier("SettingsUserStatusEmoji")
                }
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    Text("Status message (optional)")
                        .font(.caption)
                        .foregroundStyle(SynaraColor.secondaryText)
                    TextField("e.g. In a meeting, Working from home", text: $statusTextDraft)
                        .submitLabel(.done)
                        .disabled(isSettingStatus)
                        .accessibilityIdentifier("SettingsUserStatusText")
                }
                Button("Save status") {
                    applyUserStatus()
                }
                .disabled(
                    isSettingStatus
                        || (statusEmojiDraft == savedStatusEmoji && statusTextDraft == savedStatusText)
                        || (statusEmojiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && statusTextDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                )
                .accessibilityIdentifier("SettingsUserStatusSave")
                Button("Clear status") {
                    clearUserStatus()
                }
                .disabled(
                    isSettingStatus
                        || (statusEmojiDraft.isEmpty
                            && statusTextDraft.isEmpty
                            && savedStatusEmoji.isEmpty
                            && savedStatusText.isEmpty)
                )
                .accessibilityIdentifier("SettingsUserStatusClear")
                if let statusMessage {
                    Text(statusMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("SettingsUserStatusMessage")
                }
            } header: {
                Text("Custom status")
            } footer: {
                Text("Optional short note shown next to your name on homeservers that support custom status. Enter an emoji or message, then tap Save status.")
            }

            Section {
                if emails.isEmpty {
                    Text("No email addresses linked yet.")
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                ForEach(emails, id: \.self) { address in
                    SettingsRemovableRow(
                        title: address,
                        accessibilityLabel: "Remove \(address)"
                    ) {
                        pendingEmailRemoval = address
                    }
                    .accessibilityIdentifier("SettingsEmail-\(address)")
                }
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    Text("Add an email address")
                        .font(.caption)
                        .foregroundStyle(SynaraColor.secondaryText)
                    TextField("name@example.org", text: $emailDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .accessibilityIdentifier("SettingsEmailField")
                }
                Button("Add email") {
                    addEmail()
                }
                .disabled(emailDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("SettingsAddEmailButton")
                if needsEmailPassword {
                    SynaraSecretField(
                        title: String(localized: "Account password"),
                        text: $emailPassword,
                        contentType: .password
                    )
                    Button("Confirm email") {
                        confirmEmail()
                    }
                    .disabled(emailPassword.isEmpty)
                    .accessibilityIdentifier("SettingsConfirmEmailButton")
                }
                if let emailMessage {
                    Text(emailMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
            } header: {
                Text("Email addresses")
            } footer: {
                Text("Optional. Link an email address to your homeserver account for recovery or notifications. After tapping Add email, check your inbox to verify it.")
            }
        }
        .navigationTitle(SettingsPage.account.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.account.screenIdentifier)
        .confirmationDialog(
            "Remove email address?",
            isPresented: Binding(
                get: { pendingEmailRemoval != nil },
                set: { if $0 == false { pendingEmailRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let address = pendingEmailRemoval {
                Button("Remove email", role: .destructive) {
                    pendingEmailRemoval = nil
                    Task {
                        let removed = await environment.matrix.deleteThreepidEmail(address)
                        emails = await environment.matrix.threepidEmails()
                        await MainActor.run {
                            if removed {
                                emailMessage = String(localized: "Email removed.")
                            } else {
                                SynaraHaptics.trigger(.error)
                                emailMessage = String(localized: "Could not remove email address. Try again.")
                            }
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingEmailRemoval = nil
            }
        } message: {
            if let address = pendingEmailRemoval {
                Text("You will no longer be able to use \(address) to recover or identify your account.")
            }
        }
        .onChange(of: selectedAvatarPhoto) { item in
            if let item {
                uploadAvatar(item)
            }
        }
        .task {
            await refreshCoreSessionIdentity()
            let presence = await environment.matrix.presence(userID: session.userID)
            let status = await environment.matrix.userStatus(userID: session.userID)
            let loadedEmails = await environment.matrix.threepidEmails()
            let profile = await environment.matrix.ownProfile()
            let managementURL = await environment.auth.accountManagementURL(action: "profile", deviceID: nil)
            await MainActor.run {
                accountManagementURL = managementURL
                ownPresence = presence
                statusEmojiDraft = status?.userStatus?.emoji ?? ""
                statusTextDraft = status?.userStatus?.text ?? ""
                savedStatusEmoji = statusEmojiDraft
                savedStatusText = statusTextDraft
                if let state = presence?.state, ["online", "unavailable", "offline"].contains(state) {
                    presenceDraft = state
                }
                emails = loadedEmails
                avatarURL = SettingsAccountIdentitySelection.avatarURL(from: profile?.avatarURL)
                if let homeserverDisplayName = profile?.displayName?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   homeserverDisplayName.isEmpty == false {
                    displayNameDraft = homeserverDisplayName
                    savedDisplayName = homeserverDisplayName
                } else if displayNameDraft.isEmpty {
                    let fallbackName = session.userID.split(separator: ":").first.map(String.init)?
                        .replacingOccurrences(of: "@", with: "")
                        ?? session.userID
                    displayNameDraft = fallbackName
                    savedDisplayName = fallbackName
                }
            }
        }
    }

    private func applyUserStatus() {
        isSettingStatus = true
        statusMessage = nil
        Task {
            let ok = await environment.matrix.setOwnUserStatus(
                emoji: statusEmojiDraft,
                text: statusTextDraft
            )
            await MainActor.run {
                isSettingStatus = false
                if ok {
                    savedStatusEmoji = statusEmojiDraft
                    savedStatusText = statusTextDraft
                }
                statusMessage = ok
                    ? String(localized: "Status updated.")
                    : String(localized: "This homeserver does not support user status.")
            }
        }
    }

    private func clearUserStatus() {
        isSettingStatus = true
        statusMessage = nil
        Task {
            let ok = await environment.matrix.clearOwnUserStatus()
            await MainActor.run {
                isSettingStatus = false
                if ok {
                    statusEmojiDraft = ""
                    statusTextDraft = ""
                    savedStatusEmoji = ""
                    savedStatusText = ""
                    statusMessage = String(localized: "Status cleared.")
                } else {
                    statusMessage = String(localized: "This homeserver does not support user status.")
                }
            }
        }
    }

    private func applyPresence(_ state: String) {
        guard ["online", "unavailable", "offline"].contains(state) else { return }
        if state == ownPresence?.state { return }
        isSettingPresence = true
        Task {
            let ok = await environment.matrix.setOwnPresence(state)
            await MainActor.run {
                isSettingPresence = false
                if ok {
                    // Written again when the next session starts.
                    OwnPresencePreference.remember(state, userID: session.userID)
                    ownPresence = SharedCorePresenceLive.presence(
                        userId: session.userID,
                        state: state,
                        currentlyActive: state == "online",
                        statusMsg: ownPresence?.statusMessage
                    )
                } else if let previous = ownPresence?.state,
                          ["online", "unavailable", "offline"].contains(previous) {
                    presenceDraft = previous
                }
            }
        }
    }

    private func uploadAvatar(_ item: PhotosPickerItem) {
        isUploadingAvatar = true
        displayNameMessage = nil
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self), data.isEmpty == false else {
                    throw NSError(domain: "synara.avatar", code: 1)
                }
                let status = await environment.matrix.uploadOwnAvatarStatus(payload: data, mimeType: "image/jpeg")
                let refreshed = status == .updated ? await environment.matrix.ownProfile() : nil
                await MainActor.run {
                    selectedAvatarPhoto = nil
                    isUploadingAvatar = false
                    if status == .updated {
                        uploadedAvatarImage = UIImage(data: data)
                        if let refreshedURL = SettingsAccountIdentitySelection.avatarURL(from: refreshed?.avatarURL) {
                            avatarURL = refreshedURL
                        }
                        NotificationCenter.default.post(name: .synaraOwnProfileDidUpdate, object: nil)
                    }
                    displayNameMessage = status.message(for: .avatar)
                }
            } catch {
                await MainActor.run {
                    selectedAvatarPhoto = nil
                    isUploadingAvatar = false
                    displayNameMessage = String(localized: "Could not update avatar.")
                }
            }
        }
    }

    private func addEmail() {
        let email = emailDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard email.isEmpty == false else { return }
        emailMessage = nil
        Task {
            let requested = await environment.matrix.requestThreepidEmailToken(email)
            guard requested else {
                await MainActor.run { emailMessage = String(localized: "Could not send verification email.") }
                return
            }
            let status = await environment.matrix.addThreepidEmail()
            await MainActor.run {
                if status == .authenticationRequired {
                    needsEmailPassword = true
                    emailMessage = String(localized: "Enter your account password to confirm this email.")
                } else if status == .ok {
                    emailDraft = ""
                    needsEmailPassword = false
                    emailMessage = String(localized: "Email attached.")
                } else {
                    emailMessage = String(localized: "Could not attach this email.")
                }
            }
            emails = await environment.matrix.threepidEmails()
        }
    }

    private func confirmEmail() {
        let password = emailPassword
        emailPassword = ""
        Task {
            let status = await environment.matrix.addThreepidEmailPassword(password)
            await MainActor.run {
                if status == .ok {
                    emailDraft = ""
                    needsEmailPassword = false
                    emailMessage = String(localized: "Email attached.")
                } else {
                    emailMessage = String(localized: "Could not confirm this email.")
                }
            }
            emails = await environment.matrix.threepidEmails()
        }
    }

    private func saveDisplayName() {
        let name = displayNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.isEmpty == false else { return }
        isSavingDisplayName = true
        displayNameMessage = nil
        Task {
            let status = await environment.matrix.setOwnDisplayNameStatus(name)
            await MainActor.run {
                isSavingDisplayName = false
                if case .updated = status {
                    savedDisplayName = name
                    NotificationCenter.default.post(name: .synaraOwnProfileDidUpdate, object: nil)
                }
                displayNameMessage = status.message(for: .displayName)
            }
        }
    }

    private func refreshCoreSessionIdentity() async {
        let identity = await environment.matrix.coreSessionIdentity()
        await MainActor.run {
            coreSessionIdentity = identity
        }
    }
}

/// Sessions: this account's signed-in devices, with verify and log out per
/// session, and "Verify this device" for this one. Was part of Account.
private struct SessionsSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var sessionDevices: [SharedCoreSessionDevice] = []
    @State private var signOutDevice: SharedCoreSessionDevice?
    @State private var signOutPassword = ""
    @State private var signOutMessage: String?
    @State private var isSigningOut = false
    @State private var isLoadingSessions = true
    @StateObject private var sessionCrypto = SessionCryptoStatusObserver()
    @State private var isRequestingVerification = false
    @State private var verificationMessage: String?

    var body: some View {
        Form {
            Section {
                if isLoadingSessions && sessionDevices.isEmpty {
                    ProgressView()
                        .accessibilityIdentifier("SettingsSessionsLoading")
                } else if sessionDevices.isEmpty {
                    Text("No other sessions were returned for this account.")
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("SettingsSessionsEmpty")
                } else {
                    ForEach(sessionDevices) { device in
                        SessionDeviceRow(
                            device: device,
                            isSigningOut: isSigningOut,
                            isRequestingVerification: isRequestingVerification
                        ) {
                            requestVerification(with: device)
                        } onSignOut: {
                            signOutPassword = ""
                            signOutMessage = nil
                            signOutDevice = device
                        }
                    }
                }
            } header: {
                Text("Sessions")
            } footer: {
                Text("Log out a session to revoke it on the homeserver. This device uses Log out instead.")
            }

            if let signOutMessage {
                Section {
                    Text(signOutMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("SettingsSessionSignOutMessage")
                }
            }

            if let verificationMessage {
                Section {
                    Text(verificationMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("AccountVerificationMessage")
                }
            }
        }
        .refreshable {
            await refreshSessionDevices()
        }
        .navigationTitle(SettingsPage.sessions.title)
        .synaraSettingsChrome()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        await refreshSessionDevices()
                    }
                } label: {
                    Label("Refresh sessions", systemImage: "arrow.clockwise")
                }
                .disabled(isLoadingSessions)
                .accessibilityIdentifier("RefreshSessionsButton")
            }
        }
        .accessibilityIdentifier(SettingsPage.sessions.screenIdentifier)
        .alert(
            "Log out session?",
            isPresented: Binding(
                get: { signOutDevice != nil },
                set: { presented in
                    if presented == false {
                        signOutDevice = nil
                        signOutPassword = ""
                    }
                }
            )
        ) {
            SecureField("Account password", text: $signOutPassword)
                .textContentType(.password)
            Button("Log Out", role: .destructive) {
                confirmSignOut()
            }
            .disabled(isSigningOut || signOutPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("ConfirmSignOutSessionButton")
            Button("Cancel", role: .cancel) {
                signOutDevice = nil
                signOutPassword = ""
            }
        } message: {
            Text("Enter your account password to revoke \(signOutDevice?.displayName ?? String(localized: "this session")).")
        }
        .task {
            await sessionCrypto.start(store: environment.sessionCrypto)
        }
        // The session list follows the store's coalesced device wakeups
        // instead of a second subscription of its own.
        .onReceive(environment.sessionCrypto.$wakeupRevision.dropFirst()) { _ in
            Task { await refreshSessionDevices() }
        }
        .task {
            await refreshSessionDevices()
        }
    }

    private func refreshSessionDevices() async {
        let devices = await environment.crypto.sessionDevices()
        await MainActor.run {
            sessionDevices = devices
            isLoadingSessions = false
        }
    }

    private func confirmSignOut() {
        guard let device = signOutDevice, device.isCurrent == false else {
            signOutDevice = nil
            signOutPassword = ""
            return
        }
        let password = signOutPassword
        signOutDevice = nil
        signOutPassword = ""
        isSigningOut = true
        signOutMessage = nil
        Task {
            let result = await environment.crypto.signOutSession(
                deviceId: device.id,
                password: password
            )
            let devices = await environment.crypto.sessionDevices()
            await MainActor.run {
                sessionDevices = devices
                signOutMessage = result.message
                isSigningOut = false
            }
        }
    }

    private func requestVerification(with device: SharedCoreSessionDevice) {
        guard device.isCurrent == false else { return }
        isRequestingVerification = true
        verificationMessage = nil
        Task {
            let result = await environment.crypto.requestDeviceVerification(deviceId: device.id)
            await MainActor.run {
                verificationMessage = result.message
                isRequestingVerification = false
            }
        }
    }
}

/// Privacy: what others see of this device's activity, and who can reach
/// you. Hide typing & read receipts was on Appearance; Blocked users on
/// Account.
private struct PrivacySettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var hideActivity = false
    @State private var ignoredUserIDs: [String] = []
    @State private var ignoreDraft = ""
    @State private var ignoreMessage: String?

    var body: some View {
        Form {
            Section {
                Toggle("Hide typing & read receipts", isOn: $hideActivity)
                    .accessibilityIdentifier("AppearanceHideActivityToggle")
                    .onChange(of: hideActivity) { value in
                        environment.settings.set(value, for: SynaraSharedConstants.hideActivityKey)
                    }
            } header: {
                Text("Activity")
            } footer: {
                Text("When on, this device hides automatic typing status and read receipts. Choosing Mark as Read still sends a private receipt.")
            }

            Section {
                ForEach(ignoredUserIDs, id: \.self) { userID in
                    SettingsRemovableRow(
                        title: userID,
                        accessibilityLabel: "Unblock \(userID)"
                    ) {
                        Task {
                            _ = await environment.matrix.unignoreUser(userID)
                            ignoredUserIDs = await environment.matrix.ignoredUserIDs()
                        }
                    }
                    .accessibilityIdentifier("SettingsBlockedUser-\(userID)")
                }
                TextField("@user:server", text: $ignoreDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("SettingsIgnoreUserField")
                Button("Block user") {
                    blockUser()
                }
                .disabled(ignoreDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("SettingsBlockUserButton")
                if let ignoreMessage {
                    Text(ignoreMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
            } header: {
                Text("Blocked users")
            } footer: {
                Text("Blocked users cannot message or invite you.")
            }
        }
        .navigationTitle(SettingsPage.privacy.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.privacy.screenIdentifier)
        .onAppear {
            hideActivity = environment.settings.bool(for: SynaraSharedConstants.hideActivityKey)
        }
        .task {
            let loaded = await environment.matrix.ignoredUserIDs()
            await MainActor.run {
                ignoredUserIDs = loaded
            }
        }
    }

    private func blockUser() {
        let userID = ignoreDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard userID.hasPrefix("@") else {
            ignoreMessage = String(localized: "Enter a full Matrix user ID.")
            return
        }
        ignoreMessage = nil
        Task {
            let ok = await environment.matrix.ignoreUser(userID)
            let loaded = await environment.matrix.ignoredUserIDs()
            await MainActor.run {
                ignoredUserIDs = loaded
                if ok {
                    ignoreDraft = ""
                } else {
                    ignoreMessage = String(localized: "Could not block this user.")
                }
            }
        }
    }
}

/// Dedicated Settings → Voice assistant page for OpenAI Realtime & Gemini Live.
private enum VoiceProviderPreset: String, CaseIterable {
    case openai
    case gemini
    case custom
}

private let openAIRealtimeDefaultEndpoint = "wss://api.openai.com/v1/realtime"

private struct VoiceSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @ObservedObject private var liveVoice = LiveVoiceService.shared
    @State private var liveVoiceProviderPreset: VoiceProviderPreset = .openai
    @State private var liveVoiceProtocol: LiveVoiceProtocol = .openaiRealtime
    @State private var liveVoiceEndpointDraft = ""
    @State private var liveVoiceModelDraft = ""
    @State private var liveVoiceTokenDraft = ""
    @State private var liveVoiceTokenNotice: String?
    @State private var liveVoiceIDDraft = ""
    @State private var showCustomVoiceIDField = false
    @State private var liveVoicePushToTalk = true
    @State private var liveVoiceAutoSpeakAgentReplies = false
    @State private var liveVoiceRoomReplyDetail: LiveVoiceReplyDetail = .balanced
    @State private var liveVoiceRoomInstructionsDraft = ""
    @State private var liveVoiceProbing = false
    @State private var liveVoiceProbeNotice: String?
    @State private var liveVoiceProbeGeneration = 0
    @State private var liveVoiceSyncGeneration = 0
    @State private var liveVoiceSyncTask: Task<Void, Never>?
    @State private var showsClearTokenConfirmation = false
    @State private var isHydratingLiveVoice = false

    private var currentLiveVoiceOrigin: String? {
        let trimmed = liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        let validation = LiveVoiceSettings.validateEndpointURL(trimmed)
        guard validation.valid, validation.normalizedUrl.isEmpty == false else { return nil }
        return SynaraCore.liveVoiceEndpointOriginKey(
            protocol: liveVoiceProtocol,
            endpointUrl: validation.normalizedUrl
        )
    }

    private var liveVoiceValidationError: String? {
        let trimmed = liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        let validation = LiveVoiceSettings.validateEndpointURL(trimmed)
        return validation.valid ? nil : validation.errorMessage
    }

    private var endpointPlaceholder: String {
        switch liveVoiceProtocol {
        case .openaiRealtime:
            return "wss://api.openai.com/v1/realtime"
        case .geminiLive:
            return LiveVoiceSettings.defaultEndpoint(for: .geminiLive)
        }
    }

    private var modelPlaceholder: String {
        switch liveVoiceProtocol {
        case .openaiRealtime:
            return String(localized: "Model (optional, e.g. gpt-realtime)")
        case .geminiLive:
            return String(localized: "Model (e.g. gemini-2.5-flash-native-audio-preview)")
        }
    }

    private var voiceIDPlaceholder: String {
        switch liveVoiceProtocol {
        case .openaiRealtime:
            return String(localized: "Voice ID (blank = server default, e.g. alloy, marin)")
        case .geminiLive:
            return String(localized: "Voice ID (blank = server default, e.g. Puck, Kore)")
        }
    }

    private static func deriveProviderPreset(
        protocol proto: LiveVoiceProtocol,
        endpointURL: String
    ) -> VoiceProviderPreset {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultGemini = LiveVoiceSettings.defaultEndpoint(for: .geminiLive)
        if proto == .geminiLive && (trimmed.isEmpty || trimmed == defaultGemini) {
            return .gemini
        }
        if proto == .openaiRealtime && trimmed == openAIRealtimeDefaultEndpoint {
            return .openai
        }
        if trimmed.isEmpty { return .openai }
        return .custom
    }

    private var hasValidEndpoint: Bool {
        let trimmed = liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty == false && liveVoiceValidationError == nil
    }

    private var tokenSyncBadgeText: String {
        guard liveVoice.hasStoredToken else { return String(localized: "Not set") }
        switch liveVoice.tokenSyncState {
        case .synced:
            return String(localized: "Synced via Recovery")
        case .localOnly, .none:
            return String(localized: "Saved on this device")
        }
    }

    private var tokenSyncBadgeColor: Color {
        guard liveVoice.hasStoredToken else { return SynaraColor.secondaryText }
        switch liveVoice.tokenSyncState {
        case .synced:
            return SynaraColor.successText
        case .localOnly, .none:
            return SynaraColor.warningText
        }
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Provider preset")
                        .font(SynaraTypography.supporting)
                    Picker("Provider preset", selection: $liveVoiceProviderPreset) {
                        Text("OpenAI").tag(VoiceProviderPreset.openai)
                        Text("Gemini Live").tag(VoiceProviderPreset.gemini)
                        Text("Custom").tag(VoiceProviderPreset.custom)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("LiveVoiceProviderPresetPicker")
                    .onChange(of: liveVoiceProviderPreset) { next in
                        guard isHydratingLiveVoice == false else { return }
                        if next == .custom { return }
                        liveVoiceProbeGeneration &+= 1
                        liveVoiceProbing = false
                        liveVoiceIDDraft = ""
                        environment.settings.setString(nil, for: LiveVoiceSettings.voicePresetKey)
                        liveVoice.clearDiscoveredCapabilities()
                        liveVoiceProbeNotice = nil
                        if next == .openai {
                            liveVoiceProtocol = .openaiRealtime
                            environment.settings.setString(LiveVoiceProtocol.openaiRealtime.storageValue, for: LiveVoiceSettings.protocolKey)
                            liveVoiceEndpointDraft = openAIRealtimeDefaultEndpoint
                            environment.settings.setString(openAIRealtimeDefaultEndpoint, for: LiveVoiceSettings.endpointURLKey)
                            if liveVoiceModelDraft.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("gemini") {
                                liveVoiceModelDraft = ""
                                environment.settings.setString(nil, for: LiveVoiceSettings.modelKey)
                            }
                        } else if next == .gemini {
                            let defaultGemini = LiveVoiceSettings.defaultEndpoint(for: .geminiLive)
                            liveVoiceProtocol = .geminiLive
                            environment.settings.setString(LiveVoiceProtocol.geminiLive.storageValue, for: LiveVoiceSettings.protocolKey)
                            liveVoiceEndpointDraft = defaultGemini
                            environment.settings.setString(defaultGemini, for: LiveVoiceSettings.endpointURLKey)
                            if liveVoiceModelDraft.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("gpt") {
                                liveVoiceModelDraft = ""
                                environment.settings.setString(nil, for: LiveVoiceSettings.modelKey)
                            }
                        }
                        liveVoice.refreshTokenPresence(forOrigin: currentLiveVoiceOrigin)
                        syncLiveVoicePreferencesIfValid()
                    }
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Protocol")
                        .font(SynaraTypography.supporting)
                    Picker("Protocol", selection: $liveVoiceProtocol) {
                        Text("OpenAI Realtime").tag(LiveVoiceProtocol.openaiRealtime)
                        Text("Gemini Live").tag(LiveVoiceProtocol.geminiLive)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("LiveVoiceProtocolPicker")
                    .onChange(of: liveVoiceProtocol) { next in
                        guard isHydratingLiveVoice == false else { return }
                        liveVoiceProbeGeneration &+= 1
                        liveVoiceProbing = false
                        environment.settings.setString(next.storageValue, for: LiveVoiceSettings.protocolKey)
                        liveVoiceIDDraft = ""
                        environment.settings.setString(nil, for: LiveVoiceSettings.voicePresetKey)
                        liveVoice.clearDiscoveredCapabilities()
                        liveVoiceProbeNotice = nil
                        let defaultGemini = LiveVoiceSettings.defaultEndpoint(for: .geminiLive)
                        let trimmed = liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if next == .geminiLive && trimmed.isEmpty {
                            liveVoiceEndpointDraft = defaultGemini
                            environment.settings.setString(defaultGemini, for: LiveVoiceSettings.endpointURLKey)
                        } else if next == .openaiRealtime && trimmed == defaultGemini {
                            liveVoiceEndpointDraft = ""
                            environment.settings.setString(nil, for: LiveVoiceSettings.endpointURLKey)
                        }
                        liveVoiceProviderPreset = Self.deriveProviderPreset(
                            protocol: next,
                            endpointURL: liveVoiceEndpointDraft
                        )
                        liveVoice.refreshTokenPresence(forOrigin: currentLiveVoiceOrigin)
                        syncLiveVoicePreferencesIfValid()
                    }
                }
                .padding(.vertical, 2)

                TextField(endpointPlaceholder, text: $liveVoiceEndpointDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("LiveVoiceEndpointURLField")
                    .onChange(of: liveVoiceEndpointDraft) { value in
                        guard isHydratingLiveVoice == false else { return }
                        liveVoiceProbeGeneration &+= 1
                        liveVoiceProbing = false
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        environment.settings.setString(
                            trimmed.isEmpty ? nil : trimmed,
                            for: LiveVoiceSettings.endpointURLKey
                        )
                        liveVoiceProviderPreset = Self.deriveProviderPreset(
                            protocol: liveVoiceProtocol,
                            endpointURL: trimmed
                        )
                        liveVoice.clearDiscoveredCapabilities()
                        liveVoiceProbeNotice = nil
                        liveVoice.refreshTokenPresence(forOrigin: currentLiveVoiceOrigin)
                        scheduleLiveVoiceSync()
                    }

                if let validationError = liveVoiceValidationError {
                    Text(validationError)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.criticalText)
                }

                TextField(modelPlaceholder, text: $liveVoiceModelDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("LiveVoiceModelField")
                    .onChange(of: liveVoiceModelDraft) { value in
                        guard isHydratingLiveVoice == false else { return }
                        let normalized = SynaraCore.liveVoiceNormalizeModel(raw: value)
                        environment.settings.setString(
                            normalized.isEmpty ? nil : normalized,
                            for: LiveVoiceSettings.modelKey
                        )
                        scheduleLiveVoiceSync()
                    }

                VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                    HStack {
                        Text("API key / Access token")
                            .font(SynaraTypography.supporting.weight(.medium))
                        Spacer()
                        HStack(spacing: SynaraSpacing.xSmall) {
                            Circle()
                                .fill(tokenSyncBadgeColor)
                                .frame(width: 8, height: 8)
                            Text(tokenSyncBadgeText)
                                .font(SynaraTypography.fineMetaBold)
                                .foregroundStyle(tokenSyncBadgeColor)
                        }
                        .padding(.horizontal, SynaraSpacing.small)
                        .padding(.vertical, SynaraSpacing.xSmall)
                        .background(tokenSyncBadgeColor.opacity(0.14))
                        .clipShape(Capsule(style: .continuous))
                    }

                    SynaraSecretField(
                        title: liveVoice.hasStoredToken
                            ? String(localized: "Enter new key or token to replace stored secret")
                            : String(localized: "Paste API key or bearer token"),
                        text: $liveVoiceTokenDraft,
                        fieldAccessibilityIdentifier: "LiveVoiceBearerTokenField"
                    )
                }

                ViewThatFits(in: .horizontal) {
                    HStack {
                        Button("Save token") {
                            saveLiveVoiceToken()
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: SynaraHitTarget.minimum)
                        .disabled(liveVoiceTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("LiveVoiceSaveTokenButton")

                        Spacer()

                        Button("Clear token", role: .destructive) {
                            showsClearTokenConfirmation = true
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: SynaraHitTarget.minimum)
                        .disabled(liveVoice.hasStoredToken == false)
                        .accessibilityIdentifier("LiveVoiceClearTokenButton")
                    }
                    VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                        Button("Save token") {
                            saveLiveVoiceToken()
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: SynaraHitTarget.minimum, alignment: .leading)
                        .disabled(liveVoiceTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("LiveVoiceSaveTokenButton")

                        Button("Clear token", role: .destructive) {
                            showsClearTokenConfirmation = true
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: SynaraHitTarget.minimum, alignment: .leading)
                        .disabled(liveVoice.hasStoredToken == false)
                        .accessibilityIdentifier("LiveVoiceClearTokenButton")
                    }
                }

                if let liveVoiceTokenNotice {
                    Text(liveVoiceTokenNotice)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                } else if liveVoice.hasStoredToken && liveVoice.tokenSyncState == .localOnly {
                    Text("Saved in Keychain on this device. Verify this session or unlock Recovery to encrypt and sync it across your devices.")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
            } header: {
                Text("Provider & connection")
            } footer: {
                Text("Connect an OpenAI Realtime or Gemini Live endpoint over secure wss:// (ws://localhost is allowed for local servers). Leave blank to hide Voice assistant controls across rooms. Connection preferences sync via Matrix account data; API keys are encrypted with Recovery (or stored in Keychain if Recovery is locked).")
            }

            Section {
                Button {
                    SynaraHaptics.trigger(.lightImpact)
                    flushPendingLiveVoiceSync()
                    environment.router.present(.generalVoice)
                } label: {
                    Label("Start Live Voice", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(hasValidEndpoint == false)
                .accessibilityIdentifier("LiveVoiceStartGeneralButton")
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            } header: {
                Text("Direct conversation")
            } footer: {
                Text(
                    hasValidEndpoint
                        ? String(localized: "Talk directly with your configured voice provider outside any Matrix room, or start a room session from any room’s header.")
                        : String(localized: "Connect a voice provider above to start a direct conversation outside any Matrix room.")
                )
            }

            Section {
                Button {
                    probeLiveVoiceEndpoint()
                } label: {
                    HStack {
                        Text(liveVoiceProbing ? String(localized: "Checking endpoint…") : String(localized: "Test & refresh voices"))
                        Spacer()
                        if liveVoiceProbing {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(liveVoiceProbing || liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || liveVoiceValidationError != nil)
                .accessibilityIdentifier("LiveVoiceProbeButton")

                if let voices = liveVoice.discoveredCapabilities?.voices, voices.isEmpty == false {
                    let voiceIsCustom = liveVoiceIDDraft.isEmpty == false && voices.contains(where: { $0.id == liveVoiceIDDraft }) == false
                    Picker("Voice", selection: $liveVoiceIDDraft) {
                        Text("Server default").tag("")
                        ForEach(voices, id: \.id) { option in
                            Text(option.label).tag(option.id)
                        }
                    }
                    .accessibilityIdentifier("LiveVoiceDiscoveredPicker")
                    .onChange(of: liveVoiceIDDraft) { value in
                        guard isHydratingLiveVoice == false else { return }
                        let normalized = SynaraCore.liveVoiceNormalizeVoiceId(raw: value)
                        environment.settings.setString(
                            normalized.isEmpty ? nil : normalized,
                            for: LiveVoiceSettings.voicePresetKey
                        )
                        syncLiveVoicePreferencesIfValid()
                    }

                    if showCustomVoiceIDField || voiceIsCustom {
                        TextField(voiceIDPlaceholder, text: $liveVoiceIDDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("LiveVoiceVoiceIDField")
                            .onChange(of: liveVoiceIDDraft) { value in
                                guard isHydratingLiveVoice == false else { return }
                                let normalized = SynaraCore.liveVoiceNormalizeVoiceId(raw: value)
                                environment.settings.setString(
                                    normalized.isEmpty ? nil : normalized,
                                    for: LiveVoiceSettings.voicePresetKey
                                )
                                scheduleLiveVoiceSync()
                            }
                    } else {
                        Button("Enter custom voice ID") {
                            showCustomVoiceIDField = true
                        }
                        .font(SynaraTypography.supporting)
                    }
                } else {
                    TextField(voiceIDPlaceholder, text: $liveVoiceIDDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("LiveVoiceVoiceIDField")
                        .onChange(of: liveVoiceIDDraft) { value in
                            guard isHydratingLiveVoice == false else { return }
                            let normalized = SynaraCore.liveVoiceNormalizeVoiceId(raw: value)
                            environment.settings.setString(
                                normalized.isEmpty ? nil : normalized,
                                for: LiveVoiceSettings.voicePresetKey
                            )
                            scheduleLiveVoiceSync()
                        }
                }

                if let liveVoiceProbeNotice {
                    Text(liveVoiceProbeNotice)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Microphone mode")
                        .font(SynaraTypography.supporting)
                    Picker("Microphone mode", selection: $liveVoicePushToTalk) {
                        Text("Push-to-talk").tag(true)
                        Text("Hands-free").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(liveVoice.isMicModeLocked)
                    .accessibilityIdentifier("LiveVoicePushToTalkToggle")
                    .onChange(of: liveVoicePushToTalk) { value in
                        guard isHydratingLiveVoice == false else { return }
                        environment.settings.set(value, for: LiveVoiceSettings.pushToTalkKey)
                        liveVoice.setPushToTalk(value)
                        syncLiveVoicePreferencesIfValid()
                    }
                    Text(
                        liveVoice.isMicModeLocked
                            ? String(localized: "End and reconnect your Gemini Live call to switch microphone mode.")
                            : (liveVoicePushToTalk
                                ? String(localized: "Hold the Talk button while speaking.")
                                : String(localized: "Keep the mic open; you can interrupt while the assistant speaks."))
                    )
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                }
                .padding(.vertical, 2)
            } header: {
                Text("Voice & microphone")
            }

            Section {
                Toggle(isOn: $liveVoiceAutoSpeakAgentReplies) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Read agent replies aloud")
                        Text("While a Voice assistant call is active, speak newly arriving replies and approval prompts from your configured agents.")
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                }
                .accessibilityIdentifier("LiveVoiceAutoSpeakToggle")
                .onChange(of: liveVoiceAutoSpeakAgentReplies) { value in
                    guard isHydratingLiveVoice == false else { return }
                    environment.settings.set(value, for: LiveVoiceSettings.autoSpeakAgentRepliesKey)
                    syncLiveVoicePreferencesIfValid()
                }

                NavigationLink(value: SettingsPage.agents) {
                    Text("Manage agent accounts")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Room reply summary depth")
                        .font(SynaraTypography.supporting)
                    Picker("Room reply summary depth", selection: $liveVoiceRoomReplyDetail) {
                        Text("Brief").tag(LiveVoiceReplyDetail.brief)
                        Text("Balanced").tag(LiveVoiceReplyDetail.balanced)
                        Text("Detailed").tag(LiveVoiceReplyDetail.detailed)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("LiveVoiceRoomReplyDetailPicker")
                    .onChange(of: liveVoiceRoomReplyDetail) { value in
                        guard isHydratingLiveVoice == false else { return }
                        environment.settings.setString(
                            value.storageValue,
                            for: LiveVoiceSettings.roomReplyDetailKey
                        )
                        liveVoice.setRoomReplyDetail(value)
                        syncLiveVoicePreferencesIfValid()
                    }
                    Text("Brief: 1–3 sentence headline. Balanced: scales with technical depth. Detailed: thorough walkthrough of outcomes, metrics, and open decisions.")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                    Text("Room instructions (optional)")
                        .font(SynaraTypography.supporting)
                    TextField(
                        "e.g. Keep summaries concise and highlight decisions or action items",
                        text: $liveVoiceRoomInstructionsDraft,
                        axis: .vertical
                    )
                    .lineLimit(3...6)
                    .accessibilityIdentifier("LiveVoiceRoomInstructionsField")
                    .onChange(of: liveVoiceRoomInstructionsDraft) { value in
                        guard isHydratingLiveVoice == false else { return }
                        let normalized = SynaraCore.liveVoiceNormalizeRoomInstructions(raw: value)
                        environment.settings.setString(
                            normalized.isEmpty ? nil : normalized,
                            for: LiveVoiceSettings.roomInstructionsKey
                        )
                        scheduleLiveVoiceSync()
                    }
                    Text("Synced across devices. Appended to Synara’s built-in room voice instructions without changing confirmation or safety rules.")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                .padding(.vertical, 2)
            } header: {
                Text("Room assistant")
            }
        }
        .navigationTitle(SettingsPage.voice.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.voice.screenIdentifier)
        .confirmationDialog(
            "Clear stored Voice assistant token?",
            isPresented: $showsClearTokenConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear token", role: .destructive) {
                clearLiveVoiceToken()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Synara will remove your saved Voice assistant API key or access token from this device and Recovery sync.")
        }
        .onDisappear {
            flushPendingLiveVoiceSync()
        }
        .task {
            isHydratingLiveVoice = true
            liveVoiceProtocol = LiveVoiceSettings.voiceProtocol(in: environment.settings)
            liveVoiceEndpointDraft = LiveVoiceSettings.endpointURLString(in: environment.settings)
            liveVoiceProviderPreset = Self.deriveProviderPreset(
                protocol: liveVoiceProtocol,
                endpointURL: liveVoiceEndpointDraft
            )
            liveVoiceModelDraft = LiveVoiceSettings.modelString(in: environment.settings)
            liveVoiceIDDraft = LiveVoiceSettings.voiceID(in: environment.settings)
            liveVoicePushToTalk = LiveVoiceSettings.isPushToTalk(in: environment.settings)
            liveVoiceAutoSpeakAgentReplies = LiveVoiceSettings.autoSpeakAgentReplies(in: environment.settings)
            liveVoiceRoomReplyDetail = LiveVoiceSettings.roomReplyDetail(in: environment.settings)
            liveVoiceRoomInstructionsDraft = LiveVoiceSettings.roomInstructions(in: environment.settings)
            liveVoice.refreshTokenPresence(forOrigin: currentLiveVoiceOrigin)
            isHydratingLiveVoice = false

            if let synced = await environment.matrix.liveVoiceSettingsSnapshot() {
                await MainActor.run {
                    isHydratingLiveVoice = true
                    LiveVoiceSettings.applySyncedSettings(synced, to: environment.settings)
                    liveVoiceProtocol = synced.protocol
                    liveVoiceEndpointDraft = synced.endpointUrl
                    liveVoiceProviderPreset = Self.deriveProviderPreset(
                        protocol: synced.protocol,
                        endpointURL: synced.endpointUrl
                    )
                    liveVoiceModelDraft = synced.model
                    liveVoiceIDDraft = synced.voice
                    liveVoicePushToTalk = synced.pttMode
                    liveVoiceAutoSpeakAgentReplies = synced.autoSpeakAgentReplies
                    liveVoiceRoomReplyDetail = synced.roomReplyDetail
                    liveVoiceRoomInstructionsDraft = synced.roomInstructions
                    isHydratingLiveVoice = false
                }
            }
            await liveVoice.syncBearerToken(using: environment.matrix, boundOrigin: currentLiveVoiceOrigin)
        }
    }

    private func scheduleLiveVoiceSync() {
        liveVoiceSyncTask?.cancel()
        liveVoiceSyncGeneration &+= 1
        let generation = liveVoiceSyncGeneration
        liveVoiceSyncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard Task.isCancelled == false, liveVoiceSyncGeneration == generation else { return }
            liveVoiceSyncTask = nil
            syncLiveVoicePreferencesIfValid()
        }
    }

    private func flushPendingLiveVoiceSync() {
        guard liveVoiceSyncTask != nil else { return }
        liveVoiceSyncTask?.cancel()
        liveVoiceSyncTask = nil
        syncLiveVoicePreferencesIfValid()
    }

    private func syncLiveVoicePreferencesIfValid() {
        guard isHydratingLiveVoice == false else { return }
        let trimmed = liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty || LiveVoiceSettings.validateEndpointURL(trimmed).valid else { return }
        let synced = LiveVoiceSettings.syncedSettings(from: environment.settings)
        Task {
            _ = try? await environment.matrix.setLiveVoiceSettings(synced)
        }
    }

    private func probeLiveVoiceEndpoint() {
        let trimmedURL = liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedURL.isEmpty == false else { return }
        let proto = liveVoiceProtocol
        let model = liveVoiceModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftToken = liveVoiceTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        liveVoiceProbeGeneration &+= 1
        let generation = liveVoiceProbeGeneration
        liveVoiceProbing = true
        liveVoiceProbeNotice = nil
        Task {
            defer {
                if liveVoiceProbeGeneration == generation {
                    liveVoiceProbing = false
                }
            }
            do {
                let result = try await liveVoice.probeCapabilities(
                    voiceProtocol: proto,
                    endpointURL: trimmedURL,
                    model: model,
                    tokenOverride: draftToken.isEmpty ? nil : draftToken
                )
                guard liveVoiceProbeGeneration == generation else { return }
                liveVoiceProbeNotice = result.message
            } catch {
                guard liveVoiceProbeGeneration == generation else { return }
                liveVoiceProbeNotice = error.localizedDescription
            }
        }
    }

    private func saveLiveVoiceToken() {
        let trimmed = liveVoiceTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return }
        let boundOrigin = currentLiveVoiceOrigin
        Task {
            do {
                let syncState = try await liveVoice.saveBearerToken(
                    trimmed,
                    boundOrigin: boundOrigin,
                    matrix: environment.matrix
                )
                liveVoiceTokenDraft = ""
                liveVoiceTokenNotice = syncState == .synced
                    ? String(localized: "Token encrypted & synced across your verified devices.")
                    : String(localized: "Token saved to Keychain on this device.")
                if liveVoiceEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
                   liveVoiceValidationError == nil {
                    probeLiveVoiceEndpoint()
                }
            } catch {
                liveVoiceTokenNotice = error.localizedDescription
            }
        }
    }

    private func clearLiveVoiceToken() {
        Task {
            do {
                try await liveVoice.clearBearerToken(matrix: environment.matrix)
                liveVoiceTokenDraft = ""
                liveVoiceTokenNotice = String(localized: "Access token cleared.")
            } catch {
                liveVoiceTokenNotice = error.localizedDescription
            }
        }
    }
}

/// Advanced: status readouts that describe how Synara works rather than a
/// choice. Calls was on Account; Security details on Security.
private struct AdvancedSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var rtcTransports: SharedCoreRtcTransportsSnapshot?
    @State private var isRefreshingRtc = false

    var body: some View {
        Form {
            Section {
                Text(
                    rtcTransports.map(SharedCoreRtcTransports.diagnosticCopy)
                        ?? String(localized: "Calls aren’t set up on this server.")
                )
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityIdentifier("SettingsRtcTransportsDiagnostic")
                Button {
                    refreshRtcTransports()
                } label: {
                    if isRefreshingRtc {
                        ProgressView()
                    } else {
                        Text("Refresh")
                    }
                }
                .disabled(isRefreshingRtc)
                .accessibilityIdentifier("SettingsRtcTransportsRefresh")
            } header: {
                Text("Calls")
            } footer: {
                Text("The call service your homeserver offers. Calls start from a room.")
            }

            Section("Security details") {
                SettingsInfoRow(title: String(localized: "Session storage"), value: String(localized: "Keychain"))
                    .accessibilityIdentifier("SecuritySessionStorageRow")
                SettingsInfoRow(title: String(localized: "Message security"), value: "Matrix Rust SDK")
                    .accessibilityIdentifier("SecurityMatrixSDKRow")
            }
        }
        .navigationTitle(SettingsPage.advanced.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.advanced.screenIdentifier)
        .task {
            let rtc = await environment.matrix.rtcTransportsSnapshot()
            await MainActor.run {
                rtcTransports = rtc
            }
        }
    }

    private func refreshRtcTransports() {
        isRefreshingRtc = true
        Task {
            let next = await environment.matrix.rtcTransportsRefresh()
            await MainActor.run {
                rtcTransports = next
                isRefreshingRtc = false
            }
        }
    }
}

private struct SessionDeviceRow: View {
    let device: SharedCoreSessionDevice
    let isSigningOut: Bool
    let isRequestingVerification: Bool
    let onVerify: () -> Void
    let onSignOut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            HStack(alignment: .firstTextBaseline) {
                Text(device.isCurrent ? String(localized: "This device") : device.displayName)
                    .font(SynaraTypography.body)
                    .foregroundStyle(SynaraColor.primaryText)
                Spacer()
                if device.isCurrent == false {
                    Menu {
                        Button("Verify", systemImage: "checkmark.shield", action: onVerify)
                            .disabled(isRequestingVerification)
                            .accessibilityIdentifier("VerifySessionButton-\(device.id)")
                        Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: onSignOut)
                            .disabled(isSigningOut)
                            .accessibilityIdentifier("SignOutSessionButton-\(device.id)")
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                            .contentShape(Rectangle())
                            .accessibilityLabel("Actions for \(device.displayName)")
                    }
                    .accessibilityIdentifier("SessionActionsButton-\(device.id)")
                }
            }
            Text(device.trustDisplayName)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityIdentifier("SettingsSessionTrust-\(device.id)")
            if let trustDetail = device.trustDetail {
                Text(trustDetail)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
            }
            if device.isCrossSignedByOwner && device.staleSignature == false {
                Text("Signed by your identity")
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
            }
            if let firstSeen = SharedCoreDevicesLive.firstSeenDisplay(firstSeenTs: device.firstSeenTs) {
                Text(firstSeen)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
            }
            if let lastActivity = SharedCoreDevicesLive.lastActivityDisplay(lastSeenTs: device.lastSeenTs) {
                Text(lastActivity)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
            }
            if let fingerprint = device.ed25519Fingerprint {
                Text("Identity key \(fingerprint)")
                    .font(SynaraTypography.monoBody)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .textSelection(.enabled)
            }
            Text(device.id)
                .font(SynaraTypography.monoBody)
                .foregroundStyle(SynaraColor.secondaryText)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(device.isCurrent ? "SettingsCurrentSessionRow" : "SettingsSessionRow-\(device.id)")
    }
}

/// Push rules on the Notifications screen. Toggles and pickers move at once
/// and roll back with an inline message when the server refuses; they used
/// to snap back until the round trip finished, and failures were silent.
@MainActor
final class PushRuleSettingsModel: ObservableObject {
    @Published private(set) var snapshot: SynaraPushRulesSnapshot?
    @Published private(set) var message: String?
    /// Bumps per edit; an older write neither rolls back nor overwrites a
    /// newer edit.
    private var revision = 0

    static let failureMessage = String(localized: "Could not update push rules. Check your connection and try again.")

    func load(using matrix: PushRuleSettingsServicing) async {
        let started = revision
        let loaded = await matrix.pushRulesSnapshot()
        guard started == revision else { return }
        snapshot = loaded
    }

    func setMention(
        _ keyPath: WritableKeyPath<SynaraPushRuleMentions, Bool>,
        ruleID: String,
        enabled: Bool,
        using matrix: PushRuleSettingsServicing
    ) async {
        await apply({ $0.mentions[keyPath: keyPath] = enabled }, using: matrix) {
            await matrix.setPushRuleMention(ruleID: ruleID, enabled: enabled)
        }
    }

    func setDefault(
        _ keyPath: WritableKeyPath<SynaraPushRulesSnapshot, String>,
        encrypted: Bool,
        oneToOne: Bool,
        mode: String,
        using matrix: PushRuleSettingsServicing
    ) async {
        await apply({ $0[keyPath: keyPath] = mode }, using: matrix) {
            await matrix.setPushRuleDefault(encrypted: encrypted, oneToOne: oneToOne, mode: mode)
        }
    }

    @discardableResult
    func addKeyword(_ keyword: String, using matrix: PushRuleSettingsServicing) async -> Bool {
        await apply({ snapshot in
            if snapshot.keywords.contains(keyword) == false {
                snapshot.keywords.append(keyword)
            }
        }, using: matrix) {
            await matrix.addPushKeyword(keyword)
        }
    }

    func removeKeyword(_ keyword: String, using matrix: PushRuleSettingsServicing) async {
        await apply({ $0.keywords.removeAll { $0 == keyword } }, using: matrix) {
            await matrix.removePushKeyword(keyword)
        }
    }

    @discardableResult
    private func apply(
        _ change: (inout SynaraPushRulesSnapshot) -> Void,
        using matrix: PushRuleSettingsServicing,
        write: () async -> Bool
    ) async -> Bool {
        guard let previous = snapshot else { return false }
        var next = previous
        change(&next)
        revision += 1
        let edit = revision
        snapshot = next
        message = nil
        guard await write() else {
            if edit == revision {
                snapshot = previous
            }
            message = Self.failureMessage
            return false
        }
        // The server's rules, unless a newer edit is already showing.
        let refreshed = await matrix.pushRulesSnapshot()
        if edit == revision, let refreshed {
            snapshot = refreshed
        }
        return true
    }
}

/// Notification preferences, ordered by what a user came to change: the iOS
/// permission, then the push rules, then previews. Agent accounts and
/// approvals live on Settings › Agents. Push registration and the local
/// delivery log live on Diagnostics (`NotificationDiagnosticsSettingsView`).
private struct NotificationSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var notificationStatus: NotificationPermissionStatus = .unavailable
    @State private var isRequestingNotifications = false
    @State private var showLockScreenMessagePreviews = SynaraSharedConstants.defaultLockScreenMessagePreviews
    @StateObject private var pushRuleSettings = PushRuleSettingsModel()
    @State private var keywordDraft = ""

    var body: some View {
        Form {
            Section("Permission") {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    Text(notificationStatus.displayName)
                        .font(SynaraTypography.body)
                    Text(notificationStatus.detail)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                .accessibilityIdentifier("NotificationPermissionStatus")

                if notificationStatus == .denied {
                    Button {
                        #if canImport(UIKit)
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                        #endif
                    } label: {
                        Text("Open iOS Settings")
                    }
                    .accessibilityIdentifier("NotificationOpenSystemSettingsButton")
                } else {
                    Button {
                        requestNotifications()
                    } label: {
                        if isRequestingNotifications {
                            ProgressView()
                        } else {
                            Text(notificationStatus == .notDetermined ? "Enable notifications" : "Request notification permission")
                        }
                    }
                    .disabled(isRequestingNotifications)
                    .accessibilityIdentifier("NotificationPermissionButton")
                }
            }

            pushRuleSections

            Section {
                Toggle("Show message content in notifications", isOn: $showLockScreenMessagePreviews)
                    .accessibilityIdentifier("LockScreenMessagePreviewsToggle")
                    .onChange(of: showLockScreenMessagePreviews) { value in
                        environment.settings.set(value, for: SynaraSharedConstants.lockScreenMessagePreviewsKey)
                    }
            } header: {
                Text("Previews")
            } footer: {
                Text("Off by default. Previews are decrypted on this device, and the push service only sees message IDs. iOS Show Previews still decides what the Lock Screen shows.")
                    .accessibilityIdentifier("LockScreenMessagePreviewsHelp")
            }

            // A link to the Diagnostics page for people troubleshooting
            // notifications here; its controls live only there.
            Section {
                NavigationLink(value: SettingsPage.diagnostics) {
                    LabeledContent(SettingsPage.diagnostics.title) {
                        Text(environment.push.registrationStateDescription)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(1)
                    }
                }
                .accessibilityIdentifier("NotificationDiagnosticsLink")
            } header: {
                Text("Troubleshooting")
            } footer: {
                Text("Push registration and the local delivery log, also under Settings › Diagnostics.")
            }
        }
        .navigationTitle(SettingsPage.notifications.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.notifications.screenIdentifier)
        .task {
            showLockScreenMessagePreviews = environment.settings.bool(
                for: SynaraSharedConstants.lockScreenMessagePreviewsKey
            )
            notificationStatus = await environment.notificationPermission.currentStatus()
            await pushRuleSettings.load(using: environment.matrix)
        }
    }

    @ViewBuilder
    private var pushRuleSections: some View {
            if let pushRules = pushRuleSettings.snapshot {
                if let message = pushRuleSettings.message {
                    Section {
                        Text(message)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.criticalText)
                            .accessibilityIdentifier("PushRulesErrorText")
                    }
                }
                Section("Direct messages") {
                    pushModePicker(
                        String(localized: "Unencrypted"),
                        identifier: "PushRuleDefault-dm",
                        current: pushRules.dm
                    ) { mode in
                        await updateDefault(\.dm, encrypted: false, oneToOne: true, mode: mode)
                    }
                    pushModePicker(
                        String(localized: "Encrypted"),
                        identifier: "PushRuleDefault-dmEncrypted",
                        current: pushRules.dmEncrypted
                    ) { mode in
                        await updateDefault(\.dmEncrypted, encrypted: true, oneToOne: true, mode: mode)
                    }
                }
                Section("Rooms") {
                    pushModePicker(
                        String(localized: "Unencrypted"),
                        identifier: "PushRuleDefault-group",
                        current: pushRules.group
                    ) { mode in
                        await updateDefault(\.group, encrypted: false, oneToOne: false, mode: mode)
                    }
                    pushModePicker(
                        String(localized: "Encrypted"),
                        identifier: "PushRuleDefault-groupEncrypted",
                        current: pushRules.groupEncrypted
                    ) { mode in
                        await updateDefault(\.groupEncrypted, encrypted: true, oneToOne: false, mode: mode)
                    }
                }
                Section("Mentions") {
                    mentionToggle(
                        String(localized: "Mentions of your user ID"),
                        enabled: pushRules.mentions.userMention,
                        keyPath: \.userMention,
                        ruleID: "userMention"
                    )
                    mentionToggle(
                        String(localized: "Contains your display name"),
                        enabled: pushRules.mentions.displayName,
                        keyPath: \.displayName,
                        ruleID: "displayName"
                    )
                    mentionToggle(
                        String(localized: "Contains your username"),
                        enabled: pushRules.mentions.userName,
                        keyPath: \.userName,
                        ruleID: "userName"
                    )
                    mentionToggle(
                        String(localized: "Mentions of @room"),
                        enabled: pushRules.mentions.roomMention,
                        keyPath: \.roomMention,
                        ruleID: "roomMention"
                    )
                    mentionToggle(
                        String(localized: "Contains @room"),
                        enabled: pushRules.mentions.atRoom,
                        keyPath: \.atRoom,
                        ruleID: "atRoom"
                    )
                }
                Section("Keywords") {
                    ForEach(pushRules.keywords, id: \.self) { keyword in
                        SettingsRemovableRow(
                            title: keyword,
                            accessibilityLabel: "Remove keyword \(keyword)"
                        ) {
                            let matrix = environment.matrix
                            Task { await pushRuleSettings.removeKeyword(keyword, using: matrix) }
                        }
                        .accessibilityIdentifier("NotificationKeyword-\(keyword)")
                    }
                    TextField("Keyword", text: $keywordDraft)
                        .accessibilityIdentifier("NotificationKeywordField")
                    Button("Add keyword") {
                        let keyword = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard keyword.isEmpty == false else { return }
                        let matrix = environment.matrix
                        Task {
                            // Keep the draft when the server refuses it.
                            if await pushRuleSettings.addKeyword(keyword, using: matrix) {
                                keywordDraft = ""
                            }
                        }
                    }
                    .disabled(keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("NotificationAddKeywordButton")
                }
            }
    }

    @ViewBuilder
    private func pushModePicker(
        _ title: String,
        identifier: String,
        current: String,
        onChange: @escaping (String) async -> Void
    ) -> some View {
        Picker(title, selection: Binding(
            get: { current },
            set: { mode in
                Task { await onChange(mode) }
            }
        )) {
            Text("All messages").tag("all")
            Text("Mentions and keywords").tag("mentions")
            Text("Off").tag("mute")
        }
        .accessibilityIdentifier(identifier)
    }

    private func mentionToggle(
        _ title: String,
        enabled: Bool,
        keyPath: WritableKeyPath<SynaraPushRuleMentions, Bool>,
        ruleID: String
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { enabled },
            set: { value in
                let matrix = environment.matrix
                Task {
                    await pushRuleSettings.setMention(keyPath, ruleID: ruleID, enabled: value, using: matrix)
                }
            }
        ))
        .accessibilityIdentifier("PushRuleMention-\(ruleID)")
    }

    private func updateDefault(
        _ keyPath: WritableKeyPath<SynaraPushRulesSnapshot, String>,
        encrypted: Bool,
        oneToOne: Bool,
        mode: String
    ) async {
        await pushRuleSettings.setDefault(
            keyPath,
            encrypted: encrypted,
            oneToOne: oneToOne,
            mode: mode,
            using: environment.matrix
        )
    }

    private func requestNotifications() {
        isRequestingNotifications = true
        Task {
            let status = await environment.notificationPermission.requestAuthorization()
            await MainActor.run {
                notificationStatus = status
                isRequestingNotifications = false
                environment.logger.info("Notification permission status refreshed", category: .push)
                if status.allowsPushRegistration {
                    environment.push.beginRegistration()
                }
            }
        }
    }
}

/// Settings › Diagnostics: push registration and the on-device
/// notification-service log. Also linked from Notifications and Support.
private struct NotificationDiagnosticsSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var isRegisteringPush = false
    @State private var pushRegistrationStatus = ""
    @State private var notificationDiagnostics: [SynaraNotificationDiagnosticEntry] = []
    @State private var notificationDiagnosticReport = ""
    @State private var copyNotice: String?
    @State private var showsClearConfirmation = false

    var body: some View {
        Form {
            Section {
                SettingsInfoRow(
                    title: String(localized: "Status"),
                    value: pushRegistrationStatus.isEmpty
                        ? environment.push.registrationStateDescription
                        : pushRegistrationStatus
                )
                .accessibilityIdentifier("PushRegistrationStatusRow")
                Button {
                    registerPush()
                } label: {
                    if isRegisteringPush {
                        ProgressView()
                    } else {
                        Text(environment.push.isRegistered ? "Re-register push" : "Register push")
                    }
                }
                .disabled(isRegisteringPush || environment.push.isRegistrationAvailable == false)
                .accessibilityIdentifier("PushRegistrationButton")
            } header: {
                Text("Delivery")
            } footer: {
                Text(environment.push.pushGatewayURL == nil ? "Push delivery is unavailable in this build." : "Push delivery is configured for this build.")
            }

            Section {
                if notificationDiagnostics.isEmpty {
                    Text("No notification-service activity recorded yet.")
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("NotificationDiagnosticsEmpty")
                } else {
                    ForEach(notificationDiagnostics.suffix(24).reversed()) { entry in
                        LabeledContent(entry.stage) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                if let runID = entry.runID {
                                    Text(String(runID.uuidString.prefix(8)).lowercased())
                                        .font(.caption2.monospaced())
                                }
                            }
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                        .accessibilityIdentifier("NotificationDiagnostic-\(entry.id.uuidString)")
                    }
                }
                Button("Refresh diagnostics") {
                    reloadNotificationDiagnostics()
                }
                .accessibilityIdentifier("RefreshNotificationDiagnosticsButton")
                Button("Copy diagnostic report") {
                    UIPasteboard.general.string = notificationDiagnosticReport
                    copyNotice = String(localized: "Diagnostic report copied.")
                }
                .disabled(notificationDiagnosticReport.isEmpty)
                .accessibilityIdentifier("CopyNotificationDiagnosticReportButton")
                ShareLink(item: notificationDiagnosticReport) {
                    Text("Share diagnostic report")
                }
                .disabled(notificationDiagnosticReport.isEmpty)
                .accessibilityIdentifier("ShareNotificationDiagnosticReportButton")
                if notificationDiagnostics.isEmpty == false {
                    Button("Clear diagnostics", role: .destructive) {
                        showsClearConfirmation = true
                    }
                    .accessibilityIdentifier("ClearNotificationDiagnosticsButton")
                }
            } header: {
                Text("Local delivery diagnostics")
            } footer: {
                Text("If a notification preview goes missing, copy or share this report. It lists the app version, notification settings and recent delivery steps, never message content, Matrix IDs, tokens or account secrets, and stays on this device until you share it.")
            }
        }
        .navigationTitle(SettingsPage.diagnostics.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.diagnostics.screenIdentifier)
        .synaraTransientNotice($copyNotice, systemImage: "doc.on.doc")
        .confirmationDialog(
            "Clear diagnostic records?",
            isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear diagnostics", role: .destructive) {
                SynaraNotificationDiagnostics.clear()
                reloadNotificationDiagnostics()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Reports stored on this device are deleted. Nothing is sent anywhere.")
        }
        .task {
            reloadNotificationDiagnostics()
        }
    }

    private func reloadNotificationDiagnostics() {
        notificationDiagnostics = SynaraNotificationDiagnostics.entries()
        notificationDiagnosticReport = ""
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let context = SynaraNotificationDiagnosticReport.Context.capture(
                settings: settings,
                pushRegistrationAvailable: environment.push.isRegistrationAvailable,
                pushRegistered: environment.push.isRegistered,
                pushGatewayConfigured: environment.push.pushGatewayURL != nil
            )
            notificationDiagnosticReport = SynaraNotificationDiagnosticReport.text(
                context: context,
                entries: notificationDiagnostics,
                sessionRejectedCount: SynaraNotificationDiagnostics.sessionRejectedCount()
            )
        }
    }

    /// APNs and the pusher answer after `beginRegistration` returns, so the
    /// spinner stays until the service's status moves (bounded).
    private func registerPush() {
        guard isRegisteringPush == false else { return }
        isRegisteringPush = true
        let push = environment.push
        let before = push.registrationStateDescription
        push.beginRegistration()
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if push.registrationStateDescription != before { break }
            }
            pushRegistrationStatus = push.registrationStateDescription
            isRegisteringPush = false
        }
    }
}

/// Media & links, as on desktop: GIFs, then links. Each toggle decides
/// whether this device contacts a third party, which can then see its IP
/// address, so each keeps its own footer. Was "GIFs & Link Previews".
private struct RichLinkSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var loadMediaAutomatically = true
    @State private var inlineGifLinks = true
    @State private var gifSearch = true
    @State private var xEmbeds = true
    @State private var facebookEmbeds = true
    @State private var linkPreviewMode = LinkPreviewMode.defaultMode
    @State private var shortenLinks = true
    @State private var didLoad = false
    /// Builds without a Klipy key (local, dev and CI test builds) cannot search.
    private let gifSearchConfigured = KlipyGifProvider.configured() != nil

    var body: some View {
        Form {
            Section {
                Toggle("Load media automatically", isOn: $loadMediaAutomatically)
                    .accessibilityIdentifier("MediaLoadAutomaticallyToggle")
                    .onChange(of: loadMediaAutomatically) { value in
                        guard didLoad else { return }
                        environment.settings.set(value, for: RichLinkSettings.loadMediaAutomaticallyKey)
                    }
            } header: {
                Text("Media")
            } footer: {
                Text("Download and show photos and media in rooms automatically. Turn off to load media only when you tap it.")
            }

            Section {
                Toggle("GIF search", isOn: Binding(
                    get: { gifSearchConfigured && gifSearch },
                    set: { gifSearch = $0 }
                ))
                .disabled(gifSearchConfigured == false)
                .accessibilityIdentifier("RichLinkGifSearchToggle")
                .onChange(of: gifSearch) { value in
                    guard didLoad else { return }
                    environment.settings.set(value, for: RichLinkSettings.gifSearchKey)
                }
            } header: {
                Text("GIFs")
            } footer: {
                if gifSearchConfigured {
                    Text("Show GIF search in the composer and for /gif. Your searches go to KLIPY, which can see your IP address. A GIF is sent as its KLIPY link.")
                } else {
                    Text("GIF search is not set up for this build.")
                }
            }

            Section {
                Toggle("Play GIF links inline", isOn: $inlineGifLinks)
                    .accessibilityIdentifier("RichLinkInlineGifToggle")
                    .onChange(of: inlineGifLinks) { value in
                        guard didLoad else { return }
                        environment.settings.set(value, for: RichLinkSettings.inlineGifLinksKey)
                    }
            } footer: {
                Text("Show Klipy and GIPHY links as GIFs. Your device loads them from the provider, which can see your IP address.")
            }

            Section {
                Picker("Link previews", selection: $linkPreviewMode) {
                    ForEach(LinkPreviewMode.allCases) { mode in
                        Text(mode.title)
                            .tag(mode)
                            .accessibilityIdentifier("RichLinkLinkPreviews-\(mode.rawValue)")
                    }
                }
                .accessibilityIdentifier("RichLinkLinkPreviewsPicker")
                .onChange(of: linkPreviewMode) { value in
                    guard didLoad else { return }
                    environment.settings.setString(value.rawValue, for: RichLinkSettings.linkPreviewsModeKey)
                    environment.settings.set(value != .never, for: RichLinkSettings.linkPreviewsKey)
                }
            } header: {
                Text("Links")
            } footer: {
                Text(linkPreviewMode.detail)
            }

            Section {
                Toggle("Show X posts", isOn: $xEmbeds)
                    .accessibilityIdentifier("RichLinkXPostsToggle")
                    .onChange(of: xEmbeds) { value in
                        guard didLoad else { return }
                        environment.settings.set(value, for: RichLinkSettings.xEmbedsKey)
                    }
            } footer: {
                Text("Show X's official embed and play its video for x.com links. Your device loads the embed from X in temporary storage; X can see your IP address.")
            }

            Section {
                Toggle("Show Facebook videos", isOn: $facebookEmbeds)
                    .accessibilityIdentifier("RichLinkFacebookVideosToggle")
                    .onChange(of: facebookEmbeds) { value in
                        guard didLoad else { return }
                        environment.settings.set(value, for: RichLinkSettings.facebookEmbedsKey)
                    }
            } footer: {
                Text("Play public Facebook videos and reels inline. Your device contacts Facebook, which can see your IP address.")
            }

            Section {
                Toggle("Shorten long links", isOn: $shortenLinks)
                    .accessibilityIdentifier("RichLinkShortenLinksToggle")
                    .onChange(of: shortenLinks) { value in
                        guard didLoad else { return }
                        environment.settings.set(value, for: SynaraShortLinks.settingKey)
                    }
            } footer: {
                Text("Show a long web address as its site and path. Tapping it still opens the full address.")
            }
        }
        .navigationTitle(SettingsPage.mediaLinks.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.mediaLinks.screenIdentifier)
        .onAppear {
            loadMediaAutomatically = environment.settings.bool(for: RichLinkSettings.loadMediaAutomaticallyKey)
            inlineGifLinks = environment.settings.bool(for: RichLinkSettings.inlineGifLinksKey)
            gifSearch = environment.settings.bool(for: RichLinkSettings.gifSearchKey)
            xEmbeds = environment.settings.bool(for: RichLinkSettings.xEmbedsKey)
            facebookEmbeds = environment.settings.bool(for: RichLinkSettings.facebookEmbedsKey)
            linkPreviewMode = LinkPreviewMode.resolve(from: environment.settings)
            shortenLinks = environment.settings.bool(for: SynaraShortLinks.settingKey)
            DispatchQueue.main.async {
                didLoad = true
            }
        }
    }
}

/// General: how Synara behaves on this device. 24-hour time was on
/// Appearance.
private struct GeneralSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var hour24Clock = false
    @State private var recentPinnedEnabled = false
    @State private var recentPinnedDays = RoomListSettings.defaultRecentPinnedDays

    var body: some View {
        Form {
            Section {
                Toggle("Recent & Pinned", isOn: $recentPinnedEnabled)
                    .accessibilityIdentifier("GeneralRecentPinnedToggle")
                    .onChange(of: recentPinnedEnabled) { value in
                        environment.settings.set(value, for: RoomListSettings.recentPinnedEnabledKey)
                    }
                Picker("Recent activity window", selection: $recentPinnedDays) {
                    ForEach(RoomListSettings.minRecentPinnedDays...RoomListSettings.maxRecentPinnedDays, id: \.self) { days in
                        Text(days == 1 ? String(localized: "1 day") : String(localized: "\(days) days"))
                            .tag(days)
                    }
                }
                .disabled(recentPinnedEnabled == false)
                .accessibilityIdentifier("GeneralRecentPinnedDaysPicker")
                .onChange(of: recentPinnedDays) { value in
                    environment.settings.setString(
                        String(RoomListSettings.clampDays(value)),
                        for: RoomListSettings.recentPinnedDaysKey
                    )
                }
            } header: {
                Text("Room list")
            } footer: {
                Text("Shows active rooms (excluding Low Priority) alongside pinned rooms without moving them out of folders.")
            }

            Section {
                Toggle("24-hour time", isOn: $hour24Clock)
                    .accessibilityIdentifier("AppearanceHour24Toggle")
                    .onChange(of: hour24Clock) { value in
                        environment.settings.set(value, for: SynaraSharedConstants.hour24ClockKey)
                    }
            } header: {
                Text("Date & time")
            } footer: {
                Text("Applies to times in the room list and timeline.")
            }
        }
        .navigationTitle(SettingsPage.general.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.general.screenIdentifier)
        .onAppear {
            hour24Clock = environment.settings.bool(for: SynaraSharedConstants.hour24ClockKey)
            recentPinnedEnabled = RoomListSettings.recentPinnedEnabled(in: environment.settings)
            recentPinnedDays = RoomListSettings.recentPinnedDays(in: environment.settings)
        }
    }
}

/// Messages: writing and drafts. Sync drafts across devices was on
/// Security & recovery.
private struct MessagesSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var hideMembershipChanges = false
    @State private var hideProfileChanges = true
    @State private var syncDrafts = true
    @State private var didLoadSyncDrafts = false
    @State private var draftKeyState: DraftSyncKeyState?

    var body: some View {
        Form {
            Section {
                Toggle("Hide membership changes", isOn: $hideMembershipChanges)
                    .accessibilityIdentifier("MessagesHideMembershipChangesToggle")
                    .onChange(of: hideMembershipChanges) { value in
                        guard didLoadSyncDrafts else { return }
                        environment.settings.set(value, for: RichLinkSettings.hideMembershipChangesKey)
                    }
                Toggle("Hide profile changes", isOn: $hideProfileChanges)
                    .accessibilityIdentifier("MessagesHideProfileChangesToggle")
                    .onChange(of: hideProfileChanges) { value in
                        guard didLoadSyncDrafts else { return }
                        environment.settings.set(value, for: RichLinkSettings.hideProfileChangesKey)
                    }
            } header: {
                Text("Timeline")
            } footer: {
                Text("Keep busy rooms focused by hiding join, leave, display name, and avatar change notices.")
            }

            Section {
                Toggle("Sync drafts across devices", isOn: $syncDrafts)
                    .accessibilityIdentifier("SyncDraftsToggle")
                    .onChange(of: syncDrafts) { value in
                        guard didLoadSyncDrafts else { return }
                        environment.settings.set(value, for: DraftSyncSettings.syncDraftsKey)
                        Task { await environment.draftSync.setEnabled(value) }
                    }
            } header: {
                Text("Drafts")
            } footer: {
                VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                    Text("Unsent messages follow you to your other Synara devices, end-to-end encrypted. It works on every device you have verified.")
                    if syncDrafts, let hint = DraftSyncKeyHint.text(for: draftKeyState) {
                        Text(hint)
                            .foregroundStyle(SynaraColor.primaryText)
                            .accessibilityIdentifier("SyncDraftsKeyHint")
                    }
                }
            }
        }
        .navigationTitle(SettingsPage.messages.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.messages.screenIdentifier)
        .task(id: syncDrafts) {
            draftKeyState = syncDrafts ? await environment.draftSync.keyState() : nil
            guard syncDrafts else { return }
            // An update for every room is how the core says the key arrived or was created.
            for await changedRoomID in environment.draftSync.updates() where changedRoomID == nil {
                draftKeyState = await environment.draftSync.keyState()
            }
        }
        .onAppear {
            hideMembershipChanges = environment.settings.bool(for: RichLinkSettings.hideMembershipChangesKey)
            hideProfileChanges = environment.settings.bool(for: RichLinkSettings.hideProfileChangesKey)
            syncDrafts = environment.settings.bool(for: DraftSyncSettings.syncDraftsKey)
            DispatchQueue.main.async {
                didLoadSyncDrafts = true
            }
        }
    }
}

/// Appearance, as on desktop: Theme, Text, then Message display.
private struct AppearanceSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @State private var baseColor = Color(synaraHex: SynaraThemeRamp.defaultBaseHex)
    @State private var hasCustomBaseColor = false
    @State private var didLoadBaseColor = false
    @State private var isBaseColorDirty = false
    @State private var persistTask: Task<Void, Never>?
    @State private var threadDisplay = ThreadDisplayMode.defaultMode

    var body: some View {
        Form {
            Section {
                SettingsInfoRow(title: String(localized: "Appearance"), value: String(localized: "System"))
                    .accessibilityIdentifier("AppearanceThemeRow")
                themeRampPreview
                HStack(spacing: 0) {
                    ForEach(SynaraThemeRamp.presets, id: \.hex) { preset in
                        let isSelected = SynaraThemeRamp.normalize(baseColor.synaraHexString()) == preset.hex
                        Button {
                            persistBaseColor(preset.hex)
                            baseColor = Color(synaraHex: preset.hex)
                        } label: {
                            Circle()
                                .fill(Color(synaraHex: preset.hex))
                                .frame(width: 24, height: 24)
                                .overlay {
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(SynaraTypography.fineMetaBold)
                                            .foregroundStyle(.white)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .overlay(
                                    Circle().stroke(
                                        isSelected
                                            ? SynaraColor.primaryText
                                            : SynaraColor.separator.opacity(0.5),
                                        lineWidth: isSelected ? 2 : 1.5
                                    )
                                )
                                .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.label)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("AppearancePreset-\(preset.key)")
                    }
                }
                .padding(.leading, -SynaraSpacing.small)
                ColorPicker("Custom", selection: $baseColor, supportsOpacity: false)
                    .accessibilityIdentifier("AppearanceBaseColorPicker")
                    .onChange(of: baseColor) { newValue in
                        guard didLoadBaseColor else { return }
                        isBaseColorDirty = true
                        schedulePersist(newValue)
                    }
                Button("Reset base color") {
                    persistTask?.cancel()
                    resetBaseColor()
                }
                .disabled(hasCustomBaseColor == false)
                .accessibilityIdentifier("AppearanceBaseColorReset")
            } header: {
                Text("Theme")
            } footer: {
                Text("Tints the backgrounds behind your rooms and messages.")
            }
            Section {
                SettingsInfoRow(
                    title: String(localized: "Text size"),
                    value: String(localized: "Uses iOS Dynamic Type")
                )
                    .accessibilityIdentifier("AppearanceTextSizeRow")
            } header: {
                Text("Text")
            } footer: {
                Text("Adjust text size in iOS Settings. Synara follows your system accessibility preferences.")
            }

            Section {
                Picker("Thread display", selection: $threadDisplay) {
                    ForEach(ThreadDisplayMode.allCases) { mode in
                        Text(mode.title)
                            .tag(mode)
                            .accessibilityIdentifier("AppearanceThreadDisplay-\(mode.rawValue)")
                    }
                }
                .accessibilityIdentifier("AppearanceThreadDisplayPicker")
                .onChange(of: threadDisplay) { value in
                    environment.settings.setString(value.rawValue, for: ThreadDisplayMode.settingsKey)
                }
            } header: {
                Text("Message display")
            } footer: {
                Text(threadDisplay.detail)
            }
        }
        .navigationTitle(SettingsPage.appearance.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.appearance.screenIdentifier)
        .onAppear {
            let stored = environment.settings.string(for: SynaraThemeRamp.storageKey)
            hasCustomBaseColor = SynaraThemeRamp.normalize(stored) != nil
            baseColor = Color(synaraHex: SynaraThemeRamp.resolve(stored))
            threadDisplay = ThreadDisplayMode.resolve(
                environment.settings.string(for: ThreadDisplayMode.settingsKey)
            )
            DispatchQueue.main.async {
                didLoadBaseColor = true
            }
        }
        .onDisappear {
            persistTask?.cancel()
            if isBaseColorDirty {
                commitBaseColor(baseColor)
            }
        }
    }

    private var themeRampPreview: some View {
        let tokens = SynaraThemeRamp.tokens(
            baseHex: SynaraThemeRamp.normalize(baseColor.synaraHexString()) ?? SynaraThemeRamp.defaultBaseHex,
            dark: colorScheme == .dark
        )
        return HStack(spacing: SynaraSpacing.medium) {
            rampSwatch(title: String(localized: "Rail"), hex: tokens.groupedSurface)
            rampSwatch(title: String(localized: "List"), hex: tokens.secondarySurface)
            rampSwatch(title: String(localized: "Chat"), hex: tokens.surface)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Theme ramp preview")
    }

    private func rampSwatch(title: String, hex: String) -> some View {
        VStack(spacing: SynaraSpacing.xSmall) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(synaraHex: hex))
                .frame(width: 28, height: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(SynaraColor.separator.opacity(0.4), lineWidth: 0.5)
                )
            Text(title)
                .font(SynaraTypography.fineMeta)
                .foregroundStyle(SynaraColor.secondaryText)
        }
    }

    private func schedulePersist(_ color: Color) {
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard Task.isCancelled == false else { return }
            commitBaseColor(color)
        }
    }

    private func commitBaseColor(_ color: Color) {
        guard let hex = color.synaraHexString() else { return }
        persistBaseColor(hex)
    }

    private func persistBaseColor(_ hex: String) {
        guard let normalized = SynaraThemeRamp.normalize(hex) else { return }
        environment.settings.setString(normalized, for: SynaraThemeRamp.storageKey)
        SynaraThemePaint.shared.reload()
        hasCustomBaseColor = true
        isBaseColorDirty = false
    }

    private func resetBaseColor() {
        persistTask?.cancel()
        environment.settings.setString(nil, for: SynaraThemeRamp.storageKey)
        SynaraThemePaint.shared.reload()
        hasCustomBaseColor = false
        isBaseColorDirty = false
        baseColor = Color(synaraHex: SynaraThemeRamp.defaultBaseHex)
    }
}

@MainActor
final class SessionCryptoStatusObserver: ObservableObject {
    @Published private(set) var status: SessionCryptoStatus = .unknown

    var showsVerifyThisDevice: Bool {
        SecuritySettingsVerificationPolicy.showsVerifyThisDevice(status)
    }

    var enablesVerifyThisDevice: Bool {
        SecuritySettingsVerificationPolicy.enablesVerifyThisDevice(status)
    }

    var verificationAvailabilityMessage: String {
        SecuritySettingsVerificationPolicy.availabilityMessage(status)
    }

    var verificationDetailMessage: String? {
        SecuritySettingsVerificationPolicy.detailMessage(status)
    }

    /// Mirror the shared store while the calling view is on screen. Every
    /// screen shares the store's one wakeup subscription and its reads.
    func start(store: SessionCryptoStore) async {
        // Device authority can change without any SAS flow in the inbox.
        // Subscribe before the initial read so an in-flight key query's update
        // is retained while that read is being projected.
        let updates = store.updates()
        status = store.status
        status = await store.refresh()
        for await update in updates {
            guard Task.isCancelled == false else { break }
            status = update
        }
    }

    func refresh(store: SessionCryptoStore) async {
        status = await store.refresh()
    }

    func apply(_ status: SessionCryptoStatus) {
        self.status = status
    }
}

/// The generated recovery key stays on this device's pasteboard only, and
/// only briefly: no Universal Clipboard hand-off, gone after two minutes.
enum RecoveryKeyPasteboard {
    static let lifetime: TimeInterval = 120

    static func copy(_ key: String, to pasteboard: UIPasteboard = .general) {
        pasteboard.setItems(
            [[UTType.plainText.identifier: key]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(lifetime),
            ]
        )
    }
}

/// Security → Set Up Recovery, in desktop's order: publish the account's
/// cross-signing identity (asking for the account password when the
/// homeserver wants it), then enrol secret storage and key backup with a
/// recovery passphrase and show the generated recovery key once.
///
/// Core refuses partial or existing prior state, so a repeated tap never
/// enrols twice; an already-enabled account reports `.finished` with no key.
@MainActor
final class RecoverySetupFlow: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working
        case passwordRequired
        case showingKey(String)
        case finished
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var errorMessage: String?
    /// Held only between the passphrase step and the password step.
    private var pendingPassphrase: String?

    var isWorking: Bool { phase == .working }

    func start(passphrase: String, confirmation: String, crypto: CryptoStatusServicing) async {
        guard phase == .idle else { return }
        guard passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            errorMessage = String(localized: "Choose a recovery passphrase.")
            return
        }
        guard passphrase == confirmation else {
            errorMessage = String(localized: "Recovery passphrases do not match.")
            return
        }
        errorMessage = nil
        phase = .working
        switch await crypto.startCrossSigningSetup() {
        case .ready:
            await enrol(passphrase: passphrase, crypto: crypto)
        case .passwordRequired, .passwordRejected:
            pendingPassphrase = passphrase
            phase = .passwordRequired
        case .failed(let message):
            fail(message)
        }
    }

    func authenticate(password: String, crypto: CryptoStatusServicing) async {
        guard phase == .passwordRequired, let passphrase = pendingPassphrase else { return }
        guard password.isEmpty == false else {
            errorMessage = String(localized: "Enter your account password.")
            return
        }
        errorMessage = nil
        phase = .working
        switch await crypto.authenticateCrossSigningSetup(password: password) {
        case .ready:
            await enrol(passphrase: passphrase, crypto: crypto)
        case .passwordRequired, .passwordRejected:
            phase = .passwordRequired
            errorMessage = RecoverySetupCopy.passwordRejected
        case .failed(let message):
            fail(message)
        }
    }

    /// Leave the password step; nothing is enrolled.
    func cancel() {
        guard phase == .passwordRequired else { return }
        pendingPassphrase = nil
        errorMessage = nil
        phase = .idle
    }

    /// The user copied or noted the key. It is dropped from memory.
    func acknowledgeKey() {
        guard case .showingKey = phase else { return }
        phase = .finished
    }

    private func enrol(passphrase: String, crypto: CryptoStatusServicing) async {
        pendingPassphrase = nil
        switch await crypto.enableRecovery(passphrase: passphrase) {
        case .enabled(let recoveryKey):
            phase = .showingKey(recoveryKey)
        case .alreadyEnabled:
            phase = .finished
        case .failed(let message):
            fail(message)
        }
    }

    private func fail(_ message: String) {
        pendingPassphrase = nil
        errorMessage = message
        phase = .idle
    }
}

/// Security & recovery, as on desktop: Verification, Recovery, then the
/// Danger zone. The implementation readouts (session storage, message
/// security) are on Advanced; Sync drafts is on Messages.
private struct SecuritySettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @StateObject private var sessionCrypto = SessionCryptoStatusObserver()
    @StateObject private var recoverySetup = RecoverySetupFlow()
    @State private var recoveryKey = ""
    @State private var cryptoActionMessage: String?
    @State private var isRunningCryptoAction = false
    @State private var showsIdentityReset = false
    @State private var excludeUnverifiedDevices = false
    @State private var didLoadEncryptionPolicy = false
    @State private var isUpdatingEncryptionPolicy = false
    @State private var encryptionPolicyError: String?

    /// Shown while the account has no recovery, and kept while a setup is in
    /// progress or its key is on screen, even after status refreshes.
    private var showsRecoverySetup: Bool {
        sessionCrypto.status.recoverySetupAvailable == true
            || (recoverySetup.phase != .idle && recoverySetup.phase != .finished)
    }

    var body: some View {
        Form {
            Section {
                SettingsInfoRow(
                    title: String(localized: "Device verification"),
                    value: sessionCrypto.status.verification.settingsDisplayName,
                    valueColor: sessionCrypto.status.verification.settingsValueColor,
                    valueIcon: sessionCrypto.status.verification == .verified
                        ? "checkmark.shield.fill"
                        : (sessionCrypto.status.verification == .unknown ? "shield" : "exclamationmark.triangle.fill")
                )
                .accessibilityIdentifier("SecurityDeviceVerificationRow")
                SettingsInfoRow(
                    title: String(localized: "Cross-signing"),
                    value: sessionCrypto.status.crossSigning.settingsDisplayName,
                    valueColor: sessionCrypto.status.crossSigning.settingsValueColor,
                    valueIcon: sessionCrypto.status.crossSigning == .ready
                        ? "checkmark.shield.fill"
                        : (sessionCrypto.status.crossSigning == .unknown ? "shield" : "exclamationmark.triangle.fill")
                )
                .accessibilityIdentifier("SecurityCrossSigningRow")

                if sessionCrypto.showsVerifyThisDevice {
                    Button {
                        runCryptoAction {
                            await environment.crypto.requestDeviceVerification()
                        }
                    } label: {
                        cryptoActionLabel(String(localized: "Verify this device"))
                    }
                    .disabled(isRunningCryptoAction || sessionCrypto.enablesVerifyThisDevice == false)
                    .accessibilityIdentifier("RequestDeviceVerificationButton")

                    if sessionCrypto.status.hasDevicesToVerifyAgainst == nil {
                        Button("Retry availability check") {
                            Task {
                                await sessionCrypto.refresh(store: environment.sessionCrypto)
                            }
                        }
                        .disabled(isRunningCryptoAction)
                        .accessibilityIdentifier("RetryVerificationAvailabilityButton")
                    }
                }

                Toggle("Exclude unverified devices", isOn: $excludeUnverifiedDevices)
                    .disabled(isUpdatingEncryptionPolicy)
                    .accessibilityIdentifier("SecurityExcludeUnverifiedDevicesToggle")
                    .onChange(of: excludeUnverifiedDevices) { value in
                        guard didLoadEncryptionPolicy else { return }
                        let previous = environment.settings.bool(
                            for: EncryptionPolicySettings.excludeUnverifiedDevicesKey
                        )
                        guard value != previous else { return }
                        environment.settings.set(
                            value,
                            for: EncryptionPolicySettings.excludeUnverifiedDevicesKey
                        )
                        isUpdatingEncryptionPolicy = true
                        encryptionPolicyError = nil
                        Task {
                            let ok = await environment.crypto.setExcludeUnverifiedDevices(value)
                            await MainActor.run {
                                if !ok {
                                    environment.settings.set(
                                        previous,
                                        for: EncryptionPolicySettings.excludeUnverifiedDevicesKey
                                    )
                                    didLoadEncryptionPolicy = false
                                    excludeUnverifiedDevices = previous
                                    DispatchQueue.main.async {
                                        didLoadEncryptionPolicy = true
                                    }
                                    encryptionPolicyError = String(
                                        localized: "Could not update encrypted room-key sharing right now. Please try again."
                                    )
                                }
                                isUpdatingEncryptionPolicy = false
                            }
                        }
                    }
            } header: {
                Text("Verification")
            } footer: {
                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    if let detail = sessionCrypto.verificationDetailMessage {
                        Text(detail)
                    }
                    if sessionCrypto.showsVerifyThisDevice {
                        Text(sessionCrypto.verificationAvailabilityMessage)
                    }
                    if let encryptionPolicyError {
                        Text(encryptionPolicyError)
                            .foregroundStyle(SynaraColor.criticalText)
                    } else {
                        Text("Only send new encrypted room keys to devices verified by their owner. Bots and accounts without cross-signing will not be able to read new encrypted messages while this is on.")
                    }
                }
            }

            Section("Recovery") {
                SettingsInfoRow(
                    title: String(localized: "Key recovery"),
                    value: sessionCrypto.status.recovery.settingsDisplayName,
                    valueColor: sessionCrypto.status.recovery.settingsValueColor
                )
                .accessibilityIdentifier("SecurityKeyRecoveryRow")
                SettingsInfoRow(
                    title: String(localized: "Key backup"),
                    value: sessionCrypto.status.backup.settingsDisplayName,
                    valueColor: sessionCrypto.status.backup.settingsValueColor
                )
                .accessibilityIdentifier("SecurityKeyBackupRow")
                SettingsInfoRow(
                    title: String(localized: "Decryption issues"),
                    value: sessionCrypto.status.decryptionIssuesLabel
                )
                .accessibilityIdentifier("SecurityDecryptionIssuesRow")
            }

            if showsRecoverySetup {
                RecoverySetupSection(flow: recoverySetup) {
                    sessionCrypto.apply(await environment.sessionCrypto.refresh())
                }
            } else {
                Section {
                    SynaraSecretField(
                        title: String(localized: "Recovery key"),
                        text: $recoveryKey,
                        contentType: .oneTimeCode,
                        fieldAccessibilityIdentifier: "RecoveryKeyField"
                    )
                    Button {
                        let key = recoveryKey
                        runCryptoAction {
                            await environment.crypto.recover(recoveryKey: key)
                        } onComplete: {
                            recoveryKey = ""
                        }
                    } label: {
                        cryptoActionLabel(String(localized: "Recover Keys"))
                    }
                    .disabled(isRunningCryptoAction || recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("RecoverKeysButton")
                } footer: {
                    Text("Recovery keys are used only for this request and are not stored by Synara.")
                }
            }

            if let cryptoActionMessage {
                Section {
                    Text(cryptoActionMessage)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityIdentifier("CryptoActionMessage")
                }
            }

            if sessionCrypto.status.crossSigning.offersIdentityReset {
                Section {
                    Button(IdentityResetCopy.title, role: .destructive) {
                        showsIdentityReset = true
                    }
                    .accessibilityIdentifier("ResetIdentityButton")
                } header: {
                    Text("Danger zone")
                } footer: {
                    Text(IdentityResetCopy.settingsDescription)
                }
            }
        }
        .sheet(isPresented: $showsIdentityReset, onDismiss: {
            Task { sessionCrypto.apply(await environment.sessionCrypto.refresh()) }
        }) {
            IdentityResetSheet()
                .environment(\.appEnvironment, environment)
        }
        .navigationTitle(SettingsPage.security.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.security.screenIdentifier)
        .task {
            excludeUnverifiedDevices = environment.settings.bool(
                for: EncryptionPolicySettings.excludeUnverifiedDevicesKey
            )
            DispatchQueue.main.async {
                didLoadEncryptionPolicy = true
            }
            await sessionCrypto.start(store: environment.sessionCrypto)
        }
    }

    @ViewBuilder
    private func cryptoActionLabel(_ title: String) -> some View {
        if isRunningCryptoAction {
            ProgressView()
        } else {
            Text(title)
        }
    }

    private func runCryptoAction(
        _ action: @escaping () async -> CryptoActionResult,
        onComplete: @escaping @MainActor () -> Void = {}
    ) {
        isRunningCryptoAction = true
        cryptoActionMessage = nil
        Task {
            let result = await action()
            let status = await environment.sessionCrypto.refresh()
            await MainActor.run {
                sessionCrypto.apply(status)
                cryptoActionMessage = result.message
                isRunningCryptoAction = false
                onComplete()
            }
        }
    }
}

/// Desktop's bootstrap steps and wording (Setup Device Verification, then
/// Set Up Recovery), on the existing Form controls. Security shows it while
/// the account has no recovery; Reset Identity shows it right after a reset.
struct RecoverySetupSection: View {
    @Environment(\.appEnvironment) private var environment
    @ObservedObject var flow: RecoverySetupFlow
    /// Re-read status after anything was set up.
    var onSetUp: () async -> Void = {}
    @State private var recoveryPassphrase = ""
    @State private var recoveryPassphraseConfirmation = ""
    @State private var accountPassword = ""
    @State private var copiedRecoveryKey = false
    @State private var isRecoveryKeyRevealed = false

    var body: some View {
        Section {
            switch flow.phase {
            case .idle, .working, .finished:
                SynaraSecretField(
                    title: String(localized: "Recovery Passphrase"),
                    text: $recoveryPassphrase,
                    contentType: .newPassword,
                    fieldAccessibilityIdentifier: "RecoveryPassphraseField"
                )
                SynaraSecretField(
                    title: String(localized: "Confirm Recovery Passphrase"),
                    text: $recoveryPassphraseConfirmation,
                    contentType: .newPassword,
                    fieldAccessibilityIdentifier: "RecoveryPassphraseConfirmField"
                )
                Button {
                    let passphrase = recoveryPassphrase
                    let confirmation = recoveryPassphraseConfirmation
                    Task {
                        await flow.start(
                            passphrase: passphrase,
                            confirmation: confirmation,
                            crypto: environment.crypto
                        )
                        await finishRecoverySetupStep()
                    }
                } label: {
                    recoverySetupLabel(String(localized: "Set Up Recovery"))
                }
                .disabled(flow.isWorking || recoveryPassphrase.isEmpty)
                .accessibilityIdentifier("SetUpRecoveryButton")
            case .passwordRequired:
                Text("Synara will create and securely store your cross-signing identity on this device. Enter your account password to continue.")
                    .font(SynaraTypography.supporting)
                SynaraSecretField(
                    title: String(localized: "Account Password"),
                    text: $accountPassword,
                    contentType: .password,
                    fieldAccessibilityIdentifier: "RecoveryAccountPasswordField"
                )
                Button {
                    let password = accountPassword
                    Task {
                        await flow.authenticate(password: password, crypto: environment.crypto)
                        accountPassword = ""
                        await finishRecoverySetupStep()
                    }
                } label: {
                    recoverySetupLabel(String(localized: "Authenticate"))
                }
                .disabled(accountPassword.isEmpty)
                .accessibilityIdentifier("RecoveryAuthenticateButton")
                Button("Cancel", role: .cancel) {
                    accountPassword = ""
                    flow.cancel()
                }
                .accessibilityIdentifier("RecoveryCancelButton")
            case .showingKey(let key):
                Text("Recovery is ready. Copy this key now. Synara does not save it.")
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.primaryText)
                    .accessibilityIdentifier("RecoveryKeyReadyText")
                Text(isRecoveryKeyRevealed ? key : "•••• •••• •••• •••• •••• •••• •••• ••••")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("GeneratedRecoveryKeyText")
                Button {
                    isRecoveryKeyRevealed.toggle()
                } label: {
                    Label(
                        isRecoveryKeyRevealed ? String(localized: "Hide key") : String(localized: "Reveal key"),
                        systemImage: isRecoveryKeyRevealed ? "eye.slash" : "eye"
                    )
                }
                .accessibilityIdentifier("RecoveryKeyRevealToggleButton")
                Button {
                    RecoveryKeyPasteboard.copy(key)
                    copiedRecoveryKey = true
                } label: {
                    Label(copiedRecoveryKey ? "Copied" : "Copy Recovery Key", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("CopyRecoveryKeyButton")
                Button("Done") {
                    copiedRecoveryKey = false
                    isRecoveryKeyRevealed = false
                    flow.acknowledgeKey()
                }
                .accessibilityIdentifier("RecoveryKeyDoneButton")
            }
            if let message = flow.errorMessage {
                Text(message)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("RecoverySetupErrorText")
            }
        } header: {
            Text("Set Up Recovery")
        } footer: {
            Text("Choose a recovery passphrase. Synara sets up device verification for this account, then protects it and your message keys with secret storage and key backup. The recovery key is shown once.")
        }
    }

    @ViewBuilder
    private func recoverySetupLabel(_ title: String) -> some View {
        if flow.isWorking {
            ProgressView()
        } else {
            Text(title)
        }
    }

    /// Clear typed secrets once a step leaves the form, and re-read status
    /// after anything was set up.
    @MainActor
    private func finishRecoverySetupStep() async {
        switch flow.phase {
        case .showingKey, .finished:
            recoveryPassphrase = ""
            recoveryPassphraseConfirmation = ""
            await onSetUp()
        case .idle, .working, .passwordRequired:
            break
        }
    }
}
extension SynaraCryptoCrossSigningStatus {
    /// Reset Identity is offered once the account has an identity.
    var offersIdentityReset: Bool {
        switch self {
        case .ready, .needsVerification, .needsRecovery:
            return true
        case .unknown, .notSetUp:
            return false
        }
    }
}

/// Reset Identity, in desktop's order: the warning, then the password or the
/// browser approval the homeserver asks for, then recovery setup.
///
/// Since matrix-sdk 0.21, backup and recovery are only deleted once
/// authentication succeeds (or immediately when no authentication is required),
/// so cancelling before confirming leaves identity, backup, and recovery intact.
@MainActor
final class IdentityResetFlow: ObservableObject {
    enum Phase: Equatable {
        case warning
        case passwordRequired
        case approvalRequired(URL)
        case complete
        /// A pending reset was cancelled after Start.
        case cancelled
    }

    @Published private(set) var phase: Phase = .warning
    @Published private(set) var isWorking = false
    @Published private(set) var errorMessage: String?
    /// A step failed after authentication may have committed in a way that
    /// could leave the account without key backup and recovery.
    @Published private(set) var recoveryMayBeOff = false

    /// A reset is waiting on the password or the approval.
    var isPending: Bool {
        switch phase {
        case .passwordRequired, .approvalRequired:
            return true
        case .warning, .complete, .cancelled:
            return false
        }
    }

    /// The sheet is done: closing it needs no cancel in Core.
    var isFinished: Bool {
        phase == .complete || phase == .cancelled
    }

    func start(crypto: CryptoStatusServicing) async {
        guard phase == .warning, isWorking == false else { return }
        await run(mayModifyRecovery: false) { await crypto.startIdentityReset() }
    }

    func authenticate(password: String, crypto: CryptoStatusServicing) async {
        guard phase == .passwordRequired, isWorking == false else { return }
        guard password.isEmpty == false else {
            errorMessage = String(localized: "Enter your account password.")
            return
        }
        await run(mayModifyRecovery: true) { await crypto.authenticateIdentityReset(password: password) }
    }

    func continueAfterApproval(crypto: CryptoStatusServicing) async {
        guard case .approvalRequired = phase, isWorking == false else { return }
        await run(mayModifyRecovery: true) { await crypto.continueIdentityReset() }
    }

    /// Cancel a pending reset in Core and say what that left behind. With
    /// nothing pending this only clears the step.
    func cancel(crypto: CryptoStatusServicing) async {
        errorMessage = nil
        guard isPending else {
            if phase != .cancelled { phase = .warning }
            return
        }
        await crypto.cancelIdentityReset()
        phase = .cancelled
    }

    private func run(mayModifyRecovery: Bool, _ step: () async -> IdentityResetResult) async {
        isWorking = true
        errorMessage = nil
        let result = await step()
        isWorking = false
        switch result {
        case .complete:
            phase = .complete
        case .passwordRequired:
            phase = .passwordRequired
        case .approvalRequired(let url):
            phase = .approvalRequired(url)
        case .passwordRejected:
            phase = .passwordRequired
            errorMessage = IdentityResetCopy.passwordRejected
        case .approvalPending:
            errorMessage = IdentityResetCopy.approvalPending
        case .failed(let message):
            errorMessage = message
            if mayModifyRecovery
                && message != IdentityResetCopy.authUnsupported
                && message != IdentityResetCopy.requiresSession
            {
                recoveryMayBeOff = true
            }
        }
    }
}

/// The Reset Identity steps as Form sections, shared by the Security sheet
/// and the "Verify this device" prompt.
struct IdentityResetSections: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.openURL) private var openURL
    @ObservedObject var flow: IdentityResetFlow
    @ObservedObject var recoverySetup: RecoverySetupFlow
    let onDone: () -> Void
    @State private var accountPassword = ""
    @State private var openedApprovalURL: URL?

    var body: some View {
        switch flow.phase {
        case .warning:
            Section {
                Text(IdentityResetCopy.warningIntro)
                ForEach(IdentityResetCopy.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(SynaraColor.primaryText)
                }
            }
            .accessibilityIdentifier("IdentityResetWarning")
            Section {
                Button(role: .destructive) {
                    Task { await flow.start(crypto: environment.crypto) }
                } label: {
                    workingLabel(IdentityResetCopy.title)
                }
                .disabled(flow.isWorking)
                .accessibilityIdentifier("ConfirmResetIdentityButton")
            }
        case .passwordRequired:
            Section {
                Text(IdentityResetCopy.password)
                    .font(SynaraTypography.supporting)
                SynaraSecretField(
                    title: String(localized: "Account Password"),
                    text: $accountPassword,
                    contentType: .password,
                    fieldAccessibilityIdentifier: "IdentityResetPasswordField"
                )
                Button(role: .destructive) {
                    let password = accountPassword
                    Task {
                        await flow.authenticate(password: password, crypto: environment.crypto)
                        accountPassword = ""
                    }
                } label: {
                    workingLabel(String(localized: "Authenticate"))
                }
                .disabled(flow.isWorking || accountPassword.isEmpty)
                .accessibilityIdentifier("IdentityResetAuthenticateButton")
            }
        case .approvalRequired(let url):
            Section {
                Text(IdentityResetCopy.approval)
                    .font(SynaraTypography.supporting)
                Button(IdentityResetCopy.openAccountPage) {
                    openURL(url)
                }
                .disabled(flow.isWorking)
                .accessibilityIdentifier("IdentityResetOpenAccountPageButton")
                Button {
                    Task { await flow.continueAfterApproval(crypto: environment.crypto) }
                } label: {
                    workingLabel(String(localized: "Continue"))
                }
                .disabled(flow.isWorking)
                .accessibilityIdentifier("IdentityResetContinueButton")
            }
            .onAppear {
                // Open the account page once; the button reopens it.
                guard openedApprovalURL != url else { return }
                openedApprovalURL = url
                openURL(url)
            }
        case .cancelled:
            Section {
                Text(IdentityResetCopy.cancelled)
                Button("Close", action: onDone)
                    .accessibilityIdentifier("IdentityResetCloseButton")
            }
        case .complete:
            if recoverySetup.phase == .finished {
                Section {
                    Text(IdentityResetCopy.configured)
                    Button("Done", action: onDone)
                        .accessibilityIdentifier("IdentityResetDoneButton")
                }
            } else {
                Section {
                    Text(IdentityResetCopy.recovery)
                        .font(SynaraTypography.supporting)
                }
                RecoverySetupSection(flow: recoverySetup) {
                    _ = await environment.sessionCrypto.refresh()
                }
            }
        }
        if let message = flow.errorMessage {
            Section {
                Text(message)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("IdentityResetErrorText")
                if flow.recoveryMayBeOff {
                    Text(IdentityResetCopy.recoveryMayBeOff)
                        .font(SynaraTypography.supporting)
                        .accessibilityIdentifier("IdentityResetRecoveryOffText")
                }
            }
        }
    }

    @ViewBuilder
    private func workingLabel(_ title: String) -> some View {
        if flow.isWorking {
            ProgressView()
        } else {
            Text(title)
        }
    }
}

/// Security → Reset Identity.
struct IdentityResetSheet: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @StateObject private var flow = IdentityResetFlow()
    @StateObject private var recoverySetup = RecoverySetupFlow()

    var body: some View {
        NavigationStack {
            Form {
                IdentityResetSections(flow: flow, recoverySetup: recoverySetup) {
                    dismiss()
                }
            }
            .navigationTitle(IdentityResetCopy.title)
            .synaraSettingsChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(flow.isFinished ? "Close" : "Cancel") {
                        Task {
                            // A pending reset stays open on its cancelled state.
                            let wasPending = flow.isPending
                            await flow.cancel(crypto: environment.crypto)
                            if wasPending == false { dismiss() }
                        }
                    }
                    .disabled(flow.isWorking)
                    .accessibilityIdentifier("IdentityResetCancelButton")
                }
            }
        }
        .interactiveDismissDisabled(flow.isPending || flow.isWorking)
        .accessibilityIdentifier("IdentityResetSheet")
    }
}

/// When the "Verify this device" prompt shows, and what follows it. "Verify
/// from Another Device" only records the choice and closes the sheet; the
/// request starts from the sheet's `onDismiss`, once it is gone, so the
/// verification sheet can present.
@MainActor
final class VerifyDevicePromptPresentation: ObservableObject {
    @Published var isPresented = false
    private var verifyAfterDismiss = false

    func showIfNeeded(crypto: CryptoStatusServicing) async {
        if await crypto.deviceVerificationPromptVisible() {
            isPresented = true
        }
    }

    func verifyWithAnotherDevice() {
        verifyAfterDismiss = true
        isPresented = false
    }

    /// The sheet is gone: hide it in Core for the session, then start the
    /// recorded verification request. Nil when none was asked for.
    func didDismiss(crypto: CryptoStatusServicing) async -> CryptoActionResult? {
        await crypto.dismissDeviceVerificationPrompt()
        guard verifyAfterDismiss else { return nil }
        verifyAfterDismiss = false
        return await crypto.requestDeviceVerification()
    }
}

/// "Verify this device", once after signing in on a new device of an account
/// that already has an identity. Core decides when; closing it in any way
/// dismisses it for the session, and Security keeps every entry.
struct VerifyThisDevicePromptSheet: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    /// Record the choice and close; verification starts once the sheet is gone.
    let onVerifyWithAnotherDevice: () -> Void
    @StateObject private var reset = IdentityResetFlow()
    @StateObject private var recoverySetup = RecoverySetupFlow()
    @State private var showsReset = false
    @State private var showsRecoveryKey = false
    @State private var recoveryKey = ""
    @State private var recoveryMessage: String?
    @State private var isRecovering = false

    var body: some View {
        NavigationStack {
            Form {
                if showsReset {
                    IdentityResetSections(flow: reset, recoverySetup: recoverySetup) {
                        dismiss()
                    }
                } else {
                    choices
                }
            }
            .navigationTitle(showsReset ? IdentityResetCopy.title : VerifyDevicePromptCopy.title)
            .synaraSettingsChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(closeTitle) {
                        Task {
                            let wasPending = reset.isPending
                            await reset.cancel(crypto: environment.crypto)
                            if wasPending == false { dismiss() }
                        }
                    }
                    .disabled(reset.isWorking || isRecovering)
                    .accessibilityIdentifier("VerifyDevicePromptLaterButton")
                }
            }
        }
        .interactiveDismissDisabled(reset.isPending || reset.isWorking)
        .accessibilityIdentifier("VerifyDevicePromptSheet")
    }

    private var closeTitle: String {
        if showsReset {
            return reset.isFinished ? String(localized: "Close") : String(localized: "Cancel")
        }
        return VerifyDevicePromptCopy.later
    }

    @ViewBuilder
    private var choices: some View {
        Section {
            Text(VerifyDevicePromptCopy.description)
        }
        Section {
            Button(VerifyDevicePromptCopy.verifyWithDevice) {
                onVerifyWithAnotherDevice()
            }
            .accessibilityIdentifier("VerifyDevicePromptVerifyButton")
            Button(VerifyDevicePromptCopy.recoveryKey) {
                showsRecoveryKey = true
            }
            .disabled(showsRecoveryKey)
            .accessibilityIdentifier("VerifyDevicePromptRecoveryKeyButton")
            if showsRecoveryKey {
                SynaraSecretField(
                    title: String(localized: "Recovery key"),
                    text: $recoveryKey,
                    contentType: .oneTimeCode,
                    fieldAccessibilityIdentifier: "VerifyDevicePromptRecoveryKeyField"
                )
                Button {
                    recover()
                } label: {
                    if isRecovering {
                        ProgressView()
                    } else {
                        Text("Recover Keys")
                    }
                }
                .disabled(isRecovering || recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("VerifyDevicePromptRecoverButton")
            }
        } footer: {
            if let recoveryMessage {
                Text(recoveryMessage)
            } else if showsRecoveryKey {
                Text("Recovery keys are used only for this request and are not stored by Synara.")
            }
        }
        Section {
            Button(IdentityResetCopy.title, role: .destructive) {
                showsReset = true
            }
            .accessibilityIdentifier("VerifyDevicePromptResetButton")
        } header: {
            Text(VerifyDevicePromptCopy.cantVerify)
                .textCase(nil)
        }
    }

    private func recover() {
        let key = recoveryKey
        isRecovering = true
        recoveryMessage = nil
        Task {
            let result = await environment.crypto.recover(recoveryKey: key)
            _ = await environment.sessionCrypto.refresh()
            isRecovering = false
            recoveryKey = ""
            recoveryMessage = result.message
        }
    }
}

/// Password / secret input with built-in show/hide eye toggle meeting ADR 0006
/// Pillar 5 & 44pt touch target requirements.
struct SynaraSecretField: View {
    let title: String
    @Binding var text: String
    var contentType: UITextContentType? = nil
    var fieldAccessibilityIdentifier: String? = nil
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Group {
                if isRevealed {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(contentType)
            .accessibilityIdentifier(fieldAccessibilityIdentifier ?? "")

            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .foregroundStyle(SynaraColor.secondaryText)
                    .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isRevealed ? String(localized: "Hide \(title)") : String(localized: "Show \(title)"))
        }
    }
}

/// Removable list item inside a SwiftUI Settings `Form`: keeps the value
/// selectable and exposes both an explicit borderless `Remove` button and
/// native trailing swipe-to-remove (see docs/settings-design-language.md).
struct SettingsRemovableRow: View {
    let title: String
    let accessibilityLabel: String
    var isMonospaced: Bool = false
    let action: () -> Void

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Text(title)
                .font(isMonospaced ? SynaraTypography.monoBody : SynaraTypography.body)
                .textSelection(.enabled)
            Spacer()
            Button("Remove", role: .destructive, action: action)
                .buttonStyle(.borderless)
                .frame(minHeight: SynaraHitTarget.minimum)
                .accessibilityLabel(accessibilityLabel)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", role: .destructive, action: action)
        }
    }
}

private struct SettingsInfoRow: View {
    let title: String
    let value: String
    var valueColor: Color = SynaraColor.primaryText
    var isMonospaced: Bool = false
    var valueIcon: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            Text(title)
                .font(.caption)
                .foregroundStyle(SynaraColor.secondaryText)
            HStack(spacing: SynaraSpacing.xSmall) {
                if let valueIcon {
                    Image(systemName: valueIcon)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(valueColor)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(isMonospaced ? SynaraTypography.monoBody : SynaraTypography.body)
                    .foregroundStyle(valueColor)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
        // Keep the human title and machine-readable state separate. Besides
        // producing a clearer VoiceOver announcement, exact value predicates
        // cannot confuse states such as "Unverified" with "Verified".
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

private struct SettingsSummaryRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var avatarInitial: String? = nil
    var avatarURL: URL? = nil
    var avatarSeed: String? = nil
    var verification: SynaraCryptoVerificationStatus = .unknown

    var body: some View {
        HStack(spacing: SynaraSpacing.medium) {
            if let avatarInitial {
                SynaraPersonGlyph(
                    initial: avatarInitial,
                    avatarURL: avatarURL,
                    size: SynaraAvatarSize.profileRow,
                    seed: avatarSeed ?? avatarInitial
                )
            } else {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(SynaraColor.accent)
                    .frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                HStack(spacing: SynaraSpacing.xSmall) {
                    Text(title)
                        .font(SynaraTypography.body.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if verification == .verified {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(SynaraColor.successText)
                            .accessibilityLabel("Verified session")
                    } else if verification == .unverified {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(SynaraColor.warningText)
                            .accessibilityLabel("Session needs verification")
                    }
                }
                Text(subtitle)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, SynaraSpacing.xSmall)
    }
}

private struct SettingsNavigationRow: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(SynaraTypography.body)
    }
}

/// A row that pushes a Settings page by value: it opens on the phone stack,
/// selects in the iPad sidebar, and pushes inside the iPad detail column.
private struct SettingsPageLink: View {
    let page: SettingsPage

    var body: some View {
        NavigationLink(value: page) {
            SettingsNavigationRow(title: page.title, systemImage: page.systemImage)
        }
        .accessibilityIdentifier(page.linkIdentifier)
    }
}

extension SynaraCryptoVerificationStatus {
    var settingsDisplayName: String {
        switch self {
        case .verified:
            return String(localized: "Verified")
        case .unverified:
            return String(localized: "Unverified")
        case .unknown:
            return String(localized: "Unknown")
        }
    }

    var settingsValueColor: Color {
        switch self {
        case .verified:
            return SynaraColor.successText
        case .unverified:
            return SynaraColor.warningText
        case .unknown:
            return SynaraColor.primaryText
        }
    }
}

private extension SynaraCryptoRecoveryStatus {
    var settingsDisplayName: String {
        switch self {
        case .enabled:
            return String(localized: "Enabled")
        case .disabled:
            return String(localized: "Disabled")
        case .incomplete:
            return String(localized: "Needs Recovery")
        case .unknown:
            return String(localized: "Unknown")
        }
    }

    var settingsValueColor: Color {
        switch self {
        case .enabled:
            return SynaraColor.successText
        case .incomplete:
            return SynaraColor.warningText
        case .disabled, .unknown:
            return SynaraColor.primaryText
        }
    }
}

extension SynaraCryptoCrossSigningStatus {
    var settingsDisplayName: String {
        switch self {
        case .ready:
            return String(localized: "Ready")
        case .notSetUp:
            return String(localized: "Not Set Up")
        case .needsVerification:
            return String(localized: "Needs Verification")
        case .needsRecovery:
            return String(localized: "Needs Recovery")
        case .unknown:
            return String(localized: "Unknown")
        }
    }

    var settingsValueColor: Color {
        switch self {
        case .ready:
            return SynaraColor.successText
        case .needsVerification, .needsRecovery:
            return SynaraColor.warningText
        case .notSetUp, .unknown:
            return SynaraColor.primaryText
        }
    }
}

private extension SynaraCryptoBackupStatus {
    var settingsDisplayName: String {
        switch self {
        case .enabled:
            return String(localized: "Enabled")
        case .unavailable:
            return String(localized: "Unavailable")
        case .syncing:
            return String(localized: "Syncing")
        case .unknown:
            return String(localized: "Unknown")
        }
    }

    var settingsValueColor: Color {
        switch self {
        case .enabled:
            return SynaraColor.successText
        case .unavailable:
            return SynaraColor.warningText
        case .syncing, .unknown:
            return SynaraColor.primaryText
        }
    }
}

/// About: the build, then What's new, Licenses, Privacy policy and Support,
/// which were rows of the Settings list. Each pushes by value, so it opens
/// on the phone stack and in the iPad detail column.
private struct AboutSettingsView: View {
    var body: some View {
        List {
            Section {
                SynaraProductHeader(
                    title: "Synara",
                    subtitle: String(localized: "A Matrix client for iOS, macOS, Windows, and Linux."),
                    markSize: SynaraBrandMark.secondaryHeroSize
                )
                .accessibilityIdentifier("AboutSummary")
            }
            .listRowBackground(Color.clear)

            Section("Build") {
                SettingsInfoRow(title: String(localized: "Version"), value: AppBuildInfo.version)
                    .accessibilityIdentifier("AboutVersionRow")
                SettingsInfoRow(title: String(localized: "Build"), value: AppBuildInfo.build)
                    .accessibilityIdentifier("AboutBuildRow")
                SettingsInfoRow(title: String(localized: "Bundle"), value: AppBuildInfo.bundleIdentifier)
                    .accessibilityIdentifier("AboutBundleRow")
            }

            Section("Links") {
                // The notes the card shows after an update, at any time.
                if WhatsNewPresentation.shared.currentNotes != nil {
                    SettingsPageLink(page: .whatsNew)
                }
                SettingsPageLink(page: .licenses)
                SettingsPageLink(page: .privacyPolicy)
                SettingsPageLink(page: .support)
            }
        }
        .navigationTitle(SettingsPage.about.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.about.screenIdentifier)
    }
}

/// Settings › About › What's New: the running version's notes, as in the
/// card shown once after an update.
private struct WhatsNewSettingsView: View {
    var notes: WhatsNewNotes? = WhatsNewPresentation.shared.currentNotes

    var body: some View {
        List {
            if let notes {
                Section(WhatsNewCopy.title(version: notes.version)) {
                    WhatsNewNotesContent(notes: notes)
                        .padding(.vertical, SynaraSpacing.xSmall)
                }
            }

            Section {
                Link(destination: notes?.releaseURL ?? WhatsNewNotes.releasesURL) {
                    SettingsNavigationRow(title: String(localized: "Full Release Notes"), systemImage: "safari")
                }
                .accessibilityIdentifier("WhatsNewSettingsReleaseNotesLink")
            }
        }
        .navigationTitle(String(localized: "What's New"))
        .synaraSettingsChrome()
        .accessibilityIdentifier("WhatsNewSettingsScreen")
    }
}

private struct LicensesSettingsView: View {
    var body: some View {
        List {
            Section("App") {
                LicenseRow(
                    name: "Synara",
                    license: "AGPL-3.0-only"
                )
            }

            Section("Dependencies") {
                LicenseRow(
                    name: "Matrix Rust SDK Swift",
                    license: "Apache-2.0"
                )
                LicenseRow(
                    name: "Apple SwiftUI and iOS SDK",
                    license: String(localized: "Apple platform SDK")
                )
            }
        }
        .navigationTitle(SettingsPage.licenses.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.licenses.screenIdentifier)
    }
}

private struct LicenseRow: View {
    let name: String
    let license: String

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            Text(name)
                .font(SynaraTypography.body)
            Text(license)
                .font(.caption.weight(.semibold))
                .foregroundStyle(SynaraColor.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PrivacyPolicySettingsView: View {
    var body: some View {
        List {
            Section("Privacy policy") {
                Link(SettingsLink.privacy.displayTitle, destination: SettingsLink.privacy.url)
                    .accessibilityIdentifier("PrivacyPolicyExternalLink")
            }

            Section("Current data inventory") {
                DataInventoryRow(
                    title: String(localized: "Account"),
                    detail: String(localized: "Matrix user ID, device ID, homeserver, and access tokens are stored locally for session restore.")
                )
                DataInventoryRow(
                    title: String(localized: "Messages and Rooms"),
                    detail: String(localized: "Room metadata, timeline content, media, and account data come from the selected Matrix homeserver.")
                )
                DataInventoryRow(
                    title: String(localized: "Notifications"),
                    detail: String(localized: "APNs device tokens and Matrix pusher registration are used only when notifications are enabled.")
                )
                DataInventoryRow(
                    title: String(localized: "Voice assistant & media"),
                    detail: String(localized: "Optional Voice assistant providers, GIF search, link previews, and third-party embeds are contacted only when configured or enabled.")
                )
                DataInventoryRow(
                    title: String(localized: "Diagnostics"),
                    detail: String(localized: "No analytics or crash SDK is enabled. Logs are local and redacted.")
                )
            }
        }
        .navigationTitle(SettingsPage.privacyPolicy.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.privacyPolicy.screenIdentifier)
    }
}

private struct SupportSettingsView: View {
    var body: some View {
        List {
            Section("Support") {
                Link(SettingsLink.support.displayTitle, destination: SettingsLink.support.url)
                    .accessibilityIdentifier("SupportExternalLink")
                Text("Include app version, build number, iOS version, homeserver domain, and a short description. Do not send passwords, access tokens, recovery keys, or private room content.")
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
            }

            Section("Diagnostics") {
                SettingsInfoRow(title: String(localized: "Version"), value: AppBuildInfo.version)
                SettingsInfoRow(title: String(localized: "Build"), value: AppBuildInfo.build)
                SettingsInfoRow(title: String(localized: "Bundle"), value: AppBuildInfo.bundleIdentifier)
                NavigationLink(value: SettingsPage.diagnostics) {
                    SettingsNavigationRow(title: String(localized: "Push delivery"), systemImage: "bell.badge")
                }
                .accessibilityIdentifier("SupportNotificationDiagnosticsLink")
            }
        }
        .navigationTitle(SettingsPage.support.title)
        .synaraSettingsChrome()
        .accessibilityIdentifier(SettingsPage.support.screenIdentifier)
    }
}

private struct DataInventoryRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            Text(title)
                .font(SynaraTypography.body)
            Text(detail)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

private enum SettingsLink {
    case privacy
    case support

    var displayTitle: String {
        switch self {
        case .privacy:
            return "https://synara.app/privacy"
        case .support:
            return "support@whylandcreative.com"
        }
    }

    var url: URL {
        switch self {
        case .privacy:
            return URL(string: "https://synara.app/privacy")!
        case .support:
            return URL(string: "mailto:support@whylandcreative.com")!
        }
    }
}

private enum AppBuildInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "Unknown")
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? String(localized: "Unknown")
    }

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? String(localized: "Unknown")
    }
}

private enum SettingsState {
    case idle
    case loading
    case failed(String)

    var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }
}

extension Notification.Name {
    static let synaraOwnProfileDidUpdate = Notification.Name("synara.ownProfileDidUpdate")
}

/// Selects Core's optional values only as a matching account-display factor.
/// Swift session state remains authoritative for all lifecycle and security use.
enum SettingsAccountIdentitySelection {
    static func avatarURL(from raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.isEmpty == false else {
            return nil
        }
        return URL(string: trimmed)
    }

    static func matchingCoreIdentity(
        _ candidate: CoreSessionIdentity?,
        for session: AuthenticatedSession
    ) -> CoreSessionIdentity? {
        guard let candidate,
              candidate.userID == session.userID,
              candidate.deviceID == session.deviceID,
              candidate.homeserverURL == session.homeserverURL.absoluteString
        else {
            return nil
        }
        return candidate
    }

    static func homeserverDisplayValue(for identity: CoreSessionIdentity?, fallback: URL) -> String {
        guard let identity, let homeserverURL = URL(string: identity.homeserverURL) else {
            return fallback.host ?? fallback.absoluteString
        }
        return homeserverURL.host ?? homeserverURL.absoluteString
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            SettingsView()
        }
        .environment(\.appEnvironment, AppEnvironment.mock())
    }
}

/// Why drafts aren't syncing on this device; without the key, sync is off silently.
enum DraftSyncKeyHint {
    static func text(for state: DraftSyncKeyState?) -> String? {
        switch state {
        case .needsRecovery:
            return String(localized: "Not syncing yet: this device is not verified. Verify it with another device or your recovery key in Settings › Security & recovery.")
        case .requesting:
            return String(localized: "Setting up: asking your other verified devices for the drafts key. If none of them has it, this device creates it in a few seconds.")
        case .ready, .disabled, .none:
            return nil
        }
    }
}
