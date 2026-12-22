import Foundation

enum SOAPError: Error, Sendable {
    case invalidAction
    case invalidArgs(String)
    case actionFailed(String)
    case custom(code: Int, desc: String)
}

/// SOAP (UPnP control) parsing and response building.
enum SOAPCodec {

    struct Request {
        let action: String
        let params: [String: String]
    }

    enum CodecError: Error {
        case notSOAP
    }

    // MARK: - service namespace helpers

    static let services = ["AVTransport", "RenderingControl", "ConnectionManager", "NirvanaControl"]

    static func namespace(for service: String) -> String {
        if service == "NirvanaControl" { return "urn:app-bilibili-com:service:NirvanaControl:3" }
        return "urn:schemas-upnp-org:service:\(service):1"
    }

    static func serviceFromPath(_ path: String) -> String? {
        let comps = path.split(separator: "/").map(String.init)
        guard comps.count >= 2, services.contains(comps[0]) else { return nil }
        return comps[0]
    }

    static func serviceFromSOAPAction(_ header: String?) -> String? {
        guard let h = header else { return nil }
        // "urn:schemas-upnp-org:service:AVTransport:1#Play"
        let parts = h.replacingOccurrences(of: "\"", with: "").split(separator: "#")
        guard let first = parts.first else { return nil }
        let bits = first.split(separator: ":")
        guard bits.count >= 5 else { return nil }
        let svc = String(bits[3])
        return services.contains(svc) ? svc : nil
    }

    // MARK: - parse

    /// Parse a SOAP envelope body → action name + params (localName → text).
    static func parse(_ data: Data) -> Request? {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        guard parser.parse(), let action = delegate.action else { return nil }
        return Request(action: action, params: delegate.params)
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var action: String?
        var params: [String: String] = [:]
        private var path: [String] = []
        private var currentParam: String?
        private var text = ""

        private func local(_ name: String) -> String {
            name.split(separator: ":").last.map(String.init) ?? name
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            let name = local(elementName)
            path.append(name)
            if path.count == 3, path[0] == "Envelope", path[1] == "Body" {
                action = name
                text = ""
            } else if action != nil, path.count == 4, currentParam == nil {
                currentParam = name
                text = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentParam != nil { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            let name = local(elementName)
            if let p = currentParam, p == name, path.count == 4 {
                params[p] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                currentParam = nil
                text = ""
            }
            if !path.isEmpty { path.removeLast() }
        }
    }

    // MARK: - build

    static func response(serviceNamespace: String, action: String, result: [(String, String)]) -> String {
        let inner = result.map { "<\($0.0)>\(xmlEscape($0.1))</\($0.0)>" }.joined()
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">"
            + "<s:Body><u:\(action)Response xmlns:u=\"\(serviceNamespace)\">\(inner)</u:\(action)Response></s:Body>"
            + "</s:Envelope>"
    }

    static func fault(code: Int, desc: String) -> String {
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">"
            + "<s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring>"
            + "<detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\">"
            + "<errorCode>\(code)</errorCode><errorDescription>\(xmlEscape(desc))</errorDescription>"
            + "</UPnPError></detail></s:Fault></s:Body></s:Envelope>"
    }
}
