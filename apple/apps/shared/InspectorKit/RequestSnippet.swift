import Foundation
import WeaverCore

/// Turns a captured request into something you can paste and run again: a
/// cURL command or a snippet for a common HTTP client. Shared by both Apple
/// apps (the views only pick a format and copy the text).
///
/// The request is replayed as the client meant it, not byte for byte:
/// - the body is the decoded one (`displayRequestBody`), so `Content-Encoding`
///   is dropped when it was decoded;
/// - headers the HTTP client works out for itself (`Host`, `Content-Length`,
///   hop-by-hop headers, HTTP/2 pseudo-headers) are left out;
/// - `Accept-Encoding` is left out so the reply comes back readable (cURL gets
///   `--compressed` instead, which asks for compression and decodes it).
public enum RequestSnippet: String, CaseIterable, Identifiable, Sendable {
    case curl = "cURL"
    case fetch = "JavaScript (fetch)"
    case python = "Python (requests)"
    case swift = "Swift (URLSession)"
    case go = "Go (net/http)"

    public var id: String { rawValue }

    /// Menu label, e.g. "Copy as cURL".
    public var copyTitle: String { "Copy as \(rawValue)" }

    public func render(_ flow: Flow) -> String {
        render(RequestParts(flow))
    }

    func render(_ request: RequestParts) -> String {
        switch self {
        case .curl: return Self.curl(request)
        case .fetch: return Self.fetch(request)
        case .python: return Self.python(request)
        case .swift: return Self.swift(request)
        case .go: return Self.go(request)
        }
    }

    // MARK: - Request parts

    /// What every format needs, with the headers already filtered.
    struct RequestParts {
        var method: String
        var url: String
        var headers: [HTTPHeader]
        var body: Data?
        /// The client asked for a compressed reply.
        var acceptsCompression: Bool

        init(method: String, url: String, headers: [HTTPHeader], body: Data?, bodyWasDecoded: Bool = false) {
            self.method = method.uppercased()
            self.url = url
            self.acceptsCompression = headers.contains { $0.name.lowercased() == "accept-encoding" }
            self.headers = headers.filter { header in
                let name = header.name.lowercased()
                if name.hasPrefix(":") || Self.droppedHeaders.contains(name) { return false }
                if name == "content-encoding" && bodyWasDecoded { return false }
                return true
            }
            self.body = (body?.isEmpty ?? true) ? nil : body
        }

        init(_ flow: Flow) {
            self.init(method: flow.method, url: flow.url.absoluteString,
                      headers: flow.requestHeaders, body: flow.displayRequestBody,
                      bodyWasDecoded: flow.decodedRequestBody != nil)
        }

        static let droppedHeaders: Set<String> = [
            "host", "content-length", "connection", "proxy-connection", "keep-alive",
            "transfer-encoding", "te", "trailer", "upgrade", "accept-encoding",
        ]

        /// The body as text, when it is valid UTF-8.
        var bodyText: String? { body.flatMap { String(data: $0, encoding: .utf8) } }
    }

    // MARK: - cURL

    private static func curl(_ r: RequestParts) -> String {
        var parts = ["curl " + shellQuote(r.url)]
        // cURL reads [] and {} in a URL as ranges and sets.
        if r.url.contains(where: { "[]{}".contains($0) }) { parts.append("--globoff") }
        switch r.method {
        case "GET" where r.body == nil: break
        case "POST" where r.body != nil: break   // implied by --data-binary
        case "HEAD" where r.body == nil: parts.append("--head")
        default: parts.append("-X " + r.method)
        }
        for header in r.headers {
            parts.append("-H " + shellQuote("\(header.name): \(header.value)"))
        }
        // A shell argument ends at a NUL byte, so binary bodies go in on stdin.
        var stdin: String?
        if let body = r.body {
            if let text = r.bodyText, !text.contains("\0") {
                parts.append("--data-binary " + shellQuote(text))
            } else {
                stdin = printfBytes(body)
                parts.append("--data-binary @-")
            }
        }
        if r.acceptsCompression { parts.append("--compressed") }
        let command = parts.joined(separator: " \\\n  ")
        return stdin.map { "printf \($0) | \\\n  " + command } ?? command
    }

    /// A single-quoted `printf` format that prints exactly `data`: printable
    /// ASCII as is, everything else (and `'`, `\\`, `%`) as an octal escape.
    private static func printfBytes(_ data: Data) -> String {
        let special: Set<UInt8> = [0x27, 0x5C, 0x25]
        let escaped = data.map { byte in
            (0x20...0x7E).contains(byte) && !special.contains(byte)
                ? String(UnicodeScalar(byte)) : String(format: "\\%03o", byte)
        }
        return "'" + escaped.joined() + "'"
    }

    /// POSIX single quotes; `$'…'` when the text holds control characters,
    /// which single quotes would paste raw.
    static func shellQuote(_ s: String) -> String {
        let hasControl = s.unicodeScalars.contains { ($0.value < 0x20 && $0 != "\n" && $0 != "\t") || $0.value == 0x7F }
        guard hasControl else { return "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
        // ANSI-C quoting (`$'…'`, bash and zsh) with other control bytes as `\xHH`.
        var out = "$'"
        for byte in Data(s.utf8) {
            switch byte {
            case 0x27: out += #"\'"#
            case 0x5C: out += #"\\"#
            case 0x0A: out += #"\n"#
            case 0x09: out += #"\t"#
            case 0x0D: out += #"\r"#
            case 0x20...0x7E: out += String(UnicodeScalar(byte))
            default: out += String(format: "\\x%02X", byte)
            }
        }
        return out + "'"
    }

    // MARK: - JavaScript

    private static func fetch(_ r: RequestParts) -> String {
        var options: [String] = []
        if r.method != "GET" { options.append("method: \(jsString(r.method))") }
        if !r.headers.isEmpty {
            let lines = r.headers.map { "    \(jsString($0.name)): \(jsString($0.value))," }
            options.append("headers: {\n" + lines.joined(separator: "\n") + "\n  }")
        }
        if let body = r.body {
            options.append("body: " + (r.bodyText.map(jsString)
                ?? "new Uint8Array([\(body.map { String($0) }.joined(separator: ", "))])"))
        }
        let call = "const response = await fetch(\(jsString(r.url))"
        guard !options.isEmpty else { return call + ");" }
        return call + ", {\n" + options.map { "  \($0)," }.joined(separator: "\n") + "\n});"
    }

    /// A JSON string literal, which is also a valid JavaScript one.
    private static func jsString(_ s: String) -> String {
        doubleQuoted(s)
    }

    // MARK: - Python

    private static func python(_ r: RequestParts) -> String {
        var lines = ["import requests", ""]
        var args = [pyString(r.url)]
        if !r.headers.isEmpty {
            // A dict keeps one value per name; repeated headers are joined.
            let merged = mergedHeaders(r.headers)
            lines.append("headers = {")
            lines += merged.map { "    \(pyString($0.name)): \(pyString($0.value))," }
            lines.append("}")
            args.append("headers=headers")
        }
        if let body = r.body {
            lines.append("data = " + (r.bodyText.map { pyString($0) + ".encode()" } ?? pyBytes(body)))
            args.append("data=data")
        }
        if lines.count > 2 { lines.append("") }
        let call = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].contains(r.method)
            ? "requests.\(r.method.lowercased())(" + args.joined(separator: ", ") + ")"
            : "requests.request(\(pyString(r.method)), " + args.joined(separator: ", ") + ")"
        lines.append("response = " + call)
        return lines.joined(separator: "\n")
    }

    private static func pyString(_ s: String) -> String {
        doubleQuoted(s)
    }

    private static func pyBytes(_ data: Data) -> String {
        "b\"" + data.map { String(format: "\\x%02x", $0) }.joined() + "\""
    }

    // MARK: - Swift

    private static func swift(_ r: RequestParts) -> String {
        var lines = [
            "var request = URLRequest(url: URL(string: \(swiftString(r.url)))!)",
            "request.httpMethod = \(swiftString(r.method))",
        ]
        for header in r.headers {
            lines.append("request.addValue(\(swiftString(header.value)), forHTTPHeaderField: \(swiftString(header.name)))")
        }
        if let body = r.body {
            lines.append("request.httpBody = " + (r.bodyText.map { "Data(\(swiftString($0)).utf8)" }
                ?? "Data([\(body.map { String(format: "0x%02X", $0) }.joined(separator: ", "))])"))
        }
        lines += ["", "let (data, response) = try await URLSession.shared.data(for: request)"]
        return lines.joined(separator: "\n")
    }

    private static func swiftString(_ s: String) -> String {
        doubleQuoted(s, unicodeEscape: { "\\u{\(String($0, radix: 16))}" })
    }

    // MARK: - Go

    private static func go(_ r: RequestParts) -> String {
        var lines = ["package main", "", "import ("]
        if let body = r.body {
            lines += ["\t\"bytes\"", "\t\"net/http\"", ")", "", "func main() {"]
            let literal = r.bodyText.map(goString)
                ?? "\"" + body.map { String(format: "\\x%02x", $0) }.joined() + "\""
            lines.append("\tbody := bytes.NewBufferString(\(literal))")
            lines.append("\treq, err := http.NewRequest(\(goString(r.method)), \(goString(r.url)), body)")
        } else {
            lines += ["\t\"net/http\"", ")", "", "func main() {"]
            lines.append("\treq, err := http.NewRequest(\(goString(r.method)), \(goString(r.url)), nil)")
        }
        lines += ["\tif err != nil {", "\t\tpanic(err)", "\t}"]
        for header in r.headers {
            lines.append("\treq.Header.Add(\(goString(header.name)), \(goString(header.value)))")
        }
        lines += [
            "",
            "\tresp, err := http.DefaultClient.Do(req)",
            "\tif err != nil {", "\t\tpanic(err)", "\t}",
            "\tdefer resp.Body.Close()",
            "}",
        ]
        return lines.joined(separator: "\n")
    }

    private static func goString(_ s: String) -> String {
        doubleQuoted(s)
    }

    // MARK: - Shared

    /// Joins repeated header names (case-insensitively) with ", ", keeping
    /// the first spelling and order. `Cookie` joins with "; ".
    static func mergedHeaders(_ headers: [HTTPHeader]) -> [HTTPHeader] {
        var order: [String] = []
        var values: [String: (name: String, values: [String])] = [:]
        for header in headers {
            let key = header.name.lowercased()
            if values[key] == nil { order.append(key); values[key] = (header.name, []) }
            values[key]?.values.append(header.value)
        }
        return order.compactMap { key in
            guard let entry = values[key] else { return nil }
            return HTTPHeader(name: entry.name, value: entry.values.joined(separator: key == "cookie" ? "; " : ", "))
        }
    }

    /// A double-quoted literal with C-style escapes, valid in JavaScript,
    /// Python, Go and (with `\u{…}` escapes) Swift.
    private static func doubleQuoted(_ s: String,
                                     unicodeEscape: (UInt32) -> String = { String(format: "\\u%04x", $0) }) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    out += unicodeEscape(scalar.value)
                } else {
                    out += String(scalar)
                }
            }
        }
        return out + "\""
    }
}
