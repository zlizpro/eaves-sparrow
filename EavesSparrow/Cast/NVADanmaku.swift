import Foundation
import Compression

/// Danmaku: download `https://comment.bilibili.com/<cid>.xml` and convert to an ASS subtitle
/// file that mpv can load with `sub-add` (port of Macast NVA's DanmakuManager).
enum NVADanmaku {
    struct Item {
        let time: Double
        let mode: Int
        let size: Int
        let color: Int
        let pool: Int
        let sender: String
        let text: String
    }

    static var subFilePath: String {
        NSHomeDirectory() + "/Library/Application Support/EavesSparrow/Cast/macast.ass"
    }

    // MARK: - download + convert

    /// Returns true when an ASS file was written to `path`.
    @discardableResult
    static func download(cid: String, to path: String) -> Bool {
        guard !cid.isEmpty else { return false }
        let api = "https://comment.bilibili.com/\(cid).xml"
        guard var data = BiliAPI.httpGET(api) else {
            Log.shared.error("NVA danmaku: download failed cid=\(cid)")
            return false
        }
        // The endpoint answers `Content-Encoding: deflate` (raw deflate); URLSession normally
        // inflates it, but guard against a still-compressed body.
        if data.count >= 2, data[data.startIndex] != UInt8(ascii: "<") {
            if let inflated = inflateRaw(data) { data = inflated }
        }
        guard let items = parseXML(data), !items.isEmpty else {
            Log.shared.error("NVA danmaku: parse failed cid=\(cid) (\(data.count) bytes)")
            return false
        }
        let ass = buildASS(items: items, api: api)
        do {
            try ass.write(toFile: path, atomically: true, encoding: .utf8)
            Log.shared.info("NVA danmaku: wrote \(items.count) comments → \(path)")
            return true
        } catch {
            Log.shared.error("NVA danmaku: write failed: \(error.localizedDescription)")
            return false
        }
    }

    static func inflateRaw(_ data: Data) -> Data? {
        let dstCap = max(data.count * 12, 1 << 20)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCap)
        defer { dst.deallocate() }
        let n = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            compression_decode_buffer(dst, dstCap, src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                      nil, COMPRESSION_ZLIB)
        }
        return n > 0 ? Data(bytes: dst, count: n) : nil
    }

    // MARK: - XML

    final class XMLDelegate: NSObject, XMLParserDelegate {
        var items: [Item] = []
        private var inD = false
        private var p = ""
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            if elementName == "d" {
                inD = true
                p = attributeDict["p"] ?? ""
                text = ""
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inD { text += string }
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            guard elementName == "d", inD else { return }
            inD = false
            let a = p.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard a.count >= 6, let t = Double(a[0]) else { return }
            items.append(Item(time: t, mode: Int(a[1]) ?? 1, size: Int(a[2]) ?? 25,
                              color: Int(a[3]) ?? 16777215, pool: Int(a[5]) ?? 0,
                              sender: a.count > 8 ? a[8] : "", text: text))
        }
    }

    static func parseXML(_ data: Data) -> [Item]? {
        let d = XMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = d
        guard parser.parse() else { return d.items.isEmpty ? nil : d.items }
        return d.items
    }

    // MARK: - ASS

    /// Port of Macast's DanmakuManager.get_danmaku ASS builder (638×447 canvas).
    static func buildASS(items: [Item], api: String) -> String {
        let existTime = 10.0
        let resX = 638
        let resY = 447
        let lines = resY / 25
        var layers = [[Double]](repeating: [Double](repeating: -1, count: lines), count: 4)

        func sec2str(_ t: Double) -> String {
            let sec = Int(t)
            return String(format: "%d:%02d:%02d.%02d", sec / 3600, (sec % 3600) / 60, sec % 60, Int(t * 100) % 100)
        }

        func int2color(_ colorInt: Int) -> (String, String) {
            if colorInt == 16777215 { return ("dark", "") }
            var hex = Array(String(colorInt, radix: 16))
            if hex.count < 6 { hex = Array(repeating: "0", count: 6 - hex.count) + hex }
            let hx = hex.map { String($0) }
            let r = Int(hx[0] + hx[1], radix: 16) ?? 0
            let g = Int(hx[2] + hx[3], radix: 16) ?? 0
            let b = Int(hx[4] + hx[5], radix: 16) ?? 0
            let gray = (Double(r) * 299 + Double(g) * 587 + Double(b) * 114) / 1000
            let border = gray < 60 ? "light" : "dark"
            let colorStr = hx[4] + hx[5] + hx[2] + hx[3] + hx[0] + hx[1]
            return (border, "\\c&H\(colorStr)&")
        }

        func createPosition(_ type: Int, _ layerIndexIn: Int, _ text: String, _ fontSize: Int, _ start: Double) -> String {
            var layerIndex = layerIndexIn > 1 ? 1 : layerIndexIn
            var y = -100
            var positionStr = ""
            if type == 5 {                       // top
                layerIndex = 2
                for i in 0..<lines where !(start < layers[2][i]) {
                    layers[2][i] = start + existTime
                    y = i * 25
                    break
                }
                positionStr = "\\an8\\pos(\(resX / 2),\(y))"
            } else if type == 4 {                // bottom
                layerIndex = 3
                for i in 0..<lines where !(start < layers[3][i]) {
                    layers[3][i] = start + existTime
                    y = resY - i * 25
                    break
                }
                positionStr = "\\an2\\pos(\(resX / 2),\(y))"
            } else {                             // scroll
                let length = text.count * fontSize
                let textTime = Double(resX) * existTime / (Double(resX) + Double(length))
                for i in 0..<lines where !(start + textTime < layers[layerIndex][i]) {
                    layers[layerIndex][i] = start + existTime
                    y = i * 25
                    break
                }
                positionStr = "\\move(\(resX),\(y),\(-length),\(y))"
            }
            var font = ""
            if fontSize == 18 { font = "\\fs18" } else if fontSize == 36 { font = "\\fs36" }
            return positionStr + font
        }

        var ass = """
        [Script Info]
        Title: 弹幕
        Original Script: \(api)
        Script Updated By: https://github.com/xfangfang/Macast-Plugin
        Update Details: xml to ass
        ScriptType: V4.00+
        Collisions: Normal

        PlayResX: 638
        PlayResY: 447
        PlayDepth: 8
        Timer: 100.0
        WrapStyle: 2


        [v4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: dark, sans-serif, 25, &H36FFFFFF, &H36FFFFFF, &H36000000, &H36000000, 1, 0, 0, 0, 100, 100, 0.00, 0.00, 1, 1, 0, 7, 0, 0, 0, 0
        Style: light, sans-serif, 25, &H36FFFFFF, &H36FFFFFF, &H36FFFFFF, &H36000000, 1, 0, 0, 0, 100, 100, 0.00, 0.00, 1, 1, 0, 7, 0, 0, 0, 0

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

        """
        for it in items.sorted(by: { $0.time < $1.time }) where it.mode < 7 {
            let start = it.time
            let end = start + existTime
            let pos = createPosition(it.mode, it.pool, it.text, it.size, start)
            let (style, color) = int2color(it.color)
            ass += "Dialogue: \(it.pool),\(sec2str(start)),\(sec2str(end)),\(style),\(it.sender),0000,0000,0000,,{\(pos)\(color)}\(it.text)\n"
        }
        return ass
    }
}
