import SwiftUI
import AVKit

struct PlayableMediaItem: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
    let headers: [String: String]
}

struct VideoPlayerSheet: View {
    let media: PlayableMediaItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if let player = player {
                    AVPlayerViewControllerRepresentable(player: player)
                        .ignoresSafeArea()
                } else {
                    ProgressView("正在准备视频流…")
                        .tint(.white)
                        .foregroundColor(.white)
                }
            }
            .navigationTitle(media.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.82), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            let avPlayer: AVPlayer
            if media.url.isFileURL || media.headers.isEmpty {
                avPlayer = AVPlayer(url: media.url)
            } else {
                let asset = AVURLAsset(
                    url: media.url,
                    options: ["AVURLAssetHTTPHeaderFieldsKey": media.headers]
                )
                let item = AVPlayerItem(asset: asset)
                avPlayer = AVPlayer(playerItem: item)
            }
            self.player = avPlayer
            avPlayer.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

private struct AVPlayerViewControllerRepresentable: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}
