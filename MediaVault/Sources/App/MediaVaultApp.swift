import SwiftUI

@main
struct MediaVaultApp: App {
    @StateObject private var settings = AppSettingsStore.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
