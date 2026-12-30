import Foundation
import Observation
import OhmKit

/// Power and energy history for one device, for the screens that show it.
///
/// `UsageArchive` keeps it on this device and tops it up from Home Assistant.
@Observable
final class UsageModel {
    enum State: Equatable { case idle, loading, loaded, failed(String) }

    /// In the home's time zone, with the user's locale and first weekday.
    let calendar: Calendar
    private let archive: UsageArchive

    private(set) var history = UsageHistory()
    private(set) var state: State = .idle

    /// Automatic refreshes closer together than this do nothing: Home Assistant adds a row every 5 minutes.
    private static let minimumRefreshInterval: TimeInterval = 55
    /// How many older days' power curves to keep in memory.
    private static let keptCurves = 7

    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var running: Task<Error?, Never>?
    /// Power curves of days too old for `history`, by midnight, last used at the end.
    private var curves: [(day: Date, samples: [PowerSample])] = []
    private var curveFailure: (day: Date, message: String)?

    init(device: SmartDevice, client: HomeAssistantClient, timeZone: TimeZone) {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        self.calendar = calendar
        archive = UsageArchive(
            client: client, powerSensor: device.powerSensor, energySensor: device.energySensor,
            calendar: calendar, file: Self.file(for: device.id)
        )
    }

    /// Named "History": `LegacyCleanup` deletes the folder earlier versions used.
    private static func file(for deviceID: String) -> URL {
        URL.applicationSupportDirectory
            .appending(path: "History", directoryHint: .isDirectory)
            .appending(path: "\(deviceID).json")
    }

    // MARK: Refreshing

    /// Refreshes unless that just happened. Returns the error, for the caller's backoff.
    @discardableResult
    func refreshIfNeeded() async -> Error? {
        if running == nil, let lastRefresh, abs(lastRefresh.timeIntervalSinceNow) < Self.minimumRefreshInterval { return nil }
        return await refresh()
    }

    /// Joins the refresh that's already running, if any. It runs in its own task, so leaving
    /// the screen that started it doesn't stop it for the next one.
    @discardableResult
    func refresh() async -> Error? {
        if let running { return await running.value }
        if state == .idle { state = .loading }
        let task = Task { await topUp() }
        running = task
        return await task.value
    }

    private func topUp() async -> Error? {
        defer { running = nil }
        history = await archive.saved()
        do {
            try await archive.topUp { [weak self] updated in await self?.show(updated) }
            lastRefresh = Date()
            state = .loaded
            return nil
        } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
            return error
        }
    }

    private func show(_ updated: UsageHistory) { history = updated }

    /// Call before replacing this model, so that two never write the same file.
    func stop() { running?.cancel() }

    // MARK: Figures

    /// Nil if nothing was recorded today (yet).
    func todayKWh(now: Date = Date()) -> Double? {
        history.energyUsed(in: UsagePeriod(.day, containing: now, calendar: calendar).interval)
    }

    /// A day's power curve, or nil while it isn't loaded.
    func powerCurve(on day: DateInterval) -> [PowerSample]? {
        history.power(on: day) ?? curves.first { $0.day == day.start }?.samples
    }

    /// Why a day's power curve couldn't be loaded.
    func powerCurveError(on day: DateInterval) -> String? {
        curveFailure?.day == day.start ? curveFailure?.message : nil
    }

    /// Loads a past day's power curve if it isn't here. Today's comes with `refresh()`.
    func loadPowerCurve(on day: DateInterval) async {
        guard day.end <= Date(), history.power(on: day) == nil else { return }
        if let index = curves.firstIndex(where: { $0.day == day.start }) {
            if index != curves.count - 1 {
                let used = curves.remove(at: index)
                curves.append(used)
            }
            return
        }
        do {
            let samples = try await archive.power(on: day)
            curves.removeAll { $0.day == day.start }
            curves.append((day.start, samples))
            if curves.count > Self.keptCurves { curves.removeFirst() }
            if curveFailure?.day == day.start { curveFailure = nil }
        } catch {
            if !Task.isCancelled { curveFailure = (day.start, error.localizedDescription) }
        }
    }
}
