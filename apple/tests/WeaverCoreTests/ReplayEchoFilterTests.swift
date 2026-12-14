import XCTest
@testable import WeaverCore
@testable import InspectorKit

final class ReplayEchoFilterTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func flow(_ url: String = "https://api.example.com/a", method: String = "POST",
                      at offset: TimeInterval, body: String? = "x", replay: Bool = false,
                      completedAfter: TimeInterval? = 0.5) -> Flow {
        let url = URL(string: url)!
        let f = Flow(startedAt: t0.addingTimeInterval(offset), method: method, url: url, scheme: "https",
                     host: url.host!, path: url.path, requestBody: body.map { Data($0.utf8) }, isTLS: true)
        f.isReplay = replay
        f.completedAt = completedAfter.map { t0.addingTimeInterval(offset + $0) }
        return f
    }

    func testHidesOneMatchingCopyPerReplay() {
        let replay = flow(at: 0, replay: true)
        let echo1 = flow(at: 0.2)
        let echo2 = flow(at: 0.3)
        let kept = ReplayEchoFilter.removingEchoes(from: [echo1, echo2], of: [replay], now: t0)
        XCTAssertEqual(kept.map(\.id), [echo2.id])
    }

    func testKeepsFlowsThatDiffer() {
        let replay = flow(at: 0, replay: true)
        let captured = [
            flow("https://api.example.com/b", at: 0.2),   // other URL
            flow(method: "PUT", at: 0.2),                  // other method
            flow(at: 0.2, body: "y"),                      // other body
            flow(at: 10),                                  // long after the replay finished
            flow(at: -5),                                  // before it started
        ]
        XCTAssertEqual(ReplayEchoFilter.removingEchoes(from: captured, of: [replay], now: t0).count, captured.count)
    }

    func testMatchesCappedBodyAndInFlightReplay() {
        let replay = flow(at: 0, body: "long body", replay: true, completedAfter: nil)
        let echo = flow(at: 3, body: "long")   // tunnel kept only the start
        XCTAssertTrue(ReplayEchoFilter.removingEchoes(from: [echo], of: [replay], now: t0.addingTimeInterval(4)).isEmpty)
    }
}
