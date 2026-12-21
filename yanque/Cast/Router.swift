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
    /// Web admin: replace settings from JSON text → (success, message).
    var onSaveSettings: (@Sendable (String) -> (Bool, String))?
    /// A file was received (web upload page): deliver the saved path.
    var onFileReceived: (@Sendable (URL) -> Void)?
    /// A text message was posted from the web page.
    var onMessage: (@Sendable (String) -> Void)?

    init(core: DLNACore, gena: GENAEventPump, friendlyName: String, uuid: String, serverHeader: String) {
        self.core = core
        self.gena = gena
        self.friendlyName = friendlyName
        self.uuid = uuid
        self.serverHeader = serverHeader
    }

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
        // NVA long-connection setup: SETUP (new), RESTORE / STARTRESTORE (re-attach after reconnect)
        if req.method == "SETUP" || req.method == "RESTORE" || req.method == "STARTRESTORE" {
            guard nvaEnabled, let manager = nva else {
                return HTTPResponse(status: 404, contentType: "text/plain", body: "nva disabled")
            }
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
        case ("GET", "/api"):
            return WebAdmin.api(query: req.query)
        case ("GET", "/"):
            // Advanced setting page (FAQ + JSON config editor + logs), like Macast's http://127.0.0.1:<port>/
            return WebAdmin.page()
        case ("GET", "/files"):
            // Web upload page for phones (browser → ~/Downloads/幕投/) — complements the LocalSend receiver
            return WebAdmin.filesPage()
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
        if req.method == "POST", req.path == "/api/message" {
            return handleMessage(req)
        }
        if req.method == "POST", req.path.hasSuffix("/action") {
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

    /// POST /api/files/upload?name=<fileName>  raw body → ~/Downloads/幕投/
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

    /// POST /api/message  raw UTF-8 text body → message window + notification.
    private func handleMessage(_ req: HTTPRequest) -> HTTPResponse {
        guard let text = String(data: req.body, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return WebAdmin.jsonResponse(["ok": false, "error": "empty"], status: 400)
        }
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
