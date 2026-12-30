import Foundation

/// What a Shelly device says about itself over Bluetooth before anyone connects.
///
/// iOS and macOS hide a device's real Bluetooth address, so the hardware address comes from here.
/// Layout as in Home Assistant's `aioshelly` (`ble/manufacturer_data.py`).
public struct PlugAdvertisement: Sendable, Equatable {
    /// Whether the plug can be set up now, and if not, why.
    public enum Readiness: Sendable, Equatable {
        case ready
        /// The 15-minute setup window ran out. Unplugging it opens a new one.
        case locked
        /// Someone already set a password. Only a factory reset removes it.
        case hasPassword
        /// Setup over Bluetooth is off, because the plug has been on Wi-Fi before.
        case alreadySetUp
    }

    /// Hardware address, 12 lowercase hex digits, the same as `SmartDevice.id`.
    public var mac: String
    /// The plug's model name if Ohm knows it, else nil.
    public var model: String?
    public var readiness: Readiness

    public init(mac: String, model: String?, readiness: Readiness) {
        self.mac = mac
        self.model = model
        self.readiness = readiness
    }

    /// Allterco, Shelly's maker.
    private static let companyID: UInt16 = 0x0BA9

    private enum Flag {
        static let password: UInt16 = 1 << 1
        static let remoteCalls: UInt16 = 1 << 2
        /// Firmware 2.0 and later.
        static let locked: UInt16 = 1 << 5
    }

    /// The plugs in `aioshelly`'s model list that understand the commands Ohm uses.
    private static let plugModels: [UInt16: String] = [
        0x1800: "Shelly Plus Plug S",
        0x1801: "Shelly Plus Plug UK",
        0x1803: "Shelly Plus Plug IT",
        0x1804: "Shelly Plus Plug US",
        0x1805: "Shelly Plug S Gen3",
        0x1850: "Shelly AZ Plug",
        0x1852: "Shelly Plug US Gen4",
        0x1853: "Shelly Outdoor Plug S Gen3",
        0x1854: "Shelly Plug PM Gen3",
        0x1865: "Shelly Plug M Gen3",
    ]

    /// - Parameters:
    ///   - manufacturerData: as CoreBluetooth gives it: the company ID (little-endian), then blocks.
    ///   - name: the advertised name, e.g. `ShellyPlugMG3-AABBCC001122` or just the hardware address.
    /// - Returns: nil if this isn't a Shelly device, or is one that surely isn't a plug.
    public init?(manufacturerData: Data, name: String?) {
        let bytes = [UInt8](manufacturerData)
        guard bytes.count > 2, Self.uint16(bytes[0...]) == Self.companyID else { return nil }

        var flags: UInt16?
        var blockMAC: String?
        var modelID: UInt16?
        var rest = bytes[2...]
        blocks: while let type = rest.popFirst() {
            switch type {
            case 0x01 where rest.count >= 2:
                flags = Self.uint16(rest)
                rest = rest.dropFirst(2)
            case 0x0A where rest.count >= 6:
                blockMAC = rest.prefix(6).reversed().map { String(format: "%02x", $0) }.joined()
                rest = rest.dropFirst(6)
            case 0x0B where rest.count >= 2:
                modelID = Self.uint16(rest)
                rest = rest.dropFirst(2)
            default:
                break blocks // Unknown or cut short: its length isn't known, so nothing after it can be read.
            }
        }

        // The name first, like Home Assistant, so both agree on the address.
        guard let flags, let mac = Self.macSuffix(of: name) ?? blockMAC else { return nil }
        let knownModel = modelID.flatMap { Self.plugModels[$0] }
        if knownModel == nil, let name, name.lowercased().hasPrefix("shelly"), !name.lowercased().contains("plug"),
           name.lowercased() != "shelly-" + mac {
            return nil // Named after another product, e.g. `Shelly1MiniG3-…`.
        }

        self.mac = mac
        model = knownModel
        readiness = if flags & Flag.locked != 0 { .locked }
            else if flags & Flag.password != 0 { .hasPassword }
            else if flags & Flag.remoteCalls == 0 { .alreadySetUp }
            else { .ready }
    }

    private static func uint16(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        UInt16(bytes[bytes.startIndex]) | UInt16(bytes[bytes.startIndex + 1]) << 8
    }

    private static func macSuffix(of name: String?) -> String? {
        guard let last = name?.split(separator: "-").last, last.count == 12, last.allSatisfy(\.isHexDigit) else { return nil }
        return last.lowercased()
    }
}
