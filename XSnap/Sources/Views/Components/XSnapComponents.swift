import SwiftUI
import UIKit

struct XSnapShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct XSnapSharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct XSnapToastOverlay: View {
    @ObservedObject var center = XSnapToastCenter.shared

    var body: some View {
        VStack {
            if let toast = center.current {
                HStack(spacing: 10) {
                    Image(systemName: toast.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(toast.isError ? Color(hex: 0xFCA5A5) : XSTheme.accentCoral)
                    Text(toast.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(
                    Capsule(style: .continuous)
                        .fill(toast.isError ? Color(hex: 0x451219).opacity(0.96) : Color(hex: 0x1A1326).opacity(0.95))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    toast.isError ? Color(hex: 0xEF4444).opacity(0.45) : XSTheme.accentRose.opacity(0.42),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 8)
                )
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .allowsHitTesting(false)
    }
}

struct ExtractedMediaCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    let item: ExtractedMediaItem
    let index: Int
    let quality: ImageQualityPreset
    let format: ImageFormatPreference
    let onTapPreview: () -> Void
    let onShareItems: ([Any]) -> Void

    @State private var isExpandedURL = false
    @State private var isSavingPhoto = false
    @State private var isSavingMP4 = false
    @State private var isConvertingGIF = false
    @State private var gifProgress: Double = 0
    @State private var savedSuccess = false

    private var downloadURL: String {
        item.resolvedDownloadURL(quality: quality, format: format)
    }

    private var extBadge: String {
        item.resolvedExtension(format: format).uppercased()
    }

    private var previewAspectRatio: CGFloat {
        if let w = item.width, let h = item.height, w > 0, h > 0 {
            let ratio = CGFloat(w) / CGFloat(h)
            return min(max(ratio, 0.72), 1.85)
        }
        return 1.35
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Media Visual Preview (strictly bounded hit-test so tall images never overflow)
            ZStack(alignment: .topLeading) {
                Color(hex: 0x120E1C)
                    .aspectRatio(previewAspectRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: 330)
                    .overlay(
                        Group {
                            if item.kind == .gif {
                                LoopingGIFPlayerView(urlString: item.rawURL)
                            } else if let url = URL(string: item.previewURL) {
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let img):
                                        img
                                            .resizable()
                                            .scaledToFill()
                                    case .failure:
                                        Image(systemName: "photo")
                                            .font(.system(size: 32))
                                            .foregroundColor(.white.opacity(0.35))
                                    case .empty:
                                        ProgressView().tint(XSTheme.accentCoral)
                                    @unknown default:
                                        EmptyView()
                                    }
                                }
                            }
                        }
                        .allowsHitTesting(false)
                    )
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        XSHaptics.light()
                        onTapPreview()
                    }

                // Top badges overlay
                HStack(spacing: 6) {
                    if item.kind == .gif {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .bold))
                            Text("GIF 动图 #\(index + 1)")
                                .font(.system(size: 11, weight: .heavy))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(XSTheme.gifBadgeGradient, in: Capsule())
                        .shadow(color: XSTheme.accentRose.opacity(0.4), radius: 6, x: 0, y: 2)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "photo.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("\(quality.shortLabel) · \(extBadge) #\(index + 1)")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.65), in: Capsule())
                    }

                    if item.isFromQuote {
                        Text("引用推文")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(XSTheme.accentViolet.opacity(0.85), in: Capsule())
                    }

                    Spacer()

                    if let dim = item.dimensionText {
                        Text(dim)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.62), in: Capsule())
                    }
                }
                .padding(10)
                .allowsHitTesting(false)

                // Bottom-right size & zoom hint
                VStack {
                    Spacer()
                    HStack {
                        if let bytes = item.fileSizeBytes, bytes > 0 {
                            Text(XSFormatters.byteString(bytes))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }
                        Spacer()
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(7)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                    .padding(10)
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            )

            // Alt text if present
            if let alt = item.altText {
                Text("ALT：\(alt)")
                    .font(.system(size: 12))
                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                    .lineLimit(2)
            }

            // Dedicated Direct Download URL Box
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(item.kind == .gif ? "GIF 直链地址 (MP4)" : "高清图片下载直链", systemImage: "link")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(XSTheme.accentCoral)
                    Spacer()
                    Button(isExpandedURL ? "收起" : "展开完整链接") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isExpandedURL.toggle()
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                }

                HStack(alignment: .top, spacing: 8) {
                    Text(downloadURL)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.88))
                        .lineLimit(isExpandedURL ? nil : 2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        copyDownloadLink()
                    } label: {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 32)
                            .background(XSTheme.coralRoseGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(XSTheme.elevatedBackground(for: colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(XSTheme.cardBorder(for: colorScheme), lineWidth: 1)
                        )
                )
            }

            // Action Buttons Bar
            if item.kind == .gif {
                gifActionsRow
            } else {
                photoActionsRow
            }
        }
        .xsGlassCard(cornerRadius: 20, padding: 14)
    }

    private var photoActionsRow: some View {
        HStack(spacing: 8) {
            Button {
                copyDownloadLink()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "link")
                    Text("复制链接")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(XSTheme.coralRoseGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button {
                Task { await savePhoto() }
            } label: {
                HStack(spacing: 5) {
                    if isSavingPhoto {
                        ProgressView().tint(XSTheme.success).scaleEffect(0.75)
                    } else {
                        Image(systemName: savedSuccess ? "checkmark.circle.fill" : "arrow.down.to.line")
                    }
                    Text(savedSuccess ? "已保存" : "存原图")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(XSTheme.success)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(XSTheme.success.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(isSavingPhoto)

            iconActionBtn(icon: "safari.fill") {
                if let url = URL(string: downloadURL) {
                    openURL(url)
                }
            }

            iconActionBtn(icon: "square.and.arrow.up") {
                Task { await shareDownloadedFile() }
            }
        }
    }

    private var gifActionsRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    Task { await convertAndSaveTrueGIF() }
                } label: {
                    HStack(spacing: 6) {
                        if isConvertingGIF {
                            ProgressView().tint(.white).scaleEffect(0.78)
                            Text("转真 GIF \(Int(gifProgress * 100))%")
                        } else {
                            Image(systemName: "sparkles")
                            Text("转真 .gif 存相册")
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(XSTheme.gifBadgeGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(isConvertingGIF)

                Button {
                    Task { await saveGIFAsMP4() }
                } label: {
                    HStack(spacing: 5) {
                        if isSavingMP4 {
                            ProgressView().tint(XSTheme.accentCoral).scaleEffect(0.75)
                        } else {
                            Image(systemName: "film")
                        }
                        Text("存 MP4")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(XSTheme.accentCoral)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(XSTheme.accentCoral.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(isSavingMP4)

                iconActionBtn(icon: "safari.fill") {
                    if let url = URL(string: downloadURL) {
                        openURL(url)
                    }
                }

                iconActionBtn(icon: "square.and.arrow.up") {
                    Task { await shareTrueGIFOrURL() }
                }
            }
        }
    }

    private func iconActionBtn(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.primary)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(XSTheme.elevatedBackground(for: colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(XSTheme.cardBorder(for: colorScheme), lineWidth: 1)
                        )
                )
        }
    }

    // MARK: - Actions

    private func copyDownloadLink() {
        UIPasteboard.general.string = downloadURL
        XSHaptics.success()
        XSnapToastCenter.shared.show(
            item.kind == .gif ? "已复制 GIF 下载直链" : "已复制\(quality.shortLabel)下载直链",
            icon: "doc.on.doc.fill"
        )
    }

    private func savePhoto() async {
        isSavingPhoto = true
        defer { isSavingPhoto = false }
        do {
            try await XSnapStore.shared.savePhotoToPhotos(urlString: downloadURL)
            savedSuccess = true
            XSHaptics.success()
            XSnapToastCenter.shared.show("原图已无损保存到相册", icon: "checkmark.circle.fill")
        } catch {
            XSHaptics.error()
            XSnapToastCenter.shared.show(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func saveGIFAsMP4() async {
        isSavingMP4 = true
        defer { isSavingMP4 = false }
        do {
            try await XSnapStore.shared.saveGIFAsMP4ToPhotos(urlString: item.rawURL)
            XSHaptics.success()
            XSnapToastCenter.shared.show("GIF 原版 MP4 已存相册", icon: "checkmark.circle.fill")
        } catch {
            XSHaptics.error()
            XSnapToastCenter.shared.show(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func convertAndSaveTrueGIF() async {
        isConvertingGIF = true
        gifProgress = 0.05
        defer { isConvertingGIF = false }
        do {
            _ = try await XSnapStore.shared.convertAndSaveTrueGIFToPhotos(urlString: item.rawURL) { prog in
                Task { @MainActor in
                    self.gifProgress = prog
                }
            }
            XSHaptics.success()
            XSnapToastCenter.shared.show("真 .gif 动图已保存到相册！", icon: "sparkles")
        } catch {
            XSHaptics.error()
            XSnapToastCenter.shared.show(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func shareDownloadedFile() async {
        do {
            let fileURL = try await XSnapStore.shared.downloadTempFileForSharing(
                urlString: downloadURL,
                suggestedExt: item.resolvedExtension(format: format)
            )
            onShareItems([fileURL])
        } catch {
            if let url = URL(string: downloadURL) {
                onShareItems([url])
            }
        }
    }

    private func shareTrueGIFOrURL() async {
        isConvertingGIF = true
        gifProgress = 0.05
        defer { isConvertingGIF = false }
        do {
            let settings = XSnapSettingsStore.shared
            let gifURL = try await GIFConverterService.shared.convertRemoteMP4ToGIF(
                urlString: item.rawURL,
                fps: settings.gifFPS,
                maxSide: settings.gifMaxSide
            ) { prog in
                Task { @MainActor in
                    self.gifProgress = prog
                }
            }
            onShareItems([gifURL])
        } catch {
            if let url = URL(string: item.rawURL) {
                onShareItems([url])
            }
        }
    }
}
