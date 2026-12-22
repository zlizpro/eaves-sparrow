import Foundation

struct AudioEntry: Codable, Equatable, Identifiable {
    var id: String { file }
    var file: String
    var title: String
    var artist: String
    var album: String
    var uri: String
    var ts: Double
}

/// Local cache of cast DLNA audio (played history) — enables 上一首 / 下一首 in the audio window.
/// Phones push one track at a time with one-shot URLs (HarmonyOS: `…/local/<session>/0/<n>.mp3`;
/// other indexes 404) and never send Next / SetNextAVTransportURI, so the receiver can only step
/// between tracks it has already downloaded.
final class AudioCache {
    static let shared = AudioCache()

    let dir: URL
    private let indexURL: URL
    private let maxFiles = 40
    private var entries: [AudioEntry] = []
    private let queue = DispatchQueue(label: "MacastNext.audioCache")

    private init() {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast", isDirectory: true)
        dir = base.appendingPathComponent("audiocache", isDirectory: true)
        indexURL = dir.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        entries = AudioCache.readIndex(indexURL, dir: dir)
    }

    private static func readIndex(_ url: URL, dir: URL) -> [AudioEntry] {
        guard let data = try? Data(contentsOf: url),
              let arr = try? JSONDecoder().decode([AudioEntry].self, from: data) else { return [] }
        return arr.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.file).path) }
    }

    /// Call on the background `queue` only.
    private func writeIndexLocked() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: indexURL, options: .atomic) }
    }

    var list: [AudioEntry] { queue.sync { entries } }

    func path(for e: AudioEntry) -> URL { dir.appendingPathComponent(e.file) }

    func index(ofURI uri: String) -> Int? {
        queue.sync { entries.firstIndex(where: { $0.uri == uri }) }
    }

    /// Download a cast audio stream into the cache (one-shot URL → keep a local copy for history).
    /// `onAdded` runs on the main queue with the new (or already cached) entry and its index.
    func enqueue(uri: String, title: String, artist: String, album: String,
                 onAdded: @escaping (AudioEntry, Int) -> Void) {
        guard let url = URL(string: uri), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            if let i = self.entries.firstIndex(where: { $0.uri == uri }),
               FileManager.default.fileExists(atPath: self.path(for: self.entries[i]).path) {
                let e = self.entries[i]
                DispatchQueue.main.async { onAdded(e, i) }
                return
            }
            var ext = url.pathExtension.lowercased()
            if ext.isEmpty || ext.count > 5 { ext = "mp3" }
            var req = URLRequest(url: url)
            req.timeoutInterval = 60
            URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
                guard let self = self else { return }
                self.queue.async {
                    guard let data = data, data.count > 1024 else {
                        Log.shared.info("audio cache: download failed \(uri) err=\(err?.localizedDescription ?? "empty")")
                        return
                    }
                    if let mime = resp?.mimeType?.lowercased(), mime.contains("html") || mime.contains("text") {
                        Log.shared.info("audio cache: not audio (mime=\(mime)) \(uri)")
                        return
                    }
                    let stamp = AudioCache.stamp()
                    let name = "\(stamp)-\(String(UInt32.random(in: 0...UInt32.max), radix: 16)).\(ext)"
                    do {
                        try data.write(to: self.dir.appendingPathComponent(name), options: .atomic)
                    } catch {
                        Log.shared.info("audio cache: write failed \(name) \(error.localizedDescription)")
                        return
                    }
                    let ts = Date().timeIntervalSince1970
                    let entry = AudioEntry(file: name, title: title, artist: artist, album: album,
                                           uri: uri, ts: ts)
                    self.entries.append(entry)
                    self.trimLocked()
                    self.writeIndexLocked()
                    let idx = self.entries.count - 1
                    Log.shared.info("audio cache: saved \(name) (\(data.count) B) title=\(title) idx=\(idx)")
                    DispatchQueue.main.async { onAdded(entry, idx) }
                }
            }.resume()
        }
    }

    private func trimLocked() {
        while entries.count > maxFiles {
            let old = entries.removeFirst()
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(old.file))
        }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f.string(from: Date())
    }
}
