import Foundation
import Observation
import OhmKit

/// Live state for one plug screen. The screen polls `refresh()` while it's visible.
@Observable
final class PlugModel {
    /// Kept up to date by the screen when the plug is renamed or edited.
    var device: SmartDevice
    private let plug: ShellyPlug

    private(set) var reading: PlugReading?
    private(set) var isOnline = true
    private(set) var lastError: String?
    private(set) var isSending = false
    private(set) var lastUpdated: Date?

    enum SchedulesState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    private(set) var schedules: [PlugSchedule] = []
    /// Schedules on the plug that aren't plain on/off times. Left untouched.
    private(set) var otherTimerCount = 0
    private(set) var schedulesState: SchedulesState = .loading

    init(device: SmartDevice, client: HomeAssistantClient) {
        self.device = device
        self.plug = ShellyPlug(client: client, deviceID: device.homeAssistantID)
    }

    var computerState: ComputerPowerState {
        reading.map { ComputerPowerState(reading: $0) } ?? .unknown
    }

    /// Switching off now would cut a running PC's power, so ask first.
    var wouldCutRunningPC: Bool { reading.map(device.wouldCutRunningPC) ?? false }

    /// Reads the plug. Returns the error, if any, for the caller's backoff.
    @discardableResult
    func refresh() async -> Error? {
        do {
            reading = try await plug.reading()
            isOnline = true
            lastUpdated = Date()
            lastError = nil
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            // Without a fresh reading, switching off can't be judged safe, so drop the old one.
            reading = nil
            isOnline = (error as? HomeAssistantError)?.isAboutThePlug != true
            lastError = error.localizedDescription
            return error
        }
    }

    func setPower(_ isOn: Bool) async {
        await send {
            try await self.plug.setSwitch(isOn)
            self.reading?.isOn = isOn
            try? await Task.sleep(for: .milliseconds(800)) // Let the wattage settle.
        }
    }

    /// Sends a command, then reads the plug again. A failed command's message stays on screen.
    private func send(_ command: () async throws -> Void) async {
        isSending = true
        defer { isSending = false }
        do {
            try await command()
            await refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Countdown

    var hasCountdown: Bool { device.capabilities.contains(.countdown) }

    /// When the running countdown ends, from the plug itself.
    var countdownEnds: Date? { reading?.countdownEnds }

    /// The switch state the countdown will set when it ends (it flips the switch).
    var countdownTurnsOn: Bool { !(reading?.isOn ?? false) }

    func startCountdown(seconds: Int) async {
        await send { try await self.plug.startCountdown(seconds: seconds) }
    }

    func cancelCountdown() async {
        await send { try await self.plug.cancelCountdown() }
    }

    // MARK: Schedules

    func loadSchedules() async {
        schedulesState = .loaded
    }

    /// Adds or updates a schedule. Returns an error message, or nil on success.
    func save(_ schedule: PlugSchedule) async -> String? {
        "Schedules aren't built yet."
    }

    func setEnabled(_ enabled: Bool, for schedule: PlugSchedule) async {}

    func delete(_ schedule: PlugSchedule) async -> String? { nil }
}
