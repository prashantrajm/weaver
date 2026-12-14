import XCTest
import Compression
@testable import WeaverCore
@testable import InspectorKit

final class ContentDecodingTests: XCTestCase {
    private let json = #"{"data":{"user":{"name":"Ada","tags":["a","b"]}}}"#
    // Made with Python's gzip/zlib modules from `json`.
    private let gzipped = Data(base64Encoded: "H4sIAAAAAAAA/6tWSkksSVSyqlYqLU4tAtF5ibmpSlZKjimJSjpKJYnpxUpW0UogdpJSbG1tLQAKz4tnMQAAAA==")!
    private let zlibWrapped = Data(base64Encoded: "eJyrVkpJLElUsqpWKi1OLQLReYm5qUpWSo4piUo6SiWJ6cVKVtFKIHaSUmxtbS0AgzgPLw==")!
    private let rawDeflate = Data(base64Encoded: "q1ZKSSxJVLKqViotTi0C0XmJualKVkqOKYlKOkolienFSlbRSiB2klJsbW0tAA==")!

    private func text(_ body: DecodedBody?) -> String? { body.map { String(decoding: $0.data, as: UTF8.self) } }

    /// A gzip member around Foundation's raw-deflate output (the decoder
    /// doesn't check the CRC, so it's left zero).
    private func gzip(_ data: Data) throws -> Data {
        var out = Data([0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0xFF])
        out.append(try (data as NSData).compressed(using: .zlib) as Data)
        out.append(contentsOf: [0, 0, 0, 0])
        let size = UInt32(truncatingIfNeeded: data.count)
        out.append(contentsOf: (0..<4).map { UInt8(truncatingIfNeeded: size >> (8 * $0)) })
        return out
    }

    func testGzip() {
        let decoded = ContentDecoding.decode(gzipped, contentEncoding: "gzip")
        XCTAssertEqual(text(decoded), json)
        XCTAssertEqual(decoded?.encodings, ["gzip"])
        XCTAssertEqual(decoded?.isComplete, true)
    }

    func testGzipWithoutHeaderIsSniffed() {
        // Some APIs gzip the body themselves and label it application/json.
        XCTAssertEqual(text(ContentDecoding.decode(gzipped, contentEncoding: nil)), json)
    }

    func testDeflateZlibWrappedAndRaw() {
        XCTAssertEqual(text(ContentDecoding.decode(zlibWrapped, contentEncoding: "deflate")), json)
        XCTAssertEqual(text(ContentDecoding.decode(rawDeflate, contentEncoding: "Deflate")), json)
    }

    func testBrotli() throws {
        let input = [UInt8](Data(json.utf8))
        var output = [UInt8](repeating: 0, count: 1024)
        let count = compression_encode_buffer(&output, output.count, input, input.count, nil, COMPRESSION_BROTLI)
        try XCTSkipIf(count == 0, "Brotli encoding unavailable on this OS")
        XCTAssertEqual(text(ContentDecoding.decode(Data(output[0..<count]), contentEncoding: "br")), json)
    }

    func testChainedEncodingsAreUndoneInReverse() throws {
        let twice = try gzip(gzipped)    // gzip applied, then gzip again
        let decoded = ContentDecoding.decode(twice, contentEncoding: "gzip, gzip")
        XCTAssertEqual(text(decoded), json)
        XCTAssertEqual(decoded?.encodings, ["gzip", "gzip"])
    }

    func testTruncatedBodyDecodesItsStart() throws {
        let original = Data((0..<3000).map { "line \($0)\n" }.joined().utf8)
        let full = try gzip(original)
        XCTAssertEqual(ContentDecoding.decode(full, contentEncoding: "gzip")?.data, original)

        let partial = try XCTUnwrap(ContentDecoding.decode(full.prefix(full.count / 2), contentEncoding: "gzip"))
        XCTAssertFalse(partial.isComplete)
        XCTAssertFalse(partial.data.isEmpty)
        XCTAssertTrue(original.starts(with: partial.data))
    }

    func testNothingToDecode() {
        let plain = Data(json.utf8)
        XCTAssertNil(ContentDecoding.decode(plain, contentEncoding: nil))
        XCTAssertNil(ContentDecoding.decode(plain, contentEncoding: "identity"))
        // Header says gzip but the bytes were already decoded upstream.
        XCTAssertNil(ContentDecoding.decode(plain, contentEncoding: "gzip"))
        XCTAssertNil(ContentDecoding.decode(gzipped, contentEncoding: "zstd"), "unsupported, shown as sent")
        XCTAssertNil(ContentDecoding.decode(nil, contentEncoding: "gzip"))
    }

    func testFlowShowsDecodedBodiesEverywhere() {
        let flow = Flow(method: "POST", url: URL(string: "https://api.x.com/graphql")!, scheme: "https",
                        host: "api.x.com", path: "/graphql", isTLS: true)
        flow.responseHeaders = [HTTPHeader(name: "Content-Type", value: "application/json"),
                                HTTPHeader(name: "Content-Encoding", value: "gzip")]
        flow.responseBody = gzipped
        XCTAssertEqual(flow.responseBody, gzipped, "the captured wire bytes are kept")
        XCTAssertEqual(flow.displayResponseBody.map { String(decoding: $0, as: UTF8.self) }, json)
        XCTAssertTrue(FlowSearch.matches(flow, query: "Ada", scope: .body))
        XCTAssertEqual(FlowPresentation.decodingNote(flow.decodedResponseBody!, encodedSize: flow.responseSize),
                       "gzip · \(gzipped.count) B → \(json.utf8.count) B")
        let har = HARDocument.buildHAR(flows: [flow])
        let entry = (har["log"] as? [String: Any])?["entries"] as? [[String: Any]]
        let content = (entry?.first?["response"] as? [String: Any])?["content"] as? [String: Any]
        XCTAssertEqual(content?["text"] as? String, json)
    }

    func testGzippedWebSocketPayload() {
        let message = WebSocketMessage(direction: .received, kind: .binary, payload: gzipped)
        XCTAssertEqual(String(decoding: message.displayPayload, as: UTF8.self), json)
        XCTAssertEqual(WebSocketPresentation.contentType(message), "application/json")
        XCTAssertTrue(WebSocketPresentation.preview(message).hasPrefix(#"{"data""#))
    }
}
