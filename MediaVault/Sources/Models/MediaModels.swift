import Foundation
import SwiftUI

enum MediaPlatform: String, Codable, CaseIterable, Identifiable {
    case x = "X / Twitter"
    case telegram = "Telegram"
    case bilibili = "Bilibili"
    case tiktok = "TikTok"
    case reddit = "Reddit"
    case direct = "视频直链"
    case web = "网页视频"
    case custom = "扩展引擎"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .x: return "X"
        case .telegram: return "Telegram"
        case .bilibili: return "B站"
        case .tiktok: return "TikTok"
        case .reddit: return "Reddit"
        case .direct: return "直链"
        case .web: return "网页"
        case .custom: return "扩展"
        }
    }

    var iconName: String {
        switch self {
        case .x: return "bubble.left.and.text.bubble.right.fill"
        case .telegram: return "paperplane.fill"
        case .bilibili: return "play.tv.fill"
        case .tiktok: return "music.note"
        case .reddit: return "globe.americas.fill"
        case .direct: return "link.circle.fill"
        case .web: return "safari.fill"
        case .custom: return "sparkles"
        }
    }

    var brandColor: Color {
        switch self {
        case .x: return Color(hex: 0x38BDF8)
        case .telegram: return Color(hex: 0x2AABEE)
        case .bilibili: return Color(hex: 0xFB7299)
        case .tiktok: return Color(hex: 0xFE2C55)
        case .reddit: return Color(hex: 0xFF5700)
        case .direct: return Color(hex: 0x10B981)
        case .web: return Color(hex: 0x8B5CF6)
        case .custom: return Color(hex: 0xF59E0B)
        }
    }
}

struct VideoQualityVariant: Identifiable, Codable, Hashable {
    var id: String
    var label: String
    var detail: String
    var url: String
    var width: Int?
    var height: Int?
    var bitrate: Int?
    var fileExtension: String
    var isAudioOnly: Bool
    var isGIF: Bool
    var estimatedBytes: Int64?
    var headers: [String: String]

    var resolutionBadge: String {
        if isAudioOnly { return "音频" }
        if isGIF { return "GIF MP4" }
        if let h = height, h > 0 {
            if h >= 2160 { return "4K" }
            if h >= 1440 { return "2K" }
            if h >= 1080 { return "1080P" }
            if h >= 720 { return "720P" }
            if h >= 480 { return "480P" }
            return "\(h)P"
        }
        return fileExtension.uppercased()
    }

    var dimensionText: String {
        if let w = width, let h = height, w > 0, h > 0 {
            return "\(w)×\(h)"
        }
        return detail
    }
}

struct ParsedVideoItem: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var author: String
    var authorHandle: String?
    var platform: MediaPlatform
    var sourceURL: String
    var thumbnailURL: String?
    var durationSeconds: Double?
    var isFromQuote: Bool
    var engineName: String
    var variants: [VideoQualityVariant]
}

struct ParseResultBundle: Identifiable {
    var id: UUID = UUID()
    let originalInput: String
    let platform: MediaPlatform
    let engineUsed: String
    var videos: [ParsedVideoItem]
    let note: String?
}

enum DownloadStatus: String, Codable {
    case downloading
    case completed
    case failed
    case cancelled
}

struct DownloadTaskItem: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var author: String
    var platform: MediaPlatform
    var sourceURL: String
    var mediaURL: String
    var thumbnailURL: String?
    var qualityLabel: String
    var fileExtension: String
    var fileName: String
    var status: DownloadStatus
    var progress: Double
    var downloadedBytes: Int64
    var totalBytes: Int64
    var speedBytesPerSec: Double
    var errorMessage: String?
    var savedToPhotos: Bool
    var createdAt: Date
    var headers: [String: String]

    var localFileURL: URL {
        DownloadStorage.downloadsDirectory.appendingPathComponent(fileName)
    }

    var fileExistsLocally: Bool {
        FileManager.default.fileExists(atPath: localFileURL.path)
    }
}

struct ParseHistoryItem: Identifiable, Codable, Hashable {
    var id: String
    var url: String
    var title: String
    var platform: MediaPlatform
    var thumbnailURL: String?
    var videoCount: Int
    var parsedAt: Date
}

enum AppAppearance: String, CaseIterable, Identifiable, Codable {
    case dark = "深邃暗黑"
    case system = "跟随系统"
    case light = "清爽浅色"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum QualityPreference: String, CaseIterable, Identifiable, Codable {
    case highest = "最高清晰度"
    case balanced = "均衡 720p"
    case dataSaver = "省流标清"

    var id: String { rawValue }
}

final class AppSettingsStore: ObservableObject {
    static let shared = AppSettingsStore()

    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "mv.appearance") }
    }
    @Published var autoSaveToPhotos: Bool {
        didSet { UserDefaults.standard.set(autoSaveToPhotos, forKey: "mv.autoSaveToPhotos") }
    }
    @Published var qualityPreference: QualityPreference {
        didSet { UserDefaults.standard.set(qualityPreference.rawValue, forKey: "mv.qualityPref") }
    }
    @Published var enableWebViewFallback: Bool {
        didSet { UserDefaults.standard.set(enableWebViewFallback, forKey: "mv.webViewFallback") }
    }
    @Published var customCobaltURL: String {
        didSet { UserDefaults.standard.set(customCobaltURL, forKey: "mv.cobaltURL") }
    }
    @Published var customDesktopServerURL: String {
        didSet { UserDefaults.standard.set(customDesktopServerURL, forKey: "mv.desktopServerURL") }
    }
    @Published var twitterCookieHeader: String {
        didSet { UserDefaults.standard.set(twitterCookieHeader, forKey: "mv.twitterCookie") }
    }

    private init() {
        let defaults = UserDefaults.standard
        self.appearance = AppAppearance(rawValue: defaults.string(forKey: "mv.appearance") ?? "") ?? .dark
        self.autoSaveToPhotos = defaults.object(forKey: "mv.autoSaveToPhotos") as? Bool ?? true
        self.qualityPreference = QualityPreference(rawValue: defaults.string(forKey: "mv.qualityPref") ?? "") ?? .highest
        self.enableWebViewFallback = defaults.object(forKey: "mv.webViewFallback") as? Bool ?? true
        self.customCobaltURL = defaults.string(forKey: "mv.cobaltURL") ?? ""
        self.customDesktopServerURL = defaults.string(forKey: "mv.desktopServerURL") ?? ""
        self.twitterCookieHeader = defaults.string(forKey: "mv.twitterCookie") ?? ""
    }
}

enum DownloadStorage {
    static var downloadsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var metadataDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("MediaVaultData", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func totalDownloadedBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: downloadsDirectory,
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
}
