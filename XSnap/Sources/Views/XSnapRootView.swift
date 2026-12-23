import SwiftUI

struct XSnapRootView: View {
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                ExtractView()
                    .tabItem {
                        Label("提取", systemImage: "viewfinder")
                    }
                    .tag(0)

                HistoryView()
                    .tabItem {
                        Label("记录", systemImage: "photo.stack.fill")
                    }
                    .tag(1)

                XSnapSettingsView()
                    .tabItem {
                        Label("设置", systemImage: "gearshape.fill")
                    }
                    .tag(2)
            }
            .tint(XSTheme.accentCoral)

            XSnapToastOverlay()
        }
    }
}
