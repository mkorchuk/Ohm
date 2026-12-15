import Foundation
import Observation
import OhmKit

/// Live state for one plug screen. The screen polls `refresh()` while it's visible.
@Observable
final class PlugModel {
    let device: SmartDevice
    private let client: TuyaClient

    private(set) var reading: PlugReading?
    private(set) var specification: TuyaSpecification?
    private(set) var lastError: String?
    private(set) var isSending = false
    private(set) var lastUpdated: Date?

    // Schedules (Tuya cloud timers) and the plug's countdown.
    enum SchedulesState: Equatable {
        case loading
        case loaded
        /// The cloud project hasn't subscribed to Tuya's Device Timer API yet.
        case notSubscribed
        case failed(String)
    }

    private(set) var schedules: [PlugSchedule] = []
    /// Timers made elsewhere (e.g. Smart Life) that aren't plain on/off schedules. Left untouched.
    private(set) var otherTimerCount = 0
    private(set) var schedulesState: SchedulesState = .loading
    /// When the running countdown ends, as best we know.
    private(set) var countdownEnds: Date?

    static let timerNotSubscribedCodes: Set<Int> = [28841101, 28841105, 28841106]

    init(device: SmartDevice, client: TuyaClient) {
        self.device = device
        self.client = client
    }

    var computerState: ComputerPowerState {
        reading.map { ComputerPowerState(reading: $0) } ?? .unknown
    }

    /// Specifications don't change, so fetch each one once per launch, not per screen visit.
    private static var specifications: [String: TuyaSpecification] = [:]

    /// One poll: the specification (first time only) and the plug's current state.
    /// Returns the error, if any, for the caller's backoff.
    func poll() async -> Error? {
        if specification == nil {
            if let cached = Self.specifications[device.id] {
                specification = cached
            } else if let fetched = try? await client.specification(device.id) {
                Self.specifications[device.id] = fetched
                specification = fetched
            }
        }
        return await refresh()
    }

    @discardableResult
    func refresh() async -> Error? {
        do {
            let points = try await client.deviceStatus(device.id)
            let fresh = PlugReading(dataPoints: points, specification: specification)
            reading = fresh
            lastUpdated = Date()
            lastError = nil
            trackCountdown(fresh.countdownSeconds)
            return nil
        } catch {
            lastError = Self.describe(error)
            return error
        }
    }

    func setPower(_ isOn: Bool) async {
        isSending = true
        defer { isSending = false }
        do {
            try await client.setSwitch(isOn, deviceID: device.id)
            reading?.isOn = isOn
            try? await Task.sleep(for: .milliseconds(800))
            await refresh()
        } catch {
            lastError = Self.describe(error)
        }
    }

    // MARK: Countdown

    /// The switch state the countdown will set when it ends (it flips the switch).
    var countdownTurnsOn: Bool { !(reading?.isOn ?? false) }

    var hasCountdown: Bool { device.capabilities.contains(.countdown) }

    func startCountdown(seconds: Int) async {
        await sendCountdown(seconds)
    }

    func cancelCountdown() async {
        await sendCountdown(0)
    }

    private func sendCountdown(_ seconds: Int) async {
        isSending = true
        defer { isSending = false }
        do {
            try await client.setCountdown(seconds, deviceID: device.id)
            reading?.countdownSeconds = seconds
            countdownEnds = seconds > 0 ? Date().addingTimeInterval(TimeInterval(seconds)) : nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Tuya reports the countdown's remaining seconds, but not on every change, so keep
    /// our own end date once we know one and only drop it when the plug reports 0.
    private func trackCountdown(_ seconds: Int?) {
        guard let seconds, seconds > 0 else {
            countdownEnds = nil
            return
        }
        if countdownEnds == nil {
            countdownEnds = Date().addingTimeInterval(TimeInterval(seconds))
        }
    }

    // MARK: Schedules

    func loadSchedules() async {
        do {
            let timers = try await client.timers(deviceID: device.id)
            let mine = timers.compactMap { PlugSchedule(timer: $0) }
            schedules = mine.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
            otherTimerCount = timers.count - mine.count
            schedulesState = .loaded
        } catch TuyaError.api(let code, _) where Self.timerNotSubscribedCodes.contains(code) {
            schedulesState = .notSubscribed
        } catch {
            schedulesState = .failed(Self.describe(error))
        }
    }

    /// Adds or updates a schedule. Returns an error message, or nil on success.
    func save(_ schedule: PlugSchedule) async -> String? {
        do {
            if schedule.timerID == nil {
                let id = try await client.addTimer(schedule.tuyaTimer(), deviceID: device.id)
                if !schedule.isEnabled {
                    try await client.setTimerEnabled(false, timerID: id, deviceID: device.id)
                }
            } else {
                try await client.updateTimer(schedule.tuyaTimer(), deviceID: device.id)
            }
            await loadSchedules()
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    func setEnabled(_ enabled: Bool, for schedule: PlugSchedule) async {
        guard let id = schedule.timerID, let index = schedules.firstIndex(where: { $0.timerID == id }) else { return }
        schedules[index].isEnabled = enabled
        do {
            try await client.setTimerEnabled(enabled, timerID: id, deviceID: device.id)
        } catch {
            schedules[index].isEnabled = !enabled
            schedulesState = .failed(Self.describe(error))
        }
    }

    func delete(_ schedule: PlugSchedule) async -> String? {
        guard let id = schedule.timerID else { return nil }
        do {
            try await client.deleteTimers([id], deviceID: device.id)
            schedules.removeAll { $0.timerID == id }
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let error as TuyaError where error.isQuotaExhausted:
            "Tuya's API call quota is used up, so Ohm can't reach your devices until it resets. To extend it, see Cloud → Cloud Services → IoT Core in the Tuya console."
        case TuyaError.api(let code, let message): "Tuya error \(code): \(message)"
        case TuyaError.http(let status): "HTTP \(status)"
        case TuyaError.commandRejected: "The plug rejected the command."
        case let error as URLError: error.localizedDescription
        default: error.localizedDescription
        }
    }
}
