import Foundation

/// What a device can do. Screens are built from capabilities, so new device types slot in.
public enum DeviceCapability: String, Sendable, Codable, Hashable, CaseIterable {
    /// On/off.
    case switchable
    /// Live power readings and energy history.
    case metering
    /// Device-side countdown timer.
    case countdown
}

/// A device on Ohm's home screen.
public struct SmartDevice: Identifiable, Sendable, Codable, Hashable {
    /// The plug's hardware address in lowercase, so PC helper links and history survive
    /// removing and re-adding the plug.
    public var id: String
    /// The name in Ohm; Home Assistant may use another.
    public var name: String
    public var model: String
    public var capabilities: Set<DeviceCapability>
    /// The plug powers a computer: warn before cutting its power, and offer the safe shutdown.
    public var powersPC: Bool

    /// Home Assistant's device ID and sensors. They can change there, so Ohm refreshes them at launch.
    public var homeAssistantID: String
    public var powerSensor: String?
    public var energySensor: String?

    public init(
        id: String, name: String, model: String, capabilities: Set<DeviceCapability>, powersPC: Bool,
        homeAssistantID: String, powerSensor: String? = nil, energySensor: String? = nil
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.capabilities = capabilities
        self.powersPC = powersPC
        self.homeAssistantID = homeAssistantID
        self.powerSensor = powerSensor
        self.energySensor = energySensor
    }

    public init(plug: DiscoveredPlug, name: String, powersPC: Bool) {
        self.init(
            id: plug.id, name: name, model: plug.model,
            capabilities: [.switchable, .metering, .countdown], powersPC: powersPC,
            homeAssistantID: plug.homeAssistantID, powerSensor: plug.powerSensor, energySensor: plug.energySensor
        )
    }

    /// Takes over what Home Assistant now says about the same plug. Name and PC setting stay.
    public mutating func update(from plug: DiscoveredPlug) {
        guard plug.id == id else { return }
        model = plug.model
        homeAssistantID = plug.homeAssistantID
        powerSensor = plug.powerSensor
        energySensor = plug.energySensor
    }

    /// Switching this plug off now would cut a running (or possibly running) PC's power.
    public func wouldCutRunningPC(_ reading: PlugReading) -> Bool {
        guard powersPC, reading.isOn != false else { return false }
        return ComputerPowerState(reading: reading) != .standby
    }
}
