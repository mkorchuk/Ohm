import OhmKit
import SwiftUI

/// Takes a new plug from its box to the home screen: find it over Bluetooth, choose the Wi-Fi and
/// a password, wait, name it.
struct PlugSetupView: View {
    @Environment(AppModel.self) private var app
    @State private var model: PlugSetupModel
    let onAdded: () -> Void

    init(client: HomeAssistantClient, onAdded: @escaping () -> Void) {
        _model = State(initialValue: PlugSetupModel(client: client))
        self.onAdded = onAdded
    }

    var body: some View {
        // Not a `Group`: that would run `onDisappear` whenever the page changes.
        ZStack {
            switch model.phase {
            case .find: FindPlugPage(model: model)
            case .wifi: WiFiPage(model: model)
            case .details: PlugDetailsPage(model: model)
            case .progress: ProgressPage(model: model)
            case .done(let plug):
                PlugForm(title: "Add Plug", action: "Add", name: model.name) { name, powersPC in
                    app.add(plug, name: name, powersPC: powersPC)
                    onAdded()
                }
            }
        }
        // Leaving halfway is safe, but shouldn't happen by accident.
        .navigationBarBackButtonHidden(model.isRunning)
        .interactiveDismissDisabled(model.isRunning)
        .onAppear { if model.phase == .find { model.scanner.start() } }
        .onDisappear { model.close() }
    }
}

// MARK: - Find

private struct FindPlugPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    let model: PlugSetupModel

    /// Plugs already in Ohm are left out, so setup can't touch the one a PC runs on.
    private var plugs: [PlugScanner.FoundPlug] {
        model.scanner.plugs.filter { app.device($0.advertisement.mac) == nil }
    }

    var body: some View {
        Form {
            Section {
                Text("Plug the new plug into a wall socket near you, with nothing connected to it.")
                Label("Don't use a plug that a running PC depends on. Setup or a reset may switch it off.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Section {
                switch model.scanner.status {
                case .ready, .starting: found
                case .off:
                    Label("Bluetooth is off. Turn it on to find new plugs.", systemImage: "antenna.radiowaves.left.and.right.slash")
                case .denied:
                    Label("Ohm isn't allowed to use Bluetooth.", systemImage: "hand.raised.fill")
                    Button("Open Settings") { openURL(Self.privacySettings) }
                case .unsupported:
                    Label(Self.unsupportedText, systemImage: "antenna.radiowaves.left.and.right.slash")
                }
                if let error = model.error {
                    Text(error).foregroundStyle(.orange)
                }
            } header: {
                Text("New plugs nearby")
            } footer: {
                Text("A new plug can be set up for 15 minutes after it gets power. If yours isn't listed, unplug it and plug it back in. If it was set up before, factory reset it: unplug it, plug it back in, and within 60 seconds hold its button for a little over 10 seconds.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("New Plug")
    }

    @ViewBuilder private var found: some View {
        ForEach(plugs) { plug in
            Button { model.choose(plug) } label: { PlugRow(plug: plug, isChecking: model.chosen?.id == plug.id) }
                .buttonStyle(.plain)
                .disabled(plug.advertisement.readiness != .ready || model.isBusy)
        }
        if !model.isBusy {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Looking for plugs…").foregroundStyle(.secondary)
            }
        }
    }

    private static var unsupportedText: String {
        #if targetEnvironment(simulator)
        "The simulator has no Bluetooth. Run Ohm on an iPhone or a Mac to set up a plug."
        #else
        "This device can't use Bluetooth."
        #endif
    }

    private static var privacySettings: URL {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)!
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!
        #endif
    }
}

private struct PlugRow: View {
    let plug: PlugScanner.FoundPlug
    let isChecking: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(plug.title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if isChecking {
                ProgressView().controlSize(.small)
            } else if plug.advertisement.readiness == .ready {
                SignalIcon(rssi: plug.rssi, symbol: "cellularbars")
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
    }

    private var detail: String {
        switch plug.advertisement.readiness {
        case .ready: isChecking ? "Checking…" : "Address ends in \(plug.shortAddress)"
        case .locked: "Setup time ran out. Unplug it and plug it back in."
        case .hasPassword: "Already has a password. Factory reset it first."
        case .alreadySetUp: "Already set up. Factory reset it first."
        }
    }
}

private struct SignalIcon: View {
    let rssi: Int
    let symbol: String

    var body: some View {
        // About -90 dBm is barely there, -45 dBm is right next to it.
        let strength = min(max((Double(rssi) + 95) / 50, 0.1), 1)
        Image(systemName: symbol, variableValue: strength)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Signal \(Int(strength * 100)) percent")
    }
}

// MARK: - Wi-Fi

private struct WiFiPage: View {
    @Bindable var model: PlugSetupModel
    @State private var isOther = false
    @State private var showsPassword = false

    private var selected: WiFiNetwork? { isOther ? nil : model.networks.first { $0.ssid == model.ssid } }
    private var needsPassword: Bool { selected.map { !$0.isOpen } ?? false }
    private var canContinue: Bool {
        !model.ssid.isEmpty && !(needsPassword && model.wifiPassword.isEmpty)
    }

    var body: some View {
        Form {
            if let error = model.error {
                Section { Text(error).foregroundStyle(.orange) }
            }

            Section {
                ForEach(model.networks) { network in row(network) }
                if model.isScanningWiFi {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("The plug is looking for networks…").foregroundStyle(.secondary)
                    }
                } else {
                    if let error = model.wifiScanError { Text(error).foregroundStyle(.orange) }
                    Button("Search Again") { Task { await model.scanWiFi() } }
                }
                Button {
                    isOther = true
                    model.ssid = ""
                    model.wifiPassword = ""
                } label: {
                    HStack {
                        Text("Other Network…")
                        Spacer()
                        if isOther { Image(systemName: "checkmark") }
                    }
                }
            } header: {
                Text("Networks the plug can see")
            } footer: {
                Text("Plugs only use 2.4 GHz Wi-Fi. Choose the network your Home Assistant is on.")
            }

            if isOther || selected?.isOpen == false {
                Section {
                    if isOther {
                        TextField("Network name", text: $model.ssid)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                    }
                    if showsPassword {
                        TextField("Password", text: $model.wifiPassword)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                    } else {
                        SecureField("Password", text: $model.wifiPassword)
                    }
                    Toggle("Show password", isOn: $showsPassword)
                } header: {
                    Text(isOther ? "Other network" : "Password for \(model.ssid)")
                } footer: {
                    if isOther { Text("Use this for a hidden network. Leave the password empty if it has none.") }
                }
            } else if selected?.isOpen == true {
                Section { Text("This network has no password.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Wi-Fi for the Plug")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Continue") { model.continueFromWiFi() }.disabled(!canContinue || model.isScanningWiFi)
            }
        }
        .task {
            if model.networks.isEmpty { await model.scanWiFi() }
        }
        .onAppear {
            // Back after a failed try with a network that isn't in the list.
            isOther = !model.ssid.isEmpty && !model.networks.contains { $0.ssid == model.ssid }
        }
    }

    private func row(_ network: WiFiNetwork) -> some View {
        Button {
            if isOther || model.ssid != network.ssid { model.wifiPassword = "" }
            isOther = false
            model.ssid = network.ssid
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(network.ssid)
                    if !network.isSupported {
                        Text("Needs a user name, which plugs can't use").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected == network { Image(systemName: "checkmark").foregroundStyle(.tint) }
                if !network.isOpen { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                SignalIcon(rssi: network.rssi, symbol: "wifi")
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!network.isSupported)
    }
}

// MARK: - Name and password

private struct PlugDetailsPage: View {
    @Bindable var model: PlugSetupModel

    private var isReady: Bool {
        !model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && PlugPassword.isAcceptable(model.plugPassword)
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $model.name, prompt: Text("Desk PC"))
                    .labelsHidden()
            }
            Section {
                TextField("Password", text: $model.plugPassword)
                    .monospaced()
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if !PlugPassword.isAcceptable(model.plugPassword) {
                    Text("Use 8 to 64 letters, digits and symbols, without spaces or accents.").foregroundStyle(.orange)
                }
                Button("Copy Password") { SecretPasteboard.copy(model.plugPassword) }
                Button("Suggest Another") { model.plugPassword = PlugPassword.suggested() }
            } header: {
                Text("Plug password")
            } footer: {
                Text("Keeps others on your network from switching the plug. Ohm saves it in your Keychain and gives it to Home Assistant, so you rarely need it yourself.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Name and Password")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Set Up") { model.run() }.disabled(!isReady)
            }
        }
    }
}

// MARK: - Progress

private struct ProgressPage: View {
    @Environment(\.palette) private var palette
    let model: PlugSetupModel

    var body: some View {
        Form {
            Section {
                ForEach(PlugSetup.Step.allCases, id: \.self) { step in
                    HStack(spacing: 12) {
                        icon(for: step).frame(width: 22)
                        Text(title(of: step))
                            .foregroundStyle(step > (model.step ?? .settings) ? palette.secondary : palette.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                if model.isBusy { Text("This takes a minute or two. Keep Ohm open and stay near the plug.") }
            }

            if let error = model.error {
                Section {
                    Text(error).foregroundStyle(.orange)
                    if model.failedOnWiFi { Button("Change Wi-Fi") { model.backToWiFi() } }
                    Button("Try Again") { model.run() }
                    Button("Start Over") { model.startOver() }
                } footer: {
                    if let step = model.step, step >= .homeAssistant {
                        Text("The plug is on Wi-Fi and has its password. If this keeps failing, you can add it in Home Assistant yourself: the password is under Add Device, Saved plug passwords.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Setting Up")
        .toolbar {
            if model.isBusy {
                ToolbarItem(placement: .cancellationAction) { Button("Stop") { model.cancel() } }
            }
        }
    }

    private func title(of step: PlugSetup.Step) -> String {
        switch step {
        case .settings: "Prepare the plug"
        case .wifi: "Join “\(model.ssid)”"
        case .password: "Set the password"
        case .homeAssistant: "Add to Home Assistant"
        case .setupAccess: "Turn off its Bluetooth control and own Wi-Fi"
        }
    }

    @ViewBuilder private func icon(for step: PlugSetup.Step) -> some View {
        let current = model.step ?? .settings
        if step < current {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.success).accessibilityLabel("Done")
        } else if step > current {
            Image(systemName: "circle").foregroundStyle(palette.dashed).accessibilityLabel("Not started")
        } else if model.isBusy {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Failed")
        }
    }
}
