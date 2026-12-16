import XCTest
import NIO
import NIOHTTP1
import NIOHTTP2
import NIOSSL
@testable import WeaverCore

/// Bodies pass through the proxy in pieces, at the speed of the slower side.
final class BodyStreamingTests: XCTestCase {
    private var group: MultiThreadedEventLoopGroup!

    override func setUp() { group = MultiThreadedEventLoopGroup(numberOfThreads: 2) }
    override func tearDown() { try? group.syncShutdownGracefully() }

    // MARK: - Responses

    func testBodyOverTheCopyLimitArrivesWhole() async throws {
        let size = 60 << 20
        let run = try await start { .init(size: size) }
        let client = try await run.get("/")
        try await client.waitForEnd()
        XCTAssertEqual(client.received, size)
        XCTAssertTrue(client.isIntact)
        let flow = try await run.events.completed()
        XCTAssertNil(flow.error)
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertEqual(flow.responseBody?.count, BodyCopy.limit)
    }

    func testSlowClientSlowsTheServerDown() async throws {
        let size = 60 << 20
        let run = try await start(savesBodies: true) { .init(size: size) }
        let client = try await run.get("/", reads: false)
        try await Task.sleep(for: .seconds(1))
        XCTAssertLessThan(run.origin.sent.value, 20 << 20, "the proxy read ahead of the client")
        XCTAssertLessThan(run.events.saved.value, 8 << 20)

        client.startReading()
        try await client.waitForEnd()
        XCTAssertEqual(client.received, size)
        XCTAssertTrue(client.isIntact)
        let flow = try await run.events.completed()
        XCTAssertNil(flow.responseBody, "a saved body isn't kept in memory too")
        XCTAssertEqual(run.events.saved.value, size)
    }

    func testResponsesWithoutABody() async throws {
        for (method, status) in [("HEAD", 200), ("GET", 204), ("GET", 304)] {
            let run = try await start { .init(size: 0, status: status, hasLength: false) }
            let client = try await run.get("/", method: method)
            try await client.waitForEnd()
            XCTAssertEqual(client.status, status, method)
            let flow = try await run.events.completed()
            XCTAssertNil(flow.error)
            XCTAssertNil(flow.responseBody)
        }
    }

    func testChunkedResponse() async throws {
        let run = try await start { .init(size: 300_000, hasLength: false) }
        let client = try await run.get("/")
        try await client.waitForEnd()
        XCTAssertEqual(client.received, 300_000)
        XCTAssertTrue(client.isIntact)
    }

    func testEventStreamIsCapturedWhileItArrives() async throws {
        let run = try await start { .init(size: 64 << 10, contentType: "text/event-stream", staysOpen: true) }
        let client = try await run.get("/")
        let flow = try await run.events.updated { $0.responseSize == 64 << 10 }
        XCTAssertNil(flow.completedAt)
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertEqual(client.received, 64 << 10)

        try await client.channel.close()
        let finished = try await run.events.completed()
        XCTAssertEqual(finished.responseSize, 64 << 10)
    }

    func testResponseCutOffHalfway() async throws {
        let run = try await start { .init(size: 1 << 20, closesAfter: 400_000) }
        let client = try await run.get("/")
        do {
            try await client.waitForEnd()
            XCTFail("the client must notice that the body is incomplete")
        } catch {}
        let flow = try await run.events.completed()
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertNotNil(flow.error)
    }

    func testClientLeavingEndsTheRequest() async throws {
        let run = try await start { .init(size: 60 << 20) }
        let client = try await run.get("/", reads: false)
        try await Task.sleep(for: .milliseconds(300))
        try await client.channel.close()
        let flow = try await run.events.completed()
        XCTAssertNotNil(flow.error)
    }

    func testClientLeavingStopsAnUnansweredRequest() async throws {
        let run = try await start { .init(size: 0, answers: false) }
        let client = try await run.get("/")
        try await Task.sleep(for: .milliseconds(300))
        try await client.channel.close()
        let flow = try await run.events.completed()
        XCTAssertNotNil(flow.error)
    }

    // MARK: - Uploads

    func testLargeUploads() async throws {
        for hasLength in [true, false] {
            let run = try await start { .init(size: 5) }
            let client = try await run.connect()
            client.upload(8 << 20, to: run.url, hasLength: hasLength)
            try await client.waitForEnd()
            XCTAssertEqual(run.origin.received.value, 8 << 20)
            let flow = try await run.events.completed()
            XCTAssertNil(flow.error)
            XCTAssertEqual(flow.requestBody?.count, 8 << 20)
            XCTAssertEqual(flow.requestBody, Data(pattern(0, 8 << 20).readableBytesView))
        }
    }

    func testSlowServerSlowsTheUploadDown() async throws {
        let run = try await start(savesBodies: true) { .init(size: 5, readsBody: false) }
        let client = try await run.connect()
        client.upload(60 << 20, to: run.url, hasLength: true)
        try await Task.sleep(for: .seconds(1))
        XCTAssertGreaterThan(run.events.saved.value, 0)
        XCTAssertLessThan(run.events.saved.value, 20 << 20, "the proxy read ahead of the server")
        // The server leaving ends the request.
        try await run.origin.channel?.close()
        let flow = try await run.events.completed()
        XCTAssertNotNil(flow.error)
    }

    // MARK: - Undecrypted tunnels

    func testUndecryptedTunnelWaitsForASlowClient() async throws {
        let size = 60 << 20
        let run = try await start(bypass: true) { .init(size: size, closesWhenDone: true) }
        let client = try await run.connect(tunnel: true, reads: false)
        client.get("/")
        try await Task.sleep(for: .seconds(1))
        XCTAssertLessThan(run.origin.sent.value, 20 << 20)
        client.startReading()
        try await client.waitForEnd()
        XCTAssertEqual(client.received, size)
        XCTAssertTrue(client.isIntact)
    }

    // MARK: - HTTP/2

    /// A dozen downloads on one connection, as video apps do. Nothing may pile
    /// up in the proxy while the client is slow.
    func testSlowHTTP2ClientSlowsTheServerDown() async throws {
        let size = 12 << 20, count = 12
        let limits = ProxyLimits.tunnelExtension
        let originCA = try CertificateAuthority.generate(), ca = try CertificateAuthority.generate()
        let origin = Origin()
        let originContext = try TLSIdentity.serverContext(forHost: "localhost", ca: originCA)
        let reply: @Sendable (Channel) -> EventLoopFuture<Void> = {
            $0.pipeline.addHandler(OriginHandler(.init(size: size), origin))
        }
        let server = try await ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                channel.pipeline.addHandler(NIOSSLServerHandler(context: originContext)).flatMap {
                    channel.configureHTTP2SecureUpgrade(
                        h2ChannelConfigurator: { h2 in
                            h2.configureHTTP2Pipeline(mode: .server) { stream in
                                stream.pipeline.addHandler(HTTP2FramePayloadToHTTP1ServerCodec()).flatMap { reply(stream) }
                            }.map { _ in }
                        },
                        http1ChannelConfigurator: { h1 in
                            h1.pipeline.configureHTTPServerPipeline().flatMap { reply(h1) }
                        })
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        func trust(_ ca: CertificateAuthority) throws -> TLSConfiguration {
            var tls = TLSConfiguration.makeClientConfiguration()
            tls.trustRoots = .certificates([try NIOSSLCertificate(bytes: Array(ca.certificatePEM().utf8), format: .pem)])
            return tls
        }
        let events = Events(savesBodies: true)
        let port = Int.random(in: 20000...40000)
        let proxy = ProxyServer(port: port, ca: ca, events: events, limits: limits, upstreamTLS: try trust(originCA))
        try proxy.start()
        addTeardownBlock { proxy.shutdown(); try? await server.close() }

        let run = Run(group: group, proxyPort: port, originPort: server.localAddress!.port!, origin: origin, events: events)
        let channel = try await run.openTunnel(to: "localhost")
        var tls = try trust(ca)
        tls.applicationProtocols = ["h2"]
        try await channel.pipeline.addHandler(NIOSSLClientHandler(context: NIOSSLContext(configuration: tls), serverHostname: "localhost")).get()
        let multiplexer = try await channel.configureHTTP2Pipeline(mode: .client) { $0.eventLoop.makeSucceededVoidFuture() }.get()
        var clients: [Client] = []
        for _ in 0..<count {
            let client = Client(reads: false, loop: channel.eventLoop)
            let opened = channel.eventLoop.makePromise(of: Channel.self)
            multiplexer.createStreamChannel(promise: opened) { stream in
                stream.setOption(.autoRead, value: false)
                    .flatMap { stream.pipeline.addHandler(HTTP2FramePayloadToHTTP1ClientCodec(httpProtocol: .https)) }
                    .flatMap { stream.pipeline.addHandler(client) }
            }
            client.channel = try await opened.futureResult.get()
            client.get("/")
            clients.append(client)
        }
        try await Task.sleep(for: .seconds(2))
        XCTAssertLessThan(events.saved.value, 4 << 20)
        XCTAssertLessThan(origin.sent.value, 24 << 20, "mostly in the sockets' own buffers")

        for client in clients { client.startReading() }
        for client in clients {
            try await client.waitForEnd()
            XCTAssertEqual(client.received, size)
            XCTAssertTrue(client.isIntact)
        }
        XCTAssertEqual(events.saved.value, size * count)
    }

    // MARK: - Setup

    private func start(savesBodies: Bool = false, bypass: Bool = false,
                       _ reply: @escaping @Sendable () -> Reply) async throws -> Run {
        let origin = Origin()
        let server = try await ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMapThrowing {
                    try channel.pipeline.syncOperations.addHandler(OriginHandler(reply(), origin))
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        let events = Events(savesBodies: savesBodies)
        let port = Int.random(in: 20000...40000)
        let proxy = ProxyServer(port: port, ca: try .generate(), events: events,
                                filter: HostFilter(bypass: bypass ? ["127.0.0.1"] : []),
                                limits: .tunnelExtension)
        try proxy.start()
        addTeardownBlock { proxy.shutdown(); try? await server.close() }
        return Run(group: group, proxyPort: port, originPort: server.localAddress!.port!, origin: origin, events: events)
    }
}

/// Bytes that show when something is missing or out of order.
private func pattern(_ offset: Int, _ count: Int) -> ByteBuffer {
    if count > 1 << 20 {
        var buffer = ByteBuffer()
        for start in stride(from: offset, to: offset + count, by: 1 << 20) {
            buffer.writeImmutableBuffer(pattern(start, min(1 << 20, offset + count - start)))
        }
        return buffer
    }
    return patternBytes.getSlice(at: offset % 251, length: count)!
}
private let patternBytes = ByteBuffer(bytes: (0..<(1 << 20) + 251).map { UInt8($0 % 251) })

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add(_ n: Int) { lock.withLock { count += n } }
}

private struct Reply: Sendable {
    var size: Int
    var status = 200
    var hasLength = true
    var closesAfter: Int?
    var closesWhenDone = false
    var readsBody = true
    var answers = true
    var contentType: String?
    var staysOpen = false
}

private final class Origin: @unchecked Sendable {
    let sent = Counter(), received = Counter()
    private let lock = NSLock()
    private var current: Channel?
    var channel: Channel? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

private struct Run {
    let group: EventLoopGroup
    let proxyPort: Int
    let originPort: Int
    let origin: Origin
    let events: Events
    var url: String { "http://127.0.0.1:\(originPort)/" }

    func connect(tunnel: Bool = false, reads: Bool = true) async throws -> Client {
        let channel = tunnel ? try await openTunnel(to: "127.0.0.1")
            : try await ClientBootstrap(group: group).connect(host: "127.0.0.1", port: proxyPort).get()
        let client = Client(reads: reads, loop: channel.eventLoop)
        client.channel = channel
        try await client.channel.setOption(.autoRead, value: reads).get()
        try await client.channel.pipeline.addHTTPClientHandlers(leftOverBytesStrategy: .forwardBytes).get()
        try await client.channel.pipeline.addHandler(client).get()
        return client
    }

    func openTunnel(to host: String) async throws -> Channel {
        let channel = try await ClientBootstrap(group: group).connect(host: "127.0.0.1", port: proxyPort).get()
        let ready = channel.eventLoop.makePromise(of: Void.self)
        let waiter = TunnelReply(ready)
        try await channel.pipeline.addHandler(waiter).get()
        let address = "\(host):\(originPort)"
        try await channel.writeAndFlush(ByteBuffer(string: "CONNECT \(address) HTTP/1.1\r\nHost: \(address)\r\n\r\n"))
        try await ready.futureResult.get()
        try await channel.pipeline.removeHandler(waiter).get()
        return channel
    }

    func get(_ path: String, method: String = "GET", reads: Bool = true) async throws -> Client {
        let client = try await connect(reads: reads)
        client.get(url, method: method)
        return client
    }
}

private final class TunnelReply: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    private let ready: EventLoopPromise<Void>
    init(_ ready: EventLoopPromise<Void>) { self.ready = ready }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) { ready.succeed() }
    func channelInactive(context: ChannelHandlerContext) { ready.fail(ChannelError.eof) }
}

private final class Client: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPClientResponsePart

    let loop: EventLoop
    var channel: Channel!
    private let end: EventLoopPromise<Void>
    private(set) var received = 0
    private(set) var isIntact = true
    private(set) var status = 0

    init(reads: Bool, loop: EventLoop) {
        self.loop = loop
        end = loop.makePromise()
    }

    func get(_ uri: String, method: String = "GET") {
        let head = HTTPRequestHead(version: .http1_1, method: .init(rawValue: method), uri: uri,
                                   headers: ["Host": "127.0.0.1:\(URL(string: uri)?.port ?? 80)"])
        channel.write(HTTPClientRequestPart.head(head), promise: nil)
        channel.writeAndFlush(HTTPClientRequestPart.end(nil), promise: nil)
    }

    func upload(_ size: Int, to url: String, hasLength: Bool) {
        var head = HTTPRequestHead(version: .http1_1, method: .POST, uri: url,
                                   headers: ["Host": "127.0.0.1:\(URL(string: url)!.port!)"])
        head.headers.add(name: hasLength ? "Content-Length" : "Transfer-Encoding",
                         value: hasLength ? "\(size)" : "chunked")
        channel.write(HTTPClientRequestPart.head(head), promise: nil)
        channel.write(HTTPClientRequestPart.body(.byteBuffer(pattern(0, size))), promise: nil)
        channel.writeAndFlush(HTTPClientRequestPart.end(nil), promise: nil)
    }

    func startReading() { channel.setOption(.autoRead, value: true).whenComplete { _ in self.channel.read() } }

    /// Fails if the connection ends or nothing arrives before the response does.
    func waitForEnd() async throws {
        let timeout = loop.scheduleTask(in: .seconds(30)) { self.end.fail(ChannelError.connectTimeout(.seconds(30))) }
        defer { timeout.cancel() }
        try await end.futureResult.get()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head): status = Int(head.status.code)
        case .body(let chunk):
            if chunk != pattern(received, chunk.readableBytes) { isIntact = false }
            received += chunk.readableBytes
        case .end: end.succeed()
        }
    }
    func channelInactive(context: ChannelHandlerContext) { end.fail(ChannelError.eof) }
    func errorCaught(context: ChannelHandlerContext, error: Error) { end.fail(error) }
}

private final class OriginHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundIn = HTTPServerResponsePart
    typealias OutboundOut = HTTPServerResponsePart

    private let reply: Reply
    private let origin: Origin
    private var written = 0
    private var isReading = true

    init(_ reply: Reply, _ origin: Origin) {
        self.reply = reply
        self.origin = origin
    }

    func channelActive(context: ChannelHandlerContext) {
        origin.channel = context.channel
        context.fireChannelActive()
    }
    func read(context: ChannelHandlerContext) { if isReading { context.read() } }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head: if !reply.readsBody { isReading = false }
        case .body(let chunk): origin.received.add(chunk.readableBytes)
        case .end:
            guard reply.answers else { return }
            var headers: HTTPHeaders = reply.hasLength && !reply.staysOpen ? ["Content-Length": "\(reply.size)"] : [:]
            if let type = reply.contentType { headers.add(name: "Content-Type", value: type) }
            context.write(wrapOutboundOut(.head(.init(version: .http1_1, status: .init(statusCode: reply.status), headers: headers))), promise: nil)
            sendMore(context)
        }
    }

    private func sendMore(_ context: ChannelHandlerContext) {
        if let limit = reply.closesAfter, written >= limit {
            context.close(promise: nil)
            return
        }
        guard written < reply.size else {
            if reply.staysOpen { return }
            context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
                if self.reply.closesWhenDone { context.close(promise: nil) }
            }
            return
        }
        let count = min(64 << 10, reply.size - written)
        let chunk = pattern(written, count)
        written += count
        context.writeAndFlush(wrapOutboundOut(.body(.byteBuffer(chunk)))).whenSuccess {
            self.origin.sent.add(count)
            self.sendMore(context)
        }
    }
}

private final class Events: ProxyEventHandler, @unchecked Sendable {
    private let savesBodies: Bool
    let saved = Counter()
    private let lock = NSLock()
    private var done: Flow?
    private var latest: Flow?

    init(savesBodies: Bool) { self.savesBodies = savesBodies }

    func flowDidStart(_ flow: Flow) {}
    func flowDidUpdate(_ flow: Flow) { lock.withLock { latest = flow } }
    func flowDidComplete(_ flow: Flow) { lock.withLock { done = flow } }
    func proxyDidLog(_ message: String) {}
    func saveBody(_ chunk: ByteBuffer, _ part: BodyPart, of flow: Flow) async -> Bool {
        guard savesBodies else { return false }
        saved.add(chunk.readableBytes)
        return true
    }

    func completed() async throws -> Flow { try await wait { self.done } }

    func updated(until condition: (Flow) -> Bool) async throws -> Flow {
        try await wait { self.latest.flatMap { condition($0) ? $0 : nil } }
    }

    private func wait(for flow: () -> Flow?) async throws -> Flow {
        for _ in 0..<500 {
            if let flow = lock.withLock(flow) { return flow }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw ChannelError.eof
    }
}
