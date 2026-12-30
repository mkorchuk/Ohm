import OhmKit
import SwiftUI

/// Repeating or one-off on/off times, stored on the plug, so they run with the app closed.
struct SchedulesView: View {
    @Environment(\.palette) private var palette
    let model: PlugModel

    @State private var editing: PlugSchedule?
    @State private var actionError: String?
    /// An "off" schedule of a PC's plug, waiting for the user to confirm turning it on.
    @State private var confirming: PlugSchedule?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Schedules")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.bottom, 8)
                content
                if let error = actionError ?? model.schedulesError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(palette.background.ignoresSafeArea())
        .toolbar {
            if model.schedulesState == .loaded {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Schedule", systemImage: "plus") { editing = Self.newSchedule() }
                }
            }
        }
        .task { await model.loadSchedules() }
        .refreshable {
            actionError = nil
            await model.loadSchedules()
        }
        .sheet(item: $editing) { schedule in
            ScheduleEditor(model: model, schedule: schedule).macSheetSize(height: 600)
        }
        .confirmationDialog(
            "Turn this schedule on?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible,
            presenting: confirming
        ) { schedule in
            Button("Turn On Schedule") { setEnabled(true, for: schedule) }
            Button("Cancel", role: .cancel) {}
        } message: { schedule in
            let days = ScheduleFormat.days(schedule, once: model.plugTimeZone.map { schedule.upcomingDay(in: $0) })
            Text("It cuts power to the PC at \(schedule.time) (\(days)). Make sure Windows is shut down by then.")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.schedulesState {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        case .failed(let message):
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Button("Try Again") { Task { await model.loadSchedules() } }
                }
            }
        case .loaded:
            if model.schedules.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No schedules yet")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(palette.text)
                        Text("Turn the plug on or off at set times. The plug runs them by itself, so they work with your phone off.")
                            .font(.system(size: 15))
                            .foregroundStyle(palette.secondary)
                    }
                }
            }
            // Every minute, so a one-off turns to "Done" while the list is open.
            TimelineView(.everyMinute) { _ in
                VStack(spacing: 12) {
                    ForEach(model.schedules) { row($0) }
                }
            }
            AddRow(title: "Add a schedule") { editing = Self.newSchedule() }
            if let note = model.timeZoneNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
            if model.otherScheduleCount > 0 {
                Text(model.otherScheduleCount == 1
                    ? "1 other schedule on this plug does more than turn it on or off at a set time, so Ohm leaves it alone."
                    : "\(model.otherScheduleCount) other schedules on this plug do more than turn it on or off at a set time, so Ohm leaves them alone.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
        }
    }

    private func row(_ schedule: PlugSchedule) -> some View {
        ScheduleRow(
            schedule: schedule,
            timeZone: model.scheduleTimeZone,
            isBusy: schedule.jobID.map(model.busySchedules.contains) ?? false
        ) { enabled in
            if enabled, !schedule.turnOn, model.device.powersPC {
                confirming = schedule
            } else {
                setEnabled(enabled, for: schedule)
            }
        }
        .onTapGesture { editing = schedule }
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task { actionError = await model.delete(schedule) }
            }
        }
    }

    private func setEnabled(_ isEnabled: Bool, for schedule: PlugSchedule) {
        Task { actionError = await model.setEnabled(isEnabled, for: schedule) }
    }

    static func newSchedule() -> PlugSchedule {
        PlugSchedule(hour: 8, minute: 0, weekdays: Weekday.workdays, turnOn: true)
    }
}

private struct ScheduleRow: View {
    @Environment(\.palette) private var palette
    let schedule: PlugSchedule
    let timeZone: TimeZone
    let isBusy: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        let isActive = schedule.isActive(in: timeZone)
        Card {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(schedule.time)
                        .font(.system(size: 40, weight: .semibold))
                        .tracking(-1.5)
                        .monospacedDigit()
                        .foregroundStyle(isActive ? palette.text : palette.secondary)
                    HStack(spacing: 6) {
                        Text(schedule.turnOn ? "On" : "Off")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(schedule.turnOn ? palette.accent : palette.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(schedule.turnOn ? palette.accentSoft : palette.muted, in: .capsule)
                        Text(ScheduleFormat.status(schedule, in: timeZone))
                            .font(.system(size: 15))
                            .foregroundStyle(palette.secondary)
                    }
                }
                .opacity(schedule.isPast(in: timeZone) ? 0.6 : 1)
                Spacer()
                PowerSwitch(isOn: isActive, isBusy: isBusy) { onToggle(!isActive) }
                    .accessibilityLabel("Schedule enabled")
            }
        }
        .contentShape(Rectangle())
    }
}

struct AddRow: View {
    @Environment(\.palette) private var palette
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
                .overlay {
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(palette.dashed, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Editor

struct ScheduleEditor: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let model: PlugModel
    /// As it was when the editor opened; nil for a new one.
    private let original: PlugSchedule?
    @State private var schedule: PlugSchedule
    @State private var isSaving = false
    @State private var error: String?

    private var isNew: Bool { original == nil }

    init(model: PlugModel, schedule: PlugSchedule) {
        self.model = model
        original = schedule.jobID == nil ? nil : schedule
        _schedule = State(initialValue: schedule)
    }

    /// On a fixed winter day: on the day the clocks change, today may not have the time at all.
    private var timeBinding: Binding<Date> {
        let calendar = Calendar(identifier: .gregorian)
        return Binding {
            calendar.date(from: DateComponents(
                year: 2025, month: 1, day: 15, hour: schedule.hour, minute: schedule.minute
            )) ?? Date()
        } set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            schedule.hour = parts.hour ?? 0
            schedule.minute = parts.minute ?? 0
            schedule.oneOffDay = nil // re-pick the next occurrence of the new time
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Action", selection: $schedule.turnOn) {
                        Text("Turn on").tag(true)
                        Text("Turn off").tag(false)
                    }
                    .pickerStyle(.segmented)

                    DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                        #if os(iOS)
                        .datePickerStyle(.wheel)
                        #endif
                        .labelsHidden()
                        .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Repeat")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.secondary)
                        WeekdayChips(selection: $schedule.weekdays)
                            .onChange(of: schedule.weekdays) { schedule.oneOffDay = nil }
                        Text(ScheduleFormat.days(schedule, once: model.plugTimeZone.map { schedule.upcomingDay(in: $0) }))
                            .font(.system(size: 15))
                            .foregroundStyle(palette.secondary)
                    }

                    if let note = model.timeZoneNote {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(palette.secondary)
                    }

                    if !schedule.turnOn && model.device.powersPC {
                        Label("Turning the plug off cuts power to the PC. Make sure Windows is shut down by then.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                    if let error {
                        Label(error, systemImage: "xmark.octagon.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if !isNew {
                        Button("Delete Schedule", role: .destructive) {
                            guard let original else { return }
                            Task {
                                isSaving = true
                                error = await model.delete(original)
                                isSaving = false
                                if error == nil { dismiss() }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(20)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle(isNew ? "New Schedule" : "Edit Schedule")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task {
                                isSaving = true
                                error = await model.save(schedule, replacing: original)
                                isSaving = false
                                if error == nil { dismiss() }
                            }
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

private struct WeekdayChips: View {
    @Environment(\.palette) private var palette
    @Binding var selection: Set<Weekday>

    private var ordered: [Weekday] {
        let first = Calendar.current.firstWeekday - 1 // 0 = Sunday
        return (0..<7).compactMap { Weekday(rawValue: (first + $0) % 7) }
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ordered, id: \.self) { day in
                let isOn = selection.contains(day)
                Button {
                    if isOn { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[day.rawValue])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isOn ? palette.onAccent : palette.text)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isOn ? palette.accent : palette.surface, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day.rawValue])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .animation(.snappy, value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

enum ScheduleFormat {
    /// The days, or for a one-off whether it's still to come.
    static func status(_ schedule: PlugSchedule, in timeZone: TimeZone) -> String {
        guard schedule.isPast(in: timeZone), let day = schedule.oneOffDay else {
            return days(schedule, once: schedule.oneOffDay)
        }
        // The plug leaves a one-off enabled when it runs, so a disabled one never ran.
        return "\(schedule.isEnabled ? "Done" : "Skipped"), \(text(day))"
    }

    /// - Parameter once: the day to show for a one-off.
    static func days(_ schedule: PlugSchedule, once: PlugSchedule.Day?) -> String {
        let days = schedule.weekdays
        switch days {
        case []: return once.map { "Once, \(text($0))" } ?? "Once"
        case Set(Weekday.allCases): return "Every day"
        case Weekday.workdays: return "Weekdays"
        case Weekday.weekend: return "Weekends"
        default:
            let first = Calendar.current.firstWeekday - 1
            return days
                .sorted { ($0.rawValue - first + 7) % 7 < ($1.rawValue - first + 7) % 7 }
                .map { Calendar.current.shortWeekdaySymbols[$0.rawValue] }
                .joined(separator: ", ")
        }
    }

    private static func text(_ day: PlugSchedule.Day) -> String {
        // Noon, so the clocks changing can't move it to another day.
        let parts = DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return "" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
