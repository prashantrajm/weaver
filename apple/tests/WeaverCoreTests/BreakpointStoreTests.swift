import XCTest
@testable import WeaverCore
@testable import InspectorKit

@MainActor
final class BreakpointStoreTests: XCTestCase {

    private func hit(stage: BreakpointStage = .request, body: Data? = Data("{\"a\":1}".utf8)) -> BreakpointHit {
        let request = PausedRequest(method: "POST", url: "https://api.example.com/v1/user?id=2",
                                    headers: [HTTPHeader(name: "Content-Type", value: "application/json")],
                                    body: stage == .request ? body : nil)
        let response = stage == .response
            ? PausedResponse(statusCode: 200, headers: [HTTPHeader(name: "Content-Type", value: "application/json")], body: body)
            : nil
        return BreakpointHit(flowID: UUID(), stage: stage, request: request, response: response)
    }

    func testRulesReachTheProxy() {
        let breakpoints = Breakpoints()
        var saved: [BreakpointRule] = []
        let store = BreakpointStore(breakpoints: breakpoints, rules: []) { saved = $0 }
        var a = BreakpointRule(url: "a.test/*")
        let b = BreakpointRule(url: "b.test/*", pausesRequest: false, pausesResponse: true)
        store.save(a)
        store.save(b)
        a.pausesResponse = true
        store.save(a)
        store.setEnabled(false, for: b)
        store.move(fromOffsets: [1], toOffset: 0)
        XCTAssertEqual(store.rules.map(\.url), ["b.test/*", "a.test/*"])
        XCTAssertEqual(breakpoints.rules, store.rules)
        XCTAssertEqual(saved, store.rules)
        XCTAssertEqual(store.enabledCount, 1)
        store.remove(a)
        XCTAssertEqual(breakpoints.rules.map(\.url), ["b.test/*"])
    }

    func testRuleFromAFlowLeavesOutTheQuery() {
        let flow = Flow(method: "GET", url: URL(string: "https://api.example.com/v1/user?id=2")!, scheme: "https",
                        host: "api.example.com", path: "/v1/user?id=2", isTLS: true)
        let rule = BreakpointStore.rule(for: flow, request: false, response: true)
        XCTAssertEqual(rule.url, "https://api.example.com/v1/user")
        XCTAssertEqual(rule.method, "GET")
        XCTAssertFalse(rule.pausesRequest)
        XCTAssertTrue(rule.pausesResponse)
    }

    func testFormNeedsAURLAndAStage() {
        let form = BreakpointForm.blank()
        XCTAssertFalse(form.canSave)
        form.url = "example.com/*"
        XCTAssertTrue(form.canSave)
        form.pausesRequest = false
        XCTAssertFalse(form.canSave)
        form.pausesResponse = true
        XCTAssertEqual(form.rule?.pausesResponse, true)
        XCTAssertNil(form.rule?.method)
    }

    func testPausesShowAndAreAnswered() async throws {
        let breakpoints = Breakpoints()
        let store = BreakpointStore(breakpoints: breakpoints, rules: []) { _ in }
        let hit = hit()
        let task = Task.detached { await breakpoints.pause(hit) }
        for _ in 0..<100 where store.paused.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.paused, [hit])
        XCTAssertEqual(store.pausedHit(forFlow: hit.flowID), hit)

        let editor = PausedEditor(hit: hit)
        editor.method = "put"
        store.resume(editor.edited)
        let decision = await task.value
        guard case .resume(let sent) = decision else { return XCTFail("dropped") }
        XCTAssertEqual(sent.request.method, "PUT")
        XCTAssertEqual(store.paused, [])
    }

    func testEditorRequest() {
        let editor = PausedEditor(hit: hit())
        XCTAssertFalse(editor.isEdited)
        XCTAssertEqual(editor.headersText, "Content-Type: application/json")
        XCTAssertEqual(editor.bodyText, "{\"a\":1}")
        editor.headersText = "Content-Type: text/plain\nnot a header\nX-Debug:  1 "
        editor.bodyText = "hi"
        editor.url = " https://other.test/x "
        XCTAssertTrue(editor.canResume)
        let edited = editor.edited.request
        XCTAssertEqual(edited.url, "https://other.test/x")
        XCTAssertEqual(edited.headers, [HTTPHeader(name: "Content-Type", value: "text/plain"),
                                        HTTPHeader(name: "X-Debug", value: "1")])
        XCTAssertEqual(edited.body, Data("hi".utf8))
        editor.url = "not a url"
        XCTAssertFalse(editor.canResume)
        editor.revert()
        XCTAssertFalse(editor.isEdited)
    }

    func testEditorResponse() {
        let editor = PausedEditor(hit: hit(stage: .response))
        XCTAssertEqual(editor.statusText, "200")
        editor.statusText = "999"
        XCTAssertFalse(editor.canResume)
        editor.statusText = "503"
        editor.prettyPrintBody()
        XCTAssertEqual(editor.bodyText, "{\n  \"a\" : 1\n}")
        XCTAssertEqual(editor.edited.response?.statusCode, 503)
        XCTAssertEqual(editor.edited.request, editor.hit.request)
    }

    func testBinaryBodyIsKept() {
        let bytes = Data([0xFF, 0xD8, 0xFF, 0x00])
        let editor = PausedEditor(hit: hit(stage: .response, body: bytes))
        XCTAssertTrue(editor.isBinaryBody)
        editor.statusText = "201"
        XCTAssertEqual(editor.edited.response?.body, bytes)
    }
}
