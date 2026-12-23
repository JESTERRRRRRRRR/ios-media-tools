import SwiftUI

struct RootTabView: View {
    @ObservedObject var downloadManager = DownloadManager.shared
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                ParseView()
                    .tabItem {
                        Label("解析", systemImage: "wand.and.stars")
                    }
                    .tag(0)

                DownloadsView()
                    .tabItem {
                        Label("媒体库", systemImage: "arrow.down.circle.fill")
                    }
                    .badge(downloadManager.activeDownloadCount)
                    .tag(1)

                SettingsView()
                    .tabItem {
                        Label("设置", systemImage: "gearshape.fill")
                    }
                    .tag(2)
            }
            .tint(MVTheme.accentBlue)

            ToastOverlayView()
        }
    }
}
