import Foundation
import Synchronization
import Testing
@testable import OhmKit

@Suite struct CallBudgetTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func periodStartsOnTheResetDay() {
        let budget = CallBudget(resetDay: 11)
        let afterReset = budget.period(containing: date(2026, 12, 15), calendar: calendar)
        #expect(afterReset.start == date(2026, 12, 11, 0))
        #expect(afterReset.end == date(2027, 1, 11, 0))

        let beforeReset = budget.period(containing: date(2027, 1, 5), calendar: calendar)
        #expect(beforeReset.start == date(2026, 12, 11, 0))

        let onReset = budget.period(containing: date(2027, 1, 11, 0), calendar: calendar)
        #expect(onReset.start == date(2027, 1, 11, 0))
    }

    @Test func resetDayIsClampedToDaysEveryMonthHas() {
        #expect(CallBudget(resetDay: 31).resetDay == 28)
        #expect(CallBudget(resetDay: 0).resetDay == 1)
    }

    @Test func countsRollOverWithThePeriod() {
        var budget = CallBudget(resetDay: 11)
        budget.record(at: date(2026, 12, 20), calendar: calendar)
        budget.record(4, at: date(2026, 12, 21), calendar: calendar)
        #expect(budget.used(at: date(2026, 12, 22), calendar: calendar) == 5)
        #expect(budget.used(at: date(2027, 1, 12), calendar: calendar) == 0)

        budget.record(at: date(2027, 1, 12), calendar: calendar)
        #expect(budget.used(at: date(2027, 1, 12), calendar: calendar) == 1)
    }

    @Test func changingTheResetDayKeepsTheCount() {
        var budget = CallBudget(resetDay: 1)
        budget.record(500, at: date(2026, 12, 15), calendar: calendar)
        budget.changeResetDay(to: 11, at: date(2026, 12, 15), calendar: calendar)
        #expect(budget.resetDay == 11)
        #expect(budget.used(at: date(2026, 12, 15), calendar: calendar) == 500)
        #expect(budget.used(at: date(2027, 1, 11), calendar: calendar) == 0)
        budget.changeResetDay(to: 40, at: date(2026, 12, 15), calendar: calendar)
        #expect(budget.resetDay == 28)
    }

    @Test func onPaceKeepsNormalIntervals() {
        var budget = CallBudget(monthlyLimit: 31_000, resetDay: 1)  // 1,000 a day in January
        #expect(budget.stretch(at: date(2027, 1, 1), calendar: calendar) == 1)
        budget.record(9_000, at: date(2027, 1, 11, 0), calendar: calendar)  // under 10 days' worth
        #expect(budget.stretch(at: date(2027, 1, 11, 0), calendar: calendar) == 1)
    }

    @Test func runningAheadStretchesPolling() throws {
        var budget = CallBudget(monthlyLimit: 31_000, resetDay: 1)
        // 4 days in, 16,000 used: 15,000 left for 27 days, against 1,000 a day even pace.
        budget.record(16_000, at: date(2027, 1, 5, 0), calendar: calendar)
        let stretch = try #require(budget.stretch(at: date(2027, 1, 5, 0), calendar: calendar))
        #expect(abs(stretch - 27.0 / 15.0) < 0.001)
    }

    @Test func justAboveTheReservePollingIsMuchSlower() throws {
        var budget = CallBudget(monthlyLimit: 31_000, resetDay: 1)
        // 1,000 left (the reserve is 930) for 30 days, against 1,000 a day even pace.
        budget.record(30_000, at: date(2027, 1, 2, 0), calendar: calendar)
        let stretch = try #require(budget.stretch(at: date(2027, 1, 2, 0), calendar: calendar))
        #expect(abs(stretch - 30) < 0.001)
    }

    @Test func pollingStopsWhenOnlyTheReserveIsLeft() {
        var budget = CallBudget(monthlyLimit: 10_000, resetDay: 1)
        budget.record(9_700, at: date(2027, 1, 20), calendar: calendar)
        #expect(budget.stretch(at: date(2027, 1, 20), calendar: calendar) == nil)
        // A new period starts fresh.
        #expect(budget.stretch(at: date(2027, 2, 1), calendar: calendar) == 1)
    }

    @Test func countingTransportReportsEveryRequest() async throws {
        final class Counter: Sendable {
            private let value = Mutex(0)
            func increment() { value.withLock { $0 += 1 } }
            var count: Int { value.withLock { $0 } }
        }
        let counter = Counter()
        let mock = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            "/v1.0/devices/\(Fixtures.deviceID)/status": [Fixtures.status],
        ])
        let client = TuyaClient(
            credentials: Fixtures.credentials,
            transport: CountingTransport(mock) { counter.increment() },
            now: { Fixtures.start },
            nonce: { "abc123" }
        )
        _ = try await client.deviceStatus(Fixtures.deviceID)
        #expect(counter.count == 2)  // the token, then the status
    }
}
