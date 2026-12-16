import XCTest
import NIOCore
import NIOPosix
import NIOHTTP1
@testable import WeaverCore
@testable import InspectorKit

@MainActor
final class RequestSenderTests: XCTestCase {
    func testEventStreamFillsInUntilStopped() async throws {
        let server = try await ServerBootstrap(group: .singletonMultiThreadedEventLoopGroup)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap { channel.pipeline.addHandler(EndlessEvents()) }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        addTeardownBlock { try await server.close() }

        var updates = 0
        let sender = RequestSender { updates += 1 }
        let request = try RequestDraft(url: "http://127.0.0.1:\(server.localAddress!.port!)/").validated()
        let flow = sender.send(request)
        XCTAssertTrue(flow.isReplay)
        XCTAssertEqual(flow.appDisplayName, "Weaver")
        try await wait { flow.responseSize > 0 }
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertNil(flow.completedAt)
        XCTAssertTrue(sender.isSending(flow))
        XCTAssertGreaterThan(updates, 1)

        sender.stop(flow)
        try await wait { flow.completedAt != nil }
        XCTAssertFalse(sender.isSending(flow))
        XCTAssertEqual(flow.error, "Stopped.")
        XCTAssertEqual(flow.statusCode, 200)
        XCTAssertEqual(flow.responseBody, Data("data: hello\n\n".utf8))
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}

private final class EndlessEvents: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .end = unwrapInboundIn(data) else { return }
        context.write(wrapOutboundOut(.head(.init(version: .http1_1, status: .ok,
                                                  headers: ["Content-Type": "text/event-stream"]))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(string: "data: hello\n\n")))), promise: nil)
    }
}
