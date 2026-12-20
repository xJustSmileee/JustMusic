import Foundation
import WebKit

// Liefert die Web-App-Dateien an die WebView.
// index.html: zuerst online von GitHub (neueste Version), sonst die gespeicherte Kopie.
// Bilder usw.: gespeicherte Kopie oder die in der App mitgelieferte, sonst online laden.
class WebFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "justmusic"
    let remote = URL(string: "https://xjustsmileee.github.io/JustMusic/")!
    let cacheDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("web", isDirectory: true)
    let bundleDir: URL = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true)
    private var stopped = Set<ObjectIdentifier>()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "index.html" }
        path = path.removingPercentEncoding ?? path
        if path.contains("..") {
            task.didFailWithError(URLError(.badURL)); return
        }
        // Fertige Downloads aus der App (siehe Downloader.swift)
        if path.hasPrefix("dl/") {
            let name = String(path.dropFirst(3))
            if name.contains("/") || name.isEmpty { task.didFailWithError(URLError(.badURL)); return }
            if let data = try? Data(contentsOf: Downloader.dir.appendingPathComponent(name)) {
                respond(task, data, path)
            } else {
                task.didFailWithError(URLError(.fileDoesNotExist))
            }
            return
        }
        let isMain = path == "index.html"
        if !isMain, let data = localCopy(path) {
            respond(task, data, path); return
        }
        var req = URLRequest(url: remote.appendingPathComponent(path))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = isMain ? 4 : 20
        let key = ObjectIdentifier(task as AnyObject)
        URLSession.shared.dataTask(with: req) { data, response, error in
            DispatchQueue.main.async {
                if self.stopped.remove(key) != nil { return }
                if let data = data, !data.isEmpty,
                   let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    self.save(path, data)
                    self.respond(task, data, path)
                } else if let data = self.localCopy(path) {
                    self.respond(task, data, path)
                } else {
                    task.didFailWithError(error ?? URLError(.fileDoesNotExist))
                }
            }
        }.resume()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task as AnyObject))
    }

    private func localCopy(_ path: String) -> Data? {
        if let d = try? Data(contentsOf: cacheDir.appendingPathComponent(path)) { return d }
        return try? Data(contentsOf: bundleDir.appendingPathComponent(path))
    }

    private func save(_ path: String, _ data: Data) {
        let file = cacheDir.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func respond(_ task: WKURLSchemeTask, _ data: Data, _ path: String) {
        let headers = ["Content-Type": mime(path), "Content-Length": "\(data.count)", "Cache-Control": "no-cache"]
        let response = HTTPURLResponse(url: task.request.url!, statusCode: 200,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func mime(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "webmanifest": return "application/json"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "svg": return "image/svg+xml"
        case "m4a", "mp4": return "audio/mp4"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}
