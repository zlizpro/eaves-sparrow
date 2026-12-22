import Foundation
import Darwin

struct HTTPRequest {
    let method: String
    let path: String
    /// Raw query string (after '?'), e.g. "query=log" or "p=1".
    var query: String = ""
    let headers: [String: String]   // lower-cased keys
    let body: Data
    let peerIP: String
    /// True when the request line used the NVA protocol token (e.g. `SETUP / NVA/1.0`).
    var nvaProtocol: Bool = false
    /// Bodies > 1 MB are streamed to this temp file instead of being buffered in memory.
    /// The handler may move it; the server removes whatever remains afterwards.
    var bodyFile: URL? = nil
}

struct HTTPResponse {
    var status: Int = 200
    var headers: [String: String] = [:]
    var body: Data = Data()
    /// 若设置，writeResponse 会流式发送该文件（Content-Length 取文件大小，body 忽略）
    var bodyFile: URL? = nil
    var isSOAP = false
    /// Overrides the status-line protocol (NVA answers `NVA/1.0 200 OK`).
    var protocolName: String? = nil
    /// Called after the response was written with the raw client socket; the server then
    /// stops touching it (used to hand a SETUP connection over to the NVA binary protocol).
    var handoff: ((Int32) -> Void)? = nil

    init(status: Int = 200, headers: [String: String] = [:], body: Data = Data(), isSOAP: Bool = false) {
        self.status = status
        self.headers = headers
        self.body = body
        self.isSOAP = isSOAP
    }

    init(status: Int = 200, contentType: String, body: String) {
        self.status = status
        self.headers = ["Content-Type": contentType]
        self.body = Data(body.utf8)
    }
}

/// POSIX HTTP/1.1 server: GET / POST / SUBSCRIBE / UNSUBSCRIBE, one request per connection.
final class HTTPServer {
    typealias Handler = (HTTPRequest) -> HTTPResponse

    enum ServerError: Error, CustomStringConvertible {
        case socketFailed(Int32)
        case bindFailed(Int32)
        case listenFailed(Int32)
        var description: String {
            switch self {
            case .socketFailed(let e): return "socket() failed errno=\(e)"
            case .bindFailed(let e): return "bind() failed errno=\(e)"
            case .listenFailed(let e): return "listen() failed errno=\(e)"
            }
        }
    }

    /// 单请求体上限（防止局域网任意大上传把磁盘写满）
    static let maxRequestBodyBytes = 2 * 1024 * 1024 * 1024

    private var listenSock: Int32 = -1
    private(set) var port: UInt16 = 0
    private var running = false
    private let handler: Handler
    private let serverHeader: String

    init(serverHeader: String, handler: @escaping Handler) {
        self.serverHeader = serverHeader
        self.handler = handler
    }

    func start(preferredPort: UInt16 = 0) throws {
        listenSock = socket(AF_INET, SOCK_STREAM, 0)
        guard listenSock >= 0 else { throw ServerError.socketFailed(errno) }
        var yes: Int32 = 1
        setsockopt(listenSock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = preferredPort.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY

        let br = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(listenSock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard br == 0 else {
            let e = errno
            close(listenSock)
            listenSock = -1
            throw ServerError.bindFailed(e)
        }
        guard listen(listenSock, 32) == 0 else {
            let e = errno
            close(listenSock)
            listenSock = -1
            throw ServerError.listenFailed(e)
        }

        var bound = sockaddr_in()
        var blen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(listenSock, sa, &blen)
            }
        }
        port = UInt16(bigEndian: bound.sin_port)

        running = true
        Thread.detachNewThread { [self] in self.acceptLoop() }
    }

    func stop() {
        running = false
        if listenSock >= 0 {
            close(listenSock)
            listenSock = -1
        }
    }

    private func acceptLoop() {
        while running {
            var from = sockaddr_in()
            var flen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &from) { p -> Int32 in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(listenSock, sa, &flen)
                }
            }
            if client < 0 {
                if running { usleep(100_000) }
                continue
            }
            let peer = String(cString: inet_ntoa(from.sin_addr))
            DispatchQueue.global().async { [self] in serve(client: client, peer: peer) }
        }
    }

    private func serve(client: Int32, peer: String) {
        var handedOff = false
        defer { if !handedOff { close(client) } }
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let crlfTerm = Data("\r\n\r\n".utf8)
        let lfTerm = Data("\n\n".utf8)
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        var served = 0

        // HTTP/1.1 keep-alive: one connection may carry several requests (some DLNA stacks reuse
        // the description.xml connection for the SOAP calls that follow — closing it made the
        // phone's second cast silently never arrive).
        while true {
            var headEnd: Data.Index?
            while true {
                if let r = data.range(of: crlfTerm) { headEnd = r.upperBound; break }
                if let r = data.range(of: lfTerm) { headEnd = r.upperBound; break }
                if data.count >= 32768 { break }
                let n = recv(client, &buf, buf.count, 0)
                if n <= 0 {
                    if !data.isEmpty {
                        Log.shared.info("HTTP drop from \(peer): \(n < 0 ? "recv timeout" : "eof") after \(data.count)B without header end")
                    }
                    return
                }
                data.append(buf, count: n)
            }
            guard let bodyStart = headEnd else {
                Log.shared.info("HTTP drop from \(peer): header > 32KB")
                return
            }

            let headText = String(decoding: data.subdata(in: 0..<bodyStart), as: UTF8.self)
                .replacingOccurrences(of: "\r\n", with: "\n")
            let lines = headText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let requestLine = lines.first else { return }
            let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else {
                Log.shared.info("HTTP drop from \(peer): bad request line \(String(requestLine.prefix(80)))")
                return
            }
            let method = parts[0].uppercased()
            let proto = parts.count >= 3 ? parts[2] : ""
            let isNVA = proto.hasPrefix("NVA")
            var rawPath = parts[1]
            var query = ""
            if let q = rawPath.firstIndex(of: "?") {
                query = String(rawPath[rawPath.index(after: q)...])
                rawPath = String(rawPath[..<q])
            }
            let path = rawPath

            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let idx = line.firstIndex(of: ":") else { continue }
                let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }

            let contentLength = max(0, Int(headers["content-length"] ?? "0") ?? 0)
            if contentLength > HTTPServer.maxRequestBodyBytes {
                Log.shared.info("HTTP reject from \(peer): body \(contentLength) B exceeds limit")
                let tooBig = HTTPResponse(status: 413, contentType: "text/plain", body: "Payload Too Large")
                writeResponse(tooBig, to: client, keepAlive: false)
                return
            }
            let inlineMax = 1_048_576
            var body = Data()
            var bodyFile: URL? = nil
            var leftover = Data()
            if contentLength > inlineMax {
                // Large body (file upload): stream straight to a temp file instead of buffering.
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("macast-upload-\(UUID().uuidString).tmp")
                FileManager.default.createFile(atPath: tmp.path, contents: nil)
                guard let fh = FileHandle(forWritingAtPath: tmp.path) else { return }
                var remaining = contentLength
                let have = min(data.count - bodyStart, contentLength)
                if have > 0 {
                    fh.write(data.subdata(in: bodyStart..<(bodyStart + have)))
                    remaining -= have
                }
                if data.count - bodyStart > contentLength {
                    leftover = data.subdata(in: (bodyStart + contentLength)..<data.count)
                }
                while remaining > 0 {
                    let n = recv(client, &buf, buf.count, 0)
                    if n <= 0 { break }   // timeout / eof in the middle of the body
                    let take = min(n, remaining)
                    fh.write(Data(buf[0..<take]))
                    remaining -= take
                    if take < n { leftover = Data(buf[take..<n]) }
                }
                try? fh.close()
                if remaining > 0 {
                    try? FileManager.default.removeItem(at: tmp)
                    Log.shared.info("HTTP upload truncated from \(peer): \(remaining) bytes missing")
                    return
                }
                bodyFile = tmp
            } else {
                while data.count - bodyStart < contentLength {
                    let n = recv(client, &buf, buf.count, 0)
                    if n <= 0 { break }
                    data.append(buf, count: n)
                }
                let bodyEnd = min(data.count, bodyStart + contentLength)
                body = data.subdata(in: bodyStart..<bodyEnd)
                if bodyEnd < data.count { leftover = data.subdata(in: bodyEnd..<data.count) }
            }

            var req = HTTPRequest(method: method, path: path, query: query, headers: headers, body: body, peerIP: peer, nvaProtocol: isNVA)
            req.bodyFile = bodyFile
            let resp = handler(req)
            if let bf = bodyFile { try? FileManager.default.removeItem(at: bf) }   // handler may have moved it
            let clientConn = headers["connection"]?.lowercased() ?? ""
            let keepAlive = resp.handoff == nil && bodyFile == nil && clientConn != "close"
                && (proto.hasPrefix("HTTP/1.1") || clientConn == "keep-alive")
            writeResponse(resp, to: client, keepAlive: keepAlive)
            Log.shared.info("HTTP \(method) \(path)\(isNVA ? " [NVA]" : "") from \(peer) → \(resp.status)")
            if let handoff = resp.handoff {
                handedOff = true   // socket ownership passes to the NVA connection handler
                handoff(client)
                return
            }
            served += 1
            if !keepAlive || served >= 100 { return }
            data = leftover
        }
    }

    private func writeResponse(_ resp: HTTPResponse, to client: Int32, keepAlive: Bool) {
        let reason: String
        switch resp.status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 409: reason = "Conflict"
        case 412: reason = "Precondition Failed"
        case 413: reason = "Payload Too Large"
        case 422: reason = "Unprocessable Entity"
        case 429: reason = "Too Many Requests"
        case 500: reason = "Internal Server Error"
        default: reason = "Error"
        }
        var contentLength = resp.body.count
        if let bf = resp.bodyFile,
           let attrs = try? FileManager.default.attributesOfItem(atPath: bf.path),
           let n = attrs[.size] as? Int { contentLength = n }
        var headers = resp.headers
        headers["Content-Length"] = String(contentLength)
        headers["Connection"] = keepAlive ? "keep-alive" : "close"
        headers["Server"] = serverHeader
        if resp.isSOAP { headers["EXT"] = "" }

        var head = "\(resp.protocolName ?? "HTTP/1.1") \(resp.status) \(reason)\r\n"
        for (k, v) in headers { head += "\(k): \(v)\r\n" }
        head += "\r\n"
        Self.writeAll(Data(head.utf8), to: client)

        if let bf = resp.bodyFile {
            // 大文件（收件箱下载）流式发送，避免整个读进内存
            if let fh = try? FileHandle(forReadingFrom: bf) {
                defer { try? fh.close() }
                while true {
                    let chunk = fh.readData(ofLength: 256 * 1024)
                    if chunk.isEmpty { break }
                    if !Self.writeAll(chunk, to: client) { break }
                }
            }
        } else if !resp.body.isEmpty {
            _ = Self.writeAll(resp.body, to: client)
        }
    }

    /// 把 data 全部写进 socket；返回是否成功
    @discardableResult
    private static func writeAll(_ data: Data, to client: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                let n = send(client, base.advanced(by: sent), raw.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }
}
