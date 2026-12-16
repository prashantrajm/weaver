import XCTest
@testable import WeaverCore

final class SharedCaptureSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "weaver.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        HTTP3Policy.blockHTTP3.value = true
        super.tearDown()
    }

    func testDefaultsWhenNothingStored() {
        let settings = SharedCaptureSettings(defaults: defaults)
        XCTAssertEqual(settings.bypassPatterns, [])
        XCTAssertTrue(settings.blockHTTP3)
        XCTAssertTrue(settings.skipAppleServices)
        XCTAssertTrue(settings.isRecording)
    }

    func testValuesPersistAcrossInstances() {
        let writer = SharedCaptureSettings(defaults: defaults)
        writer.bypassPatterns = ["*.apple.com", "bank.example"]
        writer.blockHTTP3 = false
        writer.skipAppleServices = false
        writer.isRecording = false

        let reader = SharedCaptureSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reader.bypassPatterns, ["*.apple.com", "bank.example"])
        XCTAssertFalse(reader.blockHTTP3)
        XCTAssertFalse(reader.skipAppleServices)
        XCTAssertFalse(reader.isRecording)
    }

    func testApplyReplacesFilterAndHTTP3Policy() {
        let settings = SharedCaptureSettings(defaults: defaults)
        settings.bypassPatterns = ["*.example.com"]
        settings.blockHTTP3 = false

        let filter = HostFilter(bypass: ["stale.host"])
        settings.apply(to: filter)

        XCTAssertEqual(filter.bypassPatterns, ["*.example.com"])
        XCTAssertFalse(filter.shouldBypass("stale.host"))
        XCTAssertTrue(filter.shouldBypass("api.example.com"))
        XCTAssertFalse(HTTP3Policy.blockHTTP3.value)
        XCTAssertTrue(filter.shouldSkip("itunes.apple.com"))
    }

    func testReplaceBypassNormalizes() {
        let filter = HostFilter()
        filter.replaceBypass(with: [" A.com ", "a.com", "", "B.com"])
        XCTAssertEqual(filter.bypassPatterns, ["a.com", "b.com"])
    }

    func testDarwinNotificationReachesObserver() {
        let name = "com.weaver.tests.\(UUID().uuidString)"
        let fired = expectation(description: "notification delivered")
        let observation = SharedCaptureSettings.observe(name, queue: .global()) {
            fired.fulfill()
        }
        XCTAssertNotNil(observation)
        SharedCaptureSettings.post(name)
        wait(for: [fired], timeout: 2)
        _ = observation
    }
}
