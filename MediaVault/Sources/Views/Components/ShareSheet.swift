import SwiftUI
import UIKit

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ToastOverlayView: View {
    @ObservedObject var center = ToastCenter.shared

    var body: some View {
        VStack {
            if let toast = center.current {
                HStack(spacing: 10) {
                    Image(systemName: toast.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(toast.isError ? Color(hex: 0xFCA5A5) : Color(hex: 0x67E8F9))
                    Text(toast.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(
                    Capsule(style: .continuous)
                        .fill(toast.isError ? Color(hex: 0x451219).opacity(0.95) : Color(hex: 0x0F172A).opacity(0.94))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    toast.isError ? Color(hex: 0xEF4444).opacity(0.45) : Color(hex: 0x38BDF8).opacity(0.35),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: .black.opacity(0.35), radius: 14, x: 0, y: 8)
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

struct RemoteThumbnailView: View {
    let urlString: String?
    var placeholderIcon: String = "film.fill"

    var body: some View {
        Color.clear
            .overlay(
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: 0x162238), Color(hex: 0x0D1526)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    if let str = urlString, let url = URL(string: str) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            case .failure:
                                Image(systemName: placeholderIcon)
                                    .font(.system(size: 28, weight: .light))
                                    .foregroundColor(Color.white.opacity(0.32))
                            case .empty:
                                ProgressView()
                                    .tint(MVTheme.accentCyan)
                            @unknown default:
                                EmptyView()
                            }
                        }
                    } else {
                        Image(systemName: placeholderIcon)
                            .font(.system(size: 28, weight: .light))
                            .foregroundColor(Color.white.opacity(0.32))
                    }
                }
            )
            .clipped()
            .contentShape(Rectangle())
            .allowsHitTesting(false)
    }
}

struct PlatformBadge: View {
    let platform: MediaPlatform

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: platform.iconName)
                .font(.system(size: 11, weight: .semibold))
            Text(platform.shortName)
                .font(.system(size: 11, weight: .bold))
        }
        .foregroundColor(platform.brandColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(platform.brandColor.opacity(0.16))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(platform.brandColor.opacity(0.32), lineWidth: 0.8)
                )
        )
    }
}
