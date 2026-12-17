import XCTest
import NIOCore
import NIOSSL
import AsyncHTTPClient
@testable import WeaverCore
import InspectorKit

final class MapLocalTests: XCTestCase {

    // MARK: - Matching

    func testPatternMatching() {
        func matches(_ pattern: String, _ url: String, method: String = "GET", ruleMethod: String? = nil) -> Bool {
            MapLocalRule(method: ruleMethod, url: pattern, file: "x")
                .matches(method: method, url: URL(string: url)!)
        }
        XCTAssertTrue(matches("https://api.example.com/v1/user", "https://api.example.com/v1/user"))
        XCTAssertTrue(matches("https://api.example.com/v1/user", "https://API.example.com/v1/user?id=3"))
        XCTAssertFalse(matches("https://api.example.com/v1/user", "http://api.example.com/v1/user"))
        XCTAssertFalse(matches("https://api.example.com/v1/user", "https://api.example.com/v1/users"))
        XCTAssertTrue(matches("api.example.com/v1/user", "http://api.example.com/v1/user"))
        XCTAssertTrue(matches("api.example.com/v1/*", "https://api.example.com/v1/a/b"))
        XCTAssertFalse(matches("api.example.com/v1/*", "https://api.example.com/v2/a"))
        XCTAssertTrue(matches("*.example.com/*.json", "https://cdn.example.com/x/data.json"))
        XCTAssertTrue(matches("example.com", "https://example.com/"))
        XCTAssertFalse(matches("example.com", "https://example.com/page"))
        XCTAssertTrue(matches("example.com/search?q=*", "https://example.com/search?q=cats"))
        XCTAssertFalse(matches("example.com/search?q=dogs", "https://example.com/search?q=cats"))
        XCTAssertTrue(matches("example.com/*", "https://example.com/a", method: "post", ruleMethod: "POST"))
        XCTAssertFalse(matches("example.com/*", "https://example.com/a", method: "GET", ruleMethod: "POST"))
        XCTAssertFalse(matches("  ", "https://example.com/"))
    }

    func testFirstEnabledRuleWins() {
        let mapLocal = MapLocal()
        mapLocal.replace(with: [
            MapLocalRule(isEnabled: false, url: "example.com/*", file: "off"),
            MapLocalRule(url: "example.com/a*", file: "first"),
            MapLocalRule(url: "example.com/*", file: "second"),
        ])
        XCTAssertEqual(mapLocal.rule(for: "GET", url: URL(string: "https://example.com/abc")!)?.file, "first")
        XCTAssertEqual(mapLocal.rule(for: "GET", url: URL(string: "https://example.com/b")!)?.file, "second")
        XCTAssertNil(mapLocal.rule(for: "GET", url: URL(string: "https://example.org/")!))
    }

    func testFilesByNameLiveInTheDirectory() {
        let mapLocal = MapLocal(directory: URL(fileURLWithPath: "/tmp/maps"))
        XCTAssertEqual(mapLocal.fileURL(for: MapLocalRule(url: "a", file: "user.json")).path, "/tmp/maps/user.json")
        XCTAssertEqual(mapLocal.fileURL(for: MapLocalRule(url: "a", file: "/var/x.json")).path, "/var/x.json")
    }

    func testContentTypes() {
        XCTAssertEqual(MapLocal.contentType(forExtension: "json"), "application/json; charset=utf-8")
        XCTAssertEqual(MapLocal.contentType(forExtension: "png"), "image/png")
        XCTAssertEqual(MapLocal.contentType(forExtension: ""), "application/octet-stream")
        XCTAssertEqual(MapLocal.fileExtension(forContentType: "application/json; charset=utf-8"), "json")
        XCTAssertEqual(MapLocal.fileExtension(forContentType: "application/problem+json"), "json")
        XCTAssertEqual(MapLocal.fileExtension(forContentType: nil), "bin")
    }

    func testSettingsCarryRules() {
        let suite = "weaver.tests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let settings = SharedCaptureSettings(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(settings.mapLocalRules, [])
        let rule = MapLocalRule(method: "GET", url: "example.com/*", file: "a.json", statusCode: 201)
        settings.mapLocalRules = [rule]

        let filter = HostFilter()
        SharedCaptureSettings(defaults: UserDefaults(suiteName: suite)!).apply(to: filter)
        XCTAssertEqual(filter.mapLocal.rules, [rule])
    }

    func testMappedFileSurvivesSharedRecord() {
        let flow = Flow(method: "GET", url: URL(string: "https://a.test/")!, scheme: "https",
                        host: "a.test", path: "/", isTLS: true)
        flow.mapLocalFile = "a.json"
        XCTAssertEqual(SharedFlowRecord(from: flow).toFlow().mapLocalFile, "a.json")
    }

    // MARK: - Through the proxy (no network: mapped requests never leave)

    func testPlainHTTPIsAnsweredFromTheFile() async throws {
        let file = try writeFile("{\"name\":\"local\"}", ext: "json")
        let filter = HostFilter()
        filter.mapLocal.replace(with: [MapLocalRule(url: "weaver-map.invalid/user*", file: file.path, statusCode: 201)])
        let (session, recorder) = try startSession(filter: filter)

        var request = URLRequest(url: URL(string: "http://weaver-map.invalid/user?id=1")!)
        request.httpMethod = "POST"
        request.httpBody = Data("hello".utf8)
        let (data, response) = try await session.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 201)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "{\"name\":\"local\"}")

        let flow = try await recorder.firstCompleted()
        XCTAssertEqual(flow.mapLocalFile, file.path)
        XCTAssertEqual(flow.statusCode, 201)
        XCTAssertEqual(flow.requestBody, Data("hello".utf8))
        XCTAssertEqual(flow.responseBody, data)
        XCTAssertNil(flow.error)
    }

    func testEditsShowOnTheNextRequest() async throws {
        let file = try writeFile("one", ext: "txt")
        let filter = HostFilter()
        filter.mapLocal.replace(with: [MapLocalRule(url: "weaver-map.invalid/*", file: file.path)])
        let (session, _) = try startSession(filter: filter)
        let url = URL(string: "http://weaver-map.invalid/a")!
        let first = try await session.data(from: url).0
        try Data("two".utf8).write(to: file)
        let second = try await session.data(from: url).0
        XCTAssertEqual(String(decoding: first, as: UTF8.self), "one")
        XCTAssertEqual(String(decoding: second, as: UTF8.self), "two")
    }

    func testMissingFileIsReported() async throws {
        let filter = HostFilter()
        filter.mapLocal.replace(with: [MapLocalRule(url: "weaver-map.invalid/*", file: "/nonexistent/weaver.json")])
        let (session, recorder) = try startSession(filter: filter)
        let (_, response) = try await session.data(from: URL(string: "http://weaver-map.invalid/a")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 502)
        let flow = try await recorder.firstCompleted()
        XCTAssertEqual(flow.mapLocalFile, "/nonexistent/weaver.json")
        XCTAssertTrue(flow.error?.contains("Map Local couldn't read /nonexistent/weaver.json") == true)
    }

    func testDecryptedHTTPSIsAnsweredFromTheFile() async throws {
        let body = String(repeating: "0123456789", count: 20_000)   // several chunks
        let file = try writeFile(body, ext: "txt")
        let filter = HostFilter()
        filter.mapLocal.replace(with: [MapLocalRule(url: "https://weaver-map.invalid/big", file: file.path)])
        let ca = try CertificateAuthority.generate()
        let recorder = Recorder()
        let port = Int.random(in: 20000...40000)
        let server = ProxyServer(host: "127.0.0.1", port: port, ca: ca, events: recorder, filter: filter)
        try server.start()
        addTeardownBlock { server.shutdown() }

        var tls = TLSConfiguration.makeClientConfiguration()
        tls.trustRoots = .certificates([try NIOSSLCertificate(bytes: Array(try ca.certificatePEM().utf8), format: .pem)])
        var config = HTTPClient.Configuration(tlsConfiguration: tls)
        config.proxy = .server(host: "127.0.0.1", port: port)
        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        addTeardownBlock { try? client.syncShutdown() }

        let response = try await client.execute(HTTPClientRequest(url: "https://weaver-map.invalid/big"),
                                                timeout: .seconds(10))
        XCTAssertEqual(response.status, .ok)
        let received = try await response.body.collect(upTo: 1 << 20)
        XCTAssertEqual(String(buffer: received), body)
        let flow = try await recorder.firstCompleted()
        XCTAssertTrue(flow.isTLS)
        XCTAssertEqual(flow.mapLocalFile, file.path)
        XCTAssertEqual(flow.responseBody?.count, body.utf8.count)
    }

    // MARK: - Helpers

    private func writeFile(_ contents: String, ext: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("weaver-map-\(UUID().uuidString).\(ext)")
        try Data(contents.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func startSession(filter: HostFilter) throws -> (URLSession, Recorder) {
        let recorder = Recorder()
        let port = Int.random(in: 20000...40000)
        let server = ProxyServer(host: "127.0.0.1", port: port, ca: try .generate(), events: recorder, filter: filter)
        try server.start()
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = SystemProxySettings.applying(host: "127.0.0.1", port: port, to: [:])
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel(); server.shutdown(); _ = recorder }
        return (session, recorder)
    }

    private final class Recorder: ProxyEventHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var completed: [Flow] = []
        func flowDidStart(_ flow: Flow) {}
        func flowDidComplete(_ flow: Flow) { lock.withLock { completed.append(flow) } }
        func proxyDidLog(_ message: String) {}

        /// The flow completes just after the client has its response.
        func firstCompleted() async throws -> Flow {
            for _ in 0..<100 {
                if let flow = lock.withLock({ completed.first }) { return flow }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CancellationError()
        }
    }
}

@MainActor
final class MapLocalStoreTests: XCTestCase {

    private func makeStore() -> (MapLocalStore, MapLocal, () -> [MapLocalRule]) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("weaver-maps-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let mapLocal = MapLocal()
        var saved: [MapLocalRule] = []
        let store = MapLocalStore(mapLocal: mapLocal, directory: directory, rules: []) { saved = $0 }
        return (store, mapLocal, { saved })
    }

    func testRuleFromAFlowSavesItsResponse() throws {
        let (store, mapLocal, saved) = makeStore()
        let flow = Flow(method: "GET", url: URL(string: "https://api.example.com/v1/user?id=2#top")!,
                        scheme: "https", host: "api.example.com", path: "/v1/user?id=2", isTLS: true)
        flow.statusCode = 404
        flow.responseHeaders = [HTTPHeader(name: "Content-Type", value: "application/json")]
        flow.responseBody = Data("{}".utf8)

        let rule = try store.addRule(from: flow)
        XCTAssertEqual(rule.url, "https://api.example.com/v1/user")
        XCTAssertEqual(rule.method, "GET")
        XCTAssertEqual(rule.statusCode, 404)
        XCTAssertEqual(rule.file, "api.example.com-v1-user.json")
        XCTAssertEqual(store.contents(of: rule), Data("{}".utf8))
        XCTAssertEqual(mapLocal.rules, [rule])
        XCTAssertEqual(saved(), [rule])

        let second = try store.addRule(from: flow)
        XCTAssertEqual(second.file, "api.example.com-v1-user-2.json")
    }

    func testRemovingARuleDeletesOnlyItsOwnFile() throws {
        let (store, _, _) = makeStore()
        let name = try store.newFile(named: "a.json", contents: Data("1".utf8))
        let owned = MapLocalRule(url: "a.test/*", file: name)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("weaver-outside-\(UUID().uuidString).txt")
        try Data("2".utf8).write(to: outside)
        addTeardownBlock { try? FileManager.default.removeItem(at: outside) }
        let referenced = MapLocalRule(url: "b.test/*", file: outside.path)
        store.save(owned)
        store.save(referenced)

        store.remove(owned)
        store.remove(referenced)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.appendingPathComponent(name).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertEqual(store.rules, [])
    }

    func testEditingAndReordering() {
        let (store, mapLocal, _) = makeStore()
        var a = MapLocalRule(url: "a.test/*", file: "a")
        let b = MapLocalRule(url: "b.test/*", file: "b")
        store.save(a)
        store.save(b)
        a.statusCode = 500
        store.save(a)
        store.setEnabled(false, for: b)
        store.move(fromOffsets: [1], toOffset: 0)
        XCTAssertEqual(store.rules.map(\.url), ["b.test/*", "a.test/*"])
        XCTAssertEqual(store.rules.last?.statusCode, 500)
        XCTAssertEqual(mapLocal.rules.map(\.isEnabled), [false, true])
        XCTAssertEqual(store.enabledCount, 1)
    }
}
