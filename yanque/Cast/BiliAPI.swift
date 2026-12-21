import Foundation
import CryptoKit
import Compression

/// Bilibili TV (云视听小电视 / NVA) HTTP API client:
/// - unsigned GET (card/view_v2, danmaku xml)
/// - signed GET (x/tv/playurl): appkey + ts + md5(query + appsec) per
///   https://github.com/SocialSisterYi/bilibili-API-collect/blob/master/docs/misc/sign/APPKey.md
enum BiliAPI {
    static let appKey = "4ebafd7c4951b366"
    static let appSec = "8cb98205e9b2ad3669aad0fce12a4c13"

    static let headers: [String: String] = [
        "User-Agent": "Macast",
        "Referer": "https://www.bilibili.com/client",
        "Origin": "https://www.bilibili.com",
    ]

    // MARK: - helpers

    static func md5Hex(_ s: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(s.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let strictAllowed: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return cs
    }()

    static func percentEncode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: strictAllowed) ?? s
    }

    /// Unsigned query string (params kept in the given order).
    static func unsignedURL(_ path: String, params: [(String, String)]) -> String {
        path + "?" + params.map { "\($0.0)=\(percentEncode($0.1))" }.joined(separator: "&")
    }

    /// Signed query: appends appkey + ts, sorts keys, sign = md5(query + appsec), appends sign.
    static func signedURL(_ path: String, params: [(String, String)]) -> String {
        var dict: [String: String] = [:]
        for (k, v) in params { dict[k] = v }
        dict["appkey"] = appKey
        dict["ts"] = String(Int(Date().timeIntervalSince1970))

        func build(_ d: [String: String]) -> String {
            d.keys.sorted().map { "\($0)=\(percentEncode(d[$0]!))" }.joined(separator: "&")
        }
        let query = build(dict)
        dict["sign"] = md5Hex(query + appSec)
        return path + "?" + build(dict)
    }

    // MARK: - transport

    /// Synchronous GET (blocks the calling thread; call off the main thread).
    static func httpGET(_ url: String, headers: [String: String] = BiliAPI.headers, timeout: TimeInterval = 10) -> Data? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = timeout
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        var result: Data?
        let sem = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: req) { data, _, err in
            if let data = data, err == nil, !data.isEmpty { result = data }
            sem.signal()
        }
        task.resume()
        sem.wait()
        return result
    }

    static func GET(_ url: String) -> Data? {
        httpGET(url)
    }

    static func GETSigned(_ path: String, params: [(String, String)]) -> Data? {
        httpGET(signedURL(path, params: params))
    }

    // MARK: - card/view_v2 (title + episode list)

    struct PlayItem: Sendable {
        var oid: String
        var epid: Int
        var cid: String
        var aid: String
        var title: String
        var isPortrait: Bool
    }

    struct VideoInfo: Sendable {
        var title: String
        var items: [PlayItem]
    }

    static func getVideoInfo(epid: Int, seasonId: Int, oid: String) -> (info: VideoInfo?, error: String?) {
        let cardType = epid != 0 ? 2 : 1
        let objectId = epid != 0 ? String(seasonId) : oid
        let url = unsignedURL("https://api.bilibili.com/x/tv/card/view_v2", params: [
            ("auto_play", "0"), ("build", "106400"), ("card_type", String(cardType)), ("fourk", "0"),
            ("is_ad", "false"), ("mobi_app", "android_tv_yst"), ("object_id", objectId), ("view_type", "2"),
        ])
        guard let data = GET(url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, "network error")
        }
        let code = (obj["code"] as? NSNumber)?.intValue ?? -1
        guard code == 0 else {
            let msg = obj["message"] as? String ?? "error \(code)"
            return (nil, msg)
        }
        guard let d = obj["data"] as? [String: Any] else { return (nil, "no data") }
        let title = d["title"] as? String ?? ""
        let list = (d["auto_play"] as? [String: Any])?["cid_list"] as? [[String: Any]] ?? []
        var items: [PlayItem] = []
        for v in list {
            let args = v["playurl_args"] as? [String: Any] ?? [:]
            let objId = stringOf(args["object_id"])
            var t = v["title"] as? String ?? ""
            if let lt = v["long_title"] as? String, !lt.isEmpty { t = lt }
            items.append(PlayItem(oid: objId, epid: Int(objId) ?? 0, cid: stringOf(args["cid"]),
                                  aid: stringOf(v["aid"]), title: t,
                                  isPortrait: v["is_portrait"] as? Bool ?? false))
        }
        return (VideoInfo(title: title, items: items), nil)
    }

    static func stringOf(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
}
