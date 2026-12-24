//
//  AttributedBodyParser.swift
//  eavesparrow
//
//  从 `attributedBody` 列恢复消息正文（移植自 MessAutoCustom 的 attributed_body.rs）。
//  新版 macOS（26+ 全部消息）的 `message.text` 为 NULL，正文存在 attributedBody 里 ——
//  NSKeyedArchiver 的 typedstream 二进制：
//      ... "NSString" 01 94 84 01 2B <长度> <UTF-8 正文> ...
//  先按这个结构精确取；取不到就退化成「最长可打印串」兜底。
//

import Foundation

enum AttributedBodyParser {
    private static let nsStringBytes: [UInt8] = Array("NSString".utf8)

    /// 从 attributedBody 原始字节里尽力提取正文。
    static func extractText(from blob: Data) -> String? {
        guard !blob.isEmpty else { return nil }
        let bytes = [UInt8](blob)
        if let text = parseTypedstreamString(bytes) { return text }
        return longestPrintableRun(bytes)
    }

    private static func parseTypedstreamString(_ blob: [UInt8]) -> String? {
        var searchFrom = 0
        while let marker = find(blob, nsStringBytes, from: searchFrom) {
            searchFrom = marker + nsStringBytes.count

            // "NSString" 之后 12 字节内应该能找到 '+' 标记
            let limit = min(searchFrom + 12, blob.count)
            var i = searchFrom
            while i < limit && blob[i] != UInt8(ascii: "+") { i += 1 }
            if i >= limit { continue }

            // '+' 之后是长度前缀 + UTF-8 正文
            for (len, start) in decodeLengthCandidates(blob, i + 1) where len > 0 {
                let end = start + len
                guard start >= 0, end <= blob.count else { continue }
                let slice = Data(blob[start..<end])
                guard let text = String(data: slice, encoding: .utf8) else { continue }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    /// typedstream 的长度前缀：<0x80 单字节；0x81/0x82 带 2/4 字节、大端小端都试，
    /// 谁解出合法 UTF-8 就信谁。
    private static func decodeLengthCandidates(_ blob: [UInt8], _ idx: Int) -> [(Int, Int)] {
        guard idx < blob.count else { return [] }
        var out: [(Int, Int)] = []
        switch blob[idx] {
        case 0x00...0x7f:
            out.append((Int(blob[idx]), idx + 1))
        case 0x81:
            if idx + 2 < blob.count {
                let a = Int(blob[idx + 1]), b = Int(blob[idx + 2])
                out.append((a | (b << 8), idx + 3))
                out.append(((a << 8) | b, idx + 3))
            }
        case 0x82:
            if idx + 4 < blob.count {
                let a = UInt32(blob[idx + 1]), b = UInt32(blob[idx + 2])
                let c = UInt32(blob[idx + 3]), d = UInt32(blob[idx + 4])
                out.append((Int(a | (b << 8) | (c << 16) | (d << 24)), idx + 5))
                out.append((Int((a << 24) | (b << 16) | (c << 8) | d), idx + 5))
            }
        default:
            break
        }
        return out
    }

    /// 兜底：把二进制里能读的字符拼起来，交给上层的关键词/正则再筛。
    private static func longestPrintableRun(_ blob: [UInt8]) -> String? {
        let raw = String(decoding: blob, as: UTF8.self)
        let extra: Set<Character> = [" ", "，", "。", "、", "：", "；", "%", "-", "_", "+", "/", "\\",
                                     "(", ")", "（", "）", "[", "]", "【", "】", ".", ",", ":", ";",
                                     "!", "?", "\"", "'", "\n"]
        var best = ""
        var current = ""
        for ch in raw {
            if ch.isLetter || ch.isNumber || extra.contains(ch) {
                current.append(ch)
            } else {
                if current.utf8.count > best.utf8.count { best = current }
                current = ""
            }
        }
        if current.utf8.count > best.utf8.count { best = current }

        let trimmed = best.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 4 ? trimmed : nil
    }

    private static func find(_ haystack: [UInt8], _ needle: [UInt8], from: Int) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count, from <= haystack.count - needle.count else {
            return nil
        }
        let last = haystack.count - needle.count
        var i = max(0, from)
        while i <= last {
            if haystack[i] == needle[0] {
                var match = true
                for j in 1..<needle.count where haystack[i + j] != needle[j] {
                    match = false
                    break
                }
                if match { return i }
            }
            i += 1
        }
        return nil
    }
}
