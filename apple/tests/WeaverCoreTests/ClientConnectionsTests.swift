import XCTest
import NIO
import NIOHTTP1
@testable import WeaverCore

final class ClientConnectionsTests: XCTestCase {
    private typealias Usage = ClientConnections.Usage
    private let limits = ProxyLimits.ClientLimits(
        idleSeconds: 60, undecryptedIdleSeconds: 120, webSocketIdleSeconds: 600,
        maxConnections: 4, webSocketMessages: 20, grpcBytes: 1024)

    func testClosesOnlyIdleConnections() {
        let usage = [
            Usage(idleSeconds: 61), Usage(idleSeconds: 59),
            Usage(idleSeconds: 300, hasRequest: true),
            Usage(idleSeconds: 119, kind: .undecrypted), Usage(idleSeconds: 121, kind: .undecrypted),
            Usage(idleSeconds: 599, kind: .webSocket), Usage(idleSeconds: 601, kind: .webSocket),
        ]
        XCTAssertEqual(ClientConnections.expired(usage, limits: limits), [0, 4, 6])
    }

    func testOverTheCapClosesLongestIdleFirst() {
        let usage = [10, 40, 20, 30, 2, 1].map { Usage(idleSeconds: $0) }
        XCTAssertEqual(ClientConnections.expired(usage, limits: limits), [1, 3])
        // Connections in use are never closed, even over the cap.
        let active = (0..<10).map { _ in Usage(idleSeconds: 1) }
        XCTAssertEqual(ClientConnections.expired(active, limits: limits), [])
    }

    func testLowMemoryClosesSooner() {
        let usage = [Usage(idleSeconds: 11), Usage(idleSeconds: 11, kind: .undecrypted),
                     Usage(idleSeconds: 21, kind: .undecrypted), Usage(idleSeconds: 500, kind: .webSocket)]
        XCTAssertEqual(ClientConnections.expired(usage, limits: limits, idleSeconds: 10), [0, 2])
    }

    func testRecentCacheDropsLeastRecentlyUsed() {
        let cache = RecentCache<String, Int>(capacity: 2)
        cache["a"] = 1
        cache["b"] = 2
        _ = cache["a"]
        cache["c"] = 3
        XCTAssertEqual(cache["a"], 1)
        XCTAssertNil(cache["b"])
        XCTAssertEqual(cache["c"], 3)
    }

    func testConnectionsToAHostShareATLSContext() throws {
        let ca = try CertificateAuthority.generate()
        let first = try TLSIdentity.serverContext(forHost: "a.test", ca: ca)
        XCTAssertTrue(first === (try TLSIdentity.serverContext(forHost: "a.test", ca: ca)))
        XCTAssertFalse(first === (try TLSIdentity.serverContext(forHost: "b.test", ca: ca)))
    }

    /// Through a real proxy: an idle connection is closed, one waiting for a
    /// slow response isn't.
    func testProxyClosesIdleButNotBusyConnections() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        addTeardownBlock { try? await group.shutdownGracefully() }
        let origin = try await ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMapThrowing {
                    try channel.pipeline.syncOperations.addHandler(SlowServer())
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        let originPort = try XCTUnwrap(origin.localAddress?.port)

        let port = Int.random(in: 20000...40000)
        let proxy = ProxyServer(port: port, ca: try .generate(), events: nil, limits: .tunnelExtension)
        try proxy.start()
        defer { proxy.shutdown() }
        let response = group.next().makePromise(of: String.self)
        let client = try await ClientBootstrap(group: group)
            .channelInitializer { channel in
                channel.pipeline.addHandler(FirstBytes(response))
            }
            .connect(host: "127.0.0.1", port: port).get()
        let address = "127.0.0.1:\(originPort)"
        try await client.writeAndFlush(ByteBuffer(string: "GET http://\(address)/ HTTP/1.1\r\nHost: \(address)\r\n\r\n"))

        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(proxy.clientCount, 1)
        proxy.freeMemory(closingIdleAfter: 0)
        let head = try await response.futureResult.get()
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 200"), head)
        try await Task.sleep(for: .milliseconds(200))

        proxy.freeMemory(closingIdleAfter: 0)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(proxy.clientCount, 0)
        XCTAssertFalse(client.isActive)
        try await origin.close()
    }

    private final class FirstBytes: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        private let promise: EventLoopPromise<String>
        init(_ promise: EventLoopPromise<String>) { self.promise = promise }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            promise.succeed(String(buffer: unwrapInboundIn(data)))
        }
        func channelInactive(context: ChannelHandlerContext) { promise.fail(ChannelError.eof) }
    }

    private final class SlowServer: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            guard case .end = unwrapInboundIn(data) else { return }
            let channel = context.channel
            context.eventLoop.scheduleTask(in: .seconds(1)) {
                let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["content-length": "0"])
                channel.write(HTTPServerResponsePart.head(head), promise: nil)
                channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
            }
        }
    }
}
