import OhmKit
import SwiftUI

@main
struct OhmApp: App {
    static let mainWindowID = "main"

    @State private var model = AppModel()
    @State private var theme = ThemeController()

    var body: some Scene {
        #if os(macOS)
        // One main window on the Mac, so "Open Ohm" in the menu bar brings it back
        // instead of opening another.
        Window("Ohm", id: Self.mainWindowID) { root { HomeView() } }

        MenuBarExtra {
            root { MenuBarView() }
        } label: {
            MenuBarLabel().environment(model)
        }
        .menuBarExtraStyle(.window)
        #else
        WindowGroup(id: Self.mainWindowID) { root { HomeView() } }
        #endif
    }

    private func root(@ViewBuilder _ content: () -> some View) -> some View {
        ThemedRoot { content() }
            .onOpenURL { url in
                // ohm://pair-helper?url=…&token=… from the helper's QR code.
                if let config = PCHelperConfig(pairingURL: url) { model.pendingPairing = config }
            }
            .environment(model)
            .environment(theme)
            .preferredColorScheme(theme.appearance.colorScheme)
    }
}
