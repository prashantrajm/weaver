import XCTest
@testable import WeaverCore

final class HostRulesTests: XCTestCase {

    // MARK: - Matching

    func testBlockMatchesPatterns() {
        let filter = HostFilter()
        filter.replaceBlock(with: ["*.Ads.example", "tracker.test"])
        XCTAssertTrue(filter.shouldBlock("ads.example"))
        XCTAssertTrue(filter.shouldBlock("cdn.ads.example"))
        XCTAssertTrue(filter.shouldBlock("TRACKER.test"))
        XCTAssertFalse(filter.shouldBlock("example.com"))
        XCTAssertFalse(filter.shouldSkip("tracker.test"))
    }

    func testEmptyAllowListSkipsNothing() {
        XCTAssertFalse(HostFilter().shouldSkip("example.com"))
    }

    func testAllowListSkipsUnlistedHosts() {
        let filter = HostFilter()
        filter.replaceAllow(hosts: ["*.example.com"])
        XCTAssertFalse(filter.shouldSkip("example.com"))
        XCTAssertFalse(filter.shouldSkip("api.example.com"))
        XCTAssertTrue(filter.shouldSkip("example.org"))
        XCTAssertFalse(filter.needsClientProcess)
    }

    func testAllowListMatchesAppsByNameOrBundle() {
        let filter = HostFilter()
        filter.replaceAllow(hosts: [], apps: ["Safari", "com.example.tool"])
        XCTAssertTrue(filter.needsClientProcess)
        let safari = ClientProcess(pid: 1, name: "Safari", bundleIdentifier: "com.apple.Safari")
        let tool = ClientProcess(pid: 2, name: "tool", bundleIdentifier: "com.example.tool")
        let other = ClientProcess(pid: 3, name: "curl")
        XCTAssertFalse(filter.shouldSkip("example.org", app: safari))
        XCTAssertFalse(filter.shouldSkip("example.org", app: tool))
        XCTAssertTrue(filter.shouldSkip("example.org", app: other))
        XCTAssertTrue(filter.shouldSkip("example.org"))
    }

    func testAppleServicesStaySkippedInsideAllowList() {
        let filter = HostFilter(skipsAppleServices: true)
        filter.replaceAllow(hosts: ["*.apple.com"])
        XCTAssertTrue(filter.shouldSkip("itunes.apple.com"))
    }

    func testSettingsCarryBlockAndAllowLists() {
        let suite = "weaver.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let settings = SharedCaptureSettings(defaults: defaults)
        XCTAssertEqual(settings.blockPatterns, [])
        XCTAssertEqual(settings.allowPatterns, [])
        settings.blockPatterns = ["ads.example"]
        settings.allowPatterns = ["*.example.com"]

        let filter = HostFilter()
        SharedCaptureSettings(defaults: UserDefaults(suiteName: suite)!).apply(to: filter)
        XCTAssertEqual(filter.blockPatterns, ["ads.example"])
        XCTAssertEqual(filter.allowPatterns, ["*.example.com"])
    }

    func testBlockedSurvivesSharedRecord() {
        let flow = Flow(method: "CONNECT", url: URL(string: "https://ads.example/")!, scheme: "https",
                        host: "ads.example", path: "/", isTLS: true)
        flow.blocked = true
        XCTAssertTrue(SharedFlowRecord(from: flow).toFlow().blocked)
        XCTAssertFalse(SharedFlowRecord(from: Flow(method: "GET", url: URL(string: "http://a.test/")!,
                                                   scheme: "http", host: "a.test", path: "/", isTLS: false))
            .toFlow().blocked)
    }

    // MARK: - Through the proxy (needs network for the allowed requests)

    func testBlockedHTTPSIsRefusedAndRecorded() async throws {
        let filter = HostFilter()
        filter.replaceBlock(with: ["example.com"])
        let (session, recorder) = try start(filter: filter)
        do {
            _ = try await session.data(from: URL(string: "https://example.com/")!)
            XCTFail("A blocked host should not answer")
        } catch {}
        let flow = try XCTUnwrap(recorder.flows.first)
        XCTAssertTrue(flow.blocked)
        XCTAssertEqual(flow.statusCode, 403)
    }

    func testBlockedPlainHTTPGets403() async throws {
        let filter = HostFilter()
        filter.replaceBlock(with: ["example.com"])
        let (session, recorder) = try start(filter: filter)
        let (_, response) = try await session.data(from: URL(string: "http://example.com/")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 403)
        XCTAssertEqual(recorder.flows.map(\.blocked), [true])
    }

    func testAllowListRecordsOnlyListedHosts() async throws {
        let filter = HostFilter()
        filter.replaceAllow(hosts: ["example.com"])
        let (session, recorder) = try start(filter: filter)
        let (_, response) = try await session.data(from: URL(string: "http://example.org/")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(recorder.flows.map(\.host), [])
        _ = try await session.data(from: URL(string: "http://example.com/")!)
        XCTAssertEqual(recorder.flows.map(\.host), ["example.com"])
    }

    func testAllowListOfAppsWaitsForTheClient() async throws {
        let filter = HostFilter()
        filter.replaceAllow(hosts: [], apps: ["weaver-tests"])
        let (session, recorder) = try start(filter: filter, app: "weaver-tests")
        _ = try await session.data(from: URL(string: "http://example.com/")!)
        XCTAssertEqual(recorder.flows.map(\.host), ["example.com"])

        filter.replaceAllow(hosts: [], apps: ["someone-else"])
        let (other, otherRecorder) = try start(filter: filter, app: "weaver-tests")
        let (_, response) = try await other.data(from: URL(string: "http://example.com/")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(otherRecorder.flows.map(\.host), [])
    }

    // MARK: - Helpers

    private func start(filter: HostFilter, app: String? = nil) throws -> (URLSession, Recorder) {
        let recorder = Recorder()
        let port = Int.random(in: 20000...40000)
        let resolver = app.map { StubResolver(process: ClientProcess(pid: 1, name: $0)) }
        let server = ProxyServer(host: "127.0.0.1", port: port, ca: try .generate(), events: recorder,
                                 filter: filter, clientResolver: resolver)
        try server.start()
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = SystemProxySettings.applying(host: "127.0.0.1", port: port, to: [:])
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel(); server.shutdown(); _ = recorder }
        return (session, recorder)
    }

    private final class StubResolver: ClientResolver, @unchecked Sendable {
        let process: ClientProcess
        init(process: ClientProcess) { self.process = process }
        func resolve(clientPort: Int, proxyPort: Int, completion: @escaping @Sendable (ClientProcess?) -> Void) {
            let process = self.process
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { completion(process) }
        }
    }

    private final class Recorder: ProxyEventHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var started: [Flow] = []
        var flows: [Flow] { lock.withLock { started } }
        func flowDidStart(_ flow: Flow) { lock.withLock { started.append(flow) } }
        func flowDidComplete(_ flow: Flow) {}
        func proxyDidLog(_ message: String) {}
    }
}
