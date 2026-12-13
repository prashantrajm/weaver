import XCTest
@testable import InspectorKit

/// A 238-byte Rive file with one artboard ("New Artboard"), four state
/// machines and one animation (from the Rive Apple runtime's test assets, MIT).
private let sampleRive = Data(base64Encoded: "UklWRQcA0xIAFwABBwAA+kMIAAD6QwkAADBBCgAADMIEDE5ldyBBcnRib2FyZAASBQIlMTEx/wAUBQAAHzcLQW5pbWF0aW9uIDEANTcEZm91cgA5igEHTGF5ZXIgMQA+AD8AQZcBAwBAAD2VAQAAQZcBAgA1NwV0aHJlZQA5igEHTGF5ZXIgMQBAAD4APwBBlwEDAD2VAQAAQZcBAAA1NwN0d28AOYoBB0xheWVyIDEAPwBBlwEDAD4AQAA9lQEAAEGXAQIANTcDb25lADmKAQdMYXllciAxAD8AQZcBAwBAAD4APZUBAABBlwEBAA==")!

/// `sampleRive` gzip-encoded, with the FNAME header field set.
private let sampleRiveGzip = Data(base64Encoded: "H4sICAAAAAAA/21hY2hpbmVzLnJpdgAL8gxzZWe4LMQgzsDIzsDwy5kDRHAyMBg4cjEw8Bxi4fFLLVdwLCpJyk8sSmEQYmVSNTQ0/M8gwsrAIG/O7ZiXmZtYkpmfp2DIYGrOkpZfWsRg2cXI7pNYmVoEFLNjsGdwnM7IzODAYDuVkQHEZgIqZC3JKEpNRVHpgFALU8kAVMlcUp6Pog6qxg7NROb8vFRs6kDGwtQxMgAAy2xfb+4AAAA=")!

final class RiveDetectionTests: XCTestCase {
    func testParsesHeaderVersionsAndMultiByteFileID() throws {
        let info = try XCTUnwrap(RiveFileInfo(data: sampleRive))
        XCTAssertEqual(info.majorVersion, 7)
        XCTAssertEqual(info.minorVersion, 0)
        XCTAssertEqual(info.fileID, 0x53 | 0x12 << 7)   // LEB128 bytes d3 12
        XCTAssertEqual(info.versionString, "7.0")
    }

    func testRejectsNonRiveAndTruncatedHeaders() {
        XCTAssertNil(RiveFileInfo(data: Data("{\"a\":1}".utf8)))
        XCTAssertNil(RiveFileInfo(data: Data("RIVE".utf8)))           // no versions
        XCTAssertNil(RiveFileInfo(data: Data([0x52, 0x49, 0x56, 0x45, 0x87])))  // unterminated varuint
        XCTAssertFalse(RiveDetector.isRive(nil))
        XCTAssertFalse(RiveDetector.isRive(Data()))
        XCTAssertFalse(RiveDetector.isRive(Data(repeating: 0xFF, count: 64)))
    }

    func testDetectsPlainRiveBody() {
        XCTAssertTrue(RiveDetector.isRive(sampleRive))
        XCTAssertEqual(RiveDetector.riveData(from: sampleRive), sampleRive)
    }

    func testUnwrapsGzipEncodedRiveBody() {
        XCTAssertTrue(RiveDetector.isRive(sampleRiveGzip))
        XCTAssertEqual(RiveDetector.riveData(from: sampleRiveGzip), sampleRive)
    }

    func testGzipOfNonRiveIsNotRive() {
        // gzip of "hello world\n"
        let gzipText = Data(base64Encoded: "H4sIAAAAAAAAA8tIzcnJVyjPL8pJ4QIALTsIrwwAAAA=")!
        XCTAssertEqual(Gzip.inflate(gzipText, limit: 1024), Data("hello world\n".utf8))
        XCTAssertFalse(RiveDetector.isRive(gzipText))
        XCTAssertNil(RiveDetector.riveData(from: gzipText))
    }

    func testInflateStopsAtLimit() {
        XCTAssertEqual(Gzip.inflate(sampleRiveGzip, limit: 4), Data("RIVE".utf8))
    }

    func testTruncatedGzipIsRejected() {
        // As when a body hits the capture size limit.
        XCTAssertNil(RiveDetector.riveData(from: sampleRiveGzip.prefix(sampleRiveGzip.count - 40)))
    }

    func testCorruptGzipFailsSafely() {
        var corrupt = sampleRiveGzip
        corrupt.replaceSubrange(30..<60, with: Data(repeating: 0xFF, count: 30))
        XCTAssertNil(RiveDetector.riveData(from: corrupt))
    }
}

/// Loads the sample through the real Rive runtime (needs Metal, which macOS
/// test hosts have).
@MainActor
final class RivePreviewModelTests: XCTestCase {
    func testLoadsArtboardAndStateMachines() async throws {
        let model = RivePreviewModel(data: sampleRive)
        XCTAssertEqual(model.info?.versionString, "7.0")
        await model.load()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNotNil(model.rive)
        XCTAssertEqual(model.artboardNames, ["New Artboard"])
        XCTAssertEqual(model.selectedArtboard, "New Artboard")
        XCTAssertEqual(model.stateMachineNames.count, 4)
        XCTAssertEqual(model.selectedStateMachine, model.stateMachineNames.first)
        XCTAssertEqual(model.artboardSize, CGSize(width: 500, height: 500))

        let other = try XCTUnwrap(model.stateMachineNames.last)
        await model.selectStateMachine(other)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.selectedStateMachine, other)
    }

    func testJunkFailsWithAMessage() async {
        let model = RivePreviewModel(data: Data("RIVE".utf8) + Data([7, 0, 1]) + Data(repeating: 0xAB, count: 40))
        await model.load()
        guard case .failed(let message) = model.phase else {
            return XCTFail("expected failure, got \(model.phase)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(model.rive)
    }
}
