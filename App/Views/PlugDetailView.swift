import OhmKit
import SwiftUI

struct PlugDetailView: View {
    @State var model: PlugModel
    @State private var confirmingCut = false

    private var isOn: Bool { model.reading?.isOn ?? false }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                ComputerStatePill(state: model.computerState)

                PowerButton(isOn: isOn, isBusy: model.isSending || model.reading == nil) {
                    if isOn && model.computerState == .running {
                        confirmingCut = true
                    } else {
                        Task { await model.setPower(!isOn) }
                    }
                }

                if model.device.capabilities.contains(.metering), let reading = model.reading {
                    MetricsGrid(reading: reading)
                }

                if let error = model.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding()
                        .glassEffect(.regular, in: .rect(cornerRadius: 16))
                }

                if let updated = model.lastUpdated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .standard))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding()
        }
        .background(OhmBackground())
        .navigationTitle(model.device.name)
        .task { await model.poll() }
        .refreshable { await model.refresh() }
        .confirmationDialog(
            "The PC is still running",
            isPresented: $confirmingCut,
            titleVisibility: .visible
        ) {
            Button("Cut Power Anyway", role: .destructive) {
                Task { await model.setPower(false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Switching the plug off cuts power to a running PC, which can lose unsaved work. Shut Windows down first.")
        }
    }
}

private struct PowerButton: View {
    let isOn: Bool
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isOn ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.04))
                    .blur(radius: isOn ? 30 : 0)
                    .scaleEffect(isOn ? 1.15 : 0.9)
                Circle()
                    .strokeBorder(isOn ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: 3)
                    .shadow(color: isOn ? .accentColor.opacity(0.8) : .clear, radius: 16)
                Image(systemName: "power")
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .symbolEffect(.bounce, value: isOn)
                if isBusy {
                    ProgressView().offset(y: 60)
                }
            }
            .frame(width: 200, height: 200)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .animation(.spring(duration: 0.5, bounce: 0.35), value: isOn)
        .sensoryFeedback(.impact(weight: .medium), trigger: isOn)
        .accessibilityLabel(isOn ? "Turn off" : "Turn on")
        .padding(.vertical, 12)
    }
}

private struct ComputerStatePill: View {
    let state: ComputerPowerState

    var body: some View {
        let (text, symbol, color): (String, String, Color) = switch state {
        case .running: ("PC running", "desktopcomputer", .green)
        case .standby: ("PC off · plug on", "moon.zzz.fill", .yellow)
        case .unpowered: ("No power", "bolt.slash.fill", .secondary)
        case .unknown: ("Connecting…", "antenna.radiowaves.left.and.right", .secondary)
        }
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .animation(.default, value: state)
    }
}

private struct MetricsGrid: View {
    let reading: PlugReading

    var body: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Metric(title: "Power", value: reading.powerWatts, unit: "W", digits: 1, symbol: "bolt.fill")
                    .gridCellColumns(2)
            }
            GridRow {
                Metric(title: "Voltage", value: reading.voltageVolts, unit: "V", digits: 1, symbol: "waveform.path")
                Metric(title: "Current", value: reading.currentAmps, unit: "A", digits: 2, symbol: "arrow.left.arrow.right")
            }
            GridRow {
                Metric(title: "Energy", value: reading.energyKWh, unit: "kWh", digits: 3, symbol: "gauge.with.needle")
                Metric(title: "Timer", value: reading.countdownSeconds.map(Double.init), unit: "s", digits: 0, symbol: "timer")
            }
        }
    }
}

private struct Metric: View {
    let title: String
    let value: Double?
    let unit: String
    let digits: Int
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { $0.formatted(.number.precision(.fractionLength(digits))) } ?? "–")
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value ?? 0))
                    .animation(.snappy, value: value)
                Text(unit)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}
