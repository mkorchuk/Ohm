import Foundation
import Observation
import OhmKit

/// Live state for one plug screen. The screen polls `refresh()` while it's visible.
@Observable
final class PlugModel {
    /// Kept up to date by the screen when the plug is renamed or edited.
    var device: SmartDevice {
        didSet {
            guard device.homeAssistantID != oldValue.homeAssistantID else { return }
            plug = ShellyPlug(client: client, deviceID: device.homeAssistantID)
            scheduleStore = PlugScheduleStore(plug: plug)
        }
    }
    private let client: HomeAssistantClient
    private var plug: ShellyPlug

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
    private(set) var otherScheduleCount = 0
    private(set) var schedulesState: SchedulesState = .loading
    /// Why the last reload failed, while an older list is still shown.
    private(set) var schedulesError: String?
    /// IDs of the schedules being turned on or off right now.
    private(set) var busySchedules: Set<Int> = []
    /// The zone schedule times are in; nil until the plug reports one.
    private(set) var plugTimeZone: TimeZone?
    private var scheduleStore: PlugScheduleStore
    /// Goes up when a change starts and ends, so a list read in between isn't used.
    private var scheduleChanges = 0

    struct Countdown: Equatable {
        var ends: Date
        /// The switch state it sets when it ends (it flips the switch).
        var turnsOn: Bool
    }

    /// The running countdown, from the plug itself. It keeps running while the plug can't be
    /// read, so a failed reading doesn't clear it before its end.
    private(set) var countdown: Countdown?

    /// Goes up when a command starts and ends, so a reading taken in between isn't used.
    private var commands = 0
    /// A failed command's message stays until then, even if the next reading works.
    private var keepErrorUntil = Date.distantPast

    init(device: SmartDevice, client: HomeAssistantClient) {
        self.device = device
        self.client = client
        let plug = ShellyPlug(client: client, deviceID: device.homeAssistantID)
        self.plug = plug
        self.scheduleStore = PlugScheduleStore(plug: plug)
    }

    var computerState: ComputerPowerState {
        reading.map { ComputerPowerState(reading: $0) } ?? .unknown
    }

    /// Switching off now would cut a running PC's power, so ask first.
    var wouldCutRunningPC: Bool { reading.map(device.wouldCutRunningPC) ?? false }

    /// Reads the plug. Returns the error, if any, for the caller's backoff.
    @discardableResult
    func refresh() async -> Error? {
        let commandsBefore = commands
        do {
            let fresh = try await plug.reading()
            guard commandsBefore == commands else { return nil } // Read before a command, so out of date.
            reading = fresh
            countdown = fresh.countdownEnds.map { Countdown(ends: $0, turnsOn: fresh.isOn != true) }
            isOnline = true
            lastUpdated = Date()
            if Date() > keepErrorUntil { lastError = nil }
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            // Without a fresh reading, switching off can't be judged safe, so drop the old one.
            reading = nil
            if let countdown, countdown.ends <= Date() { self.countdown = nil }
            isOnline = (error as? HomeAssistantError)?.isAboutThePlug != true
            lastError = error.localizedDescription
            return error
        }
    }

    /// Switches the plug. Switching off a PC's plug reads it first, whatever the screen shows.
    /// - Parameter confirmed: the user chose to cut the power of a running PC.
    /// - Returns: false if nothing was switched because the PC may be running. Ask the user then.
    func setPower(_ isOn: Bool, confirmed: Bool = false) async -> Bool {
        var isPCRunning = false
        await send {
            if isOn || confirmed {
                try await self.plug.setSwitch(isOn)
            } else if let running = try await self.plug.switchOff(self.device) {
                self.reading = running
                isPCRunning = true
                return
            }
            self.reading?.isOn = isOn
            self.reading?.powerWatts = isOn ? nil : 0 // Unknown until it's read again.
            try? await Task.sleep(for: .milliseconds(800)) // Let the wattage settle.
        }
        return !isPCRunning
    }

    /// Sends a command, then reads the plug again. A failed command's message stays on screen for a while.
    private func send(_ command: () async throws -> Void) async {
        isSending = true
        defer { isSending = false }
        commands += 1
        lastError = nil
        keepErrorUntil = .distantPast
        do {
            try await command()
            commands += 1
            await refresh()
        } catch {
            commands += 1
            lastError = error.localizedDescription
            keepErrorUntil = Date().addingTimeInterval(15)
        }
    }

    // MARK: Countdown

    var hasCountdown: Bool { device.capabilities.contains(.countdown) }

    /// Starts a countdown that ends with the plug on or off, as the user was told it would.
    func startCountdown(seconds: Int, turningOn: Bool) async {
        await send { try await self.plug.startCountdown(seconds: seconds, from: !turningOn) }
    }

    func cancelCountdown() async {
        await send { try await self.plug.cancelCountdown() }
    }

    // MARK: Schedules

    /// For showing dates. Until the plug reports its zone, this device's is the best guess.
    var scheduleTimeZone: TimeZone { plugTimeZone ?? .current }

    /// Says which time zone schedules use, when the plug's clock and this device's differ.
    var timeZoneNote: String? {
        guard let plugTimeZone, !plugTimeZone.matches(.current) else { return nil }
        let name = plugTimeZone.localizedName(for: .generic, locale: .current) ?? plugTimeZone.identifier
        return "Times are in the plug's time zone: \(name)."
    }

    func loadSchedules() async {
        let changes = scheduleChanges
        do {
            let contents = try await scheduleStore.load()
            guard changes == scheduleChanges else { return } // Read before a change, so out of date.
            schedules = contents.schedules
            otherScheduleCount = contents.otherCount
            plugTimeZone = contents.timeZone
            schedulesState = .loaded
            schedulesError = nil
        } catch is CancellationError {
            return
        } catch {
            // A list that's already on screen is more useful than only an error.
            if schedulesState == .loaded {
                schedulesError = error.localizedDescription
            } else {
                schedulesState = .failed(error.localizedDescription)
            }
        }
    }

    /// Adds a schedule, or changes `original`: the one the editor opened with, not the list's
    /// current one, which may have become something the user never saw.
    /// Returns an error message, or nil on success.
    func save(_ schedule: PlugSchedule, replacing original: PlugSchedule?) async -> String? {
        await changeSchedules {
            self.show(try await self.scheduleStore.save(schedule, replacing: original))
        }
    }

    /// Returns an error message, or nil on success.
    func setEnabled(_ isEnabled: Bool, for schedule: PlugSchedule) async -> String? {
        guard let id = schedule.jobID, !busySchedules.contains(id) else { return nil }
        busySchedules.insert(id)
        defer { busySchedules.remove(id) }
        return await changeSchedules {
            var optimistic = schedule
            optimistic.isEnabled = isEnabled
            self.show(optimistic)
            do {
                self.show(try await self.scheduleStore.setEnabled(isEnabled, for: schedule))
            } catch {
                self.show(schedule)
                throw error
            }
        }
    }

    /// - Parameter schedule: as the user saw it.
    /// - Returns: an error message, or nil on success.
    func delete(_ schedule: PlugSchedule) async -> String? {
        await changeSchedules {
            try await self.scheduleStore.delete(schedule)
            self.schedules.removeAll { $0.jobID == schedule.jobID }
        }
    }

    private func show(_ schedule: PlugSchedule) {
        schedules.removeAll { $0.jobID == schedule.jobID }
        schedules.append(schedule)
        schedules.sort(by: PlugSchedule.isEarlier)
    }

    private func changeSchedules(_ change: () async throws -> Void) async -> String? {
        scheduleChanges += 1
        do {
            try await change()
            scheduleChanges += 1
            return nil
        } catch {
            scheduleChanges += 1
            // The plug may have done it even though the answer got lost, or the list was out of date.
            Task { await loadSchedules() }
            return error.localizedDescription
        }
    }
}
