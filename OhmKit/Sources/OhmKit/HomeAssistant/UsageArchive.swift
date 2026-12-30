import Foundation

/// One plug's history: a file on this device, topped up from Home Assistant's statistics.
///
/// An actor, so reading, decoding and adding up never happen on the main thread.
public actor UsageArchive {
    private let client: HomeAssistantClient
    private let powerSensor: String?
    private let energySensor: String?
    private let calendar: Calendar
    private let file: URL
    private var history: UsageHistory?
    /// Off if the file exists but can't be read: saving would then erase history Home Assistant no longer has.
    private var canSave = true

    /// Ohm's first plug joined Home Assistant on December 30, 2026 (this is a day earlier, for any time zone).
    static let firstDay = Date(timeIntervalSince1970: 1_798_502_400)
    /// Home Assistant catches up on statistics after a restart. Rows still missing after this long never come.
    static let latestArrival: TimeInterval = 48 * 3600
    /// Days per request, to keep each answer to a few hundred kilobytes.
    static let hourlyChunk = 180, fiveMinuteChunk = 14

    /// - Parameter calendar: in the home's time zone.
    public init(client: HomeAssistantClient, powerSensor: String?, energySensor: String?, calendar: Calendar, file: URL) {
        self.client = client
        self.powerSensor = powerSensor
        self.energySensor = energySensor
        self.calendar = calendar
        self.file = file
    }

    /// What's on this device, without asking Home Assistant.
    public func saved() -> UsageHistory {
        if let history { return history }
        var loaded = UsageHistory()
        do {
            let data = try Data(contentsOf: file)
            do {
                loaded = try JSONDecoder().decode(UsageHistory.self, from: data)
            } catch {
                // Kept aside: Home Assistant can't give all of it back.
                let aside = file.appendingPathExtension("unreadable")
                try? FileManager.default.removeItem(at: aside)
                try FileManager.default.moveItem(at: file, to: aside)
            }
        } catch CocoaError.fileReadNoSuchFile {
        } catch {
            canSave = false
        }
        loaded.use(calendar)
        history = loaded
        return loaded
    }

    /// Fetches what's new since the last time; the first time, everything. Each part is saved as it
    /// arrives, so an interrupted first load picks up where it stopped.
    public func topUp(now: Date = Date(), onChange: @Sendable (UsageHistory) async -> Void) async throws {
        if let energySensor {
            // A day of overlap, in case an hour arrived late.
            let last = saved().hours.last?.start
            for chunk in chunks(from: last?.addingTimeInterval(-24 * 3600) ?? Self.firstDay, to: now, days: Self.hourlyChunk) {
                let rows = try await rows(energySensor, .hour, [.change], from: chunk.start, to: chunk.end < now ? chunk.end : nil)
                await update(onChange) { $0.merge(hours: rows.compactMap(EnergySample.init)) }
            }
            // An hour's row appears once the hour is over; until then its 5-minute rows stand in.
            let nextHour = saved().hours.last?.start.addingTimeInterval(3600) ?? .distantPast
            let start = max(nextHour, now.addingTimeInterval(-Self.latestArrival).flooredToHour)
            let rows = try await rows(energySensor, .fiveMinutes, [.change], from: start)
            await update(onChange) { $0.merge(recentEnergy: rows.compactMap(EnergySample.init)) }
        }
        if let powerSensor {
            let start = saved().powerCheckedTo ?? calendar.startOfDay(for: saved().hours.first?.start ?? Self.firstDay)
            for chunk in chunks(from: start, to: now, days: Self.fiveMinuteChunk) {
                let samples = try await rows(
                    powerSensor, .fiveMinutes, [.mean, .max], from: chunk.start, to: chunk.end < now ? chunk.end : nil
                ).compactMap(PowerSample.init)
                let settled = min(chunk.end, now.addingTimeInterval(-Self.latestArrival).flooredToHour)
                let checkedTo = max(chunk.start, settled, samples.last?.end ?? .distantPast)
                // Yesterday stays too, for its chart.
                let keepingFrom = calendar.startOfDay(for: min(checkedTo, now.addingTimeInterval(-24 * 3600)))
                await update(onChange) {
                    $0.merge(power: samples, from: chunk.start, checkedTo: checkedTo, keepingFrom: keepingFrom, calendar: calendar)
                }
            }
        }
    }

    /// The power curve of a past day: 5-minute samples, or hourly ones where Home Assistant has
    /// already deleted those.
    public func power(on day: DateInterval) async throws -> [PowerSample] {
        guard let powerSensor else { return [] }
        var samples = try await rows(powerSensor, .fiveMinutes, [.mean, .max], from: day.start, to: day.end).compactMap(PowerSample.init)
        if samples.reduce(0, { $0 + $1.duration }) < day.duration {
            let hourly = try await rows(powerSensor, .hour, [.mean, .max], from: day.start, to: day.end).compactMap(PowerSample.init)
            let detailed = Set(samples.map(\.start.flooredToHour))
            samples.replace(with: hourly.filter { !detailed.contains($0.start) })
        }
        return Array(samples.slice(in: day))
    }

    // MARK: Private

    private func rows(
        _ sensor: String, _ period: HomeAssistantClient.StatisticsPeriod, _ types: Set<HomeAssistantClient.StatisticsType>,
        from start: Date, to end: Date? = nil
    ) async throws -> [StatisticRow] {
        let answer = try await client.statistics(for: [sensor], period: period, types: types, from: start, to: end)
        try Task.checkCancellation()
        return answer[sensor] ?? []
    }

    /// Splits a span at midnights, so a day's samples aren't torn apart.
    private func chunks(from start: Date, to end: Date, days: Int) -> [DateInterval] {
        var chunks: [DateInterval] = []
        var cursor = start
        while cursor < end {
            guard let next = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: cursor)), next > cursor else { break }
            chunks.append(DateInterval(start: cursor, end: min(next, end)))
            cursor = next
        }
        return chunks
    }

    private func update(_ onChange: @Sendable (UsageHistory) async -> Void, _ change: (inout UsageHistory) -> Void) async {
        let old = saved()
        var updated = old
        change(&updated)
        guard updated != old else { return }
        history = updated
        save(updated)
        await onChange(updated)
    }

    private func save(_ history: UsageHistory) {
        guard canSave else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(history).write(to: file, options: .atomic)
    }
}
