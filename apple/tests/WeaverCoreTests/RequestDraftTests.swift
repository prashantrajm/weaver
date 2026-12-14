import XCTest
@testable import WeaverCore

final class RequestDraftTests: XCTestCase {
    private func flow(_ method: String = "POST", _ url: String = "https://api.example.com/v1/items?q=1",
                      headers: [(String, String)] = [], body: Data? = nil) -> Flow {
        let url = URL(string: url)!
        return Flow(method: method, url: url, scheme: url.scheme ?? "https", host: url.host ?? "",
                    path: url.path, requestHeaders: headers.map { HTTPHeader(name: $0.0, value: $0.1) },
                    requestBody: body, isTLS: true)
    }

    func testDraftFromFlowDropsComputedHeaders() {
        let f = flow(headers: [("Host", "api.example.com"), (":authority", "api.example.com"),
                               ("Content-Type", "application/json"), ("Content-Length", "2"),
                               ("Connection", "keep-alive"), ("Accept-Encoding", "gzip")],
                     body: Data("{}".utf8))
        let draft = RequestDraft(flow: f)
        XCTAssertEqual(draft.method, "POST")
        XCTAssertEqual(draft.url, "https://api.example.com/v1/items?q=1")
        XCTAssertEqual(draft.headers.map(\.name), ["Content-Type", "Accept-Encoding"])
        XCTAssertEqual(draft.body, .text("{}"))
        XCTAssertEqual(draft.sourceFlowID, f.id)
        XCTAssertFalse(draft.bodyIsIncomplete)
    }

    func testBinaryBodyStaysBinary() {
        let bytes = Data([0x00, 0xFF, 0x10])
        XCTAssertEqual(RequestDraft(flow: flow(body: bytes)).body, .binary(bytes))
        XCTAssertEqual(RequestDraft(flow: flow(body: nil)).body, .none)
    }

    func testEncodedBodyIsDecodedAndEncodingDropped() throws {
        let gzipped = try XCTUnwrap(Data(base64Encoded: "H4sIAHiZH2sAA6tWykvMTVWyUipLzClNVaoFAPyf1YoQAAAA"))
        let f = flow(headers: [("Content-Encoding", "gzip"), ("Content-Type", "application/json")], body: gzipped)
        let draft = RequestDraft(flow: f)
        XCTAssertEqual(draft.headers.map(\.name), ["Content-Type"])
        guard case .text(let text) = draft.body else { return XCTFail("expected text body") }
        XCTAssertEqual(text, #"{"name":"value"}"#)
    }

    func testTruncatedBodyIsFlagged() {
        let f = flow(headers: [("Content-Length", "1000")], body: Data("short".utf8))
        XCTAssertTrue(RequestDraft(flow: f).bodyIsIncomplete)
    }

    func testQueryItemsRoundTrip() {
        var draft = RequestDraft(flow: flow())
        XCTAssertEqual(draft.queryItems, [URLQueryItem(name: "q", value: "1")])
        draft.queryItems = [URLQueryItem(name: "q", value: "a b"), URLQueryItem(name: "page", value: "2")]
        XCTAssertEqual(draft.url, "https://api.example.com/v1/items?q=a%20b&page=2")
        draft.queryItems = []
        XCTAssertEqual(draft.url, "https://api.example.com/v1/items")
    }

    func testQueryValuesKeepReservedCharactersInside() {
        var draft = RequestDraft(url: "https://example.com/search?sort=a+b")
        draft.queryItems = draft.queryItems + [URLQueryItem(name: "q", value: "x&y=z#1")]
        XCTAssertEqual(draft.url, "https://example.com/search?sort=a+b&q=x%26y%3Dz%231")
        XCTAssertEqual(draft.queryItems.last?.value, "x&y=z#1")
    }

    func testSetHeaderReplacesAllWithName() {
        var draft = RequestDraft(headers: [.init(name: "Accept", value: "a"), .init(name: "accept", value: "b"),
                                           .init(name: "X", value: "1")])
        draft.setHeader("ACCEPT", "c")
        XCTAssertEqual(draft.headers.map(\.value), ["c", "1"])
        XCTAssertEqual(draft.headerValue("accept"), "c")
        draft.setHeader("New", "v")
        XCTAssertEqual(draft.headerValue("new"), "v")
    }

    func testValidatedSendsOnlyEnabledHeadersAndNormalisesMethod() throws {
        var draft = RequestDraft(method: " post ", url: " https://example.com/a ",
                                 headers: [.init(name: "A", value: "1"),
                                           .init(name: "B", value: "2", isEnabled: false),
                                           .init(name: "", value: ""),
                                           .init(name: "Host", value: "evil.com")],
                                 body: .text("hi"))
        let request = try draft.validated()
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.absoluteString, "https://example.com/a")
        XCTAssertEqual(request.host, "example.com")
        XCTAssertEqual(request.headers, [HTTPHeader(name: "A", value: "1")])
        XCTAssertEqual(request.body, Data("hi".utf8))

        draft.body = .text("")
        XCTAssertNil(try draft.validated().body)
    }

    func testValidationErrors() {
        func error(_ change: (inout RequestDraft) -> Void) -> RequestDraft.ValidationError? {
            var draft = RequestDraft(method: "GET", url: "https://example.com/")
            change(&draft)
            return draft.validationError
        }
        XCTAssertNil(error { _ in })
        XCTAssertEqual(error { $0.method = "GE T" }, .invalidMethod)
        XCTAssertEqual(error { $0.method = "" }, .invalidMethod)
        XCTAssertEqual(error { $0.url = "not a url" }, .invalidURL)
        XCTAssertEqual(error { $0.url = "ftp://example.com" }, .unsupportedScheme("ftp"))
        XCTAssertEqual(error { $0.url = "https:///path" }, .missingHost)
        XCTAssertEqual(error { $0.headers = [.init(name: "Bad Name", value: "x")] }, .invalidHeaderName("Bad Name"))
        XCTAssertEqual(error { $0.headers = [.init(name: "", value: "x")] }, .invalidHeaderName(""))
        XCTAssertEqual(error { $0.headers = [.init(name: "X", value: "a\r\nInjected: 1")] }, .invalidHeaderValue("X"))
        XCTAssertNil(error { $0.headers = [.init(name: "Bad Name", value: "x", isEnabled: false)] })
    }

    func testMakeFlowMarksReplay() throws {
        let source = flow()
        let request = try RequestDraft(flow: source).validated()
        let replay = request.makeFlow()
        XCTAssertTrue(replay.isReplay)
        XCTAssertEqual(replay.replayOf, source.id)
        XCTAssertNotEqual(replay.id, source.id)
        XCTAssertEqual(replay.path, "/v1/items")
        XCTAssertTrue(replay.isTLS)
        XCTAssertNil(replay.statusCode)
    }
}
