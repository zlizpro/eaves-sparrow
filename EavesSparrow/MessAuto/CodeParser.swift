//
//  CodeParser.swift
//  eavesparrow
//
//  验证码提取。移植自 LeeeSe/MessAuto 的 parser.rs（MIT License）：
//  关键词定位 → 正则候选（至少 1 个 ASCII 数字）→ 过滤（连字符 ≤ 1）→
//  取离关键词最近、且距离 ≤ 100（UTF-8 字节）的候选。
//

import Foundation

enum CodeParser {
    static let defaultKeywords: [String] = [
        "验证码", "校验码", "验证代码", "动态密码", "动态码", "安全码", "确认码", "登录码", "激活码",
        "verification code", "verify code", "captcha code", "confirmation code", "authentication code",
        "one-time code", "one time code", "passcode", "otp",
        "验证", "代码", "verification", "captcha", "code", "인증",
    ]

    /// 方案 2（放宽）：文本里没有任何关键词时，以「时限短语」为锚点再试一次（如「5分钟内有效」「expires in」）。
    static let fallbackKeywords: [String] = [
        "分钟内有效", "分钟内失效", "分钟内使用", "秒内有效", "秒内失效", "内有效",
        "expires in", "expire in", "valid for", "expires", "expire",
    ]

    static let defaultRegex = #"(?=[a-zA-Z0-9-]*[0-9])[a-zA-Z0-9-]{4,8}"#

    /// 从一条文本里提取验证码；没有命中关键词 / 无候选 / 规则非法时返回 nil。
    /// 关键词命中失败时（allowFallback=true）再用时限短语兜底（方案 2）。
    static func extract(from content: String,
                        keywords: [String] = defaultKeywords,
                        regex: String = defaultRegex,
                        allowFallback: Bool = true) -> String? {
        if let hit = match(content, keywords: keywords, regex: regex) { return hit }
        guard allowFallback else { return nil }
        return match(content, keywords: fallbackKeywords, regex: regex)
    }

    private static func match(_ content: String, keywords: [String], regex: String) -> String? {
        guard let keywordBounds = findFirstKeywordBounds(in: content, keywords: keywords) else {
            return nil
        }
        let candidates = extractCandidates(from: content, pattern: regex)
        guard !candidates.isEmpty else { return nil }
        let filtered = candidates.filter { candidate in
            candidate.code.filter({ $0 == "-" }).count <= 1
        }
        guard !filtered.isEmpty else { return nil }
        return findClosest(in: content, candidates: filtered, keywordBounds: keywordBounds)
    }

    // MARK: - 内部

    private struct Candidate {
        let code: String
        let lowerBound: String.Index
        let upperBound: String.Index
    }

    /// 按关键词列表顺序找：取第一个在文本中出现的关键词的首个匹配区间（与上游一致，不是最早位置）。
    private static func findFirstKeywordBounds(in text: String, keywords: [String]) -> Range<String.Index>? {
        for keyword in keywords where !keyword.isEmpty {
            if let range = text.range(of: keyword, options: [.caseInsensitive]) {
                return range
            }
        }
        return nil
    }

    private static func extractCandidates(from text: String, pattern: String) -> [Candidate] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let fullRange = NSRange(text.startIndex..., in: text)
        var result: [Candidate] = []
        for match in regex.matches(in: text, options: [], range: fullRange) {
            guard let range = Range(match.range, in: text) else { continue }
            let code = String(text[range])
            let hasASCIIDigit = code.unicodeScalars.contains { $0.value >= 48 && $0.value <= 57 }
            guard hasASCIIDigit else { continue }
            result.append(Candidate(code: code, lowerBound: range.lowerBound, upperBound: range.upperBound))
        }
        return result
    }

    private static func findClosest(in text: String,
                                    candidates: [Candidate],
                                    keywordBounds: Range<String.Index>) -> String? {
        let keywordStart = text.utf8.distance(from: text.startIndex, to: keywordBounds.lowerBound)
        let keywordEnd = text.utf8.distance(from: text.startIndex, to: keywordBounds.upperBound)
        var closest: String?
        var minDistance = Int.max
        for candidate in candidates {
            let codeStart = text.utf8.distance(from: text.startIndex, to: candidate.lowerBound)
            let codeEnd = text.utf8.distance(from: text.startIndex, to: candidate.upperBound)
            let distance: Int
            if codeStart >= keywordEnd {
                distance = codeStart - keywordEnd
            } else if codeEnd <= keywordStart {
                distance = keywordStart - codeEnd
            } else {
                distance = 0
            }
            if distance < minDistance && distance <= 100 {
                minDistance = distance
                closest = candidate.code
            }
        }
        return closest
    }
}
