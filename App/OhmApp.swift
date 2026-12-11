import SwiftUI

@main
struct OhmApp: App {
    @State private var model = AppModel()
    @State private var theme = ThemeController()

    var body: some Scene {
        WindowGroup {
            ThemedRoot {
                HomeView()
            }
            .environment(model)
            .environment(theme)
            .preferredColorScheme(theme.appearance.colorScheme)
        }
    }
}
