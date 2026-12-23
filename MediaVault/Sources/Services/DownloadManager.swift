import Foundation
import Photos
import SwiftUI

private final class DownloadSessionBridge: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Int, Int64, Int64) -> Void)?
    var onFinished: ((Int, URL) -> Void)?
    var onCompleted: ((Int, Error?) -> Void)?

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress?(downloadTask.taskIdentifier, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Move file synchronously before URLSession cleans up the temporary file!
        let tempDir = FileManager.default.temporaryDirectory
        let safeTemp = tempDir.appendingPathComponent("mv_dl_\(UUID().uuidString).tmp")
        do {
            if FileManager.default.fileExists(atPath: safeTemp.path) {
                try FileManager.default.removeItem(at: safeTemp)
            }
            try FileManager.default.moveItem(at: location, to: safeTemp)
            onFinished?(downloadTask.taskIdentifier, safeTemp)
        } catch {
            onCompleted?(downloadTask.taskIdentifier, error)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error = error {
            onCompleted?(task.taskIdentifier, error)
        }
    }
}

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct ToastMessage: Equatable {
        let id = UUID()
        let text: String
        let icon: String
        let isError: Bool
    }

    @Published var current: ToastMessage?
    private var dismissTask: Task<Void, Never>?

    func show(_ text: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            current = ToastMessage(text: text, icon: icon, isError: isError)
        }
        dismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    current = nil
                }
            }
        }
    }
}

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var tasks: [DownloadTaskItem] = []
    @Published var history: [ParseHistoryItem] = []
    @Published var totalDiskBytes: Int64 = 0

    private let bridge = DownloadSessionBridge()
    private var session: URLSession!
    private var activeURLTasks: [String: URLSessionDownloadTask] = [:]
    private var sessionIDToItemID: [Int: String] = [:]
    private var speedTrackers: [String: (lastTime: Date, lastBytes: Int64)] = [:]
    private var lastUIUpdateTimes: [String: Date] = [:]

    private let tasksFileURL = DownloadStorage.metadataDirectory.appendingPathComponent("downloads.json")
    private let historyFileURL = DownloadStorage.metadataDirectory.appendingPathComponent("history.json")

    var activeDownloadCount: Int {
        tasks.filter { $0.status == .downloading }.count
    }

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        config.httpMaximumConnectionsPerHost = 4

        self.session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)

        bridge.onProgress = { [weak self] taskID, written, expected in
            Task { @MainActor in
                self?.handleProgress(sessionTaskID: taskID, written: written, expected: expected)
            }
        }
        bridge.onFinished = { [weak self] taskID, tempURL in
            Task { @MainActor in
                self?.handleDownloadedFile(sessionTaskID: taskID, tempURL: tempURL)
            }
        }
        bridge.onCompleted = { [weak self] taskID, error in
            Task { @MainActor in
                self?.handleError(sessionTaskID: taskID, error: error)
            }
        }

        loadPersistedState()
        refreshDiskUsage()
    }

    // MARK: - Start / Control Downloads

    func startDownload(
        video: ParsedVideoItem,
        variant: VideoQualityVariant
    ) {
        guard let url = URL(string: variant.url) else {
            ToastCenter.shared.show("无效的媒体下载链接", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }

        let itemID = UUID().uuidString
        let ext = variant.fileExtension.isEmpty ? "mp4" : variant.fileExtension
        let safeFileName = makeSafeFileName(title: video.title, ext: ext)

        let taskItem = DownloadTaskItem(
            id: itemID,
            title: video.title,
            author: video.author,
            platform: video.platform,
            sourceURL: video.sourceURL,
            mediaURL: variant.url,
            thumbnailURL: video.thumbnailURL,
            qualityLabel: variant.label,
            fileExtension: ext,
            fileName: safeFileName,
            status: .downloading,
            progress: 0,
            downloadedBytes: 0,
            totalBytes: variant.estimatedBytes ?? 0,
            speedBytesPerSec: 0,
            errorMessage: nil,
            savedToPhotos: false,
            createdAt: Date(),
            headers: variant.headers
        )

        tasks.insert(taskItem, at: 0)
        persistTasks()
        launchDownloadTask(for: taskItem, mediaURL: url)

        Haptics.medium()
        ToastCenter.shared.show("已开始下载：\(variant.resolutionBadge)", icon: "arrow.down.circle.fill")
    }

    func retryDownload(_ item: DownloadTaskItem) {
        guard let url = URL(string: item.mediaURL),
              let idx = tasks.firstIndex(where: { $0.id == item.id }) else { return }

        tasks[idx].status = .downloading
        tasks[idx].progress = 0
        tasks[idx].downloadedBytes = 0
        tasks[idx].speedBytesPerSec = 0
        tasks[idx].errorMessage = nil
        persistTasks()

        launchDownloadTask(for: tasks[idx], mediaURL: url)
        Haptics.light()
    }

    func cancelDownload(_ item: DownloadTaskItem) {
        if let dlTask = activeURLTasks.removeValue(forKey: item.id) {
            sessionIDToItemID.removeValue(forKey: dlTask.taskIdentifier)
            dlTask.cancel()
        }
        speedTrackers.removeValue(forKey: item.id)
        lastUIUpdateTimes.removeValue(forKey: item.id)
        if let idx = tasks.firstIndex(where: { $0.id == item.id }) {
            tasks[idx].status = .cancelled
            tasks[idx].speedBytesPerSec = 0
            persistTasks()
        }
    }

    func deleteTask(_ item: DownloadTaskItem) {
        cancelDownload(item)
        if FileManager.default.fileExists(atPath: item.localFileURL.path) {
            try? FileManager.default.removeItem(at: item.localFileURL)
        }
        tasks.removeAll { $0.id == item.id }
        persistTasks()
        refreshDiskUsage()
    }

    func clearAllDownloads() {
        for item in tasks where item.status == .downloading {
            cancelDownload(item)
        }
        for item in tasks {
            try? FileManager.default.removeItem(at: item.localFileURL)
        }
        tasks.removeAll()
        persistTasks()
        refreshDiskUsage()
    }

    // MARK: - Save to System Photos

    func saveToPhotos(item: DownloadTaskItem) async {
        guard item.fileExistsLocally else {
            ToastCenter.shared.show("本地文件不存在", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }

        if item.fileExtension.lowercased() == "mp3" || item.fileExtension.lowercased() == "m4a" {
            ToastCenter.shared.show("纯音频无法写入系统相册，请使用“分享”存入文件 App", icon: "info.circle.fill")
            return
        }

        let authStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authStatus == .authorized || authStatus == .limited else {
            ToastCenter.shared.show("请在系统设置中允许 MediaVault 访问相册", icon: "lock.fill", isError: true)
            return
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: item.localFileURL)
            }
            if let idx = tasks.firstIndex(where: { $0.id == item.id }) {
                tasks[idx].savedToPhotos = true
                persistTasks()
            }
            Haptics.success()
            ToastCenter.shared.show("已保存到系统相册", icon: "checkmark.circle.fill")
        } catch {
            Haptics.error()
            ToastCenter.shared.show("保存相册失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    // MARK: - Parse History

    func recordHistory(bundle: ParseResultBundle) {
        guard let first = bundle.videos.first else { return }
        history.removeAll { $0.url == bundle.originalInput }
        let entry = ParseHistoryItem(
            id: UUID().uuidString,
            url: bundle.originalInput,
            title: first.title,
            platform: bundle.platform,
            thumbnailURL: first.thumbnailURL,
            videoCount: bundle.videos.count,
            parsedAt: Date()
        )
        history.insert(entry, at: 0)
        if history.count > 30 {
            history = Array(history.prefix(30))
        }
        persistHistory()
    }

    func clearHistory() {
        history.removeAll()
        persistHistory()
    }

    func refreshDiskUsage() {
        totalDiskBytes = DownloadStorage.totalDownloadedBytes()
    }

    // MARK: - Internal URLSession Handlers

    private func launchDownloadTask(for item: DownloadTaskItem, mediaURL: URL) {
        var req = URLRequest(url: mediaURL)
        req.setValue(LinkExtractor.browserUserAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in item.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let dlTask = session.downloadTask(with: req)
        activeURLTasks[item.id] = dlTask
        sessionIDToItemID[dlTask.taskIdentifier] = item.id
        speedTrackers[item.id] = (Date(), 0)
        dlTask.resume()
    }

    private func handleProgress(sessionTaskID: Int, written: Int64, expected: Int64) {
        guard let itemID = sessionIDToItemID[sessionTaskID],
              let idx = tasks.firstIndex(where: { $0.id == itemID }) else { return }

        let now = Date()
        if let lastUI = lastUIUpdateTimes[itemID], now.timeIntervalSince(lastUI) < 0.12 {
            return
        }
        lastUIUpdateTimes[itemID] = now

        if let tracker = speedTrackers[itemID] {
            let dt = now.timeIntervalSince(tracker.lastTime)
            if dt >= 0.35 {
                let speed = Double(max(0, written - tracker.lastBytes)) / dt
                tasks[idx].speedBytesPerSec = speed
                speedTrackers[itemID] = (now, written)
            }
        }

        tasks[idx].downloadedBytes = written
        if expected > 0 {
            tasks[idx].totalBytes = expected
            tasks[idx].progress = min(0.99, Double(written) / Double(expected))
        } else if tasks[idx].totalBytes > 0 {
            tasks[idx].progress = min(0.95, Double(written) / Double(tasks[idx].totalBytes))
        }
    }

    private func handleDownloadedFile(sessionTaskID: Int, tempURL: URL) {
        guard let itemID = sessionIDToItemID.removeValue(forKey: sessionTaskID) else {
            try? FileManager.default.removeItem(at: tempURL)
            return
        }
        activeURLTasks.removeValue(forKey: itemID)
        speedTrackers.removeValue(forKey: itemID)
        lastUIUpdateTimes.removeValue(forKey: itemID)

        guard let idx = tasks.firstIndex(where: { $0.id == itemID }) else {
            try? FileManager.default.removeItem(at: tempURL)
            return
        }

        let destination = tasks[idx].localFileURL
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)

            let finalSize = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? tasks[idx].downloadedBytes
            tasks[idx].status = .completed
            tasks[idx].progress = 1.0
            tasks[idx].downloadedBytes = finalSize
            tasks[idx].totalBytes = finalSize
            tasks[idx].speedBytesPerSec = 0
            persistTasks()
            refreshDiskUsage()

            Haptics.success()

            let completedItem = tasks[idx]
            if AppSettingsStore.shared.autoSaveToPhotos && completedItem.fileExtension != "mp3" {
                Task {
                    await saveToPhotos(item: completedItem)
                }
            } else {
                ToastCenter.shared.show("下载完成，已存入本地媒体库", icon: "checkmark.circle.fill")
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            tasks[idx].status = .failed
            tasks[idx].errorMessage = "文件保存失败：\(error.localizedDescription)"
            tasks[idx].speedBytesPerSec = 0
            persistTasks()
        }
    }

    private func handleError(sessionTaskID: Int, error: Error?) {
        guard let itemID = sessionIDToItemID.removeValue(forKey: sessionTaskID) else { return }
        activeURLTasks.removeValue(forKey: itemID)
        speedTrackers.removeValue(forKey: itemID)
        lastUIUpdateTimes.removeValue(forKey: itemID)

        guard let idx = tasks.firstIndex(where: { $0.id == itemID }) else { return }
        if tasks[idx].status == .cancelled || tasks[idx].status == .completed { return }

        let nsErr = error as NSError?
        if nsErr?.code == NSURLErrorCancelled {
            tasks[idx].status = .cancelled
        } else {
            tasks[idx].status = .failed
            tasks[idx].errorMessage = error?.localizedDescription ?? "下载中断"
            Haptics.error()
            ToastCenter.shared.show("下载失败：\(tasks[idx].errorMessage ?? "")", icon: "exclamationmark.triangle.fill", isError: true)
        }
        tasks[idx].speedBytesPerSec = 0
        persistTasks()
    }

    // MARK: - Persistence & Naming

    private func makeSafeFileName(title: String, ext: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>#\n\r\t")
        let cleaned = title.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = cleaned.isEmpty ? "MediaVault_Video" : String(cleaned.prefix(48))
        let stamp = Int(Date().timeIntervalSince1970) % 100000
        return "\(prefix)_\(stamp).\(ext)"
    }

    private func persistTasks() {
        if let data = try? JSONEncoder().encode(tasks) {
            try? data.write(to: tasksFileURL, options: .atomic)
        }
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    private func loadPersistedState() {
        if let data = try? Data(contentsOf: tasksFileURL),
           var loaded = try? JSONDecoder().decode([DownloadTaskItem].self, from: data) {
            for idx in loaded.indices where loaded[idx].status == .downloading {
                loaded[idx].status = .failed
                loaded[idx].errorMessage = "应用重启导致下载中断，可点击重试"
                loaded[idx].speedBytesPerSec = 0
            }
            self.tasks = loaded
        }
        if let data = try? Data(contentsOf: historyFileURL),
           let loaded = try? JSONDecoder().decode([ParseHistoryItem].self, from: data) {
            self.history = loaded
        }
    }
}
