import SwiftUI
import UIKit

struct HistoryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store = XSnapStore.shared
    @ObservedObject var settings = XSnapSettingsStore.shared

    enum HistoryFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case photos = "含原图"
        case gifs = "含 GIF"
        case favorites = "已收藏"
        var id: String { rawValue }
    }

    @State private var searchText: String = ""
    @State private var filter: HistoryFilter = .all
    @State private var selectedRecord: ExtractedTweetRecord?
    @State private var showClearAlert = false

    private var filteredRecords: [ExtractedTweetRecord] {
        store.history.filter { rec in
            switch filter {
            case .all: break
            case .photos: if rec.photoCount == 0 { return false }
            case .gifs: if rec.gifCount == 0 { return false }
            case .favorites: if !rec.isFavorite { return false }
            }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return rec.authorName.lowercased().contains(q)
                    || rec.authorHandle.lowercased().contains(q)
                    || rec.text.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                XSnapAmbientBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("提取记录与收藏")
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                Text("共 \(store.history.count) 条推文存档，随时回看与复制直链")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                            }
                            Spacer()
                            if !store.history.isEmpty {
                                Button {
                                    showClearAlert = true
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(XSTheme.danger)
                                        .frame(width: 38, height: 38)
                                        .background(Circle().fill(XSTheme.danger.opacity(0.14)))
                                }
                            }
                        }

                        // Search & Filter
                        VStack(spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                                TextField("搜索作者、@handle 或文案…", text: $searchText)
                                    .font(.system(size: 14))
                                if !searchText.isEmpty {
                                    Button { searchText = "" } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundColor(XSTheme.subtleText(for: colorScheme))
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(XSTheme.cardBackground(for: colorScheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(XSTheme.cardBorder(for: colorScheme), lineWidth: 1)
                                    )
                            )

                            HStack(spacing: 8) {
                                ForEach(HistoryFilter.allCases) { f in
                                    let active = filter == f
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.16)) { filter = f }
                                        XSHaptics.light()
                                    } label: {
                                        Text(f.rawValue)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(active ? .white : XSTheme.subtleText(for: colorScheme))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(
                                                Capsule()
                                                    .fill(active ? AnyShapeStyle(XSTheme.coralRoseGradient) : AnyShapeStyle(XSTheme.cardBackground(for: colorScheme)))
                                            )
                                    }
                                }
                            }
                        }

                        if filteredRecords.isEmpty {
                            emptyView
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(filteredRecords) { rec in
                                    historyCard(rec)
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
            .sheet(item: $selectedRecord) { rec in
                TweetRecordDetailSheet(record: rec)
            }
            .alert("清空提取记录", isPresented: $showClearAlert) {
                Button("取消", role: .cancel) {}
                Button("仅清除未收藏") {
                    store.clearHistory(keepFavorites: true)
                    XSnapToastCenter.shared.show("已清理非收藏记录", icon: "checkmark.circle.fill")
                }
                Button("全部清空", role: .destructive) {
                    store.clearHistory(keepFavorites: false)
                    XSnapToastCenter.shared.show("记录已全部清空", icon: "trash.fill")
                }
            } message: {
                Text("你可以选择保留星标收藏的推文记录。")
            }
        }
    }

    private func historyCard(_ rec: ExtractedTweetRecord) -> some View {
        Button {
            selectedRecord = rec
            XSHaptics.light()
        } label: {
            HStack(spacing: 12) {
                Color(hex: 0x120E1C)
                    .frame(width: 72, height: 72)
                    .overlay(
                        Group {
                            if let first = rec.items.first, let url = URL(string: first.previewURL) {
                                AsyncImage(url: url) { phase in
                                    if case .success(let img) = phase {
                                        img.resizable().scaledToFill()
                                    } else {
                                        Image(systemName: first.kind == .gif ? "sparkles" : "photo")
                                            .foregroundColor(.white.opacity(0.4))
                                    }
                                }
                            }
                        }
                        .allowsHitTesting(false)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if rec.items.count > 1 {
                        Text("\(rec.items.count)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .padding(4)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(rec.authorName)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text(rec.authorHandle)
                            .font(.system(size: 12))
                            .foregroundColor(XSTheme.subtleText(for: colorScheme))
                            .lineLimit(1)
                    }

                    if !rec.text.isEmpty {
                        Text(rec.text)
                            .font(.system(size: 12.5))
                            .foregroundColor(.primary.opacity(0.78))
                            .lineLimit(2)
                    }

                    HStack(spacing: 8) {
                        Text(rec.summaryBadgeText)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(XSTheme.accentCoral)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(XSTheme.accentCoral.opacity(0.14)))

                        Spacer()

                        Button {
                            let links = rec.items.map {
                                $0.resolvedDownloadURL(quality: settings.defaultQuality, format: settings.defaultFormat)
                            }.joined(separator: "\n")
                            UIPasteboard.general.string = links
                            XSHaptics.success()
                            XSnapToastCenter.shared.show("已复制全部 \(rec.items.count) 条直链", icon: "doc.on.doc.fill")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(XSTheme.accentRose)
                                .padding(7)
                                .background(Circle().fill(XSTheme.accentRose.opacity(0.14)))
                        }

                        Button {
                            store.toggleFavorite(tweetID: rec.tweetID)
                        } label: {
                            Image(systemName: rec.isFavorite ? "star.fill" : "star")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(rec.isFavorite ? Color(hex: 0xFBBF24) : XSTheme.subtleText(for: colorScheme))
                                .padding(7)
                                .background(Circle().fill(XSTheme.elevatedBackground(for: colorScheme)))
                        }
                    }
                }
            }
            .xsGlassCard(cornerRadius: 18, padding: 12)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                store.deleteRecord(rec)
            } label: {
                Label("删除记录", systemImage: "trash")
            }
        }
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 36))
                .foregroundStyle(XSTheme.primaryGradient)
            Text("暂无匹配的提取记录")
                .font(.system(size: 16, weight: .bold))
            Text("在「提取」页粘贴 X 推文链接后，所有识别出的原图和 GIF 链接都会自动保存在这里。")
                .font(.system(size: 13))
                .foregroundColor(XSTheme.subtleText(for: colorScheme))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .xsGlassCard(cornerRadius: 22, padding: 20)
    }
}

private struct TweetRecordDetailSheet: View {
    let record: ExtractedTweetRecord
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings = XSnapSettingsStore.shared

    @State private var quality: ImageQualityPreset = XSnapSettingsStore.shared.defaultQuality
    @State private var format: ImageFormatPreference = XSnapSettingsStore.shared.defaultFormat
    @State private var lightboxPayload: LightboxPayload?
    @State private var sharePayload: XSnapSharePayload?

    var body: some View {
        NavigationStack {
            ZStack {
                XSnapAmbientBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 14) {
                        ForEach(Array(record.items.enumerated()), id: \.element.id) { idx, item in
                            ExtractedMediaCardView(
                                item: item,
                                index: idx,
                                quality: quality,
                                format: format,
                                onTapPreview: {
                                    lightboxPayload = LightboxPayload(
                                        items: record.items,
                                        initialIndex: idx,
                                        quality: quality,
                                        format: format
                                    )
                                },
                                onShareItems: { items in
                                    sharePayload = XSnapSharePayload(items: items)
                                }
                            )
                        }
                    }
                    .padding(16)
                }

                XSnapToastOverlay()
            }
            .navigationTitle(record.authorName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("复制全部") {
                        let links = record.items.map { $0.resolvedDownloadURL(quality: quality, format: format) }.joined(separator: "\n")
                        UIPasteboard.general.string = links
                        XSHaptics.success()
                        XSnapToastCenter.shared.show("已复制全部直链", icon: "doc.on.doc.fill")
                    }
                    .foregroundColor(XSTheme.accentCoral)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .fullScreenCover(item: $lightboxPayload) { p in
                ImageLightboxView(payload: p)
            }
            .sheet(item: $sharePayload) { p in
                XSnapShareSheet(items: p.items)
            }
        }
    }
}
