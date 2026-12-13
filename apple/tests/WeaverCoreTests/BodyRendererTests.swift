import XCTest
@testable import InspectorKit

final class BodyRendererChunkTests: XCTestCase {
    func testSmallTextIsOneChunk() {
        XCTAssertEqual(BodyRenderer.chunks("a\nb\nc"), ["a\nb\nc"])
    }

    func testEmptyTextIsOneEmptyChunk() {
        XCTAssertEqual(BodyRenderer.chunks(""), [""])
    }

    func testSplitsOnLineCountAndRoundTrips() {
        let text = (0..<250).map { "line \($0)" }.joined(separator: "\n")
        let chunks = BodyRenderer.chunks(text, maxLines: 100)
        XCTAssertEqual(chunks.count, 3)
        XCTAssertTrue(chunks.allSatisfy { $0.split(separator: "\n", omittingEmptySubsequences: false).count <= 100 })
        XCTAssertEqual(chunks.joined(separator: "\n"), text)
    }

    func testSplitsOnCharacterBudget() {
        let line = String(repeating: "x", count: 40)
        let text = Array(repeating: line, count: 50).joined(separator: "\n")
        let chunks = BodyRenderer.chunks(text, maxLines: 1_000, maxCharacters: 200)
        XCTAssertTrue(chunks.allSatisfy { $0.replacingOccurrences(of: "\n", with: "").count <= 200 })
        XCTAssertEqual(chunks.joined(separator: "\n"), text)
    }

    func testOverlongSingleLineIsSplit() {
        let minified = String(repeating: "{\"k\":1},", count: 10_000)   // 80k chars, one line
        let chunks = BodyRenderer.chunks(minified, maxCharacters: 3_000)
        XCTAssertGreaterThan(chunks.count, 20)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 3_000 })
        XCTAssertEqual(chunks.joined(), minified)
    }

    /// The case behind the blank Body tab: a ~50 KB JSON response pretty-printed
    /// into thousands of lines must come out as many small chunks.
    func testLargePrettyJSONProducesSmallChunks() throws {
        let items = (0..<300).map { ["id": $0, "name": "Item \($0)", "tags": ["a", "b"]] as [String: Any] }
        let data = try JSONSerialization.data(withJSONObject: ["data": items])
        let text = BodyRenderer.text(data, contentType: "application/json", raw: false)
        let lines = text.split(separator: "\n").count
        XCTAssertGreaterThan(lines, 2_000)
        let chunks = BodyRenderer.chunks(text)
        XCTAssertTrue(chunks.allSatisfy { $0.split(separator: "\n").count <= 60 })
        XCTAssertEqual(chunks.joined(separator: "\n"), text)
    }
}
