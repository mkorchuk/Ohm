import Foundation

/// Reads and changes the schedules stored on one plug.
///
/// Before every change it reads the plug's list again. Schedules can be changed elsewhere too, and
/// the plug may give a deleted one's ID to a new one, so an old ID could point at the wrong job.
public actor PlugScheduleStore {
    public struct Contents: Sendable, Equatable {
        /// Sorted by time of day.
        public var schedules: [PlugSchedule]
        /// Jobs Ohm can't show, and never changes or deletes.
        public var otherCount: Int
        /// The time zone the schedules run in; nil if the plug has none or it couldn't be read.
        public var timeZone: TimeZone?
    }

    /// The most jobs a plug holds, of any kind.
    public static let limit = 20

    private let plug: ShellyPlug
    private let now: @Sendable () -> Date
    /// Kept once known: it hardly ever changes.
    private var timeZone: TimeZone?

    public init(plug: ShellyPlug, now: @escaping @Sendable () -> Date = { Date() }) {
        self.plug = plug
        self.now = now
    }

    public func load() async throws -> Contents {
        let jobs = try await plug.scheduleJobs()
        let schedules = jobs.compactMap(PlugSchedule.init(job:))
        return Contents(
            schedules: schedules.sorted(by: PlugSchedule.isEarlier),
            otherCount: jobs.count - schedules.count,
            timeZone: try? await plugTimeZone()
        )
    }

    /// Adds a schedule, or changes the one the user was `shown`. Returns it as the plug has it now.
    ///
    /// A one-off without a date, or with one that has passed, gets the next day its time comes up.
    public func save(_ edited: PlugSchedule, replacing shown: PlugSchedule? = nil) async throws -> PlugSchedule {
        var schedule = edited
        schedule.jobID = shown?.jobID

        let jobs = try await plug.scheduleJobs()
        if let shown {
            try check(shown, in: jobs)
        } else if jobs.count >= Self.limit {
            throw PlugScheduleError.full
        }

        if schedule.repeats {
            schedule.oneOffDay = nil
        } else {
            schedule = try await withUpcomingDay(schedule)
        }
        // A past one-off looks switched off, whatever the plug stores. Saving it means "run again".
        if let shown, shown.isPast(in: timeZone ?? .current, now: now()) { schedule.isEnabled = true }

        guard let job = schedule.job else { throw PlugScheduleError.noTimeZone }
        if shown == nil {
            schedule.jobID = try await plug.createSchedule(job)
        } else {
            try await plug.updateSchedule(job)
        }
        return schedule
    }

    /// Turns a schedule on or off. A past one-off gets a new date when it's turned on.
    public func setEnabled(_ isEnabled: Bool, for shown: PlugSchedule) async throws -> PlugSchedule {
        try check(shown, in: try await plug.scheduleJobs())
        guard let id = shown.jobID else { throw PlugScheduleError.changedElsewhere }

        var schedule = shown
        schedule.isEnabled = isEnabled
        if isEnabled, !shown.repeats { schedule = try await withUpcomingDay(schedule) }

        if schedule.oneOffDay != shown.oneOffDay, let job = schedule.job {
            try await plug.updateSchedule(job)
        } else {
            try await plug.setScheduleEnabled(isEnabled, id: id)
        }
        return schedule
    }

    public func delete(_ shown: PlugSchedule) async throws {
        let jobs = try await plug.scheduleJobs()
        guard let id = shown.jobID, jobs.contains(where: { $0.id == id }) else { return } // Already gone.
        try check(shown, in: jobs)
        try await plug.deleteSchedule(id: id)
    }

    /// Makes sure the plug's job is still the one the user was shown, except for being on or off.
    private func check(_ shown: PlugSchedule, in jobs: [ShellyScheduleJob]) throws {
        guard let job = jobs.first(where: { $0.id == shown.jobID }), var current = PlugSchedule(job: job) else {
            throw PlugScheduleError.changedElsewhere
        }
        current.isEnabled = shown.isEnabled
        guard current == shown else { throw PlugScheduleError.changedElsewhere }
    }

    /// Without the plug's time zone the date would be a guess, and it could switch on the wrong day.
    private func withUpcomingDay(_ schedule: PlugSchedule) async throws -> PlugSchedule {
        guard let timeZone = try await plugTimeZone() else { throw PlugScheduleError.noTimeZone }
        var schedule = schedule
        schedule.oneOffDay = schedule.upcomingDay(in: timeZone, now: now())
        return schedule
    }

    private func plugTimeZone() async throws -> TimeZone? {
        if timeZone == nil { timeZone = try await plug.timeZoneID().flatMap(TimeZone.init(identifier:)) }
        return timeZone
    }
}

extension PlugSchedule {
    /// Sorts by time of day. The ID keeps schedules at the same time in a fixed order.
    public static func isEarlier(_ a: PlugSchedule, _ b: PlugSchedule) -> Bool {
        (a.hour, a.minute, a.id) < (b.hour, b.minute, b.id)
    }
}

public enum PlugScheduleError: Error, Equatable, Sendable {
    case full
    case noTimeZone
    /// The job on the plug isn't the one the user was shown.
    case changedElsewhere
}

extension PlugScheduleError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .full:
            "This plug already has \(PlugScheduleStore.limit) schedules, the most it can hold. That includes finished ones and ones made outside Ohm. Delete one first."
        case .noTimeZone:
            "The plug doesn't know its time zone, so Ohm can't pick a date for a one-time schedule. Set the time zone in the plug's settings, or choose days to repeat."
        case .changedElsewhere:
            "This schedule was changed or deleted outside Ohm. Check the list and try again."
        }
    }
}
