import Foundation

/// A smart plug's state, read from the plug itself.
public struct PlugReading: Sendable, Equatable {
    public var isOn: Bool?
    public var powerWatts: Double?
    public var voltageVolts: Double?
    public var currentAmps: Double?
    /// When the running countdown flips the switch; nil while none runs.
    public var countdownEnds: Date?

    public init(
        isOn: Bool? = nil, powerWatts: Double? = nil, voltageVolts: Double? = nil,
        currentAmps: Double? = nil, countdownEnds: Date? = nil
    ) {
        self.isOn = isOn
        self.powerWatts = powerWatts
        self.voltageVolts = voltageVolts
        self.currentAmps = currentAmps
        self.countdownEnds = countdownEnds
    }

    public init(status: ShellySwitchStatus) {
        self.init(
            isOn: status.output,
            powerWatts: status.apower,
            voltageVolts: status.voltage,
            currentAmps: status.current,
            countdownEnds: status.timer_started_at.flatMap { start in
                status.timer_duration.map { Date(timeIntervalSince1970: start + $0) }
            }
        )
    }
}

/// What the plugged-in computer is doing, inferred from the plug.
public enum ComputerPowerState: Sendable, Equatable {
    /// Plug relay is off: no power at all.
    case unpowered
    /// Plug is on but the draw is tiny: the PC is shut down or asleep.
    case standby
    /// Plug is on and the PC is drawing real load.
    case running
    case unknown

    /// - Parameter runningThresholdWatts: draw above which the PC counts as running.
    public init(reading: PlugReading, runningThresholdWatts: Double = 15) {
        switch (reading.isOn, reading.powerWatts) {
        case (false?, _): self = .unpowered
        case (true?, let watts?): self = watts >= runningThresholdWatts ? .running : .standby
        default: self = .unknown
        }
    }
}
