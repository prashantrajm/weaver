import Foundation

/// An editable copy of a captured request, used to send it again (as is, or
/// after changing the method, URL, headers or body).
///
/// It holds the request as the client meant it rather than byte for byte:
/// - the body is the decoded one, so `Content-Encoding` is dropped when it
///   was decoded (an edited body is sent unencoded);
/// - headers the HTTP client works out for itself (`Host`, `Content-Length`,
///   hop-by-hop headers, HTTP/2 pseudo-headers) are left out, so `Host`
///   follows the URL when it is edited.
public struct RequestDraft: Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [Header]
    public var body: Body
    /// The captured flow this draft was made from.
    public var sourceFlowID: UUID?
    /// The captured body is shorter than its `Content-Length` (cut off at the
    /// capture size limit), so sending it would send only its start.
    public var bodyIsIncomplete: Bool

    public struct Header: Identifiable, Equatable, Sendable {
        public let id: UUID
        public var name: String
        public var value: String
        /// Disabled headers stay in the editor but aren't sent.
        public var isEnabled: Bool

        public init(id: UUID = UUID(), name: String, value: String, isEnabled: Bool = true) {
            self.id = id
            self.name = name
            self.value = value
            self.isEnabled = isEnabled
        }
    }

    public enum Body: Equatable, Sendable {
        case none
        /// UTF-8 text the user can edit.
        case text(String)
        /// Bytes that aren't UTF-8 text; sent unchanged.
        case binary(Data)

        public var data: Data? {
            switch self {
            case .none: return nil
            case .text(let text): return text.isEmpty ? nil : Data(text.utf8)
            case .binary(let data): return data.isEmpty ? nil : data
            }
        }

        public var isEmpty: Bool { data == nil }
    }

    public init(method: String = "GET", url: String = "", headers: [Header] = [],
                body: Body = .none, sourceFlowID: UUID? = nil, bodyIsIncomplete: Bool = false) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.sourceFlowID = sourceFlowID
        self.bodyIsIncomplete = bodyIsIncomplete
    }

    /// A draft of `flow`'s request, ready to send again unchanged.
    public init(flow: Flow) {
        let decoded = flow.decodedRequestBody
        let bytes = decoded?.data ?? flow.requestBody
        let headers = flow.requestHeaders.filter { header in
            let name = header.name.lowercased()
            if name.hasPrefix(":") || Self.computedHeaders.contains(name) { return false }
            if name == "content-encoding" && decoded != nil { return false }
            return true
        }
        let declaredLength = flow.requestHeaders
            .first { $0.name.lowercased() == "content-length" }
            .flatMap { Int($0.value.trimmingCharacters(in: .whitespaces)) }
        self.init(
            method: flow.method,
            url: flow.url.absoluteString,
            headers: headers.map { Header(name: $0.name, value: $0.value) },
            body: Self.body(from: bytes),
            sourceFlowID: flow.id,
            bodyIsIncomplete: (declaredLength.map { $0 > flow.requestSize } ?? false)
                || decoded?.isComplete == false)
    }

    /// Headers the HTTP client sets itself; never copied into a draft.
    public static let computedHeaders: Set<String> = [
        "host", "content-length", "connection", "proxy-connection", "keep-alive",
        "transfer-encoding", "te", "trailer", "upgrade", "proxy-authorization",
    ]

    /// Methods offered in the editor (any token is accepted).
    public static let commonMethods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    static func body(from data: Data?) -> Body {
        guard let data, !data.isEmpty else { return .none }
        if let text = String(data: data, encoding: .utf8), !text.contains("\0") { return .text(text) }
        return .binary(data)
    }

    // MARK: - Query

    /// The URL's query parameters, decoded. Setting them rewrites the URL's
    /// query (an empty list removes it); does nothing while the URL doesn't
    /// parse. `&`, `=` and `#` in a name or value are percent-encoded so they
    /// stay inside it; `+` is kept as typed.
    public var queryItems: [URLQueryItem] {
        get { URLComponents(string: url)?.queryItems ?? [] }
        set {
            guard var components = URLComponents(string: url) else { return }
            components.percentEncodedQueryItems = newValue.isEmpty ? nil : newValue.map {
                URLQueryItem(name: Self.encodeQueryPart($0.name), value: $0.value.map(Self.encodeQueryPart))
            }
            if let string = components.string { url = string }
        }
    }

    private static let queryPartAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=#")
        return set
    }()

    static func encodeQueryPart(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: queryPartAllowed) ?? part
    }

    /// `url` with a scheme when it was typed without one: http for this
    /// device, https for anything else.
    static func addingScheme(to url: String) -> String {
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, !url.contains("://") else { return url }
        let isLocal = ["localhost", "127.0.0.1", "[::1]"].contains { host in
            url.lowercased().hasPrefix(host) && !(url.dropFirst(host.count).first.map { $0.isLetter || $0 == "." } ?? false)
        }
        return (isLocal ? "http://" : "https://") + url
    }

    public func withScheme() -> RequestDraft {
        var draft = self
        draft.url = Self.addingScheme(to: url)
        return draft
    }

    // MARK: - Header helpers

    /// The first enabled header with this name (case-insensitive).
    public func headerValue(_ name: String) -> String? {
        headers.first { $0.isEnabled && $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// Sets an enabled header, replacing every header with this name.
    public mutating func setHeader(_ name: String, _ value: String) {
        if let index = headers.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            headers[index].value = value
            headers[index].isEnabled = true
            let keep = headers[index].id
            headers.removeAll { $0.id != keep && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        } else {
            headers.append(Header(name: name, value: value))
        }
    }

    // MARK: - Validation

    public enum ValidationError: Error, Equatable, LocalizedError {
        case invalidMethod
        case invalidURL
        case unsupportedScheme(String)
        case missingHost
        case invalidHeaderName(String)
        case invalidHeaderValue(String)

        public var errorDescription: String? {
            switch self {
            case .invalidMethod: return "The method must be a single word, like GET or POST."
            case .invalidURL: return "The URL isn't valid."
            case .unsupportedScheme(let scheme): return "Only http and https URLs can be sent, not \(scheme)."
            case .missingHost: return "The URL needs a host."
            case .invalidHeaderName(let name):
                return name.isEmpty ? "A header has no name." : "“\(name)” isn't a valid header name."
            case .invalidHeaderValue(let name): return "The value of “\(name)” can't contain line breaks."
            }
        }
    }

    /// The request to send: the draft checked and trimmed, with only the
    /// enabled headers. Throws the first problem found.
    public func validated() throws -> ValidatedRequest {
        let method = method.trimmingCharacters(in: .whitespaces).uppercased()
        guard !method.isEmpty, method.unicodeScalars.allSatisfy(Self.isTokenCharacter) else {
            throw ValidationError.invalidMethod
        }
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmedURL),
              let scheme = components.scheme?.lowercased(),
              let parsed = components.url else {
            throw ValidationError.invalidURL
        }
        guard scheme == "http" || scheme == "https" else { throw ValidationError.unsupportedScheme(scheme) }
        guard let host = components.host, !host.isEmpty else { throw ValidationError.missingHost }

        var sent: [HTTPHeader] = []
        for header in headers where header.isEnabled {
            let name = header.name.trimmingCharacters(in: .whitespaces)
            if name.isEmpty && header.value.isEmpty { continue }   // a blank row
            guard !name.isEmpty, name.unicodeScalars.allSatisfy(Self.isTokenCharacter) else {
                throw ValidationError.invalidHeaderName(name)
            }
            guard !header.value.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else {
                throw ValidationError.invalidHeaderValue(name)
            }
            if Self.computedHeaders.contains(name.lowercased()) { continue }
            sent.append(HTTPHeader(name: name, value: header.value.trimmingCharacters(in: .whitespaces)))
        }
        return ValidatedRequest(method: method, url: parsed, host: host, scheme: scheme,
                                headers: sent, body: body.data, sourceFlowID: sourceFlowID)
    }

    /// The first problem with the draft, or nil when it can be sent.
    public var validationError: ValidationError? {
        do { _ = try validated(); return nil } catch let error as ValidationError { return error } catch { return .invalidURL }
    }

    /// RFC 9110 `tchar`.
    static func isTokenCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9": return true
        default: return "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar)
        }
    }
}

/// A checked request, ready to send.
public struct ValidatedRequest: Equatable, Sendable {
    public let method: String
    public let url: URL
    public let host: String
    public let scheme: String
    public let headers: [HTTPHeader]
    public let body: Data?
    public let sourceFlowID: UUID?

    /// A new, in-flight flow for this request, marked as a replay.
    public func makeFlow(startedAt: Date = Date()) -> Flow {
        let flow = Flow(
            startedAt: startedAt,
            method: method,
            url: url,
            scheme: scheme,
            host: host,
            path: url.path.isEmpty ? "/" : url.path,
            requestHeaders: headers,
            requestBody: body,
            isTLS: scheme == "https",
            clientDescription: sourceFlowID == nil ? "Weaver" : "Weaver (replay)")
        flow.replayOf = sourceFlowID
        flow.isReplay = true
        return flow
    }
}
