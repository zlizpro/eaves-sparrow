//
//  LyricsExport.swift
//  eavesparrow
//
//  歌词导出（方案 A + B）：
//   A. 旁挂 .lrc —— 保存为文件… / 保存到「本地歌词文件夹」/ 自动保存
//   B. 写入音乐文件 —— 当前曲目若为 Apple Music 本地文件，把歌词写进音频标签
//      （AudioTagWriter：MP3 USLT / M4A ©lyr / FLAC LYRICS）
//

import AppKit
import Defaults
import Foundation
import LyricsCore
import UniformTypeIdentifiers

enum LyricsExportError: LocalizedError {
    case noLyrics
    case noFolder
    case noTrackFile
    case protectedFile

    var errorDescription: String? {
        switch self {
        case .noLyrics:
            return "当前没有可用歌词"
        case .noFolder:
            return "还没有设置「本地 LRC 文件夹」（设置 → 歌词）"
        case .noTrackFile:
            return "当前播放的歌曲不是本地文件（流媒体 / Apple Music 订阅曲目拿不到文件路径），无法写入音频文件。可以改用「保存歌词为 .lrc…」"
        case .protectedFile:
            return "受保护的文件（.m4p / DRM）无法写入歌词标签"
        }
    }
}

@MainActor
enum LyricsExporter {

    // MARK: - LRC 文本

    /// 当前歌词的 LRC 文本（含 idTags 与 [tr] 译文附件行，可被 LyricsKit 原样读回）
    static func currentLRCText() -> String? {
        guard let lrc = LyricsManager.shared.lyrics else { return nil }
        let text = lrc.description
        return text.isEmpty ? nil : text
    }

    /// 建议文件名：`歌名 - 歌手.lrc`（去掉路径分隔符等）
    static func suggestedFileName() -> String {
        let lrc = LyricsManager.shared.lyrics
        var title = (lrc?.idTags[.title] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var artist = (lrc?.idTags[.artist] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = MusicManager.shared.songTitle }
        if artist.isEmpty { artist = MusicManager.shared.artistName }
        if title == "I'm Handsome" || title.isEmpty { title = "Lyrics" }
        return sanitize("\(title) - \(artist)") + ".lrc"
    }

    static func sanitize(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let parts = name.components(separatedBy: bad).filter { !$0.isEmpty }
        let s = parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Lyrics" : String(s.prefix(120))
    }

    // MARK: - A. 保存 .lrc

    /// 保存到设置里的「本地 LRC 文件夹」。返回写入的文件 URL（或错误）。
    @discardableResult
    static func saveToLocalFolder(silentIfExists: Bool = false) -> Result<URL, Error> {
        guard let text = currentLRCText() else { return .failure(LyricsExportError.noLyrics) }
        guard let folder = LyricsManager.localFolderURL() else { return .failure(LyricsExportError.noFolder) }
        let started = folder.startAccessingSecurityScopedResource()
        defer { if started { folder.stopAccessingSecurityScopedResource() } }

        let name = suggestedFileName()
        let url = folder.appendingPathComponent(name)
        if silentIfExists, FileManager.default.fileExists(atPath: url.path) {
            return .success(url)
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    /// 「保存歌词为 .lrc…」：NSSavePanel（取消返回 nil）
    static func saveAs() -> Result<URL, Error>? {
        guard let text = currentLRCText() else { return .failure(LyricsExportError.noLyrics) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFileName()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
        panel.title = "保存歌词"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    /// 自动保存（设置打开后每次拿到歌词时静默写一份，不覆盖已有同名文件）
    static func autoSaveToLocalFolder() {
        #if DEBUG
        NSLog("[lyrics-export] autoSave enabled=%d hasLyrics=%d hasBookmark=%d", Defaults[.lyricsAutoSaveToLocalFolder] ? 1 : 0, currentLRCText() != nil ? 1 : 0, Defaults[.lyricsLocalFolderBookmark].isEmpty ? 0 : 1)
        #endif
        guard Defaults[.lyricsAutoSaveToLocalFolder], currentLRCText() != nil else { return }
        let r = saveToLocalFolder(silentIfExists: true)
        #if DEBUG
        switch r {
        case .success(let url): NSLog("[lyrics-export] autoSave ok -> %@", url.path)
        case .failure(let e): NSLog("[lyrics-export] autoSave failed: %@", e.localizedDescription)
        }
        #endif
    }

    /// 保存 .lrc 到当前曲目所在文件夹（与音频文件同名，如 `Song.mp3` → `Song.lrc`）
    @discardableResult
    static func saveBesideTrack() -> Result<URL, Error> {
        guard let text = currentLRCText() else { return .failure(LyricsExportError.noLyrics) }
        guard let track = currentTrackFileURL() else { return .failure(LyricsExportError.noTrackFile) }
        let url = track.deletingPathExtension().appendingPathExtension("lrc")
        do {
            if (try? String(contentsOf: url, encoding: .utf8)) == text { return .success(url) }
            try text.write(to: url, atomically: true, encoding: .utf8)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    private static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }

    /// 歌词更新后自动执行（菜单栏/设置里的三个勾选项）：本地文件夹自动保存、歌曲同目录 .lrc、自动写入音频标签
    static func autoRunAfterLyricsLoaded() {
        autoSaveToLocalFolder()
        if Defaults[.lyricsAutoSaveBesideTrack] {
            let r = saveBesideTrack()
            #if DEBUG
            switch r {
            case .success(let url): NSLog("[lyrics-export] autoSaveBeside ok -> %@", url.path)
            case .failure(let e): NSLog("[lyrics-export] autoSaveBeside failed: %@", e.localizedDescription)
            }
            #endif
        }
        if Defaults[.lyricsAutoEmbedTag], let url = currentTrackFileURL(), let text = currentLRCText() {
            let sig = "\(url.path)#\(stableHash(text))"
            if UserDefaults.standard.string(forKey: "lyricsAutoEmbedLastSig") != sig {
                let r = embedLyrics(into: url)
                switch r {
                case .success(let msg):
                    UserDefaults.standard.set(sig, forKey: "lyricsAutoEmbedLastSig")
                    NSLog("[lyrics-export] autoEmbed ok: %@", msg)
                case .failure(let e):
                    NSLog("[lyrics-export] autoEmbed failed: %@", e.localizedDescription)
                }
            }
        }
    }

    // MARK: - B. 写入音乐文件

    /// 当前播放曲目的本地文件。仅 Apple Music（Music.app）能通过 AppleScript 拿 `location of current track`。
    static func currentTrackFileURL() -> URL? {
        guard let bid = MusicManager.shared.bundleIdentifier?.lowercased(), bid.contains("music") else { return nil }
        let script = """
        tell application "Music"
            try
                if player state is playing or player state is paused then
                    set loc to location of current track
                    if loc is missing value then return ""
                    return POSIX path of loc
                end if
            on error
                return ""
            end try
        end tell
        """
        guard let apple = NSAppleScript(source: script) else { return nil }
        var err: NSDictionary?
        let res = apple.executeAndReturnError(&err)
        let path = (res.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 把当前歌词写进当前曲目的音频文件标签；成功返回描述文案。
    static func embedIntoMusicFile() -> Result<String, Error> {
        guard let url = currentTrackFileURL() else { return .failure(LyricsExportError.noTrackFile) }
        return embedLyrics(into: url)
    }

    static var backupsFolderURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Backups", isDirectory: true)
    }

    static func revealBackupsFolder() {
        try? FileManager.default.createDirectory(at: backupsFolderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(backupsFolderURL)
    }

    /// 把当前歌词写进指定的本地音频文件（mp3 / m4a / flac）
    static func embedLyrics(into url: URL) -> Result<String, Error> {
        guard let text = currentLRCText() else { return .failure(LyricsExportError.noLyrics) }
        let ext = url.pathExtension.lowercased()
        if ext == "m4p" { return .failure(LyricsExportError.protectedFile) }
        guard AudioTagWriter.supportedExtensions.contains(ext) else {
            return .failure(AudioTagWriter.TagError.unsupportedFormat(ext))
        }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            return .failure(LyricsExportError.protectedFile)
        }
        // 写前备份：每个源文件只保留最近一份（固定名字，覆盖旧的）
        try? FileManager.default.createDirectory(at: backupsFolderURL, withIntermediateDirectories: true)
        let backup = backupsFolderURL.appendingPathComponent(
            "\(sanitize(url.deletingPathExtension().lastPathComponent)).\(ext).bak")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)

        do {
            let kind = try AudioTagWriter.embedLyrics(text, into: url)
            return .success("已把歌词写入 \(url.lastPathComponent)（\(kind)）")
        } catch {
            return .failure(error)
        }
    }

    // MARK: - 反馈弹窗

    static func showResultAlert(_ result: Result<String, Error>?, title: String) {
        guard let result else { return } // 用户取消
        let alert = NSAlert()
        switch result {
        case .success(let msg):
            alert.messageText = title
            alert.informativeText = msg
            alert.alertStyle = .informational
        case .failure(let err):
            alert.messageText = title
            alert.informativeText = err.localizedDescription
            alert.alertStyle = .warning
        }
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    // MARK: - 菜单动作（右键菜单 / 菜单栏共用）

    /// 保存为 .lrc…（弹保存面板）
    static func actionSaveAs() {
        guard let r = saveAs() else { return }
        showResultAlert(r.map { "已保存到 \($0.path)" }, title: "保存歌词")
    }

    /// 保存到本地歌词文件夹
    static func actionSaveToLocalFolder() {
        showResultAlert(saveToLocalFolder().map { "已保存到 \($0.path)" }, title: "保存歌词")
    }

    /// 写入当前曲目的音频文件；拿不到路径（流媒体/非 Music 播放器）时让用户选一个音频文件
    static func actionEmbedIntoMusicFile() {
        if currentLRCText() == nil {
            showResultAlert(.failure(LyricsExportError.noLyrics), title: "写入音乐文件")
            return
        }
        if let url = currentTrackFileURL() {
            showResultAlert(embedLyrics(into: url), title: "写入音乐文件")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.mp3, UTType.mpeg4Audio, UTType(filenameExtension: "flac")].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "写入歌词"
        panel.message = "当前曲目不是本地文件（或非 Music.app 播放）。选择要写入歌词的音频文件："
        guard panel.runModal() == .OK, let url = panel.url else { return }
        showResultAlert(embedLyrics(into: url), title: "写入音乐文件")
    }
}
