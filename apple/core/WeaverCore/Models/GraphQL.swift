import Foundation

/// One GraphQL operation found in a request: what it is (`query GetUser`), its
/// document, and its variables, with variable keys kept in the order the
/// client sent them.
public struct GraphQLOperation: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case query, mutation, subscription
    }

    /// nil when the client sent only a persisted-query hash and no document,
    /// so the operation type can't be known.
    public var kind: Kind?
    /// `operationName` if sent, else the name in the document; nil when the
    /// operation is anonymous.
    public var name: String?
    /// The GraphQL document as sent.
    public var query: String?
    public var variables: JSONValue?
    public var extensions: JSONValue?

    public init(kind: Kind?, name: String?, query: String?,
                variables: JSONValue? = nil, extensions: JSONValue? = nil) {
        self.kind = kind
        self.name = name
        self.query = query
        self.variables = variables
        self.extensions = extensions
    }

    /// The Automatic Persisted Query hash, when the client sent one.
    public var persistedQueryHash: String? {
        extensions?["persistedQuery"]?["sha256Hash"]?.stringValue
    }

    /// "query GetUser", "mutation (anonymous)", "persisted GetUser".
    public var title: String {
        let label = name ?? "(anonymous)"
        if let kind { return "\(kind.rawValue) \(label)" }
        return query == nil ? "persisted \(label)" : label
    }
}

/// The GraphQL operations in one HTTP request (more than one for a batch).
public struct GraphQLRequest: Equatable, Sendable {
    public var operations: [GraphQLOperation]
    /// The body was a JSON array of operations.
    public var isBatch: Bool

    public init(operations: [GraphQLOperation], isBatch: Bool) {
        self.operations = operations
        self.isBatch = isBatch
    }

    /// The first operation's title, plus how many more a batch carries.
    public var title: String {
        guard let first = operations.first else { return "GraphQL" }
        return operations.count > 1 ? "\(first.title) +\(operations.count - 1)" : first.title
    }

    /// Every operation name, for search.
    public var names: [String] { operations.compactMap(\.name) }
}

/// One entry of a GraphQL response's `errors` array.
public struct GraphQLResponseError: Equatable, Sendable {
    public var message: String
    /// `path` joined with dots (`user.friends.0.name`), if present.
    public var path: String?
    /// `extensions.code`, if present (`UNAUTHENTICATED`, …).
    public var code: String?
}

/// A message of the GraphQL-over-WebSocket protocols (`graphql-transport-ws`
/// and the older `subscriptions-transport-ws`).
public struct GraphQLWebSocketMessage: Equatable, Sendable {
    /// `subscribe`, `next`, `complete`, `connection_init`, `start`, `data`, …
    public var type: String
    public var id: String?
    /// The operation a `subscribe` / `start` message starts.
    public var operation: GraphQLOperation?
    /// The `payload` of any other message (results, errors, init params).
    public var payload: JSONValue?
}

/// Detection and parsing of GraphQL traffic. Tolerant by design: a body that
/// doesn't look like GraphQL gives nil, never an error.
public enum GraphQL {

    /// Bodies larger than this aren't inspected for GraphQL (the list
    /// classifies every flow, so this must stay cheap).
    static let maxBodySize = 2 * 1024 * 1024

    // MARK: Requests

    /// The GraphQL operations in a request, or nil if it isn't GraphQL.
    ///
    /// Recognizes JSON POST bodies (`{"query", "operationName", "variables"}`,
    /// batches as arrays, Automatic Persisted Queries that carry only a hash),
    /// `application/graphql` bodies, and GET requests with the same fields in
    /// the query string. A `query` that isn't a GraphQL document (a search API
    /// taking `{"query": "shoes"}`) is not mistaken for one.
    public static func request(method: String, url: URL, contentType: String?, body: Data?) -> GraphQLRequest? {
        let ct = (contentType ?? "").lowercased()
        if let body, !body.isEmpty, body.count <= maxBodySize {
            if ct.contains("application/graphql"), !ct.contains("json") {
                guard let text = String(data: body, encoding: .utf8),
                      let op = operation(document: text, operationName: nil, variables: nil, extensions: nil)
                else { return nil }
                return GraphQLRequest(operations: [op], isBatch: false)
            }
            if let request = request(jsonBody: body, url: url) { return request }
        }
        if method.uppercased() == "GET" { return request(queryString: url) }
        return nil
    }

    private static func request(jsonBody body: Data, url: URL) -> GraphQLRequest? {
        // Cheap gate before a full parse: a JSON object/array that mentions
        // one of the GraphQL request fields.
        guard let first = body.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }),
              first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return nil }
        let markers = ["\"query\"", "\"persistedQuery\"", "\"operationName\""]
        guard markers.contains(where: { body.range(of: Data($0.utf8)) != nil }) else { return nil }
        guard let value = try? JSONValue.parse(body) else { return nil }
        let isGraphQLPath = url.path.lowercased().contains("graphql")
        switch value {
        case .object:
            return operation(json: value, isGraphQLPath: isGraphQLPath)
                .map { GraphQLRequest(operations: [$0], isBatch: false) }
        case .array(let elements):
            let ops = elements.compactMap { operation(json: $0, isGraphQLPath: isGraphQLPath) }
            guard !ops.isEmpty, ops.count == elements.count else { return nil }
            return GraphQLRequest(operations: ops, isBatch: true)
        default:
            return nil
        }
    }

    private static func request(queryString url: URL) -> GraphQLRequest? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let variables = item("variables").flatMap { try? JSONValue.parse($0) }
        let extensions = item("extensions").flatMap { try? JSONValue.parse($0) }
        let op: GraphQLOperation?
        if let query = item("query") {
            op = operation(document: query, operationName: item("operationName"),
                           variables: variables, extensions: extensions)
        } else if extensions?["persistedQuery"] != nil {
            op = GraphQLOperation(kind: nil, name: item("operationName"), query: nil,
                                  variables: variables, extensions: extensions)
        } else {
            op = nil
        }
        return op.map { GraphQLRequest(operations: [$0], isBatch: false) }
    }

    /// One operation from a JSON request object (also a WebSocket `subscribe`
    /// payload).
    public static func operation(json value: JSONValue, isGraphQLPath: Bool = false) -> GraphQLOperation? {
        guard case .object = value else { return nil }
        let operationName = value["operationName"]?.stringValue
        let variables = value["variables"].flatMap { $0 == .null ? nil : $0 }
        let extensions = value["extensions"].flatMap { $0 == .null ? nil : $0 }
        if let query = value["query"] {
            guard let text = query.stringValue else { return nil }
            return operation(document: text, operationName: operationName,
                             variables: variables, extensions: extensions)
        }
        // Persisted queries: the client sends a hash (APQ) or a stored
        // document id instead of the document.
        let hasPersistedHash = extensions?["persistedQuery"] != nil
        let hasStoredID = isGraphQLPath && (value["id"] != nil || value["documentId"] != nil
                                            || value["doc_id"] != nil || operationName != nil)
        guard hasPersistedHash || hasStoredID else { return nil }
        return GraphQLOperation(kind: nil, name: operationName, query: nil,
                                variables: variables, extensions: extensions)
    }

    private static func operation(document: String, operationName: String?,
                                  variables: JSONValue?, extensions: JSONValue?) -> GraphQLOperation? {
        guard let definitions = operationDefinitions(in: document), !definitions.isEmpty else { return nil }
        let selected = operationName.flatMap { name in definitions.first { $0.name == name } } ?? definitions[0]
        return GraphQLOperation(kind: selected.kind, name: operationName ?? selected.name,
                                query: document, variables: variables, extensions: extensions)
    }

    // MARK: Documents

    /// The operations a document defines, in order, or nil if the text isn't
    /// a GraphQL executable document (it must start with an operation, a
    /// fragment, or an anonymous `{ … }` selection).
    public static func operationDefinitions(in document: String) -> [(kind: GraphQLOperation.Kind, name: String?)]? {
        let tokens = Lexer.tokens(document)
        var result: [(GraphQLOperation.Kind, String?)] = []
        var depth = 0
        var index = 0
        var sawDefinition = false
        while index < tokens.count {
            let token = tokens[index]
            defer { index += 1 }
            switch token.kind {
            case .comment, .string, .number: continue
            case .punctuator:
                switch token.text {
                case "{", "(", "[":
                    if depth == 0, token.text == "{" {
                        // Anonymous query shorthand.
                        result.append((.query, nil))
                        sawDefinition = true
                    } else if depth == 0, !sawDefinition {
                        return nil
                    }
                    depth += 1
                case "}", ")", "]":
                    depth = max(0, depth - 1)
                default:
                    if depth == 0, !sawDefinition { return nil }
                }
            case .name:
                guard depth == 0 else { continue }
                if let kind = GraphQLOperation.Kind(rawValue: token.text) {
                    let next = tokens[(index + 1)...].first { $0.kind != .comment }
                    let name = next?.kind == .name ? next?.text : nil
                    result.append((kind, name))
                    sawDefinition = true
                    // Skip to this definition's selection set so names in
                    // variable definitions aren't read as definitions.
                    while index + 1 < tokens.count, tokens[index + 1].text != "{" {
                        index += 1
                        if tokens[index].text == "(" {
                            var parens = 1
                            while parens > 0, index + 1 < tokens.count {
                                index += 1
                                if tokens[index].text == "(" { parens += 1 }
                                if tokens[index].text == ")" { parens -= 1 }
                            }
                        }
                    }
                } else if token.text == "fragment" {
                    sawDefinition = true
                    while index + 1 < tokens.count, tokens[index + 1].text != "{" { index += 1 }
                } else if !sawDefinition {
                    return nil
                }
            }
        }
        return sawDefinition ? result : nil
    }

    /// The document re-indented two spaces per level, one field per line.
    /// Works on truncated or slightly malformed input; comments are kept.
    public static func format(_ document: String) -> String {
        Formatter.format(Lexer.tokens(document))
    }

    // MARK: Responses

    /// The `errors` of a GraphQL JSON response; empty when there are none or
    /// the body isn't a GraphQL response.
    public static func responseErrors(_ body: Data?) -> [GraphQLResponseError] {
        guard let body, !body.isEmpty, body.count <= maxBodySize * 4,
              body.range(of: Data("\"errors\"".utf8)) != nil,
              let value = try? JSONValue.parse(body) else { return [] }
        let responses: [JSONValue]
        if case .array(let batch) = value { responses = batch } else { responses = [value] }
        return responses.flatMap { response -> [GraphQLResponseError] in
            guard case .array(let errors)? = response["errors"] else { return [] }
            return errors.map { error in
                let path: String?
                if case .array(let segments)? = error["path"] {
                    path = segments.map { $0.stringValue ?? $0.compact() }.joined(separator: ".")
                } else {
                    path = nil
                }
                return GraphQLResponseError(message: error["message"]?.stringValue ?? error.compact(),
                                            path: path,
                                            code: error["extensions"]?["code"]?.stringValue)
            }
        }
    }

    // MARK: WebSocket

    static let webSocketTypes: Set<String> = [
        // graphql-transport-ws
        "connection_init", "connection_ack", "ping", "pong", "subscribe", "next", "error", "complete",
        // subscriptions-transport-ws
        "start", "data", "stop", "ka", "connection_error", "connection_terminate",
    ]

    /// A GraphQL-over-WebSocket protocol message, or nil if the payload isn't
    /// one.
    public static func webSocketMessage(_ payload: Data) -> GraphQLWebSocketMessage? {
        guard payload.count <= maxBodySize,
              payload.range(of: Data("\"type\"".utf8)) != nil,
              let value = try? JSONValue.parse(payload),
              let type = value["type"]?.stringValue,
              webSocketTypes.contains(type) else { return nil }
        let id = value["id"].flatMap { $0.stringValue ?? $0.compact() }
        let payloadValue = value["payload"]
        var operation: GraphQLOperation?
        if type == "subscribe" || type == "start", let payloadValue {
            operation = self.operation(json: payloadValue)
        }
        return GraphQLWebSocketMessage(type: type, id: id, operation: operation,
                                       payload: operation == nil ? payloadValue : nil)
    }
}

// MARK: - JSONValue access

extension JSONValue {
    /// The value of `key` when this is an object (first occurrence).
    public subscript(key: String) -> JSONValue? {
        guard case .object(let members) = self else { return nil }
        return members.first { $0.key == key }?.value
    }

    /// The string, when this is a JSON string.
    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

// MARK: - Lexer

struct GraphQLToken: Equatable {
    enum Kind: Equatable { case name, punctuator, string, number, comment }
    let kind: Kind
    let text: String
}

private enum Lexer {
    /// Tokens of a GraphQL document. Commas and whitespace are insignificant
    /// in GraphQL, but commas are kept as punctuators so the formatter can
    /// write them inside argument lists.
    static func tokens(_ source: String) -> [GraphQLToken] {
        let bytes = Array(source.utf8)
        var tokens: [GraphQLToken] = []
        var i = 0
        func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
        func isNameStart(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7A || b == 0x5F }
        func isNameByte(_ b: UInt8) -> Bool { isNameStart(b) || (b >= 0x30 && b <= 0x39) }

        while i < bytes.count {
            let b = bytes[i]
            let start = i
            switch b {
            case 0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF:
                i += 1
            case UInt8(ascii: "#"):
                while i < bytes.count, bytes[i] != 0x0A, bytes[i] != 0x0D { i += 1 }
                tokens.append(.init(kind: .comment, text: text(start..<i)))
            case UInt8(ascii: "\""):
                if i + 2 < bytes.count, bytes[i + 1] == 0x22, bytes[i + 2] == 0x22 {
                    // Block string: up to the closing """ (\""" is an escape).
                    i += 3
                    while i < bytes.count {
                        if bytes[i] == 0x5C, i + 3 < bytes.count, bytes[i + 1] == 0x22,
                           bytes[i + 2] == 0x22, bytes[i + 3] == 0x22 { i += 4; continue }
                        if bytes[i] == 0x22, i + 2 < bytes.count, bytes[i + 1] == 0x22, bytes[i + 2] == 0x22 {
                            i += 3
                            break
                        }
                        i += 1
                    }
                } else {
                    i += 1
                    while i < bytes.count, bytes[i] != 0x0A {
                        if bytes[i] == 0x5C { i += 2; continue }
                        i += 1
                        if bytes[i - 1] == 0x22 { break }
                    }
                }
                tokens.append(.init(kind: .string, text: text(start..<min(i, bytes.count))))
                i = min(i, bytes.count)
            case UInt8(ascii: "."):
                if i + 2 < bytes.count, bytes[i + 1] == 0x2E, bytes[i + 2] == 0x2E {
                    i += 3
                    tokens.append(.init(kind: .punctuator, text: "..."))
                } else {
                    i += 1
                }
            case UInt8(ascii: "-"), 0x30...0x39:
                i += 1
                while i < bytes.count, isNameByte(bytes[i]) || bytes[i] == 0x2E
                        || ((bytes[i] == 0x2B || bytes[i] == 0x2D) && (bytes[i - 1] | 0x20) == 0x65) { i += 1 }
                tokens.append(.init(kind: .number, text: text(start..<i)))
            case _ where isNameStart(b):
                while i < bytes.count, isNameByte(bytes[i]) { i += 1 }
                tokens.append(.init(kind: .name, text: text(start..<i)))
            default:
                i += 1
                if b >= 0x21, b < 0x7F {
                    tokens.append(.init(kind: .punctuator, text: text(start..<i)))
                }
            }
        }
        return tokens
    }
}

// MARK: - Formatter

private enum Formatter {
    static func format(_ tokens: [GraphQLToken]) -> String {
        var out = ""
        var indent = 0
        var braces = 0          // selection-set depth
        var parens = 0          // inside arguments / variable definitions
        var inlineBraces = 0    // input-object braces inside arguments
        var previous: GraphQLToken?
        var atLineStart = true

        func newline(blank: Bool = false) {
            while out.last == " " { out.removeLast() }
            if out.isEmpty { return }
            if !out.hasSuffix("\n") { out += "\n" }
            if blank, !out.hasSuffix("\n\n") { out += "\n" }
            out += String(repeating: "  ", count: indent)
            atLineStart = true
        }

        func write(_ text: String, spaceBefore: Bool) {
            if !atLineStart, spaceBefore, out.last != " " { out += " " }
            out += text
            atLineStart = false
        }

        var previousPrevious: GraphQLToken?

        for token in tokens {
            let text = token.text
            let prevText = previous?.text ?? ""
            defer {
                if token.kind != .comment {
                    previousPrevious = previous
                    previous = token
                }
            }
            switch (token.kind, text) {
            case (.comment, _):
                if !atLineStart { newline() }
                out += text
                newline()
            case (.punctuator, "{") where parens > 0:
                inlineBraces += 1
                write("{", spaceBefore: !["(", "["].contains(prevText))
            case (.punctuator, "}") where inlineBraces > 0:
                inlineBraces -= 1
                write("}", spaceBefore: true)
            case (.punctuator, "{"):
                write("{", spaceBefore: true)
                braces += 1
                indent += 1
                newline()
            case (.punctuator, "}"):
                braces = max(0, braces - 1)
                indent = max(0, indent - 1)
                newline()
                write("}", spaceBefore: false)
            case (.punctuator, "("):
                parens += 1
                write("(", spaceBefore: false)
            case (.punctuator, ")"):
                parens = max(0, parens - 1)
                write(")", spaceBefore: false)
            case (.punctuator, ","):
                // Insignificant in GraphQL: kept between arguments only.
                if parens > 0 || inlineBraces > 0 { write(",", spaceBefore: false) }
            case (.punctuator, "]"), (.punctuator, ":"), (.punctuator, "!"):
                write(text, spaceBefore: false)
            default:
                // Does this token continue the current field (alias, directive,
                // spread, type condition) rather than start the next one?
                let joinsPrevious = [":", "@", "...", "$", "=", "(", "["].contains(prevText)
                    || (prevText == "on" && previousPrevious?.text == "...")
                let startsItem = token.kind == .name || text == "..."
                if braces > 0, parens == 0, inlineBraces == 0, startsItem, !joinsPrevious {
                    newline()
                } else if braces == 0, parens == 0, prevText == "}" {
                    newline(blank: true)   // the next top-level definition
                }
                let noSpace = ["(", "[", "$", "@"].contains(prevText)
                    || (prevText == "..." && text != "on" && text != "@")
                write(text, spaceBefore: !noSpace)
            }
        }
        while out.last == " " || out.last == "\n" { out.removeLast() }
        return out
    }
}
