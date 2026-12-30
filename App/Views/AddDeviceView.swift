import OhmKit
import SwiftUI

/// Set up a new plug, or pick one Home Assistant already knows, to show on the home screen.
struct AddDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var available: [DiscoveredPlug]?
    @State private var problem: Problem?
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
                            description: Text("Plugs you add to your home show up here.")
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
                } else if let problem {
                    ProblemNotice(problem: problem) { Task { await load() } }
                } else {
                    ProgressView("Looking for plugs…")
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
        problem = nil
        savedPasswords = PlugPasswordStore.savedMACs().filter { model.device($0) == nil }
        do {
            available = try await model.availablePlugs()
        } catch is CancellationError {
        } catch {
            problem = Problem(error)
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
                TextField("Name", text: $name, prompt: Text("Desk PC"))
                    .labelsHidden()
            }
            Section {
                Toggle("Powers a PC", isOn: $powersPC)
            } footer: {
                Text("Ohm warns you before cutting its power.")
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
