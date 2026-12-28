import Foundation

/// 网页设置（Macast 式 Advanced Setting 页 + /api?query=… 接口）已下线：设置页面就是唯一入口。
/// 这里只保留路由层共用的两个小工具。
enum WebAdmin {
    static func jsonResponse(_ obj: [String: Any], status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json;charset=utf-8"], body: data)
    }

    static func queryValue(_ query: String, _ key: String) -> String {
        for part in query.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count >= 1 else { continue }
            if kv[0] == key {
                let raw = kv.count > 1 ? kv[1] : ""
                return raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
            }
        }
        return ""
    }
}
