import Foundation
import Synchronization
import Testing
@testable import OhmKit

/// Home Assistant's statistics for one plug that drew a steady 120 W: rows exist for finished slots
/// only, and 5-minute rows are gone before `fiveMinutesFrom`.
private actor FakeStatistics: HTTPTransport {
    struct Request: Equatable {
        var sensor: String
        var period: String
        var from: Date
        var to: Date?
    }

    var now: Date
    var fiveMinutesFrom = Date.distantPast
    /// Hourly rows exist up to here; later than the hour's end means Home Assistant is behind.
    var hoursUpTo = Date.distantFuture
    var unplugged: [DateInterval] = []
    var failure: URLError?
    private var log: [Request] = []
    let since: Date

    init(since: Date, now: Date) {
        self.since = since
        self.now = now
    }

    func set(now: Date) { self.now = now }
    func set(fiveMinutesFrom: Date) { self.fiveMinutesFrom = fiveMinutesFrom }
    func set(hoursUpTo: Date) { self.hoursUpTo = hoursUpTo }
    func set(unplugged: [DateInterval]) { self.unplugged = unplugged }
    func set(failure: URLError?) { self.failure = failure }

    /// The requests since the last call.
    func requests() -> [Request] {
        defer { log = [] }
        return log
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        struct Body: Decodable {
            var statistic_ids: [String]
            var period: String
            var start_time: Date
            var end_time: Date?
        }
        if let failure { throw failure }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let body = try decoder.decode(Body.self, from: request.httpBody!)
        let sensor = body.statistic_ids[0]
        log.append(Request(sensor: sensor, period: body.period, from: body.start_time, to: body.end_time))

        let step: TimeInterval = body.period == "hour" ? 3600 : 300
        let limit = min(body.end_time ?? .distantFuture, now)
        var start = max(body.start_time, body.period == "hour" ? since : max(since, fiveMinutesFrom))
        start = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / step).rounded(.up) * step)
        var rows: [String] = []
        while start < limit {
            let end = start.addingTimeInterval(step)
            defer { start = end }
            guard end <= now, body.period != "hour" || end <= hoursUpTo,
                  !unplugged.contains(where: { $0.start <= start && start < $0.end }) else { continue }
            let values = sensor == "sensor.energy" ? #""change":\#(0.12 * step / 3600)"# : #""mean":120.0,"max":130.0"#
            rows.append(#"{"start":"\#(start.formatted(.iso8601))","end":"\#(end.formatted(.iso8601))",\#(values)}"#)
        }
        let statistics = rows.isEmpty ? "" : "\"\(sensor)\":[\(rows.joined(separator: ","))]"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(Fixtures.answer("{\"statistics\":{\(statistics)}}").utf8), response)
    }
}

@Suite struct UsageArchiveTests {
    let calendar = Calendar.warsaw
    let file = FileManager.default.temporaryDirectory.appending(path: "OhmKitTests-\(UUID().uuidString)/plug.json")

    private func archive(
        _ transport: FakeStatistics, power: String? = "sensor.power", energy: String? = "sensor.energy"
    ) -> UsageArchive {
        UsageArchive(client: HomeAssistantClient(config: Fixtures.config, transport: transport),
                     powerSensor: power, energySensor: energy, calendar: calendar, file: file)
    }

    func day(_ date: Date) -> UsagePeriod { UsagePeriod(.day, containing: date, calendar: calendar) }

    @Test func firstLoadGetsEverythingInChunks() async throws {
        let since = Date.warsaw(2026, 12, 30, 15), now = Date.warsaw(2027, 1, 31, 10, 32)
        let transport = FakeStatistics(since: since, now: now)
        let updates = Mutex(0)
        let archive = archive(transport)
        try await archive.topUp(now: now) { _ in updates.withLock { $0 += 1 } }

        let requests = await transport.requests()
        #expect(requests == [
            .init(sensor: "sensor.energy", period: "hour", from: UsageArchive.firstDay, to: nil),
            .init(sensor: "sensor.energy", period: "5minute", from: .warsaw(2027, 1, 31, 10), to: nil),
            .init(sensor: "sensor.power", period: "5minute", from: .warsaw(2026, 12, 30), to: .warsaw(2027, 1, 13)),
            .init(sensor: "sensor.power", period: "5minute", from: .warsaw(2027, 1, 13), to: .warsaw(2027, 1, 27)),
            .init(sensor: "sensor.power", period: "5minute", from: .warsaw(2027, 1, 27), to: nil),
        ])
        #expect(updates.withLock { $0 } == 5)

        let history = await archive.saved()
        #expect(history.days.count == 33)
        #expect(history.days[0].onTime == 9 * 3600)
        #expect(history.days[1].covered == 86_400)
        #expect(history.powerKeptFrom == .warsaw(2027, 1, 30))
        #expect(history.powerCheckedTo == .warsaw(2027, 1, 31, 10, 30))
        #expect(abs(history.energyUsed(in: day(now).interval)! - 0.12 * 10.5) < 1e-9)
        #expect(!history.stats(for: UsagePeriod(.month, containing: now, calendar: calendar)).isPartial)
    }

    @Test func keepsAFileItCannotDecode() async throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not history".utf8).write(to: file)
        let now = Date.warsaw(2026, 12, 30, 20)
        let archive = archive(FakeStatistics(since: .warsaw(2026, 12, 30), now: now))
        #expect(await archive.saved().isEmpty)
        try await archive.topUp(now: now) { _ in }

        #expect(try Data(contentsOf: file.appendingPathExtension("unreadable")) == Data("not history".utf8))
        #expect(try JSONDecoder().decode(UsageHistory.self, from: Data(contentsOf: file)).days.count == 1)
    }

    @Test func topsUpFromWhereItLeftOffAfterARelaunch() async throws {
        let transport = FakeStatistics(since: .warsaw(2026, 12, 30), now: .warsaw(2027, 1, 5, 22, 2))
        try await archive(transport).topUp(now: .warsaw(2027, 1, 5, 22, 2)) { _ in }
        _ = await transport.requests()

        // Closed overnight: the 5th has to be finished from what Home Assistant still has.
        let now = Date.warsaw(2027, 1, 6, 8, 7)
        await transport.set(now: now)
        let relaunched = archive(transport)
        #expect(await relaunched.saved().days.last?.covered == 22 * 3600)
        try await relaunched.topUp(now: now) { _ in }
        #expect(await transport.requests() == [
            .init(sensor: "sensor.energy", period: "hour", from: .warsaw(2027, 1, 4, 21), to: nil),
            .init(sensor: "sensor.energy", period: "5minute", from: .warsaw(2027, 1, 6, 8), to: nil),
            .init(sensor: "sensor.power", period: "5minute", from: .warsaw(2027, 1, 5, 22), to: nil),
        ])
        let history = await relaunched.saved()
        #expect(history.days.suffix(2).map(\.covered) == [86_400, 8 * 3600 + 300])
        #expect(abs(history.energyUsed(in: day(.warsaw(2027, 1, 5)).interval)! - 2.88) < 1e-9)
        #expect(history.power(on: day(.warsaw(2027, 1, 5)).interval)?.count == 288)
    }

    @Test func aDayWhoseRowsExpiredStaysPartial() async throws {
        let transport = FakeStatistics(since: .warsaw(2026, 12, 30), now: .warsaw(2027, 1, 5, 12))
        try await archive(transport).topUp(now: .warsaw(2027, 1, 5, 12)) { _ in }

        let now = Date.warsaw(2027, 1, 25, 12)
        await transport.set(now: now)
        await transport.set(fiveMinutesFrom: .warsaw(2027, 1, 15, 4))
        let later = archive(transport)
        try await later.topUp(now: now) { _ in }
        let history = await later.saved()
        #expect(history.days.first { $0.start == .warsaw(2027, 1, 5) }?.covered == 43_200.0)
        #expect(history.stats(for: day(.warsaw(2027, 1, 5))).isPartial)
        #expect(history.stats(for: day(.warsaw(2027, 1, 10))).onTime == nil)
        #expect(abs(history.energyUsed(in: day(.warsaw(2027, 1, 10)).interval)! - 2.88) < 1e-9)
        #expect(history.stats(for: day(.warsaw(2027, 1, 16))).onTime == 86_400)
    }

    @Test func lateHourlyRowsAreFilledInAndNotCountedTwice() async throws {
        let now = Date.warsaw(2027, 1, 5, 12, 20)
        let transport = FakeStatistics(since: .warsaw(2027, 1, 5), now: now)
        await transport.set(hoursUpTo: .warsaw(2027, 1, 5, 10))
        let archive = archive(transport)
        try await archive.topUp(now: now) { _ in }
        #expect(await archive.saved().recentEnergy.count == 28)
        let expected = 0.12 * (12 + 1.0 / 3)
        #expect(abs(await archive.saved().energyUsed(in: day(now).interval)! - expected) < 1e-9)

        await transport.set(hoursUpTo: .distantFuture)
        try await archive.topUp(now: now) { _ in }
        #expect(await archive.saved().hours.count == 12)
        #expect(await archive.saved().recentEnergy.count == 4)
        #expect(abs(await archive.saved().energyUsed(in: day(now).interval)! - expected) < 1e-9)
    }

    @Test func aLongUnpluggedPlugIsntAskedAboutOverAndOver() async throws {
        let transport = FakeStatistics(since: .warsaw(2026, 12, 30), now: .warsaw(2027, 6, 1, 12))
        await transport.set(unplugged: [DateInterval(start: .warsaw(2027, 1, 10), end: .warsaw(2028, 1, 1))])
        let archive = archive(transport)
        try await archive.topUp(now: .warsaw(2027, 6, 1, 12)) { _ in }
        _ = await transport.requests()
        try await archive.topUp(now: .warsaw(2027, 6, 1, 12, 5)) { _ in }
        #expect(await transport.requests().map(\.from) == [.warsaw(2027, 1, 8, 23), .warsaw(2027, 5, 30, 12), .warsaw(2027, 5, 30, 12)])
        #expect(await archive.saved().energyUsed(in: day(.warsaw(2027, 6, 1)).interval) == nil)
    }

    @Test func aFailureKeepsWhatWasLoaded() async throws {
        let now = Date.warsaw(2027, 1, 5, 12)
        let transport = FakeStatistics(since: .warsaw(2026, 12, 30), now: now)
        try await archive(transport).topUp(now: now) { _ in }
        await transport.set(failure: URLError(.timedOut))
        let offline = archive(transport)
        await #expect(throws: HomeAssistantError.self) {
            try await offline.topUp(now: now.addingTimeInterval(3600)) { _ in }
        }
        #expect(await offline.saved().days.count == 7)
        #expect(await offline.saved().hours.count == 6 * 24 + 12)
    }

    @Test func aCancelledTopUpSavesNothing() async throws {
        let now = Date.warsaw(2027, 1, 5, 12)
        let archive = archive(FakeStatistics(since: .warsaw(2026, 12, 30), now: now))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await archive.topUp(now: now) { _ in }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await archive.saved().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func missingSensorsAreSkipped() async throws {
        let now = Date.warsaw(2027, 1, 5, 12)
        let transport = FakeStatistics(since: .warsaw(2026, 12, 30), now: now)
        let none = archive(transport, power: nil, energy: nil)
        try await none.topUp(now: now) { _ in }
        #expect(await transport.requests().isEmpty)
        #expect(await none.saved().isEmpty)
        #expect(try await none.power(on: day(now).interval).isEmpty)

        let energyOnly = archive(transport, power: nil)
        try await energyOnly.topUp(now: now) { _ in }
        #expect(await energyOnly.saved().days.isEmpty)
        #expect(await energyOnly.saved().energyUsed(in: day(now).interval) != nil)
    }

    @Test func anUnreadableFileIsntOverwritten() async throws {
        // A folder in the file's place can't be read as a file.
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let now = Date.warsaw(2027, 1, 5, 12)
        let archive = archive(FakeStatistics(since: .warsaw(2026, 12, 30), now: now))
        try await archive.topUp(now: now) { _ in }
        #expect(await archive.saved().days.count == 7)
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) && isFolder.boolValue)
    }

    @Test func pastCurvesFallBackToHoursWhereDetailsAreGone() async throws {
        let transport = FakeStatistics(since: .warsaw(2026, 12, 30), now: .warsaw(2027, 1, 25, 12))
        await transport.set(fiveMinutesFrom: .warsaw(2027, 1, 15, 4, 10))
        let archive = archive(transport)

        #expect(try await archive.power(on: day(.warsaw(2027, 1, 20)).interval).count == 288)
        #expect(await transport.requests().count == 1)

        let old = try await archive.power(on: day(.warsaw(2027, 1, 10)).interval)
        #expect(old.count == 24)
        #expect(old.allSatisfy { $0.duration == 3600 && $0.watts == 120 })

        // Rows were deleted up to 4:10: hours before that are hourly, and 4:00 isn't there twice.
        let mixed = try await archive.power(on: day(.warsaw(2027, 1, 15)).interval)
        #expect(mixed.count == 242) // 4 hours, then 10 and 19 × 12 slots
        #expect(mixed.prefix(4).allSatisfy { $0.duration == 3600 })
        #expect(zip(mixed, mixed.dropFirst()).allSatisfy { $0.end <= $1.start })
    }
}
