import OhmKit
import SwiftUI

struct PlugDetailView: View {
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var app
    @State var model: PlugModel
    @State private var confirmingCut = false
    @State private var confirmingShutdown = false
    @State private var showingTimer = false
    @State private var showingEdit = false
    @State private var showingBIOSNote = false
    @State private var helperReach: HelperReach = .unknown
    @AppStorage("pcHelper.biosNoteShown") private var biosNoteShown = false

    enum HelperReach: Equatable { case unknown, reachable(String), unreachable }

    private var isOn: Bool { model.reading?.isOn ?? false }
    private var metering: Bool { model.device.capabilities.contains(.metering) }
    private var device: SmartDevice { model.device }
    private var canShutDown: Bool { app.canShutDownSafely(device) }
    private var shutdownStep: SafeShutdown.Step? { app.shutdowns[device.id] }
    private var shuttingDown: Bool { app.isShuttingDown(device) }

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

                if let shutdownStep {
                    ShutdownProgressCard(
                        step: shutdownStep,
                        onCancel: { app.cancelShutdown(device) },
                        onDismiss: { withAnimation(.snappy) { app.clearShutdown(device) } }
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(spacing: 10) {
                    if metering, let usage {
                        NavigationLink {
                            UsageView(device: device)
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
                    if device.powersPC, device.capabilities.isSuperset(of: [.switchable, .metering]) {
                        NavigationLink {
                            PCHelperView(device: device)
                        } label: {
                            row(title: "PC helper", detail: helperText, systemImage: "desktopcomputer")
                        }
                        .buttonStyle(.plain)
                    }
                    Button { showingEdit = true } label: {
                        row(title: "Name and type", detail: nil, systemImage: "pencil")
                    }
                    .buttonStyle(.plain)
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
                PowerCapsule(isOn: isOn, isBusy: model.isSending || model.reading == nil || shuttingDown) {
                    if model.wouldCutRunningPC {
                        confirmCut()
                    } else {
                        let turningOn = !isOn
                        Task {
                            guard await model.setPower(turningOn) else { return confirmCut() }
                            if turningOn && canShutDown && !biosNoteShown { showingBIOSNote = true }
                        }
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
                StatusPill(state: model.computerState, isOnline: model.isOnline, powersPC: device.powersPC)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .livePolling(every: LivePoll.plugScreen, id: model.device.id) {
            let error = await model.refresh()
            // Keep the home screen and menu bar in step with what this screen just saw.
            if let reading = model.reading { app.note(reading, for: device) } else if let error { app.note(error, for: device) }
            return error
        }
        .onChange(of: app.device(device.id)) { _, edited in
            if let edited { model.device = edited }
        }
        .task { await model.loadSchedules() }
        .livePolling(every: LivePoll.usage, id: usage.map(ObjectIdentifier.init)) { await usage?.refreshIfNeeded() }
        .task(id: app.helper(for: device)) { await checkHelper() }
        .onChange(of: shutdownStep) { _, step in
            // Show the plug's new state as soon as the flow ends.
            if step?.isFinished == true { Task { await model.refresh() } }
        }
        .animation(.snappy, value: shutdownStep)
        .sheet(isPresented: $showingTimer) { TimerSheet(model: model).macSheetSize(height: 480) }
        .sheet(isPresented: $showingEdit) { EditPlugSheet(device: device).macSheetSize(height: 320) }
        .refreshable { await model.refresh() }
        .confirmationDialog("The PC is still running", isPresented: $confirmingShutdown, titleVisibility: .visible) {
            Button("Shut Down PC") { app.turnPCOff(device) }
            Button("Cut Power Anyway", role: .destructive) { Task { _ = await model.setPower(false, confirmed: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ohm asks Windows to shut down, waits until the PC is off, then switches the plug off. If Windows doesn't shut down, the plug stays on.")
        }
        .alert("One-time PC setup", isPresented: $showingBIOSNote) {
            Button("OK") { biosNoteShown = true }
        } message: {
            Text("For the PC to start when the plug turns on, set \"Restore on AC Power Loss\" to \"Power On\" in its BIOS settings.")
        }
        .confirmationDialog("The PC is still running", isPresented: $confirmingCut, titleVisibility: .visible) {
            Button("Cut Power Anyway", role: .destructive) { Task { _ = await model.setPower(false, confirmed: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Switching the plug off cuts power to a running PC, which can lose unsaved work. Shut Windows down first.")
        }
    }

    private func confirmCut() {
        if canShutDown { confirmingShutdown = true } else { confirmingCut = true }
    }

    private var usage: UsageModel? { app.usage(for: model.device) }

    private func usageText(_ usage: UsageModel) -> String {
        guard let today = usage.todayKWh() else { return usage.state == .loading ? "…" : "History" }
        return "\(today.formatted(.number.precision(.fractionLength(2)))) kWh today"
    }

    private var helperText: String {
        guard app.helper(for: device) != nil else { return "Set up" }
        switch helperReach {
        case .unknown: return "…"
        case .reachable(let host): return host
        case .unreachable: return "Not reachable"
        }
    }

    /// One status call per visit, so the row can say whether the PC answers.
    private func checkHelper() async {
        guard let config = app.helper(for: device) else {
            helperReach = .unknown
            return
        }
        helperReach = .unknown
        if let status = try? await PCHelperClient(config: config).status() {
            helperReach = .reachable(status.hostname)
        } else if !Task.isCancelled {
            helperReach = .unreachable
        }
    }

    private var schedulesText: String {
        switch model.schedulesState {
        case .loading: "…"
        case .failed: "Retry"
        case .loaded:
            switch model.schedules.filter({ $0.isActive(in: model.scheduleTimeZone) }).count {
            case 0: model.schedules.isEmpty ? "Add" : "None on"
            case let n: "\(n) on"
            }
        }
    }

    @ViewBuilder private var timerDetail: some View {
        if let countdown = model.countdown {
            let now = Date()
            HStack(spacing: 6) {
                Text(countdown.turnsOn ? "On in" : "Off in")
                Text(timerInterval: now...max(now, countdown.ends), countsDown: true).monospacedDigit()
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
