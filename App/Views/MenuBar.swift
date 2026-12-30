#if os(macOS)
import AppKit
import OhmKit
import SwiftUI

/// How often the menu bar refreshes readings. Slower while the menu is closed, when
/// only the label needs it.
enum MenuBarRefresh {
    static let closed: Duration = .seconds(60)
    static let open: Duration = .seconds(5)
}

/// The status-item label: the Ohm mark plus the combined draw, e.g. "Ω 92 W".
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 3) {
            Image("OhmMark")
            if let watts = model.totalWatts {
                Text("\(watts.formatted(.number.precision(.fractionLength(0)))) W")
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(model.totalWatts.map { "Ohm, \(Int($0.rounded())) watts" } ?? "Ohm")
        .task(id: model.devices.map(\.id)) {
            await pollLoop(every: MenuBarRefresh.closed) { await model.refreshReadings() }
        }
    }
}

/// The popover under the status item: total draw, each device with its switch and
/// today's energy, and shortcuts to the main window and Quit.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    /// Device waiting for "cut power anyway?" confirmation.
    @State private var pendingCut: String?
    @State private var busyDevice: String?
    @State private var powerError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            content
            if let error = powerError ?? model.readingsError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            footer
        }
        .padding(16)
        .frame(width: 320)
        .background(palette.background)
        .task(id: model.devices.map(\.id)) {
            await pollLoop(every: MenuBarRefresh.open) { await model.refreshReadings() }
        }
        .task(id: model.devices.map(\.id)) {
            await pollLoop(every: LivePoll.usage) {
                var lastError: Error?
                for device in model.devices where device.capabilities.contains(.metering) {
                    if let error = await model.usage(for: device)?.refreshIfNeeded() { lastError = error }
                }
                return lastError
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Using right now")
                .font(.system(size: 13))
                .foregroundStyle(palette.secondary)
            BigReading(value: model.totalWatts, unit: "W", size: 52, digits: 0)
                .fixedSize()
        }
    }

    @ViewBuilder private var content: some View {
        if !model.isConfigured {
            message("Connect Home Assistant in the Ohm window to see your devices.")
        } else if model.devices.isEmpty {
            message("No devices yet. Add one in the Ohm window.")
        } else {
            ForEach(model.devices) { device in
                MenuDeviceRow(
                    device: device,
                    isOnline: model.isOnline(device),
                    reading: model.readings[device.id],
                    todayKWh: model.usage(for: device)?.todayKWh(),
                    shutdown: model.shutdowns[device.id],
                    canShutDown: model.canShutDownSafely(device),
                    isBusy: busyDevice == device.id || model.isShuttingDown(device),
                    isConfirming: pendingCut == device.id,
                    onToggle: { toggle(device) },
                    onShutDown: {
                        withAnimation(.snappy) { pendingCut = nil }
                        model.turnPCOff(device)
                    },
                    onConfirmCut: { Task { await setPower(false, for: device, confirmed: true) } },
                    onCancelCut: { withAnimation(.snappy) { pendingCut = nil } },
                    onStopShutdown: { model.cancelShutdown(device) },
                    onClearShutdown: { withAnimation(.snappy) { model.clearShutdown(device) } }
                )
            }
        }
    }

    private func message(_ text: String) -> some View {
        Card(radius: 18, padding: 14) {
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondary)
        }
    }

    private var footer: some View {
        HStack {
            Button("Open Ohm") {
                openWindow(id: OhmApp.mainWindowID)
                NSApp.activate()
                dismiss()
            }
            .keyboardShortcut("o")
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(palette.accent)
        .padding(.top, 4)
    }

    private func toggle(_ device: SmartDevice) {
        guard let reading = model.readings[device.id], let isOn = reading.isOn else { return }
        if device.wouldCutRunningPC(reading) {
            withAnimation(.snappy) { pendingCut = device.id }
        } else {
            Task { await setPower(!isOn, for: device) }
        }
    }

    private func setPower(_ isOn: Bool, for device: SmartDevice, confirmed: Bool = false) async {
        busyDevice = device.id
        withAnimation(.snappy) { pendingCut = nil }
        defer { busyDevice = nil }
        do {
            let isDone = try await model.setPower(isOn, for: device, confirmed: confirmed)
            powerError = nil
            if !isDone { withAnimation(.snappy) { pendingCut = device.id } }
        } catch {
            powerError = error.localizedDescription
        }
    }
}

private struct MenuDeviceRow: View {
    @Environment(\.palette) private var palette
    let device: SmartDevice
    let isOnline: Bool
    let reading: PlugReading?
    let todayKWh: Double?
    let shutdown: SafeShutdown.Step?
    let canShutDown: Bool
    let isBusy: Bool
    let isConfirming: Bool
    let onToggle: () -> Void
    let onShutDown: () -> Void
    let onConfirmCut: () -> Void
    let onCancelCut: () -> Void
    let onStopShutdown: () -> Void
    let onClearShutdown: () -> Void

    var body: some View {
        Card(radius: 18, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "powerplug.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 36, height: 36)
                        .background(palette.accentSoft, in: .rect(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.text)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondary)
                            .contentTransition(.numericText())
                        if let todayKWh, isOnline {
                            Text("\(todayKWh.formatted(.number.precision(.fractionLength(2)))) kWh today")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondary)
                                .contentTransition(.numericText())
                        }
                    }
                    Spacer(minLength: 0)
                    if device.capabilities.contains(.switchable) {
                        PowerSwitch(isOn: reading?.isOn, isBusy: isBusy, action: onToggle)
                    }
                }
                if isConfirming {
                    confirmation
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let shutdown {
                    shutdownStatus(shutdown)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var subtitle: String {
        guard isOnline else { return "Offline" }
        guard let reading else { return "Connecting…" }
        return reading.summary(powersPC: device.powersPC)
    }

    private func shutdownStatus(_ step: SafeShutdown.Step) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if !step.isFinished { ProgressView().controlSize(.mini) }
                Text(step.shortText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .contentTransition(.numericText())
                Spacer()
                if step.isFinished || step.canStop {
                    Button(step.isFinished ? "OK" : "Stop", action: step.isFinished ? onClearShutdown : onStopShutdown)
                        .buttonStyle(.borderless)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            if case .finished(.failed(let failure)) = step, failure != .cancelled {
                Text(failure.message)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(canShutDown
                 ? "The PC is still running. Shut Windows down first, or cut its power and risk unsaved work."
                 : "The PC is still running. Switching off cuts its power, which can lose unsaved work.")
                .font(.system(size: 12))
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel", action: onCancelCut)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Cut Power", role: .destructive, action: onConfirmCut)
                    .foregroundStyle(.red)
                if canShutDown {
                    Button("Shut Down PC", action: onShutDown)
                        .keyboardShortcut(.defaultAction)
                        .foregroundStyle(palette.accent)
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13, weight: .semibold))
        }
    }
}
#endif
