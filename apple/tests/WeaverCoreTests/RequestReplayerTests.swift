import XCTest
import NIOCore
import NIOPosix
import NIOHTTP1
@testable import WeaverCore

/// Replays against a local HTTP server that echoes what it received.
final class RequestReplayerTests: XCTestCase {
    private var group: MultiThreadedEventLoopGroup!
    private var server: Channel!
    private var base: String { "http://127.0.0.1:\(server.localAddress!.port!)" }

    override func setUpWithError() throws {
        group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        server = try ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(EchoHandler())
                }
            }
            .bind(host: "127.0.0.1", port: 0).wait()
    }

    override func tearDownWithError() throws {
        try server.close().wait()
        try group.syncShutdownGracefully()
    }

    func testSendsEditedRequestAndRecordsReply() async throws {
        let draft = RequestDraft(method: "PUT", url: base + "/echo?x=1",
                                 headers: [.init(name: "X-Test", value: "yes"),
                                           .init(name: "X-Off", value: "no", isEnabled: false)],
                                 body: .text("hello"), sourceFlowID: UUID())
        let request = try draft.validated()
        let flow = request.makeFlow()
        let response = await RequestReplayer.send(request)
        response.apply(to: flow)

        XCTAssertNil(flow.error)
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertNotNil(flow.completedAt)
        XCTAssertEqual(flow.httpVersion, "HTTP/1.1")
        let echoed = try XCTUnwrap(flow.responseBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(echoed.contains("PUT /echo?x=1"), echoed)
        XCTAssertTrue(echoed.contains("x-test: yes"), echoed)
        XCTAssertFalse(echoed.contains("x-off"), echoed)
        XCTAssertTrue(echoed.contains("host: 127.0.0.1"), echoed)
        XCTAssertTrue(echoed.hasSuffix("\n\nhello"), echoed)
    }

    func testDoesNotFollowRedirects() async throws {
        let request = try RequestDraft(url: base + "/redirect").validated()
        let response = await RequestReplayer.send(request)
        XCTAssertEqual(response.statusCode, 302)
        XCTAssertEqual(response.headers.first { $0.name.lowercased() == "location" }?.value, "/echo")
    }

    func testTransportFailureIsReported() async throws {
        // Port 1 on loopback refuses the connection.
        let request = try RequestDraft(url: "http://127.0.0.1:1/").validated()
        let response = await RequestReplayer.send(request, timeout: .seconds(1))
        XCTAssertNil(response.statusCode)
        XCTAssertNotNil(response.error)
    }
}

/// Answers `/redirect` with a 302, anything else with the request line,
/// lowercased headers and body.
private final class EchoHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private var head: HTTPRequestHead?
    private var body = ""

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            self.head = head
            body = ""
        case .body(var buffer):
            body += buffer.readString(length: buffer.readableBytes) ?? ""
        case .end:
            guard let head else { return }
            var headers = HTTPHeaders()
            let status: HTTPResponseStatus
            var text = ""
            if head.uri == "/redirect" {
                status = .found
                headers.add(name: "Location", value: "/echo")
            } else {
                status = .ok
                text = "\(head.method.rawValue) \(head.uri)\n"
                    + head.headers.map { "\($0.name.lowercased()): \($0.value)" }.joined(separator: "\n")
                    + "\n\n" + body
            }
            headers.add(name: "Content-Length", value: String(text.utf8.count))
            context.write(wrapOutboundOut(.head(HTTPResponseHead(version: head.version, status: status, headers: headers))), promise: nil)
            context.write(wrapOutboundOut(.body(.byteBuffer(context.channel.allocator.buffer(string: text)))), promise: nil)
            context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
        }
    }
}
