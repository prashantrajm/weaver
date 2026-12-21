import Foundation
import WeaverCore
import InspectorKit

extension WeaverTools {
    static let defaultWaitSeconds = 30
    static let maxWaitSeconds = 120

    static func resend(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(
            name: "resend_request", title: "Resend request",
            description: """
                Send a captured request again, optionally changed, and return the reply. The new \
                request is listed in Weaver as a replay. A changed URL must keep the original \
                scheme, host and port. Credentials the user hid are sent as captured. Only works \
                when the user has turned on Allow assistants to take actions.
                """,
            inputSchema: schema([
                "id": prop("string", "The request id from list_requests."),
                "method": prop("string", "A different HTTP method."),
                "url": prop("string", "A different URL on the same scheme, host and port, e.g. another path or query."),
                "set_headers": .object([
                    "type": .string("object"),
                    "additionalProperties": .object(["type": .string("string")]),
                    "description": .string("Headers to add or replace, by name."),
                ]),
                "remove_headers": .object([
                    "type": .string("array"), "items": .object(["type": .string("string")]),
                    "description": .string("Header names to leave out."),
                ]),
                "body": prop("string", "A different request body, as text. Pass an empty string to send none."),
                "max_body_chars": prop("integer", "Longest response body text to return. Default \(defaultBodyChars), at most \(maxBodyChars)."),
                "wait_seconds": prop("integer", "How long to wait for the reply. Default \(defaultWaitSeconds), at most \(maxWaitSeconds)."),
            ], required: ["id"]),
            readOnly: false, destructive: true) { [weak source] arguments in
            guard let source else { return .failure("Weaver is closing.") }
            guard source.mcpAllowsSending else {
                return .failure(actionsOff)
            }
            let original = try find(arguments, in: source.mcpFlows)
            let request = try ResendRequest(original: original, arguments: arguments,
                                            hidesCredentials: source.mcpHidesCredentials).validated()
            let sent = source.mcpSend(request)

            let wait = clamp(arguments["wait_seconds"]?.int, default: defaultWaitSeconds, max: maxWaitSeconds)
            let deadline = Date().addingTimeInterval(TimeInterval(wait))
            while sent.completedAt == nil, sent.error == nil, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            let limit = clamp(arguments["max_body_chars"]?.int, default: defaultBodyChars, max: maxBodyChars)
            var result = detail(sent, bodies: true, limit: limit, hide: source.mcpHidesCredentials).objectMembers
            result["originalId"] = .string(original.id.uuidString)
            if sent.completedAt == nil, sent.error == nil {
                result["inFlight"] = .bool(true)
            }
            return .json(.object(result))
        }
    }
}

/// A captured request with an assistant's changes applied.
struct ResendRequest {
    var draft: RequestDraft

    init(original: Flow, arguments: JSON, hidesCredentials: Bool) throws {
        guard original.canResend else {
            throw MCPArgumentError("Request \(original.id) can't be resent: it wasn't decrypted, was blocked, or is a WebSocket or gRPC call.")
        }
        draft = RequestDraft(flow: original)

        if let method = arguments["method"]?.string { draft.method = method }
        if let url = arguments["url"]?.string {
            guard let changed = URL(string: url.trimmingCharacters(in: .whitespaces)),
                  Self.origin(changed) == Self.origin(original.url) else {
                throw MCPArgumentError("The URL must stay on \(Self.origin(original.url) ?? original.url.absoluteString).")
            }
            draft.url = changed.absoluteString
        }
        if let names = arguments["remove_headers"]?.array {
            let remove = Set(names.compactMap { $0.string?.lowercased() })
            draft.headers.removeAll { remove.contains($0.name.lowercased()) }
        }
        if case .object(let headers) = arguments["set_headers"] ?? .null {
            for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
                guard let value = value.string else { throw MCPArgumentError("Header \(name) needs a string value.") }
                // The assistant copied back a value it was never shown.
                if hidesCredentials, value == Credentials.placeholder { continue }
                draft.setHeader(name, value)
            }
        }
        if let body = arguments["body"]?.string {
            draft.body = body.isEmpty ? .none : .text(body)
        } else if draft.bodyIsIncomplete {
            throw MCPArgumentError("Weaver didn't capture all of this request's body, so it can't be sent unchanged. Pass a body.")
        }
    }

    func validated() throws -> ValidatedRequest {
        do {
            return try draft.validated()
        } catch {
            throw MCPArgumentError(error.localizedDescription)
        }
    }

    /// scheme://host:port, with the scheme's default port filled in.
    static func origin(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }
}
