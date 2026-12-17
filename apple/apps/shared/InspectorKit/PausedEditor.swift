import Foundation
import WeaverCore

/// A paused request or response being edited before it goes on. Headers are
/// edited as text, one `Name: value` per line. A body that isn't text is kept
/// as it was and can't be edited.
@MainActor
public final class PausedEditor: ObservableObject, Identifiable {
    public nonisolated let id: BreakpointHit.ID
    public let hit: BreakpointHit
    public var stage: BreakpointStage { hit.stage }

    @Published public var method: String
    @Published public var url: String
    @Published public var statusText: String
    @Published public var headersText: String
    @Published public var bodyText: String
    /// The body isn't UTF-8 text, so it's passed on untouched.
    public let isBinaryBody: Bool
    private let originalBody: Data?

    public init(hit: BreakpointHit) {
        id = hit.id
        self.hit = hit
        method = hit.request.method
        url = hit.request.url
        let headers: [HTTPHeader]
        let body: Data?
        if let response = hit.response {
            statusText = "\(response.statusCode)"
            headers = response.headers
            body = response.body
        } else {
            statusText = ""
            headers = hit.request.headers
            body = hit.request.body
        }
        headersText = Self.text(of: headers)
        originalBody = body
        let text = body.map { String(data: $0, encoding: .utf8) } ?? ""
        isBinaryBody = text == nil
        bodyText = text ?? ""
    }

    public var bodySize: Int { originalBody?.count ?? 0 }

    public var statusCode: Int? {
        Int(statusText.trimmingCharacters(in: .whitespaces)).flatMap { (100...599).contains($0) ? $0 : nil }
    }

    public var canResume: Bool {
        switch stage {
        case .request: !method.trimmingCharacters(in: .whitespaces).isEmpty && URL(string: trimmedURL)?.host != nil
        case .response: statusCode != nil
        }
    }

    private var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The hit as edited.
    public var edited: BreakpointHit {
        var hit = self.hit
        let headers = Self.headers(from: headersText)
        let body = isBinaryBody ? originalBody : (bodyText.isEmpty ? nil : Data(bodyText.utf8))
        switch stage {
        case .request:
            hit.request.method = method.trimmingCharacters(in: .whitespaces).uppercased()
            hit.request.url = trimmedURL
            hit.request.headers = headers
            hit.request.body = body
        case .response:
            hit.response?.statusCode = statusCode ?? self.hit.response?.statusCode ?? 200
            hit.response?.headers = headers
            hit.response?.body = body
        }
        return hit
    }

    public var isEdited: Bool { edited != hit }

    /// Put back what was paused.
    public func revert() {
        let fresh = PausedEditor(hit: hit)
        method = fresh.method
        url = fresh.url
        statusText = fresh.statusText
        headersText = fresh.headersText
        bodyText = fresh.bodyText
    }

    /// Format JSON in the body, when it is JSON.
    public func prettyPrintBody() {
        guard let data = bodyText.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let pretty = try? JSONSerialization.data(withJSONObject: object,
                                                       options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: pretty, encoding: .utf8) else { return }
        bodyText = text
    }

    static func text(of headers: [HTTPHeader]) -> String {
        headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
    }

    /// Lines without a colon or a name are skipped.
    static func headers(from text: String) -> [HTTPHeader] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return HTTPHeader(name: name, value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
    }
}
