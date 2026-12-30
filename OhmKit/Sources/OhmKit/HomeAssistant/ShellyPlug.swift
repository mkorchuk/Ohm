import Foundation

/// One Shelly plug, controlled through Home Assistant with the plug's own methods.
public struct ShellyPlug: Sendable {
    public let client: HomeAssistantClient
    /// Home Assistant's device ID.
    public let deviceID: String

    public init(client: HomeAssistantClient, deviceID: String) {
        self.client = client
        self.deviceID = deviceID
    }

    // MARK: Switch

    /// A fresh reading from the plug itself.
    public func reading() async throws -> PlugReading {
        PlugReading(status: try await client.command("Switch.GetStatus", params: ["id": 0], deviceID: deviceID))
    }

    public func setSwitch(_ isOn: Bool) async throws {
        try await run("Switch.Set", ["id": 0, "on": .bool(isOn)])
    }

    /// Switches the plug off, unless that would cut the power of a PC that's running.
    ///
    /// The plug is read right before, because a reading on screen can be older than the PC's start.
    /// If it can't be read, this throws and switches nothing.
    /// - Returns: nil if the plug is off now, or the reading that shows the PC (possibly) running.
    public func switchOff(_ device: SmartDevice) async throws -> PlugReading? {
        if device.powersPC {
            let fresh = try await reading()
            if device.wouldCutRunningPC(fresh) { return fresh }
        }
        try await setSwitch(false)
        return nil
    }

    /// After `seconds` the plug flips its switch by itself.
    ///
    /// `Switch.Set` always sets the switch too, so this sends back the state the plug reports
    /// right now. A stale state could cut the PC's power, so without a fresh one it fails.
    /// - Parameter expected: the state the user was shown. If the plug has been switched since, the
    ///   countdown would do the opposite of what they asked for, so it isn't started.
    /// - Returns: the switch state the countdown started from.
    @discardableResult
    public func startCountdown(seconds: Int, from expected: Bool? = nil) async throws -> Bool {
        let isOn = try await currentState()
        if let expected, expected != isOn {
            throw HomeAssistantError.plug("It was just switched \(isOn ? "on" : "off"). Check the timer and start it again.")
        }
        try await run("Switch.Set", ["id": 0, "on": .bool(isOn), "toggle_after": .int(seconds)])
        return isOn
    }

    /// Stops the countdown by sending the current state again without one, then checks it's gone.
    public func cancelCountdown() async throws {
        let isOn = try await currentState()
        try await run("Switch.Set", ["id": 0, "on": .bool(isOn)])
        if try await reading().countdownEnds != nil {
            throw HomeAssistantError.plug("The timer is still running.")
        }
    }

    private func currentState() async throws -> Bool {
        guard let isOn = try await reading().isOn else {
            throw HomeAssistantError.plug("It didn't report its switch state.")
        }
        return isOn
    }

    // MARK: Schedules

    public func scheduleJobs() async throws -> [ShellyScheduleJob] {
        struct List: Decodable, Sendable { var jobs: [ShellyScheduleJob]? }
        let list: List = try await client.command("Schedule.List", deviceID: deviceID)
        return list.jobs ?? []
    }

    /// Adds `job` (its `id` is ignored) and returns the ID the plug gave it.
    @discardableResult
    public func createSchedule(_ job: ShellyScheduleJob) async throws -> Int {
        struct Created: Decodable, Sendable { var id: Int }
        let created: Created = try await client.command("Schedule.Create", params: job.params(withID: false), deviceID: deviceID)
        return created.id
    }

    public func updateSchedule(_ job: ShellyScheduleJob) async throws {
        try await run("Schedule.Update", job.params(withID: true))
    }

    public func setScheduleEnabled(_ isEnabled: Bool, id: Int) async throws {
        try await run("Schedule.Update", ["id": .int(id), "enable": .bool(isEnabled)])
    }

    public func deleteSchedule(id: Int) async throws {
        try await run("Schedule.Delete", ["id": .int(id)])
    }

    /// The time zone the plug's schedules run in (IANA name), or nil if none is set.
    ///
    /// The plug's answer also holds its location, so nothing else in it is read or logged.
    public func timeZoneID() async throws -> String? {
        struct Config: Decodable, Sendable {
            struct Location: Decodable, Sendable { var tz: String? }
            var location: Location?
        }
        let config: Config = try await client.command("Sys.GetConfig", deviceID: deviceID)
        return config.location?.tz
    }

    // MARK: Anything else

    /// Runs a method and ignores what the plug answers.
    public func run(_ method: String, _ params: [String: JSONValue]? = nil) async throws {
        let _: JSONValue = try await client.command(method, params: params, deviceID: deviceID)
    }
}

/// The plug's answer to `Switch.GetStatus`, the parts Ohm uses.
public struct ShellySwitchStatus: Decodable, Sendable, Equatable {
    public var output: Bool?
    /// W
    public var apower: Double?
    /// V
    public var voltage: Double?
    /// A
    public var current: Double?
    /// Seconds since 1970. Present only while a countdown runs.
    public var timer_started_at: Double?
    /// Seconds.
    public var timer_duration: Double?
}

/// A schedule as the plug stores it. The plug runs it by itself, with Home Assistant and the internet off.
public struct ShellyScheduleJob: Decodable, Sendable, Equatable, Identifiable {
    public struct Call: Decodable, Sendable, Equatable {
        public var method: String
        public var params: JSONValue?

        public init(method: String, params: JSONValue? = nil) {
            self.method = method
            self.params = params
        }
    }

    public var id: Int
    public var enable: Bool
    /// `second minute hour day month weekday [year]`, in the plug's time zone. Weekday 0 or 7 is Sunday.
    public var timespec: String
    public var calls: [Call]

    public init(id: Int = 0, enable: Bool = true, timespec: String, calls: [Call]) {
        self.id = id
        self.enable = enable
        self.timespec = timespec
        self.calls = calls
    }

    func params(withID: Bool) -> [String: JSONValue] {
        var params: [String: JSONValue] = [
            "enable": .bool(enable),
            "timespec": .string(timespec),
            "calls": .array(calls.map { call in
                var object: [String: JSONValue] = ["method": .string(call.method)]
                object["params"] = call.params
                return .object(object)
            }),
        ]
        if withID { params["id"] = .int(id) }
        return params
    }
}
