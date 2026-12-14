import XCTest
@testable import InspectorKit
@testable import WeaverCore

final class WebSocketPresentationTests: XCTestCase {
    private func message(_ text: String, _ direction: WebSocketMessage.Direction = .sent,
                         kind: WebSocketMessage.Kind = .text) -> WebSocketMessage {
        WebSocketMessage(direction: direction, kind: kind, payload: Data(text.utf8))
    }

    func testFilterByDirectionAndText() {
        let messages = [message("hello", .sent), message(#"{"a":"Hello"}"#, .received), message("bye", .received)]
        XCTAssertEqual(WebSocketPresentation.filter(messages, direction: .received, query: "").count, 2)
        XCTAssertEqual(WebSocketPresentation.filter(messages, direction: .all, query: "HELLO").count, 2)
        XCTAssertEqual(WebSocketPresentation.filter(messages, direction: .sent, query: "bye").count, 0)
    }

    func testPreviewCollapsesWhitespaceAndCaps() {
        XCTAssertEqual(WebSocketPresentation.preview(message("{\n  \"a\": 1\n}")), #"{ "a": 1 }"#)
        let long = WebSocketPresentation.preview(message(String(repeating: "x", count: 1000)))
        XCTAssertEqual(long.count, WebSocketPresentation.previewLength + 1)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testBinaryPreviewIsHex() {
        let binary = WebSocketMessage(direction: .received, kind: .binary, payload: Data([0x00, 0xFF, 0x10]))
        XCTAssertEqual(WebSocketPresentation.preview(binary), "00 ff 10")
        XCTAssertEqual(WebSocketPresentation.contentType(binary), "application/octet-stream")
    }

    func testCloseFrame() {
        var payload = Data([0x03, 0xE8])   // 1000
        payload.append(Data("bye".utf8))
        let close = WebSocketMessage(direction: .received, kind: .close, payload: payload)
        XCTAssertEqual(WebSocketPresentation.preview(close), "Close 1000 · Normal — bye")
        XCTAssertEqual(WebSocketPresentation.preview(WebSocketMessage(direction: .sent, kind: .close, payload: Data())),
                       "Connection closed")
    }

    func testContentTypeSniffsJSON() {
        XCTAssertEqual(WebSocketPresentation.contentType(message(#"{"a":1}"#)), "application/json")
        XCTAssertEqual(WebSocketPresentation.contentType(message("{not json")), "text/plain")
    }

    func testGraphQLLabel() {
        let subscribe = message(#"{"id":"7","type":"subscribe","payload":{"query":"subscription Ticks { tick }"}}"#)
        XCTAssertEqual(WebSocketPresentation.graphQLLabel(subscribe), "subscribe · subscription Ticks · #7")
        XCTAssertNil(WebSocketPresentation.graphQLLabel(message("plain")))
    }

    func testOffset() {
        let start = Date(timeIntervalSince1970: 0)
        let m = WebSocketMessage(direction: .sent, kind: .text, payload: Data(),
                                 timestamp: Date(timeIntervalSince1970: 1.5))
        XCTAssertEqual(WebSocketPresentation.offset(m, from: start), "+1.500 s")
        let late = WebSocketMessage(direction: .sent, kind: .text, payload: Data(),
                                    timestamp: Date(timeIntervalSince1970: 75.25))
        XCTAssertEqual(WebSocketPresentation.offset(late, from: start), "+1:15.250")
    }

    func testSizeLabelAndSearch() {
        let flow = Flow(method: "GET", url: URL(string: "wss://x.com/socket")!, scheme: "wss", host: "x.com",
                        path: "/socket", isTLS: true)
        flow.isWebSocket = true
        flow.webSocketMessages = [message("price-update 42", .received)]
        XCTAssertEqual(flow.kind, .websocket)
        XCTAssertEqual(FlowPresentation.sizeLabel(flow), "1 msg")
        XCTAssertTrue(FlowSearch.matches(flow, query: "price-update", scope: .body))
        XCTAssertFalse(FlowSearch.matches(flow, query: "price-update", scope: .url))
    }
}

final class SharedFlowRecordWebSocketTests: XCTestCase {
    func testRoundTripsMessagesWithCaps() throws {
        let flow = Flow(method: "GET", url: URL(string: "wss://x.com/s")!, scheme: "wss", host: "x.com",
                        path: "/s", isTLS: true)
        flow.isWebSocket = true
        let big = Data(repeating: 0x41, count: SharedFlowRecord.webSocketPayloadCap + 10)
        flow.webSocketMessages = (0..<(SharedFlowRecord.webSocketMessageCap + 5)).map { i in
            WebSocketMessage(direction: i.isMultiple(of: 2) ? .sent : .received, kind: .text,
                             payload: i == SharedFlowRecord.webSocketMessageCap + 4 ? big : Data("m\(i)".utf8))
        }

        let encoded = try JSONEncoder().encode(SharedFlowRecord(from: flow))
        let restored = try JSONDecoder().decode(SharedFlowRecord.self, from: encoded).toFlow()

        XCTAssertTrue(restored.isWebSocket)
        XCTAssertEqual(restored.webSocketMessages.count, SharedFlowRecord.webSocketMessageCap)
        XCTAssertEqual(restored.webSocketMessagesDropped, 5)
        XCTAssertEqual(restored.webSocketMessages.first.map { String(decoding: $0.payload, as: UTF8.self) }, "m5")
        let last = try XCTUnwrap(restored.webSocketMessages.last)
        XCTAssertTrue(last.isTruncated)
        XCTAssertEqual(last.payload.count, SharedFlowRecord.webSocketPayloadCap)
        XCTAssertEqual(last.size, big.count)
        XCTAssertEqual(last.id, flow.webSocketMessages.last?.id, "ids survive so list selection is stable")
    }

    func testDecodesRecordsWrittenBeforeWebSocketSupport() throws {
        let flow = Flow(method: "GET", url: URL(string: "https://x.com/")!, scheme: "https", host: "x.com",
                        path: "/", isTLS: true)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SharedFlowRecord(from: flow))) as! [String: Any]
        json.removeValue(forKey: "isWebSocket")
        json.removeValue(forKey: "webSocketMessages")
        let restored = try JSONDecoder().decode(SharedFlowRecord.self,
                                                from: JSONSerialization.data(withJSONObject: json)).toFlow()
        XCTAssertFalse(restored.isWebSocket)
        XCTAssertTrue(restored.webSocketMessages.isEmpty)
    }
}

final class GraphQLInspectorTests: XCTestCase {
    private func graphQLFlow() -> Flow {
        Flow(method: "POST", url: URL(string: "https://api.x.com/graphql")!, scheme: "https", host: "api.x.com",
             path: "/graphql", requestHeaders: [HTTPHeader(name: "content-type", value: "application/json")],
             requestBody: Data(#"{"query":"mutation LikePost($id: ID!) { like(id: $id) { count } }","variables":{"id":"9"}}"#.utf8),
             isTLS: true)
    }

    @MainActor func testSearchFindsOperationName() {
        XCTAssertTrue(FlowSearch.matches(graphQLFlow(), query: "likepost", scope: .url))
        let model = InspectorViewModelProbe.filtered([graphQLFlow()], search: "LikePost")
        XCTAssertEqual(model.count, 1)
    }

    func testPresentation() throws {
        let op = try XCTUnwrap(graphQLFlow().graphQL?.operations.first)
        XCTAssertEqual(GraphQLPresentation.kindLabel(op), "MUTATION")
        XCTAssertEqual(GraphQLPresentation.variablesText(op), "{\n  \"id\": \"9\"\n}")
        XCTAssertTrue(GraphQLPresentation.copyText(op).hasPrefix("mutation LikePost($id: ID!) {\n  like(id: $id) {"))
        XCTAssertEqual(GraphQLPresentation.errorLine(GraphQLResponseError(message: "No", path: "a.b", code: "X")),
                       "a.b: No (X)")
    }

    func testGraphQLBodiesRenderAndHighlight() {
        let text = BodyRenderer.text(Data("query Q { a ...F ... on T { b @skip(if: $x) } }".utf8),
                                     contentType: "application/graphql", raw: false)
        XCTAssertTrue(text.hasPrefix("query Q {\n  a\n  ...F\n  ... on T {"))
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "application/graphql", text: text), .graphql)
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "application/graphql-response+json", text: "{}"), .json)

        let tokens = SyntaxHighlighter.tokenize("query Q($x: Int) { a @skip(if: $x) ... on T { b } } # c", language: .graphql)
        let source = "query Q($x: Int) { a @skip(if: $x) ... on T { b } } # c"
        let byKind = Dictionary(grouping: tokens.map { (String(source[$0.range]), $0.kind) }, by: \.1)
            .mapValues { $0.map(\.0) }
        XCTAssertEqual(byKind[.keyword], ["query", "on"])
        XCTAssertEqual(byKind[.key], ["$x", "$x"])
        XCTAssertEqual(byKind[.attribute], ["@skip"])
        XCTAssertEqual(byKind[.tag], ["T"])
        XCTAssertEqual(byKind[.comment], ["# c"])
    }
}

/// Runs `InspectorViewModel.filtered` on the main actor.
@MainActor
private enum InspectorViewModelProbe {
    static func filtered(_ flows: [Flow], search: String) -> [Flow] {
        let model = InspectorViewModel()
        model.searchText = search
        return model.filtered(flows)
    }
}
