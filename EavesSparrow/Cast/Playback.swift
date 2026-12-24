import Foundation

protocol PlaybackEngine: AnyObject {
    var onEvent: ((PlaybackEvent) -> Void)? { get set }
    func start()
    func shutdown()
    /// Synchronous teardown used from quit / signal paths right before exit(0).
    func shutdownSync()
    func load(url: String, start: String, title: String?)
    func play()
    func pause()
    func stopPlayback()
    func seek(to target: String)
    func setVolume(_ v: Int)
    func setMute(_ m: Bool)
    // Declared as requirements so concrete engines get dynamic dispatch through
    // `PlaybackEngine` existentials (methods only in an extension are dispatched statically
    // to the no-op default — that silently swallowed sub-add for danmaku subtitles).
    func setSpeed(_ speed: Double)
    func setSubtitleFile(_ path: String)
    func setSubtitleVisibility(_ visible: Bool)
    func showText(_ text: String, durationMs: Int)
    func setTitle(_ title: String)
}

/// Optional engine capabilities (NVA / danmaku); engines that cannot support them keep the no-op.
extension PlaybackEngine {
    func setSpeed(_ speed: Double) {}
    func setSubtitleFile(_ path: String) {}
    func setSubtitleVisibility(_ visible: Bool) {}
    func showText(_ text: String, durationMs: Int) {}
    func setTitle(_ title: String) {}
}
