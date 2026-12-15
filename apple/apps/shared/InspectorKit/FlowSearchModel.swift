import Foundation
import WeaverCore

/// A request list's search: its text, where it looks, and the results of body
/// searches, which run off the main thread.
///
/// Views call `update(_:)` from a `.task(id: key(for:))`. Results are kept per
/// request, so live traffic only searches what is new or changed.
@MainActor
public final class FlowSearchModel: ObservableObject {
    @Published public var query = ""
    @Published public var scope: FlowSearchScope = .url
    /// A new search hasn't been through every request yet.
    @Published public private(set) var isSearching = false
    @Published private var results: [Flow.ID: Result] = [:]
    /// The search `results` belong to.
    private var searched: Search?

    public init() {}

    private struct Search: Hashable, Sendable {
        let query: String
        let scope: FlowSearchScope
    }

    private struct Result: Sendable {
        let version: Version
        let matches: Bool
    }

    /// Changes when a request's searchable content does.
    private struct Version: Hashable, Sendable {
        let sizes: [Int]

        init(_ flow: Flow) {
            sizes = [flow.requestSize, flow.responseSize, flow.statusCode ?? 0, flow.responseHeaders.count,
                     flow.responseTrailers.count, flow.webSocketMessages.count + flow.webSocketMessagesDropped]
        }
    }

    private static let batchSize = 64

    public var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private var backgroundSearch: Search? {
        trimmedQuery.isEmpty || !scope.isExpensive ? nil : Search(query: trimmedQuery, scope: scope)
    }

    /// Whether `flow` is in the results. Notes count except when only headers
    /// or bodies are searched.
    public func matches(_ flow: Flow, marks: FlowMarks? = nil) -> Bool {
        let query = trimmedQuery
        if query.isEmpty { return true }
        if scope == .url || scope == .all, marks?.noteMatches(flow.id, query: query) == true { return true }
        guard scope.isExpensive else { return FlowSearch.matches(flow, query: query, scope: scope) }
        return results[flow.id]?.matches ?? false
    }

    /// Identifies the work `update(_:)` has to do.
    public func key(for flows: [Flow]) -> Int {
        guard let search = backgroundSearch else { return 0 }
        var hasher = Hasher()
        hasher.combine(search)
        for flow in flows {
            hasher.combine(flow.id)
            hasher.combine(Version(flow))
        }
        return hasher.finalize()
    }

    /// Brings the results of a body search up to date with `flows`.
    public func update(_ flows: [Flow]) async {
        guard let search = backgroundSearch else {
            if !results.isEmpty { results = [:] }
            if isSearching { isSearching = false }
            searched = nil
            return
        }
        if searched != search {
            isSearching = true
            // Wait for a pause in typing. The previous results stay until then.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, backgroundSearch == search else { return }
        }
        var current = searched == search ? results : [:]
        let pending = flows.map { ($0, Version($0)) }.filter { current[$0.0.id]?.version != $0.1 }
        for start in stride(from: 0, to: pending.count, by: Self.batchSize) {
            let batch = Array(pending[start..<min(start + Self.batchSize, pending.count)])
            let found = await Task.detached(priority: .userInitiated) {
                batch.map { flow, version in
                    (flow.id, Result(version: version,
                                     matches: FlowSearch.matches(flow, query: search.query, scope: search.scope)))
                }
            }.value
            guard backgroundSearch == search else { return }
            // Keep the finished batch even if newer traffic cancelled this run;
            // the next one carries on from here.
            if searched == search { current = results }
            current.merge(found) { $1 }
            results = current
            searched = search
            if Task.isCancelled { return }
        }
        if searched != search {
            results = [:]
            searched = search
        }
        if isSearching { isSearching = false }
    }
}
