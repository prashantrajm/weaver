import XCTest
import NIOHTTP1
import WeaverCore
@testable import WeaverMCP

@MainActor
private final class FakeCapture: MCPCaptureSource {
    var mcpFlows: [Flow] = []
    var mcpHidesCredentials = true
    var mcpAllowsSending = false
    var sent: [ValidatedRequest] = []
    func mcpSend(_ request: ValidatedRequest) -> Flow {
        sent.append(request)
        let flow = request.makeFlow()
        flow.statusCode = 201
        flow.responseBody = Data("created".utf8)
        flow.completedAt = Date()
        mcpFlows.append(flow)
        return flow
    }
    var isHeadless = false
    var thisMac = "off"
    var windowShown = false
    var quitRequested = false
    func mcpShowWindow() { windowShown = true; isHeadless = false }
    func mcpQuit() -> Bool { quitRequested = isHeadless; return isHeadless }
    func mcpSetCaptureThisMac(_ on: Bool) { thisMac = on ? "on" : "off" }
    var mcpStatus: MCPCaptureStatus {
        MCPCaptureStatus(isCapturing: true, isRecording: true, proxyAddress: "127.0.0.1:9090",
                         capturesThisMac: true, thisMacState: thisMac, openSession: nil, isHeadless: isHeadless)
    }
}

@MainActor
final class MCPServerTests: XCTestCase {
    private var capture: FakeCapture!
    private var core: MCPServerCore!

    override func setUp() async throws {
        capture = FakeCapture()
        capture.mcpFlows = [
            flow("GET", "https://api.example.com/users", status: 200, body: #"{"users":[]}"#),
            flow("POST", "https://api.example.com/login", status: 401, body: #"{"error":"bad password"}"#,
                 requestHeaders: [HTTPHeader(name: "Authorization", value: "Bearer s3cret")]),
            flow("GET", "https://cdn.other.net/app.js", status: 500, body: "oops"),
        ]
        core = MCPServerCore(name: "weaver", version: "test", instructions: "", tools: WeaverTools.all(source: capture))
    }

    private func flow(_ method: String, _ url: String, status: Int, body: String,
                      requestHeaders: [HTTPHeader] = []) -> Flow {
        let url = URL(string: url)!
        let flow = Flow(method: method, url: url, scheme: "https", host: url.host!, path: url.path,
                        requestHeaders: requestHeaders, isTLS: true)
        flow.statusCode = status
        flow.responseHeaders = [HTTPHeader(name: "Content-Type", value: "application/json")]
        flow.responseBody = Data(body.utf8)
        flow.completedAt = flow.startedAt.addingTimeInterval(0.12)
        return flow
    }

    private func call(_ method: String, _ params: JSON = .object([:]), id: JSON = .int(1)) async -> JSON? {
        await core.handle(.object(["jsonrpc": .string("2.0"), "id": id, "method": .string(method), "params": params]))
    }

    private func tool(_ name: String, _ arguments: [String: JSON] = [:]) async -> (result: JSON, structured: JSON?) {
        let reply = await call("tools/call", .object(["name": .string(name), "arguments": .object(arguments)]))
        let result = reply?["result"] ?? .null
        return (result, result["structuredContent"])
    }

    // MARK: - Protocol

    func testInitializeNegotiatesVersion() async {
        let known = await call("initialize", .object(["protocolVersion": .string("2025-06-18")]))
        XCTAssertEqual(known?["result"]?["protocolVersion"], .string("2025-06-18"))
        XCTAssertNotNil(known?["result"]?["capabilities"]?["tools"])

        let future = await call("initialize", .object(["protocolVersion": .string("2099-01-01")]))
        XCTAssertEqual(future?["result"]?["protocolVersion"], .string(MCPServerCore.supportedVersions[0]))
    }

    func testNotificationsGetNoReply() async {
        let reply = await core.handle(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]))
        XCTAssertNil(reply)
    }

    func testUnknownMethodAndParseError() async {
        let unknown = await call("bogus/method")
        XCTAssertEqual(unknown?["error"]?["code"], .int(-32601))
        let garbage = await core.handle(Data("{not json".utf8))
        XCTAssertEqual(try JSON.decode(garbage!)["error"]?["code"], .int(-32700))
    }

    func testToolsListIsStableAndAnnotated() async {
        let reply = await call("tools/list")
        let tools = reply?["result"]?["tools"]?.array ?? []
        XCTAssertEqual(tools.compactMap { $0["name"]?.string },
                       ["get_capture_status", "list_requests", "get_request", "get_websocket_messages", "copy_request_as",
                        "resend_request", "open_weaver", "quit_weaver", "capture_this_mac"])
        XCTAssertEqual(tools.filter { $0["annotations"]?["readOnlyHint"] == .bool(false) }.compactMap { $0["name"]?.string },
                       ["resend_request", "open_weaver", "quit_weaver", "capture_this_mac"])
        XCTAssertEqual(tools.filter { $0["annotations"]?["destructiveHint"] == .bool(true) }.compactMap { $0["name"]?.string },
                       ["resend_request", "quit_weaver", "capture_this_mac"])
    }

    func testStandbyAnswersTheHandshakeWithoutTraffic() async {
        let standby = core.standby()
        XCTAssertEqual(standby["supportedVersions"]?.array?.compactMap(\.string), MCPServerCore.supportedVersions)
        let live = await call("tools/list")
        XCTAssertEqual(standby["replies"]?["tools/list"], live?["result"])
        XCTAssertEqual(standby["replies"]?["initialize"]?["serverInfo"]?["name"], .string("weaver"))
        XCTAssertNil(standby["replies"]?["tools/call"])
    }

    func testStringIDsEchoBack() async {
        let reply = await call("ping", id: .string("abc"))
        XCTAssertEqual(reply?["id"], .string("abc"))
    }

    // MARK: - Tools

    func testListRequestsNewestFirstWithFilters() async {
        let all = await tool("list_requests")
        XCTAssertEqual(all.structured?["total"], .int(3))
        XCTAssertEqual(all.structured?["requests"]?.array?.first?["url"], .string("https://cdn.other.net/app.js"))

        let errors = await tool("list_requests", ["status": .string("4xx, 500")])
        XCTAssertEqual(errors.structured?["total"], .int(2))

        let host = await tool("list_requests", ["host": .string("api.example"), "method": .string("post")])
        XCTAssertEqual(host.structured?["requests"]?.array?.map { $0["url"] }, [.string("https://api.example.com/login")])

        let body = await tool("list_requests", ["search": .string("bad password"), "search_in": .string("body")])
        XCTAssertEqual(body.structured?["total"], .int(1))
    }

    func testBadArgumentsAreToolErrors() async {
        let status = await tool("list_requests", ["status": .string("teapot")])
        XCTAssertEqual(status.result["isError"], .bool(true))
        let missing = await tool("get_request", ["id": .string(UUID().uuidString)])
        XCTAssertEqual(missing.result["isError"], .bool(true))
    }

    func testGetRequestHidesCredentials() async {
        let login = capture.mcpFlows[1]
        let detail = await tool("get_request", ["id": .string(login.id.uuidString)])
        let headers = detail.structured?["request"]?["headers"]?.array ?? []
        XCTAssertEqual(headers.first?["value"], .string("[hidden]"))
        XCTAssertEqual(detail.structured?["response"]?["body"]?["text"], .string(#"{"error":"bad password"}"#))

        let curl = await tool("copy_request_as", ["id": .string(login.id.uuidString)])
        let text = curl.result["content"]?.array?.first?["text"]?.string ?? ""
        XCTAssertTrue(text.contains("curl"))
        XCTAssertFalse(text.contains("s3cret"))

        capture.mcpHidesCredentials = false
        let shown = await tool("get_request", ["id": .string(login.id.uuidString)])
        XCTAssertEqual(shown.structured?["request"]?["headers"]?.array?.first?["value"], .string("Bearer s3cret"))
    }

    func testBodiesAreCut() async {
        let detail = await tool("get_request", ["id": .string(capture.mcpFlows[0].id.uuidString), "max_body_chars": .int(5)])
        XCTAssertEqual(detail.structured?["response"]?["body"]?["text"], .string(#"{"use"#))
        XCTAssertEqual(detail.structured?["response"]?["body"]?["truncated"], .bool(true))
    }

    // MARK: - Resend

    func testResendIsOffByDefault() async {
        let reply = await tool("resend_request", ["id": .string(capture.mcpFlows[0].id.uuidString)])
        XCTAssertEqual(reply.result["isError"], .bool(true))
        XCTAssertTrue(capture.sent.isEmpty)
    }

    func testResendAppliesChangesAndKeepsHiddenCredentials() async {
        capture.mcpAllowsSending = true
        let login = capture.mcpFlows[1]
        let reply = await tool("resend_request", [
            "id": .string(login.id.uuidString),
            "url": .string("https://api.example.com/login?retry=1"),
            "set_headers": .object(["Authorization": .string("[hidden]"), "X-Debug": .string("1")]),
            "body": .string(#"{"password":"other"}"#),
        ])
        XCTAssertEqual(reply.result["isError"], .bool(false))
        XCTAssertEqual(reply.structured?["originalId"], .string(login.id.uuidString))
        XCTAssertEqual(reply.structured?["status"], .int(201))

        let request = capture.sent.first
        XCTAssertEqual(request?.url.absoluteString, "https://api.example.com/login?retry=1")
        XCTAssertEqual(request?.headers.first { $0.name == "Authorization" }?.value, "Bearer s3cret")
        XCTAssertEqual(request?.headers.first { $0.name == "X-Debug" }?.value, "1")
        XCTAssertEqual(request?.body, Data(#"{"password":"other"}"#.utf8))
        XCTAssertEqual(request?.sourceFlowID, login.id)
    }

    func testResendStaysOnTheSameOrigin() async {
        capture.mcpAllowsSending = true
        let id = JSON.string(capture.mcpFlows[0].id.uuidString)
        for url in ["https://evil.example/users", "http://api.example.com/users", "https://api.example.com:8443/users"] {
            let reply = await tool("resend_request", ["id": id, "url": .string(url)])
            XCTAssertEqual(reply.result["isError"], .bool(true), url)
        }
        let samePort = await tool("resend_request", ["id": id, "url": .string("https://api.example.com:443/other")])
        XCTAssertEqual(samePort.result["isError"], .bool(false))
        XCTAssertEqual(capture.sent.count, 1)
    }

    // MARK: - HTTP

    // MARK: - Headless

    func testHeadlessToolsAndStatus() async {
        let status = await tool("get_capture_status")
        XCTAssertEqual(status.structured?["headless"], .bool(false))
        XCTAssertEqual(status.structured?["capturesThisMac"], .bool(false))

        let refused = await tool("quit_weaver")
        XCTAssertEqual(refused.result["isError"], .bool(true))
        XCTAssertFalse(capture.quitRequested)

        capture.isHeadless = true
        let quit = await tool("quit_weaver")
        XCTAssertEqual(quit.result["isError"], .bool(false))
        XCTAssertTrue(capture.quitRequested)

        _ = await tool("open_weaver")
        XCTAssertTrue(capture.windowShown)
        XCTAssertFalse(capture.isHeadless)
    }

    func testCaptureThisMacNeedsActionsAllowed() async {
        let off = await tool("capture_this_mac", ["on": .bool(true)])
        XCTAssertEqual(off.result["isError"], .bool(true))
        XCTAssertEqual(capture.thisMac, "off")

        capture.mcpAllowsSending = true
        let on = await tool("capture_this_mac", ["on": .bool(true)])
        XCTAssertEqual(on.structured?["thisMac"], .string("on"))
        let bad = await tool("capture_this_mac")
        XCTAssertEqual(bad.result["isError"], .bool(true))
    }

    func testHeadlessLaunchArguments() {
        XCTAssertNil(HeadlessLaunch(arguments: ["/Applications/Weaver.app/Contents/MacOS/Weaver"]))
        XCTAssertEqual(HeadlessLaunch(arguments: ["Weaver", "--headless"]), HeadlessLaunch())
        XCTAssertEqual(HeadlessLaunch(arguments: ["Weaver", "--headless", "--owner-pid", "4242"]), HeadlessLaunch(ownerPID: 4242))
        XCTAssertEqual(HeadlessLaunch(arguments: ["Weaver", "--headless", "--owner-pid"]), HeadlessLaunch())
        XCTAssertEqual(HeadlessLaunch(arguments: ["Weaver", "--headless", "--owner-pid", "-1"]), HeadlessLaunch())
        XCTAssertEqual(HeadlessLaunch(ownerPID: 7).arguments, ["--headless", "--owner-pid", "7"])
    }

    func testClientWatchEndsAfterTheLastClientExits() async throws {
        let first = try Process.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["0.2"])
        let second = try Process.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["0.6"])
        var ended: Date?
        let watch = ClientWatch(grace: .milliseconds(100)) { ended = Date() }
        watch.watch(first.processIdentifier)
        watch.watch(second.processIdentifier)
        XCTAssertEqual(watch.clientCount, 2)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(ended, "one client is still running")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNotNil(ended)
        XCTAssertEqual(watch.clientCount, 0)
    }

    func testClientWatchIgnoresAProcessThatAlreadyExited() async throws {
        let gone = try Process.run(URL(fileURLWithPath: "/usr/bin/true"), arguments: [])
        gone.waitUntilExit()
        var ended = false
        let watch = ClientWatch(grace: .milliseconds(50)) { ended = true }
        watch.watch(gone.processIdentifier)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(ended)
    }

    func testRequestPolicy() {
        let policy = RequestPolicy(port: 9190, token: "abc")
        func head(_ headers: [(String, String)], method: HTTPMethod = .POST, uri: String = "/mcp") -> HTTPRequestHead {
            HTTPRequestHead(version: .http1_1, method: method, uri: uri, headers: HTTPHeaders(headers))
        }
        let good = [("Host", "127.0.0.1:9190"), ("Authorization", "Bearer abc")]
        XCTAssertEqual(policy.check(head(good)), .allow)
        XCTAssertEqual(policy.check(head([("Host", "localhost:9190"), ("Authorization", "bearer abc")])), .allow)
        XCTAssertEqual(policy.check(head(good, uri: "/other")), .reject(.notFound, "Not found"))
        XCTAssertEqual(policy.check(head([("Host", "evil.example:9190"), ("Authorization", "Bearer abc")])),
                       .reject(.forbidden, "Forbidden host"))
        XCTAssertEqual(policy.check(head(good + [("Origin", "https://evil.example")])),
                       .reject(.forbidden, "Browser requests are not allowed"))
        if case .reject(let status, _) = policy.check(head([("Host", "127.0.0.1:9190"), ("Authorization", "Bearer abd")])) {
            XCTAssertEqual(status, .unauthorized)
        } else { XCTFail("wrong token accepted") }
        if case .reject(let status, _) = policy.check(head(good, method: .GET)) {
            XCTAssertEqual(status, .methodNotAllowed)
        } else { XCTFail("GET accepted") }
        if case .reject(let status, _) = policy.check(head(good + [("MCP-Protocol-Version", "2099-01-01")])) {
            XCTAssertEqual(status, .badRequest)
        } else { XCTFail("unknown version accepted") }
    }

    func testHTTPRoundTrip() async throws {
        let port = 39190 + Int.random(in: 0..<500)
        let core = self.core!
        let clients = PIDLog()
        let server = MCPHTTPServer(port: port, token: "t0ken", observeClient: { clients.add($0) }) { await core.handle($0) }
        try server.start()
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
        request.httpMethod = "POST"
        request.setValue("Bearer t0ken", forHTTPHeaderField: "Authorization")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("4242", forHTTPHeaderField: "Weaver-Client-PID")
        request.httpBody = Data(#"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"#.utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(try JSON.decode(data)["id"], .int(7))
        XCTAssertEqual(clients.pids, [4242])

        request.httpBody = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)
        let (_, accepted) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((accepted as? HTTPURLResponse)?.statusCode, 202)

        request.setValue("Bearer nope", forHTTPHeaderField: "Authorization")
        let (_, denied) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((denied as? HTTPURLResponse)?.statusCode, 401)
    }

    // MARK: - Setup

    func testClientSnippets() {
        let endpoint = MCPEndpoint(port: 9190, token: "tok")
        XCTAssertEqual(MCPClientSetup.claudeCode.snippet(endpoint: endpoint, helperPath: "/Applications/Weaver.app/Contents/MacOS/weaver-mcp"),
                       "claude mcp add --scope user weaver -- /Applications/Weaver.app/Contents/MacOS/weaver-mcp")
        XCTAssertEqual(MCPClientSetup.claudeCode.snippet(endpoint: endpoint, helperPath: nil),
                       #"claude mcp add --scope user --transport http weaver http://127.0.0.1:9190/mcp --header "Authorization: Bearer tok""#)
        XCTAssertEqual(MCPClientSetup.codex.snippet(endpoint: endpoint, helperPath: "/A/weaver-mcp", headless: true),
                       "codex mcp add weaver -- /A/weaver-mcp --headless")
        XCTAssertTrue(MCPClientSetup.claudeDesktop.snippet(endpoint: endpoint, helperPath: "/A/weaver-mcp", headless: true)!
            .contains(#""args" : ["#))
        XCTAssertTrue(MCPClientSetup.claudeCode.canStartWeaver(helperPath: "/A/weaver-mcp"))
        XCTAssertFalse(MCPClientSetup.claudeCode.canStartWeaver(helperPath: nil))
        XCTAssertFalse(MCPClientSetup.cursor.canStartWeaver(helperPath: "/A/weaver-mcp"))
        XCTAssertNil(MCPClientSetup.claudeDesktop.snippet(endpoint: endpoint, helperPath: nil))
        XCTAssertTrue(MCPClientSetup.cursor.snippet(endpoint: endpoint, helperPath: nil)!.contains(#""url" : "http://127.0.0.1:9190/mcp""#))
    }

    func testEndpointFileIsPrivate() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let endpoint = MCPEndpoint(port: 9191, token: MCPHTTPServer.makeToken())
        try endpoint.save(to: directory)
        XCTAssertEqual(MCPEndpoint.load(from: directory), endpoint)
        let attributes = try FileManager.default.attributesOfItem(atPath: MCPEndpoint.fileURL(in: directory).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(endpoint.token.count, 64)
    }
}

private final class PIDLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [pid_t] = []
    func add(_ pid: pid_t) { lock.withLock { stored.append(pid) } }
    var pids: [pid_t] { lock.withLock { stored } }
}
