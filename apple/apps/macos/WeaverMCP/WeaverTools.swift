import Foundation
import WeaverCore
import InspectorKit

/// What the tools read from the running app.
@MainActor
public protocol MCPCaptureSource: AnyObject, Sendable {
    /// What the inspector shows, oldest first.
    var mcpFlows: [Flow] { get }
    var mcpStatus: MCPCaptureStatus { get }
    /// Leave credentials out of what assistants see.
    var mcpHidesCredentials: Bool { get }
    /// The user lets assistants send requests.
    var mcpAllowsSending: Bool { get }
    /// Sends a request as the request editor does; it is listed as a replay.
    func mcpSend(_ request: ValidatedRequest) -> Flow
    /// Shows the window, ending a headless run. Traffic stays.
    func mcpShowWindow()
    /// Quits a headless Weaver. False when a window is open: the user quits that.
    func mcpQuit() -> Bool
    /// Routes this Mac's traffic through Weaver, or stops. macOS asks for the
    /// user's password the first time.
    func mcpSetCaptureThisMac(_ on: Bool)
}

public struct MCPCaptureStatus: Sendable {
    public var isCapturing: Bool
    public var isRecording: Bool
    public var proxyAddress: String
    public var capturesThisMac: Bool
    /// What the Mac's system proxy is doing: off, configuring, on or failed.
    public var thisMacState: String
    public var openSession: String?
    /// Started by an assistant with no window.
    public var isHeadless: Bool

    public init(isCapturing: Bool, isRecording: Bool, proxyAddress: String, capturesThisMac: Bool,
                thisMacState: String? = nil, openSession: String?, isHeadless: Bool = false) {
        self.isCapturing = isCapturing
        self.isRecording = isRecording
        self.proxyAddress = proxyAddress
        self.capturesThisMac = capturesThisMac
        self.thisMacState = thisMacState ?? (capturesThisMac ? "on" : "off")
        self.openSession = openSession
        self.isHeadless = isHeadless
    }
}

/// The tools Weaver offers assistants. All but `resend_request` only read.
public enum WeaverTools {
    public static let instructions = """
        Weaver is an HTTP(S) debugging proxy running on this Mac. These tools read the traffic it \
        has captured. Start with list_requests (filter by host, status or text) to find requests, \
        then get_request with an id for headers and bodies. resend_request sends a captured request \
        again, optionally changed, when the user has allowed it. When Weaver runs headless (no \
        window), only apps pointed at its proxy are captured; capture_this_mac routes the whole \
        Mac through it and open_weaver shows the window. Bodies are decoded (gzip, br) and cut \
        to a size limit. Credentials may be shown as [hidden] when the user has chosen to hide them.
        """

    static let defaultLimit = 50
    static let maxLimit = 500
    static let defaultBodyChars = 20_000
    static let maxBodyChars = 200_000

    public static func all(source: MCPCaptureSource) -> [MCPTool] {
        [status(source), listRequests(source), getRequest(source), webSocketMessages(source), copyAs(source),
         resend(source), openWindow(source), quit(source), captureThisMac(source)]
    }

    // MARK: - Tools

    static func status(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(name: "get_capture_status", title: "Capture status",
                description: "Whether Weaver is capturing, where its proxy listens, and how many requests it holds.",
                inputSchema: schema([:])) { [weak source] _ in
            guard let source else { return .failure("Weaver is closing.") }
            let status = source.mcpStatus
            let flows = source.mcpFlows
            return .json(.object([
                "capturing": .bool(status.isCapturing),
                "recording": .bool(status.isRecording),
                "proxy": .string(status.proxyAddress),
                "capturesThisMac": .bool(status.thisMacState == "on"),
                "thisMac": .string(status.thisMacState),
                "headless": .bool(status.isHeadless),
                "openSession": .optional(status.openSession),
                "requestCount": .int(flows.count),
                "hosts": .int(Set(flows.map(\.host)).count),
            ]))
        }
    }

    static func listRequests(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(
            name: "list_requests", title: "List requests",
            description: """
                List captured requests, newest first, as one-line summaries with ids. Every filter \
                is optional and they combine with AND.
                """,
            inputSchema: schema([
                "search": prop("string", "Text to find, case-insensitive. Looks in the URL, method and status unless search_in says otherwise."),
                "search_in": .object([
                    "type": .string("string"), "enum": .array(["url", "headers", "body", "all"].map(JSON.string)),
                    "description": .string("Where search looks. Default url. body and all are slower."),
                ]),
                "host": prop("string", "Host, or part of one, e.g. api.example.com."),
                "method": prop("string", "HTTP method, e.g. POST."),
                "status": prop("string", "Status classes and codes, e.g. \"4xx,5xx\" or \"401, 500-599\". \"failed\" matches requests with no usable response."),
                "app": prop("string", "Client app name, or part of one."),
                "limit": prop("integer", "Most results to return. Default \(defaultLimit), at most \(maxLimit)."),
                "offset": prop("integer", "Results to skip, for paging."),
            ])) { [weak source] arguments in
            guard let source else { return .failure("Weaver is closing.") }
            let query = try RequestQuery(arguments)
            let matches = query.apply(to: source.mcpFlows)
            let page = matches.dropFirst(query.offset).prefix(query.limit)
            return .json(.object([
                "total": .int(matches.count),
                "offset": .int(query.offset),
                "requests": .array(page.map(summary)),
            ]))
        }
    }

    static func getRequest(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(
            name: "get_request", title: "Get request",
            description: "One captured request in full: headers, bodies, timing and what went wrong, if anything.",
            inputSchema: schema([
                "id": prop("string", "The request id from list_requests."),
                "include_bodies": prop("boolean", "Include request and response bodies. Default true."),
                "max_body_chars": prop("integer", "Longest body text to return. Default \(defaultBodyChars), at most \(maxBodyChars)."),
            ], required: ["id"])) { [weak source] arguments in
            guard let source else { return .failure("Weaver is closing.") }
            let flow = try find(arguments, in: source.mcpFlows)
            let includeBodies = arguments["include_bodies"]?.bool ?? true
            let limit = clamp(arguments["max_body_chars"]?.int, default: defaultBodyChars, max: maxBodyChars)
            return .json(detail(flow, bodies: includeBodies, limit: limit, hide: source.mcpHidesCredentials))
        }
    }

    static func webSocketMessages(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(
            name: "get_websocket_messages", title: "Get WebSocket messages",
            description: "Messages sent and received on a captured WebSocket, oldest first.",
            inputSchema: schema([
                "id": prop("string", "The WebSocket request id from list_requests."),
                "limit": prop("integer", "Most messages to return. Default 100, at most \(maxLimit)."),
                "offset": prop("integer", "Messages to skip, for paging."),
            ], required: ["id"])) { [weak source] arguments in
            guard let source else { return .failure("Weaver is closing.") }
            let flow = try find(arguments, in: source.mcpFlows)
            guard flow.isWebSocket else { throw MCPArgumentError("Request \(flow.id) is not a WebSocket.") }
            let limit = clamp(arguments["limit"]?.int, default: 100, max: maxLimit)
            let offset = max(0, arguments["offset"]?.int ?? 0)
            let messages = flow.webSocketMessages.dropFirst(offset).prefix(limit).map { message in
                JSON.object([
                    "direction": .string(message.direction.rawValue),
                    "kind": .string(message.kind.rawValue),
                    "time": .string(timestamp(message.timestamp)),
                    "size": .int(message.size),
                    "truncated": .bool(message.isTruncated),
                    "payload": .string(message.kind == .binary
                                       ? "\(message.size) bytes of binary"
                                       : String(decoding: message.displayPayload, as: UTF8.self)),
                ])
            }
            return .json(.object([
                "total": .int(flow.webSocketMessages.count),
                "dropped": .int(flow.webSocketMessagesDropped),
                "messages": .array(Array(messages)),
            ]))
        }
    }

    static func copyAs(_ source: MCPCaptureSource) -> MCPTool {
        let formats: [String: RequestSnippet] = ["curl": .curl, "fetch": .fetch, "python": .python, "swift": .swift, "go": .go]
        return MCPTool(
            name: "copy_request_as", title: "Copy request as code",
            description: "A captured request as a cURL command or a snippet for fetch, Python requests, Swift URLSession or Go.",
            inputSchema: schema([
                "id": prop("string", "The request id from list_requests."),
                "format": .object([
                    "type": .string("string"), "enum": .array(formats.keys.sorted().map(JSON.string)),
                    "description": .string("Default curl."),
                ]),
            ], required: ["id"])) { [weak source] arguments in
            guard let source else { return .failure("Weaver is closing.") }
            let flow = try find(arguments, in: source.mcpFlows)
            let name = arguments["format"]?.string ?? "curl"
            guard let format = formats[name] else { throw MCPArgumentError("Unknown format \(name).") }
            var snippet = format.render(flow)
            if source.mcpHidesCredentials {
                for header in flow.requestHeaders where Credentials.isSecret(header.name) && !header.value.isEmpty {
                    snippet = snippet.replacingOccurrences(of: header.value, with: Credentials.placeholder)
                }
            }
            return .text(snippet)
        }
    }

    // MARK: - Rendering

    static func summary(_ flow: Flow) -> JSON {
        var row: [String: JSON] = [
            "id": .string(flow.id.uuidString),
            "time": .string(timestamp(flow.startedAt)),
            "method": .string(flow.method),
            "url": .string(flow.url.absoluteString),
            "status": .optional(flow.statusCode),
            "outcome": .string(FlowPresentation.outcome(flow).label),
            "kind": .string(flow.kind.rawValue),
            "app": .string(flow.appDisplayName),
            "responseBytes": .int(flow.responseSize),
        ]
        if let duration = flow.durationMS { row["durationMs"] = .int(Int(duration.rounded())) }
        if let graphQL = flow.graphQL { row["graphql"] = .string(graphQL.title) }
        if let status = flow.grpcStatus { row["grpcStatus"] = .string(status.name) }
        return .object(row)
    }

    static func detail(_ flow: Flow, bodies: Bool, limit: Int, hide: Bool) -> JSON {
        var request: [String: JSON] = [
            "method": .string(flow.method),
            "url": .string(flow.url.absoluteString),
            "httpVersion": .string(flow.httpVersion),
            "headers": headers(flow.requestHeaders, hide: hide),
        ]
        var response: [String: JSON] = [
            "status": .optional(flow.statusCode),
            "headers": headers(flow.responseHeaders, hide: hide),
        ]
        if !flow.responseTrailers.isEmpty { response["trailers"] = headers(flow.responseTrailers, hide: hide) }
        if bodies {
            request["body"] = body(flow.displayRequestBody, contentType: flow.requestContentType, limit: limit)
            response["body"] = body(flow.displayResponseBody, contentType: flow.contentType, limit: limit)
        }

        var result = summary(flow).objectMembers
        result["request"] = .object(request)
        result["response"] = .object(response)
        result["requestBytes"] = .int(flow.requestSize)
        result["tls"] = .bool(flow.isTLS)
        if let completed = flow.completedAt { result["completed"] = .string(timestamp(completed)) }
        if let error = flow.error { result["error"] = .string(error) }
        if let process = flow.clientProcess {
            result["process"] = .object([
                "name": .string(process.name),
                "pid": .int(Int(process.pid)),
                "bundleId": .optional(process.bundleIdentifier),
            ])
        }
        var notes: [String] = []
        if flow.tlsInterceptionFailed {
            notes.append("The client rejected Weaver's certificate, so nothing was decrypted. Usually certificate pinning, or the CA isn't trusted on that device.")
        }
        if flow.bypassed { notes.append("The host is on the bypass list, so the traffic was passed through without decrypting it.") }
        if flow.blocked { notes.append("The host is on the block list; Weaver refused the request.") }
        if let file = flow.mapLocalFile { notes.append("Answered from the local file \(file) (Map Local), not the server.") }
        if flow.breakpointEdited { notes.append("The user edited this request or response at a breakpoint.") }
        if flow.breakpointStage != nil { notes.append("Held at a breakpoint, waiting for the user.") }
        if flow.isReplay { notes.append("Sent by Weaver from its request editor, not captured from an app.") }
        if flow.serverAdvertisedHTTP3 { notes.append("The server offered HTTP/3; Weaver kept the connection on TCP so it stayed capturable.") }
        if !notes.isEmpty { result["notes"] = .array(notes.map(JSON.string)) }
        if let graphQL = flow.graphQL {
            result["graphqlOperations"] = .array(graphQL.operations.map { .string($0.title) })
        }
        if let status = flow.grpcStatus {
            result["grpc"] = .object(["status": .string(status.name), "message": .optional(status.message)])
        }
        if flow.isWebSocket {
            result["websocketMessages"] = .int(flow.webSocketMessages.count + flow.webSocketMessagesDropped)
        }
        return .object(result)
    }

    static func headers(_ headers: [HTTPHeader], hide: Bool) -> JSON {
        .array(headers.map { header in
            .object([
                "name": .string(header.name),
                "value": .string(hide && Credentials.isSecret(header.name) ? Credentials.placeholder : header.value),
            ])
        })
    }

    static func body(_ data: Data?, contentType: String?, limit: Int) -> JSON {
        guard let data, !data.isEmpty else { return .null }
        guard let text = String(data: data, encoding: .utf8) else {
            return .object([
                "binary": .bool(true),
                "bytes": .int(data.count),
                "contentType": .optional(contentType),
            ])
        }
        let truncated = text.count > limit
        return .object([
            "text": .string(truncated ? String(text.prefix(limit)) : text),
            "bytes": .int(data.count),
            "truncated": .bool(truncated),
        ])
    }

    static func find(_ arguments: JSON, in flows: [Flow]) throws -> Flow {
        guard let id = arguments["id"]?.string?.trimmingCharacters(in: .whitespaces), !id.isEmpty else {
            throw MCPArgumentError("Pass the request id from list_requests.")
        }
        if let uuid = UUID(uuidString: id), let flow = flows.first(where: { $0.id == uuid }) { return flow }
        throw MCPArgumentError("No captured request has id \(id). It may have been cleared; call list_requests again.")
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }

    static func clamp(_ value: Int?, default fallback: Int, max upper: Int) -> Int {
        min(max(1, value ?? fallback), upper)
    }

    static func schema(_ properties: [String: JSON], required: [String] = []) -> JSON {
        var schema: [String: JSON] = ["type": .string("object"), "properties": .object(properties)]
        if !required.isEmpty { schema["required"] = .array(required.map(JSON.string)) }
        return .object(schema)
    }

    static func prop(_ type: String, _ description: String) -> JSON {
        .object(["type": .string(type), "description": .string(description)])
    }
}

/// The filters `list_requests` takes.
struct RequestQuery {
    var search = ""
    var scope = FlowSearchScope.url
    var host = ""
    var method = ""
    var app = ""
    var filter = FlowFilter()
    var limit = WeaverTools.defaultLimit
    var offset = 0

    init(_ arguments: JSON) throws {
        search = arguments["search"]?.string ?? ""
        if let name = arguments["search_in"]?.string {
            guard let scope = ["url": FlowSearchScope.url, "headers": .headers, "body": .body, "all": .all][name] else {
                throw MCPArgumentError("search_in must be url, headers, body or all.")
            }
            self.scope = scope
        }
        host = arguments["host"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        method = arguments["method"]?.string?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        app = arguments["app"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        if let status = arguments["status"]?.string { try parseStatus(status) }
        limit = WeaverTools.clamp(arguments["limit"]?.int, default: WeaverTools.defaultLimit, max: WeaverTools.maxLimit)
        offset = max(0, arguments["offset"]?.int ?? 0)
    }

    private mutating func parseStatus(_ text: String) throws {
        var codes: [String] = []
        for part in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let token = part.lowercased()
            if let status = FlowFilter.Status(rawValue: token == "failed" ? "Failed" : token) {
                filter.statuses.insert(status)
            } else {
                codes.append(String(part))
            }
        }
        filter.statusCodes = StatusCodeList(codes.joined(separator: ","))
        if filter.statusCodes.isInvalid {
            throw MCPArgumentError("status takes classes like 4xx, codes like 404, ranges like 500-599, or failed.")
        }
    }

    func apply(to flows: [Flow]) -> [Flow] {
        flows.reversed().filter { flow in
            (host.isEmpty || flow.host.range(of: host, options: .caseInsensitive) != nil)
                && (method.isEmpty || flow.method.uppercased() == method)
                && (app.isEmpty || flow.appDisplayName.range(of: app, options: .caseInsensitive) != nil)
                && filter.matches(flow)
                && FlowSearch.matches(flow, query: search, scope: scope)
        }
    }
}

/// Headers that carry secrets.
enum Credentials {
    static let placeholder = "[hidden]"

    private static let names: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "api-key",
        "x-auth-token", "x-access-token", "x-csrf-token", "x-xsrf-token", "x-amz-security-token",
    ]

    static func isSecret(_ name: String) -> Bool {
        let name = name.lowercased()
        return names.contains(name) || name.hasSuffix("-token") || name.hasSuffix("-secret") || name.hasSuffix("-api-key")
    }
}

extension JSON {
    var objectMembers: [String: JSON] {
        if case .object(let members) = self { return members }
        return [:]
    }
}
