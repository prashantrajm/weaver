import Foundation
import NIO
import NIOHTTP1
import NIOSSL
import AsyncHTTPClient

/// Per-connection handler. Operates in one of two modes:
///
/// - **top level** (`interceptedHost == nil`): the first request decides the
///   path. `CONNECT` triggers TLS interception (reconfigures the pipeline with
///   a leaf cert and re-enters in MITM mode); anything else is a plain-HTTP
///   proxy request forwarded upstream and captured.
/// - **MITM** (`interceptedHost != nil`): runs *inside* the terminated TLS
///   session. Requests carry only a path, so we rebuild the absolute `https`
///   URL from the intercepted host.
final class ProxyConnectionHandler: ChannelDuplexHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundIn = HTTPServerResponsePart
    typealias OutboundOut = HTTPServerResponsePart

    private let ca: CertificateAuthority
    private weak var events: ProxyEventHandler?
    private let httpClient: HTTPClient
    private let interceptedHost: String?
    private let interceptedPort: Int
    private let httpVersionLabel: String
    private let filter: HostFilter?
    private let mapLocal: MapLocal?
    private let breakpoints: Breakpoints?
    private let clientProcess: ClientProcess?

    // Per-request accumulation.
    private var requestHead: HTTPRequestHead?
    private var bodyBuffer: ByteBuffer?
    /// Set once the body is too large to collect.
    private var bodyStream: RequestBodyStream?
    private var isReadingPaused = false
    private var hasHeldRead = false
    /// The current request goes to a blocked host: its body is dropped and it
    /// is answered with 403 once complete.
    private var isBlocked = false
    /// The current request is answered from a local file; its body is kept
    /// for the inspector but never sent anywhere.
    private var localRule: MapLocalRule?
    /// The current request stops at a breakpoint. One held before it is sent
    /// is collected whole instead of streamed.
    private var breakRule: BreakpointRule?
    /// Requests in progress, stopped when the client leaves.
    private var running: [UUID: Task<Void, Never>] = [:]

    init(ca: CertificateAuthority, events: ProxyEventHandler?, httpClient: HTTPClient,
         interceptedHost: String? = nil, interceptedPort: Int = 443,
         httpVersionLabel: String = "HTTP/1.1", filter: HostFilter? = nil,
         mapLocal: MapLocal? = nil, breakpoints: Breakpoints? = nil,
         clientProcess: ClientProcess? = nil) {
        self.ca = ca
        self.events = events
        self.httpClient = httpClient
        self.interceptedHost = interceptedHost
        self.interceptedPort = interceptedPort
        self.httpVersionLabel = httpVersionLabel
        self.filter = filter
        self.mapLocal = mapLocal ?? filter?.mapLocal
        self.breakpoints = breakpoints ?? filter?.breakpoints
        self.clientProcess = clientProcess
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)
        switch part {
        case .head(let head):
            // CONNECT is handled upstream by ConnectSniffer; here we only ever
            // see proxied HTTP requests (plain, or decrypted inside the tunnel).
            requestHead = head
            bodyBuffer = context.channel.allocator.buffer(capacity: 0)
            isBlocked = filter?.shouldBlock(Self.host(of: head)) == true
            let isPlain = !isBlocked && !Self.isWebSocketUpgrade(head)
            localRule = isPlain ? localRule(for: head) : nil
            breakRule = isPlain ? breakRule(for: head) : nil

        case .body(var chunk):
            if isBlocked { return }
            if localRule != nil {
                if let kept = bodyBuffer?.readableBytes, kept < RequestBodyStream.threshold {
                    bodyBuffer?.writeBuffer(&chunk)
                }
                return
            }
            if let bodyStream {
                bodyStream.add(chunk)
                return
            }
            bodyBuffer?.writeBuffer(&chunk)
            if breakRule?.pausesRequest == true, let breakpoints,
               (bodyBuffer?.readableBytes ?? 0) <= breakpoints.bodyCap { return }
            if let head = requestHead, let soFar = bodyBuffer, soFar.readableBytes > RequestBodyStream.threshold {
                bodyBuffer = nil
                startStreaming(context: context, head: head, soFar: soFar)
            }

        case .end:
            if let bodyStream {
                bodyStream.finish()
                self.bodyStream = nil
                requestHead = nil
                return
            }
            guard let head = requestHead else { return }
            if isBlocked {
                refuse(context: context, head: head)
            } else if Self.isWebSocketUpgrade(head) {
                startWebSocketInterception(context: context, head: head)
            } else {
                forward(context: context, head: head, body: bodyBuffer, localRule: localRule, breakRule: breakRule)
            }
            requestHead = nil
            bodyBuffer = nil
            localRule = nil
            breakRule = nil
        }
    }

    private static func isWebSocketUpgrade(_ head: HTTPRequestHead) -> Bool {
        let upgrade = head.headers[canonicalForm: "upgrade"].map { $0.lowercased() }
        let connection = head.headers[canonicalForm: "connection"].map { $0.lowercased() }
        return upgrade.contains("websocket") && connection.contains("upgrade")
    }

    private func localRule(for head: HTTPRequestHead) -> MapLocalRule? {
        guard let mapLocal else { return nil }
        return url(of: head).flatMap { mapLocal.rule(for: head.method.rawValue, url: $0) }
    }

    private func breakRule(for head: HTTPRequestHead) -> BreakpointRule? {
        guard let breakpoints else { return nil }
        return url(of: head).flatMap { breakpoints.rule(for: head.method.rawValue, url: $0) }
    }

    private func url(of head: HTTPRequestHead) -> URL? {
        let scheme = interceptedHost == nil ? "http" : "https"
        return URL(string: Self.resolveURL(head: head, scheme: scheme, interceptedHost: interceptedHost,
                                           interceptedPort: interceptedPort).0)
    }

    /// Who hears about a request to `host`: nobody when it is skipped.
    private func events(for host: String) -> ProxyEventHandler? {
        filter?.shouldSkip(Self.splitAuthority(host, defaultPort: 80).0, app: clientProcess) == true ? nil : events
    }

    private static func host(of head: HTTPRequestHead) -> String {
        let authority = resolveURL(head: head, scheme: "http", interceptedHost: nil).1
        return splitAuthority(authority, defaultPort: 80).0
    }

    /// Answer a request to a blocked host without sending it on.
    private func refuse(context: ChannelHandlerContext, head: HTTPRequestHead) {
        let (absoluteURLString, host) = Self.resolveURL(head: head, scheme: "http", interceptedHost: nil)
        if let events = events(for: host), let url = URL(string: absoluteURLString) {
            let flow = Flow(
                method: head.method.rawValue, url: url, scheme: "http", host: host,
                path: head.uri.hasPrefix("/") ? head.uri : (url.path.isEmpty ? "/" : url.path),
                requestHeaders: head.headers.map { HTTPHeader(name: $0.name, value: $0.value) },
                isTLS: false, clientDescription: head.headers.first(name: "user-agent") ?? "")
            flow.httpVersion = httpVersionLabel
            flow.blocked = true
            flow.statusCode = 403
            flow.error = "Blocked (host is on the block list)."
            events.flowDidStart(flow)
            flow.completedAt = Date()
            events.flowDidComplete(flow)
        }
        isBlocked = false
        let head = HTTPResponseHead(version: .http1_1, status: .forbidden, headers: ["Content-Length": "0"])
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    private func startWebSocketInterception(context: ChannelHandlerContext, head: HTTPRequestHead) {
        let scheme = interceptedHost == nil ? "ws" : "wss"
        let (absoluteURLString, host) = Self.resolveURL(head: head, scheme: scheme,
                                                        interceptedHost: interceptedHost, interceptedPort: interceptedPort)
        let port = interceptedHost == nil
            ? (head.headers.first(name: "host").flatMap { Self.splitAuthority($0, defaultPort: 80).1 } ?? 80)
            : interceptedPort
        WebSocketInterception.start(
            channel: context.channel,
            head: head,
            absoluteURL: absoluteURLString,
            host: host,
            port: port,
            isTLS: interceptedHost != nil,
            httpVersionLabel: httpVersionLabel,
            events: events(for: host)
        )
    }

    // MARK: - Forwarding

    /// Start sending a request whose body is too large to collect first.
    private func startStreaming(context: ChannelHandlerContext, head: HTTPRequestHead, soFar: ByteBuffer) {
        let stream = RequestBodyStream(loop: context.eventLoop) { [weak self] reading in
            self?.setReading(reading, context: context)
        }
        bodyStream = stream
        stream.add(soFar)
        forward(context: context, head: head, body: nil, stream: stream)
    }

    private func setReading(_ reading: Bool, context: ChannelHandlerContext) {
        isReadingPaused = !reading
        if reading, hasHeldRead {
            hasHeldRead = false
            context.read()
        }
    }

    func read(context: ChannelHandlerContext) {
        if isReadingPaused { hasHeldRead = true } else { context.read() }
    }

    func channelInactive(context: ChannelHandlerContext) {
        bodyStream?.fail(ChannelError.eof)
        bodyStream = nil
        for task in running.values { task.cancel() }
        running = [:]
        context.fireChannelInactive()
    }

    private func forward(context: ChannelHandlerContext, head: HTTPRequestHead, body: ByteBuffer?,
                         stream: RequestBodyStream? = nil, localRule: MapLocalRule? = nil,
                         breakRule: BreakpointRule? = nil) {
        let scheme = interceptedHost == nil ? "http" : "https"
        let (absoluteURLString, host) = Self.resolveURL(head: head, scheme: scheme,
                                                        interceptedHost: interceptedHost, interceptedPort: interceptedPort)
        guard let url = URL(string: absoluteURLString) else {
            events?.proxyDidLog("Bad URL: \(absoluteURLString)")
            respondError(context: context, status: .badRequest)
            return
        }

        let events = events(for: host)
        let requestHeaders = head.headers.map { HTTPHeader(name: $0.name, value: $0.value) }
        var bodyData: Data?
        if var body, body.readableBytes > 0 {
            bodyData = body.readData(length: body.readableBytes)
        }

        let flow = Flow(
            method: head.method.rawValue,
            url: url,
            scheme: scheme,
            host: host,
            path: head.uri.hasPrefix("/") ? head.uri : (url.path.isEmpty ? "/" : url.path),
            requestHeaders: requestHeaders,
            requestBody: bodyData,
            isTLS: scheme == "https",
            clientDescription: head.headers.first(name: "user-agent") ?? ""
        )
        flow.httpVersion = httpVersionLabel
        flow.mapLocalFile = localRule?.file
        events?.flowDidStart(flow)

        var request = HTTPClientRequest(url: absoluteURLString)
        request.method = head.method
        for header in head.headers {
            let lower = header.name.lowercased()
            if lower == "proxy-connection" || lower == "connection" { continue }
            request.headers.add(name: header.name, value: header.value)
        }
        let requestCopy = BodyCopy(of: .request, flow: flow, events: events)
        if let bodyData {
            request.body = .bytes(ByteBuffer(bytes: bodyData))
        } else if let stream {
            let length = head.headers.first(name: "content-length").flatMap { Int64($0) }
            let chunks = stream.body.map { chunk in
                await requestCopy.add(chunk)
                return chunk
            }
            request.body = .stream(chunks, length: length.map { .known($0) } ?? .unknown)
        }

        let channel = context.channel
        let connection = ClientConnections.connection(for: channel)
        connection?.requestStarted()
        let exchange = Exchange(flow: flow, channel: channel, events: events)
        let httpClient = self.httpClient
        let mapLocal = self.mapLocal
        let breakpoints = breakRule == nil ? nil : self.breakpoints
        // The limit runs until the response starts. It covers waiting for a free
        // connection and sending the body, so a large upload needs longer.
        let timeout: TimeAmount = stream == nil ? .seconds(60) : .minutes(10)

        let done = channel.eventLoop.makePromise(of: Void.self)
        running[flow.id] = Task { [request] in
            do {
                var request = request
                var sent = PausedRequest(method: request.method.rawValue, url: request.url,
                                         headers: requestHeaders, body: bodyData)
                if let breakpoints, breakRule?.pausesRequest == true, stream == nil,
                   (bodyData?.count ?? 0) <= breakpoints.bodyCap {
                    (request, sent) = try await breakpoints.pause(request, body: bodyData, flow: flow, events: events)
                }
                var response = if let localRule, let mapLocal {
                    try mapLocal.response(for: localRule, method: request.method.rawValue)
                } else {
                    try await httpClient.execute(request, timeout: timeout)
                }
                if let breakpoints, breakRule?.pausesResponse == true {
                    response = try await breakpoints.pause(response, request: sent, flow: flow, events: events)
                }
                try await exchange.relay(response)
                done.succeed()
            } catch {
                done.fail(error)
            }
        }
        done.futureResult.whenComplete { result in
            self.running[flow.id] = nil
            connection?.requestEnded()
            if stream != nil { flow.requestBody = requestCopy.kept }
            exchange.finish(result)
        }
    }

    /// One response on its way to the client.
    private final class Exchange: @unchecked Sendable {
        private let flow: Flow
        private let channel: Channel
        private weak var events: ProxyEventHandler?
        private let copy: BodyCopy
        /// Only used on the channel's event loop.
        private var sentHead = false

        init(flow: Flow, channel: Channel, events: ProxyEventHandler?) {
            self.flow = flow
            self.channel = channel
            self.events = events
            copy = BodyCopy(of: .response, flow: flow, events: events)
        }

        /// Pass the response on as it arrives. Each piece waits until the
        /// client took the one before, so a slow client slows the server down
        /// instead of filling memory.
        func relay(_ response: HTTPClientResponse) async throws {
            try await channel.eventLoop.submit { self.sendHead(response) }.get()
            for try await chunk in response.body {
                await copy.add(chunk)
                try await channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(chunk)))
            }
            try await channel.writeAndFlush(HTTPServerResponsePart.end(nil))
        }

        private func sendHead(_ response: HTTPClientResponse) {
            flow.statusCode = Int(response.status.code)
            // Keep the original headers for the inspector (transparency),
            // even though we may strip h3 Alt-Svc from what the client gets.
            flow.responseHeaders = response.headers.map { HTTPHeader(name: $0.name, value: $0.value) }
            flow.serverAdvertisedHTTP3 = HTTP3Policy.advertisesHTTP3(response.headers)
            events?.flowDidUpdate(flow)

            var headers = HTTP3Policy.blockHTTP3.value
                ? HTTP3Policy.stripHTTP3AltSvc(response.headers) : response.headers
            // The encoder adds chunked framing when there is no length.
            headers.remove(name: "Transfer-Encoding")
            headers.replaceOrAdd(name: "Connection", value: "keep-alive")
            if flow.method == "HEAD", !headers.contains(name: "Content-Length") {
                headers.add(name: "Content-Length", value: "0")
            }
            sentHead = true
            channel.writeAndFlush(HTTPServerResponsePart.head(
                HTTPResponseHead(version: .http1_1, status: response.status, headers: headers)), promise: nil)
        }

        func finish(_ result: Result<Void, Error>) {
            flow.responseBody = copy.kept
            flow.completedAt = Date()
            if case .failure(let error) = result {
                flow.error = sentHead
                    ? "The response was cut off: \(error)" : String(describing: error)
                if sentHead {
                    // Too late for an error status; closing tells the client
                    // that the body is incomplete.
                    channel.close(promise: nil)
                } else {
                    let head = HTTPResponseHead(version: .http1_1, status: .badGateway, headers: ["Content-Length": "0"])
                    channel.write(HTTPServerResponsePart.head(head), promise: nil)
                    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
                }
            }
            events?.flowDidComplete(flow)
        }
    }

    private func respondError(context: ChannelHandlerContext, status: HTTPResponseStatus) {
        let head = HTTPResponseHead(version: .http1_1, status: status)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        events?.proxyDidLog("Connection error: \(error)")
        context.close(promise: nil)
    }

    // MARK: - Helpers

    static func splitAuthority(_ authority: String, defaultPort: Int) -> (String, Int) {
        if let colon = authority.lastIndex(of: ":"),
           let port = Int(authority[authority.index(after: colon)...]) {
            return (String(authority[..<colon]), port)
        }
        return (authority, defaultPort)
    }

    static func resolveURL(head: HTTPRequestHead, scheme: String, interceptedHost: String?,
                           interceptedPort: Int = 443) -> (String, String) {
        // Plain proxy requests use an absolute-form URI already.
        if head.uri.lowercased().hasPrefix("http://") || head.uri.lowercased().hasPrefix("https://") {
            let host = URL(string: head.uri)?.host ?? (interceptedHost ?? "")
            return (head.uri, host)
        }
        let host = interceptedHost ?? head.headers.first(name: "host") ?? ""
        let path = head.uri.hasPrefix("/") ? head.uri : "/\(head.uri)"
        // A Host header already has its port.
        let port = interceptedHost == nil || interceptedPort == 443 ? "" : ":\(interceptedPort)"
        return ("\(scheme)://\(host)\(port)\(path)", host)
    }
}
