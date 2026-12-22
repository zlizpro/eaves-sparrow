import Foundation

/// 技术名迁移：Yanque → EavesSparrow（bundle id com.zliz.yanque → com.zliz.eavesparrow）
/// 启动最早时机跑一次（幂等，靠 marker key 记住）：
/// 1. 把旧的 `~/Library/Application Support/Yanque` 整目录搬到 `…/EavesSparrow`（保留 Cast/live.m3u8、Clipboard、Inbox、Shelf、Lyrics…）
/// 2. 把旧偏好域 `com.zliz.yanque` 里新域缺失的键拷过来
/// 3. 旧的登录项 LaunchAgent（com.zliz.yanque.login）卸载删除，并在新 label 下重装（原来开着的继续开着）
enum BrandMigration {
    private static let markerKey = "brandMigrationV2EavesSparrowDone"

    static func runIfNeeded() {
        let d = UserDefaults.standard
        if d.bool(forKey: markerKey) { return }

        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let oldDir = support.appendingPathComponent("Yanque", isDirectory: true)
        let newDir = support.appendingPathComponent("EavesSparrow", isDirectory: true)

        // 1) 数据目录
        if fm.fileExists(atPath: oldDir.path) {
            if !fm.fileExists(atPath: newDir.path) {
                do {
                    try fm.moveItem(at: oldDir, to: newDir)
                    Log.shared.info("brand migration: moved Application Support/Yanque → EavesSparrow")
                } catch {
                    Log.shared.error("brand migration: move Application Support failed: \(error.localizedDescription)")
                }
            } else if let items = try? fm.contentsOfDirectory(at: oldDir, includingPropertiesForKeys: nil) {
                var moved = 0
                for item in items {
                    let dst = newDir.appendingPathComponent(item.lastPathComponent)
                    if !fm.fileExists(atPath: dst.path) {
                        if (try? fm.moveItem(at: item, to: dst)) != nil { moved += 1 }
                    }
                }
                Log.shared.info("brand migration: merged \(moved) item(s) from Application Support/Yanque")
            }
        }

        // 2) 偏好域（只补新域没有的键）
        if let oldDomain = d.persistentDomain(forName: "com.zliz.yanque") {
            var copied = 0
            for (k, v) in oldDomain where d.object(forKey: k) == nil {
                d.set(v, forKey: k)
                copied += 1
            }
            Log.shared.info("brand migration: copied \(copied)/\(oldDomain.count) preference key(s) from com.zliz.yanque")
        }

        // 3) 旧登录项
        let oldAgent = home.appendingPathComponent("Library/LaunchAgents/com.zliz.yanque.login.plist")
        if fm.fileExists(atPath: oldAgent.path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootout", "gui/\(getuid())/com.zliz.yanque.login"]
            p.standardError = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            try? fm.removeItem(at: oldAgent)
            let ok = LaunchAtLoginManager.setEnabled(true)
            Log.shared.info("brand migration: login agent moved to \(LaunchAtLoginManager.agentLabel) (enabled=\(ok))")
        }

        d.set(true, forKey: markerKey)
        d.synchronize()
    }
}
