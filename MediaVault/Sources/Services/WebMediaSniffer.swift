import Foundation
import WebKit

struct SniffedWebMedia {
    let title: String
    let thumbnailURL: String?
    let videoURLs: [String]
}

@MainActor
final class WebMediaSniffer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<SniffedWebMedia, Never>?
    private var hasCompleted = false
    private var timeoutTask: Task<Void, Never>?

    func sniff(url: URL, timeoutSeconds: Double = 10.0) async -> SniffedWebMedia {
        await withCheckedContinuation { cont in
            self.continuation = cont
            self.hasCompleted = false

            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = .all

            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            wv.customUserAgent = LinkExtractor.browserUserAgent
            wv.navigationDelegate = self
            self.webView = wv

            var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
            request.setValue(LinkExtractor.browserUserAgent, forHTTPHeaderField: "User-Agent")
            wv.load(request)

            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                await self?.extractAndFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { [weak self] in
            // Allow client-side JS scripts (such as Telegram embeds) to hydrate video elements
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await self?.extractAndFinish()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: SniffedWebMedia(title: "", thumbnailURL: nil, videoURLs: []))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: SniffedWebMedia(title: "", thumbnailURL: nil, videoURLs: []))
    }

    private func extractAndFinish() async {
        guard !hasCompleted, let wv = webView else { return }

        let js = """
        (function() {
          var urls = [];
          function push(u) {
            if (!u || typeof u !== 'string') return;
            u = u.trim();
            if (u.startsWith('//')) u = 'https:' + u;
            if ((u.startsWith('http://') || u.startsWith('https://')) && urls.indexOf(u) === -1) {
              urls.push(u);
            }
          }
          document.querySelectorAll('video').forEach(function(v) {
            push(v.currentSrc);
            push(v.src);
            push(v.getAttribute('src'));
            push(v.getAttribute('data-src'));
          });
          document.querySelectorAll('video source, source').forEach(function(s) {
            var t = (s.type || '').toLowerCase();
            if (!t || t.indexOf('video') !== -1 || t.indexOf('mpegurl') !== -1) {
              push(s.src);
              push(s.getAttribute('src'));
            }
          });
          document.querySelectorAll('[data-video]').forEach(function(el) {
            push(el.getAttribute('data-video'));
          });
          ['meta[property="og:video:secure_url"]', 'meta[property="og:video:url"]', 'meta[property="og:video"]', 'meta[name="twitter:player:stream"]'].forEach(function(sel) {
            var m = document.querySelector(sel);
            if (m) push(m.getAttribute('content'));
          });
          var thumb = '';
          var ogImg = document.querySelector('meta[property="og:image"]');
          if (ogImg) thumb = ogImg.getAttribute('content') || '';
          if (!thumb) {
            var firstVideo = document.querySelector('video');
            if (firstVideo && firstVideo.poster) thumb = firstVideo.poster;
          }
          return { title: document.title || '', thumb: thumb, urls: urls };
        })();
        """

        do {
            let result = try await wv.evaluateJavaScript(js)
            if let dict = result as? [String: Any] {
                let title = dict["title"] as? String ?? ""
                let thumb = (dict["thumb"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let urls = dict["urls"] as? [String] ?? []
                finish(with: SniffedWebMedia(title: title, thumbnailURL: thumb, videoURLs: urls))
                return
            }
        } catch {
            // Fall through to empty finish
        }

        finish(with: SniffedWebMedia(title: "", thumbnailURL: nil, videoURLs: []))
    }

    private func finish(with media: SniffedWebMedia) {
        guard !hasCompleted else { return }
        hasCompleted = true
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        let cont = continuation
        continuation = nil
        cont?.resume(returning: media)
    }
}
