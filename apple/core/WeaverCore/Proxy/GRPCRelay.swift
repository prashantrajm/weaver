import Foundation
import NIO
import NIOHPACK
import NIOHTTP1
import NIOHTTP2
import NIOSSL

/// Relays gRPC calls frame by frame.
///
/// The ordinary path (`ProxyConnectionHandler`) buffers the whole request and
/// then the whole response, and drops HTTP trailers. gRPC breaks on both:
/// streaming calls wait for messages that would never be forwarded, and every
/// call reports its status in a trailer. So a stream whose request is gRPC is
/// bridged to a stream on an HTTP/2 connection to the server, with headers,
/// messages, trailers and resets passed on as they arrive, and a copy kept for
/// the inspector.
///
/// Everything here runs on the client connection's event loop (the upstream
/// connection is opened on it too), which is what makes the `@unchecked
/// Sendable` types safe.
enum GRPCRelay {
    /// Bytes of each direction kept for the inspector. Relaying has no limit;
    /// this bounds memory for long streams, notably in the iOS extension.
    static let captureLimit = 4 * 1024 * 1024
    /// Most frequent in-flight update of a streaming call in the UI.
    static let updateInterval: TimeAmount = .milliseconds(250)
}

/// The HTTP/2 connection to the server for one client connection, opened by
/// its first gRPC call and shared by the rest.
final class GRPCUpstream: @unchecked Sendable {
    private let clientConnection: Channel
    private let host: String
    private let port: Int
    private var current: (id: Int, multiplexer: EventLoopFuture<HTTP2StreamMultiplexer>)?
    private var nextID = 0

    init(clientConnection: Channel, host: String, port: Int) {
        self.clientConnection = clientConnection
        self.host = host
        self.port = port
    }

    /// Opens a stream whose frames go to `handler`.
    func openStream(_ handler: GRPCServerStreamHandler) -> EventLoopFuture<Channel> {
        let loop = clientConnection.eventLoop
        return multiplexer().flatMap { multiplexer in
            let promise = loop.makePromise(of: Channel.self)
            multiplexer.createStreamChannel(promise: promise) { stream in
                stream.pipeline.addHandler(handler)
            }
            return promise.futureResult
        }
    }

    private func multiplexer() -> EventLoopFuture<HTTP2StreamMultiplexer> {
        if let current { return current.multiplexer }
        let id = nextID
        nextID += 1
        let future = connect(id: id)
        current = (id, future)
        future.whenFailure { _ in self.retire(id) }
        return future
    }

    /// Stop using a connection that closed or is going away; the next call
    /// opens a new one.
    private func retire(_ id: Int) {
        if current?.id == id { current = nil }
    }

    private func connect(id: Int) -> EventLoopFuture<HTTP2StreamMultiplexer> {
        let clientConnection = clientConnection
        let host = host
        return ClientBootstrap(group: clientConnection.eventLoop)
            .channelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    var tls = TLSConfiguration.makeClientConfiguration()
                    tls.applicationProtocols = ["h2"]
                    if !WebSocketInterception.verifyUpstreamCertificates.value {
                        tls.certificateVerification = .none
                    }
                    let name = WebSocketInterception.isIPAddress(host) ? nil : host
                    try channel.pipeline.syncOperations.addHandler(
                        NIOSSLClientHandler(context: NIOSSLContext(configuration: tls), serverHostname: name))
                }
            }
            .connect(host: host, port: port)
            .flatMap { channel in
                channel.closeFuture.whenComplete { _ in self.retire(id) }
                clientConnection.closeFuture.whenComplete { _ in channel.close(promise: nil) }
                return channel.configureHTTP2Pipeline(mode: .client, inboundStreamInitializer: nil).flatMap { multiplexer in
                    channel.pipeline.addHandler(GoAwayHandler { self.retire(id) }).map { multiplexer }
                }
            }
    }
}

/// Sees the connection-level frames left over by the stream multiplexer.
private final class GoAwayHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTP2Frame
    private let onGoAway: () -> Void
    init(onGoAway: @escaping () -> Void) { self.onGoAway = onGoAway }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        if case .goAway = unwrapInboundIn(data).payload { onGoAway() }
        context.fireChannelRead(data)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}

/// First handler in every client stream. A gRPC request is taken over by a
/// `GRPCExchange`; any other passes through to the ordinary handlers.
final class GRPCClientStreamHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = HTTP2Frame.FramePayload
    typealias OutboundIn = HTTP2Frame.FramePayload
    typealias OutboundOut = HTTP2Frame.FramePayload

    private let upstream: GRPCUpstream
    private let host: String
    private let port: Int
    private weak var events: ProxyEventHandler?
    private var sawHeaders = false
    private var exchange: GRPCExchange?

    init(upstream: GRPCUpstream, host: String, port: Int, events: ProxyEventHandler?) {
        self.upstream = upstream
        self.host = host
        self.port = port
        self.events = events
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let payload = unwrapInboundIn(data)
        if !sawHeaders, case .headers(let frame) = payload {
            sawHeaders = true
            if GRPC.isNativeGRPC(frame.headers.first(name: "content-type")) {
                let flow = Self.flow(for: frame.headers, host: host, port: port)
                let exchange = GRPCExchange(flow: flow, events: events, client: context)
                self.exchange = exchange
                exchange.start(on: upstream)
            }
        }
        if let exchange {
            exchange.receivedFromClient(payload)
        } else {
            context.fireChannelRead(data)
        }
    }

    func read(context: ChannelHandlerContext) {
        if let exchange { exchange.clientWantsRead() } else { context.read() }
    }

    func channelWritabilityChanged(context: ChannelHandlerContext) {
        exchange?.clientWritabilityChanged()
        context.fireChannelWritabilityChanged()
    }

    func channelInactive(context: ChannelHandlerContext) {
        exchange?.clientClosed(reason: nil)
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        guard let exchange else { return context.fireErrorCaught(error) }
        // A reset arrives as this error, just before the stream goes inactive.
        if let closed = error as? NIOHTTP2Errors.StreamClosed { exchange.clientClosed(reason: closed.errorCode) }
    }

    private static func flow(for headers: HPACKHeaders, host: String, port: Int) -> Flow {
        let path = headers.first(name: ":path") ?? "/"
        let authority = port == 443 ? host : "\(host):\(port)"
        let url = URL(string: "https://\(authority)\(path)") ?? URL(string: "https://\(authority)/")
        let flow = Flow(
            method: headers.first(name: ":method") ?? "POST",
            url: url ?? URL(string: "https://invalid/")!,
            scheme: "https",
            host: host,
            path: path,
            requestHeaders: [HTTPHeader(name: "host", value: headers.first(name: ":authority") ?? authority)]
                + headers.captured,
            isTLS: true,
            clientDescription: headers.first(name: "user-agent") ?? "")
        flow.httpVersion = "HTTP/2"
        return flow
    }
}

/// The only handler in an upstream stream; hands its frames to the exchange.
final class GRPCServerStreamHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = HTTP2Frame.FramePayload
    typealias OutboundIn = HTTP2Frame.FramePayload
    typealias OutboundOut = HTTP2Frame.FramePayload

    private let exchange: GRPCExchange
    init(exchange: GRPCExchange) { self.exchange = exchange }

    func handlerAdded(context: ChannelHandlerContext) { exchange.serverStream = context }
    func handlerRemoved(context: ChannelHandlerContext) { exchange.serverStream = nil }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        exchange.receivedFromServer(unwrapInboundIn(data))
    }

    func read(context: ChannelHandlerContext) { exchange.serverWantsRead() }

    func channelWritabilityChanged(context: ChannelHandlerContext) { exchange.serverWritabilityChanged() }

    func channelInactive(context: ChannelHandlerContext) { exchange.serverClosed(reason: nil) }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        if let closed = error as? NIOHTTP2Errors.StreamClosed {
            exchange.serverClosed(reason: closed.errorCode)
        } else {
            exchange.serverFailed(error)
        }
    }
}

/// One call: joins the client's stream to the server's and records the flow.
final class GRPCExchange: @unchecked Sendable {
    typealias Payload = HTTP2Frame.FramePayload

    private let flow: Flow
    private weak var events: ProxyEventHandler?
    private let loop: EventLoop
    private let captureLimit: Int

    private var client: ChannelHandlerContext?
    /// Set while the upstream stream's handler is installed.
    fileprivate var serverStream: ChannelHandlerContext?
    /// The upstream stream is open; until then client frames wait in `queued`.
    private var isConnected = false
    private var queued: [Payload] = []

    private var requestEnded = false
    private var gotResponseHead = false
    /// Completes once the response's last frame was written to the client.
    private var responseEnd: EventLoopFuture<Void>?
    private var serverError: Error?

    // Reads held back while the other side can't take more data.
    private var clientReadHeld = false
    private var serverReadHeld = false

    private var requestBody = Data()
    private var responseBody = Data()
    private var pendingUpdate: Scheduled<Void>?
    private var isFinished = false

    init(flow: Flow, events: ProxyEventHandler?, client: ChannelHandlerContext) {
        self.flow = flow
        self.events = events
        self.client = client
        self.captureLimit = ClientConnections.connection(for: client.channel)?.limits.grpcBytes ?? GRPCRelay.captureLimit
        self.loop = client.eventLoop
    }

    func start(on upstream: GRPCUpstream) {
        events?.flowDidStart(flow)
        upstream.openStream(GRPCServerStreamHandler(exchange: self)).whenComplete { result in
            switch result {
            case .success(let channel):
                guard self.client != nil, let server = self.serverStream else {
                    channel.close(promise: nil)   // the app gave up meanwhile
                    return
                }
                self.isConnected = true
                for payload in self.queued { server.write(Self.wrap(payload), promise: nil) }
                self.queued = []
                server.flush()
                self.serverWritabilityChanged()
            case .failure(let error):
                self.failBeforeResponse("Couldn't reach the server: \(error)")
            }
        }
    }

    // MARK: - App → server

    func receivedFromClient(_ payload: Payload) {
        guard let outgoing = Self.relayed(payload) else { return }
        if case .data(let frame) = outgoing { capture(frame.data, in: &requestBody) }
        if Self.endsStream(outgoing) { requestEnded = true }
        if isConnected {
            serverStream?.writeAndFlush(Self.wrap(outgoing), promise: nil)
        } else {
            queued.append(outgoing)
        }
    }

    func clientWantsRead() {
        if isConnected, serverStream?.channel.isWritable == true {
            client?.read()
        } else {
            clientReadHeld = true
        }
    }

    func serverWritabilityChanged() {
        guard clientReadHeld, isConnected, serverStream?.channel.isWritable == true else { return }
        clientReadHeld = false
        client?.read()
    }

    func clientClosed(reason: HTTP2ErrorCode?) {
        guard client != nil else { return }
        client = nil
        queued = []
        finish(error: "The app cancelled the call.")   // first: the reset closes the server's stream synchronously
        if !(requestEnded && responseEnd != nil), let server = serverStream {
            if isConnected { server.writeAndFlush(Self.wrap(.rstStream(reason ?? .cancel)), promise: nil) }
            else { server.close(promise: nil) }
        }
    }

    // MARK: - Server → app

    func receivedFromServer(_ payload: Payload) {
        guard var outgoing = Self.relayed(payload) else { return }
        switch outgoing {
        case .headers(var frame):
            if !gotResponseHead {
                let status = frame.headers.first(name: ":status").flatMap { Int($0) }
                if let status, (100..<200).contains(status) { break }   // interim response
                gotResponseHead = true
                flow.statusCode = status
                flow.responseHeaders = frame.headers.captured
                let http = HTTPHeaders(frame.headers.captured.map { ($0.name, $0.value) })
                flow.serverAdvertisedHTTP3 = HTTP3Policy.advertisesHTTP3(http)
                if flow.serverAdvertisedHTTP3, HTTP3Policy.blockHTTP3.value {
                    frame.headers.remove(name: "alt-svc")
                    for value in HTTP3Policy.stripHTTP3AltSvc(http)["alt-svc"] {
                        frame.headers.add(name: "alt-svc", value: value)
                    }
                    outgoing = .headers(frame)
                }
                scheduleUpdate()
            } else {
                flow.responseTrailers = frame.headers.captured
            }
        case .data(let frame):
            capture(frame.data, in: &responseBody)
        default:
            break
        }

        guard let client else { return }
        if Self.endsStream(outgoing) {
            let promise = loop.makePromise(of: Void.self)
            responseEnd = promise.futureResult
            finish(error: nil)   // first: this write can close the stream synchronously
            client.writeAndFlush(Self.wrap(outgoing), promise: promise)
        } else {
            client.writeAndFlush(Self.wrap(outgoing), promise: nil)
        }
    }

    func serverWantsRead() {
        if client?.channel.isWritable ?? true { serverStream?.read() } else { serverReadHeld = true }
    }

    func clientWritabilityChanged() {
        guard serverReadHeld, client?.channel.isWritable == true else { return }
        serverReadHeld = false
        serverStream?.read()
    }

    func serverFailed(_ error: Error) {
        serverError = error
    }

    func serverClosed(reason: HTTP2ErrorCode?) {
        guard isConnected else { return }
        isConnected = false
        if let responseEnd {
            // The server answered without waiting for the rest of the request.
            // Its reply may still be queued for the app, so close after it.
            if !requestEnded {
                responseEnd.whenComplete { _ in
                    self.client?.writeAndFlush(Self.wrap(.rstStream(reason ?? .noError)), promise: nil)
                }
            }
            return
        }
        let detail = reason.map { "reset by the server: \($0)" }
            ?? serverError.map { "\($0)" } ?? "the server closed the connection"
        if gotResponseHead {
            finish(error: "The call ended early (\(detail)).")
            client?.writeAndFlush(Self.wrap(.rstStream(reason ?? .internalError)), promise: nil)
        } else if let reason {
            finish(error: "The call failed (\(detail)).")
            client?.writeAndFlush(Self.wrap(.rstStream(reason)), promise: nil)
        } else {
            failBeforeResponse("The call failed (\(detail)).")
        }
    }

    /// Answer 502, which gRPC clients report as UNAVAILABLE.
    private func failBeforeResponse(_ message: String) {
        finish(error: message)
        if let client, responseEnd == nil {
            let promise = loop.makePromise(of: Void.self)
            responseEnd = promise.futureResult
            client.writeAndFlush(Self.wrap(.headers(.init(headers: [":status": "502"], endStream: true))), promise: promise)
            if !requestEnded {
                promise.futureResult.whenComplete { _ in
                    self.client?.writeAndFlush(Self.wrap(.rstStream(.noError)), promise: nil)
                }
            }
        }
    }

    // MARK: - Recording

    private func capture(_ data: IOData, in body: inout Data) {
        guard !isFinished, case .byteBuffer(let buffer) = data else { return }
        let room = captureLimit - body.count
        guard room > 0, buffer.readableBytes > 0 else { return }
        body.append(contentsOf: buffer.readableBytesView.prefix(room))
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        guard pendingUpdate == nil, !isFinished else { return }
        pendingUpdate = loop.scheduleTask(in: GRPCRelay.updateInterval) {
            self.pendingUpdate = nil
            self.publishBodies()
            self.events?.flowDidUpdate(self.flow)
        }
    }

    private func publishBodies() {
        flow.requestBody = requestBody.isEmpty ? nil : requestBody
        flow.responseBody = responseBody.isEmpty ? nil : responseBody
    }

    private func finish(error: String?) {
        guard !isFinished else { return }
        isFinished = true
        pendingUpdate?.cancel()
        pendingUpdate = nil
        publishBodies()
        flow.error = error
        flow.completedAt = Date()
        events?.flowDidComplete(flow)
    }

    // MARK: - Frames

    private static func wrap(_ payload: Payload) -> NIOAny { NIOAny(payload) }

    /// The frames worth passing on. Priorities, windows and padding belong to
    /// one connection; NIO manages them for each side.
    private static func relayed(_ payload: Payload) -> Payload? {
        switch payload {
        case .headers(let frame): return .headers(.init(headers: frame.headers, endStream: frame.endStream))
        case .data(let frame): return .data(.init(data: frame.data, endStream: frame.endStream))
        default: return nil
        }
    }

    private static func endsStream(_ payload: Payload) -> Bool {
        switch payload {
        case .headers(let frame): return frame.endStream
        case .data(let frame): return frame.endStream
        default: return false
        }
    }
}

private extension HPACKHeaders {
    /// Regular headers (no `:pseudo` ones) for the inspector.
    var captured: [HTTPHeader] {
        compactMap { $0.name.hasPrefix(":") ? nil : HTTPHeader(name: $0.name, value: $0.value) }
    }
}
