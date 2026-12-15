import Foundation
import WeaverCore
#if canImport(AppKit)
import AppKit
/// Platform image type so image previews share one code path (NSImage/UIImage).
public typealias PlatformImage = NSImage
#elseif canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#endif

/// Shared, content-aware rendering of a message body so the on-screen view and
/// the copy button produce the exact same (beautified) text.
public enum BodyRenderer {

    public static func isImage(_ contentType: String?) -> Bool {
        (contentType ?? "").lowercased().contains("image")
    }

    public static func image(from data: Data) -> PlatformImage? {
        PlatformImage(data: data)
    }

    /// Beautified text for a body. JSON is pretty-printed (unless `raw`), other
    /// text types are shown as UTF-8, and binary falls back to a hex dump.
    public static func text(_ data: Data, contentType: String?, raw: Bool) -> String {
        let ct = (contentType ?? "").lowercased()
        // Binary framing even around JSON; only gRPC-Web-Text is text.
        if GRPC.isGRPC(ct), !ct.contains("text") { return hexDump(data) }
        if !raw, ct.contains("json"), let pretty = prettyJSON(data) {
            return pretty
        }
        if ct.contains("graphql"), !ct.contains("json"), let text = decodeText(data, contentType: contentType) {
            return raw ? text : GraphQL.format(text)
        }
        if !raw, ct.contains("xml") || ct.contains("html"),
           let text = decodeText(data, contentType: contentType) {
            return prettyXML(text, isHTML: ct.contains("html"))
        }
        if ct.contains("json") || ct.contains("xml") || ct.contains("text")
            || ct.contains("javascript") || ct.contains("html") || ct.contains("form")
            || ct.contains("mpegurl") || ct.isEmpty {
            if let text = decodeText(data, contentType: contentType) { return text }
        }
        return hexDump(data)
    }

    /// The body as text: UTF-8, else the charset the content type names. A body
    /// cut off at the capture limit may end inside a character, which is dropped.
    static func decodeText(_ data: Data, contentType: String?) -> String? {
        let declared = FormField.parameter("charset", in: contentType ?? "").flatMap { name -> String.Encoding? in
            let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard encoding != kCFStringEncodingInvalidId else { return nil }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
        }
        let isWide = declared.map { [.utf16, .utf16LittleEndian, .utf16BigEndian, .utf32].contains($0) } ?? false
        if isWide, let declared, let text = String(data: data, encoding: declared) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let declared, declared != .utf8 { return String(data: data, encoding: declared) }
        guard let lead = data.suffix(3).lastIndex(where: { $0 >= 0xC2 }), lead > data.startIndex else { return nil }
        return String(data: data[..<lead], encoding: .utf8)
    }

    /// Splits rendered body text into pieces small enough to draw as separate
    /// SwiftUI `Text` views.
    ///
    /// A single `Text` is drawn into one layer, and a layer taller or wider than
    /// the GPU's texture limit (~16k px) renders blank. A pretty-printed 50 KB
    /// JSON response is thousands of lines, far past that, so the body showed
    /// nothing. Each chunk holds at most `maxLines` lines and `maxCharacters`
    /// characters, and a single line longer than that (minified JSON) is split
    /// across chunks. Joining the chunks with "\n" gives back the original text,
    /// except where an over-long line was split.
    public static func chunks(_ text: String, maxLines: Int = defaultChunkLines,
                              maxCharacters: Int = defaultChunkCharacters) -> [String] {
        chunkRanges(in: text, maxLines: maxLines, maxCharacters: maxCharacters)
            .map { String(text[$0]) }
    }

    public static let defaultChunkLines = 60
    public static let defaultChunkCharacters = 3_000

    /// The ranges of `text` that `chunks` returns. A chunk never contains the
    /// newline that separates it from the next one, so the ranges are exactly
    /// the text minus those separators (the syntax highlighter relies on this
    /// to split colored runs at the same places).
    public static func chunkRanges(in text: String, maxLines: Int = defaultChunkLines,
                                   maxCharacters: Int = defaultChunkCharacters) -> [Range<String.Index>] {
        precondition(maxLines > 0 && maxCharacters > 0)
        var result: [Range<String.Index>] = []
        // Pieces in the current chunk. Consecutive pieces are either separated
        // by one newline or (for a split line) adjacent, and a split line's
        // full-size pieces always sit alone, so first.lower..<last.upper is the
        // chunk's exact text.
        var current: [Substring] = []
        var currentCharacters = 0

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            result.append(first.startIndex..<last.endIndex)
            current.removeAll(keepingCapacity: true)
            currentCharacters = 0
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // Cut an over-long line into pieces that each fit on their own.
            var pieces: [Substring] = []
            var rest = line[...]
            while rest.count > maxCharacters {
                let cut = rest.index(rest.startIndex, offsetBy: maxCharacters)
                pieces.append(rest[..<cut])
                rest = rest[cut...]
            }
            pieces.append(rest)

            for piece in pieces {
                if current.count == maxLines
                    || (!current.isEmpty && currentCharacters + piece.count > maxCharacters) {
                    flush()
                }
                current.append(piece)
                currentCharacters += piece.count
            }
        }
        flush()
        return result
    }

    /// Pretty-printed JSON with keys in the server's order and numbers exactly
    /// as sent (`JSONValue`), or nil if the body isn't valid JSON (for example
    /// when it was cut off at the capture size limit).
    private static func prettyJSON(_ data: Data) -> String? {
        (try? JSONValue.parse(data))?.prettyPrinted()
    }

    /// Whether to offer the JSON tree for this body: a JSON content type, or a
    /// body whose first non-whitespace byte opens an object or array.
    public static func looksLikeJSON(_ data: Data?, contentType: String?) -> Bool {
        guard let data, !data.isEmpty else { return false }
        if (contentType ?? "").lowercased().contains("json") { return true }
        let first = data.prefix(64).first { ![0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) }
        return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
    }

    /// Lightweight XML/HTML indenter — enough to make a one-line document
    /// readable without pulling in a full parser.
    private static func prettyXML(_ input: String, isHTML: Bool) -> String {
        let normalized = input.replacingOccurrences(of: ">\\s*<", with: ">\n<", options: .regularExpression)
        var out = ""
        var indent = 0
        for raw in normalized.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let (leadingCloses, depth) = tagBalance(line, isHTML: isHTML)
            out += String(repeating: "  ", count: max(0, indent - leadingCloses)) + line + "\n"
            indent = max(0, indent + depth)
        }
        return out.trimmingCharacters(in: .newlines)
    }

    /// How many tags a line closes before anything else (they belong to lines
    /// above, so they move this line too), and opens minus closes overall.
    /// Reads bytes because a page has tens of thousands of lines.
    private static func tagBalance(_ line: String, isHTML: Bool) -> (leadingCloses: Int, depth: Int) {
        let bytes = Array(line.utf8)
        var leadingCloses = 0, depth = 0, atStart = true
        var i = 0
        while let open = bytes[i...].firstIndex(of: UInt8(ascii: "<")), open + 1 < bytes.count {
            if open > i { atStart = false }
            let isClose = bytes[open + 1] == UInt8(ascii: "/")
            let nameStart = open + (isClose ? 2 : 1)
            guard nameStart < bytes.count, isNameStart(bytes[nameStart]) else {
                i = open + 1
                atStart = false
                continue
            }
            // Find the end of the tag, skipping quoted attribute values.
            var end = nameStart, quote: UInt8?
            while end < bytes.count {
                let byte = bytes[end]
                if quote != nil {
                    if byte == quote { quote = nil }
                } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                    quote = byte
                } else if byte == UInt8(ascii: ">") {
                    break
                }
                end += 1
            }
            guard end < bytes.count else { break }
            if isClose {
                depth -= 1
                if atStart { leadingCloses += 1 }
            } else {
                atStart = false
                let name = bytes[nameStart..<end].prefix { $0 > 0x20 && $0 != UInt8(ascii: "/") }
                let isVoid = isHTML && voidElements.contains(String(decoding: name, as: UTF8.self).lowercased())
                if bytes[end - 1] != UInt8(ascii: "/"), !isVoid { depth += 1 }
            }
            i = end + 1
        }
        return (leadingCloses, depth)
    }

    private static func isNameStart(_ byte: UInt8) -> Bool {
        (0x61...0x7A).contains(byte | 0x20) || byte == UInt8(ascii: "_") || byte >= 0x80
    }

    /// HTML elements that never have a closing tag.
    private static let voidElements: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr",
    ]

    private static func hexDump(_ data: Data) -> String {
        var lines: [String] = []
        let bytes = [UInt8](data.prefix(4096))
        var offset = 0
        while offset < bytes.count {
            let slice = bytes[offset..<min(offset + 16, bytes.count)]
            let hex = slice.map { String(format: "%02x", $0) }.joined(separator: " ")
            let ascii = slice.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
            lines.append(String(format: "%08x  %-47s  %@", offset, (hex as NSString).utf8String!, ascii))
            offset += 16
        }
        if data.count > 4096 { lines.append("… \(data.count - 4096) more bytes") }
        return lines.joined(separator: "\n")
    }
}
