import SwiftUI
import AppKit

// MARK: - Unified audio window (DLNA audio items + AirPlay audio via UxPlay)

/// Shared audio "now playing" panel: cover art, title, artist, album, progress (DLNA) and
/// playback buttons (DLNA). AirPlay audio only has metadata + cover from UxPlay's -md/-ca files
/// (no seek/progress), so those controls are hidden for it.
struct AudioPlayerView: View {
    @ObservedObject var model: AppModel

    private var isDLNA: Bool { model.audioSource == "dlna" }
    private var playing: Bool { model.nowPlaying?.transport == .playing }
    private var position: Double { model.nowPlaying?.position ?? 0 }
    private var duration: Double { model.nowPlaying?.duration ?? 0 }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                if let cover = model.audioCover {
                    Image(nsImage: cover)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 64, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 236, height: 236)
            .clipped()

            VStack(spacing: 3) {
                Text(model.audioTitle.isEmpty ? L.t("正在播放音频", "Audio playing") : model.audioTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if !model.audioArtist.isEmpty {
                    Text(model.audioArtist)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !model.audioAlbum.isEmpty {
                    Text(model.audioAlbum)
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Text(model.audioSource == "airplay" ? "AirPlay" : "DLNA")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)

            if isDLNA {
                VStack(spacing: 4) {
                    ProgressView(value: min(position, max(duration, 0.01)), total: max(duration, 0.01))
                    HStack {
                        Text(formatAudioTime(position)).font(.system(size: 11, design: .monospaced))
                        Spacer()
                        Text(formatAudioTime(duration)).font(.system(size: 11, design: .monospaced))
                    }
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button(L.t("◀ 上一首", "◀ Prev")) { model.audioPrevious() }
                        .disabled(!model.audioHasPrev)
                    Button(L.t("下一首 ▶", "Next ▶")) { model.audioNextTrack() }
                        .disabled(!model.audioHasNext)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                HStack(spacing: 8) {
                    Button(playing ? L.t("⏸ 暂停", "⏸ Pause") : L.t("▶ 播放", "▶ Play")) { model.togglePlayPause() }
                    Button(L.t("⏹ 停止", "⏹ Stop")) { model.stopPlayback() }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else {
                Text(L.t("通过 AirPlay 投送的音频", "Audio streamed over AirPlay"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    private func formatAudioTime(_ t: Double) -> String {
        let s = Int(max(0, t).rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

final class AudioWindowController {
    static let shared = AudioWindowController()
    private var window: NSWindow?
    private init() {}

    func show() {
        if window == nil {
            let st = SettingsStore.shared.settings
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 500),
                               styleMask: [.titled, .closable, .miniaturizable],
                               backing: .buffered, defer: false)
            win.title = AppIdentity.name + " · " + L.t("音频", "Audio")
            win.isReleasedWhenClosed = false
            win.backgroundColor = .windowBackgroundColor
            win.level = st.ontop ? .floating : .normal
            let hc = NSHostingController(rootView: AudioPlayerView(model: AppModel.shared))
            hc.sizingOptions = [.preferredContentSize]      // window follows the content height
            win.contentViewController = hc
            win.setContentSize(hc.view.fittingSize)
            win.center()
            window = win
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() {
        window?.orderOut(nil)
    }

    func applyOntop(_ ontop: Bool) {
        window?.level = ontop ? .floating : .normal
    }
}
