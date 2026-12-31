import Foundation

/// HTTP routing: description.xml / SCPD / SOAP control / GENA subscribe.
final class Router {
    private final class Box<T>: @unchecked Sendable { var value: T? }

    let core: DLNACore
    let gena: GENAEventPump
    let friendlyName: String
    let uuid: String
    let serverHeader: String
    /// Cast receiver forwarder callback: (action ["load"|"stop"], url, title).
    var onCastForward: (@Sendable (String, String, String) -> Void)?
    /// NVA (哔哩必连) connection manager; nil when NVA is off.
    var nva: NVAManager?
    var nvaEnabled = false
    /// GuoDuo TV protocol (果多) receiver; nil when disabled.
    var guoduo: GuoDuoService?
    /// Web admin: replace settings from JSON text → (success, message).
    var onSaveSettings: (@Sendable (String) -> (Bool, String))?
    /// A file was received (web upload page): deliver the saved path.
    var onFileReceived: (@Sendable (URL) -> Void)?
    /// A text message was posted from the web page.
    var onMessage: (@Sendable (String) -> Void)?
    /// /api/message 限速（防同网段刷屏）：10 秒内最多 5 条
    private let messageLock = NSLock()
    private var messageTimes: [Date] = []

    init(core: DLNACore, gena: GENAEventPump, friendlyName: String, uuid: String, serverHeader: String) {
        self.core = core
        self.gena = gena
        self.friendlyName = friendlyName
        self.uuid = uuid
        self.serverHeader = serverHeader
    }

    private let trust = CastTrustStore.shared

    func handle(_ req: HTTPRequest) -> HTTPResponse {
        var resp = route(req)
        if req.nvaProtocol {
            // NVA responses echo Session + advertise our UUID and version, like Macast's
            // nva_response_header hook; the status line uses the NVA/1.0 protocol token.
            resp.headers["Session"] = req.headers["session"] ?? ""
            resp.headers["UUID"] = "uuid:\(uuid)"
            resp.headers["NvaVersion"] = "1"
            resp.protocolName = "NVA/1.0"
        }
        return resp
    }

    private func route(_ req: HTTPRequest) -> HTTPResponse {
        // 网页配对页：手机浏览器输入设置页显示的 6 位配对码
        if req.method == "GET", req.path == "/pair" { return pairPage() }
        if req.method == "POST", req.path == "/pair" { return handlePairSubmit(req) }
        // GuoDuo TV phone-remote API (果多): only when the protocol is enabled.
        if let gd = guoduo, GuoDuoService.claims(req.path) {
            return waitSync { await gd.handle(req) }
        }
        // NVA long-connection setup: SETUP (new), RESTORE / STARTRESTORE (re-attach after reconnect)
        if req.method == "SETUP" || req.method == "RESTORE" || req.method == "STARTRESTORE" {
            guard nvaEnabled, let manager = nva else {
                return HTTPResponse(status: 404, contentType: "text/plain", body: "nva disabled")
            }
            guard trust.isTrusted(ip: req.peerIP) else { return pairRequiredResponse() }
            Log.shared.info("NVA \(req.method) from \(req.peerIP) session=\(String((req.headers["session"] ?? "").suffix(4))) uuid=\(String((req.headers["uuid"] ?? "").suffix(4)))")
            let headers = req.headers
            let restore = req.method != "SETUP"
            var resp = HTTPResponse(status: 200)
            resp.handoff = { fd in manager.accept(fd: fd, headers: headers, restore: restore) }
            return resp
        }
        switch (req.method, req.path) {
        case ("GET", "/description.xml"), ("GET", "/rootDesc.xml"):
            return HTTPResponse(status: 200, contentType: "text/xml; charset=\"utf-8\"",
                                body: DeviceXML.description(name: friendlyName, uuid: uuid, nva: nvaEnabled))
        case ("GET", "/dlna/NirvanaControl.xml"):
            guard nvaEnabled else { return HTTPResponse(status: 404, contentType: "text/plain", body: "not found") }
            return HTTPResponse(status: 200, contentType: "text/xml; charset=\"utf-8\"", body: DeviceXML.nvaControlSCPD)
        case ("GET", "/dlna/AVTransport.xml"):
            return HTTPResponse(status: 200, contentType: "text/xml; charset=\"utf-8\"", body: DeviceXML.avTransportSCPD)
        case ("GET", "/dlna/RenderingControl.xml"):
            return HTTPResponse(status: 200, contentType: "text/xml; charset=\"utf-8\"", body: DeviceXML.renderingControlSCPD)
        case ("GET", "/dlna/ConnectionManager.xml"):
            return HTTPResponse(status: 200, contentType: "text/xml; charset=\"utf-8\"", body: DeviceXML.connectionManagerSCPD)
        case ("GET", "/files"):
            // 统一网页上传页：复用扫码网页传的页面（檐雀 · 传到这台 Mac），接口走本端口免 token 的 /api/*
            return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: TransferWebPage.html)
        default:
            break
        }

        if req.method == "POST", req.path == "/" || req.path.isEmpty {
            return handleSaveSettings(req)
        }
        if req.method == "POST", req.path == "/cast-forward" {
            return handleCastForward(req)
        }
        if req.method == "POST", req.path == "/api/files/upload" {
            return handleFileUpload(req)
        }
        if req.method == "POST", req.path == "/api/upload" {
            return handlePageUpload(req)
        }
        if req.method == "GET", req.path == "/api/files" {
            return handleInboxFiles()
        }
        if req.method == "GET", req.path.hasPrefix("/api/download/") {
            return handleInboxDownload(req)
        }
        if req.method == "GET", req.path == "/api/ping" {
            return WebAdmin.jsonResponse(["ok": true])
        }
        if req.method == "POST", req.path == "/api/message" {
            return handleMessage(req)
        }
        if req.method == "POST", req.path.hasSuffix("/action") {
            guard trust.isTrusted(ip: req.peerIP) else { return pairRequiredResponse() }
            return handleSOAP(req)
        }
        if req.method == "SUBSCRIBE", req.path.hasSuffix("/event") {
            return handleSubscribe(req)
        }
        if req.method == "UNSUBSCRIBE", req.path.hasSuffix("/event") {
            return handleUnsubscribe(req)
        }
        return HTTPResponse(status: 404, contentType: "text/plain", body: "not found")
    }

    // MARK: - Cast 配对

    private func pairRequiredResponse() -> HTTPResponse {
        let html = """
        <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>需要配对</title>
        <body style="font-family:-apple-system,sans-serif;padding:24px">
        <h2>这台设备尚未配对</h2>
        <p>请在 Mac 的「设置 → 投屏」里生成配对码，然后用手机浏览器打开：<br><b>http://\(pairHost()):\(pairPort())/pair</b></p>
        <p>输入配对码后，本机所有投屏方式（DLNA / NVA 等）都会允许这台设备。</p>
        </body>
        """
        return HTTPResponse(status: 403, contentType: "text/html; charset=utf-8", body: html)
    }

    private func pairHost() -> String {
        var address = "127.0.0.1"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return address }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            if name == "lo0" { continue }
            var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: buf)
            if !ip.hasPrefix("169.254.") { address = ip; break }
        }
        return address
    }

    private func pairPort() -> UInt16 { CastTrustStore.shared.pairHTTPPort }
    private func pairPage() -> HTTPResponse {
        let html = """
        <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>配对 \(friendlyName)</title>
        <body style="font-family:-apple-system,sans-serif;padding:24px;max-width:420px;margin:auto">
        <h2>配对 \(friendlyName)</h2>
        <p>在 Mac 的「设置 → 投屏 → 投屏配对」里点击「生成配对码」，然后输入：</p>
        <form method="post" action="/pair">
          <input name="code" inputmode="numeric" maxlength="6" placeholder="6 位配对码" style="font-size:24px;padding:10px;width:180px;letter-spacing:4px">
          <button type="submit" style="font-size:16px;padding:10px 16px">配对</button>
        </form>
        </body>
        """
        return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: html)
    }

    private func handlePairSubmit(_ req: HTTPRequest) -> HTTPResponse {
        let body = String(decoding: req.body, as: UTF8.self)
        let code = body.split(separator: "&").first(where: { $0.hasPrefix("code=") })?
            .dropFirst(5).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
        let ok = trust.verifyAndApprove(code: code, ip: req.peerIP, userAgent: req.headers["user-agent"])
        let html = ok
            ? "<!doctype html><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><body style='font-family:-apple-system,sans-serif;padding:24px'><h2>配对成功</h2><p>已允许这台设备投屏到 \(friendlyName)，可以关闭本页面。</p></body>"
            : "<!doctype html><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><body style='font-family:-apple-system,sans-serif;padding:24px'><h2>配对码错误或已过期</h2><p>请在 Mac 上重新生成配对码再试。</p><p><a href='/pair'>返回</a></p></body>"
        return HTTPResponse(status: ok ? 200 : 403, contentType: "text/html; charset=utf-8", body: html)
    }

    // MARK: - Cast receiver forwarding

    /// POST /  save-launch-param=<urlencoded JSON>  (Macast's web admin config editor)
    private func handleSaveSettings(_ req: HTTPRequest) -> HTTPResponse {
        let body = String(data: req.body, encoding: .utf8) ?? ""
        let key = "save-launch-param="
        guard let r = body.range(of: key) else {
            return WebAdmin.jsonResponse(["code": 1, "message": "json format error"])
        }
        var val = String(body[r.upperBound...])
        if let amp = val.firstIndex(of: "&") { val = String(val[..<amp]) }
        let decoded = val.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? val
        Log.shared.info("web admin: save-launch-param (\(decoded.count) chars)")
        guard let save = onSaveSettings else {
            return WebAdmin.jsonResponse(["code": 1, "message": "not available"])
        }
        let (ok, msg) = save(decoded)
        return WebAdmin.jsonResponse(["code": ok ? 0 : 1, "message": msg])
    }

    /// POST /cast-forward  {"action":"load|stop","url":"...","title":"..."}  (from cast-receiver)
    private func handleCastForward(_ req: HTTPRequest) -> HTTPResponse {
        // 仅本机 cast-receiver 可调用（否则同网段可远程让接收器播放任意 URL）
        guard req.peerIP == "127.0.0.1" || req.peerIP == "::1" || req.peerIP == "::ffff:127.0.0.1" else {
            return HTTPResponse(status: 403, contentType: "text/plain", body: "localhost only")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any] else {
            return HTTPResponse(status: 400, contentType: "text/plain", body: "bad json")
        }
        let action = (obj["action"] as? String ?? "").lowercased()
        let url = obj["url"] as? String ?? ""
        let title = obj["title"] as? String ?? ""
        Log.shared.info("cast-forward action=\(action) title=\(title) url=\(url.prefix(120))")
        onCastForward?(action, url, title)
        return HTTPResponse(status: 200, contentType: "application/json", body: "{\"ok\":true}")
    }

    /// POST /api/files/upload?name=<fileName>  raw body → EavesSparrow/Inbox/<date>/
    private func handleFileUpload(_ req: HTTPRequest) -> HTTPResponse {
        let name = WebAdmin.queryValue(req.query, "name")
        let dest = FileInbox.uniqueURL(for: name.isEmpty ? "file" : name)
        var size = Int64(req.body.count)
        if let bf = req.bodyFile,
           let attrs = try? FileManager.default.attributesOfItem(atPath: bf.path),
           let n = attrs[.size] as? Int64 {
            size = n
        }
        guard FileInbox.save(body: req.body, bodyFile: req.bodyFile, to: dest) else {
            return WebAdmin.jsonResponse(["ok": false, "error": "save failed"], status: 500)
        }
        Log.shared.info("web upload: \(dest.lastPathComponent) (\(size) B) from \(req.peerIP) → \(FileInbox.dir.path)")
        onFileReceived?(dest)
        return WebAdmin.jsonResponse(["ok": true, "file": dest.lastPathComponent, "size": size])
    }


    // MARK: - 免 token 的网页上传接口（与扫码网页传共用页面/收件箱）

    /// 收件箱（今天的 Inbox 目录）里的文件，按修改时间新→旧排序。
    private func inboxFiles() -> [(name: String, url: URL, size: Int64)] {
        let fm = FileManager.default
        let dir = FileInbox.dir
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out: [(name: String, url: URL, size: Int64, mdate: Date)] = []
        for n in names where !n.hasPrefix(".") {
            let u = dir.appendingPathComponent(n)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let attrs = try? fm.attributesOfItem(atPath: u.path)
            let size = (attrs?[.size] as? Int64) ?? 0
            let mdate = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
            out.append((n, u, size, mdate))
        }
        out.sort { $0.mdate > $1.mdate }
        return out.map { ($0.name, $0.url, $0.size) }
    }

    /// GET /api/files → {"files":[{"id":name,"name":name,"size":n}]}
    private func handleInboxFiles() -> HTTPResponse {
        let list = inboxFiles().map { ["id": $0.name, "name": $0.name, "size": $0.size] as [String: Any] }
        let data = (try? JSONSerialization.data(withJSONObject: ["files": list])) ?? Data("{\"files\":[]}".utf8)
        return HTTPResponse(status: 200, contentType: "application/json; charset=utf-8", body: String(decoding: data, as: UTF8.self))
    }

    /// GET /api/download/<id> → 下发收件箱里的文件
    private func handleInboxDownload(_ req: HTTPRequest) -> HTTPResponse {
        let raw = String(req.path.dropFirst("/api/download/".count))
        let name = raw.removingPercentEncoding ?? raw
        guard let f = inboxFiles().first(where: { $0.name == name }),
              FileManager.default.fileExists(atPath: f.url.path) else {
            return HTTPResponse(status: 404, contentType: "text/plain", body: "Not Found")
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        let encName = f.name.addingPercentEncoding(withAllowedCharacters: allowed) ?? "file"
        // 流式下发（HTTPServer 的 bodyFile），避免大文件整读进内存
        var resp = HTTPResponse(status: 200,
                                headers: ["Content-Type": "application/octet-stream",
                                          "Content-Disposition": "attachment; filename*=UTF-8''\(encName)"])
        resp.bodyFile = f.url
        return resp
    }

    /// POST /api/upload?name=<fileName> → 与 /api/files/upload 相同落盘逻辑（页面用 /api/upload）
    private func handlePageUpload(_ req: HTTPRequest) -> HTTPResponse {
        guard let resp = saveUpload(req) else {
            return WebAdmin.jsonResponse(["ok": false, "error": "save failed"], status: 500)
        }
        return resp
    }

    /// 把请求 body 存进收件箱（流式 bodyFile 直接移动）
    private func saveUpload(_ req: HTTPRequest) -> HTTPResponse? {
        let name = WebAdmin.queryValue(req.query, "name")
        let dest = FileInbox.uniqueURL(for: name.isEmpty ? "file" : name)
        var size = Int64(req.body.count)
        if let bf = req.bodyFile,
           let attrs = try? FileManager.default.attributesOfItem(atPath: bf.path),
           let n = attrs[.size] as? Int64 {
            size = n
        }
        guard FileInbox.save(body: req.body, bodyFile: req.bodyFile, to: dest) else { return nil }
        Log.shared.info("web upload: \(dest.lastPathComponent) (\(size) B) from \(req.peerIP) → \(FileInbox.dir.path)")
        onFileReceived?(dest)
        return WebAdmin.jsonResponse(["ok": true, "file": dest.lastPathComponent, "size": size])
    }

    /// POST /api/message  raw UTF-8 text body → message window + notification.
    private func handleMessage(_ req: HTTPRequest) -> HTTPResponse {
        guard let text = String(data: req.body, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return WebAdmin.jsonResponse(["ok": false, "error": "empty"], status: 400)
        }
        messageLock.lock()
        let now = Date()
        messageTimes = messageTimes.filter { now.timeIntervalSince($0) < 10 }
        if messageTimes.count >= 5 {
            messageLock.unlock()
            Log.shared.info("web message: rate limited from \(req.peerIP)")
            return WebAdmin.jsonResponse(["ok": false, "error": "rate limited"], status: 429)
        }
        messageTimes.append(now)
        messageLock.unlock()
        let clipped = String(text.prefix(16384))
        Log.shared.info("web message: \(clipped.count) chars from \(req.peerIP)")
        onMessage?(clipped)
        return WebAdmin.jsonResponse(["ok": true])
    }

    // MARK: - SOAP

    private func handleSOAP(_ req: HTTPRequest) -> HTTPResponse {
        guard let parsed = SOAPCodec.parse(req.body) else {
            Log.shared.error("SOAP parse failed (\(req.body.count) bytes)")
            return soapFault(code: 401, desc: "Invalid Action")
        }
        guard let service = SOAPCodec.serviceFromPath(req.path) ?? SOAPCodec.serviceFromSOAPAction(req.headers["soapaction"]) else {
            return soapFault(code: 401, desc: "Invalid Action")
        }
        Log.shared.info("SOAP \(service)#\(parsed.action) params=\(parsed.params.keys.sorted())")
        let result = waitSync { [core] in
            await core.handle(service: service, action: parsed.action, params: parsed.params, peerIP: req.peerIP)
        }
        switch result {
        case .success(let out):
            let xml = SOAPCodec.response(serviceNamespace: SOAPCodec.namespace(for: service),
                                         action: parsed.action, result: out)
            return HTTPResponse(status: 200, headers: ["Content-Type": "text/xml; charset=\"utf-8\""],
                                body: Data(xml.utf8), isSOAP: true)
        case .failure(let err):
            switch err {
            case .invalidAction: return soapFault(code: 401, desc: "Invalid Action")
            case .invalidArgs(let m): return soapFault(code: 402, desc: "Invalid Args: \(m)")
            case .actionFailed(let m): return soapFault(code: 501, desc: "Action Failed: \(m)")
            case .custom(let c, let d): return soapFault(code: c, desc: d)
            }
        }
    }

    private func soapFault(code: Int, desc: String) -> HTTPResponse {
        let xml = SOAPCodec.fault(code: code, desc: desc)
        return HTTPResponse(status: 500, headers: ["Content-Type": "text/xml; charset=\"utf-8\""],
                            body: Data(xml.utf8), isSOAP: true)
    }

    // MARK: - GENA

    private func handleSubscribe(_ req: HTTPRequest) -> HTTPResponse {
        guard let service = SOAPCodec.serviceFromPath(req.path) else { return HTTPResponse(status: 412) }
        let res = waitSync { [gena] in
            await gena.subscribe(service: service,
                                 callbackHeader: req.headers["callback"],
                                 sidHeader: req.headers["sid"],
                                 timeoutHeader: req.headers["timeout"])
        }
        guard let res = res else {
            Log.shared.error("SUBSCRIBE rejected for \(service) (no callback/SID)")
            return HTTPResponse(status: 412)
        }
        return HTTPResponse(status: 200, headers: ["SID": res.sid, "TIMEOUT": "Second-\(res.timeout)"])
    }

    private func handleUnsubscribe(_ req: HTTPRequest) -> HTTPResponse {
        guard let sid = req.headers["sid"] else { return HTTPResponse(status: 412) }
        let ok = waitSync { [gena] in await gena.unsubscribe(sid: sid) }
        return HTTPResponse(status: ok ? 200 : 412)
    }

    // MARK: - async → sync bridge for the socket handler threads

    private func waitSync<T>(_ block: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let sem = DispatchSemaphore(value: 0)
        Task {
            box.value = await block()
            sem.signal()
        }
        sem.wait()
        return box.value!
    }
}
