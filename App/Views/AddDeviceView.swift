import OhmKit
import SwiftUI

/// Set up a new plug, or pick one Home Assistant already knows, to show on the home screen.
struct AddDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var available: [DiscoveredPlug]?
    @State private var error: String?
    /// Plugs that have a saved password but aren't in Ohm, e.g. because their setup didn't finish.
    @State private var savedPasswords: [String] = []

    var body: some View {
        NavigationStack {
            List {
                if let client = model.client {
                    NavigationLink {
                        PlugSetupView(client: client) { dismiss() }
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Set Up a New Plug").font(.headline)
                                Text("Connects a new Shelly plug over Bluetooth").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "powerplug.fill")
                        }
                    }
                }
                if let available {
                    if available.isEmpty {
                        ContentUnavailableView(
                            "Nothing new to add",
                            systemImage: "checkmark.circle",
                            description: Text("Shelly plugs you add in Home Assistant show up here.")
                        )
                    }
                    ForEach(available) { plug in
                        NavigationLink {
                            PlugForm(title: "Add Plug", action: "Add", name: suggestedName(for: plug)) { name, powersPC in
                                model.add(plug, name: name, powersPC: powersPC)
                                dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(plug.name).font(.headline)
                                Text(plug.isAvailable ? plug.model : "\(plug.model) · Offline")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Button("Try Again") { Task { await load() } }
                } else {
                    ProgressView("Looking for plugs in Home Assistant…")
                        .frame(maxWidth: .infinity)
                }
                if !savedPasswords.isEmpty {
                    Section("Saved plug passwords") {
                        ForEach(savedPasswords, id: \.self) { mac in
                            NavigationLink("Plug \(mac.uppercased())") { PlugPasswordView(mac: mac) }
                        }
                    }
                }
            }
            .navigationTitle("Add Device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    /// Unnamed plugs are called something like `shellyplugmg3-aabbcc001122`; leave those to the user.
    private func suggestedName(for plug: DiscoveredPlug) -> String {
        plug.name.lowercased().hasSuffix(plug.id) ? "" : plug.name
    }

    private func load() async {
        error = nil
        savedPasswords = PlugPasswordStore.savedMACs().filter { model.device($0) == nil }
        do {
            available = try await model.availablePlugs()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A plug's name in Ohm, and whether it powers a PC.
struct PlugForm: View {
    let title: String
    let action: String
    @State var name: String
    @State var powersPC = true
    /// Set to offer this plug's saved password.
    var passwordMAC: String?
    let onSave: (String, Bool) -> Void

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $name, prompt: Text("Desk PC"))
                    .labelsHidden()
            }
            Section {
                Toggle("This plug powers a PC", isOn: $powersPC)
            } footer: {
                Text("Ohm warns before cutting power to a running PC, and can shut Windows down first with the PC helper.")
            }
            if let passwordMAC {
                Section {
                    NavigationLink("Plug Password") { PlugPasswordView(mac: passwordMAC) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(action) { onSave(trimmed, powersPC) }.disabled(trimmed.isEmpty)
            }
        }
    }
}

/// Rename a plug or change whether it powers a PC.
struct EditPlugSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let device: SmartDevice
    @State private var hasPassword = false

    var body: some View {
        NavigationStack {
            PlugForm(
                title: "Edit Plug", action: "Save", name: device.name, powersPC: device.powersPC,
                passwordMAC: hasPassword ? device.id : nil
            ) { name, powersPC in
                model.edit(device, name: name, powersPC: powersPC)
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { hasPassword = PlugPasswordStore.savedMACs().contains(device.id) }
        }
    }
}
