import Foundation
import WeaverCore

/// Where a request-list search looks.
public enum FlowSearchScope: String, CaseIterable, Identifiable, Sendable {
    /// URL, method, status code, gRPC status and GraphQL operation names.
    case url = "URL"
    /// Request and response header names and values, and trailers.
    case headers = "Headers"
    /// Request and response bodies (as UTF-8 text).
    case body = "Body"
    /// All of the above.
    case all = "All"

    public var id: Self { self }

    /// Body searches decode every body, so callers should run them off the
    /// main thread.
    public var isExpensive: Bool { self == .body || self == .all }
}

/// Case-insensitive search across captured requests.
public enum FlowSearch {

    public static func matches(_ flow: Flow, query: String, scope: FlowSearchScope) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        switch scope {
        case .url: return matchesURL(flow, query)
        case .headers: return matchesHeaders(flow, query)
        case .body: return matchesBody(flow, query)
        case .all: return matchesURL(flow, query) || matchesHeaders(flow, query) || matchesBody(flow, query)
        }
    }

    /// IDs of `flows` that match, preserving nothing but membership.
    public static func matchingIDs(_ flows: [Flow], query: String, scope: FlowSearchScope) -> Set<Flow.ID> {
        Set(flows.lazy.filter { matches($0, query: query, scope: scope) }.map(\.id))
    }

    private static func contains(_ haystack: String, _ query: String) -> Bool {
        haystack.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func matchesURL(_ flow: Flow, _ query: String) -> Bool {
        contains(flow.url.absoluteString, query)
            || contains(flow.url.absoluteString.removingPercentEncoding ?? "", query)
            || contains(flow.method, query)
            || flow.statusCode.map { contains(String($0), query) } ?? false
            || flow.grpcStatus.map { contains($0.name, query) } ?? false
            || (flow.graphQL?.operations.contains { contains($0.title, query) } ?? false)
    }

    private static func matchesHeaders(_ flow: Flow, _ query: String) -> Bool {
        (flow.requestHeaders + flow.responseHeaders + flow.responseTrailers).contains {
            contains($0.name, query) || contains($0.value, query)
        }
    }

    private static func matchesBody(_ flow: Flow, _ query: String) -> Bool {
        // gRPC messages as shown, since compressed ones hold no readable text.
        [flow.grpcRequest?.json ?? flow.displayRequestBody,
         flow.grpcResponse?.json ?? flow.displayResponseBody].contains { data in
            guard let data, !data.isEmpty else { return false }
            return contains(String(decoding: data, as: UTF8.self), query)
        } || flow.webSocketMessages.contains { contains(String(decoding: $0.displayPayload, as: UTF8.self), query) }
    }
}
