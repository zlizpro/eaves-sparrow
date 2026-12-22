import Foundation

/// Cache of cast photos + the local slideshow list.
///
/// DLNA photo casts from phones are one-shot URLs (e.g. HarmonyOS 图库:
/// `http://<phone>:49152/upnp/service/local/<session>/0/<n>.jpg` — the next/previous numbers
/// 404 as soon as the phone moves on, and the phone never sends Next/Previous/
/// SetNextAVTransportURI). So the receiver can only offer 上一张 / 下一张 / 自动轮播 over the
/// photos it has already seen: every image cast is downloaded into `castcache/` the moment it
/// arrives (file name order = time order, newest last).
final class PhotoCache {
    static let shared = PhotoCache()

    let dir: URL
    private let maxFiles = 200
    /// uri → cached local file (so re-casting the same photo URL shows the cached copy at once)
    private var localByURI: [String: URL] = [:]
    private let queue = DispatchQueue(label: "MacastNext.photoCache")
    private static let imageExts: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif", "tif", "tiff"]

    private init() {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast", isDirectory: true)
        dir = base.appendingPathComponent("castcache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Heuristic: is this cast item an image (by URL extension or DIDL metadata mime/class)?
    static func isImageLike(uri: String, meta: String) -> Bool {
        let u = uri.lowercased()
        let path = u.split(separator: "?").first.map(String.init) ?? u
        if let ext = path.split(separator: ".").last.map(String.init), imageExts.contains(ext) { return true }
        let m = meta.lowercased()
        return m.contains("image/") || m.contains("imageitem")
    }

    /// Cached photos sorted by name (chronological order, newest last).
    func files() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names
            .filter { n in n.split(separator: ".").last.map { PhotoCache.imageExts.contains(String($0).lowercased()) } ?? false }
            .sorted()
            .map { dir.appendingPathComponent($0) }
    }

    /// Download the image behind `uri` (called for every cast SetAVTransportURI).
    /// `onAdded` is called on the main queue with the local file — only when the item really is
    /// an image (HTTP mime or magic bytes). `onFailed` is called on the main queue when the
    /// download did not yield an image, so the caller can fall back to letting the engine pull
    /// the URL itself. Non-image casts are ignored.
    func enqueue(uri: String, meta: String, onAdded: @escaping (URL) -> Void, onFailed: @escaping (String) -> Void) {
        guard PhotoCache.isImageLike(uri: uri, meta: meta), let url = URL(string: uri) else { return }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            // Same photo URL cast again (a phone re-casting the same item, e.g. after 断开→重投):
            // don't re-download, but DO deliver the cached file again so it gets displayed —
            // silently skipping here left a re-cast photo with no window and no reaction.
            if let existing = self.localByURI[uri], FileManager.default.fileExists(atPath: existing.path) {
                Log.shared.info("photo cache: hit \(existing.lastPathComponent) for re-cast \(uri)")
                DispatchQueue.main.async { onAdded(existing) }
                return
            }
            var req = URLRequest(url: url, timeoutInterval: 25)
            req.setValue("image/*", forHTTPHeaderField: "Accept")
            URLSession.shared.dataTask(with: req) { data, resp, err in
                guard let data = data, !data.isEmpty else {
                    Log.shared.error("photo cache: download failed \(uri): \(err?.localizedDescription ?? "empty")")
                    DispatchQueue.main.async { onFailed(uri) }
                    return
                }
                let mime = ((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                guard mime.hasPrefix("image/") || PhotoCache.looksLikeImage(data) else {
                    Log.shared.info("photo cache: not an image (mime=\(mime)) — falling back to direct load")
                    DispatchQueue.main.async { onFailed(uri) }
                    return
                }
                guard let local = self.save(data: data, mime: mime, source: url) else {
                    DispatchQueue.main.async { onFailed(uri) }
                    return
                }
                self.queue.async {
                    if self.localByURI.count > 200 { self.localByURI.removeAll() }
                    self.localByURI[uri] = local
                }
                Log.shared.info("photo cache: saved \(local.lastPathComponent) (\(data.count) B)")
                DispatchQueue.main.async { onAdded(local) }
            }.resume()
        }
    }

    private static func looksLikeImage(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(12))
        if b.count >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return true }                 // JPEG
        if b.count >= 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return true } // PNG
        if b.count >= 4 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 { return true }                  // GIF
        if b.count >= 2 && b[0] == 0x42 && b[1] == 0x4D { return true }                                  // BMP
        if b.count >= 12 && b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45 { return true } // WEBP
        return false
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }()

    private func save(data: Data, mime: String, source: URL) -> URL? {
        let ext: String
        if mime.contains("png") { ext = "png" }
        else if mime.contains("gif") { ext = "gif" }
        else if mime.contains("webp") { ext = "webp" }
        else if mime.contains("bmp") { ext = "bmp" }
        else if mime.contains("hei") { ext = "heic" }
        else {
            let p = source.pathExtension.lowercased()
            ext = PhotoCache.imageExts.contains(p) ? p : "jpg"
        }
        var h: UInt64 = 1469598103934665603
        for byte in data.prefix(4096) { h = (h ^ UInt64(byte)) &* 1099511628211 }
        let name = PhotoCache.stampFormatter.string(from: Date()) + "-" + String(format: "%08x", UInt32(truncatingIfNeeded: h)) + "." + ext
        let dst = dir.appendingPathComponent(name)
        do {
            try data.write(to: dst, options: .atomic)
        } catch {
            Log.shared.error("photo cache: write failed: \(error.localizedDescription)")
            return nil
        }
        prune()
        return dst
    }

    private func prune() {
        let list = files()
        if list.count > maxFiles {
            for f in list.prefix(list.count - maxFiles) { try? FileManager.default.removeItem(at: f) }
        }
    }
}
