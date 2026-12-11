import OhmKit
import SwiftUI

struct PlugDetailView: View {
    @Environment(\.palette) private var palette
    @State var model: PlugModel
    @State private var confirmingCut = false

    private var isOn: Bool { model.reading?.isOn ?? false }
    private var metering: Bool { model.device.capabilities.contains(.metering) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.device.name)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(palette.text)
                    if metering {
                        BigReading(value: model.reading?.powerWatts, unit: "W", size: 120)
                    }
                }

                if metering {
                    Grid(horizontalSpacing: 10) {
                        GridRow {
                            StatTile(value: model.reading?.voltageVolts, digits: 1, label: "volts")
                            StatTile(value: model.reading?.currentAmps, digits: 2, label: "amps")
                            StatTile(value: model.reading?.energyKWh, digits: 3, label: "kWh")
                        }
                    }
                }

                VStack(spacing: 10) {
                    row(title: "Schedules", detail: "Soon", detailColor: palette.secondary)
                    row(title: "Timer", detail: timerText, detailColor: palette.secondary)
                }

                if let error = model.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                if let updated = model.lastUpdated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .standard))")
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(palette.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if model.device.capabilities.contains(.switchable) {
                PowerCapsule(isOn: isOn, isBusy: model.isSending || model.reading == nil) {
                    if isOn && model.computerState == .running {
                        confirmingCut = true
                    } else {
                        Task { await model.setPower(!isOn) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                StatusPill(state: model.computerState, isOnline: model.device.isOnline)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .task { await model.poll() }
        .refreshable { await model.refresh() }
        .confirmationDialog("The PC is still running", isPresented: $confirmingCut, titleVisibility: .visible) {
            Button("Cut Power Anyway", role: .destructive) { Task { await model.setPower(false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Switching the plug off cuts power to a running PC, which can lose unsaved work. Shut Windows down first.")
        }
    }

    private var timerText: String {
        guard let seconds = model.reading?.countdownSeconds, seconds > 0 else { return "Off" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func row(title: String, detail: String, detailColor: Color) -> some View {
        Card(radius: 24, padding: 20) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.text)
                Spacer()
                Text(detail).font(.system(size: 16, weight: .medium)).foregroundStyle(detailColor)
            }
        }
    }
}
