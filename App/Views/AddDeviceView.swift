import OhmKit
import SwiftUI

/// Pick a plug Home Assistant knows to show on the home screen.
struct AddDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var available: [DiscoveredPlug]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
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
    let onSave: (String, Bool) -> Void

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Desk PC", text: $name)
            }
            Section {
                Toggle("This plug powers a PC", isOn: $powersPC)
            } footer: {
                Text("Ohm warns before cutting power to a running PC, and can shut Windows down first with the PC helper.")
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

    var body: some View {
        NavigationStack {
            PlugForm(title: "Edit Plug", action: "Save", name: device.name, powersPC: device.powersPC) { name, powersPC in
                model.edit(device, name: name, powersPC: powersPC)
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
