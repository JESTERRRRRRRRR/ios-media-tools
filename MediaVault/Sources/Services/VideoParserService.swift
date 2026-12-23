import Foundation

enum ParserError: LocalizedError {
    case invalidURL
    case unsupportedPrivateTelegram
    case telegramMediaTooBig
    case noVideoFound(String)
    case networkFailure(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "未识别到有效的视频链接，请检查后重试。"
        case .unsupportedPrivateTelegram:
            return "该链接指向 Telegram 私有频道或私密群组（t.me/c/...），公开接口无权访问，请使用公开频道帖子链接或先转发到公开频道。"
        case .telegramMediaTooBig:
            return "该 Telegram 视频体积超过了官方网页预览上限（20MB），Telegram 网页端不会下发直链。请在客户端内查看，或在设置中接入自定义扩展引擎。"
        case .noVideoFound(let reason):
            return reason
        case .networkFailure(let detail):
            return "网络请求失败：\(detail)"
        }
    }
}

final class VideoParserService {
    static let shared = VideoParserService()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 30
        config.httpAdditionalHeaders = [
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"
        ]
        self.session = URLSession(configuration: config)
    }

    // MARK: - Main Entry

    func parse(
        rawInput: String,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        let extracted = LinkExtractor.extractURLs(from: rawInput)
        guard let initialURL = extracted.first else {
            throw ParserError.invalidURL
        }

        onStatus("正在识别链接来源…")
        let resolvedURL = await LinkExtractor.resolveRedirects(for: initialURL)
        let platform = LinkExtractor.detectPlatform(for: resolvedURL)

        let settings = await MainActor.run { AppSettingsStore.shared }
        let cobaltURL = await MainActor.run { settings.customCobaltURL.trimmingCharacters(in: .whitespacesAndNewlines) }
        let desktopURL = await MainActor.run { settings.customDesktopServerURL.trimmingCharacters(in: .whitespacesAndNewlines) }
        let webViewFallback = await MainActor.run { settings.enableWebViewFallback }

        var primaryError: Error?

        do {
            switch platform {
            case .x:
                return try await parseX(url: resolvedURL, onStatus: onStatus)
            case .telegram:
                return try await parseTelegram(url: resolvedURL, enableWebViewFallback: webViewFallback, onStatus: onStatus)
            case .bilibili:
                return try await parseBilibili(url: resolvedURL, onStatus: onStatus)
            case .tiktok:
                return try await parseTikTok(url: resolvedURL, onStatus: onStatus)
            case .reddit:
                return try await parseReddit(url: resolvedURL, onStatus: onStatus)
            case .direct:
                return parseDirectVideo(url: resolvedURL)
            case .web, .custom:
                return try await parseGenericWeb(url: resolvedURL, enableWebViewFallback: webViewFallback, onStatus: onStatus)
            }
        } catch {
            primaryError = error
        }

        // Optional fallback to user-configured Cobalt API
        if !cobaltURL.isEmpty {
            onStatus("正在尝试自定义 Cobalt 扩展引擎…")
            if let cobaltResult = try? await parseWithCobalt(targetURL: resolvedURL, endpoint: cobaltURL) {
                return cobaltResult
            }
        }

        // Optional fallback to user's desktop MediaVault server
        if !desktopURL.isEmpty {
            onStatus("正在联动电脑端 MediaVault 引擎…")
            if let desktopResult = try? await parseWithDesktopServer(targetURL: resolvedURL, baseEndpoint: desktopURL) {
                return desktopResult
            }
        }

        throw primaryError ?? ParserError.noVideoFound("未能从该链接解析出可下载的视频资源。")
    }

    // MARK: - X / Twitter Multi-Engine Parser

    private func parseX(
        url: URL,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        guard let tweetID = LinkExtractor.extractTweetID(from: url) else {
            throw ParserError.noVideoFound("未能从该 X 链接中识别出推文 ID，请确认复制的是具体推文链接。")
        }

        var lastError: Error?

        // Engine 1: FxTwitter API
        onStatus("正在通过 FxTwitter 引擎解析 X 视频…")
        do {
            let videos = try await fetchFromFxTwitter(tweetID: tweetID, sourceURL: url.absoluteString)
            if !videos.isEmpty {
                return ParseResultBundle(
                    originalInput: url.absoluteString,
                    platform: .x,
                    engineUsed: "FxTwitter",
                    videos: videos,
                    note: nil
                )
            }
        } catch {
            lastError = error
        }

        // Engine 2: VxTwitter API
        onStatus("切换至 VxTwitter 备用引擎…")
        do {
            let videos = try await fetchFromVxTwitter(tweetID: tweetID, sourceURL: url.absoluteString)
            if !videos.isEmpty {
                return ParseResultBundle(
                    originalInput: url.absoluteString,
                    platform: .x,
                    engineUsed: "VxTwitter",
                    videos: videos,
                    note: nil
                )
            }
        } catch {
            lastError = error
        }

        // Engine 3: Twitter Official Syndication API
        onStatus("切换至 X 官方 Syndication 引擎…")
        do {
            let videos = try await fetchFromTwitterSyndication(tweetID: tweetID, sourceURL: url.absoluteString)
            if !videos.isEmpty {
                return ParseResultBundle(
                    originalInput: url.absoluteString,
                    platform: .x,
                    engineUsed: "X Syndication",
                    videos: videos,
                    note: nil
                )
            }
        } catch {
            lastError = error
        }

        if let err = lastError as? ParserError {
            throw err
        }
        throw ParserError.noVideoFound("这条 X 推文里似乎没有视频或 GIF（如果是纯图推文，可以使用 XSnap 提取原图；若为敏感/锁推内容，请在设置中配置扩展引擎或检查网络代理）。")
    }

    private func fetchFromFxTwitter(tweetID: String, sourceURL: String) async throws -> [ParsedVideoItem] {
        let endpoints = [
            "https://api.fxtwitter.com/status/\(tweetID)",
            "https://api.fxtwitter.com/2/status/\(tweetID)"
        ]

        for endpoint in endpoints {
            guard let reqURL = URL(string: endpoint) else { continue }
            guard let json = try? await fetchJSONDictionary(url: reqURL) else { continue }
            let tweetObj = (json["tweet"] as? [String: Any]) ?? (json["status"] as? [String: Any])
            guard let tweet = tweetObj else { continue }

            var items = extractFxVideos(from: tweet, sourceURL: sourceURL, isQuote: false)
            if let quote = tweet["quote"] as? [String: Any] {
                items.append(contentsOf: extractFxVideos(from: quote, sourceURL: sourceURL, isQuote: true))
            }
            if !items.isEmpty {
                return items
            }
        }
        return []
    }

    private func extractFxVideos(from tweet: [String: Any], sourceURL: String, isQuote: Bool) -> [ParsedVideoItem] {
        let text = cleanTweetText(tweet["text"] as? String ?? "")
        let authorObj = tweet["author"] as? [String: Any]
        let authorName = (authorObj?["name"] as? String) ?? "X 用户"
        let handle = authorObj?["screen_name"] as? String
        let tweetID = (tweet["id"] as? String) ?? UUID().uuidString

        guard let media = tweet["media"] as? [String: Any] else { return [] }

        var rawVideos: [[String: Any]] = []
        if let vids = media["videos"] as? [[String: Any]] {
            rawVideos.append(contentsOf: vids)
        } else if let allMedia = media["all"] as? [[String: Any]] {
            rawVideos.append(contentsOf: allMedia.filter { item in
                let t = (item["type"] as? String ?? "").lowercased()
                return t == "video" || t == "gif" || t == "animated_gif"
            })
        }

        var results: [ParsedVideoItem] = []
        for (idx, vid) in rawVideos.enumerated() {
            let mediaType = (vid["type"] as? String ?? "video").lowercased()
            let isGIF = mediaType == "gif" || mediaType == "animated_gif"
            let thumb = (vid["thumbnail_url"] as? String) ?? (vid["preview_image_url"] as? String)
            let duration = parseDouble(vid["duration"]) ?? parseDouble(vid["duration_millis"]).map { $0 / 1000.0 }
            let sizeObj = vid["size"] as? [String: Any]
            let fallbackW = parseInt(vid["width"]) ?? parseInt(sizeObj?["width"])
            let fallbackH = parseInt(vid["height"]) ?? parseInt(sizeObj?["height"])

            var variants: [VideoQualityVariant] = []

            if let rawVariants = vid["variants"] as? [[String: Any]] {
                for v in rawVariants {
                    guard let vURL = v["url"] as? String, !vURL.isEmpty else { continue }
                    let contentType = (v["content_type"] as? String ?? "").lowercased()
                    if contentType.contains("mpegurl") || vURL.contains(".m3u8") {
                        continue // Prefer direct MP4 variants for smooth iOS saving
                    }
                    let bitrate = parseInt(v["bitrate"])
                    let dims = extractDimensionsFromURL(vURL)
                    let w = dims?.width ?? fallbackW
                    let h = dims?.height ?? fallbackH
                    let label = qualityTitle(height: h, bitrate: bitrate, isGIF: isGIF)
                    let bitrateDesc = bitrate.map { $0 > 0 ? "\(Int($0 / 1000)) kbps" : "MP4 直链" } ?? "MP4 直链"

                    variants.append(VideoQualityVariant(
                        id: "\(tweetID)_fx_\(idx)_\(variants.count)",
                        label: label,
                        detail: bitrateDesc,
                        url: vURL,
                        width: w,
                        height: h,
                        bitrate: bitrate,
                        fileExtension: "mp4",
                        isAudioOnly: false,
                        isGIF: isGIF,
                        estimatedBytes: estimateBytes(bitrate: bitrate, duration: duration),
                        headers: [:]
                    ))
                }
            }

            if variants.isEmpty, let directURL = vid["url"] as? String, !directURL.isEmpty {
                let dims = extractDimensionsFromURL(directURL)
                let w = dims?.width ?? fallbackW
                let h = dims?.height ?? fallbackH
                variants.append(VideoQualityVariant(
                    id: "\(tweetID)_fx_\(idx)_direct",
                    label: isGIF ? "GIF 动图 (MP4)" : qualityTitle(height: h, bitrate: nil, isGIF: false),
                    detail: "最佳直链",
                    url: directURL,
                    width: w,
                    height: h,
                    bitrate: nil,
                    fileExtension: "mp4",
                    isAudioOnly: false,
                    isGIF: isGIF,
                    estimatedBytes: nil,
                    headers: [:]
                ))
            }

            variants = deduplicateAndSortVariants(variants)
            if !variants.isEmpty {
                let title = text.isEmpty ? "\(authorName) 的 X 视频" : text
                results.append(ParsedVideoItem(
                    id: "\(tweetID)_fx_\(isQuote ? "q" : "m")_\(idx)",
                    title: rawVideos.count > 1 ? "\(title) (视频 \(idx + 1))" : title,
                    author: authorName,
                    authorHandle: handle.map { "@\($0)" },
                    platform: .x,
                    sourceURL: sourceURL,
                    thumbnailURL: thumb,
                    durationSeconds: duration,
                    isFromQuote: isQuote,
                    engineName: "FxTwitter",
                    variants: variants
                ))
            }
        }

        return results
    }

    private func fetchFromVxTwitter(tweetID: String, sourceURL: String) async throws -> [ParsedVideoItem] {
        guard let reqURL = URL(string: "https://api.vxtwitter.com/Twitter/status/\(tweetID)") else { return [] }
        let json = try await fetchJSONDictionary(url: reqURL)

        var items = extractVxVideos(from: json, sourceURL: sourceURL, isQuote: false)
        if let qrt = json["qrt"] as? [String: Any] {
            items.append(contentsOf: extractVxVideos(from: qrt, sourceURL: sourceURL, isQuote: true))
        }
        return items
    }

    private func extractVxVideos(from tweet: [String: Any], sourceURL: String, isQuote: Bool) -> [ParsedVideoItem] {
        let text = cleanTweetText(tweet["text"] as? String ?? "")
        let authorName = (tweet["user_name"] as? String) ?? "X 用户"
        let handle = tweet["user_screen_name"] as? String
        let tweetID = (tweet["tweetID"] as? String) ?? UUID().uuidString

        guard let mediaList = tweet["media_extended"] as? [[String: Any]] else { return [] }

        let videoEntries = mediaList.filter { item in
            let t = (item["type"] as? String ?? "").lowercased()
            return t == "video" || t == "gif" || t == "animated_gif"
        }

        var results: [ParsedVideoItem] = []
        for (idx, item) in videoEntries.enumerated() {
            guard let mediaURL = item["url"] as? String, !mediaURL.isEmpty else { continue }
            let t = (item["type"] as? String ?? "video").lowercased()
            let isGIF = t == "gif" || t == "animated_gif"
            let thumb = item["thumbnail_url"] as? String
            let duration = parseDouble(item["duration_millis"]).map { $0 / 1000.0 } ?? parseDouble(item["duration"])
            let sizeObj = item["size"] as? [String: Any]
            let dims = extractDimensionsFromURL(mediaURL)
            let w = parseInt(sizeObj?["width"]) ?? dims?.width
            let h = parseInt(sizeObj?["height"]) ?? dims?.height

            let variant = VideoQualityVariant(
                id: "\(tweetID)_vx_\(idx)",
                label: isGIF ? "GIF 动图 (MP4)" : qualityTitle(height: h, bitrate: nil, isGIF: false),
                detail: "VxTwitter 原画直链",
                url: mediaURL,
                width: w,
                height: h,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: isGIF,
                estimatedBytes: nil,
                headers: [:]
            )

            let title = text.isEmpty ? "\(authorName) 的 X 视频" : text
            results.append(ParsedVideoItem(
                id: "\(tweetID)_vx_\(isQuote ? "q" : "m")_\(idx)",
                title: videoEntries.count > 1 ? "\(title) (视频 \(idx + 1))" : title,
                author: authorName,
                authorHandle: handle.map { "@\($0)" },
                platform: .x,
                sourceURL: sourceURL,
                thumbnailURL: thumb,
                durationSeconds: duration,
                isFromQuote: isQuote,
                engineName: "VxTwitter",
                variants: [variant]
            ))
        }

        return results
    }

    private func fetchFromTwitterSyndication(tweetID: String, sourceURL: String) async throws -> [ParsedVideoItem] {
        let token = LinkExtractor.syndicationToken(for: tweetID)
        guard let reqURL = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(tweetID)&token=\(token)&lang=en") else {
            return []
        }
        let json = try await fetchJSONDictionary(url: reqURL)

        var items = extractSyndicationVideos(from: json, sourceURL: sourceURL, isQuote: false)
        if let quoted = json["quoted_tweet"] as? [String: Any] {
            items.append(contentsOf: extractSyndicationVideos(from: quoted, sourceURL: sourceURL, isQuote: true))
        }
        return items
    }

    private func extractSyndicationVideos(from tweet: [String: Any], sourceURL: String, isQuote: Bool) -> [ParsedVideoItem] {
        let text = cleanTweetText(tweet["text"] as? String ?? "")
        let userObj = tweet["user"] as? [String: Any]
        let authorName = (userObj?["name"] as? String) ?? "X 用户"
        let handle = userObj?["screen_name"] as? String
        let tweetID = (tweet["id_str"] as? String) ?? UUID().uuidString

        var results: [ParsedVideoItem] = []

        if let mediaDetails = tweet["mediaDetails"] as? [[String: Any]] {
            let vidEntries = mediaDetails.filter { m in
                let t = (m["type"] as? String ?? "").lowercased()
                return t == "video" || t == "animated_gif"
            }

            for (idx, m) in vidEntries.enumerated() {
                let t = (m["type"] as? String ?? "video").lowercased()
                let isGIF = t == "animated_gif"
                let thumb = m["media_url_https"] as? String
                let videoInfo = m["video_info"] as? [String: Any]
                let duration = parseDouble(videoInfo?["duration_millis"]).map { $0 / 1000.0 }
                let rawVariants = videoInfo?["variants"] as? [[String: Any]] ?? []

                var variants: [VideoQualityVariant] = []
                for v in rawVariants {
                    guard let vURL = v["url"] as? String else { continue }
                    let ct = (v["content_type"] as? String ?? "").lowercased()
                    if !ct.contains("mp4") && !vURL.contains(".mp4") { continue }
                    let bitrate = parseInt(v["bitrate"])
                    let dims = extractDimensionsFromURL(vURL)
                    variants.append(VideoQualityVariant(
                        id: "\(tweetID)_syn_\(idx)_\(variants.count)",
                        label: qualityTitle(height: dims?.height, bitrate: bitrate, isGIF: isGIF),
                        detail: bitrate.map { "\($0 / 1000) kbps" } ?? "MP4 直链",
                        url: vURL,
                        width: dims?.width,
                        height: dims?.height,
                        bitrate: bitrate,
                        fileExtension: "mp4",
                        isAudioOnly: false,
                        isGIF: isGIF,
                        estimatedBytes: estimateBytes(bitrate: bitrate, duration: duration),
                        headers: [:]
                    ))
                }

                variants = deduplicateAndSortVariants(variants)
                if !variants.isEmpty {
                    let title = text.isEmpty ? "\(authorName) 的 X 视频" : text
                    results.append(ParsedVideoItem(
                        id: "\(tweetID)_syn_\(isQuote ? "q" : "m")_\(idx)",
                        title: vidEntries.count > 1 ? "\(title) (视频 \(idx + 1))" : title,
                        author: authorName,
                        authorHandle: handle.map { "@\($0)" },
                        platform: .x,
                        sourceURL: sourceURL,
                        thumbnailURL: thumb,
                        durationSeconds: duration,
                        isFromQuote: isQuote,
                        engineName: "X Syndication",
                        variants: variants
                    ))
                }
            }
        }

        // Secondary fallback structure in syndication payload ("video" top-level object)
        if results.isEmpty, let vidObj = tweet["video"] as? [String: Any] {
            let thumb = vidObj["poster"] as? String
            let duration = parseDouble(vidObj["durationMs"]).map { $0 / 1000.0 }
            let rawVariants = vidObj["variants"] as? [[String: Any]] ?? []
            var variants: [VideoQualityVariant] = []

            for v in rawVariants {
                guard let src = v["src"] as? String else { continue }
                let ct = (v["type"] as? String ?? "").lowercased()
                if !ct.contains("mp4") && !src.contains(".mp4") { continue }
                let dims = extractDimensionsFromURL(src)
                variants.append(VideoQualityVariant(
                    id: "\(tweetID)_synv_\(variants.count)",
                    label: qualityTitle(height: dims?.height, bitrate: nil, isGIF: false),
                    detail: "MP4 直链",
                    url: src,
                    width: dims?.width,
                    height: dims?.height,
                    bitrate: nil,
                    fileExtension: "mp4",
                    isAudioOnly: false,
                    isGIF: false,
                    estimatedBytes: nil,
                    headers: [:]
                ))
            }

            variants = deduplicateAndSortVariants(variants)
            if !variants.isEmpty {
                let title = text.isEmpty ? "\(authorName) 的 X 视频" : text
                results.append(ParsedVideoItem(
                    id: "\(tweetID)_synv_0",
                    title: title,
                    author: authorName,
                    authorHandle: handle.map { "@\($0)" },
                    platform: .x,
                    sourceURL: sourceURL,
                    thumbnailURL: thumb,
                    durationSeconds: duration,
                    isFromQuote: isQuote,
                    engineName: "X Syndication",
                    variants: variants
                ))
            }
        }

        return results
    }

    // MARK: - Telegram Parser (Embed HTML + Preview Page + Headless WKWebView Fallback)

    private func parseTelegram(
        url: URL,
        enableWebViewFallback: Bool,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        guard let ref = LinkExtractor.extractTelegramPost(from: url) else {
            throw ParserError.noVideoFound("请粘贴具体的 Telegram 帖子链接（如 https://t.me/频道名/1234）。")
        }
        if ref.isPrivateChannel {
            throw ParserError.unsupportedPrivateTelegram
        }

        let headers = [
            "User-Agent": LinkExtractor.browserUserAgent,
            "Referer": "https://t.me/"
        ]

        onStatus("正在解析 Telegram 公开频道嵌入页…")
        let embedURLString = "https://t.me/\(ref.channel)/\(ref.postID)?embed=1&mode=tme"
        let channelPreviewURLString = "https://t.me/s/\(ref.channel)/\(ref.postID)"

        var collectedVideos: [String] = []
        var title = "@\(ref.channel) #\(ref.postID)"
        var author = "@\(ref.channel)"
        var thumbnail: String?
        var durationSeconds: Double?
        var hitTooBigNotice = false

        if let embedURL = URL(string: embedURLString),
           let html = try? await fetchHTML(url: embedURL, headers: headers) {
            if html.localizedCaseInsensitiveContains("MEDIA IS TOO BIG") ||
                html.localizedCaseInsensitiveContains("tgme_widget_message_media_not_supported") {
                hitTooBigNotice = true
            }

            if let parsedAuthor = firstRegexMatch(in: html, pattern: #"class="tgme_widget_message_author[^"]*"[\s\S]*?<span[^>]*>([^<]+)</span>"#) {
                author = decodeHTMLEntities(parsedAuthor).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let parsedText = firstRegexMatch(in: html, pattern: #"class="tgme_widget_message_text[^"]*"[^>]*>([\s\S]*?)</div>"#) {
                let cleaned = stripHTMLTags(parsedText).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    title = String(cleaned.prefix(90))
                }
            }
            if let durText = firstRegexMatch(in: html, pattern: #"class="message_video_duration[^"]*"[^>]*>([^<]+)<"#) {
                durationSeconds = parseDurationClock(durText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if let thumbMatch = firstRegexMatch(in: html, pattern: #"tgme_widget_message_video_thumb[^>]*style="[^"]*background-image:url\('([^']+)'\)"#) {
                thumbnail = decodeHTMLEntities(thumbMatch)
            }

            collectedVideos.append(contentsOf: extractTelegramVideoURLs(from: html))
        }

        // Secondary static attempt: t.me/s/<channel>/<postID>
        if collectedVideos.isEmpty,
           let previewURL = URL(string: channelPreviewURLString),
           let html = try? await fetchHTML(url: previewURL, headers: headers) {
            // Focus on the matching data-post block if present
            let targetBlock = extractTelegramPostBlock(html: html, channel: ref.channel, postID: ref.postID) ?? html
            if targetBlock.localizedCaseInsensitiveContains("MEDIA IS TOO BIG") {
                hitTooBigNotice = true
            }
            if thumbnail == nil,
               let thumbMatch = firstRegexMatch(in: targetBlock, pattern: #"tgme_widget_message_video_thumb[^>]*style="[^"]*background-image:url\('([^']+)'\)"#) {
                thumbnail = decodeHTMLEntities(thumbMatch)
            }
            collectedVideos.append(contentsOf: extractTelegramVideoURLs(from: targetBlock))
        }

        // Tertiary fallback: Headless WKWebView DOM sniffer
        if collectedVideos.isEmpty && enableWebViewFallback && !hitTooBigNotice,
           let embedURL = URL(string: embedURLString) {
            onStatus("正在启用内置网页引擎嗅探 Telegram 媒体流…")
            let sniffed = await MainActor.run { WebMediaSniffer() }
            let result = await sniffed.sniff(url: embedURL, timeoutSeconds: 9.0)
            if !result.videoURLs.isEmpty {
                collectedVideos.append(contentsOf: result.videoURLs)
            }
            if thumbnail == nil {
                thumbnail = result.thumbnailURL
            }
        }

        let uniqueURLs = deduplicateStrings(collectedVideos)

        if uniqueURLs.isEmpty {
            if hitTooBigNotice {
                throw ParserError.telegramMediaTooBig
            }
            throw ParserError.noVideoFound("未在该 Telegram 帖子中找到可直出的视频（请确认这是公开频道/群组帖子，且包含视频或 GIF）。")
        }

        var parsedItems: [ParsedVideoItem] = []
        for (idx, vURL) in uniqueURLs.enumerated() {
            let isGIF = vURL.lowercased().contains(".gif")
            let variant = VideoQualityVariant(
                id: "tg_\(ref.postID)_\(idx)",
                label: isGIF ? "Telegram 动图" : "原画直链 (MP4)",
                detail: "Telegram CDN",
                url: vURL,
                width: nil,
                height: nil,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: isGIF,
                estimatedBytes: nil,
                headers: headers
            )
            parsedItems.append(ParsedVideoItem(
                id: "tg_\(ref.channel)_\(ref.postID)_\(idx)",
                title: uniqueURLs.count > 1 ? "\(title) (视频 \(idx + 1))" : title,
                author: author,
                authorHandle: "@\(ref.channel)",
                platform: .telegram,
                sourceURL: url.absoluteString,
                thumbnailURL: thumbnail,
                durationSeconds: durationSeconds,
                isFromQuote: false,
                engineName: "Telegram Embed",
                variants: [variant]
            ))
        }

        return ParseResultBundle(
            originalInput: url.absoluteString,
            platform: .telegram,
            engineUsed: "Telegram 直连解析",
            videos: parsedItems,
            note: hitTooBigNotice ? "部分超大视频超过 20MB 网页预览上限未列出" : nil
        )
    }

    private func extractTelegramVideoURLs(from html: String) -> [String] {
        var urls: [String] = []
        let patterns = [
            #"<video[^>]+src="([^"]+)""#,
            #"<source[^>]+src="([^"]+)""#,
            #"data-video="([^"]+)""#,
            #"https?://cdn[0-9]*\.cdn-telegram\.org/file/[^\s"'<>\\]+"#
        ]
        for pattern in patterns {
            let matches = allRegexMatches(in: html, pattern: pattern)
            for m in matches {
                let decoded = decodeHTMLEntities(m)
                if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") {
                    urls.append(decoded)
                }
            }
        }
        return urls
    }

    private func extractTelegramPostBlock(html: String, channel: String, postID: String) -> String? {
        let marker = "data-post=\"\(channel)/\(postID)\""
        guard let startRange = html.range(of: marker, options: .caseInsensitive) else { return nil }
        let tail = html[startRange.lowerBound...]
        if let nextMessage = tail.dropFirst(marker.count).range(of: "class=\"tgme_widget_message_wrap") {
            return String(tail[..<nextMessage.lowerBound])
        }
        return String(tail.prefix(24000))
    }

    // MARK: - Bilibili Parser

    private func parseBilibili(
        url: URL,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        guard let bvid = LinkExtractor.extractBilibiliBVID(from: url) else {
            throw ParserError.noVideoFound("未能识别 Bilibili 的 BV 号，请复制具体视频页面或分享短链。")
        }

        onStatus("正在获取 Bilibili 视频元数据…")
        let headers = [
            "User-Agent": LinkExtractor.browserUserAgent,
            "Referer": "https://www.bilibili.com/"
        ]

        guard let viewURL = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)") else {
            throw ParserError.invalidURL
        }
        let viewJSON = try await fetchJSONDictionary(url: viewURL, headers: headers)
        guard let data = viewJSON["data"] as? [String: Any],
              let cid = parseInt(data["cid"]) else {
            throw ParserError.noVideoFound("Bilibili 视频信息获取失败，请确认视频未下架。")
        }

        let title = (data["title"] as? String) ?? bvid
        let owner = (data["owner"] as? [String: Any])?["name"] as? String ?? "UP主"
        let thumb = (data["pic"] as? String)?.replacingOccurrences(of: "http://", with: "https://")
        let duration = parseDouble(data["duration"])

        onStatus("正在提取 Bilibili MP4 音画合一视频流…")
        var variants: [VideoQualityVariant] = []
        let qualities: [(qn: Int, label: String, height: Int)] = [
            (80, "1080p 高清", 1080),
            (64, "720p 高清", 720),
            (32, "480p 清晰", 480)
        ]

        var seenURLs = Set<String>()
        for q in qualities {
            guard let playURL = URL(string: "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=\(q.qn)&fnval=1&platform=html5&high_quality=1") else {
                continue
            }
            if let playJSON = try? await fetchJSONDictionary(url: playURL, headers: headers),
               let pData = playJSON["data"] as? [String: Any],
               let durl = pData["durl"] as? [[String: Any]],
               let first = durl.first,
               let streamURL = first["url"] as? String,
               seenURLs.insert(streamURL).inserted {
                let actualQ = parseInt(pData["quality"]) ?? q.qn
                let size = parseInt64(first["size"])
                let label: String
                let height: Int
                switch actualQ {
                case 80: label = "1080p 高清"; height = 1080
                case 64: label = "720p 高清"; height = 720
                case 32: label = "480p 清晰"; height = 480
                default: label = "360p 流畅"; height = 360
                }
                variants.append(VideoQualityVariant(
                    id: "bili_\(bvid)_\(actualQ)",
                    label: label,
                    detail: "音画合一 MP4",
                    url: streamURL,
                    width: nil,
                    height: height,
                    bitrate: nil,
                    fileExtension: "mp4",
                    isAudioOnly: false,
                    isGIF: false,
                    estimatedBytes: size,
                    headers: headers
                ))
            }
        }

        variants = deduplicateAndSortVariants(variants)
        guard !variants.isEmpty else {
            throw ParserError.noVideoFound("未能提取 Bilibili 公开流，该视频可能需要大会员或登录。")
        }

        let video = ParsedVideoItem(
            id: "bili_\(bvid)",
            title: title,
            author: owner,
            authorHandle: bvid,
            platform: .bilibili,
            sourceURL: url.absoluteString,
            thumbnailURL: thumb,
            durationSeconds: duration,
            isFromQuote: false,
            engineName: "Bilibili HTML5",
            variants: variants
        )

        return ParseResultBundle(
            originalInput: url.absoluteString,
            platform: .bilibili,
            engineUsed: "Bilibili 直连",
            videos: [video],
            note: nil
        )
    }

    // MARK: - TikTok Parser

    private func parseTikTok(
        url: URL,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        onStatus("正在解析 TikTok 无水印视频…")
        guard let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let apiURL = URL(string: "https://www.tikwm.com/api/?url=\(encoded)&hd=1") else {
            throw ParserError.invalidURL
        }

        let json = try await fetchJSONDictionary(url: apiURL)
        guard let data = json["data"] as? [String: Any] else {
            throw ParserError.noVideoFound("TikTok 视频解析失败，请稍后重试。")
        }

        let title = (data["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "TikTok 视频"
        let authorObj = data["author"] as? [String: Any]
        let author = (authorObj?["nickname"] as? String) ?? "TikTok 作者"
        let handle = (authorObj?["unique_id"] as? String).map { "@\($0)" }
        let thumb = data["cover"] as? String
        let duration = parseDouble(data["duration"])

        var variants: [VideoQualityVariant] = []
        if let hdPlay = data["hdplay"] as? String, !hdPlay.isEmpty {
            variants.append(VideoQualityVariant(
                id: "tt_hd",
                label: "HD 无水印原画",
                detail: "推荐 · 无水印 MP4",
                url: hdPlay,
                width: nil,
                height: 1080,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: false,
                estimatedBytes: parseInt64(data["hd_size"]),
                headers: [:]
            ))
        }
        if let play = data["play"] as? String, !play.isEmpty {
            variants.append(VideoQualityVariant(
                id: "tt_sd",
                label: "标准无水印",
                detail: "轻量 MP4",
                url: play,
                width: nil,
                height: 720,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: false,
                estimatedBytes: parseInt64(data["size"]),
                headers: [:]
            ))
        }
        if let music = data["music"] as? String, !music.isEmpty {
            variants.append(VideoQualityVariant(
                id: "tt_audio",
                label: "仅背景音乐",
                detail: "原声音频 MP3",
                url: music,
                width: nil,
                height: nil,
                bitrate: nil,
                fileExtension: "mp3",
                isAudioOnly: true,
                isGIF: false,
                estimatedBytes: nil,
                headers: [:]
            ))
        }

        guard !variants.isEmpty else {
            throw ParserError.noVideoFound("未找到可下载的 TikTok 视频流。")
        }

        let item = ParsedVideoItem(
            id: "tt_\(data["id"] as? String ?? UUID().uuidString)",
            title: title,
            author: author,
            authorHandle: handle,
            platform: .tiktok,
            sourceURL: url.absoluteString,
            thumbnailURL: thumb,
            durationSeconds: duration,
            isFromQuote: false,
            engineName: "TikWM",
            variants: variants
        )

        return ParseResultBundle(
            originalInput: url.absoluteString,
            platform: .tiktok,
            engineUsed: "TikTok 无水印引擎",
            videos: [item],
            note: nil
        )
    }

    // MARK: - Reddit Parser

    private func parseReddit(
        url: URL,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        onStatus("正在解析 Reddit 视频帖子…")
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.query = nil
        comps?.fragment = nil
        guard var cleanStr = comps?.string else { throw ParserError.invalidURL }
        if cleanStr.hasSuffix("/") { cleanStr.removeLast() }
        if !cleanStr.hasSuffix(".json") { cleanStr += ".json" }
        guard let apiURL = URL(string: cleanStr) else { throw ParserError.invalidURL }

        let (data, _) = try await fetchRawData(url: apiURL, headers: ["User-Agent": "MediaVault/1.0 iOS"])
        guard let root = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let listing = root.first?["data"] as? [String: Any],
              let children = listing["children"] as? [[String: Any]],
              let post = children.first?["data"] as? [String: Any] else {
            throw ParserError.noVideoFound("无法读取 Reddit 帖子数据。")
        }

        let title = (post["title"] as? String) ?? "Reddit 视频"
        let author = (post["author"] as? String).map { "u/\($0)" } ?? "Reddit"
        let thumb = (post["thumbnail"] as? String).flatMap { $0.hasPrefix("http") ? $0 : nil }

        let mediaHolder: [String: Any]? = {
            if let sm = post["secure_media"] as? [String: Any], sm["reddit_video"] != nil { return sm }
            if let cross = (post["crosspost_parent_list"] as? [[String: Any]])?.first,
               let sm = cross["secure_media"] as? [String: Any], sm["reddit_video"] != nil { return sm }
            return post["media"] as? [String: Any]
        }()

        guard let redditVideo = mediaHolder?["reddit_video"] as? [String: Any],
              let fallbackURL = redditVideo["fallback_url"] as? String else {
            throw ParserError.noVideoFound("该 Reddit 帖子不包含原生视频。")
        }

        let h = parseInt(redditVideo["height"])
        let w = parseInt(redditVideo["width"])
        let duration = parseDouble(redditVideo["duration"])

        let variant = VideoQualityVariant(
            id: "reddit_best",
            label: qualityTitle(height: h, bitrate: nil, isGIF: false),
            detail: "Reddit 视频流 (MP4)",
            url: fallbackURL,
            width: w,
            height: h,
            bitrate: nil,
            fileExtension: "mp4",
            isAudioOnly: false,
            isGIF: false,
            estimatedBytes: nil,
            headers: [:]
        )

        let item = ParsedVideoItem(
            id: "reddit_\(post["id"] as? String ?? UUID().uuidString)",
            title: title,
            author: author,
            authorHandle: post["subreddit_name_prefixed"] as? String,
            platform: .reddit,
            sourceURL: url.absoluteString,
            thumbnailURL: thumb,
            durationSeconds: duration,
            isFromQuote: false,
            engineName: "Reddit JSON",
            variants: [variant]
        )

        return ParseResultBundle(
            originalInput: url.absoluteString,
            platform: .reddit,
            engineUsed: "Reddit 直连",
            videos: [item],
            note: "部分 Reddit 原生视频采用音画分离存储，下载的 fallback 流可能不含音轨。"
        )
    }

    // MARK: - Direct URL & Generic Web Sniffer

    private func parseDirectVideo(url: URL) -> ParseResultBundle {
        let name = url.lastPathComponent.isEmpty ? "直链视频" : url.lastPathComponent
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
        let variant = VideoQualityVariant(
            id: "direct_0",
            label: "原始直链 (\(ext.uppercased()))",
            detail: url.host ?? "直连媒体",
            url: url.absoluteString,
            width: nil,
            height: nil,
            bitrate: nil,
            fileExtension: ext == "m3u8" ? "mp4" : ext,
            isAudioOnly: false,
            isGIF: false,
            estimatedBytes: nil,
            headers: [:]
        )

        let item = ParsedVideoItem(
            id: "direct_\(UUID().uuidString)",
            title: name,
            author: url.host ?? "媒体直链",
            authorHandle: nil,
            platform: .direct,
            sourceURL: url.absoluteString,
            thumbnailURL: nil,
            durationSeconds: nil,
            isFromQuote: false,
            engineName: "直链解析",
            variants: [variant]
        )

        return ParseResultBundle(
            originalInput: url.absoluteString,
            platform: .direct,
            engineUsed: "直链识别",
            videos: [item],
            note: nil
        )
    }

    private func parseGenericWeb(
        url: URL,
        enableWebViewFallback: Bool,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ParseResultBundle {
        onStatus("正在分析网页中的视频资源…")
        var foundURLs: [String] = []
        var pageTitle = url.host ?? "网页视频"
        var thumb: String?

        if let html = try? await fetchHTML(url: url, headers: ["User-Agent": LinkExtractor.browserUserAgent]) {
            if let t = firstRegexMatch(in: html, pattern: #"<meta[^>]+property="og:title"[^>]+content="([^"]+)""#)
                ?? firstRegexMatch(in: html, pattern: #"<title[^>]*>([^<]+)</title>"#) {
                let clean = decodeHTMLEntities(t).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { pageTitle = clean }
            }
            if let img = firstRegexMatch(in: html, pattern: #"<meta[^>]+property="og:image"[^>]+content="([^"]+)""#) {
                thumb = decodeHTMLEntities(img)
            }

            let videoPatterns = [
                #"<meta[^>]+property="og:video:secure_url"[^>]+content="([^"]+)""#,
                #"<meta[^>]+property="og:video:url"[^>]+content="([^"]+)""#,
                #"<meta[^>]+property="og:video"[^>]+content="([^"]+)""#,
                #"<meta[^>]+name="twitter:player:stream"[^>]+content="([^"]+)""#,
                #"<video[^>]+src="([^"]+)""#,
                #"<source[^>]+src="([^"]+\.(?:mp4|mov|m4v|webm)[^"]*)""#
            ]
            for p in videoPatterns {
                for match in allRegexMatches(in: html, pattern: p) {
                    let resolved = resolveRelativeURL(decodeHTMLEntities(match), base: url)
                    if let r = resolved { foundURLs.append(r) }
                }
            }
        }

        if foundURLs.isEmpty && enableWebViewFallback {
            onStatus("正在使用内置网页嗅探器深度扫描…")
            let sniffer = await MainActor.run { WebMediaSniffer() }
            let sniffed = await sniffer.sniff(url: url, timeoutSeconds: 10.0)
            foundURLs.append(contentsOf: sniffed.videoURLs)
            if !sniffed.title.isEmpty { pageTitle = sniffed.title }
            if thumb == nil { thumb = sniffed.thumbnailURL }
        }

        let unique = deduplicateStrings(foundURLs).filter { u in
            let lower = u.lowercased()
            return lower.contains(".mp4") || lower.contains(".mov") || lower.contains(".m4v") || lower.contains("video")
        }

        guard !unique.isEmpty else {
            throw ParserError.noVideoFound("该网页未暴露可直接下载的视频直链。若为 YouTube / Instagram 等站点，可在设置中填写自定义 Cobalt 节点或连接电脑端 MediaVault。")
        }

        let variants = unique.enumerated().map { idx, u in
            VideoQualityVariant(
                id: "web_\(idx)",
                label: unique.count > 1 ? "探测视频流 #\(idx + 1)" : "探测视频直链",
                detail: URL(string: u)?.host ?? "网页媒体",
                url: u,
                width: nil,
                height: nil,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: false,
                estimatedBytes: nil,
                headers: ["Referer": url.absoluteString, "User-Agent": LinkExtractor.browserUserAgent]
            )
        }

        let item = ParsedVideoItem(
            id: "web_\(UUID().uuidString)",
            title: pageTitle,
            author: url.host ?? "Web",
            authorHandle: nil,
            platform: .web,
            sourceURL: url.absoluteString,
            thumbnailURL: thumb,
            durationSeconds: nil,
            isFromQuote: false,
            engineName: "网页媒体嗅探",
            variants: variants
        )

        return ParseResultBundle(
            originalInput: url.absoluteString,
            platform: .web,
            engineUsed: "通用嗅探引擎",
            videos: [item],
            note: nil
        )
    }

    // MARK: - Optional Custom Extensions (Cobalt API & Desktop MediaVault)

    private func parseWithCobalt(targetURL: URL, endpoint: String) async throws -> ParseResultBundle {
        var clean = endpoint
        if clean.hasSuffix("/") { clean.removeLast() }
        guard let apiURL = URL(string: clean) else { throw ParserError.invalidURL }

        var req = URLRequest(url: apiURL, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: Any] = ["url": targetURL.absoluteString, "videoQuality": "1080"]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParserError.noVideoFound("Cobalt 扩展引擎未返回有效结果。")
        }

        var variants: [VideoQualityVariant] = []
        if let direct = json["url"] as? String, !direct.isEmpty {
            let filename = (json["filename"] as? String) ?? "Cobalt 视频"
            variants.append(VideoQualityVariant(
                id: "cobalt_0",
                label: "Cobalt 最佳画质",
                detail: filename,
                url: direct,
                width: nil,
                height: 1080,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: false,
                estimatedBytes: nil,
                headers: [:]
            ))
        } else if let picker = json["picker"] as? [[String: Any]] {
            for (idx, p) in picker.enumerated() {
                if let u = p["url"] as? String, (p["type"] as? String ?? "video") != "photo" {
                    variants.append(VideoQualityVariant(
                        id: "cobalt_p_\(idx)",
                        label: "视频流 #\(idx + 1)",
                        detail: "Cobalt Picker",
                        url: u,
                        width: nil,
                        height: nil,
                        bitrate: nil,
                        fileExtension: "mp4",
                        isAudioOnly: false,
                        isGIF: false,
                        estimatedBytes: nil,
                        headers: [:]
                    ))
                }
            }
        }

        guard !variants.isEmpty else {
            throw ParserError.noVideoFound("Cobalt 未解析出视频。")
        }

        let item = ParsedVideoItem(
            id: "cobalt_\(UUID().uuidString)",
            title: (json["filename"] as? String) ?? (targetURL.host ?? "扩展解析视频"),
            author: "Cobalt 引擎",
            authorHandle: nil,
            platform: .custom,
            sourceURL: targetURL.absoluteString,
            thumbnailURL: nil,
            durationSeconds: nil,
            isFromQuote: false,
            engineName: "Cobalt API",
            variants: variants
        )

        return ParseResultBundle(
            originalInput: targetURL.absoluteString,
            platform: .custom,
            engineUsed: "Cobalt 扩展引擎",
            videos: [item],
            note: nil
        )
    }

    private func parseWithDesktopServer(targetURL: URL, baseEndpoint: String) async throws -> ParseResultBundle {
        var clean = baseEndpoint
        if clean.hasSuffix("/") { clean.removeLast() }
        guard let apiURL = URL(string: "\(clean)/api/parse") else { throw ParserError.invalidURL }

        var req = URLRequest(url: apiURL, timeoutInterval: 35)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["input": targetURL.absoluteString])

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["entries"] as? [[String: Any]], !entries.isEmpty else {
            throw ParserError.noVideoFound("电脑端 MediaVault 服务未返回有效视频。")
        }

        // Desktop MediaVault returns yt-dlp metadata; extract direct URLs when available
        var items: [ParsedVideoItem] = []
        for entry in entries {
            let title = (entry["title"] as? String) ?? "视频"
            let author = (entry["uploader"] as? String) ?? "MediaVault 桌面端"
            let thumb = entry["thumbnail"] as? String
            let duration = parseDouble(entry["duration"])
            let webpage = (entry["webpage_url"] as? String) ?? targetURL.absoluteString

            let variant = VideoQualityVariant(
                id: "desk_\(entry["id"] as? String ?? UUID().uuidString)",
                label: "桌面端已识别",
                detail: "可在电脑端 MediaVault 触发下载",
                url: webpage,
                width: nil,
                height: nil,
                bitrate: nil,
                fileExtension: "mp4",
                isAudioOnly: false,
                isGIF: false,
                estimatedBytes: nil,
                headers: [:]
            )

            items.append(ParsedVideoItem(
                id: "desk_item_\(UUID().uuidString)",
                title: title,
                author: author,
                authorHandle: nil,
                platform: .custom,
                sourceURL: targetURL.absoluteString,
                thumbnailURL: thumb,
                durationSeconds: duration,
                isFromQuote: false,
                engineName: "桌面端联动",
                variants: [variant]
            ))
        }

        return ParseResultBundle(
            originalInput: targetURL.absoluteString,
            platform: .custom,
            engineUsed: "MediaVault 桌面端",
            videos: items,
            note: "已通过局域网电脑端 MediaVault 解析元数据。"
        )
    }

    // MARK: - Concurrent File Size Probe

    func probeMissingSizes(for videos: [ParsedVideoItem]) async -> [ParsedVideoItem] {
        var updated = videos
        for vIdx in updated.indices {
            var variants = updated[vIdx].variants
            await withTaskGroup(of: (Int, Int64?).self) { group in
                for (i, variant) in variants.prefix(5).enumerated() {
                    if variant.estimatedBytes != nil { continue }
                    guard let url = URL(string: variant.url) else { continue }
                    let hdrs = variant.headers
                    group.addTask { [session] in
                        var req = URLRequest(url: url, timeoutInterval: 4.5)
                        req.httpMethod = "HEAD"
                        for (k, v) in hdrs { req.setValue(v, forHTTPHeaderField: k) }
                        if let (_, resp) = try? await session.data(for: req),
                           let http = resp as? HTTPURLResponse,
                           (200...299).contains(http.statusCode),
                           http.expectedContentLength > 0 {
                            return (i, http.expectedContentLength)
                        }
                        return (i, nil)
                    }
                }
                for await (idx, bytes) in group {
                    if let bytes = bytes, idx < variants.count {
                        variants[idx].estimatedBytes = bytes
                    }
                }
            }
            updated[vIdx].variants = variants
        }
        return updated
    }

    // MARK: - Networking & Parsing Helpers

    private func fetchRawData(url: URL, headers: [String: String] = [:]) async throws -> (Data, URLResponse) {
        var req = URLRequest(url: url, timeoutInterval: 18)
        req.setValue(LinkExtractor.browserUserAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        do {
            return try await session.data(for: req)
        } catch {
            throw ParserError.networkFailure(error.localizedDescription)
        }
    }

    private func fetchJSONDictionary(url: URL, headers: [String: String] = [:]) async throws -> [String: Any] {
        let (data, response) = try await fetchRawData(url: url, headers: headers)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ParserError.networkFailure("HTTP \(http.statusCode)")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParserError.networkFailure("返回数据格式异常")
        }
        return obj
    }

    private func fetchHTML(url: URL, headers: [String: String] = [:]) async throws -> String {
        let (data, response) = try await fetchRawData(url: url, headers: headers)
        if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
            throw ParserError.networkFailure("HTTP \(http.statusCode)")
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    private func cleanTweetText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"\s*https://t\.co/[A-Za-z0-9]+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(110))
    }

    private func extractDimensionsFromURL(_ urlString: String) -> (width: Int, height: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"/(\d{3,4})x(\d{3,4})/"#, options: []) else { return nil }
        let range = NSRange(urlString.startIndex..<urlString.endIndex, in: urlString)
        if let match = regex.firstMatch(in: urlString, options: [], range: range),
           match.numberOfRanges >= 3,
           let rW = Range(match.range(at: 1), in: urlString),
           let rH = Range(match.range(at: 2), in: urlString),
           let w = Int(urlString[rW]),
           let h = Int(urlString[rH]) {
            return (w, h)
        }
        return nil
    }

    private func qualityTitle(height: Int?, bitrate: Int?, isGIF: Bool) -> String {
        if isGIF { return "GIF 动图 (MP4)" }
        if let h = height, h > 0 {
            if h >= 2160 { return "4K 超清" }
            if h >= 1440 { return "2K 超清" }
            if h >= 1080 { return "1080p 全高清" }
            if h >= 720 { return "720p 高清" }
            if h >= 480 { return "480p 标清" }
            return "\(h)p 流畅"
        }
        if let br = bitrate, br > 0 {
            if br >= 2_000_000 { return "高码率高清" }
            if br >= 800_000 { return "标准清晰度" }
            return "省流版本"
        }
        return "高清原画"
    }

    private func estimateBytes(bitrate: Int?, duration: Double?) -> Int64? {
        guard let br = bitrate, br > 0, let dur = duration, dur > 0 else { return nil }
        return Int64((Double(br) / 8.0) * dur)
    }

    private func deduplicateAndSortVariants(_ input: [VideoQualityVariant]) -> [VideoQualityVariant] {
        var seen = Set<String>()
        var unique: [VideoQualityVariant] = []
        for v in input {
            if seen.insert(v.url).inserted {
                unique.append(v)
            }
        }
        return unique.sorted { a, b in
            if a.isAudioOnly != b.isAudioOnly { return !a.isAudioOnly }
            let hA = a.height ?? 0
            let hB = b.height ?? 0
            if hA != hB { return hA > hB }
            return (a.bitrate ?? 0) > (b.bitrate ?? 0)
        }
    }

    private func deduplicateStrings(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    private func firstRegexMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        let idx = match.numberOfRanges > 1 ? 1 : 0
        guard let r = Range(match.range(at: idx), in: text) else { return nil }
        return String(text[r])
    }

    private func allRegexMatches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            let idx = match.numberOfRanges > 1 ? 1 : 0
            guard let r = Range(match.range(at: idx), in: text) else { return nil }
            return String(text[r])
        }
    }

    private func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private func stripHTMLTags(_ s: String) -> String {
        let noTags = s.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return decodeHTMLEntities(noTags).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private func parseDurationClock(_ text: String) -> Double? {
        let comps = text.split(separator: ":").compactMap { Double($0) }
        if comps.count == 2 { return comps[0] * 60 + comps[1] }
        if comps.count == 3 { return comps[0] * 3600 + comps[1] * 60 + comps[2] }
        return nil
    }

    private func resolveRelativeURL(_ raw: String, base: URL) -> String? {
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") { return raw }
        if raw.hasPrefix("//") { return "https:\(raw)" }
        return URL(string: raw, relativeTo: base)?.absoluteURL.absoluteString
    }

    private func parseInt(_ any: Any?) -> Int? {
        if let v = any as? Int { return v }
        if let v = any as? NSNumber { return v.intValue }
        if let v = any as? String { return Int(v) }
        return nil
    }

    private func parseInt64(_ any: Any?) -> Int64? {
        if let v = any as? Int64 { return v }
        if let v = any as? Int { return Int64(v) }
        if let v = any as? NSNumber { return v.int64Value }
        if let v = any as? String { return Int64(v) }
        return nil
    }

    private func parseDouble(_ any: Any?) -> Double? {
        if let v = any as? Double { return v }
        if let v = any as? Int { return Double(v) }
        if let v = any as? NSNumber { return v.doubleValue }
        if let v = any as? String { return Double(v) }
        return nil
    }
}
