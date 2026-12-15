import XCTest
@testable import WeaverCore

/// Framing, schema-less protobuf decoding, and status parsing.
final class GRPCTests: XCTestCase {

    private func frame(_ payload: [UInt8], flag: UInt8 = 0) -> Data {
        let n = UInt32(payload.count)
        return Data([flag, UInt8(n >> 24), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] + payload)
    }

    private func field(_ number: UInt8, _ bytes: [UInt8]) -> [UInt8] {
        [number << 3 | 2, UInt8(bytes.count)] + bytes
    }

    private func json(_ bytes: [UInt8]) -> String? { ProtobufWire.decode(Data(bytes))?.compact() }

    // MARK: - Protobuf

    func testScalarFields() {
        XCTAssertEqual(json([0x08, 0x96, 0x01]), #"{"1":150}"#)
        XCTAssertEqual(json([0x08] + [UInt8](repeating: 0xFF, count: 9) + [0x01]), #"{"1":-1}"#)
        XCTAssertEqual(json([0x11] + withUnsafeBytes(of: (1.5).bitPattern.littleEndian, Array.init)), #"{"2":1.5}"#)
        XCTAssertEqual(json([0x1D] + withUnsafeBytes(of: Float(2.25).bitPattern.littleEndian, Array.init)), #"{"3":2.25}"#)
        XCTAssertEqual(json([0x11, 7, 0, 0, 0, 0, 0, 0, 0]), #"{"2":7}"#, "a fixed64 integer isn't shown as a tiny double")
    }

    func testStringsNestedMessagesAndBytes() {
        XCTAssertEqual(json(field(1, Array("hello".utf8))), #"{"1":"hello"}"#)
        XCTAssertEqual(json(field(2, field(1, Array("héllo".utf8)) + [0x10, 5])), #"{"2":{"1":"héllo","2":5}}"#)
        XCTAssertEqual(json(field(3, [0xFF, 0x00])), #"{"3":"0xff00"}"#)
        XCTAssertEqual(json(field(4, [])), #"{"4":""}"#)
        XCTAssertEqual(json([]), "{}")
    }

    func testTextThatParsesAsAMessageStaysText() {
        // "Maria" is also a valid fixed32 field, "he" a varint field.
        XCTAssertEqual(json(field(1, Array("Maria".utf8))), #"{"1":"Maria"}"#)
        XCTAssertEqual(json(field(1, Array("he".utf8))), #"{"1":"he"}"#)
    }

    func testNestedMessageOfPrintableBytesIsNotText() {
        // Tag 0x0A is a newline and length 0x20 a space: all "printable".
        let name = String(repeating: "x", count: 32)
        XCTAssertEqual(json(field(1, field(1, Array(name.utf8)))), #"{"1":{"1":"\#(name)"}}"#)
    }

    func testRepeatedFieldsBecomeAnArrayInWireOrder() {
        XCTAssertEqual(json(field(2, Array("ab".utf8)) + [0x08, 1] + field(2, Array("cd".utf8))),
                       #"{"2":["ab","cd"],"1":1}"#)
    }

    func testMalformedInputIsRejected() {
        XCTAssertNil(json([0x0A, 0x05, 0x01]))                                   // length past the end
        XCTAssertNil(json([0x00, 0x01]))                                         // field number 0
        XCTAssertNil(json([0x08]))                                               // missing value
        XCTAssertNil(json([0x08] + [UInt8](repeating: 0xFF, count: 12)))         // overlong varint
        XCTAssertNil(json([0x0A] + [UInt8](repeating: 0xFF, count: 9) + [0x01])) // length UInt64.max
        XCTAssertNil(json([0x0B, 0x0C]))                                         // group
    }

    func testDeepNestingIsBounded() {
        // 5-byte varint lengths keep the nesting cheap to build.
        var bytes: [UInt8] = [0x08, 1]
        for _ in 0..<5_000 {
            var n = bytes.count
            var length: [UInt8] = []
            repeat { length.append(UInt8(n & 0x7F) | (n > 0x7F ? 0x80 : 0)); n >>= 7 } while n > 0
            bytes = [0x0A] + length + bytes
        }
        XCTAssertNotNil(json(bytes))
    }

    // MARK: - Bodies

    func testContentTypes() {
        for type in ["application/grpc", "application/grpc+proto", "Application/gRPC; charset=utf-8",
                     "application/grpc-web", "application/grpc-web-text+proto"] {
            XCTAssertTrue(GRPC.isGRPC(type), type)
        }
        for type in ["application/json", "application/grpcfoo", "text/html", nil] { XCTAssertFalse(GRPC.isGRPC(type)) }
        XCTAssertTrue(GRPC.isNativeGRPC("application/grpc+proto"))
        XCTAssertFalse(GRPC.isNativeGRPC("application/grpc-web+proto"))
    }

    func testUnaryBodyIsTheMessageAndStreamIsAnArray() throws {
        let one = frame(field(1, Array("a".utf8)))
        let unary = try XCTUnwrap(GRPC.decode(one, contentType: "application/grpc", encoding: nil))
        XCTAssertEqual(try JSONValue.parse(unary.json).compact(), #"{"1":"a"}"#)
        XCTAssertTrue(unary.isComplete)

        let stream = try XCTUnwrap(GRPC.decode(one + frame([]), contentType: "application/grpc", encoding: nil))
        XCTAssertEqual(stream.messages.count, 2)
        XCTAssertEqual(try JSONValue.parse(stream.json).compact(), #"[{"1":"a"},{}]"#)
    }

    func testPartialLastMessage() throws {
        let body = try XCTUnwrap(GRPC.decode(frame([0x08, 1]) + frame([0x08, 2]).dropLast(),
                                             contentType: "application/grpc", encoding: nil))
        XCTAssertEqual(body.messages.count, 1)
        XCTAssertFalse(body.isComplete)
    }

    func testCompressedMessage() throws {
        // gzip of 0A 14 "compressed grpc text"
        let payload = field(1, Array("compressed grpc text".utf8))
        let compressed = try gzip(payload)
        let body = try XCTUnwrap(GRPC.decode(frame(compressed, flag: 1), contentType: "application/grpc", encoding: "gzip"))
        XCTAssertTrue(body.messages[0].isCompressed)
        XCTAssertEqual(body.messages[0].value.compact(), #"{"1":"compressed grpc text"}"#)

        let unknown = try XCTUnwrap(GRPC.decode(frame([1, 2], flag: 1), contentType: "application/grpc", encoding: "zstd"))
        XCTAssertFalse(unknown.messages[0].isDecoded)
        XCTAssertEqual(unknown.messages[0].value, .string("0x0102"))
    }

    /// Stored (uncompressed) deflate block in a gzip wrapper.
    private func gzip(_ bytes: [UInt8]) throws -> [UInt8] {
        let n = UInt16(bytes.count)
        return [0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3, 1, UInt8(n & 255), UInt8(n >> 8), UInt8(~n & 255), UInt8(~n >> 8)]
            + bytes + [0, 0, 0, 0] + [UInt8(n & 255), UInt8(n >> 8), 0, 0]
    }

    func testJSONCodec() throws {
        let body = try XCTUnwrap(GRPC.decode(frame(Array(#"{"b":1,"a":2}"#.utf8)), contentType: "application/grpc+json", encoding: nil))
        XCTAssertFalse(body.isProtobuf)
        XCTAssertEqual(body.messages[0].value.compact(), #"{"b":1,"a":2}"#)
    }

    func testWebTrailersAndSeparatelyPaddedBase64() throws {
        let message = frame([0x08, 1])
        let trailers = frame(Array("grpc-status: 5\r\ngrpc-message: no%20such\r\n".utf8), flag: 0x80)
        for (type, data) in [
            ("application/grpc-web+proto", message + trailers),
            ("application/grpc-web-text", Data((message.base64EncodedString() + trailers.base64EncodedString()).utf8)),
        ] {
            let body = try XCTUnwrap(GRPC.decode(data, contentType: type, encoding: nil))
            XCTAssertEqual(body.messages.count, 1, type)
            XCTAssertTrue(body.isComplete, type)
            XCTAssertEqual(GRPC.status(in: body.trailers), GRPCStatus(code: 5, message: "no such"), type)
        }
    }

    func testStatus() {
        XCTAssertNil(GRPC.status(in: []))
        XCTAssertEqual(GRPC.status(in: [.init(name: "Grpc-Status", value: "0")])?.name, "OK")
        XCTAssertEqual(GRPC.status(in: [.init(name: "grpc-status", value: "16")])?.name, "UNAUTHENTICATED")
        XCTAssertEqual(GRPC.status(in: [.init(name: "grpc-status", value: "99")])?.name, "CODE 99")
    }

    // MARK: - Flow

    private func flow(trailers: [HTTPHeader]) -> Flow {
        let flow = Flow(method: "POST", url: URL(string: "https://a.com/pkg.Users/Get")!, scheme: "https", host: "a.com",
                        path: "/pkg.Users/Get", requestHeaders: [.init(name: "content-type", value: "application/grpc+json")],
                        requestBody: frame(Array("{}".utf8)), isTLS: true)
        flow.responseHeaders = [.init(name: "content-type", value: "application/grpc")]
        flow.responseBody = frame(field(1, Array("needle".utf8)))
        flow.responseTrailers = trailers
        return flow
    }

    func testFlowClassificationAndSharedRecordKeepTrailers() throws {
        let original = flow(trailers: [.init(name: "grpc-status", value: "7")])
        let data = try JSONEncoder().encode(SharedFlowRecord(from: original))
        let restored = try JSONDecoder().decode(SharedFlowRecord.self, from: data).toFlow()
        XCTAssertEqual(restored.kind, .grpc)
        XCTAssertEqual(restored.grpcStatus?.name, "PERMISSION_DENIED")
        XCTAssertEqual(restored.grpcResponse?.messages.count, 1)
    }

    func testStreamingBodyIsDecodedAgainAsItGrows() {
        let flow = flow(trailers: [])
        XCTAssertEqual(flow.grpcResponse?.messages.count, 1)
        flow.responseBody = flow.responseBody! + frame([0x08, 1])
        XCTAssertEqual(flow.grpcResponse?.messages.count, 2)
        XCTAssertNil(flow.grpcStatus)
    }
}
