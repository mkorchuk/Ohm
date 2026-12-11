import Foundation
import OhmKit
import Security

/// Where the app's Tuya credentials came from.
enum CredentialSource: Equatable {
    case keychain
    /// Debug builds only: `DevSecrets.json`, copied from the git-ignored `Secrets.local.json`.
    case devFile
    case none
}

/// Stores Tuya credentials in the Keychain (iCloud-synced when the entitlement allows it).
enum CredentialStore {
    private static let service = "com.maxkorchuk.ohm.tuya"
    private static let account = "credentials"

    static func load() -> TuyaCredentials? {
        for synchronizable in [true, false] {
            var query = baseQuery(synchronizable: synchronizable)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
               let data = item as? Data,
               let credentials = try? JSONDecoder().decode(TuyaCredentials.self, from: data) {
                return credentials
            }
        }
        return nil
    }

    static func save(_ credentials: TuyaCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        delete()
        // Prefer an iCloud-synced item so iPhone and Mac share it; fall back to local-only
        // (e.g. in the simulator, or when the build has no keychain entitlement).
        for synchronizable in [true, false] {
            var query = baseQuery(synchronizable: synchronizable)
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            if SecItemAdd(query as CFDictionary, nil) == errSecSuccess { return }
        }
        throw CocoaError(.fileWriteUnknown)
    }

    static func delete() {
        for synchronizable in [true, false] {
            SecItemDelete(baseQuery(synchronizable: synchronizable) as CFDictionary)
        }
    }

    private static func baseQuery(synchronizable: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Debug builds only: credentials bundled from `Secrets.local.json`.
    static func loadDevSecrets() -> TuyaCredentials? {
        #if DEBUG
        struct DevSecrets: Decodable { var accessId: String; var accessSecret: String; var baseURL: String }
        guard let url = Bundle.main.url(forResource: "DevSecrets", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let secrets = try? JSONDecoder().decode(DevSecrets.self, from: data),
              !secrets.accessId.isEmpty, !secrets.accessSecret.isEmpty,
              let baseURL = URL(string: secrets.baseURL)
        else { return nil }
        return TuyaCredentials(accessID: secrets.accessId, accessSecret: secrets.accessSecret, baseURL: baseURL)
        #else
        return nil
        #endif
    }
}
