import Foundation
import AppKit

/// Headless mode (`幕投 --cli`), the equivalent of Macast's `macast-cli`:
/// runs the HTTP/SSDP/DLNA/NVA services + playback engine without the menu bar app.
enum CLIRunner {
    static var signalSources: [DispatchSourceSignal] = []

    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        printVersionBanner()

        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler {
                Log.shared.info("CLI signal \(sig) → cleanup & exit")
                MainActor.assumeIsolated { AppModel.shared.stopSync() }
                print("\n\(AppIdentity.name) CLI stopped")
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }

        Task { @MainActor in
            AppModel.shared.startIfNeeded()
        }
        app.run()
        exit(0)
    }

    private static func printVersionBanner() {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.8.1"
        let s = SettingsStore.shared.settings
        print("\(AppIdentity.name) \(v) — headless (--cli)")
        print("settings: \(SettingsStore.shared.path.path)")
        print("name: \(s.friendlyName) · player: \(s.player) · port: \(s.port == 0 ? "auto" : String(s.port)) · NVA: \(s.nvaEnabled) · Cast: \(s.castEnabled)")
        print("Ctrl+C to stop")
        fflush(stdout)
    }
}
