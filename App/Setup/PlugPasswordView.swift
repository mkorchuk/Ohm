import OhmKit
import Security
import SwiftUI
import UniformTypeIdentifiers

/// The passwords Ohm gave to plugs, one Keychain item per plug, so saving one never touches
/// another. They're needed to open a plug's own page or to add it to Home Assistant again.
enum PlugPasswordStore {
    private static let service = "com.maxkorchuk.ohm.plugPassword"

    private static func item(_ mac: String) -> KeychainItem<String> {
        KeychainItem(account: mac.lowercased(), service: service)
    }

    static func load(mac: String) -> String? { item(mac).load() }
    static func save(_ password: String, mac: String) throws { try item(mac).save(password) }

    /// Plugs with a saved password.
    static func savedMACs() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecUseDataProtectionKeychain as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return Set(items.compactMap { $0[kSecAttrAccount as String] as? String }).sorted()
    }
}

/// Shows one plug's saved password after Face ID, Touch ID or the device passcode.
struct PlugPasswordView: View {
    @Environment(\.scenePhase) private var scenePhase
    let mac: String

    @State private var password: String?
    @State private var isMissing = false

    var body: some View {
        Form {
            Section {
                if let password {
                    LabeledContent("User name", value: "admin")
                    LabeledContent("Password") {
                        Text(password).monospaced().textSelection(.enabled)
                    }
                    Button("Copy Password") { SecretPasteboard.copy(password) }
                } else {
                    Button("Show Password") { Task { await unlock() } }
                }
                if isMissing { Text("There's no saved password for this plug.").foregroundStyle(.orange) }
            } footer: {
                Text("Plug \(mac.uppercased()). You need this password to open the plug's own web page, or to add the plug to Home Assistant again.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Plug Password")
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { password = nil }
        }
    }

    private func unlock() async {
        guard await OwnerAuthentication.unlock(reason: "Show the plug's password") else { return }
        password = PlugPasswordStore.load(mac: mac)
        isMissing = password == nil
    }
}

/// Copies a password without sharing it with other devices or keeping it for long.
enum SecretPasteboard {
    static func copy(_ secret: String) {
        #if os(iOS)
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: secret]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)]
        )
        #else
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(secret, forType: .string)
        // Asks clipboard managers not to keep it (nspasteboard.org).
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        #endif
    }
}
