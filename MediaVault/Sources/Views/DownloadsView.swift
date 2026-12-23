import SwiftUI
import UIKit

struct DownloadsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var manager = DownloadManager.shared

    @State private var searchText: String = ""
    @State private var selectedPlatform: MediaPlatform? = nil
    @State private var playingItem: PlayableMediaItem?
    @State private var sharePayload: SharePayload?
    @State private var showClearConfirm = false

    private var filteredTasks: [DownloadTaskItem] {
        manager.tasks.filter { task in
            if let filter = selectedPlatform, task.platform != filter {
                return false
            }
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let q = searchText.lowercased()
                return task.title.lowercased().contains(q) || task.author.lowercased().contains(q)
            }
            return true
        }
    }

    private var completedCount: Int {
        manager.tasks.filter { $0.status == .completed }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientCanvasBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        headerBar
                        summaryDashboard
                        filterBar

                        if filteredTasks.isEmpty {
                            emptyStateCard
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(filteredTasks) { task in
                                    downloadCard(task)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 36)
                }
            }
            .navigationBarHidden(true)
            .sheet(item: $playingItem) { item in
                VideoPlayerSheet(media: item)
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheet(items: payload.items)
            }
            .alert("清空全部下载文件？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("全部删除", role: .destructive) {
                    manager.clearAllDownloads()
                    ToastCenter.shared.show("已清空本地媒体库", icon: "trash.fill")
                }
            } message: {
                Text("这会删除 MediaVault 本地保存的所有视频文件（已保存到系统相册的照片不会受影响）。")
            }
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("下载与媒体库")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text("支持内置播放、相册保存与文件 App 导出")
                    .font(.system(size: 12.5))
                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
            }
            Spacer()
            if !manager.tasks.isEmpty {
                Button {
                    showClearConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(MVTheme.danger)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(MVTheme.danger.opacity(0.14)))
                }
            }
        }
    }

    private var summaryDashboard: some View {
        HStack(spacing: 10) {
            statTile(title: "下载中", value: "\(manager.activeDownloadCount)", color: MVTheme.accentCyan)
            statTile(title: "已完成", value: "\(completedCount)", color: MVTheme.success)
            statTile(
                title: "已占空间",
                value: manager.totalDiskBytes > 0 ? Formatters.byteString(manager.totalDiskBytes) : "0 MB",
                color: MVTheme.accentBlue
            )
        }
    }

    private func statTile(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(MVTheme.subtleText(for: colorScheme))
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mvGlassCard(cornerRadius: 16, padding: 12)
    }

    private var filterBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
                TextField("搜索标题或作者…", text: $searchText)
                    .font(.system(size: 14))
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(MVTheme.cardBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(MVTheme.cardBorder(for: colorScheme), lineWidth: 1)
                    )
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "全部", isSelected: selectedPlatform == nil) {
                        selectedPlatform = nil
                    }
                    ForEach([MediaPlatform.x, .telegram, .bilibili, .tiktok, .reddit, .web]) { p in
                        filterChip(title: p.shortName, isSelected: selectedPlatform == p) {
                            selectedPlatform = p
                        }
                    }
                }
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { action() }
            Haptics.light()
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(isSelected ? .white : MVTheme.subtleText(for: colorScheme))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(MVTheme.primaryGradient) : AnyShapeStyle(MVTheme.cardBackground(for: colorScheme)))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(MVTheme.cardBorder(for: colorScheme), lineWidth: isSelected ? 0 : 1)
                        )
                )
        }
    }

    private func downloadCard(_ task: DownloadTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RemoteThumbnailView(urlString: task.thumbnailURL)
                        .frame(width: 96, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if task.status == .completed && task.fileExistsLocally {
                        Circle()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: 30, height: 30)
                            .overlay(
                                Image(systemName: "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .offset(x: 1)
                            )
                    }
                }
                .onTapGesture {
                    if task.status == .completed && task.fileExistsLocally {
                        playingItem = PlayableMediaItem(title: task.title, url: task.localFileURL, headers: [:])
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        PlatformBadge(platform: task.platform)
                        Text(task.qualityLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                            .lineLimit(1)
                    }

                    if task.status == .completed {
                        HStack(spacing: 8) {
                            Text(Formatters.byteString(task.totalBytes))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(MVTheme.subtleText(for: colorScheme))
                            if task.savedToPhotos {
                                Label("已存相册", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(MVTheme.success)
                            }
                        }
                    }
                }

                Spacer(minLength: 0)
            }

            // Progress bar for active downloads
            if task.status == .downloading {
                VStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(MVTheme.elevatedBackground(for: colorScheme))
                            Capsule()
                                .fill(MVTheme.primaryGradient)
                                .frame(width: max(8, geo.size.width * CGFloat(task.progress)))
                                .animation(.linear(duration: 0.2), value: task.progress)
                        }
                    }
                    .frame(height: 7)

                    HStack {
                        Text("\(Int(task.progress * 100))%")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundColor(MVTheme.accentCyan)
                        Text(Formatters.byteString(task.downloadedBytes))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                        if task.totalBytes > 0 {
                            Text("/ \(Formatters.byteString(task.totalBytes))")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(MVTheme.subtleText(for: colorScheme))
                        }
                        Spacer()
                        if task.speedBytesPerSec > 0 {
                            Text(Formatters.speedString(task.speedBytesPerSec))
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(MVTheme.accentBlue)
                        }
                        Button("取消") {
                            manager.cancelDownload(task)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(MVTheme.danger)
                    }
                }
            } else if task.status == .failed || task.status == .cancelled {
                HStack {
                    Text(task.errorMessage ?? (task.status == .cancelled ? "已取消下载" : "下载失败"))
                        .font(.system(size: 12))
                        .foregroundColor(MVTheme.danger)
                        .lineLimit(2)
                    Spacer()
                    Button("重试") {
                        manager.retryDownload(task)
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(MVTheme.accentBlue))

                    Button {
                        manager.deleteTask(task)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                    }
                }
            } else if task.status == .completed {
                HStack(spacing: 8) {
                    smallActionButton(icon: "play.fill", title: "播放", tint: MVTheme.accentBlue) {
                        if task.fileExistsLocally {
                            playingItem = PlayableMediaItem(title: task.title, url: task.localFileURL, headers: [:])
                        } else {
                            ToastCenter.shared.show("本地文件已被移除", icon: "exclamationmark.triangle.fill", isError: true)
                        }
                    }

                    smallActionButton(
                        icon: task.savedToPhotos ? "checkmark.circle.fill" : "square.and.arrow.down",
                        title: task.savedToPhotos ? "再次保存" : "存相册",
                        tint: MVTheme.success
                    ) {
                        Task { await manager.saveToPhotos(item: task) }
                    }

                    smallActionButton(icon: "square.and.arrow.up", title: "分享", tint: MVTheme.accentCyan) {
                        if task.fileExistsLocally {
                            sharePayload = SharePayload(items: [task.localFileURL])
                        }
                    }

                    Spacer()

                    Button {
                        withAnimation { manager.deleteTask(task) }
                        Haptics.light()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundColor(MVTheme.danger.opacity(0.85))
                            .padding(8)
                            .background(Circle().fill(MVTheme.danger.opacity(0.12)))
                    }
                }
            }
        }
        .mvGlassCard(cornerRadius: 18, padding: 14)
    }

    private func smallActionButton(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.14))
            )
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 38))
                .foregroundStyle(MVTheme.primaryGradient)
            Text("还没有已下载的视频")
                .font(.system(size: 16, weight: .bold))
            Text("在「解析」页粘贴 X、Telegram、B站或直链视频后，点击下载即可在这里管理和回看。")
                .font(.system(size: 13))
                .foregroundColor(MVTheme.subtleText(for: colorScheme))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .mvGlassCard(cornerRadius: 22, padding: 20)
    }
}
