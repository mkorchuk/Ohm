import OhmKit
import SwiftUI

// Home Assistant's address and access token are entered once, in `HomeAssistantSetupView`. After
// that, Settings shows only the connection status; the rest lives behind `HomeAssistantAccountView`,
// which opens after Face ID, Touch ID or the device passcode.

/// Address and token. "Connect" tries them first, so ones that don't work never reach the
/// Keychain. Meant to sit inside a `Form`.
struct HomeAssistantForm: View {
    @Environment(AppModel.self) private var model
    let onConnected: () -> Void

    @State private var address: String
    @State private var token = ""
    @State private var isConnecting = false
    @State private var error: String?

    init(address: String = "", onConnected: @escaping () -> Void) {
        _address = State(initialValue: address)
        self.onConnected = onConnected
    }

    private var entered: HomeAssistantConfig? { HomeAssistantConfig(address: address, token: token) }

    var body: some View {
        Section {
            TextField("Address", text: $address, prompt: Text(verbatim: "https://homeassistant.tailnet.ts.net"))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
            SecureField("Access token", text: $token)
        } header: {
            Text("Address and token")
        } footer: {
            Text("Create a long-lived access token in Home Assistant, on your profile page under Security, with an administrator account. Stored in the Keychain and shared with your other devices through iCloud.")
        }

        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Text("Connect")
                    if isConnecting {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(entered == nil || isConnecting)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func connect() async {
        guard let entered else { return }
        isConnecting = true
        error = nil
        defer { isConnecting = false }
        do {
            // Listing plugs needs an administrator, so this checks the token's rights too.
            _ = try await HomeAssistantClient(config: entered).plugs()
        } catch {
            self.error = error.localizedDescription
            return
        }
        do {
            try model.saveConnection(entered)
        } catch {
            self.error = "Connected, but couldn't save to the Keychain."
            return
        }
        token = ""
        onConnected()
    }
}

/// First-time setup: shown from the home screen (and from Settings) while Ohm isn't connected.
struct HomeAssistantSetupView: View {
    @Environment(\.dismiss) private var dismiss
    /// True when presented as a sheet; a pushed page has a back button instead.
    var showsCancel = false

    var body: some View {
        Form {
            Section {
                Text("Ohm reaches your plugs through Home Assistant at home, over Tailscale. Enter its address and an access token once; you won't see the token again.")
                    .font(.callout)
            }
            HomeAssistantForm { dismiss() }
        }
        .formStyle(.grouped)
        .navigationTitle("Connect Home Assistant")
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// The locked page behind Settings → Home Assistant: test, replace or forget the connection.
struct HomeAssistantAccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var testResult: String?
    @State private var confirmingForget = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Address", value: model.connection?.host ?? "—")
                LabeledContent("Token", value: maskedToken)
                    .monospacedDigit()
            } footer: {
                if model.connectionSource == .devFile {
                    Text("Using Secrets.local.json (Debug build). A connection saved here takes its place.")
                }
            }

            Section {
                Button("Test Connection") { Task { await test() } }
                if let testResult { Text(testResult).font(.footnote) }
            }

            Section {
                NavigationLink("Replace Address or Token") {
                    ReplaceConnectionView(address: model.connection?.url.absoluteString ?? "")
                }
            }

            if model.connectionSource == .keychain {
                Section {
                    Button("Forget Connection", role: .destructive) { confirmingForget = true }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Home Assistant")
        .confirmationDialog("Forget Home Assistant?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Forget Connection", role: .destructive) { model.forgetConnection() }
        } message: {
            Text("Ohm can't reach your plugs until you connect again. If your Keychain syncs through iCloud, your other devices lose the connection too.")
        }
        .onChange(of: model.isConfigured) { _, configured in
            if !configured { dismiss() }
        }
    }

    private var maskedToken: String {
        model.connection.map { "••••" + $0.token.suffix(4) } ?? "—"
    }

    private func test() async {
        guard let client = model.client else { return }
        testResult = "Testing…"
        do {
            let info = try await client.serverInfo()
            let count = try await client.plugs().count
            testResult = "✓ Connected to Home Assistant \(info.version). \(count) plug\(count == 1 ? "" : "s") found."
        } catch {
            testResult = "✗ " + error.localizedDescription
        }
    }
}

private struct ReplaceConnectionView: View {
    @Environment(\.dismiss) private var dismiss
    let address: String

    var body: some View {
        Form {
            HomeAssistantForm(address: address) { dismiss() }
        }
        .formStyle(.grouped)
        .navigationTitle("Replace Connection")
    }
}
