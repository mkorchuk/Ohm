import Foundation
import OhmKit

/// Removes what earlier versions of Ohm (which used the Tuya cloud) left on this device.
/// Runs until it has succeeded once.
enum LegacyCleanup {
    private static let doneKey = "legacyCleanup.done"
    private static let oldService = "com.maxkorchuk.ohm.tuya"

    static func runIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: doneKey) else { return }

        // PC helper links were stored next to the Tuya keys. Move them before deleting anything.
        let oldLinks = KeychainItem<[String: PCHelperConfig]>(account: "pcHelpers", service: oldService)
        do {
            if let links = try oldLinks.read(), !links.isEmpty {
                try PCHelperStore.save(links.merging(PCHelperStore.load()) { _, current in current })
            }
        } catch {
            return // Nothing may be deleted until the links are safe. Try again at the next launch.
        }
        oldLinks.delete()
        KeychainItem<Data>(account: "credentials", service: oldService).delete()

        defaults.removeObject(forKey: "savedDevices")
        defaults.removeObject(forKey: "tuyaCallBudget")
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: support.appending(path: "Usage", directoryHint: .isDirectory))
        }
        defaults.set(true, forKey: doneKey)
    }
}
