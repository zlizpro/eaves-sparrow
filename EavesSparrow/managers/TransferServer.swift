//
//  TransferServer.swift
//  eavesparrow
//
//  扫码网页传 MVP 的本地 HTTP 服务：
//  GET  /?t=<token>                 手机端页面（内嵌 HTML）
//  POST /api/upload?t=&name=<name>  原始二进制 body 流式写盘（不整块进内存）
//  GET  /api/files?t=               列出搁架里可下载的文件（JSON）
//  GET  /api/download/<id>?t=       下发文件
//  POST /api/cancel?t=              手机端取消（占位）
//  GET  /api/ping?t=                探活
//
//  只有持有一次性 token 的请求才能访问；token 错一律 403。
//

import Foundation
import Network

final class TransferServer {
    struct FileInfo {
        let id: String
        let name: String
        let size: Int64
        let url: URL
    }

    struct HTTPRequest {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
    }

    private final class ConnectionState {
        var buffer = Data()
        var headersParsed = false
        var request: HTTPRequest?
        var uploadHandle: FileHandle?
        var uploadURL: URL?
        var uploadName = ""
        var received: Int64 = 0
        var contentLength: Int64 = 0
    }

    let token: String
    let inboxDir: URL
    let maxFileSize: Int64
    let filesProvider: () -> [FileInfo]

    // 回调（统一在 main 队列上调用）
    var onPort: ((UInt16) -> Void)?
    var onUploadBegin: ((String, Int64) -> Void)?
    var onUploadProgress: ((String, Int64, Int64) -> Void)?
    var onUploadFinish: ((URL, String) -> Void)?
    var onActivity: (() -> Void)?
    var onLog: ((String) -> Void)?

    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.zliz.eavesparrow.transfer.server", qos: .userInitiated)

    init(token: String, inboxDir: URL, maxFileSize: Int64, filesProvider: @escaping () -> [FileInfo]) throws {
        self.token = token
        self.inboxDir = inboxDir
        self.maxFileSize = maxFileSize
        self.filesProvider = filesProvider
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        self.listener = try NWListener(using: params)
    }

    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if let p = self.listener.port?.rawValue {
                    DispatchQueue.main.async { self.onPort?(p) }
                }
            case .failed(let error):
                self.log("listener failed: \(error)")
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
    }

    private func log(_ msg: String) {
        #if DEBUG
        NSLog("[transfer] %@", msg)
        #endif
        onLog?(msg)
    }

    // MARK: - 连接处理

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        pump(conn, ConnectionState())
    }

    private func pump(_ conn: NWConnection, _ st: ConnectionState) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if let data, !data.isEmpty { st.buffer.append(data) }

            if !st.headersParsed {
                if let range = st.buffer.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: st.buffer[..<range.lowerBound], as: UTF8.self)
                    st.buffer = Data(st.buffer[range.upperBound...])
                    guard let req = Self.parseRequest(head) else {
                        self.send(conn, status: 400, type: "text/plain", body: Data("Bad Request".utf8))
                        return
                    }
                    st.request = req
                    st.headersParsed = true
                    DispatchQueue.main.async { self.onActivity?() }
                    if req.method == "POST", req.path == "/api/upload" {
                        self.beginUpload(conn, st, req: req)
                    } else {
                        self.route(conn, req)
                    }
                    return
                }
                if isComplete || error != nil { conn.cancel() } else { self.pump(conn, st) }
                return
            }

            // 头部已解析：继续喂上传 body
            self.feedUpload(conn, st)
        }
    }

    // MARK: - 上传

    private func beginUpload(_ conn: NWConnection, _ st: ConnectionState, req: HTTPRequest) {
        guard req.query["t"] == token else {
            send(conn, status: 403, type: "text/plain", body: Data("Forbidden".utf8))
            return
        }
        let len = Int64(req.headers["content-length"] ?? "") ?? 0
        guard len > 0 else {
            send(conn, status: 400, type: "text/plain", body: Data("Missing Content-Length".utf8))
            return
        }
        guard len <= maxFileSize else {
            send(conn, status: 413, type: "text/plain", body: Data("File too large".utf8))
            return
        }
        let name = Self.sanitizeFileName(req.query["name"] ?? "")
        try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        let url = Self.uniqueURL(in: inboxDir, name: name)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let fh = try? FileHandle(forWritingTo: url)
        else {
            send(conn, status: 500, type: "text/plain", body: Data("Cannot write file".utf8))
            return
        }
        st.uploadHandle = fh
        st.uploadURL = url
        st.uploadName = name
        st.contentLength = len
        st.received = 0

        DispatchQueue.main.async { [weak self] in self?.onUploadBegin?(name, len) }
        feedUpload(conn, st)
    }

    private func feedUpload(_ conn: NWConnection, _ st: ConnectionState) {
        if st.uploadHandle == nil {           // 未通过 token 校验等 → 结束
            conn.cancel()
            return
        }
        if !st.buffer.isEmpty {
            let chunk = st.buffer
            st.buffer.removeAll(keepingCapacity: false)
            try? st.uploadHandle?.write(contentsOf: chunk)
            st.received += Int64(chunk.count)
            let name = st.uploadName
            let received = st.received
            let total = st.contentLength
            DispatchQueue.main.async { [weak self] in
                self?.onUploadProgress?(name, received, total)
            }
        }
        if st.received >= st.contentLength {
            finishUpload(conn, st)
        } else {
            pump(conn, st)
        }
    }

    private func finishUpload(_ conn: NWConnection, _ st: ConnectionState) {
        try? st.uploadHandle?.close()
        st.uploadHandle = nil
        guard let url = st.uploadURL else { conn.cancel(); return }
        let name = st.uploadName
        let body = (try? JSONSerialization.data(withJSONObject: ["ok": true, "name": name])) ?? Data("{\"ok\":true}".utf8)
        send(conn, status: 200, type: "application/json; charset=utf-8", body: body)
        DispatchQueue.main.async { [weak self] in
            self?.onUploadFinish?(url, name)
            self?.log("upload finished: \(name)")
        }
    }

    // MARK: - 路由

    private func route(_ conn: NWConnection, _ req: HTTPRequest) {
        if req.path == "/favicon.ico" {
            send(conn, status: 204, type: "text/plain", body: Data())
            return
        }
        if req.path == "/" || req.path == "/index.html" {
            guard req.query["t"] == token else {
                send(conn, status: 403, type: "text/plain", body: Data("Forbidden".utf8))
                return
            }
            send(conn, status: 200, type: "text/html; charset=utf-8", body: Data(TransferWebPage.html.utf8))
            return
        }
        guard req.query["t"] == token else {
            send(conn, status: 403, type: "text/plain", body: Data("Forbidden".utf8))
            return
        }
        switch req.path {
        case "/api/files":
            let list = filesProvider().map { ["id": $0.id, "name": $0.name, "size": $0.size] as [String: Any] }
            let data = (try? JSONSerialization.data(withJSONObject: ["files": list])) ?? Data("{\"files\":[]}".utf8)
            send(conn, status: 200, type: "application/json; charset=utf-8", body: data)

        case "/api/ping":
            send(conn, status: 200, type: "application/json; charset=utf-8", body: Data("{\"ok\":true}".utf8))

        case "/api/cancel":
            send(conn, status: 200, type: "application/json; charset=utf-8", body: Data("{\"ok\":true}".utf8))

        default:
            if req.path.hasPrefix("/api/download/") {
                let id = String(req.path.dropFirst("/api/download/".count))
                guard let file = filesProvider().first(where: { $0.id == id }) else {
                    send(conn, status: 404, type: "text/plain", body: Data("Not Found".utf8))
                    return
                }
                sendFile(conn, file: file)
            } else {
                send(conn, status: 404, type: "text/plain", body: Data("Not Found".utf8))
            }
        }
    }

    private func sendFile(_ conn: NWConnection, file: FileInfo) {
        guard let fh = try? FileHandle(forReadingFrom: file.url) else {
            send(conn, status: 404, type: "text/plain", body: Data("Not Found".utf8))
            return
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? Int64) ?? 0
        let encoded = file.name.addingPercentEncoding(withAllowedCharacters: .rfc3986Unreserved) ?? "file"
        let head = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: application/octet-stream\r\n"
            + "Content-Length: \(size)\r\n"
            + "Content-Disposition: attachment; filename*=UTF-8''\(encoded)\r\n"
            + "Connection: close\r\n\r\n"
        conn.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] _ in
            self?.pumpFile(conn, fh)
        })
    }

    private func pumpFile(_ conn: NWConnection, _ fh: FileHandle) {
        let chunk = (try? fh.read(upToCount: 512 * 1024)) ?? Data()
        guard !chunk.isEmpty else {
            try? fh.close()
            conn.cancel()
            return
        }
        conn.send(content: chunk, completion: .contentProcessed { [weak self] _ in
            guard let self else { conn.cancel(); return }
            self.queue.async { self.pumpFile(conn, fh) }
        })
    }

    // MARK: - 响应

    private func send(_ conn: NWConnection, status: Int, type: String, body: Data) {
        let reason = Self.reason(for: status)
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private static func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 413: return "Payload Too Large"
        default: return "Internal Server Error"
        }
    }

    // MARK: - 解析 & 文件名净化

    static func parseRequest(_ head: String) -> HTTPRequest? {
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let comps = URLComponents(string: "http://localhost" + (target.hasPrefix("/") ? target : "/" + target))
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        let path = comps?.path ?? "/"
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let c = line.firstIndex(of: ":") else { continue }
            let k = line[..<c].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            headers[k] = v
        }
        return HTTPRequest(method: method, path: path, query: query, headers: headers)
    }

    /// 只保留文件名本体：去路径、控制字符、非法字符
    static func sanitizeFileName(_ raw: String) -> String {
        var name = raw
        if let decoded = name.removingPercentEncoding { name = decoded }
        name = name.components(separatedBy: "/").last ?? name
        name = name.components(separatedBy: "\\").last ?? name
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        name = name.components(separatedBy: illegal).joined(separator: "_")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "." || name == ".." { name = "未命名文件" }
        if name.count > 160 {
            let ext = (name as NSString).pathExtension
            let base = (name as NSString).deletingPathExtension
            name = String(base.prefix(140)) + (ext.isEmpty ? "" : "." + ext)
        }
        return name
    }

    static func uniqueURL(in dir: URL, name: String) -> URL {
        var candidate = dir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var i = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let n = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            candidate = dir.appendingPathComponent(n)
            i += 1
        }
        return candidate
    }
}

private extension CharacterSet {
    static let rfc3986Unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
