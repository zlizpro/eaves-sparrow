import Foundation

struct LiveChannel: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: String
}

/// User-editable live channel list, stored as a standard M3U/M3U8 playlist at
/// `~/Library/Application Support/EavesSparrow/Cast/live.m3u8` (Macast Live Renderer equivalent).
enum LivePlaylist {
    static var fileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("live.m3u8")
    }

    /// Parse `#EXTINF:... ,Title` + next line URL. Also tolerates `#EXTINF:-1 ,Title`.
    static func parse(_ text: String) -> [LiveChannel] {
        var out: [LiveChannel] = []
        var pendingTitle: String?
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                if let comma = line.lastIndex(of: ",") {
                    let t = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                    pendingTitle = t.isEmpty ? "未命名频道" : t
                } else {
                    pendingTitle = "未命名频道"
                }
                continue
            }
            if line.hasPrefix("#") { continue }
            let low = line.lowercased()
            guard low.hasPrefix("http") || low.hasPrefix("rtmp") || low.hasPrefix("rtsp")
                    || low.hasPrefix("udp:") || low.hasPrefix("rtp:") || low.hasPrefix("file:") else { continue }
            let title = pendingTitle ?? URL(string: line)?.lastPathComponent ?? line
            out.append(LiveChannel(id: "\(out.count):\(line)", title: title, url: line))
            pendingTitle = nil
        }
        return out
    }

    static func loadChannels() -> [LiveChannel] {
        ensureFile()
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        return parse(text)
    }

    static func ensureFile() {
        let url = fileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? defaultTemplate.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static let defaultTemplate = """
    #EXTM3U
    # 直播列表（M3U8）：每行 `#EXTINF:-1,频道名`，下一行写播放地址（http/https m3u8 / rtmp / rtsp 等）
    # 保存后在菜单栏 📺 把「播放器」选成「直播列表」，即可点选频道投到本机播放。
    # 例：
    # #EXTINF:-1,测试视频
    # http://127.0.0.1:18080/test.mp4

    """
}
