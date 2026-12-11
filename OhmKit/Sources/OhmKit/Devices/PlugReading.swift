import Foundation

/// A smart plug's state, decoded from Tuya data points into real units.
public struct PlugReading: Sendable, Equatable {
    public var isOn: Bool?
    public var powerWatts: Double?
    public var voltageVolts: Double?
    public var currentAmps: Double?
    /// Energy counter (`add_ele`). Tuya resets it periodically, so treat it as a counter, not a lifetime total.
    public var energyKWh: Double?
    public var countdownSeconds: Int?
    public var powerOnBehavior: PowerOnBehavior?
    public var faultCode: Int?

    /// What the plug does when mains power returns after an outage (`relay_status`).
    public enum PowerOnBehavior: String, Sendable, Equatable {
        case off, on, lastState

        init?(tuyaValue: String) {
            switch tuyaValue {
            case "0", "power_off", "off": self = .off
            case "1", "power_on", "on": self = .on
            case "2", "last", "memory": self = .lastState
            default: return nil
            }
        }
    }

    /// Typical scales for Tuya metering plugs, used when the specification isn't available.
    static let defaultScales: [String: (scale: Int, unit: String)] = [
        "cur_power": (1, "W"),
        "cur_voltage": (1, "V"),
        "cur_current": (0, "mA"),
        "add_ele": (3, "kwh"),
    ]

    public init(dataPoints: [TuyaDataPoint], specification: TuyaSpecification? = nil) {
        let values = Dictionary(dataPoints.map { ($0.code, $0.value) }, uniquingKeysWith: { _, last in last })

        func scaled(_ code: String) -> (value: Double, unit: String)? {
            guard let raw = values[code]?.intValue else { return nil }
            let spec = specification?.statusItem(code)?.integerSpec
            let fallback = Self.defaultScales[code]
            let scale = spec?.scale ?? fallback?.scale ?? 0
            let unit = spec?.unit ?? fallback?.unit ?? ""
            return (Double(raw) / pow(10, Double(scale)), unit)
        }

        isOn = values["switch_1"]?.boolValue
        powerWatts = scaled("cur_power")?.value
        voltageVolts = scaled("cur_voltage")?.value
        if let current = scaled("cur_current") {
            currentAmps = current.unit.lowercased() == "ma" ? current.value / 1000 : current.value
        }
        energyKWh = scaled("add_ele")?.value
        countdownSeconds = values["countdown_1"]?.intValue
        powerOnBehavior = values["relay_status"]?.stringValue.flatMap(PowerOnBehavior.init(tuyaValue:))
        faultCode = values["fault"]?.intValue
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
