import Foundation
import Testing
@testable import OhmKit

@Suite struct UsagePeriodTests {
    let calendar = Calendar.warsaw

    @Test(arguments: [(3, 28, 23), (10, 31, 25), (6, 1, 24)])
    func daysFollowClockChanges(month: Int, day: Int, hours: Int) {
        let period = UsagePeriod(.day, containing: .warsaw(2027, month, day, 12), calendar: calendar)
        #expect(period.interval.duration == Double(hours) * 3600)
        #expect(period.buckets.count == hours)
        #expect(period.buckets.allSatisfy { $0.duration == 3600 })
        #expect(period.buckets.last?.end == period.interval.end)
    }

    @Test func barsOfLongerPeriodsAreDaysAndMonths() {
        let march = UsagePeriod(.month, containing: .warsaw(2027, 3, 10), calendar: calendar)
        #expect(march.buckets.count == 31)
        #expect(march.buckets[27].duration == 23 * 3600)
        #expect(march.buckets[28].start == .warsaw(2027, 3, 29))

        let year = UsagePeriod(.year, containing: .warsaw(2027, 3, 10), calendar: calendar)
        #expect(year.buckets.map(\.start) == (1...12).map { .warsaw(2027, $0, 1) })

        let week = UsagePeriod(.week, containing: .warsaw(2026, 12, 30), calendar: calendar)
        #expect(week.interval == DateInterval(start: .warsaw(2026, 12, 28), end: .warsaw(2027, 1, 4)))
        #expect(week.buckets.count == 7)
    }

    @Test func weeksStartOnTheUsersFirstWeekday() {
        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1
        let week = UsagePeriod(.week, containing: .warsaw(2026, 12, 30), calendar: sundayFirst)
        #expect(week.interval.start == .warsaw(2026, 12, 27))
    }

    @Test(arguments: UsagePeriod.Kind.allCases)
    func movesBothWaysAndStopsAtTheEnds(kind: UsagePeriod.Kind) throws {
        let now = Date.warsaw(2028, 2, 10, 15)
        let current = UsagePeriod(kind, containing: now, calendar: calendar)
        #expect(current.next(now: now) == nil)

        let before = try #require(current.previous(firstData: .warsaw(2026, 12, 30)))
        #expect(before.interval.end == current.interval.start)
        #expect(before.next(now: now) == current)

        let first = UsagePeriod(kind, containing: .warsaw(2026, 12, 30, 9), calendar: calendar)
        #expect(first.previous(firstData: .warsaw(2026, 12, 30, 9)) == nil)
        #expect(current.previous(firstData: nil) == nil)
    }

    @Test func aPeriodIsOverExactlyAtMidnight() {
        let day = UsagePeriod(.day, containing: .warsaw(2027, 1, 5), calendar: calendar)
        #expect(day.next(now: .warsaw(2027, 1, 5, 23)) == nil)
        #expect(day.next(now: .warsaw(2027, 1, 6))?.interval.start == .warsaw(2027, 1, 6))
        #expect(!day.contains(.warsaw(2027, 1, 6)))
    }

    @Test func barsOpenTheNextSmallerPeriod() {
        #expect(UsagePeriod.Kind.year.opens == .month)
        #expect(UsagePeriod.Kind.month.opens == .day)
        #expect(UsagePeriod.Kind.week.opens == .day)
        #expect(UsagePeriod.Kind.day.opens == nil)
    }

    @Test func switchingKindsKeepsYourPlace() {
        let now = Date.warsaw(2027, 3, 10, 15), first = Date.warsaw(2026, 12, 30, 9)
        func start(_ period: UsagePeriod, _ kind: UsagePeriod.Kind, selected: Date? = nil) -> Date {
            period.switched(to: kind, selected: selected, firstData: first, now: now).interval.start
        }
        let march = UsagePeriod(.month, containing: now, calendar: calendar)
        let february = UsagePeriod(.month, containing: .warsaw(2027, 2, 1), calendar: calendar)
        let december = UsagePeriod(.month, containing: .warsaw(2026, 12, 1), calendar: calendar)
        #expect(start(march, .day) == .warsaw(2027, 3, 10))
        #expect(start(march, .day, selected: .warsaw(2027, 3, 4)) == .warsaw(2027, 3, 4))
        #expect(start(february, .day) == .warsaw(2027, 2, 1))
        #expect(start(february, .year) == .warsaw(2027, 1, 1))
        #expect(start(december, .day) == .warsaw(2026, 12, 30)) // Not the empty 1st.
    }

    @Test func titles() {
        let now = Date.warsaw(2026, 12, 30, 0) // Still the 29th in UTC.
        func title(_ kind: UsagePeriod.Kind, _ date: Date, now: Date = now) -> String {
            UsagePeriod(kind, containing: date, calendar: calendar).title(now: now)
        }
        #expect(title(.day, now) == "Today")
        #expect(title(.day, .warsaw(2026, 12, 29)) == "Yesterday")
        #expect(title(.day, .warsaw(2026, 12, 28)) == "Mon, Dec 28")
        #expect(title(.day, .warsaw(2026, 12, 28), now: .warsaw(2027, 2, 1)) == "Mon, Dec 28, 2026")
        #expect(title(.week, now) == "This week")
        #expect(title(.week, .warsaw(2026, 12, 21)) == "Last week")
        #expect(title(.week, .warsaw(2026, 12, 14)).contains("14"))
        #expect(title(.week, .warsaw(2026, 12, 14)).contains("20"))
        #expect(title(.month, now) == "December 2026")
        #expect(title(.year, now) == "2026")
    }
}

extension Calendar {
    static let warsaw: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 2
        return calendar
    }()
}

extension Date {
    static func warsaw(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        Calendar.warsaw.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
}
