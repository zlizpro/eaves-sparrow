import Foundation

/// AirPlay / screen-mirroring receiver via **UxPlay** (open-source AirPlay2 mirror + audio server,
/// GPLv3 — https://github.com/FDH2/UxPlay), run as a sidecar process like cast-receiver.
///
/// UxPlay is NOT bundled in the app: it ships as an optional component (UxPlay.app built by
/// `Scripts/package_uxplay.py`, published as `UxPlay-1.73.7-macOS-arm64.zip`) and is installed
/// on demand into `~/Library/Application Support/Yanque/Cast/UxPlay.app`.
final class AirPlayService {
    private var proc: Process?
    private(set) var running = false
    private var desiredName: String?              // non-nil while AirPlay should be running
    private var restartItem: DispatchWorkItem?
    private var recentExits: [Date] = []

    /// Optional component location: ~/Library/Application Support/Yanque/Cast/UxPlay.app
    static var helperAppURL: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Yanque/Cast/UxPlay.app")
    }
    static let helperZipName = "UxPlay-1.73.7-macOS-arm64.zip"
    /// Downloads the latest release's optional UxPlay asset (GitHub redirects `latest/download/…`).
    static var downloadURL: URL {
        URL(string: "https://github.com/zlizpro/MacastNext/releases/latest/download/\(helperZipName)")!
    }

    static func resolveBinary() -> String? {
        let bin = helperAppURL.appendingPathComponent("Contents/MacOS/uxplay").path
        return FileManager.default.isExecutableFile(atPath: bin) ? bin : nil
    }

    /// Download + unzip the optional UxPlay.app into Application Support.
    /// Progress / completion callbacks are on the main queue.
    static func install(progress: @escaping (String) -> Void, completion: @escaping (Bool, String?) -> Void) {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("macastnext-uxplay-install", isDirectory: true)
        try? fm.removeItem(at: tmpDir)
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let zipURL = tmpDir.appendingPathComponent(helperZipName)
        Log.shared.info("UxPlay optional install: downloading \(downloadURL.absoluteString)")
        DispatchQueue.main.async { progress(L.t("正在下载 UxPlay…", "Downloading UxPlay…")) }
        URLSession.shared.downloadTask(with: downloadURL) { tmpFile, resp, err in
            guard let tmpFile = tmpFile else {
                DispatchQueue.main.async { completion(false, err?.localizedDescription ?? "download failed") }
                return
            }
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                DispatchQueue.main.async { completion(false, "HTTP \(http.statusCode)") }
                return
            }
            do {
                try fm.moveItem(at: tmpFile, to: zipURL)
                DispatchQueue.main.async { progress(L.t("正在解压…", "Extracting…")) }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                p.arguments = ["-x", "-k", zipURL.path, tmpDir.path]
                try p.run()
                p.waitUntilExit()
                guard p.terminationStatus == 0 else {
                    DispatchQueue.main.async { completion(false, "ditto -x failed") }
                    return
                }
                let extracted = tmpDir.appendingPathComponent("UxPlay.app")
                guard fm.isExecutableFile(atPath: extracted.appendingPathComponent("Contents/MacOS/uxplay").path) else {
                    DispatchQueue.main.async { completion(false, "UxPlay.app missing in archive") }
                    return
                }
                let dest = helperAppURL
                if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: extracted, to: dest)
                try? fm.removeItem(at: tmpDir)
                Log.shared.info("UxPlay optional install: installed at \(dest.path)")
                DispatchQueue.main.async { completion(true, nil) }
            } catch {
                DispatchQueue.main.async { completion(false, error.localizedDescription) }
            }
        }.resume()
    }

    /// The optional UxPlay component ships arm64-only (GStreamer closure). Intel builds rely on
    /// the system AirPlay Receiver (macOS 12+) instead.
    static let uxplaySupported: Bool = {
        #if arch(x86_64)
        return false
        #else
        return true
        #endif
    }()

    static var isAvailable: Bool { uxplaySupported && resolveBinary() != nil }

    /// UxPlay's AirPlay-audio metadata text file (-md) and cover-art file (-ca).
    static var metaPath: String {
        NSHomeDirectory() + "/Library/Application Support/Yanque/Cast/airplay_meta.txt"
    }
    static var coverPath: String {
        NSHomeDirectory() + "/Library/Application Support/Yanque/Cast/airplay_cover.art"
    }

    /// Launch uxplay advertising `name` as the AirPlay receiver name (restarts if it dies).
    func start(name: String) {
        desiredName = name
        recentExits.removeAll()
        restartItem?.cancel()
        restartItem = nil
        launch(name: name)
    }

    private func launch(name: String) {
        if let old = proc {
            proc = nil
            running = false
            if old.isRunning { old.terminate() }
        }
        guard let bin = Self.resolveBinary() else {
            Log.shared.info("AirPlay (uxplay) not installed (optional component) — nothing to launch")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        let workDir = NSHomeDirectory() + "/Library/Application Support/Yanque/Cast"
        p.currentDirectoryURL = URL(fileURLWithPath: workDir)
        // -n name : AirPlay receiver name   -nh : don't append "@hostname"
        // -vsync no : recommended on macOS (timestamp sync drops frames there)
        // -md <file>: write AirPlay audio metadata ("Title: …/Artist: …/Album: …") to a text file
        // -ca <file>: write AirPlay audio cover art bytes to a file (UxPlay needs both to exist
        //             and be writable before launch; our AudioWindow watches them)
        for f in [Self.metaPath, Self.coverPath] {
            if !FileManager.default.fileExists(atPath: f) {
                try? FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent,
                                                         withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: f, contents: Data())
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f)
        }
        p.arguments = ["-n", name, "-nh", "-vsync", "no", "-md", Self.metaPath, "-ca", Self.coverPath]
        // helper app layout: .../UxPlay.app/Contents/MacOS/uxplay + Resources/gstreamer-1.0 +
        // Resources/bin/gst-plugin-scanner → point GStreamer at those + writable registry cache
        let helperRes = URL(fileURLWithPath: bin).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources").path
        let pluginDir = helperRes + "/gstreamer-1.0"
        let scanner = helperRes + "/bin/gst-plugin-scanner"
        if FileManager.default.fileExists(atPath: pluginDir) {
            var env = ProcessInfo.processInfo.environment
            env["GST_PLUGIN_SYSTEM_PATH"] = pluginDir
            if FileManager.default.isExecutableFile(atPath: scanner) { env["GST_PLUGIN_SCANNER"] = scanner }
            let cacheDir = NSHomeDirectory() + "/Library/Caches/com.zliz.macastnext"
            try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
            env["GST_REGISTRY"] = cacheDir + "/gst-registry.bin"
            p.environment = env
        }
        let logPath = NSHomeDirectory() + "/Library/Logs/uxplay.log"
        FileManager.default.createFile(atPath: logPath, contents: nil)
        if let fh = FileHandle(forWritingAtPath: logPath) {
            p.standardOutput = fh
            p.standardError = fh
        } else {
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
        }
        p.terminationHandler = { [weak self] proc in
            Log.shared.info("AirPlay (uxplay) exited status=\(proc.terminationStatus)")
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.proc === proc { self.proc = nil; self.running = false }
                self.scheduleRestartIfDesired()
            }
        }
        do {
            try p.run()
            proc = p
            running = true
            Log.shared.info("AirPlay (uxplay) started pid=\(p.processIdentifier) bin=\(bin) name=\(name)")
        } catch {
            Log.shared.error("AirPlay (uxplay) launch failed: \(error.localizedDescription)")
            scheduleRestartIfDesired()
        }
    }

    /// UxPlay occasionally exits by itself (status 0 after a client session) — bring it back
    /// while AirPlay is enabled, like the mpv engine auto-restart. Give up after 5 exits/min.
    private func scheduleRestartIfDesired() {
        guard let name = desiredName, proc == nil else { return }
        let now = Date()
        recentExits = recentExits.filter { now.timeIntervalSince($0) < 60 } + [now]
        if recentExits.count > 5 {
            Log.shared.error("AirPlay (uxplay) keeps exiting (\(recentExits.count)/min) — giving up")
            desiredName = nil
            return
        }
        restartItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let n = self.desiredName, self.proc == nil else { return }
            Log.shared.info("AirPlay (uxplay) exited unexpectedly — restarting")
            self.launch(name: n)
        }
        restartItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    func stop() {
        desiredName = nil
        restartItem?.cancel()
        restartItem = nil
        guard let p = proc else { return }
        proc = nil
        running = false
        if p.isRunning { p.terminate() }
        Log.shared.info("AirPlay (uxplay) stopped")
    }
}
