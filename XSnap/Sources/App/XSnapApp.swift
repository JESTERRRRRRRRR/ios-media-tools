import SwiftUI

@main
struct XSnapApp: App {
    @StateObject private var settings = XSnapSettingsStore.shared

    var body: some Scene {
        WindowGroup {
            XSnapRootView()
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
