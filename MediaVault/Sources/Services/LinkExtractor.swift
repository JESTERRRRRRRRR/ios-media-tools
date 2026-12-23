import Foundation

enum LinkExtractor {
    static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    /// Extracts all http/https URLs from arbitrary pasted text (including share copywriting).
    static func extractURLs(from rawText: String) -> [URL] {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results: [URL] = []
        var seen = Set<String>()

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            let matches = detector.matches(in: trimmed, options: [], range: nsRange)
            for match in matches {
                if let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    let clean = stripTrailingPunctuation(url.absoluteString)
                    if let valid = URL(string: clean), seen.insert(valid.absoluteString).inserted {
                        results.append(valid)
                    }
                }
            }
        }

        // Fallback if user pasted a bare domain like "x.com/user/status/123" or "t.me/channel/45"
        if results.isEmpty {
            let candidate = stripTrailingPunctuation(trimmed)
            if !candidate.contains(" "), candidate.contains(".") {
                if let valid = URL(string: "https://\(candidate)") {
                    results.append(valid)
                }
            }
        }

        return results
    }

    static func stripTrailingPunctuation(_ raw: String) -> String {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let unwanted = CharacterSet(charactersIn: ".,;:!?)]}>\"'，。；！？）】》")
        while let last = str.unicodeScalars.last, unwanted.contains(last) {
            str.removeLast()
        }
        return str
    }

    static func detectPlatform(for url: URL) -> MediaPlatform {
        let host = (url.host ?? "").lowercased()
        let pathLower = url.path.lowercased()

        let directExts = [".mp4", ".mov", ".m4v", ".webm", ".m3u8"]
        if directExts.contains(where: { pathLower.hasSuffix($0) }) {
            return .direct
        }

        if host == "x.com" || host.hasSuffix(".x.com") ||
            host == "twitter.com" || host.hasSuffix(".twitter.com") ||
            host.contains("fxtwitter.com") || host.contains("vxtwitter.com") ||
            host.contains("fixupx.com") || host.contains("fixvx.com") ||
            host == "t.co" {
            return .x
        }

        if host == "t.me" || host.hasSuffix(".t.me") ||
            host == "telegram.me" || host.hasSuffix(".telegram.me") ||
            host == "telegram.dog" {
            return .telegram
        }

        if host.contains("bilibili.com") || host == "b23.tv" || host.hasSuffix(".b23.tv") {
            return .bilibili
        }

        if host.contains("tiktok.com") {
            return .tiktok
        }

        if host.contains("reddit.com") || host == "redd.it" || host.hasSuffix(".redd.it") {
            return .reddit
        }

        return .web
    }

    static func isShortLink(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        return host == "t.co" ||
            host == "b23.tv" ||
            host == "vm.tiktok.com" ||
            host == "vt.tiktok.com" ||
            host == "redd.it" ||
            host == "bit.ly" ||
            host == "tinyurl.com"
    }

    static func resolveRedirects(for url: URL) async -> URL {
        guard isShortLink(url) else { return url }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            if let finalURL = response.url {
                return finalURL
            }
        } catch {
            // Fall back to original URL
        }
        return url
    }

    static func extractTweetID(from url: URL) -> String? {
        let str = url.absoluteString
        let patterns = [
            #"(?:status|statuses)/(\d{10,22})"#,
            #"/i/web/status/(\d{10,22})"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(str.startIndex..<str.endIndex, in: str)
                if let match = regex.firstMatch(in: str, options: [], range: range),
                   match.numberOfRanges >= 2,
                   let r = Range(match.range(at: 1), in: str) {
                    return String(str[r])
                }
            }
        }
        return nil
    }

    struct TelegramPostRef {
        let channel: String
        let postID: String
        let isPrivateChannel: Bool
    }

    static func extractTelegramPost(from url: URL) -> TelegramPostRef? {
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else { return nil }

        // Private channel format: t.me/c/<channel_id>/<post_id>
        if parts[0].lowercased() == "c", parts.count >= 3 {
            return TelegramPostRef(channel: parts[1], postID: parts[2], isPrivateChannel: true)
        }

        // Web preview format: t.me/s/<channel>/<post_id>
        if parts[0].lowercased() == "s", parts.count >= 3 {
            let pid = parts[2].components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            if !pid.isEmpty {
                return TelegramPostRef(channel: parts[1], postID: pid, isPrivateChannel: false)
            }
        }

        // Standard public format: t.me/<channel>/<post_id>
        let pid = parts[1].components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        if !pid.isEmpty {
            return TelegramPostRef(channel: parts[0], postID: pid, isPrivateChannel: false)
        }

        return nil
    }

    static func extractBilibiliBVID(from url: URL) -> String? {
        let str = url.absoluteString
        guard let regex = try? NSRegularExpression(pattern: #"(BV[0-9A-Za-z]{10})"#, options: []) else {
            return nil
        }
        let range = NSRange(str.startIndex..<str.endIndex, in: str)
        if let match = regex.firstMatch(in: str, options: [], range: range),
           let r = Range(match.range(at: 1), in: str) {
            return String(str[r])
        }
        return nil
    }

    /// Replicates X embed syndication token: ((Number(id) / 1e15) * Math.PI).toString(36).replace(/(0+|\.)/g, '')
    static func syndicationToken(for tweetID: String) -> String {
        guard let numericID = Double(tweetID) else { return "4a9" }
        let value = (numericID / 1e15) * Double.pi
        let base36 = doubleToBase36(value)
        return base36.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "0", with: "")
    }

    private static func doubleToBase36(_ value: Double) -> String {
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        guard value.isFinite, value > 0 else { return "1" }

        var intPart = Int64(floor(value))
        var fracPart = value - floor(value)

        var intStr = ""
        if intPart == 0 {
            intStr = "0"
        } else {
            while intPart > 0 {
                let rem = Int(intPart % 36)
                intStr.insert(alphabet[rem], at: intStr.startIndex)
                intPart /= 36
            }
        }

        var fracStr = ""
        for _ in 0..<10 {
            fracPart *= 36.0
            let digit = Int(floor(fracPart))
            if digit >= 0 && digit < 36 {
                fracStr.append(alphabet[digit])
                fracPart -= Double(digit)
            }
            if fracPart < 1e-12 { break }
        }

        return fracStr.isEmpty ? intStr : "\(intStr).\(fracStr)"
    }
}
