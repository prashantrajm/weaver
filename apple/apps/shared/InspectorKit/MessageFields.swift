import Foundation
import WeaverCore

/// A cookie sent in a `Cookie` header or set by a `Set-Cookie` header.
public struct MessageCookie: Equatable, Sendable {
    public let name: String
    public let value: String
    /// `Set-Cookie` attributes in the server's order, e.g. "Path=/", "HttpOnly".
    public let attributes: [String]

    /// The attributes on one line, or nil when there are none.
    public var attributeSummary: String? {
        attributes.isEmpty ? nil : attributes.joined(separator: " · ")
    }

    /// Cookies in either direction's headers, in order. HTTP/2 may split one
    /// `Cookie` header into several.
    public static func cookies(in headers: [HTTPHeader]) -> [MessageCookie] {
        headers.flatMap { header -> [MessageCookie] in
            let parts = header.value.split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            switch header.name.lowercased() {
            case "cookie":
                return parts.map { cookie($0, attributes: []) }
            case "set-cookie":
                return parts.first.map { [cookie($0, attributes: Array(parts.dropFirst()))] } ?? []
            default:
                return []
            }
        }
    }

    private static func cookie(_ pair: String, attributes: [String]) -> MessageCookie {
        guard let equals = pair.firstIndex(of: "=") else {
            return MessageCookie(name: pair, value: "", attributes: attributes)
        }
        return MessageCookie(name: String(pair[..<equals]), value: String(pair[pair.index(after: equals)...]),
                             attributes: attributes)
    }
}

/// One field of a submitted form (URL-encoded or multipart).
public struct FormField: Equatable, Sendable {
    public let name: String
    /// The field's text, or a description of a file ("cat.jpg · image/jpeg · 12.0 KB").
    public let value: String
    public let isFile: Bool

    /// Whether `fields` can read this content type; cheap enough for a view body.
    public static func isForm(_ contentType: String?) -> Bool {
        let type = (contentType ?? "").lowercased()
        return type.contains("x-www-form-urlencoded") || type.contains("multipart/form-data")
    }

    /// The body's form fields, or nil when it isn't a form.
    public static func fields(_ data: Data?, contentType: String?) -> [FormField]? {
        guard let data, !data.isEmpty, let contentType else { return nil }
        let type = contentType.lowercased()
        let fields: [FormField]
        if type.contains("x-www-form-urlencoded") {
            fields = urlEncoded(data)
        } else if type.contains("multipart/form-data"), let boundary = parameter("boundary", in: contentType) {
            fields = multipart(data, boundary: boundary)
        } else {
            return nil
        }
        return fields.isEmpty ? nil : fields
    }

    private static func urlEncoded(_ data: Data) -> [FormField] {
        func decode(_ text: Substring) -> String {
            let spaced = text.replacingOccurrences(of: "+", with: " ")
            return spaced.removingPercentEncoding ?? spaced
        }
        return String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "&")
            .map { pair in
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return FormField(name: decode(parts[0]), value: parts.count > 1 ? decode(parts[1]) : "", isFile: false)
            }
    }

    private static func multipart(_ data: Data, boundary: String) -> [FormField] {
        let delimiter = Data("--\(boundary)".utf8)
        let blankLine = Data("\r\n\r\n".utf8)
        var fields: [FormField] = []
        var next = data.range(of: delimiter)
        while let start = next {
            next = data.range(of: delimiter, in: start.upperBound..<data.endIndex)
            // A body cut off at the capture limit has no closing delimiter.
            let end = next?.lowerBound ?? data.endIndex
            guard let split = data.range(of: blankLine, in: start.upperBound..<end) else { continue }
            var body = data[split.upperBound..<end]
            if next != nil, body.suffix(2) == Data("\r\n".utf8) { body = body.dropLast(2) }

            var disposition = "", partType: String?
            for line in String(decoding: data[start.upperBound..<split.lowerBound], as: UTF8.self)
                .components(separatedBy: "\r\n") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                switch line[..<colon].lowercased() {
                case "content-disposition": disposition = value
                case "content-type": partType = value
                default: break
                }
            }
            let name = parameter("name", in: disposition) ?? "(unnamed)"
            let filename = parameter("filename", in: disposition)
            if filename == nil, let text = String(data: body, encoding: .utf8) {
                fields.append(FormField(name: name, value: text, isFile: false))
            } else {
                let size = body.isEmpty ? "0 B" : FlowPresentation.byteString(body.count)
                let description = [filename, partType, size].compactMap { $0 }.filter { !$0.isEmpty }
                fields.append(FormField(name: name, value: description.joined(separator: " · "), isFile: true))
            }
        }
        return fields
    }

    /// A `name=value` or `name="value"` parameter of a header value.
    static func parameter(_ name: String, in header: String) -> String? {
        // Split on semicolons outside quotes; a file name may contain one.
        var parts: [String] = [""], quoted = false
        for character in header {
            if character == "\"" { quoted.toggle() }
            if character == ";", !quoted { parts.append("") } else { parts[parts.count - 1].append(character) }
        }
        for part in parts.dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, pair[0].lowercased() == name else { continue }
            return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }
}
