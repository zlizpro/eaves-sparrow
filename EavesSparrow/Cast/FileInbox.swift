import Foundation

/// Shared "files inbox" for received files: `~/Library/Application Support/EavesSparrow/Inbox/<date>/`.
/// Used by the LocalSend receiver (LocalSendService) and the web upload page (Router /api/files/upload).
enum FileInbox {
    static var dir: URL {
        // [eavesparrow] 与扫码网页传共用收件箱：Application Support/EavesSparrow/Inbox/<date>/
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Inbox", isDirectory: true)
            .appendingPathComponent(df.string(from: Date()), isDirectory: true)
    }

    static func ensureDir() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Sanitize an untrusted file name: no directories, no control chars.
    static func sanitize(_ name: String) -> String {
        var n = (name as NSString).lastPathComponent
        n = n.replacingOccurrences(of: "/", with: "_")
             .replacingOccurrences(of: ":", with: "_")
             .replacingOccurrences(of: "\0", with: "")
        n = n.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty || n == "." || n == ".." { n = "file" }
        if n.count > 200 { n = String(n.prefix(200)) }
        return n
    }

    /// Unique destination: "photo.jpg", "photo (1).jpg", …
    static func uniqueURL(for fileName: String) -> URL {
        ensureDir()
        let clean = sanitize(fileName)
        let base = (clean as NSString).deletingPathExtension
        let ext = (clean as NSString).pathExtension
        var candidate = dir.appendingPathComponent(clean)
        var i = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nm = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            candidate = dir.appendingPathComponent(nm)
            i += 1
        }
        return candidate
    }

    /// Persist a request body (inline Data, or a streamed temp file from HTTPServer) as `dest`.
    static func save(body: Data, bodyFile: URL?, to dest: URL) -> Bool {
        ensureDir()
        do {
            if let bf = bodyFile {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.moveItem(at: bf, to: dest)
            } else {
                try body.write(to: dest, options: .atomic)
            }
            return true
        } catch {
            Log.shared.error("file save failed \(dest.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }
}
