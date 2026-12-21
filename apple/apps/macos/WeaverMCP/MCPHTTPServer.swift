import Foundation
import NIO
import NIOHTTP1

/// MCP's Streamable HTTP transport, reduced to what Weaver needs: one POST
/// endpoint answering with plain JSON. No sessions and no SSE stream, which
/// the spec allows. Listens on loopback only and requires the bearer token.
public final class MCPHTTPServer: @unchecked Sendable {
    public typealias Responder = @Sendable (Data) async -> Data?
    public typealias ClientObserver = @Sendable (pid_t) -> Void

    /// The bundled helper sends its process ID, so a Weaver started for it
    /// can quit once no helper is left.
    static let clientPIDHeader = "Weaver-Client-PID"

    public static let path = "/mcp"
    static let maxBodySize = 4 << 20

    public let port: Int
    private let token: String
    private let respond: Responder
    private let observeClient: ClientObserver?
    private let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private var channel: Channel?

    public init(port: Int, token: String, observeClient: ClientObserver? = nil, respond: @escaping Responder) {
        self.port = port
        self.token = token
        self.observeClient = observeClient
        self.respond = respond
    }

    /// Binds the listener. Throws when the port is taken.
    public func start() throws {
        let policy = RequestPolicy(port: port, token: token)
        let respond = self.respond
        let observeClient = self.observeClient
        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 64)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline(withErrorHandling: true).flatMap {
                    channel.pipeline.addHandler(MCPRequestHandler(policy: policy, observeClient: observeClient, respond: respond))
                }
            }
        channel = try bootstrap.bind(host: "127.0.0.1", port: port).wait()
    }

    public func stop() {
        let channel = self.channel
        self.channel = nil
        let group = self.group
        channel?.close(promise: nil)
        DispatchQueue.global().async { try? group.syncShutdownGracefully() }
    }

    /// 256 random bits, hex-encoded.
    public static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", generator.next() as UInt64) }.joined()
    }
}

/// What a request must look like to be answered.
struct RequestPolicy: Sendable {
    let port: Int
    let token: String

    enum Verdict: Equatable {
        case allow
        case reject(HTTPResponseStatus, String)
    }

    func check(_ head: HTTPRequestHead) -> Verdict {
        guard head.uri.split(separator: "?").first.map(String.init) == MCPHTTPServer.path else {
            return .reject(.notFound, "Not found")
        }
        // A web page could reach a loopback port by rebinding its own DNS name
        // to 127.0.0.1. It can't forge Host or drop Origin, so check both.
        guard isLoopbackHost(head.headers.first(name: "host")) else {
            return .reject(.forbidden, "Forbidden host")
        }
        if head.headers.first(name: "origin") != nil {
            return .reject(.forbidden, "Browser requests are not allowed")
        }
        guard authorized(head.headers.first(name: "authorization")) else {
            return .reject(.unauthorized, "Missing or wrong token. Copy it from Weaver › Settings › AI Assistants.")
        }
        guard head.method == .POST else {
            return .reject(.methodNotAllowed, "Use POST")
        }
        if let version = head.headers.first(name: "mcp-protocol-version"),
           !MCPServerCore.supportedVersions.contains(version) {
            return .reject(.badRequest, "Unsupported protocol version \(version)")
        }
        return .allow
    }

    private func isLoopbackHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return ["127.0.0.1", "localhost", "[::1]"].contains { host == $0 || host == "\($0):\(port)" }
    }

    private func authorized(_ header: String?) -> Bool {
        guard let header, header.lowercased().hasPrefix("bearer ") else { return false }
        let given = Array(header.dropFirst("bearer ".count).trimmingCharacters(in: .whitespaces).utf8)
        let expected = Array(token.utf8)
        guard given.count == expected.count else { return false }
        return zip(given, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

private final class MCPRequestHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let policy: RequestPolicy
    private let respond: MCPHTTPServer.Responder
    private let observeClient: MCPHTTPServer.ClientObserver?
    private var head: HTTPRequestHead?
    private var body = ByteBuffer()
    private var rejected = false

    init(policy: RequestPolicy, observeClient: MCPHTTPServer.ClientObserver?, respond: @escaping MCPHTTPServer.Responder) {
        self.policy = policy
        self.observeClient = observeClient
        self.respond = respond
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            self.head = head
            body.clear()
            rejected = false
            if case .reject(let status, let message) = policy.check(head) {
                rejected = true
                send(context, status: status, json: Self.errorBody(message), keepAlive: false)
            } else if let pid = head.headers.first(name: MCPHTTPServer.clientPIDHeader).flatMap(pid_t.init), pid > 0 {
                observeClient?(pid)
            }
        case .body(var chunk):
            guard !rejected else { return }
            if body.readableBytes + chunk.readableBytes > MCPHTTPServer.maxBodySize {
                rejected = true
                send(context, status: .payloadTooLarge, json: Self.errorBody("Request too large"), keepAlive: false)
                return
            }
            body.writeBuffer(&chunk)
        case .end:
            guard !rejected, let head else { return }
            let keepAlive = head.isKeepAlive
            let request = Data(body.readableBytesView)
            let respond = self.respond
            let bound = NIOLoopBound((self, context), eventLoop: context.eventLoop)
            let promise = context.eventLoop.makePromise(of: Data?.self)
            promise.completeWithTask { await respond(request) }
            promise.futureResult.whenSuccess { reply in
                let (handler, context) = bound.value
                if let reply {
                    handler.send(context, status: .ok, json: reply, keepAlive: keepAlive)
                } else {
                    handler.send(context, status: .accepted, json: nil, keepAlive: keepAlive)
                }
            }
        }
    }

    private func send(_ context: ChannelHandlerContext, status: HTTPResponseStatus, json: Data?, keepAlive: Bool) {
        var headers = HTTPHeaders()
        headers.add(name: "Content-Length", value: String(json?.count ?? 0))
        if json != nil { headers.add(name: "Content-Type", value: "application/json") }
        if status == .methodNotAllowed { headers.add(name: "Allow", value: "POST") }
        if !keepAlive { headers.add(name: "Connection", value: "close") }
        context.write(wrapOutboundOut(.head(HTTPResponseHead(version: .http1_1, status: status, headers: headers))), promise: nil)
        if let json {
            context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: json)))), promise: nil)
        }
        context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
            if !keepAlive { context.close(promise: nil) }
        }
    }

    private static func errorBody(_ message: String) -> Data {
        JSON.object([
            "jsonrpc": .string("2.0"),
            "id": .null,
            "error": .object(["code": .int(-32000), "message": .string(message)]),
        ]).encoded()
    }
}
