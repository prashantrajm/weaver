import XCTest
import NIOCore
import NIOPosix
import NIOHTTP1
@testable import WeaverCore

final class BreakpointTests: XCTestCase {

    func testRuleNeedsAStage() {
        let url = URL(string: "https://api.example.com/v1/user")!
        XCTAssertTrue(BreakpointRule(url: "api.example.com/*").matches(method: "GET", url: url))
        XCTAssertTrue(BreakpointRule(url: "api.example.com/*", pausesRequest: false, pausesResponse: true)
            .matches(method: "GET", url: url))
        XCTAssertFalse(BreakpointRule(url: "api.example.com/*", pausesRequest: false).matches(method: "GET", url: url))
        XCTAssertFalse(BreakpointRule(method: "POST", url: "api.example.com/*").matches(method: "GET", url: url))
    }

    func testFirstEnabledRuleWins() {
        let breakpoints = Breakpoints()
        let first = BreakpointRule(url: "example.com/a*")
        breakpoints.replace(with: [BreakpointRule(isEnabled: false, url: "example.com/*"), first,
                                   BreakpointRule(url: "example.com/*")])
        XCTAssertEqual(breakpoints.rule(for: "GET", url: URL(string: "https://example.com/abc")!), first)
        XCTAssertNil(breakpoints.rule(for: "GET", url: URL(string: "https://example.org/")!))
    }

    func testPauseWaitsForTheUser() async throws {
        let breakpoints = Breakpoints()
        let seen = Seen()
        breakpoints.observe { seen.set($0) }
        let hit = BreakpointHit(flowID: UUID(), stage: .request,
                                request: PausedRequest(method: "GET", url: "http://a.test/", headers: [], body: nil))
        let task = Task { await breakpoints.pause(hit) }
        try await seen.wait { $0.map(\.id) == [hit.id] }
        XCTAssertEqual(breakpoints.paused, [hit])

        var edited = hit
        edited.request.method = "PUT"
        breakpoints.resolve(hit.id, with: .resume(edited))
        let decision = await task.value
        XCTAssertEqual(decision, .resume(edited))
        XCTAssertEqual(breakpoints.paused, [])
        XCTAssertEqual(seen.value, [])
    }

    func testCancelledPauseIsDropped() async throws {
        let breakpoints = Breakpoints()
        let seen = Seen()
        breakpoints.observe { seen.set($0) }
        let hit = BreakpointHit(flowID: UUID(), stage: .request,
                                request: PausedRequest(method: "GET", url: "http://a.test/", headers: [], body: nil))
        let task = Task { await breakpoints.pause(hit) }
        try await seen.wait { !$0.isEmpty }
        task.cancel()
        let decision = await task.value
        XCTAssertEqual(decision, .drop)
        XCTAssertEqual(breakpoints.paused, [])
    }

    func testHitsSurviveJSON() throws {
        let hit = BreakpointHit(flowID: UUID(), stage: .response,
                                request: PausedRequest(method: "POST", url: "https://a.test/x",
                                                       headers: [HTTPHeader(name: "A", value: "1")], body: Data("b".utf8)),
                                response: PausedResponse(statusCode: 404, headers: [], body: nil))
        let decision = BreakpointDecision.resume(hit)
        let data = try JSONEncoder().encode(decision)
        XCTAssertEqual(try JSONDecoder().decode(BreakpointDecision.self, from: data), decision)
    }

    func testStageSurvivesSharedRecord() {
        let flow = Flow(method: "GET", url: URL(string: "https://a.test/")!, scheme: "https",
                        host: "a.test", path: "/", isTLS: true)
        flow.breakpointStage = .response
        flow.breakpointEdited = true
        let copy = SharedFlowRecord(from: flow).toFlow()
        XCTAssertEqual(copy.breakpointStage, .response)
        XCTAssertTrue(copy.breakpointEdited)
    }

    // MARK: - Through the proxy

    func testRequestAndResponseAreEdited() async throws {
        let origin = try await EchoOrigin.start()
        addTeardownBlock { try? await origin.close() }
        let filter = HostFilter()
        filter.breakpoints.replace(with: [BreakpointRule(url: "127.0.0.1:\(origin.port)/*",
                                                         pausesRequest: true, pausesResponse: true)])
        let stages = Seen()
        filter.breakpoints.observe { hits in
            stages.add(hits.map(\.stage))
            guard var hit = hits.first else { return }
            DispatchQueue.global().async {
                switch hit.stage {
                case .request:
                    hit.request.method = "PUT"
                    hit.request.url = "http://127.0.0.1:\(origin.port)/edited?x=1"
                    hit.request.body = Data("changed".utf8)
                case .response:
                    hit.response?.statusCode = 201
                    hit.response?.headers.append(HTTPHeader(name: "X-Edited", value: "yes"))
                    let body = hit.response?.body ?? Data()
                    hit.response?.body = Data(String(decoding: body, as: UTF8.self).uppercased().utf8)
                }
                filter.breakpoints.resolve(hit.id, with: .resume(hit))
            }
        }
        let (proxyPort, recorder) = try startProxy(filter: filter)

        let response = try await send(.POST, "http://127.0.0.1:\(origin.port)/original", body: "hello", via: proxyPort)
        let data = response.body
        XCTAssertEqual(response.head.status.code, 201)
        XCTAssertEqual(response.head.headers.first(name: "X-Edited"), "yes")
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "PUT /EDITED?X=1\nCHANGED")

        let flow = try await recorder.firstCompleted()
        XCTAssertTrue(flow.breakpointEdited)
        XCTAssertNil(flow.breakpointStage)
        XCTAssertEqual(flow.method, "PUT")
        XCTAssertEqual(flow.path, "/edited?x=1")
        XCTAssertEqual(flow.requestBody, Data("changed".utf8))
        XCTAssertEqual(flow.statusCode, 201)
        XCTAssertEqual(flow.responseBody, data)
        XCTAssertEqual(stages.history.filter { !$0.isEmpty }, [[.request], [.response]])
    }

    func testDroppedRequestNeverLeaves() async throws {
        let origin = try await EchoOrigin.start()
        addTeardownBlock { try? await origin.close() }
        let filter = HostFilter()
        filter.breakpoints.replace(with: [BreakpointRule(url: "127.0.0.1:\(origin.port)/*")])
        filter.breakpoints.observe { hits in
            guard let hit = hits.first else { return }
            DispatchQueue.global().async { filter.breakpoints.resolve(hit.id, with: .drop) }
        }
        let (proxyPort, recorder) = try startProxy(filter: filter)
        let response = try await send(.GET, "http://127.0.0.1:\(origin.port)/a", via: proxyPort)
        XCTAssertEqual(response.head.status, .badGateway)
        let flow = try await recorder.firstCompleted()
        XCTAssertEqual(flow.error, "Dropped at a breakpoint.")
        XCTAssertEqual(origin.requests.value, 0)
    }

    func testOversizedBodiesAreNotHeld() async throws {
        let origin = try await EchoOrigin.start()
        addTeardownBlock { try? await origin.close() }
        let filter = HostFilter()
        filter.breakpoints.bodyCap = 4
        filter.breakpoints.replace(with: [BreakpointRule(url: "127.0.0.1:\(origin.port)/*",
                                                         pausesRequest: true, pausesResponse: true)])
        let (proxyPort, recorder) = try startProxy(filter: filter)
        let response = try await send(.POST, "http://127.0.0.1:\(origin.port)/a", body: "longer than four",
                                      via: proxyPort)
        XCTAssertEqual(response.head.status, .badGateway)
        let flow = try await recorder.firstCompleted()
        XCTAssertFalse(flow.breakpointEdited)
        XCTAssertTrue(flow.error?.contains("too large to hold at a breakpoint") == true, flow.error ?? "")
        XCTAssertEqual(origin.requests.value, 1, "the request went on without stopping")
    }

    // MARK: - Helpers

    private func startProxy(filter: HostFilter) throws -> (Int, Recorder) {
        let recorder = Recorder()
        let port = Int.random(in: 20000...40000)
        let server = ProxyServer(host: "127.0.0.1", port: port, ca: try .generate(), events: recorder, filter: filter)
        try server.start()
        addTeardownBlock { server.shutdown(); _ = recorder }
        return (port, recorder)
    }

    /// One plain proxy request, sent by hand: system clients skip the proxy
    /// for loopback addresses.
    private func send(_ method: HTTPMethod, _ url: String, body: String? = nil,
                      via proxyPort: Int) async throws -> (head: HTTPResponseHead, body: Data) {
        let collector = ResponseCollector()
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelInitializer { channel in
                channel.pipeline.addHTTPClientHandlers().flatMap { channel.pipeline.addHandler(collector) }
            }
            .connect(host: "127.0.0.1", port: proxyPort).get()
        var headers: HTTPHeaders = ["Host": URL(string: url)!.host!]
        if let body { headers.add(name: "Content-Length", value: "\(body.utf8.count)") }
        channel.write(HTTPClientRequestPart.head(HTTPRequestHead(version: .http1_1, method: method, uri: url,
                                                                 headers: headers)), promise: nil)
        if let body { channel.write(HTTPClientRequestPart.body(.byteBuffer(ByteBuffer(string: body))), promise: nil) }
        try await channel.writeAndFlush(HTTPClientRequestPart.end(nil))
        let response = try await collector.done.futureResult.get()
        try? await channel.close()
        return response
    }

    private final class ResponseCollector: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = HTTPClientResponsePart
        let done = MultiThreadedEventLoopGroup.singleton.next().makePromise(of: (head: HTTPResponseHead, body: Data).self)
        private var head: HTTPResponseHead?
        private var body = Data()

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let head): self.head = head
            case .body(let chunk): body.append(contentsOf: chunk.readableBytesView)
            case .end: if let head { done.succeed((head, body)) }
            }
        }

        func channelInactive(context: ChannelHandlerContext) {
            done.fail(ChannelError.eof)
        }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var hits: [BreakpointHit] = []
        private var stages: [[BreakpointStage]] = []
        var value: [BreakpointHit] { lock.withLock { hits } }
        var history: [[BreakpointStage]] { lock.withLock { stages } }
        func set(_ hits: [BreakpointHit]) { lock.withLock { self.hits = hits } }
        func add(_ stages: [BreakpointStage]) { lock.withLock { self.stages.append(stages) } }

        func wait(until done: ([BreakpointHit]) -> Bool) async throws {
            for _ in 0..<100 {
                if done(value) { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CancellationError()
        }
    }

    private final class Recorder: ProxyEventHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var completed: [Flow] = []
        func flowDidStart(_ flow: Flow) {}
        func flowDidComplete(_ flow: Flow) { lock.withLock { completed.append(flow) } }
        func proxyDidLog(_ message: String) {}

        func firstCompleted() async throws -> Flow {
            for _ in 0..<100 {
                if let flow = lock.withLock({ completed.first }) { return flow }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CancellationError()
        }
    }
}

/// Answers every request with its method, path and body.
private final class EchoOrigin: @unchecked Sendable {
    final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }

    let channel: Channel
    let requests: Count
    var port: Int { channel.localAddress!.port! }

    private init(channel: Channel, requests: Count) {
        self.channel = channel
        self.requests = requests
    }

    static func start() async throws -> EchoOrigin {
        let requests = Count()
        let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMapThrowing {
                    try channel.pipeline.syncOperations.addHandler(Handler(requests: requests))
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        return EchoOrigin(channel: channel, requests: requests)
    }

    func close() async throws { try await channel.close() }

    private final class Handler: ChannelInboundHandler {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart
        let requests: Count
        var head: HTTPRequestHead?
        var body = ByteBuffer()
        init(requests: Count) { self.requests = requests }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let head): self.head = head; body.clear()
            case .body(var chunk): body.writeBuffer(&chunk)
            case .end:
                requests.add()
                let text = "\(head?.method.rawValue ?? "") \(head?.uri ?? "")\n\(String(buffer: body))"
                let reply = ByteBuffer(string: text)
                let head = HTTPResponseHead(version: .http1_1, status: .ok,
                                            headers: ["Content-Length": "\(reply.readableBytes)", "Content-Type": "text/plain"])
                context.write(wrapOutboundOut(.head(head)), promise: nil)
                context.write(wrapOutboundOut(.body(.byteBuffer(reply))), promise: nil)
                context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
            }
        }
    }
}

final class SharedBreakpointsTests: XCTestCase {

    func testSettingsCarryRules() {
        let suite = "weaver.tests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let settings = SharedCaptureSettings(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(settings.breakpointRules, [])
        let rule = BreakpointRule(method: "POST", url: "example.com/*", pausesResponse: true)
        settings.breakpointRules = [rule]
        let filter = HostFilter()
        SharedCaptureSettings(defaults: UserDefaults(suiteName: suite)!).apply(to: filter)
        XCTAssertEqual(filter.breakpoints.rules, [rule])
    }

    func testPausesAndAnswersCrossTheFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("weaver-bp-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let tunnel = SharedBreakpoints(directory: directory)
        let app = SharedBreakpoints(directory: directory)
        let breakpoints = Breakpoints()
        let queue = DispatchQueue(label: "test.breakpoints")
        let seen = Seen()
        let observation = tunnel.serve(breakpoints, queue: queue) { seen.record($0) }
        XCTAssertNotNil(observation)

        let hit = BreakpointHit(flowID: UUID(), stage: .request,
                                request: PausedRequest(method: "GET", url: "http://a.test/", headers: [], body: nil))
        let task = Task { await breakpoints.pause(hit) }
        for _ in 0..<100 where app.paused().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(app.paused(), [hit])
        XCTAssertEqual(seen.last, [hit])

        var edited = hit
        edited.request.url = "http://b.test/"
        try app.decide(hit.id, .resume(edited))
        let decision = await task.value
        XCTAssertEqual(decision, .resume(edited))
        for _ in 0..<100 where !app.paused().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(app.paused(), [])
        queue.sync {}
        XCTAssertEqual(seen.last, [])
        withExtendedLifetime(observation) {}
    }

    func testAlertNamesThePause() {
        var hit = BreakpointHit(flowID: UUID(), stage: .request,
                                request: PausedRequest(method: "POST", url: "https://api.test/v1/items?page=2",
                                                       headers: [], body: nil))
        XCTAssertEqual(PauseAlert.title(for: hit), "Request paused")
        XCTAssertEqual(PauseAlert.body(for: hit), "POST api.test/v1/items")
        XCTAssertEqual(PauseAlert.pauseID(in: PauseAlert.userInfo(for: hit)), hit.id)

        hit.stage = .response
        hit.response = PausedResponse(statusCode: 404, headers: [], body: nil)
        XCTAssertEqual(PauseAlert.title(for: hit), "Response paused")
        XCTAssertEqual(PauseAlert.body(for: hit), "404 · POST api.test/v1/items")
        XCTAssertNil(PauseAlert.pauseID(in: [:]))
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var hits: [BreakpointHit]?
    var last: [BreakpointHit]? { lock.withLock { hits } }
    func record(_ hits: [BreakpointHit]) { lock.withLock { self.hits = hits } }
}
