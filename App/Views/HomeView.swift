import OhmKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeController.self) private var theme
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingAdd = false
    @State private var showingSettings = false
    @State private var showingSetup = false
    @State private var themeButtonCenter: CGPoint?
    @State private var pendingCut: SmartDevice?
    @State private var editing: SmartDevice?
    @State private var busyDevice: String?
    @State private var powerError: String?
    /// Plug screens pushed on the stack; the list stops polling while one covers it.
    @State private var path: [SmartDevice] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    content
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(palette.background.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .navigationDestination(for: SmartDevice.self) { device in
                if let client = model.client {
                    PlugDetailView(model: PlugModel(device: model.device(device.id) ?? device, client: client))
                }
            }
            .livePolling(every: LivePoll.home, id: model.devices.map(\.id), isPaused: !path.isEmpty) {
                await model.refreshReadings()
            }
            // Sheets don't pick up a color-scheme change while open, so give them the choice directly.
            .sheet(isPresented: $showingAdd) {
                AddDeviceView().macSheetSize().preferredColorScheme(theme.appearance.colorScheme ?? scheme)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView().macSheetSize(height: 620).preferredColorScheme(theme.appearance.colorScheme ?? scheme)
            }
            .sheet(isPresented: $showingSetup) {
                NavigationStack { HomeAssistantSetupView(showsCancel: true) }
                    .macSheetSize(height: 620)
                    .preferredColorScheme(theme.appearance.colorScheme ?? scheme)
            }
            .sheet(item: $editing) { device in
                EditPlugSheet(device: device).macSheetSize(height: 320).preferredColorScheme(theme.appearance.colorScheme ?? scheme)
            }
            .confirmationDialog(
                "The PC is still running",
                isPresented: Binding(get: { pendingCut != nil }, set: { if !$0 { pendingCut = nil } }),
                titleVisibility: .visible,
                presenting: pendingCut
            ) { device in
                if model.canShutDownSafely(device) {
                    Button("Shut Down PC") { model.turnPCOff(device) }
                }
                Button("Cut Power Anyway", role: .destructive) { Task { await setPower(false, for: device, confirmed: true) } }
                Button("Cancel", role: .cancel) {}
            } message: { device in
                if model.canShutDownSafely(device) {
                    Text("Ohm asks Windows to shut down, waits until the PC is off, then switches the plug off.")
                } else {
                    Text("Switching the plug off cuts power to a running PC, which can lose unsaved work. Shut Windows down first.")
                }
            }
        }
        // On the stack itself, not its root content, so a pairing link also works while a plug screen is open.
        .sheet(isPresented: Binding(
            get: { model.pendingPairing != nil },
            set: { if !$0 { model.pendingPairing = nil } }
        )) {
            if let config = model.pendingPairing {
                PairHelperSheet(config: config)
                    .macSheetSize(height: 420)
                    .preferredColorScheme(theme.appearance.colorScheme ?? scheme)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("Ohm")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(palette.text)
            Spacer()
            HStack(spacing: 8) {
                CircleIconButton(title: "Settings", systemImage: "gearshape") { showingSettings = true }
                CircleIconButton(
                    title: scheme == .dark ? "Switch to light" : "Switch to dark",
                    systemImage: scheme == .dark ? "sun.max.fill" : "moon.fill"
                ) {
                    theme.switchTo(scheme == .dark ? .light : .dark, from: themeButtonCenter, reduceMotion: reduceMotion)
                }
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { themeButtonCenter = $0 }
                CircleIconButton(title: "Add device", systemImage: "plus", prominent: true) { showingAdd = true }
                    .disabled(!model.isConfigured)
            }
        }
        .padding(.top, 8)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if !model.isConfigured {
            EmptyStateView(
                symbol: "house.fill",
                title: "Connect Home Assistant",
                message: "Ohm reaches your plugs through Home Assistant at home.",
                actionTitle: "Set Up"
            ) { showingSetup = true }
        } else if model.devices.isEmpty {
            EmptyStateView(
                symbol: "powerplug.fill",
                title: "No devices yet",
                message: "Add a plug from Home Assistant.",
                actionTitle: "Add Device"
            ) { showingAdd = true }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("Using right now")
                    .font(.system(size: 16))
                    .foregroundStyle(palette.secondary)
                BigReading(value: model.totalWatts, unit: "W", size: 104, digits: 0)
            }
            .padding(.top, 12)
            .padding(.bottom, 4)

            ForEach(model.devices) { device in
                DeviceRow(
                    device: device,
                    isOnline: model.isOnline(device),
                    reading: model.readings[device.id],
                    shutdown: model.shutdowns[device.id],
                    isBusy: busyDevice == device.id || model.isShuttingDown(device),
                    onToggle: { toggle(device) },
                    onEdit: { editing = device },
                    onRemove: { model.remove(device) }
                )
            }

            if let error = powerError ?? model.readingsError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            AddDeviceRow { showingAdd = true }
        }
    }

    private func toggle(_ device: SmartDevice) {
        guard let reading = model.readings[device.id], let isOn = reading.isOn else { return }
        if device.wouldCutRunningPC(reading) {
            pendingCut = device
        } else {
            Task { await setPower(!isOn, for: device) }
        }
    }

    private func setPower(_ isOn: Bool, for device: SmartDevice, confirmed: Bool = false) async {
        busyDevice = device.id
        defer { busyDevice = nil }
        do {
            let isDone = try await model.setPower(isOn, for: device, confirmed: confirmed)
            powerError = nil
            if !isDone { pendingCut = device }
        } catch {
            powerError = error.localizedDescription
        }
    }
}

private struct DeviceRow: View {
    @Environment(\.palette) private var palette
    let device: SmartDevice
    let isOnline: Bool
    let reading: PlugReading?
    let shutdown: SafeShutdown.Step?
    let isBusy: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onRemove: () -> Void

    var body: some View {
        Card {
            HStack(spacing: 16) {
                NavigationLink(value: device) {
                    HStack(spacing: 16) {
                        Image(systemName: "powerplug.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 52, height: 52)
                            .background(palette.accentSoft, in: .rect(cornerRadius: 18))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(palette.text)
                            Text(subtitle)
                                .font(.system(size: 14))
                                .foregroundStyle(palette.secondary)
                                .contentTransition(.numericText())
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if device.capabilities.contains(.switchable) {
                    PowerSwitch(isOn: reading?.isOn, isBusy: isBusy, action: onToggle)
                }
            }
        }
        .contextMenu {
            Button("Edit…", systemImage: "pencil", action: onEdit)
            Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
        }
    }

    private var subtitle: String {
        guard isOnline else { return "Offline" }
        if let shutdown { return shutdown.shortText }
        guard let reading else { return "Connecting…" }
        return reading.summary(powersPC: device.powersPC)
    }
}

private struct AddDeviceRow: View {
    @Environment(\.palette) private var palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(palette.muted.opacity(0.6), in: .rect(cornerRadius: 18))
                Text("Add a device")
                    .font(.system(size: 16, weight: .medium))
                Spacer()
            }
            .foregroundStyle(palette.secondary)
            .padding(18)
            .overlay {
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(palette.dashed, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct EmptyStateView: View {
    @Environment(\.palette) private var palette
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 96, height: 96)
                .background(palette.accentSoft, in: .rect(cornerRadius: 32))
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(palette.text)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(palette.secondary)
            Button(action: action) {
                Text(actionTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 28)
                    .frame(height: 52)
                    .background(palette.accent, in: .capsule)
            }
            .buttonStyle(.plain)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}
