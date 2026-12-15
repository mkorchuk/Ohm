import Foundation
import Observation
import OhmKit

/// Power and energy history for one device.
///
/// It comes from Tuya's report logs, which Tuya only keeps for a limited time, so it's
/// cached on this device and topped up with only the reports newer than the cache.
@Observable
final class UsageModel {
    enum State: Equatable { case idle, loading, loaded, failed(String) }

    let device: SmartDevice
    private let client: TuyaClient
    /// The call budget's pacing (see `CallBudget.stretch`): stretches the wait between
    /// automatic refreshes, or skips them when nil. Pull to refresh ignores it.
    private let stretch: () -> Double?

    private(set) var history = UsageHistory()
    private(set) var state: State = .idle
    private(set) var lastRefresh: Date?

    /// How far back to fetch with an empty cache. Power reports are dense (~2,500 a day,
    /// 100 per API call), so only today; energy reports come every 30 min.
    static let firstEnergyLookback: TimeInterval = 30 * 86_400
    /// How long to keep cached samples.
    static let keepPower: TimeInterval = 14 * 86_400
    static let keepEnergy: TimeInterval = 400 * 86_400
    /// Don't call Tuya more often than this (the trial plan caps API calls).
    static let minimumRefreshInterval: TimeInterval = 300

    init(device: SmartDevice, client: TuyaClient, stretch: @escaping () -> Double? = { 1 }) {
        self.device = device
        self.client = client
        self.stretch = stretch
        history = Self.loadCache(for: device.id) ?? UsageHistory()
    }

    func refreshIfNeeded() async {
        guard let factor = stretch() else { return }
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < Self.minimumRefreshInterval * factor { return }
        await refresh()
    }

    func refresh() async {
        guard state != .loading else { return }
        state = .loading
        let now = Date()
        do {
            let powerStart = history.latestPowerDate?.addingTimeInterval(0.001)
                ?? Calendar.current.startOfDay(for: now)
            let energyStart = history.latestEnergyDate?.addingTimeInterval(0.001)
                ?? now.addingTimeInterval(-Self.firstEnergyLookback)
            async let power = client.reportLogs(deviceID: device.id, code: "cur_power", from: powerStart, to: now)
            async let energy = client.reportLogs(deviceID: device.id, code: "add_ele", from: energyStart, to: now)
            let logs = try await power + energy

            var updated = history
            updated.merge(UsageHistory(logs: logs))
            updated.prune(powerBefore: now.addingTimeInterval(-Self.keepPower),
                          energyBefore: now.addingTimeInterval(-Self.keepEnergy))
            history = updated
            lastRefresh = now
            state = .loaded
            Self.saveCache(updated, for: device.id)
        } catch {
            state = history.isEmpty ? .failed(PlugModel.describe(error)) : .loaded
        }
    }

    func todayKWh(now: Date = Date()) -> Double? {
        guard history.latestEnergyDate != nil else { return nil }
        let start = Calendar.current.startOfDay(for: now)
        return history.stats(in: DateInterval(start: start, end: now.addingTimeInterval(1)), now: now).totalKWh
    }

    // MARK: Cache

    private static func cacheURL(for deviceID: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appending(path: "Usage", directoryHint: .isDirectory).appending(path: "\(deviceID).json")
    }

    private static func loadCache(for deviceID: String) -> UsageHistory? {
        guard let url = cacheURL(for: deviceID), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UsageHistory.self, from: data)
    }

    private static func saveCache(_ history: UsageHistory, for deviceID: String) {
        guard let url = cacheURL(for: deviceID) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(history).write(to: url, options: .atomic)
    }
}
