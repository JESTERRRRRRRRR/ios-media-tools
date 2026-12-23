import SwiftUI
import UIKit

struct ParseView: View {
    @Environment(\.colorScheme) private var colorScheme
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
                            .zIndex(10)

                        if isParsing {
                            parsingProgressCard
                                .transition(.opacity)
                        }

                        if let err = errorMessage {
                            errorBanner(err)
                                .transition(.opacity)
                        }

                        if let bundle = resultBundle, let video = currentVideo {
                            parsedResultSection(bundle: bundle, video: video)
                                .zIndex(1)
                        } else if !isParsing {
                            RecentHistorySection(
                                onSelectURL: { url in
                                    inputText = url
                                    isInputFocused = false
                                    Haptics.light()
                                    Task { await triggerParse() }
                                },
                                emptyPlaceholder: {
                                    quickTipsCard
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
            }
            .navigationBarHidden(true)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        isInputFocused = false
                    }
                    .fontWeight(.semibold)
                }
            }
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

                if !inputText.isEmpty || resultBundle != nil {
                    Button {
                        inputText = ""
                        errorMessage = nil
                        isInputFocused = true
                        Haptics.light()
                    } label: {
                        Label("清空输入", systemImage: "xmark.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(MVTheme.subtleText(for: colorScheme))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Native multi-line TextField (no nested UIScrollView gesture conflict!)
            HStack(alignment: .top, spacing: 8) {
                TextField(
                    "粘贴 X、Telegram、B站、TikTok 或直链（支持整段分享文案）…",
                    text: $inputText,
                    axis: .vertical
                )
                .font(.system(size: 15))
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isInputFocused)
                .onSubmit {
                    isInputFocused = false
                    Task { await triggerParse() }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 68, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MVTheme.elevatedBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isInputFocused ? MVTheme.accentBlue.opacity(0.9) : MVTheme.cardBorder(for: colorScheme),
                                lineWidth: isInputFocused ? 1.5 : 1
                            )
                    )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                isInputFocused = true
            }

            HStack(spacing: 10) {
                Button {
                    pasteFromClipboard(autoParse: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("粘贴")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0x0891B2), Color(hex: 0x06B6D4)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(isParsing)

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
            // Top bar with close/reset button & multi-video switcher
            HStack {
                Text("解析结果")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(MVTheme.accentCyan)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        resultBundle = nil
                        selectedVariantID = nil
                        selectedVideoIndex = 0
                    }
                    Haptics.light()
                } label: {
                    Label("收起", systemImage: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                }
                .buttonStyle(.plain)
            }

            if bundle.videos.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(bundle.videos.enumerated()), id: \.element.id) { idx, item in
                            let isSelected = idx == selectedVideoIndex
                            Button {
                                selectedVideoIndex = idx
                                selectPreferredVariant(for: item)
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
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Video Preview Card (strictly bounded hit-testing so scaledToFill never overflows onto input card)
            ZStack {
                RemoteThumbnailView(urlString: video.thumbnailURL)

                LinearGradient(
                    colors: [Color.black.opacity(0.76), Color.black.opacity(0.16), Color.black.opacity(0.32)],
                    startPoint: .bottom,
                    endPoint: .top
                )
                .allowsHitTesting(false)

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
                    .allowsHitTesting(false)

                    Spacer()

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
                    .allowsHitTesting(false)
                }
                .padding(12)

                // Center Play Preview Button
                if let variant = currentVariant, let playURL = URL(string: variant.url) {
                    Button {
                        isInputFocused = false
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
                        .background(Color.black.opacity(0.62), in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 204)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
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
                            selectedVariantID = variant.id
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
                        isInputFocused = false
                        DownloadManager.shared.startDownload(video: video, variant: variant)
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
                        .buttonStyle(.plain)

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
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .mvGlassCard(cornerRadius: 22, padding: 16)
    }

    private var quickTipsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("使用小技巧", systemImage: "sparkles")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(MVTheme.accentCyan)

            VStack(alignment: .leading, spacing: 9) {
                tipRow(icon: "doc.on.clipboard", text: "点「粘贴」按钮可直接读取剪贴板中的链接或文案并自动解析")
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

    private func pasteFromClipboard(autoParse: Bool) {
        isInputFocused = false
        let pb = UIPasteboard.general
        let raw = (pb.string ?? pb.url?.absoluteString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            Haptics.error()
            ToastCenter.shared.show("剪贴板为空，或未检测到可粘贴的链接", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        inputText = raw
        errorMessage = nil
        Haptics.light()
        if autoParse {
            Task { await triggerParse() }
        }
    }

    private func triggerParse() async {
        let raw = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        isParsing = true
        errorMessage = nil
        statusMessage = "准备解析…"

        do {
            let bundle = try await VideoParserService.shared.parse(rawInput: raw) { stage in
                Task { @MainActor in
                    self.statusMessage = stage
                }
            }

            self.resultBundle = bundle
            self.selectedVideoIndex = 0
            if let first = bundle.videos.first {
                self.selectPreferredVariant(for: first)
            }
            self.isParsing = false

            DownloadManager.shared.recordHistory(bundle: bundle)
            Haptics.success()

            // Asynchronously probe exact Content-Length in-place without rebuilding bundle identity
            let targetID = bundle.id
            let probedVideos = await VideoParserService.shared.probeMissingSizes(for: bundle.videos)
            if self.resultBundle?.id == targetID {
                self.resultBundle?.videos = probedVideos
            }
        } catch {
            self.isParsing = false
            self.errorMessage = error.localizedDescription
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

/// Isolated subview so DownloadManager progress ticks never re-render the ParseView input card!
private struct RecentHistorySection<EmptyContent: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var downloadManager = DownloadManager.shared
    let onSelectURL: (String) -> Void
    @ViewBuilder let emptyPlaceholder: () -> EmptyContent

    var body: some View {
        if downloadManager.history.isEmpty {
            emptyPlaceholder()
        } else {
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
                        onSelectURL(item.url)
                    } label: {
                        HStack(spacing: 12) {
                            RemoteThumbnailView(urlString: item.thumbnailURL)
                                .frame(width: 68, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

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
    }
}
