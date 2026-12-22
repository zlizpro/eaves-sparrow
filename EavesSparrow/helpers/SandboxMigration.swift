//
//  SandboxMigration.swift
//  eavesparrow
//
//  去沙盒（12-21 融合幕投前置）后的一次性数据迁移：
//  把旧容器（~/Library/Containers/com.zliz.eavesparrow/Data）里的偏好 plist 与
//  Application Support/eavesparrow（搁架、歌词缓存、收件箱）搬到非容器路径。
//  只搬运、不删除旧数据（留作回退）。
//

import Foundation

enum SandboxMigration {
    private static let markerKey = "eavesparrowMigratedOutOfSandbox"

    static func migrateIfNeeded() {
        let ud = UserDefaults.standard
        let force = ProcessInfo.processInfo.environment["EAVESSPARROW_FORCE_MIGRATE"] != nil
        guard force || !ud.bool(forKey: markerKey) else { return }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let containerData = home.appendingPathComponent("Library/Containers/com.zliz.eavesparrow/Data", isDirectory: true)
        guard fm.fileExists(atPath: containerData.path) else {
            // 新安装（没有旧容器）→ 直接打标
            ud.set(true, forKey: markerKey)
            return
        }

        // 1) 偏好：容器 plist → 标准 defaults（全部覆盖；@Default 包装器在 init 前会注册默认值，
        //    不能靠 object(forKey:) == nil 判断）
        let oldPrefs = containerData.appendingPathComponent("Library/Preferences/com.zliz.eavesparrow.plist")
        var copiedPrefs = 0
        if let dict = NSDictionary(contentsOf: oldPrefs) as? [String: Any] {
            for (k, v) in dict where k != markerKey {
                ud.set(v, forKey: k)
                copiedPrefs += 1
            }
        }

        // 2) Application Support/eavesparrow（搁架、歌词缓存、收件箱）
        let oldSupport = containerData.appendingPathComponent("Library/Application Support/eavesparrow", isDirectory: true)
        let newSupport = home.appendingPathComponent("Library/Application Support/EavesSparrow", isDirectory: true)
        var copiedSupport = false
        if fm.fileExists(atPath: oldSupport.path), !fm.fileExists(atPath: newSupport.path) {
            try? fm.createDirectory(at: newSupport.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.copyItem(at: oldSupport, to: newSupport)) != nil {
                copiedSupport = true
            }
        }

        ud.set(true, forKey: markerKey)
        ud.synchronize()
        #if DEBUG
        NSLog("[migrate] out-of-sandbox: prefs=%d support=%@", copiedPrefs, copiedSupport ? "yes" : "no")
        #endif
    }
}
