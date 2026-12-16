import XCTest
@testable import WeaverCore

final class AppleServicesTests: XCTestCase {
    func testMatchesAppleDomainsOnly() {
        for host in ["apple.com", "api-glb-aps1a.smoot.apple.com", "itunes.apple.com", "is1-ssl.mzstatic.com", "P01-Sync.iCloud.com"] {
            XCTAssertTrue(AppleServices.contains(host), host)
        }
        for host in ["notapple.com", "apple.com.example.org", "example.com", ""] {
            XCTAssertFalse(AppleServices.contains(host), host)
        }
    }

    func testFilterSkipsOnlyWhenOn() {
        let filter = HostFilter()
        XCTAssertFalse(filter.shouldSkip("itunes.apple.com"))
        filter.skipsAppleServices = true
        XCTAssertTrue(filter.shouldSkip("itunes.apple.com"))
        XCTAssertFalse(filter.shouldSkip("example.com"))
        XCTAssertFalse(filter.shouldBypass("itunes.apple.com"))
    }

    func testSkippedHTTPSKeepsItsOwnTLSAndIsNotRecorded() async throws {
        let (session, recorder) = try start()
        // The session doesn't trust Weaver's CA, so this fails if decrypted.
        _ = try await session.data(from: URL(string: "https://www.apple.com/robots.txt")!)
        XCTAssertEqual(recorder.hosts, [])
    }

    func testSkippedPlainHTTPIsNotRecorded() async throws {
        let (session, recorder) = try start()
        let (body, _) = try await session.data(from: URL(string: "http://captive.apple.com/hotspot-detect.html")!)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("Success"))
        XCTAssertEqual(recorder.hosts, [])
        // Shows that the session really goes through the proxy.
        _ = try await session.data(from: URL(string: "http://example.com/")!)
        XCTAssertEqual(recorder.hosts, ["example.com"])
    }

    private func start() throws -> (URLSession, Recorder) {
        let recorder = Recorder()
        let port = Int.random(in: 20000...40000)
        let server = ProxyServer(host: "127.0.0.1", port: port, ca: try .generate(), events: recorder,
                                 filter: HostFilter(skipsAppleServices: true))
        try server.start()
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = SystemProxySettings.applying(host: "127.0.0.1", port: port, to: [:])
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel(); server.shutdown(); _ = recorder }
        return (session, recorder)
    }

    private final class Recorder: ProxyEventHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var started: [String] = []
        var hosts: [String] { lock.withLock { started } }
        func flowDidStart(_ flow: Flow) { lock.withLock { started.append(flow.host) } }
        func flowDidComplete(_ flow: Flow) {}
        func proxyDidLog(_ message: String) {}
    }
}
