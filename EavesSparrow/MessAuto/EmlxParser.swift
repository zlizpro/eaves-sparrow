//
//  EmlxParser.swift
//  eavesparrow
//
//  Apple Mail 的 .emlx 文件：第一行是十进制字节数，随后是该长度的 RFC822 原始邮件，
//  尾部是附件信息的 plist（不需要）。
//

import Foundation

enum EmlxParser {
    /// 返回 .emlx 里的 RFC822 原始邮件字节；格式不对返回 nil。
    static func messageData(from emlx: Data) -> Data? {
        guard let newline = emlx.firstIndex(of: 10) else { return nil }
        let firstLine = String(decoding: emlx[emlx.startIndex..<newline], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let count = Int(firstLine), count > 0 else { return nil }
        let start = emlx.index(after: newline)
        guard let end = emlx.index(start, offsetBy: count, limitedBy: emlx.endIndex) else { return nil }
        return emlx.subdata(in: start..<end)
    }

    /// .emlx 数据 → 邮件纯文本正文
    static func plainText(from emlxData: Data) -> String? {
        guard let message = messageData(from: emlxData) else { return nil }
        return MIMEParser.extractPlainText(from: message)
    }

    /// 读 .emlx 文件 → 邮件纯文本正文
    static func plainText(atPath path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return plainText(from: data)
    }
}
