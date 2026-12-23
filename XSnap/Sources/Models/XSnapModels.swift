import Foundation
import SwiftUI

enum TweetMediaKind: String, Codable {
    case photo
    case gif

    var displayBadge: String {
        switch self {
        case .photo: return "原图"
        case .gif: return "GIF 动图"
        }
    }
}

enum ImageQualityPreset: String, CaseIterable, Identifiable, Codable {
    case orig = "orig"
    case large = "4096x4096"
    case medium = "medium"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .orig: return "原图 (orig)"
        case .large: return "4K 大图"
        case .medium: return "标准省流"
        }
    }

    var shortLabel: String {
        switch self {
        case .orig: return "原图"
        case .large: return "4K大图"
        case .medium: return "标准"
        }
    }
}

enum ImageFormatPreference: String, CaseIterable, Identifiable, Codable {
    case original = "original"
    case jpg = "jpg"
    case png = "png"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .original: return "保持原格式"
        case .jpg: return "强制 JPG"
        case .png: return "无损 PNG"
        }
    }
}

enum EnginePriority: String, CaseIterable, Identifiable, Codable {
    case auto = "自动容错"
    case fxFirst = "FxTwitter 优先"
    case vxFirst = "VxTwitter 优先"
    case syndicationFirst = "官方 Syndication 优先"

    var id: String { rawValue }
}

enum XSnapAppearance: String, CaseIterable, Identifiable, Codable {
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

struct ExtractedMediaItem: Identifiable, Codable, Hashable {
    var id: String
    var kind: TweetMediaKind
    var rawURL: String
    var previewURL: String
    var width: Int?
    var height: Int?
    var originalFormat: String // "jpg", "png", "webp", "mp4"
    var altText: String?
    var isFromQuote: Bool
    var fileSizeBytes: Int64?

    var dimensionText: String? {
        guard let w = width, let h = height, w > 0, h > 0 else { return nil }
        return "\(w) × \(h)"
    }

    /// Generates the canonical direct download URL for this photo or GIF.
    func resolvedDownloadURL(
        quality: ImageQualityPreset,
        format: ImageFormatPreference
    ) -> String {
        switch kind {
        case .gif:
            return rawURL
        case .photo:
            return Self.buildTwitterPhotoURL(
                rawURL: rawURL,
                originalFormat: originalFormat,
                quality: quality,
                format: format
            )
        }
    }

    func resolvedExtension(format: ImageFormatPreference) -> String {
        switch kind {
        case .gif:
            return "mp4"
        case .photo:
            switch format {
            case .original:
                let f = originalFormat.lowercased()
                return ["jpg", "jpeg", "png", "webp"].contains(f) ? (f == "jpeg" ? "jpg" : f) : "jpg"
            case .jpg:
                return "jpg"
            case .png:
                return "png"
            }
        }
    }

    static func buildTwitterPhotoURL(
        rawURL: String,
        originalFormat: String,
        quality: ImageQualityPreset,
        format: ImageFormatPreference
    ) -> String {
        guard var comps = URLComponents(string: rawURL),
              let host = comps.host?.lowercased(),
              host.contains("pbs.twimg.com") else {
            return rawURL
        }

        var path = comps.path
        var detectedFormat = originalFormat.lowercased()

        // Strip file extension like .jpg / .png from path so we can cleanly apply ?format=...&name=...
        for ext in [".jpg", ".jpeg", ".png", ".webp"] {
            if path.lowercased().hasSuffix(ext) {
                if detectedFormat.isEmpty {
                    detectedFormat = ext == ".jpeg" ? "jpg" : String(ext.dropFirst())
                }
                path = String(path.dropLast(ext.count))
                break
            }
        }

        if let existingFormat = comps.queryItems?.first(where: { $0.name == "format" })?.value,
           !existingFormat.isEmpty,
           detectedFormat.isEmpty {
            detectedFormat = existingFormat.lowercased()
        }

        let targetFormat: String
        switch format {
        case .original:
            targetFormat = ["jpg", "png", "webp"].contains(detectedFormat) ? detectedFormat : "jpg"
        case .jpg:
            targetFormat = "jpg"
        case .png:
            targetFormat = "png"
        }

        comps.path = path
        comps.queryItems = [
            URLQueryItem(name: "format", value: targetFormat),
            URLQueryItem(name: "name", value: quality.rawValue)
        ]

        return comps.string ?? rawURL
    }
}

struct ExtractedTweetRecord: Identifiable, Codable, Hashable {
    var id: String
    var tweetID: String
    var sourceURL: String
    var authorName: String
    var authorHandle: String
    var authorAvatarURL: String?
    var text: String
    var createdAtText: String?
    var engineUsed: String
    var items: [ExtractedMediaItem]
    var extractedAt: Date
    var isFavorite: Bool

    var photoCount: Int {
        items.filter { $0.kind == .photo }.count
    }

    var gifCount: Int {
        items.filter { $0.kind == .gif }.count
    }

    var summaryBadgeText: String {
        var parts: [String] = []
        if photoCount > 0 { parts.append("\(photoCount) 张原图") }
        if gifCount > 0 { parts.append("\(gifCount) 个 GIF") }
        return parts.joined(separator: " · ")
    }
}

final class XSnapSettingsStore: ObservableObject {
    static let shared = XSnapSettingsStore()

    @Published var appearance: XSnapAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "xs.appearance") }
    }
    @Published var defaultQuality: ImageQualityPreset {
        didSet { UserDefaults.standard.set(defaultQuality.rawValue, forKey: "xs.quality") }
    }
    @Published var defaultFormat: ImageFormatPreference {
        didSet { UserDefaults.standard.set(defaultFormat.rawValue, forKey: "xs.format") }
    }
    @Published var enginePriority: EnginePriority {
        didSet { UserDefaults.standard.set(enginePriority.rawValue, forKey: "xs.engine") }
    }
    @Published var gifFPS: Int {
        didSet { UserDefaults.standard.set(gifFPS, forKey: "xs.gifFPS") }
    }
    @Published var gifMaxSide: Int {
        didSet { UserDefaults.standard.set(gifMaxSide, forKey: "xs.gifMaxSide") }
    }

    private init() {
        let d = UserDefaults.standard
        self.appearance = XSnapAppearance(rawValue: d.string(forKey: "xs.appearance") ?? "") ?? .dark
        self.defaultQuality = ImageQualityPreset(rawValue: d.string(forKey: "xs.quality") ?? "") ?? .orig
        self.defaultFormat = ImageFormatPreference(rawValue: d.string(forKey: "xs.format") ?? "") ?? .original
        self.enginePriority = EnginePriority(rawValue: d.string(forKey: "xs.engine") ?? "") ?? .auto
        let savedFPS = d.integer(forKey: "xs.gifFPS")
        self.gifFPS = [15, 20, 24].contains(savedFPS) ? savedFPS : 20
        let savedMax = d.integer(forKey: "xs.gifMaxSide")
        self.gifMaxSide = [0, 480, 720].contains(savedMax) ? savedMax : 720
    }
}
