import Foundation

public struct PowerSample: Sendable, Equatable, Hashable, Codable {
    public var date: Date
    public var watts: Double

    public init(date: Date, watts: Double) {
        self.date = date
        self.watts = watts
    }
}

extension [PowerSample] {
    /// The sample closest in time to `date`, for a chart scrubber. Expects samples sorted oldest first.
    public func nearest(to date: Date) -> PowerSample? {
        guard !isEmpty else { return nil }
        var low = startIndex, high = endIndex
        while low < high {
            let mid = (low + high) / 2
            if self[mid].date < date { low = mid + 1 } else { high = mid }
        }
        if low == endIndex { return last }
        if low == startIndex { return first }
        let before = self[low - 1], after = self[low]
        return date.timeIntervalSince(before.date) <= after.date.timeIntervalSince(date) ? before : after
    }
}

/// Energy used in the report period that ended at `date`.
public struct EnergySample: Sendable, Equatable, Hashable, Codable {
    public var date: Date
    public var kWh: Double

    public init(date: Date, kWh: Double) {
        self.date = date
        self.kWh = kWh
    }
}

public struct EnergyBucket: Sendable, Equatable, Identifiable {
    public var start: Date
    public var kWh: Double
    public var id: Date { start }
}

public struct UsageStats: Sendable, Equatable {
    public var totalKWh: Double
    /// Time-weighted over the time the PC was on (draw at or above the running threshold),
    /// so hours with the PC off don't pull it down. Nil if it was never on.
    public var averageWattsWhileOn: Double?
    public var peakWatts: Double?
    /// Time the draw was at or above the running threshold (the PC was on).
    public var runningTime: TimeInterval
}

/// A device's power and energy history, built from Tuya report logs.
/// Tuya only keeps logs for a limited time, so the app caches and merges these.
public struct UsageHistory: Sendable, Equatable, Codable {
    /// Oldest first.
    public private(set) var power: [PowerSample]
    /// Oldest first.
    public private(set) var energy: [EnergySample]

    public init(power: [PowerSample] = [], energy: [EnergySample] = []) {
        self.power = Self.normalized(power)
        self.energy = Self.normalized(energy)
    }

    /// Reads `cur_power` and `add_ele` logs; other codes are ignored.
    public init(logs: [TuyaReportLog], specification: TuyaSpecification? = nil) {
        var power: [PowerSample] = []
        var energy: [EnergySample] = []
        for log in logs {
            guard let raw = log.value.intValue else { continue }
            switch log.code {
            case "cur_power":
                power.append(PowerSample(date: log.date, watts: PlugReading.scaled(raw, code: log.code, specification: specification).value))
            case "add_ele":
                energy.append(EnergySample(date: log.date, kWh: PlugReading.scaled(raw, code: log.code, specification: specification).value))
            default:
                continue
            }
        }
        self.init(power: power, energy: energy)
    }

    public var isEmpty: Bool { power.isEmpty && energy.isEmpty }
    public var latestPowerDate: Date? { power.last?.date }
    public var latestEnergyDate: Date? { energy.last?.date }

    /// Adds samples from `other`; a sample at a date we already have is kept once.
    public mutating func merge(_ other: UsageHistory) {
        power = Self.normalized(power + other.power)
        energy = Self.normalized(energy + other.energy)
    }

    /// Drops old samples. Power reports are frequent (~2,500 a day), so keep fewer of them.
    public mutating func prune(powerBefore: Date, energyBefore: Date) {
        power.removeAll { $0.date < powerBefore }
        energy.removeAll { $0.date < energyBefore }
    }

    // MARK: Queries

    public func power(in interval: DateInterval) -> [PowerSample] {
        power.filter { interval.contains($0.date) }
    }

    /// Energy per hour or day across `interval`, with empty buckets as zero.
    /// A report is counted in the bucket its period *ended* in (a second earlier, so a
    /// report exactly on the hour belongs to the hour before).
    public func energyBuckets(
        by component: Calendar.Component,
        in interval: DateInterval,
        calendar: Calendar = .current
    ) -> [EnergyBucket] {
        var starts: [Date] = []
        var cursor = calendar.dateInterval(of: component, for: interval.start)?.start ?? interval.start
        while cursor < interval.end {
            starts.append(cursor)
            guard let next = calendar.date(byAdding: component, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        var totals = [Date: Double]()
        for sample in energy where interval.contains(sample.date.addingTimeInterval(-1)) {
            guard let start = calendar.dateInterval(of: component, for: sample.date.addingTimeInterval(-1))?.start else { continue }
            totals[start, default: 0] += sample.kWh
        }
        return starts.map { EnergyBucket(start: $0, kWh: totals[$0] ?? 0) }
    }

    public func stats(in interval: DateInterval, runningThresholdWatts: Double = 15, now: Date = Date()) -> UsageStats {
        let total = energy
            .filter { interval.contains($0.date.addingTimeInterval(-1)) }
            .reduce(0) { $0 + $1.kWh }

        var runningWeighted = 0.0, running = 0.0
        let stretches = heldPower(in: interval, now: now)
        for stretch in stretches where stretch.watts >= runningThresholdWatts {
            let span = stretch.end.timeIntervalSince(stretch.start)
            runningWeighted += stretch.watts * span
            running += span
        }
        return UsageStats(
            totalKWh: total,
            averageWattsWhileOn: running > 0 ? runningWeighted / running : nil,
            peakWatts: stretches.map(\.watts).max(),
            runningTime: running
        )
    }

    /// Power for a chart: one point per `step` (5 min by default), each the time-weighted
    /// average of the reports holding during it. The plug reports only when the draw changes,
    /// so a quiet stretch keeps the last reported level (e.g. 0 W overnight) instead of
    /// being drawn as a straight line from the report before the gap to the one after it.
    public func powerSeries(in interval: DateInterval, step: TimeInterval = 300, now: Date = Date()) -> [PowerSample] {
        var weighted = [TimeInterval: Double](), covered = [TimeInterval: Double]()
        for stretch in heldPower(in: interval, now: now) {
            var cursor = stretch.start.timeIntervalSince1970
            let end = stretch.end.timeIntervalSince1970
            while cursor < end {
                let slot = (cursor / step).rounded(.down) * step
                let until = min(slot + step, end)
                weighted[slot, default: 0] += stretch.watts * (until - cursor)
                covered[slot, default: 0] += until - cursor
                cursor = until
            }
        }
        return covered.keys.sorted().compactMap { slot in
            guard let span = covered[slot], span > 0 else { return nil }
            return PowerSample(date: Date(timeIntervalSince1970: slot), watts: (weighted[slot] ?? 0) / span)
        }
    }

    /// Each power report holds until the next one (or `now`). Starts from the last report
    /// before the interval, so the interval's first stretch is counted too.
    private func heldPower(in interval: DateInterval, now: Date) -> [(start: Date, end: Date, watts: Double)] {
        var points = power(in: interval)
        if let before = power.last(where: { $0.date < interval.start }) {
            points.insert(PowerSample(date: interval.start, watts: before.watts), at: 0)
        }
        let end = min(interval.end, now)
        return points.indices.compactMap { index in
            let sample = points[index]
            let until = index + 1 < points.count ? points[index + 1].date : end
            return until > sample.date ? (sample.date, until, sample.watts) : nil
        }
    }

    private static func normalized<Sample: Hashable>(_ samples: [Sample]) -> [Sample] where Sample: HasDate {
        var seen = Set<Date>()
        return samples
            .sorted { $0.date < $1.date }
            .filter { seen.insert($0.date).inserted }
    }
}

protocol HasDate { var date: Date { get } }
extension PowerSample: HasDate {}
extension EnergySample: HasDate {}
