import SwiftUI
import WeaverCore
import UniformTypeIdentifiers

/// Exports captured flows as an HTTP Archive (HAR 1.2) file (M1.5). HAR is the
/// interchange format browser devtools and other debugging proxies read, so sessions move
/// cleanly between tools. Shared by both Apple apps.
public struct HARDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json] }

    public let flows: [Flow]
    public let marks: [Flow.ID: FlowMark]

    public init(flows: [Flow], marks: [Flow.ID: FlowMark] = [:]) {
        self.flows = flows
        self.marks = marks
    }

    public init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)   // opened through SessionFile instead
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try Self.data(flows: flows, marks: marks))
    }

    public static func data(flows: [Flow], marks: [Flow.ID: FlowMark] = [:]) throws -> Data {
        try JSONSerialization.data(withJSONObject: buildHAR(flows: flows, marks: marks), options: [.prettyPrinted])
    }

    public static func buildHAR(flows: [Flow], marks: [Flow.ID: FlowMark] = [:]) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions.insert(.withFractionalSeconds)
        let entries: [[String: Any]] = flows.map { flow in
            var entry: [String: Any] = [
                "startedDateTime": iso.string(from: flow.startedAt),
                "time": flow.durationMS ?? 0,
                "request": [
                    "method": flow.method,
                    "url": flow.url.absoluteString,
                    "httpVersion": flow.httpVersion,
                    "headers": flow.requestHeaders.map { ["name": $0.name, "value": $0.value] },
                    "queryString": queryString(flow.url),
                    "headersSize": -1,
                    "bodySize": flow.requestSize,
                    "postData": postData(body: flow.displayRequestBody, headers: flow.requestHeaders),
                ].compactMapValues { $0 },
                "response": [
                    "status": flow.statusCode ?? 0,
                    "statusText": "",
                    "httpVersion": flow.httpVersion,
                    "headers": flow.responseHeaders.map { ["name": $0.name, "value": $0.value] },
                    "content": content(flow),
                    "redirectURL": "",
                    "headersSize": -1,
                    "bodySize": flow.responseSize,
                ],
                "cache": [:],
                "timings": ["send": 0, "wait": flow.durationMS ?? 0, "receive": 0],
            ]
            entry["serverIPAddress"] = flow.host
            if let note = marks[flow.id]?.note, !note.isEmpty { entry["comment"] = note }
            return entry
        }
        return [
            "log": [
                "version": "1.2",
                "creator": ["name": "Weaver", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"],
                "entries": entries,
            ]
        ]
    }

    private static func content(_ flow: Flow) -> [String: Any] {
        let body = flow.displayResponseBody ?? Data()
        var content: [String: Any] = ["size": body.count, "mimeType": flow.contentType ?? "application/octet-stream"]
        if let text = String(data: body, encoding: .utf8) {
            content["text"] = text
        } else {
            content["text"] = body.base64EncodedString()
            content["encoding"] = "base64"
        }
        return content
    }

    private static func queryString(_ url: URL) -> [[String: String]] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .map { ["name": $0.name, "value": $0.value ?? ""] } ?? []
    }

    private static func postData(body: Data?, headers: [HTTPHeader]) -> [String: Any]? {
        guard let body, !body.isEmpty else { return nil }
        let mime = headers.first { $0.name.lowercased() == "content-type" }?.value ?? "application/octet-stream"
        return [
            "mimeType": mime,
            "text": String(data: body, encoding: .utf8) ?? "",
        ]
    }
}
