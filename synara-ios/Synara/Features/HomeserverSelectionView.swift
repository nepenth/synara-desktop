import SwiftUI

struct HomeserverSelectionView: View {
    @Environment(\.appEnvironment) private var environment
    @ObservedObject private var liveVoice = LiveVoiceService.shared
    @State private var address: String = ""
    @State private var state: HomeserverSelectionState = .idle
    @State private var settingsVersion = 0

    private var canStartGeneralVoice: Bool {
        _ = settingsVersion
        return LiveVoiceSettings.isConfigured(in: environment.settings) || liveVoice.isStandaloneSession
    }

    var body: some View {
        Form {
            if environment.session.sessionExpiredNotice {
                Section {
                    Text("Your session expired. Sign in again to reconnect.")
                        .accessibilityIdentifier("SessionExpiredNotice")
                }
            }

            Section {
                SynaraProductHeader(
                    title: "Synara",
                    subtitle: String(localized: "Matrix chat with agent approvals.")
                )
                .accessibilityIdentifier("HomeserverProductHeader")
            }
            .listRowBackground(Color.clear)

            Section {
                TextField("matrix.org", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .onSubmit {
                        guard state.isLoading == false else { return }
                        validateAndContinue()
                    }
                    .accessibilityIdentifier("HomeserverAddressField")

                Button {
                    validateAndContinue()
                } label: {
                    if state.isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Continue")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(state.isLoading)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("HomeserverContinueButton")
            } header: {
                Text("Homeserver")
            } footer: {
                Text("Use the server that hosts your Matrix account.")
            }

            if environment.homeserverDiscovery.suggestions.isEmpty == false {
                Section("Suggested") {
                    ForEach(environment.homeserverDiscovery.suggestions) { suggestion in
                        Button {
                            address = suggestion.address
                            validateAndContinue(suggestion.address)
                        } label: {
                            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                                Text(suggestion.name)
                                    .font(SynaraTypography.body)
                                Text(suggestion.address)
                                    .font(SynaraTypography.supporting)
                                    .foregroundStyle(SynaraColor.secondaryText)
                            }
                        }
                        .accessibilityIdentifier("HomeserverSuggestion-\(suggestion.address)")
                    }
                }
            }

            if case .failed(let message) = state {
                Section {
                    HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.xSmall) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.criticalText)
                            .accessibilityHidden(true)
                        Text(message)
                            .foregroundStyle(SynaraColor.criticalText)
                            .accessibilityIdentifier("HomeserverErrorText")
                    }
                }
            }
        }
        .frame(maxWidth: SynaraMetrics.readableSettingsWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle("Choose server")
        .toolbar {
            if canStartGeneralVoice {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        SynaraHaptics.trigger(.lightImpact)
                        environment.router.present(.generalVoice)
                    } label: {
                        Label("Live Voice", systemImage: "waveform")
                    }
                    .accessibilityLabel("Start Live Voice")
                    .accessibilityIdentifier("SignedOutGeneralVoiceButton")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsVersion &+= 1
        }
        .accessibilityIdentifier("HomeserverSelectionScreen")
    }

    private func validateAndContinue(_ submittedAddress: String? = nil) {
        state = .loading
        let submittedAddress = submittedAddress ?? address

        Task {
            do {
                let result = try await environment.homeserverDiscovery.discover(rawAddress: submittedAddress)
                await MainActor.run {
                    state = .ready(result)
                    environment.logger.info("Homeserver discovery succeeded", category: .auth)
                    environment.router.route(
                        to: .login(
                            homeserverURL: result.homeserverBaseURL.absoluteString,
                            requestedAddress: result.requestedURL.absoluteString,
                            supportsOAuth: result.supportsOAuthLogin,
                            supportsPassword: result.supportsPasswordLogin
                        )
                    )
                }
            } catch let error as HomeserverDiscoveryError {
                await MainActor.run {
                    state = .failed(error.localizedDescription)
                    environment.logger.error("Homeserver discovery failed: \(error.localizedDescription)", category: .auth)
                }
            } catch {
                await MainActor.run {
                    state = .failed(HomeserverDiscoveryError.discoveryFailed.localizedDescription)
                    environment.logger.error("Homeserver discovery failed", category: .auth)
                }
            }
        }
    }
}

private enum HomeserverSelectionState {
    case idle
    case loading
    case ready(HomeserverDiscoveryResult)
    case failed(String)

    var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }
}

struct HomeserverSelectionView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            HomeserverSelectionView()
        }
        .environment(\.appEnvironment, AppEnvironment.mock())
    }
}
