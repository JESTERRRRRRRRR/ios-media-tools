import SwiftUI
import UIKit

struct ExtractView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store = XSnapStore.shared
    @ObservedObject var settings = XSnapSettingsStore.shared

    @State private var inputText: String = ""
    @State private var isExtracting: Bool = false
    @State private var statusText: String = ""
    @State private var errorText: String?
    @State private var extractedRecords: [ExtractedTweetRecord] = []
    @State private var selectedRecordIndex: Int = 0

    @State private var activeQuality: ImageQualityPreset = XSnapSettingsStore.shared.defaultQuality
    @State private var activeFormat: ImageFormatPreference = XSnapSettingsStore.shared.defaultFormat

    @State private var isSavingBatch: Bool = false
    @State private var batchSaveStatus: String = ""
    @State private var lightboxPayload: LightboxPayload?
    @State private var sharePayload: XSnapSharePayload?
    @FocusState private var isFocused: Bool

    private var currentRecord: ExtractedTweetRecord? {
        guard !extractedRecords.isEmpty else { return nil }
        let idx = min(max(0, selectedRecordIndex), extractedRecords.count - 1)
        return extractedRecords[idx]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                XSnapAmbientBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 18) {
                        headerBar
                        inputCard
                            .zIndex(10)

                        if isExtracting {
                            extractingCard
                                .transition(.opacity)
                        }

                        if let err = errorText {
                            errorBanner(err)
                                .transition(.opacity)
                        }

                        if let record = currentRecord {
                            resultWorkspace(record: record)
                                .zIndex(1)
                        } else if !isExtracting {
                            featureHighlightsCard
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
                        isFocused = false
                    }
                    .fontWeight(.semibold)
                }
            }
            .fullScreenCover(item: $lightboxPayload) { payload in
                ImageLightboxView(payload: payload)
            }
            .sheet(item: $sharePayload) { payload in
                XSnapShareSheet(items: payload.items)
            }
            .onChange(of: settings.defaultQuality) { newVal in
                activeQuality = newVal
            }
            .onChange(of: settings.defaultFormat) { newVal in
                activeFormat = newVal
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(XSTheme.primaryGradient)
                    .frame(width: 44, height: 44)
                    .shadow(color: XSTheme.accentRose.opacity(0.42), radius: 10, x: 0, y: 4)

                Image(systemName: "viewfinder")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                Image(systemName: "sparkle")
                    .font(.system(size: 10, weight: .black))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("XSnap")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text("X 推文高清原图 & GIF 直链提取器")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
            }

            Spacer()

            Text("原图 orig")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(XSTheme.accentCoral)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(XSTheme.accentCoral.opacity(0.15))
                        .overlay(Capsule().strokeBorder(XSTheme.accentCoral.opacity(0.32), lineWidth: 0.8))
                )
        }
    }

    // MARK: - Input Card

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("推文链接（支持多条批量）", systemImage: "photo.on.rectangle.angled")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                Spacer()
                if !inputText.isEmpty || !extractedRecords.isEmpty {
                    Button {
                        inputText = ""
                        errorText = nil
                        isFocused = true
                        XSHaptics.light()
                    } label: {
                        Label("清空输入", systemImage: "xmark.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(XSTheme.subtleText(for: colorScheme))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Native multi-line TextField without nested UIScrollView gesture conflict
            HStack(alignment: .top, spacing: 8) {
                TextField(
                    "粘贴一条或多条 X 推文链接（自动识别全部原图与 GIF）…",
                    text: $inputText,
                    axis: .vertical
                )
                .font(.system(size: 15))
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isFocused)
                .onSubmit {
                    isFocused = false
                    Task { await runExtraction() }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 68, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(XSTheme.elevatedBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isFocused ? XSTheme.accentCoral.opacity(0.9) : XSTheme.cardBorder(for: colorScheme),
                                lineWidth: isFocused ? 1.5 : 1
                            )
                    )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                isFocused = true
            }

            HStack(spacing: 10) {
                Button {
                    pasteFromClipboard(autoExtract: true)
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
                            .fill(XSTheme.gifBadgeGradient)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isExtracting)

                Button {
                    isFocused = false
                    Task { await runExtraction() }
                } label: {
                    HStack(spacing: 8) {
                        if isExtracting {
                            ProgressView().tint(.white).scaleEffect(0.85)
                            Text("正在提取…")
                        } else {
                            Image(systemName: "sparkles")
                            Text("识别并提取直链")
                        }
                    }
                }
                .buttonStyle(XSnapPrimaryButtonStyle(isDisabled: isExtracting || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                .disabled(isExtracting || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .xsGlassCard(cornerRadius: 22, padding: 16)
    }

    private var extractingCard: some View {
        HStack(spacing: 14) {
            ProgressView()
                .tint(XSTheme.accentCoral)
                .scaleEffect(1.1)
            VStack(alignment: .leading, spacing: 3) {
                Text("三层解析引擎协同提取中")
                    .font(.system(size: 14, weight: .semibold))
                Text(statusText.isEmpty ? "正在读取推文媒体节点…" : statusText)
                    .font(.system(size: 12))
                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
            }
            Spacer()
        }
        .xsGlassCard(cornerRadius: 18, padding: 14)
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

    // MARK: - Result Workspace

    private func resultWorkspace(record: ExtractedTweetRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Multi-tweet batch switcher
            if extractedRecords.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(extractedRecords.enumerated()), id: \.element.id) { idx, rec in
                            let selected = idx == selectedRecordIndex
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                    selectedRecordIndex = idx
                                }
                                XSHaptics.light()
                            } label: {
                                Text("推文 #\(idx + 1) · \(rec.authorName)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(selected ? .white : XSTheme.subtleText(for: colorScheme))
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule()
                                            .fill(selected ? AnyShapeStyle(XSTheme.coralRoseGradient) : AnyShapeStyle(XSTheme.cardBackground(for: colorScheme)))
                                    )
                            }
                        }
                    }
                }
            }

            // Tweet author + batch control card
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Color.clear
                        .frame(width: 40, height: 40)
                        .background(XSTheme.elevatedBackground(for: colorScheme))
                        .overlay(
                            Group {
                                if let avatar = record.authorAvatarURL, let url = URL(string: avatar) {
                                    AsyncImage(url: url) { phase in
                                        if case .success(let img) = phase {
                                            img.resizable().scaledToFill()
                                        } else {
                                            Image(systemName: "person.fill").foregroundColor(XSTheme.accentCoral)
                                        }
                                    }
                                } else {
                                    Image(systemName: "person.fill").foregroundColor(XSTheme.accentCoral)
                                }
                            }
                            .allowsHitTesting(false)
                        )
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(record.authorName)
                                .font(.system(size: 15, weight: .bold))
                                .lineLimit(1)
                            Text(record.engineUsed)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(XSTheme.accentViolet)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(XSTheme.accentViolet.opacity(0.16)))
                        }
                        Text("\(record.authorHandle) · \(record.summaryBadgeText)")
                            .font(.system(size: 12))
                            .foregroundColor(XSTheme.subtleText(for: colorScheme))
                    }

                    Spacer()

                    let isFav = store.history.first(where: { $0.tweetID == record.tweetID })?.isFavorite ?? false
                    Button {
                        store.toggleFavorite(tweetID: record.tweetID)
                    } label: {
                        Image(systemName: isFav ? "star.fill" : "star")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(isFav ? Color(hex: 0xFBBF24) : XSTheme.subtleText(for: colorScheme))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(XSTheme.elevatedBackground(for: colorScheme)))
                    }
                }

                if !record.text.isEmpty {
                    Text(record.text)
                        .font(.system(size: 13.5))
                        .foregroundColor(.primary.opacity(0.88))
                        .lineLimit(3)
                }

                // Live Quality & Format Switcher (updates every link below instantly!)
                if record.photoCount > 0 {
                    HStack(spacing: 8) {
                        Picker("清晰度", selection: $activeQuality) {
                            ForEach(ImageQualityPreset.allCases) { q in
                                Text(q.shortLabel).tag(q)
                            }
                        }
                        .pickerStyle(.segmented)

                        Menu {
                            ForEach(ImageFormatPreference.allCases) { fmt in
                                Button {
                                    activeFormat = fmt
                                    XSHaptics.light()
                                } label: {
                                    HStack {
                                        Text(fmt.label)
                                        if activeFormat == fmt { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(activeFormat == .original ? "原格式" : activeFormat.rawValue.uppercased())
                                    .font(.system(size: 12, weight: .bold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundColor(XSTheme.accentCoral)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(XSTheme.accentCoral.opacity(0.14))
                            )
                        }
                    }
                }

                // Batch Actions: Copy All Links + Save All
                HStack(spacing: 10) {
                    Menu {
                        Button {
                            copyAllLinks(record: record, markdown: false)
                        } label: {
                            Label("复制全部纯直链（每行一条）", systemImage: "doc.on.doc")
                        }
                        Button {
                            copyAllLinks(record: record, markdown: true)
                        } label: {
                            Label("复制为 Markdown 格式", systemImage: "text.alignleft")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.on.doc.fill")
                            Text("复制全部链接 (\(record.items.count))")
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(XSTheme.coralRoseGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    } primaryAction: {
                        copyAllLinks(record: record, markdown: false)
                    }

                    Button {
                        Task { await saveAllItems(record: record) }
                    } label: {
                        HStack(spacing: 6) {
                            if isSavingBatch {
                                ProgressView().tint(XSTheme.success).scaleEffect(0.75)
                                Text(batchSaveStatus)
                            } else {
                                Image(systemName: "square.and.arrow.down.on.square.fill")
                                Text("全部存相册")
                            }
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(XSTheme.success)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(XSTheme.success.opacity(0.15), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .disabled(isSavingBatch)
                }
            }
            .xsGlassCard(cornerRadius: 20, padding: 15)

            // Individual Media + Direct Download URL Cards
            ForEach(Array(record.items.enumerated()), id: \.element.id) { idx, item in
                ExtractedMediaCardView(
                    item: item,
                    index: idx,
                    quality: activeQuality,
                    format: activeFormat,
                    onTapPreview: {
                        lightboxPayload = LightboxPayload(
                            items: record.items,
                            initialIndex: idx,
                            quality: activeQuality,
                            format: activeFormat
                        )
                    },
                    onShareItems: { items in
                        sharePayload = XSnapSharePayload(items: items)
                    }
                )
            }
        }
    }

    private var featureHighlightsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("XSnap 特性亮点", systemImage: "sparkles")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(XSTheme.accentCoral)

            VStack(alignment: .leading, spacing: 10) {
                featureRow(icon: "link.badge.plus", title: "自动升级无损原图链接", detail: "自动将推文图片补全为 ?name=orig 最高清直链，支持一键复制全部链接")
                featureRow(icon: "wand.and.rays", title: "X 动图本地转真 .gif", detail: "自动识别 X 的 animated_gif，不仅给出直链，还可本机一键转成真 .gif 存相册")
                featureRow(icon: "quote.bubble.fill", title: "不漏多图与引用推文", detail: "支持 4 图连发、批量多推文链接，连引用推文里的图片与 GIF 也能一并揪出")
            }
        }
        .xsGlassCard(cornerRadius: 20, padding: 16)
    }

    private func featureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(XSTheme.accentRose)
                .frame(width: 24, height: 24)
                .background(Circle().fill(XSTheme.accentRose.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
            }
        }
    }

    // MARK: - Actions

    private func pasteFromClipboard(autoExtract: Bool) {
        isFocused = false
        let pb = UIPasteboard.general
        let raw = (pb.string ?? pb.url?.absoluteString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            XSHaptics.error()
            XSnapToastCenter.shared.show("剪贴板为空，或未检测到可粘贴的链接", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        inputText = raw
        errorText = nil
        XSHaptics.light()
        if autoExtract {
            Task { await runExtraction() }
        }
    }

    private func runExtraction() async {
        let raw = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        withAnimation(.easeInOut(duration: 0.2)) {
            isExtracting = true
            errorText = nil
            statusText = "正在解析推文…"
        }

        do {
            let records = try await TweetExtractorService.shared.extractTweets(
                from: raw,
                priority: settings.enginePriority
            ) { stage in
                Task { @MainActor in
                    self.statusText = stage
                }
            }

            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                self.extractedRecords = records
                self.selectedRecordIndex = 0
                self.isExtracting = false
            }

            for rec in records {
                store.saveRecord(rec)
            }
            XSHaptics.success()

            let totalMedia = records.reduce(0) { $0 + $1.items.count }
            XSnapToastCenter.shared.show("提取成功：共识别 \(totalMedia) 个媒体项", icon: "sparkles")

            // Background probe exact file sizes
            for idx in records.indices {
                let probed = await TweetExtractorService.shared.probeFileSizes(
                    for: records[idx],
                    quality: activeQuality,
                    format: activeFormat
                )
                if idx < extractedRecords.count && extractedRecords[idx].id == probed.id {
                    extractedRecords[idx] = probed
                    store.saveRecord(probed)
                }
            }
        } catch {
            withAnimation(.easeInOut(duration: 0.2)) {
                self.isExtracting = false
                self.errorText = error.localizedDescription
            }
            XSHaptics.error()
        }
    }

    private func copyAllLinks(record: ExtractedTweetRecord, markdown: Bool) {
        let lines: [String] = record.items.enumerated().map { idx, item in
            let url = item.resolvedDownloadURL(quality: activeQuality, format: activeFormat)
            if markdown {
                let tag = item.kind == .gif ? "GIF \(idx + 1)" : "Image \(idx + 1)"
                return "![\(tag)](\(url))"
            }
            return url
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        XSHaptics.success()
        XSnapToastCenter.shared.show("已复制全部 \(lines.count) 条下载链接", icon: "doc.on.doc.fill")
    }

    private func saveAllItems(record: ExtractedTweetRecord) async {
        isSavingBatch = true
        var succeeded = 0
        let total = record.items.count

        for (idx, item) in record.items.enumerated() {
            batchSaveStatus = "\(idx + 1)/\(total)…"
            do {
                if item.kind == .gif {
                    _ = try await store.convertAndSaveTrueGIFToPhotos(urlString: item.rawURL) { _ in }
                } else {
                    let url = item.resolvedDownloadURL(quality: activeQuality, format: activeFormat)
                    try await store.savePhotoToPhotos(urlString: url)
                }
                succeeded += 1
            } catch {
                // Continue saving remaining items
            }
        }

        isSavingBatch = false
        batchSaveStatus = ""
        if succeeded == total {
            XSHaptics.success()
            XSnapToastCenter.shared.show("全部 \(succeeded) 项已无损存入相册", icon: "checkmark.circle.fill")
        } else if succeeded > 0 {
            XSnapToastCenter.shared.show("已保存 \(succeeded)/\(total) 项到相册", icon: "checkmark.circle.fill")
        } else {
            XSHaptics.error()
            XSnapToastCenter.shared.show("保存失败，请检查相册权限和网络", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}
