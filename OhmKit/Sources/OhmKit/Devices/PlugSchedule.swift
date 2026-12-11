import Foundation

public enum Weekday: Int, CaseIterable, Sendable, Hashable, Comparable, Codable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday

    public static func < (a: Weekday, b: Weekday) -> Bool { a.rawValue < b.rawValue }

    public static let workdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekend: Set<Weekday> = [.saturday, .sunday]
}

/// A plug schedule as the app thinks of it: "turn on/off at 08:30 on weekdays".
/// Backed by a Tuya cloud timer whose only function is the switch.
public struct PlugSchedule: Sendable, Equatable, Identifiable {
    /// Tuya's timer ID; nil until the schedule is added.
    public var timerID: String?
    public var hour: Int
    public var minute: Int
    /// Empty means it runs once, at the next occurrence of the time.
    public var weekdays: Set<Weekday>
    public var turnOn: Bool
    public var isEnabled: Bool
    public var timeZoneID: String
    /// The date of a one-off schedule (`yyyyMMdd`), kept so an edit doesn't move it.
    public var oneOffDate: String?

    public var id: String { timerID ?? "new" }
    public var repeats: Bool { !weekdays.isEmpty }

    public init(
        timerID: String? = nil,
        hour: Int,
        minute: Int,
        weekdays: Set<Weekday> = Set(Weekday.allCases),
        turnOn: Bool,
        isEnabled: Bool = true,
        timeZoneID: String = TimeZone.current.identifier,
        oneOffDate: String? = nil
    ) {
        self.timerID = timerID
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.turnOn = turnOn
        self.isEnabled = isEnabled
        self.timeZoneID = timeZoneID
        self.oneOffDate = oneOffDate
    }

    /// Reads a Tuya timer. Returns nil for timers that do something other than
    /// set the switch (made elsewhere, e.g. in Smart Life), so the app leaves them alone.
    public init?(timer: TuyaTimer, switchCode: String = "switch_1") {
        guard timer.functions.count == 1,
              let function = timer.functions.first, function.code == switchCode,
              let turnOn = function.value.boolValue,
              let (hour, minute) = Self.parseTime(timer.time)
        else { return nil }
        let loops = Array(timer.loops ?? "0000000")
        let weekdays = Set(Weekday.allCases.filter { $0.rawValue < loops.count && loops[$0.rawValue] == "1" })
        let date = timer.date.flatMap { $0.allSatisfy { $0 == "0" } ? nil : $0 }
        self.init(
            timerID: timer.timerId,
            hour: hour,
            minute: minute,
            weekdays: weekdays,
            turnOn: turnOn,
            isEnabled: timer.enable ?? true,
            timeZoneID: timer.timezoneId.isEmpty ? TimeZone.current.identifier : timer.timezoneId,
            oneOffDate: weekdays.isEmpty ? date : nil
        )
    }

    public var time: String { String(format: "%02d:%02d", hour, minute) }

    public var loops: String {
        String(Weekday.allCases.map { weekdays.contains($0) ? "1" : "0" })
    }

    /// The Tuya timer to send. A one-off schedule needs a date: the stored one,
    /// or the next time `hh:mm` comes round after `now`.
    public func tuyaTimer(switchCode: String = "switch_1", now: Date = Date()) -> TuyaTimer {
        TuyaTimer(
            timerId: timerID,
            aliasName: turnOn ? "Ohm: on" : "Ohm: off",
            time: time,
            timezoneId: timeZoneID,
            date: repeats ? nil : (oneOffDate ?? nextOccurrenceDate(after: now)),
            loops: loops,
            functions: [TuyaCommand(code: switchCode, value: .bool(turnOn))]
        )
    }

    func nextOccurrenceDate(after now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        var day = calendar.startOfDay(for: now)
        if let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), today <= now {
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        }
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func parseTime(_ text: String) -> (Int, Int)? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return (h, m)
    }
}
