import Foundation

enum TweetExtractError: LocalizedError {
    case noValidTweetURL
    case onlyVideoNoImageOrGIF
    case noMediaFound
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .noValidTweetURL:
            return "未识别到有效的 X / Twitter 推文链接，请粘贴包含 /status/数字ID 的推文链接。"
        case .onlyVideoNoImageOrGIF:
            return "这条推文只包含普通视频，没有图片或 GIF 动图。如需下载视频请使用 MediaVault。"
        case .noMediaFound:
            return "未能从该推文中提取到图片或 GIF（可能是纯文字推文、锁推或当前网络无法连通 X 节点）。"
        case .networkError(let msg):
            return "解析网络请求失败：\(msg)"
        }
    }
}

final class TweetExtractorService {
    static let shared = TweetExtractorService()

    private let session: URLSession
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 16
        config.timeoutIntervalForResource = 28
        self.session = URLSession(configuration: config)
    }

    // MARK: - Public Multi-Tweet Extraction

    func extractTweets(
        from rawInput: String,
        priority: EnginePriority,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> [ExtractedTweetRecord] {
        let urls = extractURLs(from: rawInput)
        guard !urls.isEmpty else {
            throw TweetExtractError.noValidTweetURL
        }

        var tweetTargets: [(id: String, url: String)] = []
        var seenIDs = Set<String>()

        onStatus("正在识别推文链接…")
        for url in urls {
            let resolved = await resolveShortURLIfNeeded(url)
            if let tid = extractTweetID(from: resolved), seenIDs.insert(tid).inserted {
                tweetTargets.append((tid, resolved.absoluteString))
            }
        }

        guard !tweetTargets.isEmpty else {
            throw TweetExtractError.noValidTweetURL
        }

        var records: [ExtractedTweetRecord] = []
        var lastError: Error?

        for (index, target) in tweetTargets.enumerated() {
            let prefix = tweetTargets.count > 1 ? "[\(index + 1)/\(tweetTargets.count)] " : ""
            do {
                let record = try await extractSingleTweet(
                    tweetID: target.id,
                    sourceURL: target.url,
                    priority: priority,
                    statusPrefix: prefix,
                    onStatus: onStatus
                )
                records.append(record)
            } catch {
                lastError = error
            }
        }

        if records.isEmpty {
            throw lastError ?? TweetExtractError.noMediaFound
        }

        return records
    }

    private func extractSingleTweet(
        tweetID: String,
        sourceURL: String,
        priority: EnginePriority,
        statusPrefix: String,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ExtractedTweetRecord {
        let engines: [String]
        switch priority {
        case .auto, .fxFirst:
            engines = ["fx", "vx", "syndication"]
        case .vxFirst:
            engines = ["vx", "fx", "syndication"]
        case .syndicationFirst:
            engines = ["syndication", "fx", "vx"]
        }

        var sawRegularVideoOnly = false
        var lastError: Error?

        for engine in engines {
            do {
                switch engine {
                case "fx":
                    onStatus("\(statusPrefix)正在通过 FxTwitter 提取原图与 GIF…")
                    let res = try await fetchFxTwitter(tweetID: tweetID, sourceURL: sourceURL)
                    if let record = res.record { return record }
                    if res.hadVideoOnly { sawRegularVideoOnly = true }

                case "vx":
                    onStatus("\(statusPrefix)正在通过 VxTwitter 引擎提取…")
                    let res = try await fetchVxTwitter(tweetID: tweetID, sourceURL: sourceURL)
                    if let record = res.record { return record }
                    if res.hadVideoOnly { sawRegularVideoOnly = true }

                default:
                    onStatus("\(statusPrefix)正在通过 X 官方 Syndication 引擎提取…")
                    let res = try await fetchSyndication(tweetID: tweetID, sourceURL: sourceURL)
                    if let record = res.record { return record }
                    if res.hadVideoOnly { sawRegularVideoOnly = true }
                }
            } catch {
                lastError = error
            }
        }

        if sawRegularVideoOnly {
            throw TweetExtractError.onlyVideoNoImageOrGIF
        }
        if let err = lastError as? TweetExtractError {
            throw err
        }
        throw TweetExtractError.noMediaFound
    }

    // MARK: - Engine 1: FxTwitter

    private struct SingleEngineOutcome {
        let record: ExtractedTweetRecord?
        let hadVideoOnly: Bool
    }

    private func fetchFxTwitter(tweetID: String, sourceURL: String) async throws -> SingleEngineOutcome {
        let endpoints = [
            "https://api.fxtwitter.com/status/\(tweetID)",
            "https://api.fxtwitter.com/2/status/\(tweetID)"
        ]

        for endpoint in endpoints {
            guard let url = URL(string: endpoint),
                  let json = try? await fetchJSON(url: url) else { continue }
            guard let tweet = (json["tweet"] as? [String: Any]) ?? (json["status"] as? [String: Any]) else { continue }

            let mainExtract = extractFxMedia(from: tweet, tweetID: tweetID, isQuote: false)
            var items = mainExtract.items
            var hadVideo = mainExtract.hadRegularVideo

            if let quote = tweet["quote"] as? [String: Any] {
                let qExtract = extractFxMedia(from: quote, tweetID: "\(tweetID)_q", isQuote: true)
                items.append(contentsOf: qExtract.items)
                if qExtract.hadRegularVideo { hadVideo = true }
            }

            items = deduplicateMedia(items)
            if !items.isEmpty {
                let author = tweet["author"] as? [String: Any]
                let record = ExtractedTweetRecord(
                    id: "\(tweetID)_\(UUID().uuidString)",
                    tweetID: tweetID,
                    sourceURL: sourceURL,
                    authorName: (author?["name"] as? String) ?? "X 用户",
                    authorHandle: (author?["screen_name"] as? String).map { "@\($0)" } ?? "@unknown",
                    authorAvatarURL: author?["avatar_url"] as? String,
                    text: cleanTweetText(tweet["text"] as? String ?? ""),
                    createdAtText: tweet["created_at"] as? String,
                    engineUsed: "FxTwitter",
                    items: items,
                    extractedAt: Date(),
                    isFavorite: false
                )
                return SingleEngineOutcome(record: record, hadVideoOnly: false)
            } else if hadVideo {
                return SingleEngineOutcome(record: nil, hadVideoOnly: true)
            }
        }

        return SingleEngineOutcome(record: nil, hadVideoOnly: false)
    }

    private func extractFxMedia(
        from tweet: [String: Any],
        tweetID: String,
        isQuote: Bool
    ) -> (items: [ExtractedMediaItem], hadRegularVideo: Bool) {
        guard let media = tweet["media"] as? [String: Any] else { return ([], false) }
        var items: [ExtractedMediaItem] = []
        var hadRegularVideo = false

        // 1. Photos
        if let photos = media["photos"] as? [[String: Any]] {
            for (idx, p) in photos.enumerated() {
                guard let url = p["url"] as? String, !url.isEmpty else { continue }
                let size = p["size"] as? [String: Any]
                let w = parseInt(p["width"]) ?? parseInt(size?["width"])
                let h = parseInt(p["height"]) ?? parseInt(size?["height"])
                let fmt = detectImageFormat(from: url)
                let preview = ExtractedMediaItem.buildTwitterPhotoURL(
                    rawURL: url, originalFormat: fmt, quality: .large, format: .original
                )
                items.append(ExtractedMediaItem(
                    id: "\(tweetID)_fx_p_\(idx)",
                    kind: .photo,
                    rawURL: url,
                    previewURL: preview,
                    width: w,
                    height: h,
                    originalFormat: fmt,
                    altText: nonEmpty(p["altText"] as? String),
                    isFromQuote: isQuote,
                    fileSizeBytes: nil
                ))
            }
        }

        // 2. GIFs (often inside media.videos or media.all with type == "gif" / "animated_gif" or URL containing tweet_video)
        var videoCandidates: [[String: Any]] = []
        if let vids = media["videos"] as? [[String: Any]] {
            videoCandidates.append(contentsOf: vids)
        }
        if let all = media["all"] as? [[String: Any]] {
            for entry in all {
                let t = (entry["type"] as? String ?? "").lowercased()
                if t == "photo" || t == "image" {
                    if let url = entry["url"] as? String, !url.isEmpty {
                        let size = entry["size"] as? [String: Any]
                        let fmt = detectImageFormat(from: url)
                        items.append(ExtractedMediaItem(
                            id: "\(tweetID)_fx_allp_\(items.count)",
                            kind: .photo,
                            rawURL: url,
                            previewURL: ExtractedMediaItem.buildTwitterPhotoURL(rawURL: url, originalFormat: fmt, quality: .large, format: .original),
                            width: parseInt(entry["width"]) ?? parseInt(size?["width"]),
                            height: parseInt(entry["height"]) ?? parseInt(size?["height"]),
                            originalFormat: fmt,
                            altText: nonEmpty(entry["altText"] as? String),
                            isFromQuote: isQuote,
                            fileSizeBytes: nil
                        ))
                    }
                } else if t == "gif" || t == "animated_gif" || t == "video" {
                    videoCandidates.append(entry)
                }
            }
        }

        for (idx, vid) in videoCandidates.enumerated() {
            let t = (vid["type"] as? String ?? "").lowercased()
            let directURL = bestMP4URL(from: vid) ?? (vid["url"] as? String ?? "")
            let isGIF = t == "gif" || t == "animated_gif" || directURL.lowercased().contains("/tweet_video/")
            if isGIF, !directURL.isEmpty {
                let size = vid["size"] as? [String: Any]
                let thumb = (vid["thumbnail_url"] as? String) ?? (vid["preview_image_url"] as? String) ?? ""
                items.append(ExtractedMediaItem(
                    id: "\(tweetID)_fx_g_\(idx)",
                    kind: .gif,
                    rawURL: directURL,
                    previewURL: thumb,
                    width: parseInt(vid["width"]) ?? parseInt(size?["width"]),
                    height: parseInt(vid["height"]) ?? parseInt(size?["height"]),
                    originalFormat: "mp4",
                    altText: nonEmpty(vid["altText"] as? String),
                    isFromQuote: isQuote,
                    fileSizeBytes: nil
                ))
            } else if !directURL.isEmpty {
                hadRegularVideo = true
            }
        }

        return (items, hadRegularVideo)
    }

    // MARK: - Engine 2: VxTwitter

    private func fetchVxTwitter(tweetID: String, sourceURL: String) async throws -> SingleEngineOutcome {
        guard let url = URL(string: "https://api.vxtwitter.com/Twitter/status/\(tweetID)") else {
            return SingleEngineOutcome(record: nil, hadVideoOnly: false)
        }
        let json = try await fetchJSON(url: url)

        let mainRes = extractVxMedia(from: json, tweetID: tweetID, isQuote: false)
        var items = mainRes.items
        var hadVideo = mainRes.hadRegularVideo

        if let qrt = json["qrt"] as? [String: Any] {
            let qRes = extractVxMedia(from: qrt, tweetID: "\(tweetID)_q", isQuote: true)
            items.append(contentsOf: qRes.items)
            if qRes.hadRegularVideo { hadVideo = true }
        }

        items = deduplicateMedia(items)
        if !items.isEmpty {
            let record = ExtractedTweetRecord(
                id: "\(tweetID)_\(UUID().uuidString)",
                tweetID: tweetID,
                sourceURL: sourceURL,
                authorName: (json["user_name"] as? String) ?? "X 用户",
                authorHandle: (json["user_screen_name"] as? String).map { "@\($0)" } ?? "@unknown",
                authorAvatarURL: json["user_profile_image_url"] as? String,
                text: cleanTweetText(json["text"] as? String ?? ""),
                createdAtText: json["date"] as? String,
                engineUsed: "VxTwitter",
                items: items,
                extractedAt: Date(),
                isFavorite: false
            )
            return SingleEngineOutcome(record: record, hadVideoOnly: false)
        }

        return SingleEngineOutcome(record: nil, hadVideoOnly: hadVideo)
    }

    private func extractVxMedia(
        from tweet: [String: Any],
        tweetID: String,
        isQuote: Bool
    ) -> (items: [ExtractedMediaItem], hadRegularVideo: Bool) {
        guard let list = tweet["media_extended"] as? [[String: Any]] else { return ([], false) }
        var items: [ExtractedMediaItem] = []
        var hadRegularVideo = false

        for (idx, m) in list.enumerated() {
            guard let url = m["url"] as? String, !url.isEmpty else { continue }
            let t = (m["type"] as? String ?? "").lowercased()
            let size = m["size"] as? [String: Any]
            let w = parseInt(size?["width"])
            let h = parseInt(size?["height"])
            let thumb = (m["thumbnail_url"] as? String) ?? url
            let alt = nonEmpty(m["altText"] as? String)

            if t == "image" || t == "photo" {
                let fmt = detectImageFormat(from: url)
                items.append(ExtractedMediaItem(
                    id: "\(tweetID)_vx_p_\(idx)",
                    kind: .photo,
                    rawURL: url,
                    previewURL: ExtractedMediaItem.buildTwitterPhotoURL(rawURL: url, originalFormat: fmt, quality: .large, format: .original),
                    width: w,
                    height: h,
                    originalFormat: fmt,
                    altText: alt,
                    isFromQuote: isQuote,
                    fileSizeBytes: nil
                ))
            } else if t == "gif" || t == "animated_gif" || url.lowercased().contains("/tweet_video/") {
                items.append(ExtractedMediaItem(
                    id: "\(tweetID)_vx_g_\(idx)",
                    kind: .gif,
                    rawURL: url,
                    previewURL: thumb,
                    width: w,
                    height: h,
                    originalFormat: "mp4",
                    altText: alt,
                    isFromQuote: isQuote,
                    fileSizeBytes: nil
                ))
            } else if t == "video" {
                hadRegularVideo = true
            }
        }

        return (items, hadRegularVideo)
    }

    // MARK: - Engine 3: Twitter Syndication

    private func fetchSyndication(tweetID: String, sourceURL: String) async throws -> SingleEngineOutcome {
        let token = syndicationToken(for: tweetID)
        guard let url = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(tweetID)&token=\(token)&lang=en") else {
            return SingleEngineOutcome(record: nil, hadVideoOnly: false)
        }
        let json = try await fetchJSON(url: url)

        let mainRes = extractSyndicationMedia(from: json, tweetID: tweetID, isQuote: false)
        var items = mainRes.items
        var hadVideo = mainRes.hadRegularVideo

        if let quoted = json["quoted_tweet"] as? [String: Any] {
            let qRes = extractSyndicationMedia(from: quoted, tweetID: "\(tweetID)_q", isQuote: true)
            items.append(contentsOf: qRes.items)
            if qRes.hadRegularVideo { hadVideo = true }
        }

        items = deduplicateMedia(items)
        if !items.isEmpty {
            let user = json["user"] as? [String: Any]
            let record = ExtractedTweetRecord(
                id: "\(tweetID)_\(UUID().uuidString)",
                tweetID: tweetID,
                sourceURL: sourceURL,
                authorName: (user?["name"] as? String) ?? "X 用户",
                authorHandle: (user?["screen_name"] as? String).map { "@\($0)" } ?? "@unknown",
                authorAvatarURL: user?["profile_image_url_https"] as? String,
                text: cleanTweetText(json["text"] as? String ?? ""),
                createdAtText: json["created_at"] as? String,
                engineUsed: "X Syndication",
                items: items,
                extractedAt: Date(),
                isFavorite: false
            )
            return SingleEngineOutcome(record: record, hadVideoOnly: false)
        }

        return SingleEngineOutcome(record: nil, hadVideoOnly: hadVideo)
    }

    private func extractSyndicationMedia(
        from tweet: [String: Any],
        tweetID: String,
        isQuote: Bool
    ) -> (items: [ExtractedMediaItem], hadRegularVideo: Bool) {
        var items: [ExtractedMediaItem] = []
        var hadRegularVideo = false

        if let details = tweet["mediaDetails"] as? [[String: Any]] {
            for (idx, m) in details.enumerated() {
                let t = (m["type"] as? String ?? "").lowercased()
                let origInfo = m["original_info"] as? [String: Any]
                let w = parseInt(origInfo?["width"])
                let h = parseInt(origInfo?["height"])
                let alt = nonEmpty(m["ext_alt_text"] as? String)

                if t == "photo", let url = m["media_url_https"] as? String, !url.isEmpty {
                    let fmt = detectImageFormat(from: url)
                    items.append(ExtractedMediaItem(
                        id: "\(tweetID)_syn_p_\(idx)",
                        kind: .photo,
                        rawURL: url,
                        previewURL: ExtractedMediaItem.buildTwitterPhotoURL(rawURL: url, originalFormat: fmt, quality: .large, format: .original),
                        width: w,
                        height: h,
                        originalFormat: fmt,
                        altText: alt,
                        isFromQuote: isQuote,
                        fileSizeBytes: nil
                    ))
                } else if t == "animated_gif" {
                    let videoInfo = m["video_info"] as? [String: Any]
                    if let mp4 = bestMP4URL(fromVariants: videoInfo?["variants"] as? [[String: Any]] ?? []) {
                        let thumb = (m["media_url_https"] as? String) ?? ""
                        items.append(ExtractedMediaItem(
                            id: "\(tweetID)_syn_g_\(idx)",
                            kind: .gif,
                            rawURL: mp4,
                            previewURL: thumb,
                            width: w,
                            height: h,
                            originalFormat: "mp4",
                            altText: alt,
                            isFromQuote: isQuote,
                            fileSizeBytes: nil
                        ))
                    }
                } else if t == "video" {
                    hadRegularVideo = true
                }
            }
        }

        if items.isEmpty, let photos = tweet["photos"] as? [[String: Any]] {
            for (idx, p) in photos.enumerated() {
                guard let url = p["url"] as? String, !url.isEmpty else { continue }
                let fmt = detectImageFormat(from: url)
                items.append(ExtractedMediaItem(
                    id: "\(tweetID)_syn_ph_\(idx)",
                    kind: .photo,
                    rawURL: url,
                    previewURL: ExtractedMediaItem.buildTwitterPhotoURL(rawURL: url, originalFormat: fmt, quality: .large, format: .original),
                    width: parseInt(p["width"]),
                    height: parseInt(p["height"]),
                    originalFormat: fmt,
                    altText: nil,
                    isFromQuote: isQuote,
                    fileSizeBytes: nil
                ))
            }
        }

        return (items, hadRegularVideo)
    }

    // MARK: - Concurrent File Size Prober

    func probeFileSizes(
        for record: ExtractedTweetRecord,
        quality: ImageQualityPreset,
        format: ImageFormatPreference
    ) async -> ExtractedTweetRecord {
        var updated = record
        var items = updated.items
        await withTaskGroup(of: (Int, Int64?).self) { group in
            for (idx, item) in items.enumerated() {
                let targetStr = item.resolvedDownloadURL(quality: quality, format: format)
                guard let url = URL(string: targetStr) else { continue }
                group.addTask { [session] in
                    var req = URLRequest(url: url, timeoutInterval: 4.5)
                    req.httpMethod = "HEAD"
                    if let (_, resp) = try? await session.data(for: req),
                       let http = resp as? HTTPURLResponse,
                       (200...299).contains(http.statusCode),
                       http.expectedContentLength > 0 {
                        return (idx, http.expectedContentLength)
                    }
                    return (idx, nil)
                }
            }
            for await (idx, bytes) in group {
                if let bytes = bytes, idx < items.count {
                    items[idx].fileSizeBytes = bytes
                }
            }
        }
        updated.items = items
        return updated
    }

    // MARK: - URL & Helper Utilities

    private func extractURLs(from raw: String) -> [URL] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var results: [URL] = []
        var seen = Set<String>()

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in detector.matches(in: trimmed, options: [], range: range) {
                if let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    let clean = stripTrailing(url.absoluteString)
                    if let valid = URL(string: clean), seen.insert(valid.absoluteString).inserted {
                        results.append(valid)
                    }
                }
            }
        }

        if results.isEmpty {
            let candidate = stripTrailing(trimmed)
            if !candidate.contains(" "), candidate.contains(".") {
                if let valid = URL(string: "https://\(candidate)") {
                    results.append(valid)
                }
            }
        }
        return results
    }

    private func stripTrailing(_ s: String) -> String {
        var str = s
        let chars = CharacterSet(charactersIn: ".,;:!?)]}>\"'，。；！？）】》")
        while let last = str.unicodeScalars.last, chars.contains(last) {
            str.removeLast()
        }
        return str
    }

    private func resolveShortURLIfNeeded(_ url: URL) async -> URL {
        let host = (url.host ?? "").lowercased()
        guard host == "t.co" || host == "bit.ly" || host == "tinyurl.com" else { return url }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let (_, resp) = try? await session.data(for: req), let finalURL = resp.url {
            return finalURL
        }
        return url
    }

    private func extractTweetID(from url: URL) -> String? {
        let str = url.absoluteString
        let pattern = #"(?:status|statuses)/(\d{10,22})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let range = NSRange(str.startIndex..<str.endIndex, in: str)
        if let match = regex.firstMatch(in: str, options: [], range: range),
           match.numberOfRanges >= 2,
           let r = Range(match.range(at: 1), in: str) {
            return String(str[r])
        }
        return nil
    }

    private func fetchJSON(url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 16)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw TweetExtractError.networkError("HTTP \(http.statusCode)")
            }
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw TweetExtractError.networkError("返回格式异常")
            }
            return dict
        } catch let e as TweetExtractError {
            throw e
        } catch {
            throw TweetExtractError.networkError(error.localizedDescription)
        }
    }

    private func bestMP4URL(from vid: [String: Any]) -> String? {
        if let variants = vid["variants"] as? [[String: Any]], let best = bestMP4URL(fromVariants: variants) {
            return best
        }
        if let url = vid["url"] as? String, !url.isEmpty {
            return url
        }
        return nil
    }

    private func bestMP4URL(fromVariants variants: [[String: Any]]) -> String? {
        let mp4s = variants.compactMap { v -> (url: String, bitrate: Int)? in
            guard let u = v["url"] as? String else { return nil }
            let ct = (v["content_type"] as? String ?? "").lowercased()
            guard ct.contains("mp4") || u.lowercased().contains(".mp4") else { return nil }
            return (u, parseInt(v["bitrate"]) ?? 0)
        }
        return mp4s.sorted { $0.bitrate > $1.bitrate }.first?.url
    }

    private func detectImageFormat(from urlString: String) -> String {
        if let comps = URLComponents(string: urlString),
           let f = comps.queryItems?.first(where: { $0.name == "format" })?.value?.lowercased(),
           ["jpg", "jpeg", "png", "webp"].contains(f) {
            return f == "jpeg" ? "jpg" : f
        }
        let lower = urlString.lowercased()
        if lower.contains(".png") { return "png" }
        if lower.contains(".webp") { return "webp" }
        return "jpg"
    }

    private func deduplicateMedia(_ items: [ExtractedMediaItem]) -> [ExtractedMediaItem] {
        var seen = Set<String>()
        return items.filter { item in
            let canonical: String
            if item.kind == .photo {
                canonical = ExtractedMediaItem.buildTwitterPhotoURL(
                    rawURL: item.rawURL,
                    originalFormat: item.originalFormat,
                    quality: .orig,
                    format: .original
                )
            } else {
                canonical = item.rawURL
            }
            return seen.insert(canonical).inserted
        }
    }

    private func cleanTweetText(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\s*https://t\.co/[A-Za-z0-9]+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private func parseInt(_ any: Any?) -> Int? {
        if let v = any as? Int { return v }
        if let v = any as? NSNumber { return v.intValue }
        if let v = any as? String { return Int(v) }
        return nil
    }

    private func syndicationToken(for tweetID: String) -> String {
        guard let numericID = Double(tweetID) else { return "4a9" }
        let value = (numericID / 1e15) * Double.pi
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        guard value.isFinite, value > 0 else { return "1" }

        var intPart = Int64(floor(value))
        var fracPart = value - floor(value)
        var intStr = ""
        if intPart == 0 {
            intStr = "0"
        } else {
            while intPart > 0 {
                intStr.insert(alphabet[Int(intPart % 36)], at: intStr.startIndex)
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
        return (intStr + fracStr).replacingOccurrences(of: "0", with: "")
    }
}
