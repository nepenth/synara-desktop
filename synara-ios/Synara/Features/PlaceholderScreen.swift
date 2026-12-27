import SwiftUI

struct PlaceholderScreen: View {
    let title: String
    let systemImage: String
    /// Stable, non-localized prefix for the screen's accessibility identifier.
    let identifier: String
    @Environment(\.appEnvironment) private var environment

    var body: some View {
        HeldConnectionEmptyState(
            title: title,
            systemImage: systemImage,
            store: environment.connectionStatus
        )
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SynaraToolbarIconButton(systemImage: "person.crop.circle", accessibilityLabel: String(localized: "Accounts")) {
                    environment.router.present(.accountSwitcher)
                }
            }
        }
        .accessibilityIdentifier("\(identifier)Screen")
    }
}

struct RoutePlaceholderView: View {
    let route: AppRoute
    @Environment(\.synaraCanvasLayout) private var canvasLayout

    var body: some View {
        switch route {
        case .login(let homeserverURL, let requestedAddress, let supportsOAuth, let supportsPassword):
            LoginView(
                homeserverURLString: homeserverURL,
                requestedAddress: requestedAddress,
                supportsOAuth: supportsOAuth,
                supportsPassword: supportsPassword
            )
        case .room(let id, let eventID, let title):
            RoomTimelineView(
                roomID: id,
                roomTitle: title,
                focusedEventID: eventID
            )
            .id("\(id)-\(eventID ?? "")")
            .synaraInteractiveSwipeBack()
            .environment(\.synaraAllowsConversationSwipeBack, canvasLayout == .stacked)
        case .thread(let roomID, let rootEventID, let roomTitle, let rootTitle, let focusedEventID):
            ThreadTimelineView(
                roomID: roomID,
                rootEventID: rootEventID,
                roomTitle: roomTitle,
                rootTitle: rootTitle,
                focusedEventID: focusedEventID
            )
            .synaraInteractiveSwipeBack()
            .environment(\.synaraAllowsConversationSwipeBack, true)
        case .settings:
            EmptyView()
        case .activity:
            PlaceholderScreen(title: String(localized: "Activity"), systemImage: "bell", identifier: "Activity")
        case .later:
            LaterListView()
        }
    }
}

struct SheetPlaceholderView: View {
    let destination: SheetDestination

    var body: some View {
        switch destination {
        case .accountSwitcher:
            AccountMenuSheet()
        case .generalVoice:
            GeneralLiveVoiceSheet()
        }
    }
}

private struct AccountMenuSheet: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @StateObject private var logoutConfirmation = SignOutConfirmationModel()
    @State private var isLoggingOut = false
    @State private var logoutError: String?
    @State private var displayName: String?
    @State private var verification: SynaraCryptoVerificationStatus = .unknown

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    switch environment.session.currentState {
                    case .signedIn(let session):
                        let fallbackName = session.userID
                            .dropFirst(session.userID.hasPrefix("@") ? 1 : 0)
                            .split(separator: ":")
                            .first
                            .map(String.init) ?? session.userID
                        let shownName = displayName ?? fallbackName
                        HStack(spacing: SynaraSpacing.medium) {
                            ZStack {
                                Circle()
                                    .fill(SynaraColor.accentFill.opacity(0.16))
                                Text(SynaraRoomGlyph.initial(for: shownName, fallbackID: session.userID))
                                    .font(SynaraTypography.emphasis)
                                    .foregroundStyle(SynaraColor.accentText)
                            }
                            .frame(width: 40, height: 40)
                            .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                                HStack(spacing: SynaraSpacing.xSmall) {
                                    Text(shownName)
                                        .font(SynaraTypography.body.weight(.semibold))
                                        .lineLimit(1)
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
                                Text(session.userID)
                                    .font(SynaraTypography.supporting)
                                    .foregroundStyle(SynaraColor.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        .accessibilityIdentifier("AccountMenuUserRow")
                        AccountMenuInfoRow(
                            title: String(localized: "Homeserver"),
                            value: session.homeserverURL.host ?? session.homeserverURL.absoluteString
                        )
                            .accessibilityIdentifier("AccountMenuHomeserverRow")
                        AccountMenuInfoRow(title: String(localized: "Device"), value: session.deviceID)
                            .accessibilityIdentifier("AccountMenuDeviceRow")
                    case .signedOut:
                        Text("Not signed in")
                            .foregroundStyle(SynaraColor.secondaryText)
                            .accessibilityIdentifier("AccountMenuSignedOutText")
                    }
                }

                Section {
                    Button {
                        dismiss()
                        environment.router.route(to: .settings)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("AccountMenuSettingsButton")

                    Button(role: .destructive) {
                        logoutConfirmation.request(using: environment.sessionCrypto)
                    } label: {
                        if isLoggingOut {
                            ProgressView()
                        } else {
                            Label("Log Out", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    }
                    .disabled(isLoggingOut)
                    .accessibilityIdentifier("AccountMenuLogoutButton")
                }

                if let logoutError {
                    Section {
                        SynaraInlineMessage(tone: .critical, message: logoutError)
                            .accessibilityIdentifier("AccountMenuLogoutErrorText")
                    }
                }
            }
            .navigationTitle("Account")
            .accessibilityIdentifier("AccountMenuSheet")
            .task {
                if case .signedIn = environment.session.currentState {
                    async let profile = environment.matrix.ownProfile()
                    async let crypto = environment.sessionCrypto.refresh()
                    let resolvedProfile = await profile
                    let resolvedCrypto = await crypto
                    await MainActor.run {
                        let trimmed = resolvedProfile?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                        displayName = (trimmed?.isEmpty == false) ? trimmed : nil
                        verification = resolvedCrypto.verification
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            // Same confirmation as Settings, last-device warning included.
            .signOutConfirmation(logoutConfirmation, confirmIdentifier: "AccountMenuConfirmLogoutButton") {
                logout($0)
            }
        }
    }

    private func logout(_ confirmation: ConfirmedSignOut) {
        isLoggingOut = true
        logoutError = nil

        Task {
            do {
                try await environment.wipe.logoutAndWipe(confirmation)
                await MainActor.run {
                    isLoggingOut = false
                    environment.logger.info("Local logout completed from account menu", category: .auth)
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isLoggingOut = false
                    logoutError = LocalWipeError.displayMessage(for: error)
                    environment.logger.error("Local logout failed from account menu", category: .auth)
                }
            }
        }
    }
}

private struct AccountMenuInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            Text(title)
                .font(.caption)
                .foregroundStyle(SynaraColor.secondaryText)
            Text(value)
                .font(SynaraTypography.monoBody)
                .foregroundStyle(SynaraColor.primaryText)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
    }
}

struct PlaceholderScreen_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            PlaceholderScreen(title: "Rooms", systemImage: "bubble.left.and.bubble.right", identifier: "Rooms")
        }
        .environment(\.appEnvironment, AppEnvironment.mock())
    }
}
