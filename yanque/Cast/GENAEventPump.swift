import Foundation

/// GENA (UPnP eventing): SUBSCRIBE registry + NOTIFY delivery (LastChange XML).
actor GENAEventPump {
    struct Subscription {
        let sid: String
        let service: String
        var callbacks: [URL]
        var timeout: Int
        var seq: Int
        var expiresAt: Date
        var errors: Int
    }

    private var subs: [String: Subscription] = [:]
    private var pending: [String: [String: String]] = [:]
    private var snapshotProvider: (@Sendable (String) async -> [String: String])?

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 8
        return URLSession(configuration: c)
    }()

    func setSnapshotProvider(_ p: @escaping @Sendable (String) async -> [String: String]) {
        snapshotProvider = p
    }

    // MARK: - SUBSCRIBE / UNSUBSCRIBE

    func subscribe(service: String, callbackHeader: String?, sidHeader: String?,
                   timeoutHeader: String?) async -> (sid: String, timeout: Int)? {
        pruneExpired()
        let timeout = Self.parseTimeout(timeoutHeader) ?? 1800

        if let sid = sidHeader, !sid.isEmpty {
            guard var s = subs[sid] else { return nil }
            s.timeout = timeout
            s.expiresAt = Date().addingTimeInterval(TimeInterval(timeout))
            subs[sid] = s
            Log.shared.info("GENA renew \(service) sid=\(sid)")
            return (sid, timeout)
        }

        guard let cb = callbackHeader, let urls = Self.parseCallbacks(cb), !urls.isEmpty else { return nil }
        let sid = "uuid:" + UUID().uuidString.lowercased()
        let sub = Subscription(sid: sid, service: service, callbacks: urls, timeout: timeout, seq: 0,
                               expiresAt: Date().addingTimeInterval(TimeInterval(timeout)), errors: 0)
        subs[sid] = sub
        Log.shared.info("GENA subscribe \(service) sid=\(sid)")
        Task { await self.sendInitialEvent(sid: sid, service: service) }
        return (sid, timeout)
    }

    func unsubscribe(sid: String) -> Bool {
        let removed = subs.removeValue(forKey: sid) != nil
        if removed { Log.shared.info("GENA unsubscribe sid=\(sid)") }
        return removed
    }

    private func sendInitialEvent(sid: String, service: String) async {
        let snap = await snapshotProvider?(service) ?? [:]
        await sendEvent(sid: sid, service: service, states: snap)
    }

    // MARK: - state changes → NOTIFY

    func note(changes: [String: String]) async {
        for (name, value) in changes {
            if let svc = DLNAObserved.service(for: name) {
                pending[svc, default: [:]][name] = value
            }
        }
        await flush()
    }

    private func flush() async {
        pruneExpired()
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        for (service, states) in batch {
            let targets = subs.values.filter { $0.service == service }
            for t in targets {
                await sendEvent(sid: t.sid, service: service, states: states)
            }
        }
    }

    private func pruneExpired() {
        let now = Date()
        for (sid, s) in subs where s.expiresAt < now {
            subs.removeValue(forKey: sid)
            Log.shared.info("GENA expired \(s.service) sid=\(sid)")
        }
    }

    private func sendEvent(sid: String, service: String, states: [String: String]) async {
        guard let sub = subs[sid] else { return }
        let body = Self.buildNotifyBody(service: service, states: states)
        var ok = false
        for url in sub.callbacks {
            if await postNotify(url: url, sub: sub, body: body) { ok = true; break }
        }
        guard var s = subs[sid] else { return }
        if ok {
            s.seq += 1
            s.errors = 0
        } else {
            s.errors += 1
            if s.errors > 5 {
                subs.removeValue(forKey: sid)
                Log.shared.error("GENA drop \(sub.service) sid=\(sid) after repeated failures")
                return
            }
        }
        subs[sid] = s
    }

    private func postNotify(url: URL, sub: Subscription, body: String) async -> Bool {
        var req = URLRequest(url: url)
        req.httpMethod = "NOTIFY"
        req.httpBody = Data(body.utf8)
        req.setValue("upnp:event", forHTTPHeaderField: "NT")
        req.setValue("upnp:propchange", forHTTPHeaderField: "NTS")
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue(sub.sid, forHTTPHeaderField: "SID")
        req.setValue(String(sub.seq), forHTTPHeaderField: "SEQ")
        req.setValue("Second-\(sub.timeout)", forHTTPHeaderField: "TIMEOUT")
        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                Log.shared.info("GENA NOTIFY \(sub.service) seq=\(sub.seq) → \(http.statusCode)")
                return true
            }
        } catch {
            Log.shared.error("GENA NOTIFY \(url.absoluteString) failed: \(error.localizedDescription)")
        }
        return false
    }

    // MARK: - payload

    static func buildNotifyBody(service: String, states: [String: String]) -> String {
        if service == "ConnectionManager" {
            let props = states.map {
                "<e:property><\($0.key)>\(xmlEscape($0.value))</\($0.key)></e:property>"
            }.joined()
            return "<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\">\(props)</e:propertyset>"
        }
        let ns = service == "AVTransport"
            ? "urn:schemas-upnp-org:metadata-1-0/AVT/"
            : "urn:schemas-upnp-org:metadata-1-0/RCS/"
        var inner = ""
        for (name, value) in states {
            if service == "RenderingControl" && name == "Volume" {
                inner += "<Volume channel=\"Master\" val=\"\(xmlEscape(value))\"/>"
            } else {
                inner += "<\(name) val=\"\(xmlEscape(value))\"/>"
            }
        }
        let event = "<Event xmlns=\"\(ns)\"><InstanceID val=\"0\">\(inner)</InstanceID></Event>"
        return "<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\">"
            + "<e:property><LastChange>\(xmlEscape(event))</LastChange></e:property></e:propertyset>"
    }

    // MARK: - header parsing

    static func parseCallbacks(_ header: String) -> [URL]? {
        var urls: [URL] = []
        var rest = header[...]
        while let a = rest.firstIndex(of: "<"), let b = rest[a...].firstIndex(of: ">") {
            let u = String(rest[rest.index(after: a)..<b]).trimmingCharacters(in: .whitespaces)
            if let url = URL(string: u), let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https"), url.host != nil {
                urls.append(url)
            }
            rest = rest[rest.index(after: b)...]
        }
        return urls.isEmpty ? nil : urls
    }

    static func parseTimeout(_ header: String?) -> Int? {
        guard let h = header else { return nil }
        // "Second-1800" / "Second-infinite"
        let t = h.trimmingCharacters(in: .whitespaces).lowercased()
        if t.contains("infinite") { return 1800 }
        if let dash = t.firstIndex(of: "-") {
            return Int(t[t.index(after: dash)...])
        }
        return Int(t)
    }
}
