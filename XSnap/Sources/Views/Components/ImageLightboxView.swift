import SwiftUI
import UIKit

struct LightboxPayload: Identifiable {
    let id = UUID()
    let items: [ExtractedMediaItem]
    let initialIndex: Int
    let quality: ImageQualityPreset
    let format: ImageFormatPreference
}

struct ImageLightboxView: View {
    let payload: LightboxPayload
    @Environment(\.dismiss) private var dismiss

    @State private var currentIndex: Int
    @State private var isSaving = false
    @State private var sharePayload: XSnapSharePayload?

    init(payload: LightboxPayload) {
        self.payload = payload
        _currentIndex = State(initialValue: payload.initialIndex)
    }

    private var activeItem: ExtractedMediaItem {
        let idx = min(max(0, currentIndex), payload.items.count - 1)
        return payload.items[idx]
    }

    private var activeDownloadURL: String {
        activeItem.resolvedDownloadURL(quality: payload.quality, format: payload.format)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(payload.items.enumerated()), id: \.element.id) { idx, item in
                    Group {
                        if item.kind == .gif {
                            LoopingGIFPlayerView(urlString: item.rawURL)
                                .aspectRatio(
                                    CGFloat(max(1, item.width ?? 16)) / CGFloat(max(1, item.height ?? 9)),
                                    contentMode: .fit
                                )
                                .padding(.horizontal, 8)
                        } else {
                            ZoomablePhotoView(
                                urlString: item.resolvedDownloadURL(quality: payload.quality, format: payload.format)
                            )
                        }
                    }
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            // Top overlay bar
            VStack {
                HStack {
                    Text("\(currentIndex + 1) / \(payload.items.count)")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())

                    if let dim = activeItem.dimensionText {
                        Text(dim)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                Spacer()

                // Bottom frosted action bar
                VStack(spacing: 10) {
                    Text(activeDownloadURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 12)

                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.string = activeDownloadURL
                            XSHaptics.success()
                            XSnapToastCenter.shared.show("已复制高清直链", icon: "doc.on.doc.fill")
                        } label: {
                            Label("复制直链", systemImage: "doc.on.doc")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }

                        Button {
                            Task { await saveCurrentItem() }
                        } label: {
                            HStack(spacing: 6) {
                                if isSaving {
                                    ProgressView().tint(.white).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "arrow.down.to.line")
                                }
                                Text(activeItem.kind == .gif ? "存真 GIF" : "保存原图")
                            }
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(XSTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .disabled(isSaving)

                        Button {
                            if let url = URL(string: activeDownloadURL) {
                                sharePayload = XSnapSharePayload(items: [url])
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }

            XSnapToastOverlay()
        }
        .sheet(item: $sharePayload) { p in
            XSnapShareSheet(items: p.items)
        }
    }

    private func saveCurrentItem() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if activeItem.kind == .gif {
                _ = try await XSnapStore.shared.convertAndSaveTrueGIFToPhotos(urlString: activeItem.rawURL) { _ in }
                XSHaptics.success()
                XSnapToastCenter.shared.show("真 GIF 动图已存入相册", icon: "sparkles")
            } else {
                try await XSnapStore.shared.savePhotoToPhotos(urlString: activeDownloadURL)
                XSHaptics.success()
                XSnapToastCenter.shared.show("无损原图已存入相册", icon: "checkmark.circle.fill")
            }
        } catch {
            XSHaptics.error()
            XSnapToastCenter.shared.show(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}

private struct ZoomablePhotoView: View {
    let urlString: String
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    var body: some View {
        ZStack {
            if let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { val in
                                        scale = min(max(1.0, lastScale * val), 4.5)
                                    }
                                    .onEnded { _ in
                                        lastScale = scale
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                    if scale > 1.2 {
                                        scale = 1.0
                                        lastScale = 1.0
                                    } else {
                                        scale = 2.4
                                        lastScale = 2.4
                                    }
                                }
                            }
                    case .failure:
                        VStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 36))
                                .foregroundColor(.white.opacity(0.6))
                            Text("原图加载失败")
                                .foregroundColor(.white.opacity(0.7))
                        }
                    case .empty:
                        ProgressView().tint(.white)
                    @unknown default:
                        EmptyView()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
