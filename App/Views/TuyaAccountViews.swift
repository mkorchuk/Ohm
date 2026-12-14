import LocalAuthentication
import OhmKit
import SwiftUI

// The Tuya Access ID and Secret are entered once, in `TuyaSetupView`. After that, Settings shows
// only the connection status; the keys live behind `TuyaAccountView`, which opens after Face ID,
// Touch ID or the device passcode.

/// Access ID, Secret and data center. "Connect" checks them against Tuya first, so keys that
/// don't work never reach the Keychain. Meant to sit inside a `Form`.
struct TuyaCredentialsForm: View {
    @Environment(AppModel.self) private var model
    let onConnected: () -> Void

    @State private var accessID = ""
    @State private var accessSecret = ""
    @State private var region: TuyaRegion
    @State private var isConnecting = false
    @State private var error: String?

    init(region: TuyaRegion = .centralEurope, onConnected: @escaping () -> Void) {
        _region = State(initialValue: region)
        self.onConnected = onConnected
    }

    var body: some View {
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
        } header: {
            Text("Tuya Cloud project")
        } footer: {
            Text("From platform.tuya.com → Cloud → your project → Overview. The data center must match your Smart Life account. Stored in the Keychain.")
        }

        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Text("Connect")
                    if isConnecting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(trimmedID.isEmpty || trimmedSecret.isEmpty || isConnecting)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var trimmedID: String { accessID.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedSecret: String { accessSecret.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func connect() async {
        let credentials = TuyaCredentials(accessID: trimmedID, accessSecret: trimmedSecret, region: region)
        isConnecting = true
        error = nil
        defer { isConnecting = false }
        do {
            _ = try await TuyaClient(credentials: credentials).linkedDevices()
        } catch {
            self.error = PlugModel.describe(error)
            return
        }
        do {
            try model.saveCredentials(credentials)
        } catch {
            self.error = "Connected, but couldn't save to the Keychain."
            return
        }
        accessSecret = ""
        onConnected()
    }
}

/// First-time setup: shown from the home screen (and from Settings) while Ohm has no credentials.
struct TuyaSetupView: View {
    @Environment(\.dismiss) private var dismiss
    /// True when presented as a sheet; a pushed page has a back button instead.
    var showsCancel = false

    var body: some View {
        Form {
            Section {
                Text("Ohm talks to your devices through your own Tuya Cloud project, linked to your Smart Life account. Enter its keys once; you won't see them in Settings again without Face ID or your passcode.")
                    .font(.callout)
            }
            TuyaCredentialsForm { dismiss() }
        }
        .navigationTitle("Connect Tuya")
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// The locked page behind Settings → Tuya account: test, replace or forget the keys.
struct TuyaAccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var testResult: String?
    @State private var confirmingForget = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Data center", value: regionName)
                LabeledContent("Access ID", value: maskedID)
                    .monospacedDigit()
            } footer: {
                if model.credentialSource == .devFile {
                    Text("Using Secrets.local.json (Debug build). Keys saved here take its place.")
                }
            }

            Section {
                Button("Test Connection") { Task { await test() } }
                if let testResult { Text(testResult).font(.footnote) }
            }

            Section {
                NavigationLink("Replace Keys") { ReplaceKeysView(region: region ?? .centralEurope) }
            }

            if model.credentialSource == .keychain {
                Section {
                    Button("Forget Credentials", role: .destructive) { confirmingForget = true }
                }
            }
        }
        .navigationTitle("Tuya account")
        .confirmationDialog("Forget the Tuya keys?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Forget Credentials", role: .destructive) { model.forgetCredentials() }
        } message: {
            Text("Ohm disconnects from your devices until you set it up again. If your Keychain syncs through iCloud, your other devices lose the keys too.")
        }
        .onChange(of: model.isConfigured) { _, configured in
            if !configured { dismiss() }
        }
    }

    private var region: TuyaRegion? {
        TuyaRegion.allCases.first { $0.baseURL == model.credentials?.baseURL }
    }

    private var regionName: String {
        region?.displayName ?? model.credentials?.baseURL.host() ?? "—"
    }

    private var maskedID: String {
        guard let id = model.credentials?.accessID, !id.isEmpty else { return "—" }
        return "••••" + id.suffix(4)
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

private struct ReplaceKeysView: View {
    @Environment(\.dismiss) private var dismiss
    let region: TuyaRegion

    var body: some View {
        Form {
            TuyaCredentialsForm(region: region) { dismiss() }
        }
        .navigationTitle("Replace Keys")
    }
}

/// Face ID, Touch ID or the device passcode (on the Mac, Touch ID or the login password).
enum OwnerAuthentication {
    /// True once the owner has proved who they are. A device with no passcode at all
    /// (such as a fresh simulator) has nothing stronger to check, so it's let through.
    static func unlock(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.domain == LAErrorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
