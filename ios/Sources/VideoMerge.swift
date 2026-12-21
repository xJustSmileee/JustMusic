import Foundation
import AVFoundation

// Fügt Bild und Ton von YouTube (zwei getrennte Dateien) ohne Qualitätsverlust zu einer MP4 zusammen.
// Ohne UIKit, damit es auch am Mac getestet werden kann.
enum VideoMerge {
    struct Failure: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    // YouTube-Dateien geben oft die doppelte Länge an (zweite Hälfte leer).
    // Die echte Länge steht im "sidx"-Block: Summe aller Abschnitte.
    static func realSeconds(_ url: URL) -> Double? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let d = try? fh.read(upToCount: 1_048_576) else { return nil }
        let b = [UInt8](d)
        func u32(_ o: Int) -> Int { (Int(b[o]) << 24) | (Int(b[o + 1]) << 16) | (Int(b[o + 2]) << 8) | Int(b[o + 3]) }
        var o = 0
        while o + 8 <= b.count {
            let size = u32(o)
            let type = String(bytes: b[(o + 4)..<(o + 8)], encoding: .ascii) ?? ""
            if size < 8 { return nil }
            if type == "sidx" {
                guard o + 40 <= b.count else { return nil }
                let version = b[o + 8]
                let scale = u32(o + 16)
                var q = o + 20 + (version == 0 ? 8 : 16) + 2
                let n = (Int(b[q]) << 8) | Int(b[q + 1])
                q += 2
                var sum = 0
                for _ in 0..<n {
                    if q + 12 > b.count { return nil }
                    sum += u32(q + 4)
                    q += 12
                }
                return scale > 0 && sum > 0 ? Double(sum) / Double(scale) : nil
            }
            o += size
        }
        return nil
    }

    static func merge(picture: URL, sound: URL, to dest: URL) async throws -> Double {
        let va = AVURLAsset(url: picture), aa = AVURLAsset(url: sound)
        guard let vt = try await va.loadTracks(withMediaType: .video).first,
              let at = try await aa.loadTracks(withMediaType: .audio).first else {
            throw Failure(text: "Video konnte nicht gelesen werden")
        }
        let vr = try await vt.load(.timeRange), ar = try await at.load(.timeRange)
        let vs = min(realSeconds(picture) ?? .infinity, vr.duration.seconds)
        let sec = min(realSeconds(sound) ?? .infinity, ar.duration.seconds)
        guard vs.isFinite, vs > 0, sec.isFinite, sec > 0 else { throw Failure(text: "Video hat keine Länge") }

        let comp = AVMutableComposition()
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure(text: "Video konnte nicht zusammengefügt werden")
        }
        try cv.insertTimeRange(CMTimeRange(start: vr.start, duration: CMTime(seconds: vs, preferredTimescale: 90_000)), of: vt, at: .zero)
        try ca.insertTimeRange(CMTimeRange(start: ar.start, duration: CMTime(seconds: sec, preferredTimescale: 90_000)), of: at, at: .zero)
        cv.preferredTransform = try await vt.load(.preferredTransform)

        try? FileManager.default.removeItem(at: dest)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure(text: "Video konnte nicht zusammengefügt werden")
        }
        ex.outputURL = dest
        ex.outputFileType = .mp4
        ex.shouldOptimizeForNetworkUse = false
        await ex.export()
        if ex.status != .completed { throw ex.error ?? Failure(text: "Video konnte nicht gespeichert werden") }
        return max(vs, sec)
    }
}
