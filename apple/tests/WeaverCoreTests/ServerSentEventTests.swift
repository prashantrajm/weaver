import XCTest
@testable import WeaverCore

final class ServerSentEventTests: XCTestCase {
    private func parse(_ text: String) -> [ServerSentEvent] {
        var parser = ServerSentEventParser()
        return parser.parse(text.utf8)
    }

    func testFields() {
        let events = parse("event: update\nid: 7\nretry: 3000\ndata: {\"a\":1}\n\ndata: plain\n\n")
        XCTAssertEqual(events, [
            .init(id: 0, type: "update", data: #"{"a":1}"#, eventID: "7", retry: 3000, isComplete: true),
            .init(id: 1, type: "message", data: "plain", eventID: nil, retry: nil, isComplete: true),
        ])
    }

    func testDataLinesAreJoinedAndOnlyOneSpaceIsRemoved() {
        XCTAssertEqual(parse("data: a\ndata:  b\ndata:c\ndata\n\n").map(\.data), ["a\n b\nc\n"])
    }

    func testLineEndings() {
        for end in ["\n", "\r\n", "\r"] {
            XCTAssertEqual(parse("data: a\(end)data: b\(end)\(end)data: c\(end)\(end)").map(\.data), ["a\nb", "c"])
        }
    }

    func testIgnoresWhatBrowsersIgnore() {
        XCTAssertEqual(parse(": keep-alive\n\nevent: ping\n\nretry: 10\n\n"), [])
        let event = parse("other: x\nretry: 1s\nid: a\0b\n: note\ndata: y\n\n").first
        XCTAssertEqual(event, .init(id: 0, type: "message", data: "y", eventID: nil, retry: nil, isComplete: true))
    }

    func testAnEventWithoutDataDoesNotNameTheNextOne() {
        XCTAssertEqual(parse("event: ping\n\ndata: x\n\n").map(\.type), ["message"])
    }

    func testByteOrderMark() {
        XCTAssertEqual(parse("\u{FEFF}data: x\n\n").map(\.data), ["x"])
    }

    func testSplitAnywhereGivesTheSameEvents() {
        let text = "\u{FEFF}event: é\r\ndata: 日本\r\ndata: 🎉\r\n\r\ndata: two\r\rdata: three\n\n"
        let whole = parse(text)
        XCTAssertEqual(whole.map(\.data), ["日本\n🎉", "two", "three"])
        let bytes = Array(text.utf8)
        for split in 0...bytes.count {
            var parser = ServerSentEventParser()
            XCTAssertEqual(parser.parse(bytes[..<split]) + parser.parse(bytes[split...]), whole)
        }
    }

    func testUnfinishedEvent() {
        var parser = ServerSentEventParser()
        XCTAssertEqual(parser.parse("data: a\n\ndata: b\ndata: c".utf8).count, 1)
        XCTAssertEqual(parser.unfinished, .init(id: 1, type: "message", data: "b\nc", eventID: nil, retry: nil, isComplete: false))
        XCTAssertEqual(parser.parse("\n\n".utf8).map(\.data), ["b\nc"])
        XCTAssertNil(parser.unfinished)
    }

    func testFlowKind() {
        let flow = Flow(method: "GET", url: URL(string: "https://example.com/")!, scheme: "https",
                        host: "example.com", path: "/", isTLS: true)
        XCTAssertFalse(flow.isEventStream)
        flow.responseHeaders = [.init(name: "content-type", value: "Text/Event-Stream; charset=utf-8")]
        XCTAssertTrue(flow.isEventStream)
        XCTAssertEqual(flow.kind, .eventStream)
    }
}
