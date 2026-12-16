import Foundation
import WeaverCore

/// The events of one event-stream response. Only what arrived since the last
/// `update(_:)` is parsed, off the main thread.
@MainActor
public final class EventStreamModel: ObservableObject {
    @Published public private(set) var events: [ServerSentEvent] = []
    @Published public private(set) var isLoaded = false

    private struct Progress: Sendable {
        var parser = ServerSentEventParser()
        var consumed = 0
    }

    private var flowID: Flow.ID?
    private var progress = Progress()
    private var completed: [ServerSentEvent] = []
    private var pending: Flow?
    private var isReading = false

    public init() {}

    /// Changes when `update(_:)` has something to do.
    public struct Key: Hashable {
        let id: Flow.ID
        let size: Int
        let isFinished: Bool
    }

    public static func key(for flow: Flow) -> Key {
        Key(id: flow.id, size: flow.responseSize, isFinished: flow.completedAt != nil)
    }

    public func update(_ flow: Flow) async {
        pending = flow
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        while let flow = pending {
            pending = nil
            if flow.id != flowID {
                flowID = flow.id
                progress = Progress()
                completed = []
                events = []
                isLoaded = false
            }
            let isFinished = flow.completedAt != nil
            let (result, found, restarted) = await Task.detached(priority: .userInitiated) { [progress] in
                let body = flow.displayResponseBody ?? Data()
                let restarted = body.count < progress.consumed
                var next = restarted ? Progress() : progress
                let found = next.parser.parse(body.dropFirst(next.consumed))
                next.consumed = body.count
                return (next, found, restarted)
            }.value
            progress = result
            completed = restarted ? found : completed + found
            if let pending, pending.id != flow.id { continue }
            events = isFinished ? completed + [progress.parser.unfinished].compactMap { $0 } : completed
            isLoaded = true
        }
    }
}

/// Display text for Server-Sent Events, shared by both apps.
public enum EventStreamPresentation {
    /// Events whose type, ID or data contain `query`, ignoring case.
    public static func filter(_ events: [ServerSentEvent], query: String) -> [ServerSentEvent] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return events }
        return events.filter { event in
            [event.type, event.eventID ?? "", event.data].contains {
                $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    public static func preview(_ event: ServerSentEvent) -> String {
        WebSocketPresentation.oneLine(event.data)
    }

    /// "12 events · 4.1 KB"
    public static func summary(_ events: [ServerSentEvent], of flow: Flow) -> String {
        "\(events.count) event\(events.count == 1 ? "" : "s") · \(FlowPresentation.byteString(flow.responseSize))"
    }

    /// "#3 · 120 B · id 42 · retry 3000 ms"
    public static func metadata(_ event: ServerSentEvent) -> String {
        var parts = ["#\(event.id + 1)", FlowPresentation.byteString(event.data.utf8.count)]
        if let id = event.eventID, !id.isEmpty { parts.append("id \(id)") }
        if let retry = event.retry { parts.append("retry \(retry) ms") }
        if !event.isComplete { parts.append("cut off") }
        return parts.joined(separator: " · ")
    }

    public static func contentType(_ event: ServerSentEvent) -> String {
        let data = Data(event.data.utf8)
        return BodyRenderer.looksLikeJSON(data, contentType: nil) && (try? JSONValue.parse(data)) != nil
            ? "application/json" : "text/plain"
    }
}
