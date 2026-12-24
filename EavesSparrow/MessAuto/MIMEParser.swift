//
//  MIMEParser.swift
//  eavesparrow
//
//  手写 MIME 解析（Swift 没有现成 MIME 库）：只做「取纯文本正文」这一件事。
//  - 头部解析（折行合并、Content-Type 参数、boundary）
//  - multipart 递归拆分
//  - Content-Transfer-Encoding: base64 / quoted-printable
//  - charset：UTF-8 / GBK / GB2312 / GB18030 / Big5 …（CFStringConvertIANACharSetNameToEncoding）
//  - 优先 text/plain；没有则 text/html 去标签兜底
//  解析失败/字段缺失一律返回 nil，不崩。
//

import Foundation
import CoreFoundation

enum MIMEParser {
    /// 从整封 RFC822 邮件里取出最合适的一段正文。
    static func extractPlainText(from message: Data) -> String? {
        guard let entity = parse(latin1: latin1String(message)) else { return nil }

        var plain: [Entity] = []
        collect(entity, matching: { $0.hasPrefix("text/plain") }, into: &plain)
        for part in plain {
            if let text = decodedText(part), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }

        var html: [Entity] = []
        collect(entity, matching: { $0.hasPrefix("text/html") }, into: &html)
        for part in html {
            if let source = decodedText(part) {
                let text = htmlToText(source)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
            }
        }
        return nil
    }

    // MARK: - 结构

    struct Entity {
        var headers: [String: String]
        var body: String          // latin1 字符（字节 1:1）
        var children: [Entity]
        var contentType: String
        var boundary: String?
        var charset: String?
        var transferEncoding: String?
    }

    private static func parse(latin1 raw: String) -> Entity? {
        guard let (head, body) = splitHeaderBody(raw) else { return nil }
        let headers = parseHeaders(head)
        var entity = Entity(headers: headers,
                            body: body,
                            children: [],
                            contentType: "text/plain",
                            boundary: nil,
                            charset: nil,
                            transferEncoding: nil)
        if let ct = headers["content-type"] {
            let (type, params) = parseContentType(ct)
            entity.contentType = type
            entity.boundary = params["boundary"]
            entity.charset = params["charset"]
        }
        if let cte = headers["content-transfer-encoding"] {
            entity.transferEncoding = cte.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if entity.contentType.hasPrefix("multipart/"), let boundary = entity.boundary, !boundary.isEmpty {
            entity.children = splitMultipart(body, boundary: boundary).compactMap { parse(latin1: $0) }
        }
        return entity
    }

    private static func splitHeaderBody(_ raw: String) -> (String, String)? {
        if let r = raw.range(of: "\r\n\r\n") {
            return (String(raw[..<r.lowerBound]), String(raw[r.upperBound...]))
        }
        if let r = raw.range(of: "\n\n") {
            return (String(raw[..<r.lowerBound]), String(raw[r.upperBound...]))
        }
        return nil
    }

    private static func parseHeaders(_ head: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentName: String?
        var currentValue = ""
        func flush() {
            if let name = currentName, result[name] == nil {
                result[name] = currentValue.trimmingCharacters(in: .whitespaces)
            }
            currentName = nil
            currentValue = ""
        }
        let normalized = head.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.components(separatedBy: "\n") {
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                // 折行续行
                if currentName != nil {
                    currentValue += " " + line.trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            flush()
            if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                currentName = name
                currentValue = value
            }
        }
        flush()
        return result
    }

    private static func parseContentType(_ value: String) -> (String, [String: String]) {
        let parts = value.split(separator: ";", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first else { return ("text/plain", [:]) }
        var params: [String: String] = [:]
        for part in parts.dropFirst() {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let key = part[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var val = part[part.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                val = String(val.dropFirst().dropLast())
            }
            params[key] = val
        }
        return (first.lowercased(), params)
    }

    private static func splitMultipart(_ body: String, boundary: String) -> [String] {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        let delimiter = "--" + boundary
        var parts: [String] = []
        var current: [String] = []
        var inPart = false
        for line in normalized.components(separatedBy: "\n") {
            let stripped = line.trimmingCharacters(in: .whitespaces)
            if stripped == delimiter || stripped == delimiter + "--" {
                if inPart { parts.append(current.joined(separator: "\n")) }
                current = []
                inPart = stripped == delimiter
                continue
            }
            if inPart { current.append(line) }
        }
        if inPart, !current.isEmpty { parts.append(current.joined(separator: "\n")) }
        return parts
    }

    private static func collect(_ entity: Entity, matching: (String) -> Bool, into out: inout [Entity]) {
        if matching(entity.contentType) { out.append(entity) }
        for child in entity.children { collect(child, matching: matching, into: &out) }
    }

    // MARK: - 解码

    private static func decodedText(_ entity: Entity) -> String? {
        let raw = latin1Data(entity.body)
        let decoded: Data
        switch entity.transferEncoding ?? "" {
        case "base64":
            guard let data = Data(base64Encoded: entity.body, options: [.ignoreUnknownCharacters]) else {
                return nil
            }
            decoded = data
        case "quoted-printable":
            decoded = decodeQuotedPrintable(raw)
        default:
            decoded = raw
        }
        return decodeCharset(decoded, charset: entity.charset)
    }

    static func decodeCharset(_ data: Data, charset: String?) -> String? {
        let name = (charset ?? "utf-8").trimmingCharacters(in: .whitespaces).lowercased()
        switch name {
        case "utf-8", "utf8":
            if let s = String(data: data, encoding: .utf8) { return s }
        case "us-ascii", "ascii":
            if let s = String(data: data, encoding: .utf8) { return s }
        default:
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
                if let s = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) { return s }
            }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .isoLatin1)
    }

    static func decodeQuotedPrintable(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == UInt8(ascii: "=") {
                if i + 1 < bytes.count, bytes[i + 1] == 10 { // =\n
                    i += 2
                    continue
                }
                if i + 2 < bytes.count, bytes[i + 1] == 13, bytes[i + 2] == 10 { // =\r\n
                    i += 3
                    continue
                }
                if i + 2 < bytes.count,
                   let hi = hexValue(bytes[i + 1]), let lo = hexValue(bytes[i + 2]) {
                    out.append((hi << 4) | lo)
                    i += 3
                    continue
                }
            }
            out.append(b)
            i += 1
        }
        return Data(out)
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case 48...57: return b - 48          // 0-9
        case 65...70: return b - 55          // A-F
        case 97...102: return b - 87         // a-f
        default: return nil
        }
    }

    // MARK: - HTML 兜底

    static func htmlToText(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</(p|div|tr|li|h[1-6])>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "&nbsp;", with: " ")
        s = s.replacingOccurrences(of: "&amp;", with: "&")
        s = s.replacingOccurrences(of: "&lt;", with: "<")
        s = s.replacingOccurrences(of: "&gt;", with: ">")
        s = s.replacingOccurrences(of: "&quot;", with: "\"")
        s = s.replacingOccurrences(of: "&#39;", with: "'")
        // 归一化空白：去标签后会留下大段空格/空行，把关键词与验证码的字节距离拉开（CodeParser 限 100 字节）
        return s.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - 头部文本（Subject）

    /// 取邮件的 Subject（RFC 2047 encoded-word 解码：=?charset?B/Q?...?=）。
    static func subject(from message: Data) -> String? {
        guard let (head, _) = splitHeaderBody(latin1String(message)) else { return nil }
        let headers = parseHeaders(head)
        guard let raw = headers["subject"], !raw.isEmpty else { return nil }
        let decoded = decodeHeaderValue(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    /// 解码头部值：支持 =?charset?B/Q?text?= 编码词；普通片段按 UTF-8 尝试、失败回 latin1。
    static func decodeHeaderValue(_ raw: String) -> String {
        let pattern = "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?="
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return decodeRawSegment(raw) }
        let ns = raw as NSString
        let range = NSRange(location: 0, length: ns.length)
        let matches = regex.matches(in: raw, range: range)
        guard !matches.isEmpty else { return decodeRawSegment(raw) }
        var out = ""
        var last = 0
        for m in matches {
            if m.range.location > last {
                let seg = ns.substring(with: NSRange(location: last, length: m.range.location - last))
                if !seg.trimmingCharacters(in: .whitespaces).isEmpty {
                    out += decodeRawSegment(seg)
                }
            }
            let charset = ns.substring(with: m.range(at: 1))
            let enc = ns.substring(with: m.range(at: 2)).lowercased()
            let payload = ns.substring(with: m.range(at: 3))
            if enc == "b" {
                if let d = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]),
                   let s = decodeCharset(d, charset: charset) { out += s }
            } else if let s = decodeCharset(decodeQEncoding(payload), charset: charset) {
                out += s
            }
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            let seg = ns.substring(with: NSRange(location: last, length: ns.length - last))
            if !seg.trimmingCharacters(in: .whitespaces).isEmpty {
                out += decodeRawSegment(seg)
            }
        }
        return out
    }

    private static func decodeRawSegment(_ s: String) -> String {
        if let utf8 = String(data: latin1Data(s), encoding: .utf8) { return utf8 }
        return s
    }

    private static func decodeQEncoding(_ s: String) -> Data {
        let bytes = Array(s.utf8)
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == UInt8(ascii: "_") {
                out.append(32)
                i += 1
                continue
            }
            if b == UInt8(ascii: "="), i + 2 < bytes.count,
               let hi = hexValue(bytes[i + 1]), let lo = hexValue(bytes[i + 2]) {
                out.append((hi << 4) | lo)
                i += 3
                continue
            }
            out.append(b)
            i += 1
        }
        return Data(out)
    }

    // MARK: - Latin-1 无损往返

    static func latin1String(_ data: Data) -> String {
        String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    static func latin1Data(_ string: String) -> Data {
        string.data(using: .isoLatin1) ?? Data(string.utf8)
    }
}
