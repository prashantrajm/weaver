import XCTest
@testable import WeaverCore

final class CaptureStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func makeFlow(_ path: String = "/", request: Data? = nil) -> Flow {
        Flow(method: "POST", url: URL(string: "https://example.com\(path)")!, scheme: "https",
             host: "example.com", path: path, requestBody: request, isTLS: true)
    }

    private func finish(_ flow: Flow, body: Data? = nil) {
        flow.statusCode = 200
        flow.responseBody = body
        flow.completedAt = Date()
    }

    func testReadsARequestAsItProgresses() async throws {
        let writer = CaptureWriter(root: root), reader = CaptureReader(root: root)
        let flow = makeFlow("/a", request: Data("question".utf8))
        writer.save(flow)
        writer.flush()
        var flows = try await unwrap(reader.poll())
        XCTAssertEqual(flows.map(\.requestBody), [Data("question".utf8)])
        XCTAssertNil(flows[0].statusCode)

        finish(flow, body: Data("answer".utf8))
        writer.save(flow, isFinished: true)
        writer.flush()
        flows = try await unwrap(reader.poll())
        XCTAssertEqual(flows.count, 1)
        XCTAssertEqual(flows[0].requestBody, Data("question".utf8))
        XCTAssertEqual(flows[0].responseBody, Data("answer".utf8))
        XCTAssertEqual(try XCTUnwrap(flows[0].durationMS), try XCTUnwrap(flow.durationMS), accuracy: 2)
        let idle = await reader.poll()
        XCTAssertNil(idle)
    }

    func testBodiesAreMappedAtUnalignedOffsets() async throws {
        let writer = CaptureWriter(root: root)
        let bodies = (0..<20).map { i in Data((0..<(7_001 * (i + 1))).map { UInt8(truncatingIfNeeded: $0 &* (i + 3)) }) }
        for body in bodies {
            let flow = makeFlow()
            finish(flow, body: body)
            writer.save(flow, isFinished: true)
        }
        writer.flush()
        let flows = try await unwrap(CaptureReader(root: root).poll())
        XCTAssertEqual(flows.map(\.responseBody), bodies)
    }

    func testBodiesAddedInPieces() async throws {
        let writer = CaptureWriter(root: root, limits: .init(maxBodyBytes: 500_000))
        let small = makeFlow("/small"), large = makeFlow("/large"), huge = makeFlow("/huge")
        for flow in [small, large, huge] { writer.save(flow) }
        let piece = Data((0..<10_000).map { UInt8(truncatingIfNeeded: $0 % 251) })
        // Interleaved, as several downloads at once would be.
        for i in 0..<60 {
            if i < 2 { await writer.add(piece, .response, to: small.id) }
            if i < 40 { await writer.add(piece, i % 2 == 0 ? .request : .response, to: large.id) }
            await writer.add(piece, .response, to: huge.id)
        }
        for flow in [small, large, huge] {
            finish(flow)
            writer.save(flow, isFinished: true)
        }
        writer.flush()

        func repeated(_ count: Int) -> Data { (0..<count).reduce(into: Data()) { data, _ in data += piece } }
        let flows = try await unwrap(CaptureReader(root: root).poll())
        XCTAssertEqual(flows.map(\.responseBody), [repeated(2), repeated(20), repeated(50)])
        XCTAssertEqual(flows.map(\.requestBody), [nil, repeated(20), nil])
        // Large bodies count towards the size limit.
        let segment = try XCTUnwrap(CaptureFiles.segments(in: root).first)
        XCTAssertGreaterThan(CaptureFiles.size(of: segment), 920_000)
    }

    func testEventStreamIsReadableWhileItArrives() async throws {
        let writer = CaptureWriter(root: root), reader = CaptureReader(root: root)
        let flow = makeFlow("/events", request: Data("question".utf8))
        writer.save(flow)
        flow.statusCode = 200
        flow.responseHeaders = [.init(name: "Content-Type", value: "text/event-stream")]
        writer.save(flow)
        writer.flush()
        _ = await reader.poll()

        var expected = ""
        for text in ["data: one\n\n", "data: two\n\n"] {
            await writer.add(Data(text.utf8), .response, to: flow.id)
            expected += text
            try await Task.sleep(for: .milliseconds(700))
            let flows = try await unwrap(reader.poll())
            XCTAssertEqual(flows.map(\.responseBody), [Data(expected.utf8)])
            XCTAssertEqual(flows[0].requestBody, Data("question".utf8))
            XCTAssertEqual(flows[0].statusCode, 200)
            XCTAssertNil(flows[0].completedAt)
        }

        await writer.add(Data("data: three\n\n".utf8), .response, to: flow.id)
        flow.completedAt = Date()
        writer.save(flow, isFinished: true)
        writer.flush()
        for reader in [reader, CaptureReader(root: root)] {
            let flows = try await unwrap(reader.poll())
            XCTAssertEqual(flows.map(\.responseBody), [Data((expected + "data: three\n\n").utf8)])
            XCTAssertNotNil(flows[0].completedAt)
        }
        try await Task.sleep(for: .milliseconds(700))
        let idle = await reader.poll()
        XCTAssertNil(idle)
    }

    func testGrowingBodyIsSavedOnce() async throws {
        let writer = CaptureWriter(root: root)
        let flow = makeFlow()
        for text in ["one", "one two", "one two three"] {
            flow.responseBody = Data(text.utf8)
            writer.save(flow)
        }
        writer.flush()
        let flows = try await unwrap(CaptureReader(root: root).poll())
        XCTAssertEqual(flows[0].responseBody, Data("one two three".utf8))
        let segment = try XCTUnwrap(CaptureFiles.segments(in: root).first)
        XCTAssertEqual(try Data(contentsOf: segment.appendingPathComponent(CaptureFiles.bodies)).count, 13)
    }

    func testWebSocketKeepsMessagesTheWriterForgot() async throws {
        let writer = CaptureWriter(root: root), reader = CaptureReader(root: root)
        let flow = makeFlow()
        flow.isWebSocket = true
        writer.save(flow)
        for i in 0..<10 {
            flow.webSocketMessages.append(.init(direction: .sent, kind: .text, payload: Data("\(i)".utf8)))
            if flow.webSocketMessages.count > 3 {
                flow.webSocketMessages.removeFirst()
                flow.webSocketMessagesDropped += 1
            }
            writer.save(flow)
            if i == 4 {
                writer.flush()
                let flows = try await unwrap(reader.poll())
                XCTAssertEqual(flows[0].webSocketMessages.count, 5)
            }
        }
        flow.completedAt = Date()
        writer.save(flow, isFinished: true)
        writer.save(flow, isFinished: true)   // both directions report the close
        writer.flush()
        let flows = try await unwrap(reader.poll())
        XCTAssertEqual(flows.count, 1)
        XCTAssertEqual(flows[0].webSocketMessages.map(\.textPreview), (0..<10).map(String.init))
        XCTAssertEqual(flows[0].webSocketMessagesDropped, 0)
        XCTAssertNotNil(flows[0].completedAt)
    }

    func testOldestRequestsAreDropped() async throws {
        let limits = CaptureWriter.Limits(segmentRequests: 10, maxRequests: 30)
        let writer = CaptureWriter(root: root, limits: limits), reader = CaptureReader(root: root)
        for i in 0..<45 {
            let flow = makeFlow("/\(i)")
            finish(flow)
            writer.save(flow, isFinished: true)
            if i == 20 { writer.flush(); _ = await reader.poll() }
        }
        writer.flush()
        let flows = try await unwrap(reader.poll())
        XCTAssertEqual(flows.map(\.path), (20..<45).map { "/\($0)" })
    }

    func testSizeLimitDropsOldest() async throws {
        let writer = CaptureWriter(root: root, limits: .init(maxBytes: 1_000_000))
        for i in 0..<40 {
            let flow = makeFlow("/\(i)")
            finish(flow, body: Data(repeating: 1, count: 50_000))
            writer.save(flow, isFinished: true)
        }
        writer.flush()
        let total = CaptureFiles.segments(in: root).reduce(0) { $0 + CaptureFiles.size(of: $1) }
        XCTAssertLessThanOrEqual(total, 1_000_000)
        let flows = try await unwrap(CaptureReader(root: root).poll())
        XCTAssertEqual(flows.last?.path, "/39")
        XCTAssertGreaterThan(flows.count, 10)
        XCTAssertEqual(flows.map(\.path), (40 - flows.count..<40).map { "/\($0)" })
    }

    func testContinuesAfterRestart() async throws {
        for i in 0..<3 {
            let writer = CaptureWriter(root: root)
            let flow = makeFlow("/\(i)", request: Data("body \(i)".utf8))
            writer.save(flow, isFinished: true)
            writer.flush()
        }
        XCTAssertEqual(CaptureFiles.segments(in: root).count, 1)
        let flows = try await unwrap(CaptureReader(root: root).poll())
        XCTAssertEqual(flows.map(\.requestBody), (0..<3).map { Data("body \($0)".utf8) })
    }

    func testClearKeepsWhatCameAfter() async throws {
        let writer = CaptureWriter(root: root), reader = CaptureReader(root: root)
        writer.save(makeFlow("/old"), isFinished: true)
        writer.flush()
        _ = await reader.poll()
        let new = makeFlow("/new")
        await reader.clear {
            writer.clear()
            writer.save(new, isFinished: true)
            writer.flush()
        }
        let flows = try await unwrap(reader.poll())
        XCTAssertEqual(flows.map(\.path), ["/new"])
    }

    func testPausedRecordingOnlyFinishesKnownRequests() async throws {
        let recording = LockedFlag(true)
        let writer = CaptureWriter(root: root, isRecording: recording)
        let known = makeFlow("/known")
        writer.save(known)
        writer.flush()
        recording.value = false
        writer.save(makeFlow("/ignored"), isFinished: true)
        finish(known)
        writer.save(known, isFinished: true)
        writer.flush()
        let flows = try await unwrap(CaptureReader(root: root).poll())
        XCTAssertEqual(flows.map(\.path), ["/known"])
        XCTAssertEqual(flows[0].statusCode, 200)
    }

    func testBrokenLineIsSkippedAndPartialLineWaits() async throws {
        let writer = CaptureWriter(root: root)
        writer.save(makeFlow("/a"), isFinished: true)
        writer.flush()
        let index = try XCTUnwrap(CaptureFiles.segments(in: root).first).appendingPathComponent(CaptureFiles.index)
        let whole = try Data(contentsOf: index)
        try (Data("{broken\n".utf8) + whole.dropLast(5)).write(to: index)
        let reader = CaptureReader(root: root)
        let early = await reader.poll()
        XCTAssertNil(early)
        try (Data("{broken\n".utf8) + whole).write(to: index)
        let flows = try await unwrap(reader.poll())
        XCTAssertEqual(flows.map(\.path), ["/a"])
    }

    private func unwrap<T>(_ value: T?) throws -> T { try XCTUnwrap(value) }
}
