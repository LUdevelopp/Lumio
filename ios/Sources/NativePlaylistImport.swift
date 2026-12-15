import Foundation
import WebKit

// Import HTTPS from the native network stack, without browser CORS.
// Credentials are kept local and no third-party proxy is used.
final class NativePlaylistImport: NSObject, WKScriptMessageHandlerWithReply, URLSessionDownloadDelegate {
    private var task: URLSessionDownloadTask?
    private var file: URL?
    private var handle: FileHandle?
    private var token = ""
    private var received: Int64 = 0
    private var expected: Int64 = -1
    private var size: Int64 = 0
    private var failure: String?
    private var ready = false
    private let limit: Int64 = 256 * 1024 * 1024
    private lazy var network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 180
        config.timeoutIntervalForResource = 900
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private func trusted(_ message: WKScriptMessage) -> Bool {
        guard message.frameInfo.isMainFrame,
              let u = message.frameInfo.request.url,
              u.scheme == "https", u.host == "ludevelopp.github.io", u.port == nil || u.port == 443,
              u.path == "/Lumio" || u.path.hasPrefix("/Lumio/") else { return false }
        return true
    }

    private func reset() {
        let previous = task
        task = nil
        previous?.cancel()
        try? handle?.close()
        handle = nil
        if let file = file { try? FileManager.default.removeItem(at: file) }
        file = nil
        token = ""
        received = 0
        expected = -1
        size = 0
        failure = nil
        ready = false
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard trusted(message), let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            replyHandler(nil, "Requête non autorisée"); return
        }
        if action == "begin" {
            guard let raw = body["url"] as? String, raw.count < 8192,
                  let url = URL(string: raw), url.scheme?.lowercased() == "https",
                  url.host != nil, url.user == nil, url.password == nil else {
                replyHandler(nil, "Le téléchargement natif exige une URL HTTPS valide."); return
            }
            reset()
            token = UUID().uuidString
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
            let next = network.downloadTask(with: request)
            task = next
            next.resume()
            replyHandler(["token": token], nil)
            return
        }
        guard !token.isEmpty, body["token"] as? String == token else {
            replyHandler(nil, "Importation expirée"); return
        }
        switch action {
        case "status":
            replyHandler(["received": received, "expected": expected, "size": size,
                          "ready": ready, "error": failure ?? ""], nil)
        case "read":
            guard ready, let handle = handle, let value = body["offset"] as? NSNumber else {
                replyHandler(nil, "Fichier indisponible"); return
            }
            let offset = value.int64Value
            guard offset >= 0, offset < size else { replyHandler(nil, "Position invalide"); return }
            do {
                try handle.seek(toOffset: UInt64(offset))
                let data = try handle.read(upToCount: Int(min(256 * 1024, size - offset))) ?? Data()
                guard !data.isEmpty else { replyHandler(nil, "Lecture interrompue"); return }
                replyHandler(["base64": data.base64EncodedString(), "count": data.count], nil)
            } catch { replyHandler(nil, "Lecture du fichier impossible") }
        case "close":
            reset()
            replyHandler(["ok": true], nil)
        default:
            replyHandler(nil, "Commande inconnue")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Never downgrade HTTPS or forward a request through a different origin.
        let original = task.originalRequest?.url
        let target = request.url
        let allowed = target?.scheme == "https" && original?.host == target?.host
            && (original?.port ?? 443) == (target?.port ?? 443)
        completionHandler(allowed ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard downloadTask === task else { return }
        received = totalBytesWritten
        expected = totalBytesExpectedToWrite
        if received > limit || expected > limit {
            failure = "Playlist trop volumineuse (limite native de 256 Mo)."
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard downloadTask === task, failure == nil else { return }
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            failure = "Réponse HTTP " + String((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0)
            return
        }
        do {
            let actual = Int64(try location.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            guard actual > 0, actual <= limit else { failure = "Taille de playlist invalide."; return }
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("lumio-" + UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: destination)
            file = destination
            handle = try FileHandle(forReadingFrom: destination)
            size = actual
            received = actual
            ready = true
        } catch { failure = "Impossible de conserver le fichier téléchargé." }
    }

    func urlSession(_ session: URLSession, task finishedTask: URLSessionTask, didCompleteWithError error: Error?) {
        guard finishedTask === task else { return }
        task = nil
        if let _ = error, failure == nil { failure = "Connexion native interrompue ou certificat HTTPS non valide." }
        if !ready && failure == nil { failure = "Téléchargement natif incomplet." }
    }
}
