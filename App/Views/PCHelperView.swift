import OhmKit
import SwiftUI

/// Links a plug to the Windows helper on the PC it powers, for the safe "Turn PC off".
struct PCHelperView: View {
    @Environment(AppModel.self) private var app
    let device: SmartDevice

    @State private var address = ""
    @State private var token = ""
    @State private var testResult: TestResult?
    @State private var saveError: String?

    enum TestResult: Equatable {
        case testing
        case ok(PCHelperStatus)
        case failed(String)
    }

    private var linked: PCHelperConfig? { app.helper(for: device) }
    private var entered: PCHelperConfig? { PCHelperConfig(address: address, token: token) }

    var body: some View {
        Form {
            if linked == nil, !app.unassignedHelpers.isEmpty {
                Section {
                    ForEach(app.unassignedHelpers, id: \.self) { config in
                        Button("Use \(config.host)") { assign(config) }
                    }
                } header: {
                    Text("From your previous plug")
                } footer: {
                    Text("Only use it if this plug now powers that PC: Ohm asks it to shut down before switching the plug off.")
                }
            }

            Section {
                TextField("Address", text: $address, prompt: Text(verbatim: "https://your-pc.tailnet.ts.net"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                SecureField("Token", text: $token)
                Button(linked == nil ? "Link PC Helper" : "Save Changes") { save() }
                    .disabled(entered == nil || entered == linked)
            } header: {
                Text("Address and token")
            } footer: {
                Text("Shown by the Ohm Helper tray icon on the PC (Pair iPhone or Mac…). On iPhone, scanning its QR code with the Camera fills this in. Stored in the Keychain.")
            }

            if let linked {
                Section {
                    LabeledContent("Address", value: linked.host)
                    if app.helperSource(for: device) == .devFile {
                        Label("From Secrets.local.json (Debug build)", systemImage: "hammer.fill")
                            .foregroundStyle(.orange)
                    }
                    Button("Test Connection") { Task { await test(linked) } }
                    testRow
                    if app.helperSource(for: device) == .keychain {
                        Button("Remove Link", role: .destructive) {
                            app.removeHelper(for: device)
                            testResult = nil
                        }
                    }
                } header: {
                    Text("Linked PC")
                }
            }

            if let saveError {
                Text(saveError).foregroundStyle(.orange)
            }

            Section {
                Text("For the PC to start by itself when Ohm switches the plug on, set **Restore on AC Power Loss** to **Power On** in its BIOS/UEFI settings (often under Power or Advanced).")
                    .font(.footnote)
            } header: {
                Text("Turning the PC on")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("PC Helper")
        .onAppear {
            if let linked, address.isEmpty {
                address = linked.url.absoluteString
            }
        }
    }

    @ViewBuilder private var testRow: some View {
        switch testResult {
        case nil:
            EmptyView()
        case .testing:
            HStack { ProgressView().controlSize(.small); Text("Testing…") }
        case .ok(let status):
            VStack(alignment: .leading, spacing: 4) {
                Label("Connected to \(status.hostname)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Helper \(status.version)\(status.dryRun ? " · dry run: shutdowns are only logged" : "")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.orange)
        }
    }

    private func assign(_ config: PCHelperConfig) {
        do {
            try app.assign(config, to: device)
            address = config.url.absoluteString
            saveError = nil
            Task { await test(config) }
        } catch {
            saveError = "Couldn't save to the Keychain."
        }
    }

    private func save() {
        guard let entered else { return }
        do {
            try app.setHelper(entered, for: device)
            token = ""
            saveError = nil
            Task { await test(entered) }
        } catch {
            saveError = "Couldn't save to the Keychain."
        }
    }

    private func test(_ config: PCHelperConfig) async {
        testResult = .testing
        do {
            testResult = .ok(try await PCHelperClient(config: config).status())
        } catch PCHelperError.unauthorized {
            testResult = .failed(SafeShutdown.Failure.helperUnauthorized.message)
        } catch PCHelperError.unreachable(let code) {
            testResult = .failed(SafeShutdown.Failure.helperUnreachable(code).message)
        } catch {
            testResult = .failed("The helper sent an unexpected answer.")
        }
    }
}

/// Shown when Ohm opens an `ohm://pair-helper` link: pick which plug powers that PC.
struct PairHelperSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let config: PCHelperConfig

    @State private var selection: String?
    @State private var error: String?

    private var candidates: [SmartDevice] {
        app.devices.filter { $0.powersPC && $0.capabilities.isSuperset(of: [.switchable, .metering]) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("PC", value: config.host)
                } footer: {
                    Text("Ohm will ask this PC to shut down before it switches the plug off.")
                }

                if candidates.isEmpty {
                    Text("Add the plug that powers this PC first, with \"This plug powers a PC\" on, then open the pairing link again.")
                        .foregroundStyle(.secondary)
                } else {
                    Section("Which plug powers it?") {
                        Picker("Plug", selection: $selection) {
                            ForEach(candidates) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                }

                if let error {
                    Text(error).foregroundStyle(.orange)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Link PC Helper")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Link") { link() }
                        .disabled(selection == nil)
                }
            }
            .onAppear {
                if candidates.count == 1 { selection = candidates[0].id }
            }
        }
    }

    private func link() {
        guard let selection, let device = candidates.first(where: { $0.id == selection }) else { return }
        do {
            try app.setHelper(config, for: device)
            dismiss()
        } catch {
            self.error = "Couldn't save to the Keychain."
        }
    }
}
