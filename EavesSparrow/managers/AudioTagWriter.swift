//
//  AudioTagWriter.swift
//  eavesparrow
//
//  把歌词文本（LRC）写入本地音频文件的元数据标签：
//   - MP3  → ID3v2.4 USLT 帧（UTF-8）
//   - M4A / MP4 → moov.udta.meta.ilst.©lyr（UTF-8 data atom）
//   - FLAC → VORBIS_COMMENT 的 LYRICS=
//  纯 Foundation 实现（无第三方依赖）。仅用于本地文件；如遇无法识别的格式会抛错。
//

import Foundation

enum AudioTagWriter {
    enum TagError: LocalizedError {
        case unsupportedFormat(String)
        case invalidFile(String)
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let ext):
                return "不支持的音频格式（.\(ext)）。支持 mp3 / m4a / flac"
            case .invalidFile(let why):
                return "无法解析文件: \(why)"
            case .writeFailed(let why):
                return "写入失败: \(why)"
            }
        }
    }

    /// 支持写入歌词标签的扩展名（小写）
    static let supportedExtensions: Set<String> = ["mp3", "m4a", "mp4", "m4b", "aac", "flac"]

    /// 把歌词写入音频文件标签（原地，原子写）。返回实际使用的格式说明。
    @discardableResult
    static func embedLyrics(_ lyrics: String, into url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        let data = try Data(contentsOf: url)
        let out: Data
        let kind: String
        switch ext {
        case "mp3":
            out = try mp3Embed(data, lyrics: lyrics); kind = "ID3v2 USLT"
        case "m4a", "mp4", "m4b", "aac":
            out = try mp4Embed(data, lyrics: lyrics); kind = "©lyr"
        case "flac":
            out = try flacEmbed(data, lyrics: lyrics); kind = "VORBIS_COMMENT LYRICS"
        default:
            throw TagError.unsupportedFormat(ext)
        }
        try out.write(to: url, options: .atomic)
        return kind
    }

    /// 读取文件里已有的歌词标签（测试/校验用；不支持的格式返回 nil）
    static func readLyrics(from url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        switch url.pathExtension.lowercased() {
        case "mp3":
            guard data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 else { return nil }
            let ver = Int(data[3])
            let size = readSynchsafe(data, 6)
            let tagEnd = min(10 + size, data.count)
            guard ver == 3 || ver == 4 else { return nil }
            var p = 10
            while p + 10 <= tagEnd {
                let id = String(bytes: data[p..<(p + 4)], encoding: .ascii) ?? ""
                if id.isEmpty || id.unicodeScalars.allSatisfy({ $0.value == 0 }) { break }
                let fsize = ver == 4 ? readSynchsafe(data, p + 4) : be32(data, p + 4)
                guard fsize >= 0, p + 10 + fsize <= tagEnd else { break }
                if id == "USLT", fsize >= 5 {
                    let body = data[(p + 10)..<(p + 10 + fsize)]
                    let enc = body[body.startIndex]
                    var rest = Data(body.dropFirst(4)) // skip encoding + lang
                    if enc == 1 || enc == 2 { // UTF-16 with BOM / UTF-16BE
                        // skip descriptor (UTF-16, double-null terminated)
                        var i = rest.startIndex
                        while i + 1 < rest.endIndex {
                            if rest[i] == 0 && rest[i + 1] == 0 { i += 2; break }
                            i += 2
                        }
                        rest = rest.subdata(in: i..<rest.endIndex)
                        return String(data: rest, encoding: .utf16BigEndian) ?? String(data: rest, encoding: .utf16)
                    } else if enc == 2 {
                        rest = rest.dropFirst(2)
                    } else {
                        // UTF-8 / Latin1: descriptor ends at first NUL
                        if let z = rest.firstIndex(of: 0) { rest = rest.subdata(in: (z + 1)..<rest.endIndex) }
                        return String(data: rest, encoding: enc == 3 ? .utf8 : .isoLatin1)
                    }
                }
                p += 10 + fsize
            }
            return nil
        case "m4a", "mp4", "m4b", "aac":
            guard let moov = topAtoms(data).first(where: { $0.type == "moov" }) else { return nil }
            let moovKids = atoms(data, moov.payloadStart, moov.end)
            guard let udta = moovKids.first(where: { $0.type == "udta" }) else { return nil }
            let udtaKids = atoms(data, udta.payloadStart, udta.end)
            guard let meta = udtaKids.first(where: { $0.type == "meta" }), meta.payloadStart + 4 <= meta.end else { return nil }
            let metaKids = atoms(data, meta.payloadStart + 4, meta.end)
            guard let ilst = metaKids.first(where: { $0.type == "ilst" }) else { return nil }
            for item in atoms(data, ilst.payloadStart, ilst.end) where item.type == "©lyr" {
                for d in atoms(data, item.payloadStart, item.end) where d.type == "data" && d.payloadStart + 8 <= d.end {
                    let val = data[(d.payloadStart + 8)..<d.end]
                    return String(data: val, encoding: .utf8)
                }
            }
            return nil
        case "flac":
            guard data.count > 8, data[0] == 0x66, data[1] == 0x4C, data[2] == 0x61, data[3] == 0x43 else { return nil }
            var p = 4
            while p + 4 <= data.count {
                let last = (data[p] & 0x80) != 0
                let type = data[p] & 0x7F
                let len = (Int(data[p + 1]) << 16) | (Int(data[p + 2]) << 8) | Int(data[p + 3])
                guard p + 4 + len <= data.count else { return nil }
                if type == 4 {
                    let payload = data[(p + 4)..<(p + 4 + len)]
                    let entries = parseVorbisComments(payload)
                    if let hit = entries.first(where: { $0.key.uppercased() == "LYRICS" }) { return hit.value }
                }
                p += 4 + len
                if last { break }
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - byte helpers

    private static func be32(_ d: Data, _ i: Int) -> Int {
        (Int(d[i]) << 24) | (Int(d[i + 1]) << 16) | (Int(d[i + 2]) << 8) | Int(d[i + 3])
    }

    private static func le32(_ d: Data, _ i: Int) -> Int {
        Int(d[i]) | (Int(d[i + 1]) << 8) | (Int(d[i + 2]) << 16) | (Int(d[i + 3]) << 24)
    }

    private static func readSynchsafe(_ d: Data, _ i: Int) -> Int {
        ((Int(d[i]) & 0x7F) << 21) | ((Int(d[i + 1]) & 0x7F) << 14) | ((Int(d[i + 2]) & 0x7F) << 7) | (Int(d[i + 3]) & 0x7F)
    }

    private static func synchsafeBytes(_ v: Int) -> [UInt8] {
        [UInt8((v >> 21) & 0x7F), UInt8((v >> 14) & 0x7F), UInt8((v >> 7) & 0x7F), UInt8(v & 0x7F)]
    }

    private static func appendBE32(_ d: inout Data, _ v: Int) {
        d.append(contentsOf: [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)])
    }

    private static func appendLE32(_ d: inout Data, _ v: Int) {
        d.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }

    // MARK: - MP3 (ID3v2.4)

    private static func mp3Embed(_ data: Data, lyrics: String) throws -> Data {
        var frames: [(id: String, body: Data)] = []
        var audioStart = 0
        if data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 {
            let ver = Int(data[3])
            let flags = Int(data[5])
            if flags & 0x80 != 0 {
                throw TagError.invalidFile("unsynchronised ID3 tag 暂不支持改写")
            }
            let size = readSynchsafe(data, 6)
            let tagEnd = 10 + size
            guard tagEnd <= data.count else { throw TagError.invalidFile("ID3 标签长度超出文件") }
            if ver == 3 || ver == 4 {
                var p = 10
                while p + 10 <= tagEnd {
                    let idBytes = data[p..<(p + 4)]
                    if idBytes.allSatisfy({ $0 == 0 }) { break }
                    let id = String(bytes: idBytes, encoding: .ascii) ?? ""
                    let fsize = ver == 4 ? readSynchsafe(data, p + 4) : be32(data, p + 4)
                    guard fsize >= 0, p + 10 + fsize <= tagEnd else { break }
                    let body = Data(data[(p + 10)..<(p + 10 + fsize)])
                    let textFrameIsOurs = (id == "USLT" || id == "SYLT")
                    let ext = Data(idBytes)
                    let validID = ext.allSatisfy { ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x30 && $0 <= 0x39) }
                    if !textFrameIsOurs, validID {
                        frames.append((id, body))
                    }
                    p += 10 + fsize
                }
            } else if ver == 2 {
                throw TagError.invalidFile("ID3v2.2 标签不支持改写")
            }
            audioStart = tagEnd + ((flags & 0x10) != 0 ? 10 : 0)
            audioStart = min(audioStart, data.count)
        }
        let audio = Data(data[audioStart...])

        var uslt = Data([0x03]) // UTF-8
        uslt.append(contentsOf: Array("eng".utf8))
        uslt.append(0x00) // empty content descriptor
        uslt.append(contentsOf: Array(lyrics.utf8))

        func frame(_ id: String, _ body: Data) -> Data {
            var d = Data(id.utf8)
            d.append(contentsOf: synchsafeBytes(body.count))
            d.append(contentsOf: [0, 0]) // flags
            d.append(body)
            return d
        }

        var payload = Data()
        for f in frames { payload.append(frame(f.id, f.body)) }
        payload.append(frame("USLT", uslt))

        var out = Data("ID3".utf8)
        out.append(contentsOf: [0x04, 0x00, 0x00])
        out.append(contentsOf: synchsafeBytes(payload.count))
        out.append(payload)
        out.append(audio)
        return out
    }

    // MARK: - MP4 / M4A

    private struct Atom {
        let type: String
        let start: Int
        let end: Int
        let payloadStart: Int
    }

    private static func atoms(_ data: Data, _ start: Int, _ end: Int) -> [Atom] {
        var out: [Atom] = []
        var p = start
        while p + 8 <= end {
            var size = be32(data, p)
            let type = String(bytes: data[(p + 4)..<(p + 8)], encoding: .isoLatin1) ?? ""
            var header = 8
            if size == 1 {
                if p + 16 > end { break }
                let hi = UInt64(be32(data, p + 8))
                let lo = UInt64(be32(data, p + 12))
                let s64 = (hi << 32) | lo
                guard s64 <= UInt64(Int.max) else { break }
                size = Int(s64)
                header = 16
            } else if size == 0 {
                size = end - p
            }
            if size < header || p + size > end { break }
            out.append(Atom(type: type, start: p, end: p + size, payloadStart: p + header))
            p += size
        }
        return out
    }

    private static func topAtoms(_ data: Data) -> [Atom] {
        atoms(data, 0, data.count)
    }

    private static func makeAtom(_ type: String, _ payload: Data) -> Data {
        guard let typeBytes = type.data(using: .isoLatin1), typeBytes.count == 4 else { return Data() }
        var d = Data()
        appendBE32(&d, 8 + payload.count)
        d.append(typeBytes)
        d.append(payload)
        return d
    }

    private static func mp4Embed(_ data: Data, lyrics: String) throws -> Data {
        let top = topAtoms(data)
        guard let moovIdx = top.firstIndex(where: { $0.type == "moov" }) else {
            throw TagError.invalidFile("找不到 moov atom")
        }
        var out = Data()
        out.reserveCapacity(data.count + lyrics.utf8.count + 200)
        for (i, a) in top.enumerated() {
            if i == moovIdx {
                out.append(rebuildMoov(data, a, lyrics: lyrics))
            } else {
                out.append(data[a.start..<a.end])
            }
        }
        return out
    }

    private static func rebuildMoov(_ data: Data, _ a: Atom, lyrics: String) -> Data {
        let kids = atoms(data, a.payloadStart, a.end)
        var payload = Data()
        var sawUdta = false
        for k in kids {
            if k.type == "udta" {
                sawUdta = true
                payload.append(rebuildUdta(data, k, lyrics: lyrics))
            } else {
                payload.append(data[k.start..<k.end])
            }
        }
        if !sawUdta { payload.append(makeUdta(lyrics: lyrics)) }
        return makeAtom("moov", payload)
    }

    private static func rebuildUdta(_ data: Data, _ a: Atom, lyrics: String) -> Data {
        let kids = atoms(data, a.payloadStart, a.end)
        var payload = Data()
        var sawMeta = false
        for k in kids {
            if k.type == "meta" {
                sawMeta = true
                payload.append(rebuildMeta(data, k, lyrics: lyrics))
            } else {
                payload.append(data[k.start..<k.end])
            }
        }
        if !sawMeta { payload.append(makeMeta(lyrics: lyrics)) }
        return makeAtom("udta", payload)
    }

    private static func rebuildMeta(_ data: Data, _ a: Atom, lyrics: String) -> Data {
        guard a.payloadStart + 4 <= a.end else { return makeMeta(lyrics: lyrics) }
        var payload = Data(data[a.payloadStart..<(a.payloadStart + 4)]) // version/flags
        let kids = atoms(data, a.payloadStart + 4, a.end)
        var sawIlst = false
        for k in kids {
            if k.type == "ilst" {
                sawIlst = true
                payload.append(rebuildIlst(data, k, lyrics: lyrics))
            } else {
                payload.append(data[k.start..<k.end])
            }
        }
        if !sawIlst { payload.append(makeIlst(lyrics: lyrics)) }
        return makeAtom("meta", payload)
    }

    private static func rebuildIlst(_ data: Data, _ a: Atom, lyrics: String) -> Data {
        let items = atoms(data, a.payloadStart, a.end)
        var payload = Data()
        for it in items where it.type != "©lyr" {
            payload.append(data[it.start..<it.end])
        }
        payload.append(makeLyricItem(lyrics: lyrics))
        return makeAtom("ilst", payload)
    }

    private static func makeLyricItem(lyrics: String) -> Data {
        var dataPayload = Data([0x00, 0x00, 0x00, 0x01]) // UTF-8
        dataPayload.append(contentsOf: [0, 0, 0, 0])    // locale
        dataPayload.append(contentsOf: Array(lyrics.utf8))
        return makeAtom("©lyr", makeAtom("data", dataPayload))
    }

    private static func makeIlst(lyrics: String) -> Data {
        makeAtom("ilst", makeLyricItem(lyrics: lyrics))
    }

    private static func makeHdlr() -> Data {
        var p = Data([0, 0, 0, 0])          // version/flags
        p.append(contentsOf: [0, 0, 0, 0]) // pre_defined
        p.append(contentsOf: Array("mdir".utf8))
        p.append(contentsOf: Array("appl".utf8))
        p.append(contentsOf: [0, 0, 0, 0])
        p.append(contentsOf: [0, 0, 0, 0])
        p.append(0x00) // empty name
        return makeAtom("hdlr", p)
    }

    private static func makeMeta(lyrics: String) -> Data {
        var p = Data([0, 0, 0, 0])
        p.append(makeHdlr())
        p.append(makeIlst(lyrics: lyrics))
        return makeAtom("meta", p)
    }

    private static func makeUdta(lyrics: String) -> Data {
        makeAtom("udta", makeMeta(lyrics: lyrics))
    }

    // MARK: - FLAC

    private static func parseVorbisComments(_ payload: Data) -> [(key: String, value: String)] {
        guard payload.count >= 8 else { return [] }
        var p = payload.startIndex
        let base = payload.startIndex
        func readLE(_ i: Int) -> Int {
            Int(payload[base + i]) | (Int(payload[base + i + 1]) << 8) | (Int(payload[base + i + 2]) << 16) | (Int(payload[base + i + 3]) << 24)
        }
        let vendorLen = readLE(0)
        guard vendorLen >= 0, 4 + vendorLen + 4 <= payload.count else { return [] }
        var off = 4 + vendorLen
        let count = readLE(off)
        off += 4
        var out: [(key: String, value: String)] = []
        for _ in 0..<count {
            guard off + 4 <= payload.count else { break }
            let len = readLE(off)
            off += 4
            guard len >= 0, off + len <= payload.count else { break }
            let s = String(data: payload[(base + off)..<(base + off + len)], encoding: .utf8) ?? ""
            if let eq = s.firstIndex(of: "=") {
                out.append((String(s[..<eq]), String(s[s.index(after: eq)...])))
            }
            off += len
        }
        return out
    }

    private static func buildVorbisComment(vendor: String, entries: [(key: String, value: String)]) -> Data {
        var d = Data()
        let v = Array(vendor.utf8)
        appendLE32(&d, v.count)
        d.append(contentsOf: v)
        appendLE32(&d, entries.count)
        for e in entries {
            let bytes = Array((e.key + "=" + e.value).utf8)
            appendLE32(&d, bytes.count)
            d.append(contentsOf: bytes)
        }
        return d
    }

    private static func flacEmbed(_ data: Data, lyrics: String) throws -> Data {
        guard data.count > 4, data[0] == 0x66, data[1] == 0x4C, data[2] == 0x61, data[3] == 0x43 else {
            throw TagError.invalidFile("不是 FLAC 文件")
        }
        var p = 4
        var blocks: [(type: UInt8, payload: Data)] = []
        while p + 4 <= data.count {
            let last = (data[p] & 0x80) != 0
            let type = data[p] & 0x7F
            let len = (Int(data[p + 1]) << 16) | (Int(data[p + 2]) << 8) | Int(data[p + 3])
            guard p + 4 + len <= data.count else { throw TagError.invalidFile("FLAC 元数据块越界") }
            blocks.append((type, Data(data[(p + 4)..<(p + 4 + len)])))
            p += 4 + len
            if last { break }
        }
        let audio = Data(data[p...])

        var found = false
        var newBlocks: [(type: UInt8, payload: Data)] = []
        for b in blocks {
            if b.type == 4 {
                if !found {
                    found = true
                    let parsed = parseVorbisComments(b.payload)
                    let vendor = parsed.isEmpty ? "eavesparrow" : "eavesparrow"
                    var entries = parsed.filter { $0.key.uppercased() != "LYRICS" }
                    entries.append(("LYRICS", lyrics))
                    _ = vendor
                    newBlocks.append((4, buildVorbisComment(vendor: "eavesparrow", entries: entries)))
                }
            } else {
                newBlocks.append(b)
            }
        }
        if !found {
            newBlocks.append((4, buildVorbisComment(vendor: "eavesparrow", entries: [("LYRICS", lyrics)])))
        }

        var out = Data("fLaC".utf8)
        for (i, b) in newBlocks.enumerated() {
            let isLast = (i == newBlocks.count - 1)
            out.append((isLast ? 0x80 : 0x00) | b.type)
            out.append(UInt8((b.payload.count >> 16) & 0xFF))
            out.append(UInt8((b.payload.count >> 8) & 0xFF))
            out.append(UInt8(b.payload.count & 0xFF))
            out.append(b.payload)
        }
        out.append(audio)
        return out
    }
}
