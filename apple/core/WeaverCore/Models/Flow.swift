import Foundation

/// A single captured request/response exchange. This is the central data model
/// shared across the inspector UI, session persistence, and (later) the iOS/
/// Android ports. Reference-type so live updates (response arriving after the
/// request) mutate in place while the UI observes it.
public final class Flow: Identifiable, @unchecked Sendable {
    public let id: UUID
    public let startedAt: Date

    // Request
    public var method: String
    public var url: URL
    public var scheme: String
    public var host: String
    public var path: String
    public var requestHeaders: [HTTPHeader]
    /// Locked: a streaming call's bodies grow on the proxy's event loop while
    /// the UI reads them.
    public var requestBody: Data? {
        get { bodyLock.withLock { storedRequestBody } }
        set { bodyLock.withLock { storedRequestBody = newValue } }
    }

    // Response (populated when it arrives)
    public var statusCode: Int?
    public var responseHeaders: [HTTPHeader]
    public var responseBody: Data? {
        get { bodyLock.withLock { storedResponseBody } }
        set { bodyLock.withLock { storedResponseBody = newValue } }
    }
    func appendToResponseBody(_ bytes: some Sequence<UInt8>) {
        bodyLock.withLock {
            if storedResponseBody == nil { storedResponseBody = Data() }
            storedResponseBody?.append(contentsOf: bytes)
        }
    }

    /// Headers sent after the body. Only captured for gRPC, which reports the
    /// call's status there.
    public var responseTrailers: [HTTPHeader] = []
    public var completedAt: Date?
    /// `responseBody` already has its `Content-Encoding` removed, though the
    /// header is still listed (a HAR file stores bodies that way).
    public var responseIsDecoded = false

    // Metadata
    public var clientDescription: String   // best-effort client/app identity (User-Agent)
    /// Exact originating process, when the client is this machine. Set by the
    /// proxy shortly after the connection is accepted (may arrive after the
    /// first flow started; `flowDidUpdate` fires when it does).
    public var clientProcess: ClientProcess?
    public var isTLS: Bool
    public var error: String?
    public var httpVersion: String = "HTTP/1.1"
    /// The server advertised an HTTP/3 endpoint (via Alt-Svc); we kept the flow
    /// on TCP so it stayed capturable. See HTTP3Policy.
    public var serverAdvertisedHTTP3: Bool = false
    /// The client rejected our leaf during the TLS handshake (no plaintext was
    /// ever seen). Usually certificate pinning, or the CA isn't trusted on the
    /// device. See TLSHandshakeMonitor.
    public var tlsInterceptionFailed: Bool = false
    /// The host is on the bypass list, so it was tunnelled through without
    /// decryption (the app's own TLS is left intact). See BlindTunnel.
    public var bypassed: Bool = false
    /// The host is on the block list: the proxy refused it and nothing was
    /// sent on.
    public var blocked: Bool = false
    /// Answered with this file instead of the server (see `MapLocal`).
    public var mapLocalFile: String?
    /// Held at a breakpoint right now, waiting for the user.
    public var breakpointStage: BreakpointStage?
    /// Changed by the user at a breakpoint before it went on.
    public var breakpointEdited: Bool = false
    /// Sent by Weaver itself from the request editor (see `RequestDraft`),
    /// not captured from an app.
    public var isReplay: Bool = false
    /// The captured flow this replay was made from, when there was one.
    public var replayOf: UUID?

    // WebSocket (populated for upgraded connections; see WebSocketInterception).
    public var isWebSocket: Bool = false
    public var webSocketMessages: [WebSocketMessage] = []
    /// Messages left out of `webSocketMessages` (oldest first) to bound memory
    /// or the cross-process transport.
    public var webSocketMessagesDropped: Int = 0

    // GraphQL, derived from the request on first use and cached per body.
    private let derivedLock = NSLock()
    private let bodyLock = NSLock()
    private var storedRequestBody: Data?
    private var storedResponseBody: Data?
    private var graphQLCache: (key: Int, value: GraphQLRequest?)?
    private struct DecodeKey: Equatable { let count: Int; let encoding: String? }
    private var decodedRequestCache: (key: DecodeKey, value: DecodedBody?)?
    private var decodedResponseCache: (key: DecodeKey, value: DecodedBody?)?
    private var grpcRequestCache: (key: DecodeKey, value: GRPCBody?)?
    private var grpcResponseCache: (key: DecodeKey, value: GRPCBody?)?

    public init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        method: String,
        url: URL,
        scheme: String,
        host: String,
        path: String,
        requestHeaders: [HTTPHeader] = [],
        requestBody: Data? = nil,
        isTLS: Bool,
        clientDescription: String = ""
    ) {
        self.id = id
        self.startedAt = startedAt
        self.method = method
        self.url = url
        self.scheme = scheme
        self.host = host
        self.path = path
        self.requestHeaders = requestHeaders
        self.storedRequestBody = requestBody
        self.responseHeaders = []
        self.isTLS = isTLS
        self.clientDescription = clientDescription
    }

    public var durationMS: Double? {
        guard let completedAt else { return nil }
        return completedAt.timeIntervalSince(startedAt) * 1000
    }

    public var responseSize: Int { responseBody?.count ?? 0 }
    public var requestSize: Int { requestBody?.count ?? 0 }

    public var contentType: String? {
        responseHeaders.first { $0.name.lowercased() == "content-type" }?.value
    }

    public var requestContentType: String? {
        requestHeaders.first { $0.name.lowercased() == "content-type" }?.value
    }

    /// The request body with its `Content-Encoding` removed, or nil if it
    /// isn't encoded (or can't be decoded). Cached per body.
    public var decodedRequestBody: DecodedBody? {
        decoded(requestBody, ContentDecoding.header(requestHeaders), cache: \.decodedRequestCache)
    }

    /// The response body with its `Content-Encoding` (gzip, deflate, br)
    /// removed, or nil if it isn't encoded (or can't be decoded). The proxy
    /// relays bodies as sent, so `responseBody` keeps the wire bytes.
    public var decodedResponseBody: DecodedBody? {
        responseIsDecoded ? nil : decoded(responseBody, ContentDecoding.header(responseHeaders), cache: \.decodedResponseCache)
    }

    /// What the inspector shows, searches and exports: decoded when possible.
    public var displayRequestBody: Data? { decodedRequestBody?.data ?? requestBody }
    public var displayResponseBody: Data? { decodedResponseBody?.data ?? responseBody }

    private func decoded(_ body: Data?, _ encoding: String?,
                         cache: ReferenceWritableKeyPath<Flow, (key: DecodeKey, value: DecodedBody?)?>) -> DecodedBody? {
        let key = DecodeKey(count: body?.count ?? -1, encoding: encoding)
        derivedLock.lock()
        if let cached = self[keyPath: cache], cached.key == key {
            derivedLock.unlock()
            return cached.value
        }
        derivedLock.unlock()
        let value = ContentDecoding.decode(body, contentEncoding: encoding)
        derivedLock.lock()
        self[keyPath: cache] = (key, value)
        derivedLock.unlock()
        return value
    }

    /// The GraphQL operations this request carries, or nil if it isn't a
    /// GraphQL request. Parsed once per request body (the list classifies
    /// every flow through `kind`).
    public var graphQL: GraphQLRequest? {
        let key = requestBody?.count ?? -1
        derivedLock.lock()
        if let cached = graphQLCache, cached.key == key {
            derivedLock.unlock()
            return cached.value
        }
        derivedLock.unlock()
        let value = isWebSocket ? nil
            : GraphQL.request(method: method, url: url, contentType: requestContentType, body: displayRequestBody)
        derivedLock.lock()
        graphQLCache = (key, value)
        derivedLock.unlock()
        return value
    }

    /// The response is a stream of Server-Sent Events.
    public var isEventStream: Bool { responseHeaders.isEventStream }

    /// The request is a gRPC or gRPC-Web call.
    public var isGRPC: Bool { GRPC.isGRPC(requestContentType) }

    /// The gRPC messages sent, or nil if this isn't gRPC or there are none yet.
    /// Cached per body.
    public var grpcRequest: GRPCBody? {
        grpcBody(isResponse: false, cache: \.grpcRequestCache)
    }

    /// The gRPC messages received; nil like `grpcRequest`.
    public var grpcResponse: GRPCBody? {
        grpcBody(isResponse: true, cache: \.grpcResponseCache)
    }

    /// How the gRPC call ended, or nil if it hasn't (or isn't gRPC).
    public var grpcStatus: GRPCStatus? {
        guard isGRPC else { return nil }
        if let status = GRPC.status(in: responseTrailers) ?? GRPC.status(in: responseHeaders) { return status }
        // Only gRPC-Web has it in the body; don't decode others to look.
        return GRPC.isWeb(contentType) ? grpcResponse.flatMap { GRPC.status(in: $0.trailers) } : nil
    }

    private func grpcBody(isResponse: Bool,
                          cache: ReferenceWritableKeyPath<Flow, (key: DecodeKey, value: GRPCBody?)?>) -> GRPCBody? {
        let type = isResponse ? contentType : requestContentType
        guard GRPC.isGRPC(type) else { return nil }
        let headers = isResponse ? responseHeaders : requestHeaders
        let encoding = headers.first { $0.name.lowercased() == "grpc-encoding" }?.value
        let body = isResponse ? displayResponseBody : displayRequestBody
        let key = DecodeKey(count: body?.count ?? -1, encoding: encoding)
        derivedLock.lock()
        if let cached = self[keyPath: cache], cached.key == key {
            derivedLock.unlock()
            return cached.value
        }
        derivedLock.unlock()
        let value = GRPC.decode(body, contentType: type, encoding: encoding)
        derivedLock.lock()
        self[keyPath: cache] = (key, value)
        derivedLock.unlock()
        return value
    }

    /// Bytes of WebSocket payload in each direction.
    public var webSocketBytes: (sent: Int, received: Int) {
        webSocketMessages.reduce(into: (0, 0)) { total, message in
            if message.direction == .sent { total.0 += message.size } else { total.1 += message.size }
        }
    }

    /// Coarse classification used by the type-filter tabs.
    public var kind: FlowKind {
        if isWebSocket { return .websocket }
        if isGRPC { return .grpc }
        if graphQL != nil { return .graphql }
        if isEventStream { return .eventStream }
        guard let ct = contentType?.lowercased() else {
            return isTLS ? .https : .http
        }
        if ct.contains("json") { return .json }
        if ct.contains("xml") { return .xml }
        if ct.contains("x-www-form-urlencoded") || ct.contains("multipart/form") { return .form }
        if ct.contains("javascript") { return .js }
        if ct.contains("css") { return .css }
        if ct.contains("html") { return .document }
        if ct.contains("image") || ct.contains("video") || ct.contains("audio") { return .media }
        return isTLS ? .https : .http
    }
}

/// One WebSocket frame/message captured on an upgraded connection.
public struct WebSocketMessage: Identifiable, Sendable, Codable, Equatable {
    public enum Direction: String, Sendable, Codable { case sent, received }   // relative to the client
    public enum Kind: String, Sendable, Codable { case text, binary, ping, pong, close }

    public let id: UUID
    public let direction: Direction
    public let kind: Kind
    public let payload: Data
    public let timestamp: Date
    /// The payload's size on the wire; larger than `payload.count` when the
    /// payload was cut short for transport (`isTruncated`).
    public let size: Int

    public init(id: UUID = UUID(), direction: Direction, kind: Kind, payload: Data,
                timestamp: Date = Date(), size: Int? = nil) {
        self.id = id
        self.direction = direction
        self.kind = kind
        self.payload = payload
        self.timestamp = timestamp
        self.size = size ?? payload.count
    }

    public var isTruncated: Bool { size > payload.count }

    /// The payload for display: gunzipped when the app gzipped it itself.
    public var displayPayload: Data {
        ContentDecoding.decode(payload, contentEncoding: nil)?.data ?? payload
    }

    /// This message with its payload cut to `limit` bytes (size unchanged).
    public func truncated(to limit: Int) -> WebSocketMessage {
        guard payload.count > limit else { return self }
        return WebSocketMessage(id: id, direction: direction, kind: kind,
                                payload: payload.prefix(limit), timestamp: timestamp, size: size)
    }

    public var textPreview: String {
        if kind == .text || kind == .close {
            return String(data: payload, encoding: .utf8) ?? "\(payload.count) bytes"
        }
        return "\(payload.count) bytes"
    }
}

public struct HTTPHeader: Hashable, Sendable, Codable {
    public let name: String
    public let value: String
    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

extension [HTTPHeader] {
    var isEventStream: Bool {
        first { $0.name.lowercased() == "content-type" }?.value.split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces).lowercased() == "text/event-stream"
    }
}

public enum FlowKind: String, CaseIterable, Sendable {
    case http = "HTTP"
    case https = "HTTPS"
    case websocket = "WebSocket"
    case graphql = "GraphQL"
    case grpc = "gRPC"
    case eventStream = "SSE"
    case json = "JSON"
    case form = "Form"
    case xml = "XML"
    case js = "JS"
    case css = "CSS"
    case document = "Document"
    case media = "Media"
    case other = "Other"
}

extension Flow {
    /// The request as sent after it was edited at a breakpoint.
    func applyEdit(_ request: PausedRequest) {
        breakpointEdited = true
        method = request.method
        if let edited = URL(string: request.url) {
            url = edited
            scheme = edited.scheme ?? scheme
            host = edited.host ?? host
            var path = edited.path.isEmpty ? "/" : edited.path
            if let query = edited.query { path += "?\(query)" }
            self.path = path
        }
        requestHeaders = request.headers
        requestBody = request.body
    }
}
