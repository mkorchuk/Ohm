import OhmKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeController.self) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var showingSetup = false
    @State private var showingAccount = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Tuya account") {
                    Button(action: openAccount) {
                        HStack {
                            statusLabel
                            Spacer()
                            if let regionName {
                                Text(regionName).foregroundStyle(.secondary)
                            }
                            Image(systemName: model.isConfigured ? "lock.fill" : "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Section("Appearance") {
                    Picker("Appearance", selection: Binding(
                        get: { theme.appearance },
                        set: { theme.switchTo($0, from: nil, reduceMotion: reduceMotion) }
                    )) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(isPresented: $showingSetup) { TuyaSetupView() }
            .navigationDestination(isPresented: $showingAccount) { TuyaAccountView() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var statusLabel: some View {
        switch model.credentialSource {
        case .keychain:
            Label("Connected", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .devFile:
            Label("Connected (Debug file)", systemImage: "hammer.fill").foregroundStyle(.orange)
        case .none:
            Label("Set up Tuya", systemImage: "key.horizontal.fill").foregroundStyle(.tint)
        }
    }

    private var regionName: String? {
        guard let url = model.credentials?.baseURL else { return nil }
        return TuyaRegion.allCases.first { $0.baseURL == url }?.displayName ?? url.host()
    }

    /// Setup needs no unlock (there's nothing to see yet); the account page does, every time.
    private func openAccount() {
        guard model.isConfigured else {
            showingSetup = true
            return
        }
        Task {
            if await OwnerAuthentication.unlock(reason: "Show your Tuya account keys") {
                showingAccount = true
            }
        }
    }
}
