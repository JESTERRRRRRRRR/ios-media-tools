import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

enum GIFConvertError: LocalizedError {
    case invalidURL
    case downloadFailed
    case zeroDuration
    case failedToCreateDestination
    case failedToFinalize

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "GIF 媒体链接无效"
        case .downloadFailed: return "下载 GIF 源文件失败"
        case .zeroDuration: return "无法读取动图时长"
        case .failedToCreateDestination: return "初始化 GIF 编码器失败"
        case .failedToFinalize: return "生成 GIF 文件失败"
        }
    }
}

/// Converts X/Twitter animated_gif MP4 loops into true native `.gif` files completely on-device.
final class GIFConverterService {
    static let shared = GIFConverterService()

    private init() {}

    func convertRemoteMP4ToGIF(
        urlString: String,
        fps: Int = 20,
        maxSide: Int = 720,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let remoteURL = URL(string: urlString) else {
            throw GIFConvertError.invalidURL
        }

        onProgress(0.08)
        let (data, response) = try await URLSession.shared.data(from: remoteURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw GIFConvertError.downloadFailed
        }

        let cacheDir = XSnapStorage.gifCacheDirectory
        let tempMP4 = cacheDir.appendingPathComponent("src_\(UUID().uuidString).mp4")
        try data.write(to: tempMP4, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempMP4) }

        onProgress(0.22)

        let asset = AVURLAsset(url: tempMP4)
        let durationTime = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(durationTime)
        guard durationSeconds.isFinite, durationSeconds > 0.05 else {
            throw GIFConvertError.zeroDuration
        }

        let targetFPS = max(10, min(24, fps))
        let maxFrames = 240
        let rawCount = max(2, Int(ceil(durationSeconds * Double(targetFPS))))
        let frameCount = min(rawCount, maxFrames)
        let frameDelay = durationSeconds / Double(frameCount)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.02, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.02, preferredTimescale: 600)
        if maxSide > 0 {
            generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        }

        let outputURL = cacheDir.appendingPathComponent("XSnap_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(5)).gif")
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.gif.identifier as CFString,
            frameCount,
            nil
        ) else {
            throw GIFConvertError.failedToCreateDestination
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFUnclampedDelayTime: frameDelay,
                kCGImagePropertyGIFDelayTime: frameDelay
            ]
        ]

        var addedFrames = 0
        for index in 0..<frameCount {
            let seconds = Double(index) * frameDelay
            let cmTime = CMTime(seconds: seconds, preferredTimescale: 600)
            do {
                let result = try await generator.image(at: cmTime)
                CGImageDestinationAddImage(destination, result.image, frameProperties as CFDictionary)
                addedFrames += 1
            } catch {
                // Skip individual unreadable frame gracefully
            }
            let ratio = 0.22 + (Double(index + 1) / Double(frameCount)) * 0.72
            onProgress(min(0.95, ratio))
        }

        guard addedFrames > 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            throw GIFConvertError.failedToFinalize
        }

        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: outputURL)
            throw GIFConvertError.failedToFinalize
        }

        onProgress(1.0)
        return outputURL
    }
}
