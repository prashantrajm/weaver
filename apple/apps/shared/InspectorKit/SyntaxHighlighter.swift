import Foundation

/// What kind of text a body is, for syntax highlighting.
public enum SyntaxLanguage: Sendable, Equatable {
    case json
    /// XML, HTML, SVG.
    case markup
    /// `application/x-www-form-urlencoded`.
    case form
    /// JavaScript and CSS: strings, numbers, comments, keywords.
    case code
    /// GraphQL documents: keywords, variables, directives, type conditions.
    case graphql
    case plain

    /// Pick a language from the content type, falling back to sniffing the
    /// first non-whitespace character of the rendered text.
    public static func detect(contentType: String?, text: String) -> SyntaxLanguage {
        let ct = (contentType ?? "").lowercased()
        if ct.contains("json") { return .json }
        if ct.contains("graphql") { return .graphql }
        if ct.contains("xml") || ct.contains("html") || ct.contains("svg") { return .markup }
        if ct.contains("x-www-form-urlencoded") { return .form }
        if ct.contains("javascript") || ct.contains("ecmascript") || ct.contains("css") { return .code }
        switch text.utf8.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) {
        case UInt8(ascii: "{")?, UInt8(ascii: "[")?: return .json
        case UInt8(ascii: "<")?: return .markup
        default: return .plain
        }
    }
}

/// The highlight class of a span of text. Colors are chosen by the view layer
/// (`SyntaxTheme`), so this stays UI-free.
public enum TokenKind: Sendable, Equatable {
    /// JSON object key, form field name.
    case key
    case string
    case number
    /// `true`/`false`/`null`, language keywords.
    case keyword
    /// Structural characters: braces, brackets, `:`, `,`, `=`, `&`.
    case punctuation
    /// Markup tag names and their angle brackets.
    case tag
    case attribute
    case comment
}

/// A span of text with one highlight (nil = plain text).
public struct HighlightRun: Sendable, Equatable {
    public let text: String
    public let kind: TokenKind?
    public init(text: String, kind: TokenKind?) {
        self.text = text
        self.kind = kind
    }
}

/// Fast, dependency-free tokenizers for the formats an HTTP inspector shows.
/// They're tolerant by design: bodies may be truncated at the capture limit or
/// simply malformed, and highlighting must never fail, only get less precise.
public enum SyntaxHighlighter {

    struct Token: Equatable {
        let range: Range<String.Index>
        let kind: TokenKind
    }

    /// Highlighted text split into the same chunks as `BodyRenderer.chunks`:
    /// one array of runs per chunk, each small enough to draw as one `Text`.
    public static func highlightedChunks(
        _ text: String, language: SyntaxLanguage,
        maxLines: Int = BodyRenderer.defaultChunkLines,
        maxCharacters: Int = BodyRenderer.defaultChunkCharacters
    ) -> [[HighlightRun]] {
        let ranges = BodyRenderer.chunkRanges(in: text, maxLines: maxLines, maxCharacters: maxCharacters)
        let tokens = tokenize(text, language: language)
        var tokenIndex = 0
        return ranges.map { chunk in
            var runs: [HighlightRun] = []
            var position = chunk.lowerBound
            while position < chunk.upperBound {
                // Skip tokens that end before this point.
                while tokenIndex < tokens.count, tokens[tokenIndex].range.upperBound <= position {
                    tokenIndex += 1
                }
                if tokenIndex < tokens.count, tokens[tokenIndex].range.lowerBound <= position {
                    let token = tokens[tokenIndex]
                    let end = min(token.range.upperBound, chunk.upperBound)
                    runs.append(HighlightRun(text: String(text[position..<end]), kind: token.kind))
                    position = end
                } else {
                    let next = tokenIndex < tokens.count ? tokens[tokenIndex].range.lowerBound : chunk.upperBound
                    let end = min(next, chunk.upperBound)
                    runs.append(HighlightRun(text: String(text[position..<end]), kind: nil))
                    position = end
                }
            }
            return runs
        }
    }

    /// Sorted, non-overlapping tokens. Text between tokens is plain.
    static func tokenize(_ text: String, language: SyntaxLanguage) -> [Token] {
        switch language {
        case .json: var t = JSONTokenizer(text); return t.run()
        case .markup: var t = MarkupTokenizer(text); return t.run()
        case .form: var t = FormTokenizer(text); return t.run()
        case .code: var t = CodeTokenizer(text); return t.run()
        case .graphql: var t = GraphQLTokenizer(text); return t.run()
        case .plain: return []
        }
    }
}

// MARK: - Byte cursor

/// Walks a string's UTF-8 view. Every tokenizer decision is made on ASCII
/// bytes, so token boundaries always fall on character boundaries.
private struct Cursor {
    let text: String
    let utf8: String.UTF8View
    var index: String.Index

    init(_ text: String) {
        self.text = text
        self.utf8 = text.utf8
        self.index = text.utf8.startIndex
    }

    var atEnd: Bool { index == utf8.endIndex }
    var current: UInt8? { atEnd ? nil : utf8[index] }

    func peek(_ offset: Int) -> UInt8? {
        var i = index
        for _ in 0..<offset {
            guard i != utf8.endIndex else { return nil }
            i = utf8.index(after: i)
        }
        return i == utf8.endIndex ? nil : utf8[i]
    }

    mutating func advance() {
        if !atEnd { index = utf8.index(after: index) }
    }

    mutating func advance(while predicate: (UInt8) -> Bool) {
        while let byte = current, predicate(byte) { advance() }
    }

    /// Consume a quoted string starting at the opening quote, honoring
    /// backslash escapes. Stops at a newline when `singleLine` (an unclosed
    /// quote shouldn't color the rest of the document).
    mutating func skipQuoted(singleLine: Bool) {
        guard let quote = current else { return }
        advance()
        while let byte = current {
            if byte == UInt8(ascii: "\\") { advance(); advance(); continue }
            if singleLine, byte == 0x0A { return }
            advance()
            if byte == quote { return }
        }
    }

    func hasPrefix(_ literal: String) -> Bool {
        var i = index
        for byte in literal.utf8 {
            guard i != utf8.endIndex, utf8[i] == byte else { return false }
            i = utf8.index(after: i)
        }
        return true
    }

    mutating func skip(_ literal: String) {
        for _ in literal.utf8 { advance() }
    }

    /// Advance past the first occurrence of `literal`, or to the end.
    mutating func skip(through literal: String) {
        while !atEnd {
            if hasPrefix(literal) { skip(literal); return }
            advance()
        }
    }
}

private func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
private func isLetter(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7A }
private func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D }

// MARK: - JSON

private struct JSONTokenizer {
    var cursor: Cursor
    var tokens: [SyntaxHighlighter.Token] = []

    init(_ text: String) { cursor = Cursor(text) }

    mutating func emit(from start: String.Index, _ kind: TokenKind) {
        if start < cursor.index { tokens.append(.init(range: start..<cursor.index, kind: kind)) }
    }

    mutating func run() -> [SyntaxHighlighter.Token] {
        while let byte = cursor.current {
            let start = cursor.index
            switch byte {
            case UInt8(ascii: "\""):
                cursor.skipQuoted(singleLine: true)
                // A string followed by ':' is an object key.
                var look = cursor
                look.advance(while: isSpace)
                emit(from: start, look.current == UInt8(ascii: ":") ? .key : .string)
            case UInt8(ascii: "-"), 0x30...0x39:
                cursor.advance()
                cursor.advance { isDigit($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "e")
                    || $0 == UInt8(ascii: "E") || $0 == UInt8(ascii: "+") || $0 == UInt8(ascii: "-") }
                emit(from: start, .number)
            case _ where isLetter(byte):
                cursor.advance(while: isLetter)
                let word = cursor.text[start..<cursor.index]
                if word == "true" || word == "false" || word == "null" { emit(from: start, .keyword) }
            case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "["), UInt8(ascii: "]"),
                 UInt8(ascii: ":"), UInt8(ascii: ","):
                cursor.advance()
                emit(from: start, .punctuation)
            default:
                cursor.advance()
            }
        }
        return tokens
    }
}

// MARK: - XML / HTML

private struct MarkupTokenizer {
    var cursor: Cursor
    var tokens: [SyntaxHighlighter.Token] = []

    init(_ text: String) { cursor = Cursor(text) }

    mutating func emit(from start: String.Index, _ kind: TokenKind) {
        if start < cursor.index { tokens.append(.init(range: start..<cursor.index, kind: kind)) }
    }

    mutating func run() -> [SyntaxHighlighter.Token] {
        while !cursor.atEnd {
            let start = cursor.index
            if cursor.hasPrefix("<!--") {
                cursor.skip(through: "-->")
                emit(from: start, .comment)
            } else if cursor.hasPrefix("<![CDATA[") {
                cursor.skip(through: "]]>")
                emit(from: start, .string)
            } else if cursor.current == UInt8(ascii: "<"),
                      let next = cursor.peek(1),
                      isLetter(next) || next == UInt8(ascii: "/") || next == UInt8(ascii: "?")
                        || next == UInt8(ascii: "!") {
                tag()
            } else {
                // Text content: plain, up to the next '<'.
                cursor.advance()
                cursor.advance { $0 != UInt8(ascii: "<") }
            }
        }
        return tokens
    }

    /// `<name attr="value" ...>` — name and brackets as .tag, attribute names
    /// as .attribute, quoted values as .string.
    mutating func tag() {
        let start = cursor.index
        cursor.advance() // <
        cursor.advance { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "?")
            || $0 == UInt8(ascii: "!") || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "-")
            || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: ".") }
        emit(from: start, .tag)
        while let byte = cursor.current {
            let s = cursor.index
            if byte == UInt8(ascii: ">") {
                cursor.advance()
                emit(from: s, .tag)
                return
            } else if (byte == UInt8(ascii: "/") || byte == UInt8(ascii: "?")), cursor.peek(1) == UInt8(ascii: ">") {
                cursor.advance(); cursor.advance()
                emit(from: s, .tag)
                return
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                cursor.skipQuoted(singleLine: false)
                emit(from: s, .string)
            } else if isSpace(byte) || byte == UInt8(ascii: "=") {
                cursor.advance()
            } else if byte == UInt8(ascii: "<") {
                return // malformed: a new tag starts before this one closed
            } else {
                cursor.advance { !isSpace($0) && $0 != UInt8(ascii: "=") && $0 != UInt8(ascii: ">")
                    && $0 != UInt8(ascii: "\"") && $0 != UInt8(ascii: "'") && $0 != UInt8(ascii: "<")
                    && $0 != UInt8(ascii: "/") }
                if cursor.index == s { cursor.advance() } else { emit(from: s, .attribute) }
            }
        }
    }
}

// MARK: - Form (a=1&b=2)

private struct FormTokenizer {
    var cursor: Cursor
    var tokens: [SyntaxHighlighter.Token] = []

    init(_ text: String) { cursor = Cursor(text) }

    mutating func emit(from start: String.Index, _ kind: TokenKind) {
        if start < cursor.index { tokens.append(.init(range: start..<cursor.index, kind: kind)) }
    }

    mutating func run() -> [SyntaxHighlighter.Token] {
        var expectingKey = true
        while let byte = cursor.current {
            let start = cursor.index
            if byte == UInt8(ascii: "&") {
                cursor.advance(); emit(from: start, .punctuation); expectingKey = true
            } else if byte == UInt8(ascii: "="), expectingKey {
                cursor.advance(); emit(from: start, .punctuation); expectingKey = false
            } else {
                cursor.advance { $0 != UInt8(ascii: "&") && !(expectingKey && $0 == UInt8(ascii: "=")) }
                emit(from: start, expectingKey ? .key : .string)
            }
        }
        return tokens
    }
}

// MARK: - JavaScript / CSS

private struct CodeTokenizer {
    var cursor: Cursor
    var tokens: [SyntaxHighlighter.Token] = []

    static let keywords: Set<Substring> = [
        "break", "case", "catch", "class", "const", "continue", "default", "delete", "do",
        "else", "export", "extends", "false", "finally", "for", "function", "if", "import",
        "in", "instanceof", "let", "new", "null", "return", "super", "switch", "this",
        "throw", "true", "try", "typeof", "undefined", "var", "void", "while", "yield",
        "async", "await", "of", "static", "get", "set", "important",
    ]

    init(_ text: String) { cursor = Cursor(text) }

    mutating func emit(from start: String.Index, _ kind: TokenKind) {
        if start < cursor.index { tokens.append(.init(range: start..<cursor.index, kind: kind)) }
    }

    mutating func run() -> [SyntaxHighlighter.Token] {
        while let byte = cursor.current {
            let start = cursor.index
            if cursor.hasPrefix("//") {
                cursor.advance { $0 != 0x0A }
                emit(from: start, .comment)
            } else if cursor.hasPrefix("/*") {
                cursor.skip(through: "*/")
                emit(from: start, .comment)
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                cursor.skipQuoted(singleLine: true)
                emit(from: start, .string)
            } else if byte == UInt8(ascii: "`") {
                cursor.skipQuoted(singleLine: false)
                emit(from: start, .string)
            } else if isDigit(byte) {
                cursor.advance { isDigit($0) || isLetter($0) || $0 == UInt8(ascii: ".") }
                emit(from: start, .number)
            } else if isLetter(byte) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "$") {
                cursor.advance { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "$") }
                if Self.keywords.contains(cursor.text[start..<cursor.index]) { emit(from: start, .keyword) }
            } else {
                cursor.advance()
            }
        }
        return tokens
    }
}

// MARK: - GraphQL

private struct GraphQLTokenizer {
    var cursor: Cursor
    var tokens: [SyntaxHighlighter.Token] = []

    static let keywords: Set<Substring> = [
        "query", "mutation", "subscription", "fragment", "on", "true", "false", "null",
    ]

    init(_ text: String) { cursor = Cursor(text) }

    mutating func emit(from start: String.Index, _ kind: TokenKind) {
        if start < cursor.index { tokens.append(.init(range: start..<cursor.index, kind: kind)) }
    }

    mutating func run() -> [SyntaxHighlighter.Token] {
        func isNameByte(_ b: UInt8) -> Bool { isLetter(b) || isDigit(b) || b == UInt8(ascii: "_") }
        var previousWord: Substring = ""
        while let byte = cursor.current {
            let start = cursor.index
            if byte == UInt8(ascii: "#") {
                cursor.advance { $0 != 0x0A }
                emit(from: start, .comment)
            } else if cursor.hasPrefix("\"\"\"") {
                cursor.skip("\"\"\"")
                cursor.skip(through: "\"\"\"")
                emit(from: start, .string)
            } else if byte == UInt8(ascii: "\"") {
                cursor.skipQuoted(singleLine: true)
                emit(from: start, .string)
            } else if byte == UInt8(ascii: "$") {
                cursor.advance()
                cursor.advance(while: isNameByte)
                emit(from: start, .key)
            } else if byte == UInt8(ascii: "@") {
                cursor.advance()
                cursor.advance(while: isNameByte)
                emit(from: start, .attribute)
            } else if isDigit(byte) || (byte == UInt8(ascii: "-") && cursor.peek(1).map(isDigit) == true) {
                cursor.advance()
                cursor.advance { isNameByte($0) || $0 == UInt8(ascii: ".") }
                emit(from: start, .number)
            } else if isLetter(byte) || byte == UInt8(ascii: "_") {
                cursor.advance(while: isNameByte)
                let word = cursor.text[start..<cursor.index]
                if Self.keywords.contains(word) {
                    emit(from: start, .keyword)
                } else if previousWord == "on" {
                    emit(from: start, .tag)   // type condition
                }
                previousWord = word
                continue
            } else if cursor.hasPrefix("...") {
                cursor.skip("...")
                emit(from: start, .punctuation)
            } else if "{}()[]:!=|&".utf8.contains(byte) {
                cursor.advance()
                emit(from: start, .punctuation)
            } else {
                cursor.advance()
            }
            if !isSpace(byte) { previousWord = "" }
        }
        return tokens
    }
}
