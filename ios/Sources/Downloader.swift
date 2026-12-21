import Foundation
import UIKit
import WebKit
import AVFoundation
import YouTubeKit

// Lädt YouTube-Audio direkt in der App (statt Kurzbefehl + a-Shell).
// Bekommt dieselben Angaben wie früher jm.py:
//   https://www.youtube.com/watch?v=ID       -> einen Song laden
//   https://www.youtube.com/playlist?list=ID -> ganze Playlist (+ list_ID.json mit der Reihenfolge)
//   have:ID,ID,…                             -> diese Songs hat die App schon
//   dates:ID,ID,…                            -> nur das YouTube-Datum nachschauen
// Ergebnis: Dateien im Ordner "dl" (ID.m4a, list_….json, dates_….txt), die Web-App holt sie
// über justmusic://localhost/dl/… ab – genau wie früher das Abholen-Paket.
final class Downloader {
    static let dir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("dl", isDirectory: true)

    // Fertige Videos: videos/ID.mp4 (bleiben in der App, siehe App.swift "videoPlay")
    static let videoDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("videos", isDirectory: true)
    static func videoFile(_ id: String) -> URL? {
        guard id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return videoDir.appendingPathComponent("\(id).mp4")
    }

    weak var web: WKWebView?
    private(set) var running = false

    private let idRx = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{11}$")
    private let watchRx = try! NSRegularExpression(pattern: "^https://www\\.youtube\\.com/watch\\?v=([A-Za-z0-9_-]{11})$")
    private let listRx = try! NSRegularExpression(pattern: "^https://www\\.youtube\\.com/playlist\\?list=([A-Za-z0-9_-]{10,64})$")

    private let headers = [
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
        "Accept-Language": "de-DE,de;q=0.9,en;q=0.8",
        "Cookie": "SOCS=CAI; CONSENT=YES+cb"
    ]

    func start(_ args: [String]) -> Bool {
        if running { return false }
        running = true
        Task {
            await self.run(args)
            self.running = false
        }
        return true
    }

    static func clear() {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Ablauf

    private func run(_ args: [String]) async {
        let bg = await BgTask()
        await MainActor.run { bg.begin() }
        defer { Task { @MainActor in bg.end() } }
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)

        var have = Set<String>()
        var dateIds: [String] = []
        for a in args {
            if a.hasPrefix("have:") { have.formUnion(validIds(String(a.dropFirst(5)))) }
            if a.hasPrefix("dates:") { dateIds += validIds(String(a.dropFirst(6))) }
        }

        var videos: [String] = []
        var files: [String] = []
        let asVideo = args.contains("mp4")
        var finished: [[String: Any]] = []
        var failed = 0
        for a in args {
            if let id = match(watchRx, a) {
                if !videos.contains(id) { videos.append(id) }
            } else if let listId = match(listRx, a) {
                await emit(["type": "status", "text": "Lese Playlist …"])
                if let (title, ids) = await readPlaylist(listId), !ids.isEmpty {
                    let name = "list_\(listId).json"
                    let json: [String: Any] = ["list": listId, "title": title, "ids": ids]
                    if !asVideo, let d = try? JSONSerialization.data(withJSONObject: json) {
                        try? d.write(to: Self.dir.appendingPathComponent(name))
                        files.append(name)
                    }
                    for id in ids where !have.contains(id) && !videos.contains(id) { videos.append(id) }
                    have.formUnion(ids)
                } else {
                    failed += 1
                    await emit(["type": "error", "text": "Playlist konnte nicht gelesen werden"])
                }
            }
        }

        var dates: [String] = []
        for (i, id) in videos.enumerated() {
            await emit(["type": "progress", "done": i, "total": videos.count, "id": id])
            do {
                if asVideo {
                    finished.append(try await downloadVideo(id) { pct in
                        Task { await self.emit(["type": "pct", "pct": pct]) }
                    })
                    continue
                }
                try await downloadAudio(id) { pct in
                    Task { await self.emit(["type": "pct", "pct": pct]) }
                }
                files.append("\(id).m4a")
            } catch {
                failed += 1
                await emit(["type": "error", "id": id, "text": "\(error)"])
                if asVideo { continue }
            }
            if let d = await uploadDate(id) { dates.append("\(id) \(d)") }
        }
        for id in dateIds {
            await emit(["type": "status", "text": "Schaue Jahre nach …"])
            if let d = await uploadDate(id) { dates.append("\(id) \(d)") }
        }
        if !dates.isEmpty || !dateIds.isEmpty {
            let name = "dates_\(Int(Date().timeIntervalSince1970 * 1000)).txt"
            try? (dates.joined(separator: "\n") + "\n").write(to: Self.dir.appendingPathComponent(name),
                                                                atomically: true, encoding: .utf8)
            files.append(name)
        }
        await emit(["type": "finished", "files": files, "videos": finished, "failed": failed, "total": videos.count])
    }

    // MARK: - Audio laden

    private func downloadAudio(_ id: String, progress: @escaping (Double) -> Void) async throws {
        let streams = try await YouTube(videoID: id, methods: [.local, .remote]).streams
        guard let stream = streams.filterAudioOnly()
            .filter({ $0.fileExtension == .m4a })
            .highestAudioBitrateStream() else {
            throw NSError(domain: "JustMusic", code: 1, userInfo: [NSLocalizedDescriptionKey: "Kein Audio gefunden"])
        }
        try await fetch(stream, to: Self.dir.appendingPathComponent("\(id).m4a"), progress: progress)
    }

    // Video (H.264, höchstens 720p). YouTube liefert Bild und Ton getrennt – danach zusammenfügen.
    private func downloadVideo(_ id: String, progress: @escaping (Double) -> Void) async throws -> [String: Any] {
        let fm = FileManager.default
        let picture = Self.dir.appendingPathComponent("\(id)-bild.mp4")
        let sound = Self.dir.appendingPathComponent("\(id)-ton.m4a")
        let ready = Self.dir.appendingPathComponent("\(id)-fertig.mp4")
        defer { for u in [picture, sound, ready] { try? fm.removeItem(at: u) } }
        guard let dest = Self.videoFile(id) else { throw VideoMerge.Failure(text: "Ungültiges Video") }

        let streams = try await YouTube(videoID: id, methods: [.local, .remote]).streams
        let best = streams.filter {
            $0.includesVideoTrack && !$0.includesAudioTrack && $0.fileExtension == .mp4 &&
            $0.videoCodec == VideoCodec.BaseCodec.avc1 && ($0.videoResolution ?? 9999) <= 720
        }.max { ($0.videoResolution ?? 0, $0.bitrate ?? 0) < ($1.videoResolution ?? 0, $1.bitrate ?? 0) }
        let audio = streams.filterAudioOnly().filter({ $0.fileExtension == .m4a }).highestAudioBitrateStream()

        var seconds: Double
        if let best = best, let audio = audio {
            try await fetch(best, to: picture) { progress($0 * 0.9) }
            try await fetch(audio, to: sound) { progress(0.9 + $0 * 0.08) }
            seconds = try await VideoMerge.merge(picture: picture, sound: sound, to: ready)
        } else if let full = streams.filter({ $0.includesVideoAndAudioTrack && $0.fileExtension == .mp4 })
            .max(by: { ($0.videoResolution ?? 0) < ($1.videoResolution ?? 0) }) {
            try await fetch(full, to: ready) { progress($0 * 0.98) }
            seconds = (try? await AVURLAsset(url: ready).load(.duration).seconds) ?? 0
        } else {
            throw VideoMerge.Failure(text: "Kein Video gefunden")
        }
        if !seconds.isFinite { seconds = 0 }
        try fm.createDirectory(at: Self.videoDir, withIntermediateDirectories: true)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: ready, to: dest)
        // Videos kann man neu laden – nicht ins iCloud-Backup
        var u = dest; var rv = URLResourceValues(); rv.isExcludedFromBackup = true; try? u.setResourceValues(rv)
        let size = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return ["id": id, "dur": seconds, "size": size]
    }

    private func fetch(_ stream: YouTubeKit.Stream, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        try await stream.waitUntilAvailable()
        let part = dest.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        FileManager.default.createFile(atPath: part.path, contents: nil)
        let fh = try FileHandle(forWritingTo: part)
        defer { try? fh.close() }

        // In Stücken laden – große Einzel-Anfragen bremst YouTube stark aus
        let chunk: Int64 = 9_000_000
        var offset: Int64 = 0
        var total: Int64? = nil
        var tries = 0
        while total == nil || offset < total! {
            var req = URLRequest(url: stream.url)
            req.timeoutInterval = 60
            req.setValue("bytes=\(offset)-\(offset + chunk - 1)", forHTTPHeaderField: "Range")
            let data: Data
            let resp: URLResponse
            do {
                (data, resp) = try await URLSession.shared.data(for: req)
            } catch {
                tries += 1
                if tries > 4 { throw error }
                try await Task.sleep(nanoseconds: UInt64(tries) * 1_500_000_000)
                continue
            }
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 || http.statusCode == 206 else {
                throw NSError(domain: "JustMusic", code: (resp as? HTTPURLResponse)?.statusCode ?? 2,
                              userInfo: [NSLocalizedDescriptionKey: "YouTube hat den Download abgelehnt"])
            }
            if data.isEmpty { break }
            tries = 0
            try fh.seekToEnd()
            try fh.write(contentsOf: data)
            offset += Int64(data.count)
            if http.statusCode == 200 { total = offset; break }
            if let cr = http.value(forHTTPHeaderField: "Content-Range"),
               let last = cr.split(separator: "/").last, let t = Int64(last) {
                total = t
            }
            progress(total.map { Double(offset) / Double(max($0, 1)) } ?? 0)
        }
        guard offset > 10_000 else {
            throw NSError(domain: "JustMusic", code: 3, userInfo: [NSLocalizedDescriptionKey: "Download unvollständig"])
        }
        try? fh.close()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: part, to: dest)
    }

    // MARK: - Playlist und Datum von der YouTube-Seite

    private func page(_ url: String) async -> String? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 30
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func readPlaylist(_ listId: String) async -> (String, [String])? {
        guard let html = await page("https://www.youtube.com/playlist?list=\(listId)&hl=de") else { return nil }
        var ids: [String] = []
        for m in allMatches("\"playlistVideoRenderer\":\\{\"videoId\":\"([A-Za-z0-9_-]{11})\"", html) where !ids.contains(m) {
            ids.append(m)
        }
        if ids.isEmpty {
            // Neueres Seitenformat: Videos mit Position in der Playlist
            var byIndex: [(Int, String)] = []
            let rx = try! NSRegularExpression(pattern:
                "\"videoId\":\"([A-Za-z0-9_-]{11})\",\"playlistId\":\"\(NSRegularExpression.escapedPattern(for: listId))\",\"index\":(\\d+)")
            for r in rx.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let a = Range(r.range(at: 1), in: html), let b = Range(r.range(at: 2), in: html), let i = Int(html[b]) {
                    byIndex.append((i, String(html[a])))
                }
            }
            for (_, id) in byIndex.sorted(by: { $0.0 < $1.0 }) where !ids.contains(id) { ids.append(id) }
        }
        var title = allMatches("<meta property=\"og:title\" content=\"([^\"]*)\"", html).first ?? ""
        title = title.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
        return (title, ids)
    }

    private func uploadDate(_ id: String) async -> String? {
        guard let html = await page("https://www.youtube.com/watch?v=\(id)&hl=de") else { return nil }
        for key in ["uploadDate", "publishDate"] {
            let rx = try! NSRegularExpression(pattern: "\"\(key)\":\"(\\d{4})-(\\d{2})-(\\d{2})")
            if let r = rx.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let y = Range(r.range(at: 1), in: html), let m = Range(r.range(at: 2), in: html),
               let d = Range(r.range(at: 3), in: html) {
                return "\(html[y])\(html[m])\(html[d])"
            }
        }
        return nil
    }

    // MARK: - Hilfen

    @MainActor private func emitMain(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.jmNativeEvent && window.jmNativeEvent(\(s))", completionHandler: nil)
    }

    private func emit(_ obj: [String: Any]) async {
        await MainActor.run { self.emitMain(obj) }
    }

    private func validIds(_ s: String) -> [String] {
        s.split(separator: ",").map(String.init).filter { isId($0) }
    }

    private func isId(_ s: String) -> Bool {
        idRx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private func match(_ rx: NSRegularExpression, _ s: String) -> String? {
        guard let r = rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let g = Range(r.range(at: 1), in: s) else { return nil }
        return String(s[g])
    }

    private func allMatches(_ pattern: String, _ s: String) -> [String] {
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return [] }
        return rx.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Range($0.range(at: 1), in: s).map { String(s[$0]) }
        }
    }
}

// Hintergrundzeit für Downloads: wird beendet, bevor iOS die Zeit abschneidet
@MainActor final class BgTask {
    private var id: UIBackgroundTaskIdentifier = .invalid
    func begin() {
        id = UIApplication.shared.beginBackgroundTask(withName: "JustMusic-Download") { [weak self] in self?.end() }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id); id = .invalid
    }
}
