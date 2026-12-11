import OhmKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showingAdd = false
    @State private var showingSettings = false

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 16)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if !model.isConfigured {
                    EmptyStateView(
                        symbol: "key.horizontal",
                        title: "Connect Tuya",
                        message: "Add your Tuya Access ID and Secret to reach your devices.",
                        actionTitle: "Open Settings"
                    ) { showingSettings = true }
                } else if model.devices.isEmpty {
                    EmptyStateView(
                        symbol: "powerplug",
                        title: "No devices yet",
                        message: "Add a device from your Smart Life account.",
                        actionTitle: "Add Device"
                    ) { showingAdd = true }
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(model.devices) { device in
                            NavigationLink(value: device) {
                                DeviceCard(device: device)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    if let index = model.devices.firstIndex(of: device) {
                                        model.removeDevices(at: [index])
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
            .background(OhmBackground())
            .navigationTitle("Ohm")
            .navigationDestination(for: SmartDevice.self) { device in
                if let client = model.client {
                    PlugDetailView(model: PlugModel(device: device, client: client))
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Device", systemImage: "plus") { showingAdd = true }
                        .disabled(!model.isConfigured)
                }
                ToolbarItem(placement: .navigation) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
            }
            .sheet(isPresented: $showingAdd) { AddDeviceView() }
            .sheet(isPresented: $showingSettings) { SettingsView() }
        }
    }
}

private struct DeviceCard: View {
    let device: SmartDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "powerplug.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Spacer()
                Circle()
                    .fill(device.isOnline ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
            }
            Text(device.name)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 6) {
                if device.capabilities.contains(.metering) { Image(systemName: "bolt.fill") }
                if device.capabilities.contains(.countdown) { Image(systemName: "timer") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text(title).font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(actionTitle, action: action)
                .buttonStyle(.glassProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }
}

struct OhmBackground: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 0.05, green: 0.07, blue: 0.09), Color(red: 0.02, green: 0.10, blue: 0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}
