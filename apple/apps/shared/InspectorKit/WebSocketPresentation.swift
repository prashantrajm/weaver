import SwiftUI
import WeaverCore

/// Which direction of a WebSocket conversation to show.
public enum WebSocketDirectionFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case sent = "Sent"
    case received = "Received"
    public var id: Self { self }
}

/// Display text for captured WebSocket messages, shared by both apps.
public enum WebSocketPresentation {

    /// Characters of payload shown in a list row.
    public static let previewLength = 240

    /// Messages matching a direction and a case-insensitive text search over
    /// the payload (binary payloads match on their hex bytes).
    public static func filter(_ messages: [WebSocketMessage], direction: WebSocketDirectionFilter,
                              query: String) -> [WebSocketMessage] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return messages.filter { message in
            switch direction {
            case .all: break
            case .sent: if message.direction != .sent { return false }
            case .received: if message.direction != .received { return false }
            }
            guard !query.isEmpty else { return true }
            return searchableText(message).range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// The payload as text for search: UTF-8 for text/close, else hex.
    public static func searchableText(_ message: WebSocketMessage) -> String {
        let payload = message.displayPayload
        if message.kind == .binary, String(data: payload, encoding: .utf8) == nil {
            return payload.prefix(4096).map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        return String(decoding: payload, as: UTF8.self)
    }

    /// One line for a list row: whitespace collapsed, cut to
    /// `previewLength`. Binary shows its first bytes in hex; close frames
    /// their status code and reason.
    public static func preview(_ message: WebSocketMessage) -> String {
        switch message.kind {
        case .close:
            guard let info = closeInfo(message.payload) else { return "Connection closed" }
            return "Close \(info.code)\(info.meaning.map { " · \($0)" } ?? "")"
                + (info.reason.isEmpty ? "" : " — \(info.reason)")
        case .binary:
            let payload = message.displayPayload
            if let text = String(data: payload, encoding: .utf8), isPrintable(text) {
                return oneLine(text)
            }
            let hex = payload.prefix(24).map { String(format: "%02x", $0) }.joined(separator: " ")
            return payload.count > 24 ? hex + " …" : hex
        case .text, .ping, .pong:
            return oneLine(String(decoding: message.displayPayload, as: UTF8.self))
        }
    }

    /// Status code, its RFC 6455 meaning, and the reason of a close frame.
    public static func closeInfo(_ payload: Data) -> (code: Int, meaning: String?, reason: String)? {
        guard payload.count >= 2 else { return nil }
        let bytes = [UInt8](payload)
        let code = Int(bytes[0]) << 8 | Int(bytes[1])
        let reason = String(decoding: bytes[2...], as: UTF8.self)
        return (code, closeMeanings[code], reason)
    }

    static let closeMeanings: [Int: String] = [
        1000: "Normal", 1001: "Going away", 1002: "Protocol error", 1003: "Unsupported data",
        1005: "No status", 1006: "Abnormal", 1007: "Invalid payload", 1008: "Policy violation",
        1009: "Too big", 1010: "Extension required", 1011: "Server error", 1012: "Service restart",
        1013: "Try again later", 1014: "Bad gateway", 1015: "TLS failure",
    ]

    /// Content type to render a message's payload with: JSON when it parses
    /// as JSON, plain text for other text, nil (hex dump) for binary.
    public static func contentType(_ message: WebSocketMessage) -> String? {
        let payload = message.displayPayload
        if BodyRenderer.looksLikeJSON(payload, contentType: nil), (try? JSONValue.parse(payload)) != nil {
            return "application/json"
        }
        if message.kind == .text || message.kind == .close { return "text/plain" }
        if let text = String(data: payload, encoding: .utf8), isPrintable(text) { return "text/plain" }
        return "application/octet-stream"
    }

    /// Time since the connection opened, for a message row: "+1.234 s".
    public static func offset(_ message: WebSocketMessage, from start: Date) -> String {
        let seconds = max(0, message.timestamp.timeIntervalSince(start))
        return seconds < 60 ? String(format: "+%.3f s", seconds)
                            : String(format: "+%d:%06.3f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
    }

    /// Wall-clock time with milliseconds: "16:30:45.123".
    public static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
            .secondFraction(.fractional(3)))
    }

    public static func symbol(_ direction: WebSocketMessage.Direction) -> String {
        direction == .sent ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
    }

    public static func color(_ direction: WebSocketMessage.Direction) -> Color {
        direction == .sent ? .blue : .green
    }

    /// "subscribe · subscription OnMessage", "next · #1": a short label for
    /// a GraphQL-over-WebSocket protocol message, nil for anything else.
    public static func graphQLLabel(_ message: WebSocketMessage) -> String? {
        guard let gql = GraphQL.webSocketMessage(message.displayPayload) else { return nil }
        var label = gql.type
        if let operation = gql.operation { label += " · \(operation.title)" }
        if let id = gql.id { label += " · #\(id)" }
        return label
    }

    /// "12 sent · 30 received · 4.1 KB": a connection's message totals.
    public static func summary(_ flow: Flow) -> String {
        let sent = flow.webSocketMessages.lazy.filter { $0.direction == .sent }.count
        let received = flow.webSocketMessages.count - sent
        let bytes = flow.webSocketBytes
        var text = "\(sent) sent · \(received) received · \(FlowPresentation.byteString(bytes.sent + bytes.received))"
        if flow.webSocketMessagesDropped > 0 { text += " · \(flow.webSocketMessagesDropped) older not kept" }
        return text
    }

    private static func oneLine(_ text: String) -> String {
        var result = ""
        var lastWasSpace = false
        for character in text {
            if character.isWhitespace {
                if !lastWasSpace, !result.isEmpty { result.append(" ") }
                lastWasSpace = true
            } else {
                result.append(character)
                lastWasSpace = false
            }
            if result.count >= previewLength { return result + "…" }
        }
        return result
    }

    private static func isPrintable(_ text: String) -> Bool {
        !text.unicodeScalars.contains { $0.value < 0x20 && $0 != "\n" && $0 != "\r" && $0 != "\t" }
    }
}
