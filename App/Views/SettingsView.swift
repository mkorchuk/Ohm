import OhmKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeController.self) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var accessID = ""
    @State private var accessSecret = ""
    @State private var region: TuyaRegion = .centralEurope
    @State private var testResult: String?
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    statusRow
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

                Section {
                    TextField("Access ID", text: $accessID)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Access Secret", text: $accessSecret)
                    Picker("Data center", selection: $region) {
                        ForEach(TuyaRegion.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Button("Save to Keychain") { save() }
                        .disabled(accessID.isEmpty || accessSecret.isEmpty)
                } header: {
                    Text("Tuya Cloud project")
                } footer: {
                    Text("From platform.tuya.com → Cloud → your project → Overview. Stored in the Keychain.")
                }

                if model.isConfigured {
                    Section {
                        Button("Test Connection") { Task { await test() } }
                        if let testResult { Text(testResult).font(.footnote) }
                        if model.credentialSource == .keychain {
                            Button("Forget Credentials", role: .destructive) { model.forgetCredentials() }
                        }
                    }
                }

                if let saveError {
                    Text(saveError).foregroundStyle(.orange)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: prefillRegion)
        }
    }

    @ViewBuilder private var statusRow: some View {
        switch model.credentialSource {
        case .keychain:
            Label("Connected (Keychain)", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .devFile:
            Label("Connected (Secrets.local.json, Debug build)", systemImage: "hammer.fill").foregroundStyle(.orange)
        case .none:
            Label("Not connected", systemImage: "xmark.octagon.fill").foregroundStyle(.secondary)
        }
    }

    private func prefillRegion() {
        if let url = model.credentials?.baseURL,
           let match = TuyaRegion.allCases.first(where: { $0.baseURL == url }) {
            region = match
        }
    }

    private func save() {
        do {
            try model.saveCredentials(TuyaCredentials(accessID: accessID, accessSecret: accessSecret, region: region))
            accessSecret = ""
            saveError = nil
        } catch {
            saveError = "Couldn't save to the Keychain."
        }
    }

    private func test() async {
        testResult = "Testing…"
        do {
            let devices = try await model.client?.linkedDevices() ?? []
            testResult = "✓ Connected. \(devices.count) device(s) in your Smart Life account."
        } catch {
            testResult = "✗ " + PlugModel.describe(error)
        }
    }
}
