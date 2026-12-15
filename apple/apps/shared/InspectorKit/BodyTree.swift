import Foundation
import WeaverCore

/// Parses a JSON or XML body into the value the collapsible tree shows.
///
/// XML reuses `JSONValue`: an element is an object whose members are its
/// attributes (`@name`), text (`#text`) and child elements in document order,
/// so repeated elements stay repeated members. An element holding only text is
/// a string.
public struct BodyTree: Sendable {
    public enum Format: Sendable { case json, xml }

    public let root: JSONValue
    public let format: Format

    static let textKey = "#text"

    /// Which tree this body can be shown as, or nil. Cheap: looks at the
    /// content type and the first bytes.
    public static func format(_ data: Data?, contentType: String?) -> Format? {
        if BodyRenderer.looksLikeJSON(data, contentType: contentType) { return .json }
        guard let data, !data.isEmpty else { return nil }
        let start = String(decoding: data.prefix(64), as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF} \t\r\n"))
        if start.hasPrefix("<?xml") { return .xml }
        return start.hasPrefix("<") && (contentType ?? "").lowercased().contains("xml") ? .xml : nil
    }

    /// Parses off the main thread for large bodies; throws when malformed,
    /// for example when the body was cut off at the capture size limit.
    public static func parse(_ data: Data, contentType: String?) throws -> BodyTree {
        if format(data, contentType: contentType) == .xml {
            return BodyTree(root: try XMLTreeParser().parse(data), format: .xml)
        }
        return BodyTree(root: try JSONValue.parse(data), format: .json)
    }

    /// Indented XML for an element (or the text of an attribute or text node).
    static func xml(_ value: JSONValue, name: String) -> String {
        func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func write(_ value: JSONValue, _ name: String, _ indent: String) -> String {
            guard case .object(let members) = value else {
                guard case .string(let text) = value, !text.isEmpty else { return "\(indent)<\(name)/>" }
                return "\(indent)<\(name)>\(escaped(text))</\(name)>"
            }
            var tag = "\(indent)<\(name)", lines: [String] = []
            for member in members {
                if case .string(let text) = member.value, member.key.hasPrefix("@") {
                    tag += " \(member.key.dropFirst())=\"\(escaped(text))\""
                } else if case .string(let text) = member.value, member.key == textKey {
                    lines.append("\(indent)  \(escaped(text))")
                } else {
                    lines.append(write(member.value, member.key, indent + "  "))
                }
            }
            return lines.isEmpty ? tag + "/>" : ([tag + ">"] + lines + ["\(indent)</\(name)>"]).joined(separator: "\n")
        }
        return write(value, name, "")
    }
}

public struct XMLTreeError: Error, CustomStringConvertible {
    public let line: Int
    public var description: String { "XML error on line \(line)" }
}

/// SAX to `JSONValue`. External entities are never loaded (Foundation's default).
private final class XMLTreeParser: NSObject, XMLParserDelegate {
    private var stack: [(name: String, members: [JSONValue.Member], text: String)] = [("", [], "")]

    func parse(_ data: Data) throws -> JSONValue {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), stack.count == 1 else { throw XMLTreeError(line: max(1, parser.lineNumber)) }
        return .object(stack[0].members)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        flushText()
        // The parser hands attributes over without their order.
        let members = attributes.sorted { $0.key < $1.key }
            .map { JSONValue.Member(key: "@" + $0.key, value: .string($0.value)) }
        stack.append((name, members, ""))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        flushText()
        guard stack.count > 1 else { return }
        let element = stack.removeLast()
        let value: JSONValue
        if element.members.isEmpty {
            value = .string("")
        } else if element.members.count == 1, element.members[0].key == BodyTree.textKey {
            value = element.members[0].value
        } else {
            value = .object(element.members)
        }
        stack[stack.count - 1].members.append(.init(key: element.name, value: value))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack[stack.count - 1].text += string
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        stack[stack.count - 1].text += String(decoding: data, as: UTF8.self)
    }

    private func flushText() {
        let text = stack[stack.count - 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
        stack[stack.count - 1].text = ""
        guard !text.isEmpty, stack.count > 1 else { return }
        stack[stack.count - 1].members.append(.init(key: BodyTree.textKey, value: .string(text)))
    }
}
