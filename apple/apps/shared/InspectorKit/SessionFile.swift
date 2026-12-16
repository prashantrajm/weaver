import Foundation
import WeaverCore

/// A saved session or HAR file opened for viewing. Its flows get new IDs, so
/// they never clash with the live list (or with the same file opened twice).
public struct CaptureSession: Sendable {
    public let name: String
    public var flows: [Flow]
    public let marks: [Flow.ID: FlowMark]
    /// Entries that couldn't be read and were left out.
    public let skipped: Int
}

/// Reads and writes capture sessions.
///
/// Weaver's own format keeps everything: bodies exactly as captured, WebSocket
/// messages, the client app, and marks. HAR, for exchange with other tools,
/// holds only what that format has room for (see `HARImport`).
public enum SessionFile {
    public static let fileExtension = "weaversession"

    public enum Failure: LocalizedError, Equatable {
        case notASession
        case newerVersion
        case empty

        public var errorDescription: String? {
            switch self {
            case .notASession: return "This isn't a Weaver session or a HAR file."
            case .newerVersion: return "This session was saved by a newer version of Weaver."
            case .empty: return "There are no readable requests in this file."
            }
        }
    }

    static let format = "weaver-session"
    static let version = 1

    private struct Header: Decodable {
        let format: String?
        let version: Int?
    }

    private struct Document: Codable {
        var format = SessionFile.format
        var version = SessionFile.version
        let savedAt: Date
        let entries: [Entry]
    }

    /// One request with everything a `Flow` holds.
    struct Entry: Codable, Sendable {
        var flow: SharedFlowRecord
        var process: ClientProcess?
        var isReplay: Bool?
        var replayOf: UUID?
        var responseIsDecoded: Bool?
        var mark: FlowMark?

        init(_ flow: Flow, mark: FlowMark? = nil) {
            self.flow = SharedFlowRecord(from: flow, capped: false)
            process = flow.clientProcess
            isReplay = flow.isReplay ? true : nil
            replayOf = flow.replayOf
            responseIsDecoded = flow.responseIsDecoded ? true : nil
            self.mark = mark
        }

        /// The flow, without `replayOf`: it may name a request that is gone.
        func makeFlow(id: Flow.ID) -> Flow {
            var record = self.flow
            record.id = id
            let flow = record.toFlow()
            flow.clientProcess = process
            flow.isReplay = isReplay ?? false
            flow.responseIsDecoded = responseIsDecoded ?? false
            return flow
        }
    }

    public static func encode(_ flows: [Flow], marks: [Flow.ID: FlowMark]) throws -> Data {
        let entries = flows.map { Entry($0, mark: marks[$0.id]) }
        return try JSONEncoder().encode(Document(savedAt: Date(), entries: entries))
    }

    /// Opens a Weaver session or a HAR file, told apart by content.
    public static func open(_ data: Data, name: String) throws -> CaptureSession {
        let data = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Failure.notASession }
        let session: CaptureSession
        if header.format == format {
            guard header.version ?? 0 <= version else { throw Failure.newerVersion }
            guard let document = try? JSONDecoder().decode(Document.self, from: data) else { throw Failure.notASession }
            session = restore(document, name: name)
        } else if let imported = HARImport.session(from: data, name: name) {
            session = imported
        } else {
            throw Failure.notASession
        }
        guard !session.flows.isEmpty else { throw Failure.empty }
        return session
    }

    private static func restore(_ document: Document, name: String) -> CaptureSession {
        let ids = Dictionary(document.entries.map { ($0.flow.id, UUID()) }, uniquingKeysWith: { first, _ in first })
        var marks: [Flow.ID: FlowMark] = [:]
        let flows = document.entries.map { entry in
            let flow = entry.makeFlow(id: ids[entry.flow.id] ?? UUID())
            flow.replayOf = entry.replayOf.flatMap { ids[$0] }
            marks[flow.id] = entry.mark
            return flow
        }
        return CaptureSession(name: name, flows: flows, marks: marks, skipped: 0)
    }
}
