import Foundation
import Testing
@testable import OhmKit

@Suite struct UsageHistoryTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// 2026-12-11 00:00:00 UTC
    let midnight = Date(timeIntervalSince1970: 1_796_947_200)

    func at(_ hour: Int, _ minute: Int = 0) -> Date { midnight.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60)) }

    @Test func mergeDeduplicatesByDateAndKeepsOrder() {
        var history = UsageHistory(power: [PowerSample(date: at(2), watts: 10), PowerSample(date: at(1), watts: 5)])
        history.merge(UsageHistory(power: [PowerSample(date: at(2), watts: 10), PowerSample(date: at(3), watts: 7)]))
        #expect(history.power.map(\.date) == [at(1), at(2), at(3)])
    }

    @Test func pruneDropsOldSamples() {
        var history = UsageHistory(
            power: [PowerSample(date: at(1), watts: 1), PowerSample(date: at(5), watts: 1)],
            energy: [EnergySample(date: at(1), kWh: 1), EnergySample(date: at(5), kWh: 1)]
        )
        history.prune(powerBefore: at(3), energyBefore: at(0))
        #expect(history.power.count == 1)
        #expect(history.energy.count == 2)
    }

    @Test func bucketsEnergyByHourIncludingEmptyHours() {
        let history = UsageHistory(energy: [
            EnergySample(date: at(1, 0), kWh: 0.05),   // period ending exactly 01:00 → hour 0
            EnergySample(date: at(1, 30), kWh: 0.04),  // hour 1
            EnergySample(date: at(2, 0), kWh: 0.06),   // hour 1
            EnergySample(date: at(5, 10), kWh: 0.02),  // outside the interval
        ])
        let buckets = history.energyBuckets(by: .hour, in: DateInterval(start: midnight, end: at(4)), calendar: calendar)
        #expect(buckets.map(\.start) == [at(0), at(1), at(2), at(3)])
        #expect(buckets.map { ($0.kWh * 1000).rounded() } == [50, 100, 0, 0])
    }

    @Test func bucketsEnergyByDay() {
        let history = UsageHistory(energy: [
            EnergySample(date: at(-2), kWh: 0.5),  // previous day
            EnergySample(date: at(10), kWh: 0.25),
            EnergySample(date: at(20), kWh: 0.25),
        ])
        let buckets = history.energyBuckets(by: .day, in: DateInterval(start: at(-24), end: at(24)), calendar: calendar)
        #expect(buckets.map(\.kWh) == [0.5, 0.5])
    }

    @Test func statsAreTimeWeightedAndCarryInThePreviousReading() {
        // 100 W from before the interval until 01:00, then 5 W (PC off) until 02:00.
        let history = UsageHistory(
            power: [PowerSample(date: at(-1), watts: 100), PowerSample(date: at(1), watts: 5)],
            energy: [EnergySample(date: at(0, 30), kWh: 0.05), EnergySample(date: at(1), kWh: 0.05)]
        )
        let stats = history.stats(in: DateInterval(start: midnight, end: at(24)), now: at(2))
        #expect(stats.averageWattsWhileOn == 100)
        #expect(stats.peakWatts == 100)
        #expect(stats.runningTime == 3600)
        #expect((stats.totalKWh * 1000).rounded() == 100)
    }

    @Test func statsWithoutPowerDataHaveNoAverage() {
        let stats = UsageHistory().stats(in: DateInterval(start: midnight, end: at(24)), now: at(2))
        #expect(stats.averageWattsWhileOn == nil)
        #expect(stats.peakWatts == nil)
        #expect(stats.totalKWh == 0)
    }

    @Test func averageWhileOnSkipsTimeThePCWasOff() {
        // 100 W for an hour, off (0 W) for an hour, 200 W for an hour.
        let history = UsageHistory(power: [
            PowerSample(date: at(0), watts: 100),
            PowerSample(date: at(1), watts: 0),
            PowerSample(date: at(2), watts: 200),
        ])
        let stats = history.stats(in: DateInterval(start: midnight, end: at(24)), now: at(3))
        #expect(stats.averageWattsWhileOn == 150)
        #expect(stats.runningTime == 7200)
    }

    @Test func averageWhileOnIsNilWhenThePCWasNeverOn() {
        let history = UsageHistory(power: [PowerSample(date: at(0), watts: 3)])
        let stats = history.stats(in: DateInterval(start: midnight, end: at(24)), now: at(3))
        #expect(stats.averageWattsWhileOn == nil)
        #expect(stats.peakWatts == 3)
    }

    @Test func powerSeriesHoldsTheLastReportThroughAQuietGap() {
        // The plug reports only on change: 0 W at 1:02 holds until 100 W at 3:00.
        let history = UsageHistory(power: [
            PowerSample(date: at(1), watts: 100),
            PowerSample(date: at(1, 2), watts: 0),
            PowerSample(date: at(3), watts: 100),
        ])
        let series = history.powerSeries(in: DateInterval(start: midnight, end: at(24)), step: 3600, now: at(4))
        #expect(series.map(\.date) == [at(1), at(2), at(3)])
        #expect(abs(series[0].watts - 100.0 * 120 / 3600) < 0.001)
        #expect(series[1].watts == 0)
        #expect(series[2].watts == 100)
    }

    @Test func powerSeriesCarriesInTheReportBeforeTheIntervalAndStopsAtNow() {
        let history = UsageHistory(power: [
            PowerSample(date: midnight.addingTimeInterval(-3600), watts: 50),
            PowerSample(date: at(1, 30), watts: 150),
        ])
        let series = history.powerSeries(in: DateInterval(start: midnight, end: at(24)), step: 3600, now: at(2, 30))
        #expect(series.map(\.date) == [at(0), at(1), at(2)])
        #expect(series[0].watts == 50)
        #expect(series[1].watts == 100)
        #expect(series[2].watts == 150)
    }

    @Test func powerSeriesIsEmptyWithoutReports() {
        #expect(UsageHistory().powerSeries(in: DateInterval(start: midnight, end: at(24)), now: at(5)).isEmpty)
    }

    @Test func nearestSampleIsNilWhenEmpty() {
        #expect([PowerSample]().nearest(to: at(1)) == nil)
    }

    @Test func nearestSampleClampsToEnds() {
        let samples = [PowerSample(date: at(1), watts: 10), PowerSample(date: at(2), watts: 20), PowerSample(date: at(3), watts: 30)]
        #expect(samples.nearest(to: at(0)) == samples[0])
        #expect(samples.nearest(to: at(9)) == samples[2])
        #expect(samples.nearest(to: at(2)) == samples[1])
    }

    @Test func nearestSamplePicksTheCloserNeighbour() {
        let samples = [PowerSample(date: at(1), watts: 10), PowerSample(date: at(2), watts: 20)]
        #expect(samples.nearest(to: at(1, 20)) == samples[0])
        #expect(samples.nearest(to: at(1, 40)) == samples[1])
    }
}
