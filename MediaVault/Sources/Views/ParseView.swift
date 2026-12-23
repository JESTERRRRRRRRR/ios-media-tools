import SwiftUI
import UIKit

struct ParseView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var downloadManager = DownloadManager.shared
    @ObservedObject var settings = AppSettingsStore.shared

    @State private var inputText: String = ""
    @State private var isParsing: Bool = false
    @State private var statusMessage: String = ""
    @State private var errorMessage: String?
    @State private var resultBundle: ParseResultBundle?
    @State private var selectedVideoIndex: Int = 0
    @State private var selectedVariantID: String?
    @State private var activePlayerItem: PlayableMediaItem?
    @State private var sharePayload: SharePayload?
    @FocusState private var isInputFocused: Bool

    private let supportedPlatforms: [MediaPlatform] = [.x, .telegram, .bilibili, .tiktok, .reddit, .direct]

    var currentVideo: ParsedVideoItem? {
        guard let bundle = resultBundle, !bundle.videos.isEmpty else { return nil }
        let idx = min(max(0, selectedVideoIndex), bundle.videos.count - 1)
        return bundle.videos[idx]
    }

    var currentVariant: VideoQualityVariant? {
        guard let video = currentVideo else { return nil }
        if let id = selectedVariantID, let found = video.variants.first(where: { $0.id == id }) {
            return found
        }
        return video.variants.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientCanvasBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 18) {
                        headerSection
                        inputCardSection

                        if isParsing {
                            parsingProgressCard
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        }

                        if let err = errorMessage {
                            errorBanner(err)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if let bundle = resultBundle, let video = currentVideo {
                            parsedResultSection(bundle: bundle, video: video)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        } else if !downloadManager.history.isEmpty && !isParsing {
                            recentHistorySection
                        } else if !isParsing {
                            quickTipsCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationBarHidden(true)
            .sheet(item: $activePlayerItem) { media in
                VideoPlayerSheet(media: media)
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheet(items: payload.items)
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(MVTheme.primaryGradient)
                        .frame(width: 44, height: 44)
                        .shadow(color: MVTheme.accentBlue.opacity(0.4), radius: 10, x: 0, y: 4)

                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .offset(x: 1, y: -3)

                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .black))
                        .foregroundColor(.white.opacity(0.92))
                        .offset(y: 11)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("MediaVault")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("粘贴链接，极速解析与高清保存")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                }

                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(supportedPlatforms) { platform in
                        PlatformBadge(platform: platform)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Input Card

    private var inputCardSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("视频链接", systemImage: "link")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(MVTheme.subtleText(for: colorScheme))

                Spacer()

                if !inputText.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            inputText = ""
                            errorMessage = nil
                        }
                        Haptics.light()
                    } label: {
                        Label("清空", systemImage: "xmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                    }
                }
            }

            ZStack(alignment: .topLeading) {
                if inputText.isEmpty {
                    Text("粘贴 X / Twitter 推文、Telegram 公开频道视频、B站、TikTok 或直链…\n支持直接粘贴整段分享文案，自动提取链接")
                        .font(.system(size: 14))
                        .foregroundColor(MVTheme.subtleText(for: colorScheme).opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $inputText)
                    .font(.system(size: 15))
                    .focused($isInputFocused)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 74, maxHeight: 116)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MVTheme.elevatedBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isInputFocused ? MVTheme.accentBlue.opacity(0.85) : MVTheme.cardBorder(for: colorScheme),
                                lineWidth: isInputFocused ? 1.5 : 1
                            )
                    )
            )

            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { items in
                    if let first = items.first, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        inputText = first
                        Haptics.light()
                        Task { await triggerParse() }
                    }
                }
                .buttonBorderShape(.roundedRectangle(radius: 13))
                .tint(MVTheme.accentCyan)
                .controlSize(.large)

                Button {
                    isInputFocused = false
                    Task { await triggerParse() }
                } label: {
                    HStack(spacing: 8) {
                        if isParsing {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                            Text("正在解析…")
                        } else {
                            Image(systemName: "wand.and.stars")
                            Text("立即解析")
                        }
                    }
                }
                .buttonStyle(PrimaryGlowButtonStyle(isDisabled: isParsing || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                .disabled(isParsing || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .mvGlassCard(cornerRadius: 22, padding: 16)
    }

    // MARK: - Loading & Error States

    private var parsingProgressCard: some View {
        HStack(spacing: 14) {
            ProgressView()
                .tint(MVTheme.accentCyan)
                .scaleEffect(1.1)

            VStack(alignment: .leading, spacing: 3) {
                Text("智能解析引擎运行中")
                    .font(.system(size: 14, weight: .semibold))
                Text(statusMessage.isEmpty ? "正在分析视频流与清晰度…" : statusMessage)
                    .font(.system(size: 12))
                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
            }

            Spacer()
        }
        .mvGlassCard(cornerRadius: 18, padding: 14)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundColor(Color(hex: 0xF87171))
                .padding(.top, 2)

            Text(message)
                .font(.system(size: 13.5))
                .foregroundColor(colorScheme == .dark ? Color(hex: 0xFECACA) : Color(hex: 0x991B1B))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: 0xEF4444).opacity(colorScheme == .dark ? 0.14 : 0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color(hex: 0xEF4444).opacity(0.32), lineWidth: 1)
                )
        )
    }

    // MARK: - Parsed Result Section

    private func parsedResultSection(bundle: ParseResultBundle, video: ParsedVideoItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Multi-video switcher
            if bundle.videos.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(bundle.videos.enumerated()), id: \.element.id) { idx, item in
                            let isSelected = idx == selectedVideoIndex
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                                    selectedVideoIndex = idx
                                    selectPreferredVariant(for: item)
                                }
                                Haptics.light()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.isFromQuote ? "quote.bubble.fill" : "film")
                                        .font(.system(size: 11))
                                    Text(item.isFromQuote ? "引用视频 \(idx + 1)" : "视频 #\(idx + 1)")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundColor(isSelected ? .white : MVTheme.subtleText(for: colorScheme))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isSelected ? AnyShapeStyle(MVTheme.primaryGradient) : AnyShapeStyle(MVTheme.elevatedBackground(for: colorScheme)))
                                )
                            }
                        }
                    }
                }
            }

            // Video Preview Card
            ZStack(alignment: .bottomLeading) {
                RemoteThumbnailView(urlString: video.thumbnailURL)
                    .frame(height: 204)
                    .frame(maxWidth: .infinity)
                    .clipped()

                LinearGradient(
                    colors: [Color.black.opacity(0.75), Color.black.opacity(0.18), Color.black.opacity(0.28)],
                    startPoint: .bottom,
                    endPoint: .top
                )

                // Top badges
                VStack {
                    HStack {
                        PlatformBadge(platform: video.platform)
                            .background(Capsule().fill(Color.black.opacity(0.45)))

                        if video.isFromQuote {
                            Text("引用推文")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color(hex: 0x8B5CF6).opacity(0.85)))
                        }

                        Spacer()

                        Text(video.engineName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                    }
                    Spacer()
                }
                .padding(12)

                // Center Play Preview Button
                if let variant = currentVariant, let playURL = URL(string: variant.url) {
                    Button {
                        Haptics.light()
                        activePlayerItem = PlayableMediaItem(
                            title: video.title,
                            url: playURL,
                            headers: variant.headers
                        )
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text("在线试看")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }

                // Bottom metadata overlay
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            Text(video.author)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.82))
                            if let handle = video.authorHandle, !handle.isEmpty {
                                Text("· \(handle)")
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.65))
                            }
                        }
                    }

                    Spacer()

                    if let dur = video.durationSeconds, dur > 0 {
                        Text(Formatters.durationString(dur))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.72)))
                    }
                }
                .padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )

            // Quality Selector
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("选择画质与格式")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("共 \(video.variants.count) 个可选流")
                        .font(.system(size: 12))
                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(video.variants) { variant in
                        let isSelected = currentVariant?.id == variant.id
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                selectedVariantID = variant.id
                            }
                            Haptics.light()
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(variant.resolutionBadge)
                                        .font(.system(size: 12, weight: .bold, design: .rounded))
                                        .foregroundColor(isSelected ? .white : MVTheme.accentCyan)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(isSelected ? MVTheme.accentBlue : MVTheme.accentCyan.opacity(0.14))
                                        )

                                    Spacer()

                                    if let bytes = variant.estimatedBytes, bytes > 0 {
                                        Text(Formatters.byteString(bytes))
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                                    }
                                }

                                Text(variant.label)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)

                                Text(variant.dimensionText)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
                                    .lineLimit(1)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(isSelected ? MVTheme.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10) : MVTheme.elevatedBackground(for: colorScheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? MVTheme.accentBlue : MVTheme.cardBorder(for: colorScheme),
                                                lineWidth: isSelected ? 1.6 : 1
                                            )
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let note = bundle.note {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(MVTheme.accentCyan)
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                }
            }

            // Action Buttons
            if let variant = currentVariant {
                VStack(spacing: 10) {
                    Button {
                        downloadManager.startDownload(video: video, variant: variant)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.to.line.circle.fill")
                                .font(.system(size: 18))
                            Text(settings.autoSaveToPhotos && !variant.isAudioOnly ? "下载并保存到相册" : "下载到本地媒体库")
                        }
                    }
                    .buttonStyle(PrimaryGlowButtonStyle())

                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = variant.url
                            Haptics.success()
                            ToastCenter.shared.show("已复制视频直链地址", icon: "doc.on.doc.fill")
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.on.doc")
                                Text("复制直链")
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(MVTheme.elevatedBackground(for: colorScheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(MVTheme.cardBorder(for: colorScheme), lineWidth: 1)
                                    )
                            )
                        }

                        Button {
                            if let url = URL(string: variant.url) {
                                sharePayload = SharePayload(items: [url])
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text("分享链接")
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(MVTheme.elevatedBackground(for: colorScheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(MVTheme.cardBorder(for: colorScheme), lineWidth: 1)
                                    )
                            )
                        }
                    }
                }
            }
        }
        .mvGlassCard(cornerRadius: 22, padding: 16)
    }

    // MARK: - Recent History & Tips

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近解析")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("清空") {
                    downloadManager.clearHistory()
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(MVTheme.subtleText(for: colorScheme))
            }

            ForEach(downloadManager.history.prefix(6)) { item in
                Button {
                    inputText = item.url
                    Haptics.light()
                    Task { await triggerParse() }
                } label: {
                    HStack(spacing: 12) {
                        RemoteThumbnailView(urlString: item.thumbnailURL)
                            .frame(width: 68, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                PlatformBadge(platform: item.platform)
                                if item.videoCount > 1 {
                                    Text("\(item.videoCount) 个视频")
                                        .font(.system(size: 11))
                                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                                }
                            }
                        }

                        Spacer()

                        Image(systemName: "arrow.up.left.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(MVTheme.accentBlue.opacity(0.8))
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(MVTheme.cardBackground(for: colorScheme))
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(MVTheme.cardBorder(for: colorScheme), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var quickTipsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("使用小技巧", systemImage: "sparkles")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(MVTheme.accentCyan)

            VStack(alignment: .leading, spacing: 9) {
                tipRow(icon: "doc.on.clipboard", text: "点「粘贴」按钮可直接免弹窗读取剪贴板并自动开跑解析")
                tipRow(icon: "paperplane.fill", text: "Telegram 支持公开频道/群组的视频帖子（t.me/频道/编号）")
                tipRow(icon: "square.stack.3d.up.fill", text: "X 推文含多个视频或引用推文视频时，会自动分标签全部列出")
                tipRow(icon: "folder.fill", text: "下载完成的视频会自动同步到系统“文件”App 的 MediaVault 目录")
            }
        }
        .mvGlassCard(cornerRadius: 20, padding: 16)
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(MVTheme.accentBlue)
                .frame(width: 18)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(MVTheme.subtleText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func triggerParse() async {
        let raw = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        withAnimation(.easeInOut(duration: 0.2)) {
            isParsing = true
            errorMessage = nil
            statusMessage = "准备解析…"
        }

        do {
            let bundle = try await VideoParserService.shared.parse(rawInput: raw) { stage in
                Task { @MainActor in
                    self.statusMessage = stage
                }
            }

            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                self.resultBundle = bundle
                self.selectedVideoIndex = 0
                if let first = bundle.videos.first {
                    self.selectPreferredVariant(for: first)
                }
                self.isParsing = false
            }

            downloadManager.recordHistory(bundle: bundle)
            Haptics.success()

            // Asynchronously probe exact Content-Length for variants missing file size
            let probedVideos = await VideoParserService.shared.probeMissingSizes(for: bundle.videos)
            if self.resultBundle?.id == bundle.id {
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.resultBundle = ParseResultBundle(
                        originalInput: bundle.originalInput,
                        platform: bundle.platform,
                        engineUsed: bundle.engineUsed,
                        videos: probedVideos,
                        note: bundle.note
                    )
                }
            }
        } catch {
            withAnimation(.easeInOut(duration: 0.2)) {
                self.isParsing = false
                self.errorMessage = error.localizedDescription
            }
            Haptics.error()
        }
    }

    private func selectPreferredVariant(for video: ParsedVideoItem) {
        let videoVariants = video.variants.filter { !$0.isAudioOnly }
        guard !videoVariants.isEmpty else {
            selectedVariantID = video.variants.first?.id
            return
        }

        switch settings.qualityPreference {
        case .highest:
            selectedVariantID = videoVariants.first?.id
        case .balanced:
            let preferred = videoVariants.first(where: { ($0.height ?? 0) <= 720 && ($0.height ?? 0) >= 480 }) ?? videoVariants.first
            selectedVariantID = preferred?.id
        case .dataSaver:
            selectedVariantID = videoVariants.last?.id
        }
    }
}
