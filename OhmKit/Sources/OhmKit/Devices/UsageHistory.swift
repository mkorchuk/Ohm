import Foundation

/// Average power over a recorded span: 5 minutes, or an hour where nothing finer is left.
public struct PowerSample: Sendable, Hashable, Codable {
    public var start: Date
    public var end: Date
    public var watts: Double
    /// The highest reading within the span.
    public var peakWatts: Double

    public init(start: Date, end: Date, watts: Double, peakWatts: Double? = nil) {
        self.start = start
        self.end = end
        self.watts = watts
        self.peakWatts = peakWatts ?? watts
    }

    init?(_ row: StatisticRow) {
        guard let mean = row.mean, row.end > row.start else { return nil }
        self.init(start: row.start, end: row.end, watts: mean, peakWatts: row.max)
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var middle: Date { start.addingTimeInterval(duration / 2) }
}

/// An unbroken stretch of the power curve. The time between two stretches wasn't recorded.
public struct PowerStretch: Sendable, Equatable, Identifiable {
    public struct Point: Sendable, Hashable {
        public var date: Date
        public var watts: Double
    }

    /// The middle of each sample, plus both ends, so even a single sample has a width.
    public var points: [Point]
    public var id: Date { points[0].date }
}

extension [PowerSample] {
    /// The curve split wherever samples are missing. Expects samples sorted oldest first.
    public var stretches: [PowerStretch] {
        var stretches: [PowerStretch] = []
        var previousEnd: Date?
        for (index, sample) in enumerated() {
            if previousEnd.map({ sample.start.timeIntervalSince($0) > 1 }) ?? true {
                stretches.append(PowerStretch(points: [.init(date: sample.start, watts: sample.watts)]))
            }
            stretches[stretches.count - 1].points.append(.init(date: sample.middle, watts: sample.watts))
            let isLast = index == count - 1 || self[index + 1].start.timeIntervalSince(sample.end) > 1
            if isLast { stretches[stretches.count - 1].points.append(.init(date: sample.end, watts: sample.watts)) }
            previousEnd = sample.end
        }
        return stretches
    }

    /// The sample recorded at `date`, for a chart scrubber. Before the first or after the last one
    /// it's that end sample; in a gap it's nil. Expects samples sorted oldest first.
    public func sample(at date: Date) -> PowerSample? {
        guard let first, let last else { return nil }
        if date < first.start { return first }
        if date >= last.end { return last }
        let sample = self[firstIndex(from: date.addingTimeInterval(0.001)) - 1]
        return date < sample.end ? sample : nil
    }
}

/// Energy used in the hour (or 5 minutes) that began at `start`.
public struct EnergySample: Sendable, Hashable, Codable {
    public var start: Date
    public var kWh: Double

    public init(start: Date, kWh: Double) {
        self.start = start
        self.kWh = kWh
    }

    init?(_ row: StatisticRow) {
        guard let change = row.change else { return nil }
        self.init(start: row.start, kWh: change)
    }
}

/// One bar of the energy chart.
public struct EnergyBucket: Sendable, Equatable, Identifiable {
    public var interval: DateInterval
    /// Nil if nothing was recorded, which isn't the same as using nothing.
    public var kWh: Double?
    public var start: Date { interval.start }
    public var id: Date { start }
}

/// What the 5-minute power samples of one day add up to. Home Assistant deletes those samples
/// after a while, so Ohm keeps this for good.
public struct DaySummary: Sendable, Equatable, Codable {
    /// Midnight in the home's time zone.
    public var start: Date
    /// How much of the day was recorded.
    public var covered: TimeInterval
    /// Time the draw was at or above the running threshold (a PC was on).
    public var onTime: TimeInterval
    /// Average draw during `onTime`; 0 if there was none.
    public var averageWattsWhileOn: Double
    public var peakWatts: Double

    /// The same threshold `ComputerPowerState` uses.
    static let runningThresholdWatts = 15.0

    /// Nil without samples: an unrecorded day has no summary rather than an empty one.
    init?(start: Date, samples: some Collection<PowerSample>) {
        guard let peak = samples.map(\.peakWatts).max() else { return nil }
        self.start = start
        covered = samples.reduce(0) { $0 + $1.duration }
        let on = samples.filter { $0.watts >= Self.runningThresholdWatts }
        onTime = on.reduce(0) { $0 + $1.duration }
        averageWattsWhileOn = onTime > 0 ? on.reduce(0) { $0 + $1.watts * $1.duration } / onTime : 0
        peakWatts = peak
    }
}

/// A period's figures. Anything nil wasn't recorded.
public struct UsageStats: Sendable, Equatable {
    public var totalKWh: Double?
    /// Weighted by time, so hours with the PC off don't pull it down. Nil if it was never on.
    public var averageWattsWhileOn: Double?
    public var peakWatts: Double?
    public var onTime: TimeInterval?
    /// The power figures leave out a good part of the time that energy was recorded for.
    public var isPartial: Bool
}

/// A device's energy and power history, as kept on this device.
public struct UsageHistory: Sendable, Equatable, Codable {
    // All arrays are sorted oldest first, with one entry per start.

    /// Energy per hour, kept for good.
    public private(set) var hours: [EnergySample] = []
    /// Energy per 5 minutes, only for hours missing from `hours` (such as the current one).
    public private(set) var recentEnergy: [EnergySample] = []
    /// Every 5-minute power sample since `powerKeptFrom`: enough to finish the last days' summaries.
    public private(set) var power: [PowerSample] = []
    /// A midnight.
    public private(set) var powerKeptFrom: Date?
    /// Where the next request for power samples starts.
    public private(set) var powerCheckedTo: Date?
    public private(set) var days: [DaySummary] = []
    /// The time zone the summaries' days are in.
    private var timeZone: String?

    public init() {}

    public var isEmpty: Bool { firstDate == nil }
    /// Since when anything is recorded.
    public var firstDate: Date? {
        [hours.first?.start, recentEnergy.first?.start, days.first?.start].compactMap(\.self).min()
    }

    // MARK: Adding data

    /// Adds hourly energy, which takes the place of the 5-minute samples of the same hours.
    mutating func merge(hours new: [EnergySample]) {
        hours.replace(with: new)
        recentEnergy = recentEnergy.filter { !hasHour(of: $0) }
    }

    /// Adds 5-minute energy, except for hours already counted.
    mutating func merge(recentEnergy new: [EnergySample]) {
        recentEnergy.replace(with: new.filter { !hasHour(of: $0) })
    }

    private func hasHour(of sample: EnergySample) -> Bool {
        // Home Assistant's hours start on the hour in UTC.
        let hour = sample.start.flooredToHour
        let index = hours.firstIndex(from: hour)
        return index < hours.count && hours[index].start == hour
    }

    /// Adds 5-minute power samples and updates the summaries of the days they fall on.
    /// - Parameters:
    ///   - start: where the request for them started.
    ///   - keepingFrom: samples before this are dropped once summarized.
    mutating func merge(
        power new: [PowerSample], from start: Date, checkedTo: Date, keepingFrom: Date, calendar: Calendar
    ) {
        power.replace(with: new)
        if let first = new.first, let last = new.last {
            var day = calendar.dateInterval(of: .day, for: first.start)
            while let current = day, current.start <= last.start {
                if let summary = DaySummary(start: current.start, samples: power.slice(in: current)) { keep(summary) }
                day = calendar.dateInterval(of: .day, for: current.end)
            }
        }
        let keptFrom = max(powerKeptFrom ?? start, keepingFrom)
        power.removeAll { $0.start < keptFrom }
        powerKeptFrom = keptFrom
        powerCheckedTo = checkedTo
    }

    /// Saves a day's summary unless the one we have saw more of the day.
    private mutating func keep(_ summary: DaySummary) {
        let index = days.firstIndex(from: summary.start)
        if index < days.count, days[index].start == summary.start {
            if days[index].covered <= summary.covered { days[index] = summary }
        } else {
            days.insert(summary, at: index)
        }
    }

    /// Call before using a saved history. If the home's time zone changed, its days did too: summaries move to
    /// the day they mostly fall on, and power starts over so that days still in Home Assistant are redone.
    mutating func use(_ calendar: Calendar) {
        let zone = calendar.timeZone.identifier
        defer { timeZone = zone }
        guard let timeZone, timeZone != zone else { return }
        let old = days
        days = []
        for var summary in old {
            summary.start = calendar.startOfDay(for: summary.start.addingTimeInterval(12 * 3600))
            keep(summary)
        }
        power = []
        powerKeptFrom = nil
        powerCheckedTo = nil
    }

    // MARK: Queries

    /// Energy used in `interval` (kWh), or nil if none of it was recorded.
    public func energyUsed(in interval: DateInterval) -> Double? {
        let samples = [hours.slice(in: interval), recentEnergy.slice(in: interval)].joined()
        return samples.isEmpty ? nil : samples.reduce(0) { $0 + $1.kWh }
    }

    public func energyBuckets(for period: UsagePeriod) -> [EnergyBucket] {
        period.buckets.map { EnergyBucket(interval: $0, kWh: energyUsed(in: $0)) }
    }

    public func stats(for period: UsagePeriod) -> UsageStats {
        let summaries = days.slice(in: period.interval)
        let onTime = summaries.reduce(0) { $0 + $1.onTime }
        let covered = summaries.reduce(0) { $0 + $1.covered }
        let recorded = Double(hours.slice(in: period.interval).count) * 3600
            + Double(recentEnergy.slice(in: period.interval).count) * 300
        return UsageStats(
            totalKWh: energyUsed(in: period.interval),
            averageWattsWhileOn: onTime > 0 ? summaries.reduce(0) { $0 + $1.averageWattsWhileOn * $1.onTime } / onTime : nil,
            peakWatts: summaries.map(\.peakWatts).max(),
            onTime: summaries.isEmpty ? nil : onTime,
            // An hour counts as recorded even if the plug joined halfway, so allow for some difference.
            isPartial: !summaries.isEmpty && recorded - covered > max(3600, recorded * 0.1)
        )
    }

    /// The power samples of a recent day, or nil if they aren't kept here (any more).
    public func power(on day: DateInterval) -> [PowerSample]? {
        guard let powerKeptFrom, powerKeptFrom <= day.start else { return nil }
        return Array(power.slice(in: day))
    }
}

// MARK: - Sorted samples

protocol HasStart { var start: Date { get } }
extension PowerSample: HasStart {}
extension EnergySample: HasStart {}
extension DaySummary: HasStart {}

extension Array where Element: HasStart {
    /// Index of the first element starting at or after `date`.
    func firstIndex(from date: Date) -> Int {
        var low = startIndex, high = endIndex
        while low < high {
            let mid = (low + high) / 2
            if self[mid].start < date { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// Elements starting in `interval`, whose end belongs to the next one.
    func slice(in interval: DateInterval) -> ArraySlice<Element> {
        self[firstIndex(from: interval.start)..<firstIndex(from: interval.end)]
    }

    /// Adds `new`, which wins over elements with the same start.
    mutating func replace(with new: [Element]) {
        guard let first = new.map(\.start).min() else { return }
        let index = firstIndex(from: first)
        var tail: [Date: Element] = [:]
        for element in self[index...] { tail[element.start] = element }
        for element in new { tail[element.start] = element }
        replaceSubrange(index..., with: tail.values.sorted { $0.start < $1.start })
    }
}

extension Date {
    /// The start of its hour in UTC.
    var flooredToHour: Date { Date(timeIntervalSince1970: (timeIntervalSince1970 / 3600).rounded(.down) * 3600) }
}
