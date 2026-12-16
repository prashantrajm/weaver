import Foundation

/// One event of a `text/event-stream` response.
public struct ServerSentEvent: Identifiable, Equatable, Sendable {
    /// Position in the stream, from 0.
    public let id: Int
    /// The `event` field, or "message" when there was none.
    public let type: String
    public let data: String
    /// The `id` field sent with this event.
    public let eventID: String?
    public let retry: Int?
    /// False when the stream ended before the blank line that closes an
    /// event. Browsers ignore such an event.
    public let isComplete: Bool
}

/// Parses an event stream in pieces, which may split a line or a character.
/// Follows the WHATWG rules, so it finds the same events a browser would.
public struct ServerSentEventParser: Sendable {
    private var line: [UInt8] = []
    private var skipsLineFeed = false
    private var isFirstLine = true
    private var count = 0

    private var type = ""
    private var data: [String] = []
    private var eventID: String?
    private var retry: Int?

    public init() {}

    /// The events completed by `bytes`.
    public mutating func parse(_ bytes: some Sequence<UInt8>) -> [ServerSentEvent] {
        var events: [ServerSentEvent] = []
        for byte in bytes {
            if skipsLineFeed {
                skipsLineFeed = false
                if byte == 0x0A { continue }
            }
            if byte == 0x0A || byte == 0x0D {
                skipsLineFeed = byte == 0x0D
                if let event = endLine() { events.append(event) }
            } else {
                line.append(byte)
            }
        }
        return events
    }

    /// The event left open if the stream ended here.
    public var unfinished: ServerSentEvent? {
        var copy = self
        if !copy.line.isEmpty { _ = copy.endLine() }
        return copy.event(isComplete: false)
    }

    private mutating func endLine() -> ServerSentEvent? {
        if isFirstLine {
            isFirstLine = false
            if line.starts(with: [0xEF, 0xBB, 0xBF]) { line.removeFirst(3) }
        }
        defer { line.removeAll(keepingCapacity: true) }
        guard line.isEmpty else {
            readField()
            return nil
        }
        let event = event(isComplete: true)
        if event != nil { count += 1 }
        type = ""
        data = []
        eventID = nil
        retry = nil
        return event
    }

    private mutating func readField() {
        let colon = line.firstIndex(of: 0x3A) ?? line.endIndex
        var value = line[colon...].dropFirst()
        if value.first == 0x20 { value = value.dropFirst() }
        let text = String(decoding: value, as: UTF8.self)
        switch String(decoding: line[..<colon], as: UTF8.self) {
        case "event": type = text
        case "data": data.append(text)
        case "id" where !value.contains(0): eventID = text
        case "retry" where !value.isEmpty && value.allSatisfy { (0x30...0x39).contains($0) }: retry = Int(text)
        default: break
        }
    }

    private func event(isComplete: Bool) -> ServerSentEvent? {
        guard !data.isEmpty else { return nil }
        return ServerSentEvent(id: count, type: type.isEmpty ? "message" : type,
                               data: data.joined(separator: "\n"), eventID: eventID, retry: retry,
                               isComplete: isComplete)
    }
}
