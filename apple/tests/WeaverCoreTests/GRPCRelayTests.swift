import XCTest
import NIO
import NIOHPACK
import NIOHTTP2
import NIOSSL
@testable import WeaverCore

/// gRPC calls through the proxy against a local HTTP/2 server: trailers and
/// resets must reach the app, and messages must flow before the call ends.
final class GRPCRelayTests: XCTestCase {
    typealias Payload = HTTP2Frame.FramePayload

    private var group: MultiThreadedEventLoopGroup!
    private var ca: CertificateAuthority!
    private var proxy: ProxyServer!
    private var recorder: Recorder!
    private var server: Channel!
    private let serverConnections = Counter()
    private let serverResets = Counter()

    override func setUpWithError() throws {
        group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
        ca = try CertificateAuthority.generate()
        recorder = Recorder()
        WebSocketInterception.verifyUpstreamCertificates.value = false
        let port = Int.random(in: 20000...40000)
        proxy = ProxyServer(host: "127.0.0.1", port: port, ca: ca, events: recorder)
        try proxy.start()

        let tls = try TLSIdentity.serverContext(for: ca.leaf(forHost: "localhost"), caCertificate: ca.certificate)
        server = try ServerBootstrap(group: group)
            .childChannelInitializer { [serverConnections, serverResets] channel in
                serverConnections.increment()
                return channel.pipeline.addHandler(NIOSSLServerHandler(context: tls)).flatMap {
                    channel.configureHTTP2Pipeline(mode: .server) { stream in
                        stream.pipeline.addHandler(TestService(resets: serverResets))
                    }.map { _ in }
                }
            }
            .bind(host: "127.0.0.1", port: 0).wait()
    }

    override func tearDownWithError() throws {
        WebSocketInterception.verifyUpstreamCertificates.value = true
        proxy.shutdown()
        try? server.close().wait()
        try group.syncShutdownGracefully()
    }

    func testUnaryCallDeliversTrailers() throws {
        let call = try connect().call("/test.Echo/Echo")
        call.send([1, 2, 3], end: true)
        let reply = try call.waitForEnd()

        XCTAssertEqual(reply.headers.first(name: ":status"), "200")
        XCTAssertEqual(reply.headers.first(name: "saw-te"), "trailers", "some servers reject calls without te: trailers")
        XCTAssertEqual(reply.body, Self.message([1, 2, 3]))
        XCTAssertEqual(reply.trailers?.first(name: "grpc-status"), "0")

        let flow = try recorder.completed(1)[0]
        XCTAssertEqual(flow.requestBody.map(Array.init), Self.message([1, 2, 3]))
        XCTAssertEqual(flow.responseBody.map(Array.init), Self.message([1, 2, 3]))
        XCTAssertEqual(flow.grpcStatus?.isOK, true)
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertEqual(flow.path, "/test.Echo/Echo")
        XCTAssertNil(flow.error)
    }

    func testMessagesFlowBothWaysBeforeTheCallEnds() throws {
        let call = try connect().call("/test.Echo/Echo")
        call.send([1], end: false)
        try call.waitForBody(Self.message([1]))      // hangs if the request is buffered
        call.send([2], end: false)
        try call.waitForBody(Self.message([1]) + Self.message([2]))
        call.send([3], end: true)
        XCTAssertEqual(try call.waitForEnd().trailers?.first(name: "grpc-status"), "0")
        XCTAssertEqual(try recorder.completed(1)[0].grpcResponse?.messages.count, 3)
    }

    /// An error with no reply is one HEADERS frame that ends the stream;
    /// clients reject it when it's split into headers and an empty body.
    func testTrailersOnlyResponseStaysOneFrame() throws {
        let call = try connect().call("/test.Echo/Fail")
        call.send([1], end: true)
        let reply = try call.waitForEnd()
        XCTAssertEqual(reply.frames, 1)
        XCTAssertEqual(reply.headers.first(name: "grpc-status"), "5")
        XCTAssertEqual(try recorder.completed(1)[0].grpcStatus, GRPCStatus(code: 5, message: "no such user"))
    }

    func testCancellingReachesTheServer() throws {
        let call = try connect().call("/test.Echo/Echo")
        call.send([1], end: false)
        try call.waitForBody(Self.message([1]))
        call.channel.close(promise: nil)
        try wait("server sees the reset") { self.serverResets.value == 1 }
        XCTAssertEqual(try recorder.completed(1)[0].error, "The app cancelled the call.")
    }

    func testServerResetReachesTheApp() throws {
        let call = try connect().call("/test.Echo/Reset")
        call.send([1], end: true)
        let reply = try call.waitForEnd()
        XCTAssertEqual(reply.reset, .enhanceYourCalm)
        XCTAssertNotNil(try recorder.completed(1)[0].error)
    }

    func testLargeMessagesRelayInFullButCaptureIsCapped() throws {
        let call = try connect().call("/test.Echo/Echo")
        let big = [UInt8](repeating: 7, count: GRPCRelay.captureLimit + 1_000_000)
        call.send(big, end: true)
        XCTAssertEqual(try call.waitForEnd().body.count, big.count + 5)
        XCTAssertEqual(try recorder.completed(1)[0].responseBody?.count, GRPCRelay.captureLimit)
    }

    func testCallsShareOneServerConnection() throws {
        let connection = try connect()
        let calls = try (0..<20).map { i in
            let call = try connection.call("/test.Echo/Echo")
            call.send([UInt8(i)], end: true)
            return call
        }
        for (i, call) in calls.enumerated() {
            XCTAssertEqual(try call.waitForEnd().body, Self.message([UInt8(i)]))
        }
        XCTAssertEqual(serverConnections.value, 1)
        _ = try recorder.completed(20)
    }

    func testUnreachableServerAnswers502() throws {
        let port = server.localAddress!.port!
        try server.close().wait()
        let call = try connect(port: port).call("/test.Echo/Echo")
        call.send([1], end: true)
        XCTAssertEqual(try call.waitForEnd().headers.first(name: ":status"), "502")
        XCTAssertNotNil(try recorder.completed(1)[0].error)
    }

    // MARK: - Helpers

    static func message(_ payload: [UInt8]) -> [UInt8] {
        let n = payload.count
        return [0, UInt8(n >> 24), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] + payload
    }

    /// CONNECT through the proxy, then TLS and HTTP/2 like an app would.
    private func connect(port: Int? = nil) throws -> Connection {
        let channel = try ClientBootstrap(group: group).connect(host: "127.0.0.1", port: proxy.port).wait()
        let established = channel.eventLoop.makePromise(of: Void.self)
        try channel.pipeline.addHandler(ConnectReply(promise: established), name: "connect").wait()
        let target = "localhost:\(port ?? server.localAddress!.port!)"
        try channel.writeAndFlush(ByteBuffer(string: "CONNECT \(target) HTTP/1.1\r\nHost: \(target)\r\n\r\n")).wait()
        try established.futureResult.wait()
        try channel.pipeline.removeHandler(name: "connect").wait()

        var tls = TLSConfiguration.makeClientConfiguration()
        tls.trustRoots = .certificates([try NIOSSLCertificate(bytes: Array(try ca.certificatePEM().utf8), format: .pem)])
        tls.applicationProtocols = ["h2"]
        let context = try NIOSSLContext(configuration: tls)
        let multiplexer = try channel.eventLoop.submit {
            try channel.pipeline.syncOperations.addHandler(NIOSSLClientHandler(context: context, serverHostname: "localhost"))
        }.flatMap { channel.configureHTTP2Pipeline(mode: .client, inboundStreamInitializer: nil) }.wait()
        return Connection(channel: channel, multiplexer: multiplexer)
    }

    private struct Connection {
        let channel: Channel
        let multiplexer: HTTP2StreamMultiplexer

        func call(_ path: String) throws -> Call {
            let collector = Collector()
            let promise = channel.eventLoop.makePromise(of: Channel.self)
            multiplexer.createStreamChannel(promise: promise) { $0.pipeline.addHandler(collector) }
            let stream = try promise.futureResult.wait()
            let headers: HPACKHeaders = [
                ":method": "POST", ":scheme": "https", ":path": path, ":authority": "localhost",
                "content-type": "application/grpc", "te": "trailers",
            ]
            stream.writeAndFlush(Payload.headers(.init(headers: headers)), promise: nil)
            return Call(channel: stream, collector: collector)
        }
    }

    private struct Call {
        let channel: Channel
        let collector: Collector

        func send(_ payload: [UInt8], end: Bool) {
            let buffer = ByteBuffer(bytes: GRPCRelayTests.message(payload))
            channel.writeAndFlush(Payload.data(.init(data: .byteBuffer(buffer), endStream: end)), promise: nil)
        }
        func waitForBody(_ body: [UInt8]) throws {
            try GRPCRelayTests.wait("body") { collector.reply.body == body }
        }
        func waitForEnd() throws -> Reply {
            try GRPCRelayTests.wait("end of call") { collector.reply.ended }
            return collector.reply
        }
    }

    struct Reply {
        var headers = HPACKHeaders()
        var body: [UInt8] = []
        var trailers: HPACKHeaders?
        var frames = 0
        var reset: HTTP2ErrorCode?
        var ended = false
    }

    private final class Collector: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = Payload
        private let lock = NSLock()
        private var stored = Reply()
        var reply: Reply { lock.withLock { stored } }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            lock.withLock {
                switch unwrapInboundIn(data) {
                case .headers(let frame):
                    if stored.frames == 0 { stored.headers = frame.headers } else { stored.trailers = frame.headers }
                    stored.frames += 1
                    if frame.endStream { stored.ended = true }
                case .data(let frame):
                    if case .byteBuffer(let buffer) = frame.data { stored.body += buffer.readableBytesView }
                    stored.frames += 1
                    if frame.endStream { stored.ended = true }
                default: break
                }
            }
        }
        func errorCaught(context: ChannelHandlerContext, error: Error) {
            if let closed = error as? NIOHTTP2Errors.StreamClosed {
                lock.withLock { stored.reset = closed.errorCode; stored.ended = true }
            }
        }
    }

    private final class ConnectReply: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        private let promise: EventLoopPromise<Void>
        init(promise: EventLoopPromise<Void>) { self.promise = promise }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) { promise.succeed(()) }
    }

    /// Echo sends every DATA frame straight back; Fail and Reset do that.
    private final class TestService: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = Payload
        typealias OutboundOut = Payload
        private let resets: Counter
        private var path = ""
        init(resets: Counter) { self.resets = resets }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .headers(let frame):
                path = frame.headers.first(name: ":path") ?? ""
                guard path.hasSuffix("Echo") else { return }
                write(.headers(.init(headers: [":status": "200", "content-type": "application/grpc",
                                               "saw-te": frame.headers.first(name: "te") ?? ""])), context)
            case .data(let frame):
                if path.hasSuffix("Fail") {
                    write(.headers(.init(headers: [":status": "200", "content-type": "application/grpc", "grpc-status": "5",
                                                   "grpc-message": "no%20such%20user"], endStream: true)), context)
                } else if path.hasSuffix("Reset") {
                    write(.rstStream(.enhanceYourCalm), context)
                } else {
                    write(.data(.init(data: frame.data)), context)
                    if frame.endStream {
                        write(.headers(.init(headers: ["grpc-status": "0"], endStream: true)), context)
                    }
                }
            default: break
            }
        }
        private func write(_ payload: Payload, _ context: ChannelHandlerContext) {
            context.writeAndFlush(wrapOutboundOut(payload), promise: nil)
        }
        func errorCaught(context: ChannelHandlerContext, error: Error) {
            if (error as? NIOHTTP2Errors.StreamClosed)?.errorCode == .cancel { resets.increment() }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
    }

    private final class Recorder: ProxyEventHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var flows: [Flow] = []
        func flowDidStart(_ flow: Flow) {}
        func flowDidComplete(_ flow: Flow) { lock.withLock { flows.append(flow) } }
        func proxyDidLog(_ message: String) {}
        func completed(_ count: Int) throws -> [Flow] {
            try GRPCRelayTests.wait("\(count) captured flows") { self.lock.withLock { self.flows.count >= count } }
            let flows = lock.withLock { self.flows }
            XCTAssertEqual(flows.count, count)
            return flows
        }
    }

    private struct TimedOut: Error { let what: String }

    private static func wait(_ what: String, until condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else { throw TimedOut(what: what) }
            usleep(2_000)
        }
    }
    private func wait(_ what: String, until condition: () -> Bool) throws { try Self.wait(what, until: condition) }
}
