import CryptoKit
import Foundation

/// `Shelly.GetDeviceInfo`, the parts setup needs. The plug answers it even when it has a password.
public struct PlugInfo: Sendable, Equatable {
    /// The plug's own ID, e.g. `shellyplugmg3-aabbcc001122`. Its password is tied to it.
    public var id: String
    /// 12 lowercase hex digits, the same as `SmartDevice.id`.
    public var mac: String
    /// Model code, e.g. `S3PL-30110EU`.
    public var model: String
    public var generation: Int
    public var hasPassword: Bool

    public init(id: String, mac: String, model: String, generation: Int, hasPassword: Bool) {
        self.id = id
        self.mac = mac
        self.model = model
        self.generation = generation
        self.hasPassword = hasPassword
    }

    init(_ json: JSONValue) throws {
        guard let id = json["id"]?.stringValue, !id.isEmpty,
              let mac = json["mac"]?.stringValue?.lowercased(), mac.count == 12, mac.allSatisfy(\.isHexDigit),
              let hasPassword = json["auth_en"]?.boolValue
        else { throw PlugLinkError.badResponse }
        self.init(
            id: id, mac: mac, model: json["model"]?.stringValue ?? "",
            generation: json["gen"]?.intValue ?? 1, hasPassword: hasPassword
        )
    }

    /// The same plugs `DiscoveredPlug` accepts. That one goes by Home Assistant's model name, which
    /// the plug doesn't know, so this goes by the model code (`S3PL-…`) or the ID.
    public var isSupportedPlug: Bool {
        let model = model.uppercased()
        return generation >= 2 && !model.hasPrefix("SH")
            && (model.dropFirst(2).hasPrefix("PL-") || id.lowercased().contains("plug"))
    }
}

/// A Wi-Fi network the plug itself can see (so 2.4 GHz only).
public struct WiFiNetwork: Sendable, Equatable, Identifiable {
    public var ssid: String
    /// Shelly's number for the security type: 0 is open, 5 is WPA2 Enterprise.
    public var auth: Int
    /// dBm
    public var rssi: Int

    public var id: String { ssid }
    public var isOpen: Bool { auth == 0 }
    /// Enterprise networks need a user name, which plugs can't store.
    public var isSupported: Bool { auth != 5 }

    public init(ssid: String, auth: Int, rssi: Int) {
        self.ssid = ssid
        self.auth = auth
        self.rssi = rssi
    }

    /// Strongest first, one row per name. Hidden networks have no name and are left out.
    static func list(_ json: JSONValue) -> [WiFiNetwork] {
        let all = (json["results"]?.arrayValue ?? []).compactMap { item -> WiFiNetwork? in
            guard let ssid = item["ssid"]?.stringValue, !ssid.isEmpty else { return nil }
            return WiFiNetwork(ssid: ssid, auth: item["auth"]?.intValue ?? 3, rssi: item["rssi"]?.intValue ?? -100)
        }
        return Dictionary(grouping: all, by: \.ssid)
            .compactMap { $0.value.max { $0.rssi < $1.rssi } }
            .sorted { ($1.rssi, $0.ssid) < ($0.rssi, $1.ssid) }
    }
}

public struct WiFiCredentials: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var ssid: String
    /// Nil for an open network.
    public var password: String?

    public init(ssid: String, password: String?) {
        self.ssid = ssid
        self.password = password?.isEmpty == true ? nil : password
    }

    /// Without the password, so it can't end up in a log.
    public var description: String { "Wi-Fi \(ssid)" }
    public var debugDescription: String { description }
}

/// The password that protects a plug's own web page and commands.
public enum PlugPassword {
    /// 20 random characters without look-alikes (0/O, 1/l/I), in groups that are easy to retype.
    public static func suggested() -> String {
        let characters = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return (0..<4).map { _ in
            String((0..<5).map { _ in characters.randomElement()! })
        }.joined(separator: "-")
    }

    /// Plain ASCII only, so the plug and Home Assistant can't disagree about how it's encoded.
    public static func isAcceptable(_ password: String) -> Bool {
        password.count >= 8 && password.count <= 64 && password.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }

    /// What the plug stores instead of the password.
    static func digest(_ password: String, plugID: String) -> String {
        SHA256.hash(data: Data("admin:\(plugID):\(password)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

extension PlugLink {
    func deviceInfo() async throws -> PlugInfo {
        try PlugInfo(try await call("Shelly.GetDeviceInfo", params: nil, timeout: .seconds(15)))
    }

    /// A scan takes up to 20 seconds.
    func scanWiFi() async throws -> [WiFiNetwork] {
        WiFiNetwork.list(try await call("WiFi.Scan", params: nil, timeout: .seconds(40)))
    }

    func configure(_ component: String, _ config: JSONValue, id: Int? = nil) async throws {
        var params: [String: JSONValue] = ["config": config]
        params["id"] = id.map { .int($0) }
        _ = try await call("\(component).SetConfig", params: params, timeout: .seconds(15))
    }

    func joinWiFi(_ wifi: WiFiCredentials) async throws {
        let station: JSONValue = [
            "ssid": .string(wifi.ssid), "pass": wifi.password.map { .string($0) } ?? .null, "enable": true,
        ]
        try await withoutMessage { try await configure("WiFi", ["sta": station]) }
    }

    /// State (`disconnected`, `connecting`, `connected`, `got ip`), network and address.
    func wifiStatus() async throws -> (state: String, ssid: String?, address: String?) {
        let json = try await call("WiFi.GetStatus", params: nil, timeout: .seconds(15))
        guard let state = json["status"]?.stringValue else { throw PlugLinkError.badResponse }
        return (state, json["ssid"]?.stringValue, json["sta_ip"]?.stringValue)
    }

    func setPassword(_ password: String, plugID: String) async throws {
        let params: [String: JSONValue] = [
            "user": "admin", "realm": .string(plugID), "ha1": .string(PlugPassword.digest(password, plugID: plugID)),
        ]
        try await withoutMessage { _ = try await call("Shelly.SetAuth", params: params, timeout: .seconds(15)) }
    }

    /// For calls that carry a secret: the plug's complaint may quote it.
    private func withoutMessage(_ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch PlugLinkError.refused(let method, let code, _) {
            throw PlugLinkError.refused(method: method, code: code, message: nil)
        }
    }
}
