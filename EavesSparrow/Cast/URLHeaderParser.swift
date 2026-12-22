import Foundation

/// Parses the Bolan-IINA style URL header suffix:
///   `http://host/path##|Referer=http%3A%2F%2Fexample.com&X-Token=abc`
/// → clean URL + mpv `http-header-fields` value ("Referer: http://example.com,User-Agent: ...")
///
/// The `User-Agent` entry is moved to the END of the list because IINA's mpv
/// only applies it reliably when it comes last (same workaround as bolan-iina).
enum URLHeaderParser {
    static let defaultUserAgent = "Mozilla/5.0 (Linux; Android 11; Mi 10 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/88.0.4324.152 Mobile Safari/537.36"

    static func parse(_ raw: String) -> (url: String, httpHeaderFields: String?) {
        let parts = raw.components(separatedBy: "##|")
        guard parts.count >= 2 else { return (raw, nil) }
        let url = parts[0]
        let headerPart = parts.dropFirst().joined(separator: "##|")

        var fields: [String] = []
        var agent: String?
        for pair in headerPart.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2 else { continue }
            let key = String(kv[0]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            var value = String(kv[1]).removingPercentEncoding ?? String(kv[1])
            value = value.replacingOccurrences(of: "+", with: " ")
            if key.lowercased() == "user-agent" {
                agent = value
            } else {
                fields.append("\(key): \(value)")
            }
        }
        guard !fields.isEmpty || agent != nil else { return (url, nil) }
        fields.append("User-Agent: \(agent ?? defaultUserAgent)")
        return (url, fields.joined(separator: ","))
    }
}
