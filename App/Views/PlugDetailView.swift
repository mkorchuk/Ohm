import OhmKit
import SwiftUI

struct PlugDetailView: View {
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var app
    @State var model: PlugModel
    @State private var confirmingCut = false
    @State private var showingTimer = false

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
                            StatTile(value: usage?.todayKWh(), digits: 2, label: "kWh today")
                        }
                    }
                }

                VStack(spacing: 10) {
                    if metering, let usage {
                        NavigationLink {
                            UsageView(usage: usage)
                        } label: {
                            row(title: "Usage", detail: usageText(usage), systemImage: "chart.bar.fill")
                        }
                        .buttonStyle(.plain)
                    }
                    if model.device.capabilities.contains(.switchable) {
                        NavigationLink {
                            SchedulesView(model: model)
                        } label: {
                            row(title: "Schedules", detail: schedulesText, systemImage: "calendar")
                        }
                        .buttonStyle(.plain)
                    }
                    if model.hasCountdown {
                        Button { showingTimer = true } label: {
                            row(title: "Timer", detail: nil, systemImage: "timer") { timerDetail }
                        }
                        .buttonStyle(.plain)
                    }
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
        .task { await model.loadSchedules() }
        .task { await usage?.refreshIfNeeded() }
        .sheet(isPresented: $showingTimer) { TimerSheet(model: model).macSheetSize(height: 480) }
        .refreshable { await model.refresh() }
        .confirmationDialog("The PC is still running", isPresented: $confirmingCut, titleVisibility: .visible) {
            Button("Cut Power Anyway", role: .destructive) { Task { await model.setPower(false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Switching the plug off cuts power to a running PC, which can lose unsaved work. Shut Windows down first.")
        }
    }

    private var usage: UsageModel? { app.usage(for: model.device) }

    private func usageText(_ usage: UsageModel) -> String {
        guard let today = usage.todayKWh() else { return usage.state == .loading ? "…" : "History" }
        return "\(today.formatted(.number.precision(.fractionLength(2)))) kWh today"
    }

    private var schedulesText: String {
        switch model.schedulesState {
        case .loading: "…"
        case .notSubscribed: "Set up"
        case .failed: "Retry"
        case .loaded:
            switch model.schedules.filter(\.isEnabled).count {
            case 0: model.schedules.isEmpty ? "Add" : "All off"
            case let n: "\(n) on"
            }
        }
    }

    @ViewBuilder private var timerDetail: some View {
        if let end = model.countdownEnds, end > Date() {
            HStack(spacing: 6) {
                Text(model.countdownTurnsOn ? "On in" : "Off in")
                Text(timerInterval: Date()...end, countsDown: true).monospacedDigit()
            }
            .foregroundStyle(palette.accent)
        } else {
            Text("Off").foregroundStyle(palette.secondary)
        }
    }

    private func row(
        title: String,
        detail: String?,
        systemImage: String,
        @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) -> some View {
        Card(radius: 24, padding: 20) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 24)
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.text)
                Spacer()
                Group {
                    if let detail { Text(detail).foregroundStyle(palette.secondary) }
                    trailing()
                }
                .font(.system(size: 16, weight: .medium))
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.secondary.opacity(0.6))
            }
        }
        .contentShape(Rectangle())
    }
}
