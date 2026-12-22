import Foundation

/// User-provided mpv Lua scripts (`~/Library/Application Support/EavesSparrow/Cast/scripts/*.lua`).
/// Macast passed `<base>/scripts/*.lua` to mpv as `--script=…`; we read the same folder from
/// our config directory instead of the app bundle.
enum UserScripts {
    static var dir: URL {
        let d = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast/scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func luaFiles() -> [String] {
        let d = dir
        let names = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
        return names.filter { $0.hasSuffix(".lua") }.sorted().map { d.appendingPathComponent($0).path }
    }
}
