import Foundation

// MARK: - core models

enum TransportState: String, Sendable {
    case noMediaPresent = "NO_MEDIA_PRESENT"
    case stopped = "STOPPED"
    case playing = "PLAYING"
    case pausedPlayback = "PAUSED_PLAYBACK"
    case transitioning = "TRANSITIONING"
}

enum PlaybackEvent: Sendable {
    case timePos(Double)
    case duration(Double)
    case pauseChanged(Bool)
    case muteChanged(Bool)
    case volumeChanged(Double)
    case trackCount(Int)
    case speedChanged(Double)
    case fileLoaded
    case playbackRestart
    case eof
    case error(String)
    case idle
    case ended(reason: String)
}

struct NowPlaying: Equatable, Sendable {
    var title: String
    var source: String
    var url: String
    var transport: TransportState
    var position: Double
    var duration: Double
    var volume: Int
    var mute: Bool

    var transportLabel: String {
        switch transport {
        case .playing: return L.t("正在播放", "Playing")
        case .pausedPlayback: return L.t("已暂停", "Paused")
        case .stopped: return L.t("已停止", "Stopped")
        case .noMediaPresent: return L.t("无媒体", "No media")
        case .transitioning: return L.t("切换中", "Switching")
        }
    }
}

struct DLNAState: Sendable {
    var transportState: TransportState = .noMediaPresent
    var transportStatus: String = "OK"
    var transportPlaySpeed: String = "1"
    var currentURI: String = ""
    var currentURIMetaData: String = ""
    var currentTrackTitle: String = ""
    var currentTrackURI: String = ""
    var currentTrackMetaData: String = ""
    var currentTrackDuration: String = "00:00:00"
    var currentMediaDuration: String = "00:00:00"
    var relativeTimePosition: String = "00:00:00"
    var absoluteTimePosition: String = "00:00:00"
    var relativeCounterPosition: Int = 2147483647
    var absoluteCounterPosition: Int = 2147483647
    var volume: Int = 100
    var mute: Bool = false
    var numberOfTracks: Int = 0
    var currentTrack: Int = 0
    var currentPlayMode: String = "NORMAL"
    var currentTransportActions: String = "Play,Stop,Pause,Seek"
    var playbackStorageMedium: String = "NONE"
    var nextURI: String = ""
    var nextURIMetaData: String = ""
    /// Peer IP of the phone/controller that issued SetAVTransportURI (shown as the source).
    var peerIP: String = ""
    var positionSeconds: Double = 0
    var durationSeconds: Double = 0
}

/// Loose coupling contract: observed state variables, grouped by service
/// (same semantics as Macast SERVICE_STATE_OBSERVED).
enum DLNAObserved {
    static let byService: [String: [String]] = [
        "AVTransport": ["TransportState", "TransportStatus", "CurrentMediaDuration",
                        "CurrentTrackDuration", "CurrentTrack", "NumberOfTracks"],
        "RenderingControl": ["Volume", "Mute"],
        "ConnectionManager": ["A_ARG_TYPE_Direction", "SinkProtocolInfo", "CurrentConnectionIDs"],
    ]

    static func service(for stateName: String) -> String? {
        for (svc, names) in byService where names.contains(stateName) { return svc }
        return nil
    }
}

// MARK: - helpers

func formatTime(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded()))
    return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
}

func parseTime(_ str: String) -> Double? {
    let t = str.trimmingCharacters(in: .whitespaces)
    if t.isEmpty { return nil }
    if t.hasSuffix("%") {
        guard let pct = Double(t.dropLast()) else { return nil }
        return pct / 100.0  // caller resolves against duration
    }
    let parts = t.split(separator: ":").map { Int($0) }
    if parts.count == 3, let h = parts[0], let m = parts[1], let s = parts[2] {
        return Double(h * 3600 + m * 60 + s)
    }
    if parts.count == 2, let m = parts[0], let s = parts[1] {
        return Double(m * 60 + s)
    }
    if parts.count == 1, let sec = parts[0] { return Double(sec) }
    return nil
}

func parseBool(_ s: String) -> Bool {
    let v = s.trimmingCharacters(in: .whitespaces).lowercased()
    return v == "1" || v == "true" || v == "yes"
}

func xmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&apos;")
}
