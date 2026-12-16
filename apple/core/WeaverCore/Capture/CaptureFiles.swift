import Foundation

/// How captured requests are laid out on disk, shared by the process that
/// captures them (`CaptureWriter`) and the one that shows them
/// (`CaptureReader`).
///
/// Requests are stored in segments, one directory each, named so they sort by
/// age. A segment holds two append-only files:
///
/// - `index.jsonl`: one JSON line per change. A request's last line wins.
/// - `bodies.bin`: raw body bytes; index lines point into it.
///
/// A body relayed in pieces gets a file of its own once it is large, named
/// after the request (`ownFile`).
///
/// Nothing is ever rewritten, so saving a request costs the same however many
/// are stored, and old ones are dropped by deleting the oldest segment.
enum CaptureFiles {
    static let index = "index.jsonl"
    static let bodies = "bodies.bin"

    /// Segment directories under `root`, oldest first.
    static func segments(in root: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { $0.allSatisfy(\.isNumber) && !$0.isEmpty }.sorted()
            .map { root.appendingPathComponent($0, isDirectory: true) }
    }

    static func size(of segment: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: segment, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func ownFile(_ part: BodyPart, of request: UUID, in segment: URL) -> URL {
        segment.appendingPathComponent(request.uuidString + (part == .request ? ".request" : ".response"))
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }
}

/// One line of a segment's index.
struct CaptureLine: Codable {
    /// Part of a body in `bodies.bin`.
    struct Span: Codable, Equatable {
        var offset: Int
        var count: Int
    }

    /// Set on a request's first line only, so they can be counted cheaply.
    var new: Bool?
    /// The request without its bodies or WebSocket messages.
    var flow: SharedFlowRecord?
    /// Where its bodies are; nil when it has none. A streaming call's body
    /// arrives in several spans.
    var request: [Span]?
    var response: [Span]?
    /// Sizes of bodies in files of their own.
    var requestFile: Int?
    var responseFile: Int?

    /// An earlier request whose response body, in a file of its own, has
    /// grown to `responseFile` bytes.
    var growing: UUID?

    /// WebSocket messages to add to an earlier request.
    var socket: UUID?
    var messages: [WebSocketMessage]?
}
