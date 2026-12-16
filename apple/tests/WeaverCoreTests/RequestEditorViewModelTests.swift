import XCTest
@testable import WeaverCore
@testable import InspectorKit

@MainActor
final class RequestEditorViewModelTests: XCTestCase {
    private func model(body: RequestDraft.Body = .text(#"{"a":1}"#),
                       headers: [RequestDraft.Header] = [.init(name: "Content-Type", value: "application/json")]) -> RequestEditorViewModel {
        RequestEditorViewModel(draft: RequestDraft(method: "POST", url: "https://example.com/items?q=1",
                                                   headers: headers, body: body))
    }

    func testStartsUnmodifiedAndResets() {
        let vm = model()
        XCTAssertFalse(vm.isModified)
        XCTAssertTrue(vm.canSend)
        vm.draft.method = "PUT"
        XCTAssertTrue(vm.isModified)
        XCTAssertEqual(vm.changeSummary, ["Method"])
        vm.reset()
        XCTAssertFalse(vm.isModified)
    }

    func testComposing() throws {
        let vm = RequestEditorViewModel.compose()
        XCTAssertTrue(vm.isNew)
        XCTAssertFalse(vm.canSend)
        XCTAssertNil(vm.visibleError)

        vm.draft.method = "POST"
        vm.draft.url = "api.example.com/items"
        vm.addQueryItem()
        vm.setQueryName("q", at: 0)
        vm.setQueryValue("1", at: 0)
        vm.bodyText = "{}"
        let request = try XCTUnwrap(vm.validatedRequest())
        XCTAssertEqual(request.url.absoluteString, "https://api.example.com/items?q=1")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.body, Data("{}".utf8))
        XCTAssertNil(request.sourceFlowID)

        vm.draft.url = "ftp://example.com"
        XCTAssertEqual(vm.visibleError, .unsupportedScheme("ftp"))
    }

    func testSchemeIsAddedWhenMissing() {
        let expected = [
            "example.com": "https://example.com", " example.com:8443/a ": "https://example.com:8443/a",
            "localhost:3000/x": "http://localhost:3000/x", "127.0.0.1": "http://127.0.0.1",
            "[::1]:80": "http://[::1]:80", "localhost.example.com": "https://localhost.example.com",
            "http://example.com": "http://example.com", "": "",
        ]
        for (typed, url) in expected { XCTAssertEqual(RequestDraft.addingScheme(to: typed), url) }
    }

    func testChangeSummary() {
        let vm = model()
        vm.draft.url = "https://example.com/other"
        vm.draft.headers[0].value = "text/plain"
        vm.addHeader(name: "X-New", value: "1")
        vm.addHeader()   // a blank row isn't a change
        vm.bodyText = "{}"
        XCTAssertEqual(vm.changeSummary, ["URL", "2 headers", "Body"])
        vm.draft.headers.removeAll()
        XCTAssertEqual(vm.changeSummary, ["URL", "1 header", "Body"])
    }

    func testQueryRowsEditTheURL() {
        let vm = model()
        XCTAssertEqual(vm.queryRows.map(\.name), ["q"])
        vm.setQueryValue("two words", at: 0)
        vm.addQueryItem()
        vm.setQueryName("page", at: 1)
        vm.setQueryValue("2", at: 1)
        XCTAssertEqual(vm.draft.url, "https://example.com/items?q=two%20words&page=2")
        vm.removeQueryItems(at: [0, 1])
        XCTAssertEqual(vm.draft.url, "https://example.com/items")
    }

    func testJSONBodyHelpers() {
        let vm = model()
        XCTAssertTrue(vm.isJSONBody)
        XCTAssertNil(vm.jsonProblem)
        vm.formatJSON()
        XCTAssertEqual(vm.bodyText, "{\n  \"a\": 1\n}")
        vm.minifyJSON()
        XCTAssertEqual(vm.bodyText, #"{"a":1}"#)
        vm.bodyText = "{oops"
        XCTAssertNotNil(vm.jsonProblem)
        vm.bodyText = ""
        XCTAssertEqual(vm.draft.body, RequestDraft.Body.none)
    }

    func testBinaryBodyIsNotEditableAsText() {
        let vm = model(body: .binary(Data([0, 1, 2])), headers: [])
        XCTAssertTrue(vm.isBinaryBody)
        vm.bodyText = "replaced"
        XCTAssertEqual(vm.draft.body, .binary(Data([0, 1, 2])))
        XCTAssertTrue(vm.bodySummary.hasPrefix("Binary"))
        vm.clearBody()
        XCTAssertFalse(vm.hasBody)
    }

    func testContentTypeAndWarnings() {
        let vm = model(headers: [])
        vm.setContentType("application/x-www-form-urlencoded")
        XCTAssertEqual(vm.draft.headerValue("content-type"), "application/x-www-form-urlencoded")
        XCTAssertNil(vm.bodyIgnoredWarning)
        vm.draft.method = "get"
        XCTAssertNotNil(vm.bodyIgnoredWarning)
        vm.draft.method = "PROPFIND"
        XCTAssertEqual(vm.methodOptions.last, "PROPFIND")
    }

    func testInvalidDraftCannotSend() {
        let vm = model()
        vm.draft.url = "ftp://example.com"
        XCTAssertFalse(vm.canSend)
        XCTAssertNil(vm.validatedRequest())
        XCTAssertEqual(vm.validationError, .unsupportedScheme("ftp"))
    }
}
