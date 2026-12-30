import Foundation
import OhmKit
import Security

/// Where the Home Assistant connection (or a PC helper link) came from.
enum CredentialSource: Equatable {
    case keychain
    /// Debug builds only: `DevSecrets.json`, copied from the git-ignored `Secrets.local.json`.
    case devFile
    case none
}

/// One JSON value in the Keychain, iCloud-synced when the entitlement allows it,
/// so the iPhone and the Mac share it.
struct KeychainItem<Value: Codable> {
    let account: String
    var service = "com.maxkorchuk.ohm"

    func load() -> Value? {
        for synchronizable in [true, false] {
            var query = baseQuery(synchronizable: synchronizable)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
               let data = item as? Data,
               let value = try? JSONDecoder().decode(Value.self, from: data) {
                return value
            }
        }
        return nil
    }

    func save(_ value: Value) throws {
        let data = try JSONEncoder().encode(value)
        delete()
        // Prefer an iCloud-synced item; fall back to local-only
        // (e.g. in the simulator, or when the build has no keychain entitlement).
        for synchronizable in [true, false] {
            var query = baseQuery(synchronizable: synchronizable)
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            if SecItemAdd(query as CFDictionary, nil) == errSecSuccess { return }
        }
        throw CocoaError(.fileWriteUnknown)
    }

    func delete() {
        for synchronizable in [true, false] {
            SecItemDelete(baseQuery(synchronizable: synchronizable) as CFDictionary)
        }
    }

    private func baseQuery(synchronizable: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

/// Home Assistant's address and access token in the Keychain.
enum HomeAssistantStore {
    private static let item = KeychainItem<HomeAssistantConfig>(account: "homeAssistant")

    static func load() -> HomeAssistantConfig? { item.load() }
    static func save(_ config: HomeAssistantConfig) throws { try item.save(config) }
    static func delete() { item.delete() }

    /// Debug builds only: `haURL` + `haToken` from `Secrets.local.json`.
    static func loadDevConfig() -> HomeAssistantConfig? {
        guard let secrets = DevSecrets.load(), let address = secrets.haURL, let token = secrets.haToken else { return nil }
        return HomeAssistantConfig(address: address, token: token)
    }
}

/// PC helper links (address + token), keyed by the plug's device ID.
enum PCHelperStore {
    private static let item = KeychainItem<[String: PCHelperConfig]>(account: "pcHelpers")

    static func load() -> [String: PCHelperConfig] { item.load() ?? [:] }

    static func save(_ helpers: [String: PCHelperConfig]) throws {
        if helpers.isEmpty { item.delete() } else { try item.save(helpers) }
    }

    /// Debug builds only: `pcHelperURL` + `pcHelperToken` from `Secrets.local.json`, for its `deviceId`.
    static func loadDevHelper() -> (deviceID: String, config: PCHelperConfig)? {
        guard let secrets = DevSecrets.load(),
              let deviceID = secrets.deviceId, !deviceID.isEmpty,
              let address = secrets.pcHelperURL, let token = secrets.pcHelperToken,
              let config = PCHelperConfig(address: address, token: token)
        else { return nil }
        return (deviceID.lowercased(), config)
    }
}

/// `DevSecrets.json`: the git-ignored `Secrets.local.json`, bundled into Debug builds only.
private struct DevSecrets: Decodable {
    var haURL: String?
    var haToken: String?
    /// The hardware address of the plug that powers the PC.
    var deviceId: String?
    var pcHelperURL: String?
    var pcHelperToken: String?

    static func load() -> DevSecrets? {
        #if DEBUG
        guard let url = Bundle.main.url(forResource: "DevSecrets", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(DevSecrets.self, from: data)
        #else
        return nil
        #endif
    }
}
