import Foundation
import Photos
import SwiftUI

enum XSnapStorage {
    static var metadataDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("XSnapData", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var gifCacheDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("ExportedMedia", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func cacheSizeBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: gifCacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    static func clearCache() {
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: gifCacheDirectory, includingPropertiesForKeys: nil) {
            for item in contents {
                try? fm.removeItem(at: item)
            }
        }
    }
}

@MainActor
final class XSnapToastCenter: ObservableObject {
    static let shared = XSnapToastCenter()

    struct Toast: Equatable {
        let id = UUID()
        let text: String
        let icon: String
        let isError: Bool
    }

    @Published var current: Toast?
    private var dismissTask: Task<Void, Never>?

    func show(_ text: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
            current = Toast(text: text, icon: icon, isError: isError)
        }
        dismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.22)) {
                    current = nil
                }
            }
        }
    }
}

@MainActor
final class XSnapStore: ObservableObject {
    static let shared = XSnapStore()

    @Published var history: [ExtractedTweetRecord] = []
    @Published var cacheBytes: Int64 = 0

    private let historyFileURL = XSnapStorage.metadataDirectory.appendingPathComponent("xsnap_history.json")

    private init() {
        loadHistory()
        refreshCacheSize()
    }

    func saveRecord(_ record: ExtractedTweetRecord) {
        let wasFavorite = history.first(where: { $0.tweetID == record.tweetID })?.isFavorite ?? false
        history.removeAll { $0.tweetID == record.tweetID }
        var mutable = record
        mutable.isFavorite = wasFavorite
        history.insert(mutable, at: 0)
        if history.count > 100 {
            history = Array(history.prefix(100))
        }
        persistHistory()
    }

    func toggleFavorite(tweetID: String) {
        if let idx = history.firstIndex(where: { $0.tweetID == tweetID }) {
            history[idx].isFavorite.toggle()
            persistHistory()
            XSHaptics.light()
        }
    }

    func deleteRecord(_ record: ExtractedTweetRecord) {
        history.removeAll { $0.id == record.id }
        persistHistory()
    }

    func clearHistory(keepFavorites: Bool = false) {
        if keepFavorites {
            history.removeAll { !$0.isFavorite }
        } else {
            history.removeAll()
        }
        persistHistory()
    }

    func refreshCacheSize() {
        cacheBytes = XSnapStorage.cacheSizeBytes()
    }

    func clearExportCache() {
        XSnapStorage.clearCache()
        refreshCacheSize()
    }

    // MARK: - Lossless Photo & GIF Saving to System Photos

    func savePhotoToPhotos(urlString: String) async throws {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "XSnap", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的图片链接"])
        }
        try await ensurePhotosPermission()
        let (data, resp) = try await URLSession.shared.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "XSnap", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "图片下载失败 (HTTP \(http.statusCode))"])
        }

        // Write original lossless bytes directly into PHAssetCreationRequest (avoids UIImage recompression)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }
    }

    func saveGIFAsMP4ToPhotos(urlString: String) async throws {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "XSnap", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 GIF 链接"])
        }
        try await ensurePhotosPermission()
        let (data, resp) = try await URLSession.shared.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "XSnap", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载失败 (HTTP \(http.statusCode))"])
        }
        let tempFile = XSnapStorage.gifCacheDirectory.appendingPathComponent("XSnap_GIF_\(UUID().uuidString.prefix(6)).mp4")
        try data.write(to: tempFile, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tempFile)
        }
    }

    func convertAndSaveTrueGIFToPhotos(
        urlString: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try await ensurePhotosPermission()
        let settings = XSnapSettingsStore.shared
        let gifURL = try await GIFConverterService.shared.convertRemoteMP4ToGIF(
            urlString: urlString,
            fps: settings.gifFPS,
            maxSide: settings.gifMaxSide,
            onProgress: onProgress
        )

        let gifData = try Data(contentsOf: gifURL)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = "com.compuserve.gif"
            request.addResource(with: .photo, data: gifData, options: options)
        }

        refreshCacheSize()
        return gifURL
    }

    func downloadTempFileForSharing(urlString: String, suggestedExt: String) async throws -> URL {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "XSnap", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效链接"])
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let file = XSnapStorage.gifCacheDirectory.appendingPathComponent("XSnap_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(4)).\(suggestedExt)")
        try data.write(to: file, options: .atomic)
        refreshCacheSize()
        return file
    }

    private func ensurePhotosPermission() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "XSnap", code: 403, userInfo: [NSLocalizedDescriptionKey: "请在系统设置中允许 XSnap 访问相册"])
        }
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    private func loadHistory() {
        if let data = try? Data(contentsOf: historyFileURL),
           let decoded = try? JSONDecoder().decode([ExtractedTweetRecord].self, from: data) {
            self.history = decoded
        }
    }
}
