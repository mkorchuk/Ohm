import OhmKit
import SwiftUI

/// Everything about one plug that isn't its power: name, the PC on it, its password, and removing it.
struct DeviceSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    private let opened: SmartDevice

    @State private var name: String
    @State private var hasPassword = false
    @State private var confirmingRemove = false

    init(device: SmartDevice) {
        opened = device
        _name = State(initialValue: device.name)
    }

    private var device: SmartDevice { app.device(opened.id) ?? opened }

    var body: some View {
        CardPage(title: device.name) {
            Card(radius: 24, padding: 20) {
                HStack(spacing: 16) {
                    Text("Name").font(.system(size: 16, weight: .semibold))
                    TextField("Name", text: $name, prompt: Text(device.name))
                        .textFieldStyle(.plain)
                        .font(.system(size: 16, weight: .medium))
                        .multilineTextAlignment(.trailing)
                        .submitLabel(.done)
                        .onSubmit(saveName)
                }
                .foregroundStyle(palette.text)
            }

            Card(radius: 24, padding: 20) {
                Toggle(isOn: Binding(
                    get: { device.powersPC },
                    set: { app.edit(device, name: device.name, powersPC: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Powers a PC")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.text)
                        Text("Ohm warns you before cutting its power.")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
            }

            if device.powersPC, device.capabilities.isSuperset(of: [.switchable, .metering]) {
                NavigationLink { PCLinkView(device: device) } label: {
                    CardRow(
                        title: "Your PC", detail: app.helper(for: device) == nil ? "Not linked" : "Linked",
                        systemImage: "desktopcomputer"
                    )
                }
                .buttonStyle(.plain)
            }
            if hasPassword {
                NavigationLink { PlugPasswordView(mac: device.id) } label: {
                    CardRow(title: "Plug password", systemImage: "key.fill")
                }
                .buttonStyle(.plain)
            }

            CardButton(title: "Remove from Ohm", role: .destructive) { confirmingRemove = true }
                .padding(.top, 18)
        }
        .onAppear { hasPassword = PlugPasswordStore.savedMACs().contains(opened.id) }
        .onDisappear(perform: saveName)
        .confirmationDialog("Remove \(device.name)?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                app.remove(device)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The plug stays as it is. You can add it again anytime.")
        }
    }

    /// An empty name keeps the old one. Does nothing once the plug is removed.
    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != device.name else { return }
        app.edit(device, name: trimmed, powersPC: device.powersPC)
    }
}

/// `DeviceSettingsView` on its own, opened from the plug screen or the home screen's menu.
struct DeviceSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let device: SmartDevice

    var body: some View {
        NavigationStack {
            DeviceSettingsView(device: device)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}
