import Foundation

/// What a device can do. Screens are built from capabilities, so new device types slot in.
public enum DeviceCapability: String, Sendable, Codable, Hashable, CaseIterable {
    /// On/off (`switch_1`).
    case switchable
    /// Live power/energy readings (`cur_power`, `add_ele`).
    case metering
    /// Device-side countdown timer (`countdown_1`).
    case countdown
}

public struct SmartDevice: Identifiable, Sendable, Codable, Hashable {
    public var id: String
    public var name: String
    /// Tuya category code, e.g. `cz` for sockets.
    public var category: String?
    public var isOnline: Bool
    public var capabilities: Set<DeviceCapability>

    public init(id: String, name: String, category: String?, isOnline: Bool, capabilities: Set<DeviceCapability>) {
        self.id = id
        self.name = name
        self.category = category
        self.isOnline = isOnline
        self.capabilities = capabilities
    }

    public init(info: TuyaDeviceInfo, specification: TuyaSpecification?) {
        let codes = Set((specification?.status ?? []).map(\.code) + (specification?.functions ?? []).map(\.code))
        var capabilities: Set<DeviceCapability> = []
        if codes.contains("switch_1") { capabilities.insert(.switchable) }
        if codes.contains("cur_power") || codes.contains("add_ele") { capabilities.insert(.metering) }
        if codes.contains("countdown_1") { capabilities.insert(.countdown) }
        self.init(
            id: info.id,
            name: info.name,
            category: info.category ?? specification?.category,
            isOnline: info.online ?? false,
            capabilities: capabilities
        )
    }
}
