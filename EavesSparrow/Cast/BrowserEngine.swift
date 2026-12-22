import AppKit

/// Opens the cast URL in the system default browser (native take on Macast's "Web Renderer" plugin).
/// Optional: auto-copies the URL to the pasteboard first (plugin setting Web_AutoCopy).
final class BrowserEngine: PlaybackEngine {
    var onEvent: ((PlaybackEvent) -> Void)?

    private let autoCopy: () -> Bool

    init(autoCopy: @escaping () -> Bool) {
        self.autoCopy = autoCopy
    }

    func start() {}
    func shutdown() {}
    func shutdownSync() {}

    func load(url: String, start: String, title: String?) {
        let clean = URLHeaderParser.parse(url).url
        let copy = autoCopy()
        DispatchQueue.main.async { [weak self] in
            if copy {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(clean, forType: .string)
            }
            if let u = URL(string: clean) {
                NSWorkspace.shared.open(u)
            }
            Log.shared.info("browser engine: open \(clean) autoCopy=\(copy)")
            self?.onEvent?(.fileLoaded)
            self?.onEvent?(.playbackRestart)
        }
    }

    func play() {}
    func pause() {}
    func stopPlayback() { onEvent?(.idle) }
    func seek(to target: String) {}
    func setVolume(_ v: Int) {}
    func setMute(_ m: Bool) {}
}
