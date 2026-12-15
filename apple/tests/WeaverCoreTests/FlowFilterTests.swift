import XCTest
import WeaverCore
@testable import InspectorKit

final class FlowFilterTests: XCTestCase {
    private func flow(_ method: String = "GET", path: String = "/a", status: Int? = 200, type: String = "application/json",
                      bytes: Int = 0, ms: Double? = 100) -> Flow {
        let flow = Flow(method: method, url: URL(string: "https://api.example.com\(path)")!, scheme: "https",
                        host: "api.example.com", path: path, isTLS: true)
        flow.statusCode = status
        flow.responseHeaders = [HTTPHeader(name: "Content-Type", value: type)]
        flow.responseBody = bytes == 0 ? nil : Data(repeating: 65, count: bytes)
        flow.completedAt = ms.map { flow.startedAt.addingTimeInterval($0 / 1000) }
        return flow
    }

    private func filter(_ change: (inout FlowFilter) -> Void) -> FlowFilter {
        var filter = FlowFilter()
        change(&filter)
        return filter
    }

    func testEmptyFilterMatchesEverything() {
        XCTAssertFalse(FlowFilter().isActive)
        XCTAssertTrue(FlowFilter().matches(flow(status: nil, ms: nil)))
    }

    func testConditionsCombine() {
        let f = filter {
            $0.methods = ["POST", "PUT"]
            $0.statuses = [.clientError, .serverError]
            $0.contentType = " JSON "
            $0.minDurationMS.text = "500"
        }
        XCTAssertEqual(f.activeCount, 4)
        XCTAssertTrue(f.matches(flow("post", status: 500, ms: 900)))
        XCTAssertTrue(f.matches(flow("PUT", status: 404, ms: 500)))
        XCTAssertFalse(f.matches(flow("GET", status: 500, ms: 900)))
        XCTAssertFalse(f.matches(flow("POST", status: 200, ms: 900)))
        XCTAssertFalse(f.matches(flow("POST", status: 500, type: "text/html", ms: 900)))
        XCTAssertFalse(f.matches(flow("POST", status: 500, ms: 499)))
        XCTAssertFalse(f.matches(flow("POST", status: 500, ms: nil)))
    }

    func testStatusCodesAddToClasses() {
        let f = filter {
            $0.statuses = [.serverError]
            $0.statusCodes.text = "401, 403-404"
        }
        XCTAssertEqual([200, 401, 402, 403, 404, 405, 502].filter { f.matches(flow(status: $0)) }, [401, 403, 404, 502])
    }

    func testStatusCodeParsing() {
        XCTAssertEqual(StatusCodeList("404 500-599").ranges, [404...404, 500...599])
        for text in ["40", "abc", "500-", "599-500", "-404", "1-2-3"] {
            XCTAssertEqual(StatusCodeList(text).ranges, [], text)
            XCTAssertTrue(StatusCodeList(text).isInvalid, text)
        }
        XCTAssertFalse(StatusCodeList("").isInvalid)
    }

    func testFailedStatus() {
        let f = filter { $0.statuses = [.failed] }
        let broken = flow(status: nil); broken.error = "connection reset"
        let pinned = flow(status: nil); pinned.tlsInterceptionFailed = true
        let bypassed = flow(status: nil); bypassed.bypassed = true; bypassed.error = "Tunnelled"
        XCTAssertTrue(f.matches(broken))
        XCTAssertTrue(f.matches(pinned))
        XCTAssertFalse(f.matches(bypassed))
        XCTAssertFalse(f.matches(flow(status: 500)))
    }

    func testSizeRange() {
        let f = filter { $0.minSizeKB.text = "1"; $0.maxSizeKB.text = "2" }
        XCTAssertEqual(f.activeCount, 1)
        XCTAssertEqual([1023, 1024, 2048, 2049].filter { f.matches(flow(bytes: $0)) }, [1024, 2048])
        XCTAssertFalse(filter { $0.maxSizeKB.text = "2" }.matches(flow(status: nil)), "no response, so no size")
        XCTAssertTrue(filter { $0.maxSizeKB.text = "2" }.matches(flow(bytes: 0)))
    }

    func testNumberParsing() {
        let us = Locale(identifier: "en_US"), german = Locale(identifier: "de_DE")
        XCTAssertEqual(NumericBound.parse("1,000", locale: us), 1000)
        XCTAssertEqual(NumericBound.parse(" 1.5 ", locale: us), 1.5)
        XCTAssertEqual(NumericBound.parse("1,5", locale: german), 1.5)
        for text in ["", "-1", "abc", "nan", "inf"] { XCTAssertNil(NumericBound.parse(text, locale: us), text) }
        XCTAssertTrue(NumericBound("abc").isInvalid)
        XCTAssertFalse(filter { $0.minSizeKB.text = "abc" }.isActive)
    }

    func testMethodChoicesIncludeCapturedOnes() {
        XCTAssertEqual(FlowFilter().methodChoices(in: [flow("PROPFIND"), flow("GET")]).suffix(2), ["OPTIONS", "PROPFIND"])
    }

    @MainActor
    func testSearchAndFiltersCombine() async {
        let ok = flow(path: "/ok", bytes: 10), failed = flow(path: "/failed", status: 500, bytes: 10)
        let model = InspectorViewModel()
        model.searchText = "AAAA"
        model.searchScope = .all
        model.filter.statuses = [.serverError]
        await model.search.update([ok, failed])
        XCTAssertEqual(model.filtered([ok, failed]).map(\.path), ["/failed"])
        model.clearFilters()
        XCTAssertEqual(model.filtered([ok, failed]).count, 2)
    }

    @MainActor
    func testBodySearchFollowsLiveTraffic() async {
        let model = FlowSearchModel()
        model.query = "needle"
        model.scope = .body
        // More than one batch.
        var flows = (0..<150).map { flow(path: "/\($0)", bytes: 4) }
        flows[149].responseBody = Data("a needle".utf8)
        XCTAssertNotEqual(model.key(for: flows), 0)
        await model.update(flows)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(flows.filter { model.matches($0) }.map(\.path), ["/149"])

        // A response that arrives later is searched then.
        let key = model.key(for: flows)
        flows[0].responseBody = Data("needle too".utf8)
        XCTAssertNotEqual(model.key(for: flows), key)
        await model.update(flows)
        XCTAssertEqual(flows.filter { model.matches($0) }.map(\.path), ["/0", "/149"])

        model.query = "other"
        await model.update(flows)
        XCTAssertTrue(flows.allSatisfy { !model.matches($0) })
        model.query = ""
        XCTAssertEqual(model.key(for: flows), 0)
        XCTAssertTrue(flows.allSatisfy { model.matches($0) })
    }

    @MainActor
    func testCancelledSearchKeepsItsProgress() async {
        let model = FlowSearchModel()
        model.query = "AA"
        model.scope = .body
        let flows = (0..<10).map { flow(path: "/\($0)", bytes: 4) }
        await model.update(Array(flows.prefix(5)))
        let task = Task { await model.update(flows) }
        task.cancel()
        await task.value
        XCTAssertTrue(flows.allSatisfy { model.matches($0) })
    }
}
