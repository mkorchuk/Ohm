import Foundation
#if os(iOS)
import UIKit
#endif

/// Asks iOS for extra time to finish work after the app leaves the screen.
/// On the Mac, apps keep running anyway, so this does nothing.
final class BackgroundTime {
    #if os(iOS)
    private var id: UIBackgroundTaskIdentifier = .invalid
    #endif

    /// - Parameter onExpiry: runs on the main thread when the time is up, before the time is handed back.
    init(name: String, onExpiry: @escaping @MainActor () -> Void) {
        #if os(iOS)
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { onExpiry() }
            self?.end()
        }
        #endif
    }

    func end() {
        #if os(iOS)
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
        #endif
    }
}
