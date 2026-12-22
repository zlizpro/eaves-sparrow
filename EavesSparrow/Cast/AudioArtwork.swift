import Foundation
import AVFoundation
import AppKit

/// Embedded cover art extraction for DLNA audio casts whose DIDL-Lite carries no albumArtURI
/// (the phone just streams an mp3/m4a with artwork inside). Uses AVFoundation metadata; falls
/// back to downloading the leading bytes to a temp file when the server has no Range support.
enum AudioArtwork {
    static func fetch(from url: URL, completion: @escaping (NSImage?) -> Void) {
        Task.detached(priority: .utility) {
            // 1) AVFoundation directly on the remote URL (works if the server supports Range).
            if let img = await artwork(assetURL: url) {
                DispatchQueue.main.async { completion(img) }
                return
            }
            // 2) Fallback: grab the leading slice (ID3v2 tags / mp4 moov usually sit at the start).
            let data = await leadingBytes(of: url, limit: 2_500_000)
            guard let data = data, !data.isEmpty else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("macast-artwork-\(UUID().uuidString).\(ext)")
            try? data.write(to: tmp)
            let img = await artwork(assetURL: tmp)
            try? FileManager.default.removeItem(at: tmp)
            DispatchQueue.main.async { completion(img) }
        }
    }

    private static func isArtwork(_ it: AVMetadataItem) -> Bool {
        let ck = it.commonKey?.rawValue.lowercased() ?? ""
        let id = it.identifier?.rawValue.lowercased() ?? ""
        return ck == "artwork" || id.contains("artwork")
    }

    private static func artwork(assetURL: URL) async -> NSImage? {
        let asset = AVURLAsset(url: assetURL)
        if let items = try? await asset.load(.commonMetadata) {
            for it in items where isArtwork(it) {
                if let data = try? await it.load(.dataValue), let img = NSImage(data: data) { return img }
            }
        }
        if let all = try? await asset.load(.metadata) {
            for it in all where isArtwork(it) {
                if let data = try? await it.load(.dataValue), let img = NSImage(data: data) { return img }
            }
        }
        return nil
    }

    private static func leadingBytes(of url: URL, limit: Int) async -> Data? {
        await withCheckedContinuation { cont in
            let session = URLSession(configuration: .ephemeral)
            var request = URLRequest(url: url)
            request.setValue("bytes=0-\(limit - 1)", forHTTPHeaderField: "Range")
            let task = session.dataTask(with: request) { data, resp, _ in
                defer { session.finishTasksAndInvalidate() }
                guard let data = data, !data.isEmpty else {
                    cont.resume(returning: nil)
                    return
                }
                if let http = resp as? HTTPURLResponse, http.statusCode == 206 {
                    cont.resume(returning: data)
                } else {
                    cont.resume(returning: data.prefix(limit))
                }
            }
            task.resume()
        }
    }
}
