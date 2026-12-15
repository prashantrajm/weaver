import XCTest
import WeaverCore
@testable import InspectorKit

@MainActor
final class SessionFileTests: XCTestCase {

    private func flow(_ path: String = "/a", body: Data? = Data("hi".utf8)) -> Flow {
        let flow = Flow(startedAt: Date(timeIntervalSince1970: 1_700_000_000.125), method: "POST",
                        url: URL(string: "https://api.x.com\(path)")!, scheme: "https", host: "api.x.com", path: path,
                        requestHeaders: [.init(name: "User-Agent", value: "App/1")], requestBody: Data([0xFF, 0]), isTLS: true,
                        clientDescription: "App/1")
        flow.statusCode = 200
        flow.httpVersion = "HTTP/2"
        flow.responseHeaders = [.init(name: "Content-Type", value: "text/plain")]
        flow.responseBody = body
        flow.completedAt = flow.startedAt.addingTimeInterval(0.25)
        return flow
    }

    // MARK: - Weaver sessions

    func testSessionKeepsEverything() throws {
        let original = flow(body: Data(repeating: 7, count: SharedFlowRecord.bodyCap + 10))
        original.clientProcess = ClientProcess(pid: 4, name: "Shop", bundlePath: "/Applications/Shop.app")
        let replay = flow("/b")
        replay.isReplay = true
        replay.replayOf = original.id
        let socket = flow("/ws")
        socket.isWebSocket = true
        socket.webSocketMessages = (0..<300).map { _ in
            WebSocketMessage(direction: .sent, kind: .text, payload: Data(repeating: 65, count: 20_000))
        }
        let mark = FlowMark(isPinned: true, highlight: .blue, note: "look here")

        let session = try SessionFile.open(
            SessionFile.encode([original, replay, socket], marks: [original.id: mark]), name: "s")
        XCTAssertEqual(session.flows.count, 3)
        let restored = session.flows[0]
        XCTAssertNotEqual(restored.id, original.id, "opened flows can't clash with live ones")
        XCTAssertEqual(restored.responseBody, original.responseBody, "not cut to the App Group limit")
        XCTAssertEqual(restored.requestBody, original.requestBody)
        XCTAssertEqual(restored.startedAt, original.startedAt)
        XCTAssertEqual(restored.durationMS!, 250, accuracy: 0.01)
        XCTAssertEqual(restored.clientProcess?.name, "Shop")
        XCTAssertEqual(session.marks[restored.id]?.note, "look here")
        XCTAssertEqual(session.marks[restored.id]?.highlight, .blue)
        XCTAssertTrue(session.flows[1].isReplay)
        XCTAssertEqual(session.flows[1].replayOf, restored.id)
        XCTAssertEqual(session.flows[2].webSocketMessages.count, 300)
        XCTAssertFalse(session.flows[2].webSocketMessages[0].isTruncated)
    }

    func testSessionKeepsGRPCCall() throws {
        let call = flow("/shop.Cart/Get", body: Data([0, 0, 0, 0, 2, 0x08, 0x05]))
        call.responseHeaders = [.init(name: "content-type", value: "application/grpc")]
        call.responseTrailers = [.init(name: "grpc-status", value: "5"), .init(name: "grpc-message", value: "no cart")]
        let restored = try SessionFile.open(SessionFile.encode([call], marks: [:]), name: "s").flows[0]
        XCTAssertEqual(restored.responseBody, call.responseBody)
        XCTAssertEqual(restored.responseTrailers, call.responseTrailers)
    }

    func testRejectsOtherFiles() {
        func failure(_ text: String) -> SessionFile.Failure? {
            do { _ = try SessionFile.open(Data(text.utf8), name: ""); return nil } catch { return error as? SessionFile.Failure }
        }
        XCTAssertEqual(failure("not json"), .notASession)
        XCTAssertEqual(failure("[]"), .notASession)
        XCTAssertEqual(failure(#"{"a":1}"#), .notASession)
        XCTAssertEqual(failure(#"{"format":"weaver-session","version":99}"#), .newerVersion)
        XCTAssertEqual(failure(#"{"log":{"entries":[]}}"#), .empty)
        XCTAssertEqual(failure(#"{"log":{"entries":[{"request":{}}]}}"#), .empty)
    }

    // MARK: - HAR

    func testHARRoundTrip() throws {
        let text = flow("/a?q=1"), binary = flow("/b", body: Data([0xFF, 0xD8, 0x00]))
        let data = try HARDocument.data(flows: [text, binary], marks: [text.id: FlowMark(note: "why?")])
        let session = try SessionFile.open(data, name: "har")
        XCTAssertEqual(session.flows.map(\.path), ["/a?q=1", "/b"])
        XCTAssertEqual(session.flows[0].responseBody, Data("hi".utf8))
        XCTAssertEqual(session.flows[1].responseBody, Data([0xFF, 0xD8, 0x00]), "binary bodies survive as base64")
        XCTAssertEqual(session.flows[0].httpVersion, "HTTP/2")
        XCTAssertEqual(session.flows[0].startedAt.timeIntervalSince1970, 1_700_000_000.125, accuracy: 0.002)
        XCTAssertEqual(session.marks[session.flows[0].id]?.note, "why?")
    }

    func testBrowserHAR() throws {
        let har = #"""
        {"log":{"version":"1.2","entries":[
          {"startedDateTime":"2024-05-01T12:00:01.123456+02:00","time":12.5,
           "request":{"method":"POST","url":"https://x.com/login","httpVersion":"h2",
             "headers":[{"name":":authority","value":"x.com"},{"name":"content-encoding","value":"gzip"}],
             "postData":{"mimeType":"application/x-www-form-urlencoded","params":[{"name":"a b","value":"c&d"}]}},
           "response":{"status":200,"httpVersion":"h2","headers":[{"name":"content-encoding","value":"br"}],
             "content":{"mimeType":"application/json","text":"{\"ok\":true}"}}},
          {"startedDateTime":"2024-05-01T10:00:00Z","time":-1,
           "request":{"method":"GET","url":"https://x.com/gone"},
           "response":{"status":0,"_error":"net::ERR_FAILED","content":{}}},
          {"startedDateTime":"2024-05-01T10:00:02Z","time":1,"request":{"method":"GET","url":"wss://x.com/ws"},
           "response":{"status":101},
           "_webSocketMessages":[{"type":"send","time":1714557600.5,"opcode":1,"data":"hey"},
                                 {"type":"receive","time":1714557601,"opcode":2,"data":"/wA="}]},
          {"request":{"method":"GET"}}, "junk"
        ]}}
        """#
        let session = try SessionFile.open(Data([0xEF, 0xBB, 0xBF]) + Data(har.utf8), name: "chrome")
        XCTAssertEqual(session.skipped, 2)
        XCTAssertEqual(session.flows.map(\.url.path), ["/gone", "/login", "/ws"], "sorted by time")

        let login = session.flows[1]
        XCTAssertEqual(login.startedAt, HARImport.date("2024-05-01T10:00:01.123456Z"))
        XCTAssertEqual(login.httpVersion, "HTTP/2")
        XCTAssertEqual(login.requestBody, Data("a%20b=c%26d".utf8))
        XCTAssertFalse(login.requestHeaders.contains { $0.name.hasPrefix(":") || $0.name == "content-encoding" })
        XCTAssertEqual(login.kind, .json, "content type comes from mimeType")
        XCTAssertNil(login.decodedResponseBody, "the br header describes the wire, not this body")
        XCTAssertEqual(login.displayResponseBody, Data(#"{"ok":true}"#.utf8))

        XCTAssertNil(session.flows[0].statusCode)
        XCTAssertEqual(session.flows[0].error, "net::ERR_FAILED")
        XCTAssertEqual(session.flows[2].webSocketMessages.map(\.payload), [Data("hey".utf8), Data([0xFF, 0])])
        XCTAssertEqual(session.flows[2].webSocketMessages.map(\.direction), [.sent, .received])
    }

    // MARK: - Marks

    func testMarksPinFilterAndSearch() {
        let flows = [flow("/1"), flow("/2"), flow("/3")]
        let marks = FlowMarks()
        marks.togglePin(flows[2].id)
        marks.setNote("  Broken login \n", for: flows[1].id)
        XCTAssertEqual(marks.pinnedFirst(flows).map(\.path), ["/3", "/1", "/2"])
        XCTAssertEqual(marks[flows[1].id].note, "Broken login")

        let model = InspectorViewModel()
        model.sidebarSelection = .marked
        XCTAssertEqual(model.filtered(flows, marks: marks).map(\.path), ["/2", "/3"])
        model.sidebarSelection = .allTraffic
        model.searchText = "broken"
        XCTAssertEqual(model.filtered(flows, marks: marks).map(\.path), ["/2"])

        marks.togglePin(flows[2].id)
        XCTAssertFalse(marks.isMarked(flows[2].id), "a mark with nothing left is gone")
    }

    func testMarksPersistAndAreRemovedWithTheirFlows() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())/marks.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let a = UUID(), b = UUID()
        let marks = FlowMarks(fileURL: url)
        marks.setHighlight(.red, for: a)
        marks.togglePin(b)
        XCTAssertEqual(FlowMarks(fileURL: url).marks, marks.marks)
        marks.remove([a])
        XCTAssertEqual(Set(FlowMarks(fileURL: url).marks.keys), [b])
    }
}
