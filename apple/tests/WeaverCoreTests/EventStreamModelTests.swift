import XCTest
@testable import WeaverCore
@testable import InspectorKit

@MainActor
final class EventStreamModelTests: XCTestCase {
    private func stream(_ body: String = "") -> Flow {
        let flow = Flow(method: "GET", url: URL(string: "https://example.com/events")!, scheme: "https",
                        host: "example.com", path: "/events", isTLS: true)
        flow.responseHeaders = [.init(name: "Content-Type", value: "text/event-stream")]
        flow.responseBody = Data(body.utf8)
        return flow
    }

    func testEventsAreAddedAsTheBodyGrows() async {
        let model = EventStreamModel(), flow = stream("data: one\n\nda")
        await model.update(flow)
        XCTAssertEqual(model.events.map(\.data), ["one"])
        let key = EventStreamModel.key(for: flow)

        flow.appendToResponseBody("ta: two\n\ndata: three".utf8)
        XCTAssertNotEqual(EventStreamModel.key(for: flow), key)
        await model.update(flow)
        XCTAssertEqual(model.events.map(\.data), ["one", "two"])

        flow.completedAt = Date()
        await model.update(flow)
        XCTAssertEqual(model.events.map(\.data), ["one", "two", "three"])
        XCTAssertEqual(model.events.map(\.isComplete), [true, true, false])
        XCTAssertEqual(model.events.map(\.id), [0, 1, 2])
    }

    func testAReplacementFlowCarriesOn() async {
        let model = EventStreamModel(), flow = stream("data: one\n\n")
        await model.update(flow)
        var record = SharedFlowRecord(from: flow)
        record.responseBody = Data("data: one\n\ndata: two\n\n".utf8)
        await model.update(record.toFlow())
        XCTAssertEqual(model.events.map(\.data), ["one", "two"])
    }

    func testSwitchingRequestsStartsOver() async {
        let model = EventStreamModel()
        let runs = [stream("data: a\n\ndata: b\n\n"), stream("data: c\n\n")].map { flow in
            Task { await model.update(flow) }
        }
        for run in runs { await run.value }
        XCTAssertEqual(model.events.map(\.data), ["c"])
        await model.update(stream("data: d\n\n"))
        XCTAssertEqual(model.events.map(\.data), ["d"])
    }

    func testPresentation() async {
        let model = EventStreamModel()
        await model.update(stream("event: tick\nid: 42\ndata: {\"a\": 1}\n\ndata: Hello\n\n"))
        let events = model.events
        XCTAssertEqual(EventStreamPresentation.filter(events, query: "TICK").map(\.id), [0])
        XCTAssertEqual(EventStreamPresentation.filter(events, query: " hello ").map(\.id), [1])
        XCTAssertEqual(EventStreamPresentation.filter(events, query: "").count, 2)
        XCTAssertEqual(EventStreamPresentation.metadata(events[0]), "#1 · 8 B · id 42")
        XCTAssertEqual(events.map(EventStreamPresentation.contentType), ["application/json", "text/plain"])
    }
}
