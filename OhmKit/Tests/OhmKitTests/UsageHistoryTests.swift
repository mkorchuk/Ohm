import Foundation
import Testing
@testable import OhmKit

@Suite struct UsageHistoryTests {
    let calendar = Calendar.warsaw

    func period(_ kind: UsagePeriod.Kind, _ date: Date) -> UsagePeriod { UsagePeriod(kind, containing: date, calendar: calendar) }

    /// `count` hours of `kWh` each.
    func hours(from start: Date, _ count: Int, kWh: Double) -> [EnergySample] {
        (0..<count).map { EnergySample(start: start.addingTimeInterval(Double($0) * 3600), kWh: kWh) }
    }

    func fiveMinutes(from start: Date, _ count: Int, kWh: Double) -> [EnergySample] {
        (0..<count).map { EnergySample(start: start.addingTimeInterval(Double($0) * 300), kWh: kWh) }
    }

    func power(from start: Date, _ count: Int, watts: Double, peak: Double? = nil) -> [PowerSample] {
        (0..<count).map {
            let start = start.addingTimeInterval(Double($0) * 300)
            return PowerSample(start: start, end: start.addingTimeInterval(300), watts: watts, peakWatts: peak)
        }
    }

    func add(_ samples: [PowerSample], to history: inout UsageHistory) {
        history.merge(power: samples, from: calendar.startOfDay(for: samples[0].start), checkedTo: samples.last!.end,
                      keepingFrom: .distantPast, calendar: calendar)
    }

    // MARK: Energy

    @Test func anHourIsNeverCountedTwice() {
        let ten = Date.warsaw(2027, 1, 5, 10), day = period(.day, ten)
        var history = UsageHistory()
        history.merge(hours: hours(from: ten, 1, kWh: 0.12))
        // The hour that's already there, and the current one.
        history.merge(recentEnergy: fiveMinutes(from: ten, 18, kWh: 0.01))
        #expect(history.recentEnergy.count == 6)
        #expect(abs(history.energyUsed(in: day.interval)! - 0.18) < 1e-9)

        // The current hour's own row appears and replaces its 5-minute rows.
        history.merge(hours: hours(from: .warsaw(2027, 1, 5, 11), 1, kWh: 0.125))
        #expect(history.recentEnergy.isEmpty)
        #expect(abs(history.energyUsed(in: day.interval)! - 0.245) < 1e-9)
    }

    @Test func hoursWithoutTheirRowUseFiveMinuteOnes() {
        // 10:00's hourly row is late: both it and the current hour come from 5-minute rows.
        let nine = Date.warsaw(2027, 1, 5, 9)
        var history = UsageHistory()
        history.merge(hours: hours(from: nine, 1, kWh: 0.1))
        history.merge(recentEnergy: fiveMinutes(from: .warsaw(2027, 1, 5, 10), 15, kWh: 0.01))
        let buckets = history.energyBuckets(for: period(.day, nine))
        #expect(buckets[8].kWh == nil)
        #expect(buckets[9].kWh == 0.1)
        #expect(abs(buckets[10].kWh! - 0.12) < 1e-9)
        #expect(abs(buckets[11].kWh! - 0.03) < 1e-9)
        #expect(buckets[12].kWh == nil)
    }

    @Test func aRepeatedHourIsTwoBars() {
        let day = period(.day, .warsaw(2027, 10, 31))
        var history = UsageHistory()
        history.merge(hours: hours(from: day.interval.start.addingTimeInterval(-3600), 27, kWh: 0.1))
        let buckets = history.energyBuckets(for: day)
        #expect(buckets.count == 25)
        #expect(buckets.allSatisfy { $0.kWh == 0.1 })
        #expect(abs(history.energyUsed(in: day.interval)! - 2.5) < 1e-9)
    }

    @Test func monthAndYearTotalsFollowTheHomesMonths() {
        var history = UsageHistory()
        // Every hour of 2027, plus the hours on both sides, which belong to other years.
        let start = Date.warsaw(2027, 1, 1).addingTimeInterval(-3600)
        history.merge(hours: hours(from: start, 8762, kWh: 0.1))
        #expect(abs(history.energyUsed(in: period(.year, .warsaw(2027, 6, 1)).interval)! - 876) < 1e-6)
        #expect(abs(history.energyUsed(in: period(.month, .warsaw(2027, 3, 1)).interval)! - 74.3) < 1e-6) // 31 days, an hour short

        let bars = history.energyBuckets(for: period(.year, .warsaw(2027, 6, 1)))
        #expect(bars.count == 12)
        #expect(abs(bars[9].kWh! - 74.5) < 1e-6) // October has an hour more.
        #expect(abs(bars.compactMap(\.kWh).reduce(0, +) - 876) < 1e-6)
    }

    @Test func nothingRecordedIsNotZero() {
        var history = UsageHistory()
        let day = period(.day, .warsaw(2027, 1, 5))
        #expect(history.isEmpty)
        #expect(history.energyUsed(in: day.interval) == nil)
        history.merge(hours: hours(from: day.interval.start, 1, kWh: 0))
        #expect(history.energyUsed(in: day.interval) == 0)
        #expect(history.firstDate == day.interval.start)
    }

    // MARK: Summaries

    @Test func summarizesTheTimeThePCWasOn() {
        let noon = Date.warsaw(2027, 1, 5, 12)
        var history = UsageHistory()
        // An hour at 100 W, half an hour on standby, half an hour at 200 W.
        add(power(from: noon, 12, watts: 100, peak: 140) + power(from: noon.addingTimeInterval(3600), 6, watts: 14.9)
            + power(from: noon.addingTimeInterval(5400), 6, watts: 200, peak: 260), to: &history)
        let stats = history.stats(for: period(.day, noon))
        #expect(stats.onTime == 5400)
        #expect(abs(stats.averageWattsWhileOn! - 400.0 / 3) < 1e-9)
        #expect(stats.peakWatts == 260)
        #expect(history.days[0].covered == 7200)
        #expect(stats.totalKWh == nil)
    }

    @Test func gapsAreNeitherOnNorOff() {
        let noon = Date.warsaw(2027, 1, 5, 12)
        var history = UsageHistory()
        add(power(from: noon, 2, watts: 100) + power(from: noon.addingTimeInterval(7200), 1, watts: 50), to: &history)
        let stats = history.stats(for: period(.day, noon))
        #expect(stats.onTime == 900)
        #expect(abs(stats.averageWattsWhileOn! - 250.0 / 3) < 1e-9)
        #expect(history.days[0].covered == 900)
    }

    @Test func aPlugThatWasNeverOnHasATimeButNoAverage() {
        let noon = Date.warsaw(2027, 1, 5, 12)
        var history = UsageHistory()
        add(power(from: noon, 12, watts: 0), to: &history)
        let stats = history.stats(for: period(.day, noon))
        #expect(stats.onTime == 0)
        #expect(stats.averageWattsWhileOn == nil)
        #expect(stats.peakWatts == 0)
    }

    @Test func periodsWithoutSummariesHaveNoFigures() {
        var history = UsageHistory()
        history.merge(hours: hours(from: .warsaw(2027, 1, 5), 24, kWh: 0.1))
        let stats = history.stats(for: period(.month, .warsaw(2027, 1, 5)))
        #expect(stats.totalKWh != nil)
        #expect(stats.averageWattsWhileOn == nil)
        #expect(stats.peakWatts == nil)
        #expect(stats.onTime == nil)
        #expect(!stats.isPartial)
    }

    @Test func longerPeriodsWeighDaysByTimeOnAndSayWhenSomeAreMissing() {
        let monday = Date.warsaw(2027, 1, 4), tuesday = Date.warsaw(2027, 1, 5)
        var history = UsageHistory()
        history.merge(hours: hours(from: monday, 48, kWh: 0.1))
        add(power(from: monday, 288, watts: 100), to: &history)
        let week = period(.week, monday)
        #expect(history.stats(for: week).isPartial)

        add(power(from: tuesday, 144, watts: 0) + power(from: .warsaw(2027, 1, 5, 12), 144, watts: 250, peak: 300), to: &history)
        let stats = history.stats(for: week)
        #expect(!stats.isPartial)
        #expect(stats.onTime == 129_600.0)
        #expect(abs(stats.averageWattsWhileOn! - 150) < 1e-9)
        #expect(stats.peakWatts == 300)
        #expect(history.stats(for: period(.year, monday)).onTime == 129_600.0)
        #expect(history.stats(for: period(.month, .warsaw(2026, 12, 31))).onTime == nil)
    }

    @Test func lateEveningBelongsToTheHomesDay() {
        // 00:30 in Warsaw is still the day before in UTC.
        var history = UsageHistory()
        add(power(from: .warsaw(2027, 1, 4, 23, 30), 12, watts: 100), to: &history)
        #expect(history.days.map(\.start) == [.warsaw(2027, 1, 4), .warsaw(2027, 1, 5)])
        #expect(history.days.map(\.onTime) == [1800, 1800])
    }

    @Test func droppedSamplesDontShrinkASummary() {
        let day = Date.warsaw(2027, 1, 5)
        var history = UsageHistory()
        history.merge(power: power(from: day, 288, watts: 100), from: day, checkedTo: .warsaw(2027, 1, 6),
                      keepingFrom: .warsaw(2027, 1, 6), calendar: calendar)
        #expect(history.power.isEmpty)
        #expect(history.power(on: period(.day, day).interval) == nil)
        add(power(from: .warsaw(2027, 1, 5, 23), 12, watts: 500), to: &history)
        #expect(history.days[0].covered == 86_400)
    }

    @Test func movingHomeKeepsSummariesAndStartsPowerOver() {
        var history = UsageHistory()
        history.use(calendar)
        add(power(from: .warsaw(2027, 1, 5), 288, watts: 100), to: &history)
        history.use(calendar)
        #expect(history.powerCheckedTo != nil)

        var london = calendar
        london.timeZone = TimeZone(identifier: "Europe/London")!
        history.use(london)
        #expect(history.days.map(\.start) == [london.startOfDay(for: .warsaw(2027, 1, 5, 12))])
        #expect(history.power.isEmpty)
        #expect(history.powerCheckedTo == nil)
    }

    // MARK: Power curve

    @Test func theCurveBreaksAtGaps() {
        let noon = Date.warsaw(2027, 1, 5, 12)
        let samples = power(from: noon, 2, watts: 100) + power(from: noon.addingTimeInterval(3600), 1, watts: 50)
        let stretches = samples.stretches
        #expect(stretches.count == 2)
        #expect(stretches[0].points.map { $0.date.timeIntervalSince(noon) } == [0, 150, 450, 600])
        #expect(stretches[1].points.map { $0.date.timeIntervalSince(noon) } == [3600, 3750, 3900])
        #expect(stretches[1].points.allSatisfy { $0.watts == 50 })
        #expect([PowerSample]().stretches.isEmpty)
    }

    @Test func scrubbingFindsTheSampleUnderTheFinger() {
        let noon = Date.warsaw(2027, 1, 5, 12)
        let samples = power(from: noon, 2, watts: 100) + power(from: noon.addingTimeInterval(3600), 1, watts: 50)
        #expect(samples.sample(at: noon) == samples[0])
        #expect(samples.sample(at: noon.addingTimeInterval(299)) == samples[0])
        #expect(samples.sample(at: noon.addingTimeInterval(300)) == samples[1])
        #expect(samples.sample(at: noon.addingTimeInterval(1800)) == nil)
        #expect(samples.sample(at: noon.addingTimeInterval(-60)) == samples[0])
        #expect(samples.sample(at: noon.addingTimeInterval(9999)) == samples[2])
        #expect([PowerSample]().sample(at: noon) == nil)
    }
}
