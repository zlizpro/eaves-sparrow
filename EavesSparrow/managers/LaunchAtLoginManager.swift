import Foundation
import ServiceManagement

/// 「登录时启动」（设置 → 通用 → 登录时启动）
/// 优先用官方 SMAppService；如果系统拒绝（例如 ad-hoc 签名的 App），退回 LaunchAgent plist
/// （~/Library/LaunchAgents/com.zliz.eavesparrow.login.plist → /usr/bin/open -g -a <App>）。
enum LaunchAtLoginManager {
    static let agentLabel = "com.zliz.eavesparrow.login"

    static var agentPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    /// 当前是否已开启（SMAppService 生效，或 LaunchAgent 存在）
    static var isEnabled: Bool {
        if SMAppService.mainApp.status == .enabled { return true }
        return FileManager.default.fileExists(atPath: agentPlistURL.path)
    }

    /// 开启/关闭；返回是否成功
    @discardableResult
    static func setEnabled(_ on: Bool) -> Bool {
        if on {
            if SMAppService.mainApp.status == .enabled { return true }
            do {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .enabled {
                    Log.shared.info("login item: SMAppService registered")
                    return true
                }
                Log.shared.error("login item: SMAppService status=\(SMAppService.mainApp.status.rawValue) after register")
            } catch {
                Log.shared.error("login item: SMAppService register failed: \(error.localizedDescription) — falling back to LaunchAgent")
            }
            return installLaunchAgent()
        } else {
            if SMAppService.mainApp.status != .notRegistered {
                try? SMAppService.mainApp.unregister()
            }
            return removeLaunchAgent()
        }
    }

    private static func installLaunchAgent() -> Bool {
        let appPath = Bundle.main.bundlePath
        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": ["/usr/bin/open", "-g", "-a", appPath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
        ]
        do {
            let dir = agentPlistURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agentPlistURL, options: .atomic)
            Log.shared.info("login item: LaunchAgent installed \(agentPlistURL.path) (app=\(appPath))")
            return true
        } catch {
            Log.shared.error("login item: LaunchAgent install failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func removeLaunchAgent() -> Bool {
        if FileManager.default.fileExists(atPath: agentPlistURL.path) {
            bootout()
            try? FileManager.default.removeItem(at: agentPlistURL)
            Log.shared.info("login item: LaunchAgent removed")
        }
        return true
    }

    /// 卸载 launchd 里已加载的任务（若存在）
    private static func bootout() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["bootout", "gui/\(getuid())/\(agentLabel)"]
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }
}
