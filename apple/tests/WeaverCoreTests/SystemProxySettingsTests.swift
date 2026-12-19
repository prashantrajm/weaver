import XCTest
@testable import WeaverCore

final class SystemProxySettingsTests: XCTestCase {
    typealias Key = SystemProxySettings.Key

    func testAppliesHTTPAndHTTPSAndKeepsOtherKeys() {
        let current: [String: Any] = [
            "SOCKSEnable": 1, "SOCKSProxy": "socks.example", "SOCKSPort": 1080,
            "ExcludeSimpleHostnames": 1,
            Key.exceptionsList: ["*.corp.example", "*.local"],
        ]
        let applied = SystemProxySettings.applying(host: "127.0.0.1", port: 9090, to: current)

        XCTAssertEqual(applied[Key.httpEnable] as? Int, 1)
        XCTAssertEqual(applied[Key.httpProxy] as? String, "127.0.0.1")
        XCTAssertEqual(applied[Key.httpPort] as? Int, 9090)
        XCTAssertEqual(applied[Key.httpsEnable] as? Int, 1)
        XCTAssertEqual(applied[Key.httpsProxy] as? String, "127.0.0.1")
        XCTAssertEqual(applied[Key.httpsPort] as? Int, 9090)

        // Untouched keys survive so a restore is exact.
        XCTAssertEqual(applied["SOCKSProxy"] as? String, "socks.example")
        XCTAssertEqual(applied["ExcludeSimpleHostnames"] as? Int, 1)

        // User exceptions kept, required ones merged without duplicates.
        let exceptions = applied[Key.exceptionsList] as? [String] ?? []
        XCTAssertEqual(exceptions.first, "*.corp.example")
        XCTAssertEqual(exceptions.filter { $0 == "*.local" }.count, 1)
        for required in SystemProxySettings.requiredExceptions {
            XCTAssertTrue(exceptions.contains(required), "missing \(required)")
        }
    }

    func testAppliesToEmptyConfiguration() {
        let applied = SystemProxySettings.applying(host: "127.0.0.1", port: 9090, to: [:])
        XCTAssertEqual(applied[Key.httpsPort] as? Int, 9090)
        XCTAssertEqual(applied[Key.exceptionsList] as? [String], SystemProxySettings.requiredExceptions)
    }

    func testSkippedHostsJoinTheExceptions() {
        let applied = SystemProxySettings.applying(host: "127.0.0.1", port: 9090,
                                                   to: [Key.exceptionsList: ["*.apple.com"]],
                                                   skipping: AppleServices.proxyExceptions)
        let exceptions = applied[Key.exceptionsList] as? [String] ?? []
        XCTAssertTrue(exceptions.contains("apple.com"))
        XCTAssertTrue(exceptions.contains("*.mzstatic.com"))
        XCTAssertEqual(exceptions.filter { $0 == "*.apple.com" }.count, 1)
    }

    func testPointsAtDetectsOurConfigOnly() {
        let ours = SystemProxySettings.applying(host: "127.0.0.1", port: 9090, to: [:])
        XCTAssertTrue(SystemProxySettings.pointsAt(host: "127.0.0.1", port: 9090, in: ours))
        XCTAssertFalse(SystemProxySettings.pointsAt(host: "127.0.0.1", port: 9091, in: ours))

        // Same address but disabled (what networksetup leaves behind) is not "ours".
        var disabled = ours
        disabled[Key.httpEnable] = 0
        disabled[Key.httpsEnable] = 0
        XCTAssertFalse(SystemProxySettings.pointsAt(host: "127.0.0.1", port: 9090, in: disabled))

        XCTAssertFalse(SystemProxySettings.pointsAt(host: "127.0.0.1", port: 9090, in: [:]))
    }

    func testPointsAtAcceptsNSNumberValuesFromSystemConfiguration() {
        // SC hands back CFNumbers, which bridge to NSNumber not Int.
        let live: [String: Any] = [
            Key.httpsEnable: NSNumber(value: 1),
            Key.httpsProxy: "127.0.0.1",
            Key.httpsPort: NSNumber(value: 9090),
        ]
        XCTAssertTrue(SystemProxySettings.pointsAt(host: "127.0.0.1", port: 9090, in: live))
    }

    func testNetworksetupCommandsPointBothProxiesAtWeaver() {
        let applied = SystemProxySettings.applying(host: "127.0.0.1", port: 9090, to: [:], skipping: ["*.apple.com"])
        let commands = SystemProxySettings.networksetupCommands(service: "Wi-Fi", config: applied)
        XCTAssertEqual(commands, [
            ["-setwebproxy", "Wi-Fi", "127.0.0.1", "9090"],
            ["-setwebproxystate", "Wi-Fi", "on"],
            ["-setsecurewebproxy", "Wi-Fi", "127.0.0.1", "9090"],
            ["-setsecurewebproxystate", "Wi-Fi", "on"],
            ["-setproxybypassdomains", "Wi-Fi"] + SystemProxySettings.requiredExceptions + ["*.apple.com"],
        ])
    }

    func testNetworksetupCommandsRestoreAnEmptySnapshot() {
        XCTAssertEqual(SystemProxySettings.networksetupCommands(service: "Wi-Fi", config: [:]), [
            ["-setwebproxystate", "Wi-Fi", "off"],
            ["-setsecurewebproxystate", "Wi-Fi", "off"],
            ["-setproxybypassdomains", "Wi-Fi", "Empty"],
        ])
    }

    func testNetworksetupCommandsRestoreTheUsersOwnProxy() {
        let original: [String: Any] = [
            Key.httpEnable: NSNumber(value: 0), Key.httpProxy: "proxy.corp.example", Key.httpPort: NSNumber(value: 3128),
            Key.httpsEnable: NSNumber(value: 1), Key.httpsProxy: "proxy.corp.example", Key.httpsPort: NSNumber(value: 3128),
            Key.exceptionsList: ["*.corp.example"],
        ]
        XCTAssertEqual(SystemProxySettings.networksetupCommands(service: "Ethernet", config: original), [
            ["-setwebproxy", "Ethernet", "proxy.corp.example", "3128"],
            ["-setwebproxystate", "Ethernet", "off"],
            ["-setsecurewebproxy", "Ethernet", "proxy.corp.example", "3128"],
            ["-setsecurewebproxystate", "Ethernet", "on"],
            ["-setproxybypassdomains", "Ethernet", "*.corp.example"],
        ])
    }
}
