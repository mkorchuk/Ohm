import OhmKit
import SwiftUI

/// Pick a device from the linked Smart Life account to show on the home screen.
struct AddDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var available: [TuyaDeviceInfo]?
    @State private var error: String?
    @State private var adding: String?

    var body: some View {
        NavigationStack {
            List {
                if let available {
                    if available.isEmpty {
                        ContentUnavailableView(
                            "Nothing new to add",
                            systemImage: "checkmark.circle",
                            description: Text("Pair new devices in Smart Life first. They'll show up here.")
                        )
                    }
                    ForEach(available) { info in
                        Button {
                            Task { await add(info) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(info.name).font(.headline).foregroundStyle(.primary)
                                    Text(info.productName ?? info.category ?? "Device")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if adding == info.id {
                                    ProgressView()
                                } else {
                                    Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                                }
                            }
                        }
                        .disabled(adding != nil)
                    }
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    ProgressView("Loading devices from Smart Life…")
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

    private func load() async {
        do {
            available = try await model.availableDevices()
        } catch {
            self.error = PlugModel.describe(error)
        }
    }

    private func add(_ info: TuyaDeviceInfo) async {
        adding = info.id
        defer { adding = nil }
        do {
            try await model.addDevice(info)
            dismiss()
        } catch {
            self.error = PlugModel.describe(error)
        }
    }
}
