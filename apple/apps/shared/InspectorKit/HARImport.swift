import Foundation
import WeaverCore

/// Reads HAR 1.2 files from browsers and other tools. Unknown or missing
/// fields are tolerated, since real files rarely follow the spec exactly; an
/// entry without a usable request is skipped.
enum HARImport {

    /// Nil when `data` isn't a HAR file.
    static func session(from data: Data, name: String) -> CaptureSession? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let log = root["log"] as? [String: Any],
              let entries = log["entries"] as? [Any] else { return nil }
        var marks: [Flow.ID: FlowMark] = [:]
        let flows = entries.compactMap { item -> Flow? in
            guard let entry = item as? [String: Any], let flow = flow(entry) else { return nil }
            if let comment = entry["comment"] as? String, !comment.isEmpty {
                marks[flow.id] = FlowMark(note: comment)
            }
            return flow
        }
        return CaptureSession(name: name, flows: flows.sorted { $0.startedAt < $1.startedAt }, marks: marks,
                              skipped: entries.count - flows.count)
    }

    private static func flow(_ entry: [String: Any]) -> Flow? {
        guard let request = entry["request"] as? [String: Any],
              let method = request["method"] as? String,
              let url = (request["url"] as? String).flatMap(URL.init(string:)),
              let scheme = url.scheme?.lowercased(), let host = url.host else { return nil }

        var requestHeaders = headers(request)
        let requestBody = (request["postData"] as? [String: Any]).flatMap { post in
            addContentType(post["mimeType"], to: &requestHeaders)
            return body(post) ?? formBody(post["params"])
        }
        if requestBody != nil {
            // The text is the decoded body, so it must not be decoded or sent
            // again as if it were still compressed.
            requestHeaders.removeAll { $0.name.lowercased() == "content-encoding" }
        }

        let startedAt = (entry["startedDateTime"] as? String).flatMap(date) ?? Date(timeIntervalSince1970: 0)
        let path = url.path(percentEncoded: true)
        let flow = Flow(
            startedAt: startedAt, method: method, url: url, scheme: scheme, host: host,
            path: (path.isEmpty ? "/" : path) + (url.query(percentEncoded: true).map { "?" + $0 } ?? ""),
            requestHeaders: requestHeaders, requestBody: requestBody,
            isTLS: scheme == "https" || scheme == "wss",
            clientDescription: requestHeaders.first { $0.name.lowercased() == "user-agent" }?.value ?? "")
        flow.completedAt = startedAt.addingTimeInterval(max(0, number(entry["time"]) ?? 0) / 1000)

        let response = entry["response"] as? [String: Any] ?? [:]
        flow.httpVersion = version(response["httpVersion"]) ?? version(request["httpVersion"]) ?? "HTTP/1.1"
        flow.statusCode = number(response["status"]).flatMap { (100...999).contains($0) ? Int($0) : nil }
        flow.responseHeaders = headers(response)
        if let content = response["content"] as? [String: Any] {
            addContentType(content["mimeType"], to: &flow.responseHeaders)
            flow.responseBody = body(content)
            flow.responseIsDecoded = true
        }
        if flow.statusCode == nil {
            flow.error = (response["_error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "No response was recorded."
        }

        if scheme == "ws" || scheme == "wss" || entry["_webSocketMessages"] != nil {
            flow.isWebSocket = true
            flow.webSocketMessages = (entry["_webSocketMessages"] as? [[String: Any]] ?? []).compactMap(message)
        }
        return flow
    }

    private static func headers(_ message: [String: Any]) -> [HTTPHeader] {
        (message["headers"] as? [[String: Any]] ?? []).compactMap { header in
            guard let name = header["name"] as? String, !name.hasPrefix(":") else { return nil }
            return HTTPHeader(name: name, value: header["value"] as? String ?? "")
        }
    }

    /// The inspector picks a body view from Content-Type.
    private static func addContentType(_ mimeType: Any?, to headers: inout [HTTPHeader]) {
        guard let type = mimeType as? String, !type.isEmpty, type != "x-unknown",
              !headers.contains(where: { $0.name.lowercased() == "content-type" }) else { return }
        headers.append(HTTPHeader(name: "Content-Type", value: type))
    }

    private static func body(_ content: [String: Any]) -> Data? {
        guard let text = content["text"] as? String, !text.isEmpty else { return nil }
        if (content["encoding"] as? String)?.lowercased() == "base64" {
            return Data(base64Encoded: text, options: .ignoreUnknownCharacters)
        }
        return Data(text.utf8)
    }

    /// A form given only as parameters.
    private static func formBody(_ params: Any?) -> Data? {
        guard let params = params as? [[String: Any]], !params.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "-._~").union(.alphanumerics)
        func encode(_ value: Any?) -> String {
            (value as? String ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return Data(params.map { encode($0["name"]) + "=" + encode($0["value"]) }.joined(separator: "&").utf8)
    }

    /// Chrome's extension: `{type, time, opcode, data}`, binary as base64.
    private static func message(_ item: [String: Any]) -> WebSocketMessage? {
        guard let text = item["data"] as? String else { return nil }
        let isBinary = number(item["opcode"]) == 2
        return WebSocketMessage(
            direction: item["type"] as? String == "send" ? .sent : .received,
            kind: isBinary ? .binary : .text,
            payload: isBinary ? Data(base64Encoded: text) ?? Data(text.utf8) : Data(text.utf8),
            timestamp: Date(timeIntervalSince1970: number(item["time"]) ?? 0))
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    /// "h2", "http/2.0" and "HTTP/2" all mean the same.
    private static func version(_ value: Any?) -> String? {
        guard let text = (value as? String)?.lowercased() else { return nil }
        if text.hasPrefix("h2") || text.hasPrefix("http/2") { return "HTTP/2" }
        if text.hasPrefix("h3") || text.hasPrefix("http/3") { return "HTTP/3" }
        return text.hasPrefix("http/1") ? text.uppercased() : nil
    }

    /// ISO 8601 with any number of fractional digits (the system parser is
    /// strict about them).
    static func date(_ text: String) -> Date? {
        var whole = text
        var fraction = 0.0
        if let range = text.range(of: #"\.\d+"#, options: .regularExpression) {
            fraction = Double("0" + text[range]) ?? 0
            whole.removeSubrange(range)
        }
        return ISO8601DateFormatter().date(from: whole)?.addingTimeInterval(fraction)
    }
}
