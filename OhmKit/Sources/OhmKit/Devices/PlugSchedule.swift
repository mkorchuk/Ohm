import Foundation

public enum Weekday: Int, CaseIterable, Sendable, Hashable, Comparable, Codable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday

    public static func < (a: Weekday, b: Weekday) -> Bool { a.rawValue < b.rawValue }

    public static let workdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekend: Set<Weekday> = [.saturday, .sunday]
}

/// A plug schedule as the app thinks of it: "turn on/off at 08:30 on weekdays".
/// It's stored on the plug, which runs it by itself, in the plug's own time zone.
public struct PlugSchedule: Sendable, Equatable, Identifiable {
    /// A calendar date without a time zone.
    public struct Day: Sendable, Hashable {
        public var year: Int
        public var month: Int
        public var day: Int

        public init(year: Int, month: Int, day: Int) {
            self.year = year
            self.month = month
            self.day = day
        }
    }

    /// The plug's ID for it; nil until the schedule is added.
    public var jobID: Int?
    public var hour: Int
    public var minute: Int
    /// Empty means it runs once, on `oneOffDay`.
    public var weekdays: Set<Weekday>
    public var turnOn: Bool
    /// What the plug stores. A one-off stays enabled after it ran, so check `isActive` too.
    public var isEnabled: Bool
    /// The date of a one-off. Nil means the next time the clock shows `time`, picked when it's saved.
    public var oneOffDay: Day?

    public var id: Int { jobID ?? -1 }
    public var repeats: Bool { !weekdays.isEmpty }

    public init(
        jobID: Int? = nil,
        hour: Int,
        minute: Int,
        weekdays: Set<Weekday> = Set(Weekday.allCases),
        turnOn: Bool,
        isEnabled: Bool = true,
        oneOffDay: Day? = nil
    ) {
        self.jobID = jobID
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.turnOn = turnOn
        self.isEnabled = isEnabled
        self.oneOffDay = oneOffDay
    }

    public var time: String { String(format: "%02d:%02d", hour, minute) }

    /// A one-off whose time has come and gone. The plug keeps it, but it won't run again.
    public func isPast(in timeZone: TimeZone, now: Date = Date()) -> Bool {
        guard !repeats, let oneOffDay else { return false }
        return Self.date(oneOffDay, hour, minute, in: timeZone).map { $0 <= now } ?? false
    }

    /// Enabled and still going to run.
    public func isActive(in timeZone: TimeZone, now: Date = Date()) -> Bool {
        isEnabled && !isPast(in: timeZone, now: now)
    }

    /// The day a one-off runs if it's saved now: its own date while that's ahead, otherwise the
    /// next day the clock shows its time.
    public func upcomingDay(in timeZone: TimeZone, now: Date = Date()) -> Day {
        if let oneOffDay, !isPast(in: timeZone, now: now) { return oneOffDay }
        let calendar = Self.calendar(timeZone)
        let days = (0...7).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return Day(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
        }
        return days.first { day in
            guard let date = Self.date(day, hour, minute, in: timeZone), date > now else { return false }
            // When the clocks go forward an hour is missing, and the plug could skip a time in it.
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return parts.hour == hour && parts.minute == minute
        } ?? days[1]
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func date(_ day: Day, _ hour: Int, _ minute: Int, in timeZone: TimeZone) -> Date? {
        calendar(timeZone).date(from: DateComponents(
            year: day.year, month: day.month, day: day.day, hour: hour, minute: minute
        ))
    }
}

extension TimeZone {
    /// Whether both zones show the same time all through the coming year, whatever they're called.
    public func matches(_ other: TimeZone, from now: Date = Date()) -> Bool {
        (0...52).allSatisfy { week in
            let date = now.addingTimeInterval(Double(week) * 7 * 86_400)
            return secondsFromGMT(for: date) == other.secondsFromGMT(for: date)
        }
    }
}

// MARK: - The plug's format

extension PlugSchedule {
    /// Reads a job from the plug. Nil if Ohm couldn't write back exactly what the job does;
    /// such a job isn't Ohm's to change or delete.
    public init?(job: ShellyScheduleJob) {
        guard job.calls.count == 1, let call = job.calls.first,
              call.method.lowercased() == "switch.set",
              case .object(let params)? = call.params,
              Set(params.keys) == ["id", "on"], // `toggle_after`, for one, makes it more than on or off
              params["id"]?.intValue == 0,
              let turnOn = params["on"]?.boolValue,
              let timing = Timespec(job.timespec) else { return nil }
        self.init(
            jobID: job.id, hour: timing.hour, minute: timing.minute, weekdays: timing.weekdays,
            turnOn: turnOn, isEnabled: job.enable, oneOffDay: timing.day
        )
    }

    /// The job to store on the plug. Nil for a one-off that has no date yet.
    public var job: ShellyScheduleJob? {
        guard repeats || oneOffDay != nil else { return nil }
        return ShellyScheduleJob(
            id: jobID ?? 0,
            enable: isEnabled,
            timespec: Timespec(hour: hour, minute: minute, weekdays: weekdays, day: repeats ? nil : oneOffDay).text,
            calls: [.init(method: "Switch.Set", params: ["id": 0, "on": .bool(turnOn)])]
        )
    }
}

/// The two kinds of plug timing Ohm understands: weekly, and once on a date.
///
/// The plug's format is `[second] minute hour day month weekday [year]`. It has no "run once",
/// so a one-off names its day, month and year.
struct Timespec: Equatable {
    var hour: Int
    var minute: Int
    /// Empty for a one-off.
    var weekdays: Set<Weekday>
    var day: PlugSchedule.Day?

    private static let weekdayNames = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
    private static let monthNames = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    init(hour: Int, minute: Int, weekdays: Set<Weekday>, day: PlugSchedule.Day?) {
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.day = day
    }

    var text: String {
        if let day { return "0 \(minute) \(hour) \(day.day) \(day.month) * \(day.year)" }
        let days = weekdays.count == Weekday.allCases.count
            ? "*" : weekdays.sorted().map { Self.weekdayNames[$0.rawValue] }.joined(separator: ",")
        return "0 \(minute) \(hour) * * \(days)"
    }

    /// Nil for anything that isn't plainly one of the two kinds, such as `@sunrise`, seconds,
    /// several times a day, or a date without a year (that one repeats every year).
    init?(_ text: String) {
        var fields = text.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if fields.count == 5 { fields.insert("0", at: 0) }
        if fields.count == 6 { fields.append("*") }
        guard fields.count == 7,
              Self.number(fields[0], in: 0...59) == 0,
              let minute = Self.number(fields[1], in: 0...59),
              let hour = Self.number(fields[2], in: 0...23) else { return nil }
        let (dayField, monthField, weekdayField, yearField) = (fields[3], fields[4], fields[5], fields[6])
        let anyDay = dayField == "*" || dayField == "?"

        if anyDay, monthField == "*", yearField == "*" {
            guard let weekdays = Self.weekdays(weekdayField) else { return nil }
            self.init(hour: hour, minute: minute, weekdays: weekdays, day: nil)
        } else {
            guard weekdayField == "*" || weekdayField == "?",
                  let year = Self.number(yearField, in: 1970...9999),
                  let month = Self.monthNames.firstIndex(of: monthField).map({ $0 + 1 })
                    ?? Self.number(monthField, in: 1...12),
                  let day = Self.number(dayField, in: 1...31),
                  DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day).isValidDate
            else { return nil }
            self.init(hour: hour, minute: minute, weekdays: [], day: .init(year: year, month: month, day: day))
        }
    }

    /// Digits only: `Int` alone would also take `+5` and `-0`.
    private static func number(_ text: String, in range: ClosedRange<Int>) -> Int? {
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(text), range.contains(value) else { return nil }
        return value
    }

    /// A list of days, ranges (which may wrap, like `FRI-MON`) and steps (`*/2`, `1-5/2`).
    private static func weekdays(_ field: String) -> Set<Weekday>? {
        var result: Set<Weekday> = []
        for item in field.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = item.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count <= 2 else { return nil }
            var step = 1
            if parts.count == 2 {
                guard let value = number(parts[1], in: 1...7) else { return nil }
                step = value
            }

            let first: Int, last: Int
            if parts[0] == "*" || parts[0] == "?" {
                (first, last) = (0, 6)
            } else {
                let ends = parts[0].split(separator: "-", omittingEmptySubsequences: false).map { weekday(String($0)) }
                guard ends.count <= 2, let start = ends[0], let end = ends[ends.count - 1] else { return nil }
                (first, last) = (start, end < start ? end + 7 : end)
                // Cron flavors disagree about a step on a single day or a wrapping range.
                if step > 1, ends.count == 1 || end < start { return nil }
            }
            for value in stride(from: first, through: last, by: step) {
                result.insert(Weekday(rawValue: value % 7)!)
            }
        }
        return result
    }

    private static func weekday(_ text: String) -> Int? {
        weekdayNames.firstIndex(of: text) ?? number(text, in: 0...7)
    }
}
