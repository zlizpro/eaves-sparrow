import Foundation

/// One-time migration for the 0.3.2 internal rename (old MacastSwift paths → MacastNext).
enum LegacyMigration {
    static func run() {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let pairs = [
            (home + "/Library/Application Support/MacastSwift", home + "/Library/Application Support/Yanque/Cast"),
            (home + "/Library/Caches/com.zliz.macastswift", home + "/Library/Caches/com.zliz.macastnext"),
        ]
        for (old, new) in pairs where fm.fileExists(atPath: old) && !fm.fileExists(atPath: new) {
            try? fm.moveItem(atPath: old, toPath: new)
        }
    }
}
