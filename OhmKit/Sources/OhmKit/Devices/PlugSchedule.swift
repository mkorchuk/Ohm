import Foundation

public enum Weekday: Int, CaseIterable, Sendable, Hashable, Comparable, Codable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday

    public static func < (a: Weekday, b: Weekday) -> Bool { a.rawValue < b.rawValue }

    public static let workdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekend: Set<Weekday> = [.saturday, .sunday]
}

/// A plug schedule as the app thinks of it: "turn on/off at 08:30 on weekdays".
/// It's stored on the plug, which runs it by itself.
public struct PlugSchedule: Sendable, Equatable, Identifiable {
    /// The plug's ID for it; nil until the schedule is added.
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

    public var time: String { String(format: "%02d:%02d", hour, minute) }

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
