import Foundation
import WebKit

/// Bounded native image downloads for the trusted Lumio catalog.
/// Does not forward playlist credentials or image URLs to any proxy.
final class NativeArtwork: NSObject, WKScriptMessageHandlerWithReply, URLSessionDownloadDelegate {
    private struct Job {
        let reply: (Any?, String?) -> Void
        let url: URL
    }
    private var jobs: [Int: Job] = [:]
    private let limit: Int64 = 8 * 1024 * 1024
    private lazy var network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.httpMaximumConnectionsPerHost = 4
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private func allowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") { return false }
        if url.scheme == "https" { return true }
        return url.scheme == "http" && host == "vpn.buy4k.com"
            && UserDefaults.standard.bool(forKey: "lumioHTTPImportConsent")
    }

    private func finish(_ id: Int, result: Any? = nil, error: String? = nil) {
        guard let job = jobs.removeValue(forKey: id) else { return }
        job.reply(result, error)
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame,
              let frame = message.frameInfo.request.url,
              frame.scheme == "https", frame.host == "ludevelopp.github.io",
              frame.port == nil || frame.port == 443,
              frame.path == "/Lumio" || frame.path.hasPrefix("/Lumio/"),
              let body = message.body as? [String: Any],
              let raw = body["url"] as? String, raw.count < 8192,
              let url = URL(string: raw), allowed(url) else {
            replyHandler(nil, "Adresse d’image non autorisée."); return
        }
        guard jobs.count < 8 else { replyHandler(nil, "Trop de téléchargements simultanés."); return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let task = network.downloadTask(with: request)
        jobs[task.taskIdentifier] = Job(reply: replyHandler, url: url)
        task.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let job = jobs[task.taskIdentifier], let target = request.url,
              allowed(target), job.url.host?.lowercased() == target.host?.lowercased(),
              !(response.url?.scheme == "https" && target.scheme != "https") else {
            completionHandler(nil); return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit {
            finish(downloadTask.taskIdentifier, error: "Image trop volumineuse.")
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let id = downloadTask.taskIdentifier
        guard jobs[id] != nil else { return }
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              let mime = response.mimeType, mime.lowercased().hasPrefix("image/"),
              let count = try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count > 0, Int64(count) <= limit else {
            finish(id, error: "Image indisponible ou invalide."); return
        }
        do {
            let data = try Data(contentsOf: location, options: .mappedIfSafe)
            finish(id, result: ["base64": data.base64EncodedString(), "mime": mime])
        } catch { finish(id, error: "Image illisible.") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(task.taskIdentifier, error: "Téléchargement de l’image interrompu.")
    }
}
