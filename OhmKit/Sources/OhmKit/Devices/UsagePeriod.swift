import Foundation

/// A calendar day, week, month or year that the usage charts show.
///
/// Its bounds come from `calendar`, whose time zone is the home's (Home Assistant's), so a day
/// around a clock change really has 23 or 25 hours.
public struct UsagePeriod: Sendable, Hashable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case day, week, month, year
        public var id: Self { self }

        fileprivate var component: Calendar.Component {
            switch self {
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }

        /// The period one bar of this chart stands for; nil for hours, which have no chart of their own.
        public var opens: Kind? {
            switch self {
            case .day: nil
            case .week, .month: .day
            case .year: .month
            }
        }
    }

    public let kind: Kind
    /// From the period's first moment up to (not including) the next period's.
    public let interval: DateInterval
    public let calendar: Calendar

    public init(_ kind: Kind, containing date: Date, calendar: Calendar) {
        self.kind = kind
        self.calendar = calendar
        interval = calendar.dateInterval(of: kind.component, for: date) ?? DateInterval(start: date, duration: 0)
    }

    public func contains(_ date: Date) -> Bool { interval.start <= date && date < interval.end }

    // MARK: Moving around

    /// The period before, or nil if everything in it is older than the first recorded data.
    public func previous(firstData: Date?) -> UsagePeriod? {
        guard let firstData, firstData < interval.start else { return nil }
        return UsagePeriod(kind, containing: interval.start.addingTimeInterval(-1), calendar: calendar)
    }

    /// The period after, or nil if this is the current one.
    public func next(now: Date) -> UsagePeriod? {
        guard interval.end <= now else { return nil }
        return UsagePeriod(kind, containing: interval.end, calendar: calendar)
    }

    /// What to show when switching to another kind: around the selected bar if there is one,
    /// today if this period includes it, or else where this period (or the data) begins.
    public func switched(to kind: Kind, selected: Date?, firstData: Date?, now: Date) -> UsagePeriod {
        let start = max(interval.start, min(firstData ?? .distantPast, now))
        let date = selected ?? (contains(now) ? now : start)
        return UsagePeriod(kind, containing: date, calendar: calendar)
    }

    // MARK: Bars

    /// The hours, days or months the period's bars stand for, oldest first.
    public var buckets: [DateInterval] {
        var buckets: [DateInterval] = []
        var start = interval.start
        while start < interval.end {
            // Hours are counted, not asked from the calendar: the hour repeated in autumn is two bars.
            let end = switch kind {
            case .day: start.addingTimeInterval(3600)
            case .week, .month: calendar.dateInterval(of: .day, for: start)?.end
            case .year: calendar.dateInterval(of: .month, for: start)?.end
            }
            guard let end, end > start else { break }
            buckets.append(DateInterval(start: start, end: min(end, interval.end)))
            start = end
        }
        return buckets
    }

    // MARK: Titles

    /// "Today", "Mon, Dec 28", "This week", "Dec 14 – 20", "December 2026", "2026".
    public func title(now: Date) -> String {
        let sameYear = calendar.isDate(interval.start, equalTo: now, toGranularity: .year)
        let style = calendar.dateStyle
        switch kind {
        case .day:
            if contains(now) { return "Today" }
            if UsagePeriod(.day, containing: now, calendar: calendar).interval.start == interval.end { return "Yesterday" }
            let day = style.weekday(.abbreviated).day().month(.abbreviated)
            return interval.start.formatted(sameYear ? day : day.year())
        case .week:
            if contains(now) { return "This week" }
            if UsagePeriod(.week, containing: now, calendar: calendar).interval.start == interval.end { return "Last week" }
            let range = Date.IntervalFormatStyle(
                locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone
            ).day().month(.abbreviated)
            return (sameYear ? range : range.year()).format(interval.start..<interval.end.addingTimeInterval(-1))
        case .month: return interval.start.formatted(style.month(.wide).year())
        case .year: return interval.start.formatted(style.year())
        }
    }
}

extension Calendar {
    /// An empty date format in this calendar's time zone and locale; add the fields to show.
    public var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: locale ?? .current, calendar: self, timeZone: timeZone)
    }
}
