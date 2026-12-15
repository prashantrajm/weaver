import Foundation

/// A rendered body split into display rows for a line-numbered, searchable
/// viewer.
///
/// Each source line is one row; a line longer than `maxRowCharacters`
/// (minified JSON) continues on extra rows that carry no line number. Rows are
/// kept small so each draws as its own `Text` (see `BodyRenderer.chunks` for
/// why one huge `Text` renders blank).
public struct BodyDocument: Sendable {

    public struct Row: Identifiable, Sendable, Equatable {
        /// Position in `rows`.
        public let id: Int
        /// 1-based source line number, or nil for the continuation of a long line.
        public let lineNumber: Int?
        public let runs: [HighlightRun]
        public var text: String { runs.map(\.text).joined() }
    }

    /// One search hit, as a character range inside a row's text.
    public struct Match: Equatable, Sendable {
        public let row: Int
        public let range: Range<Int>
    }

    public let text: String
    public let language: SyntaxLanguage
    public let rows: [Row]
    /// Number of source lines (the last row's line number).
    public let lineCount: Int

    public static let maxRowCharacters = 1_000

    /// - Parameter linesPerRow: put several lines in each row, so text can be
    ///   selected across them; `lineNumber` and `lineCount` then count rows.
    public init(text: String, language: SyntaxLanguage, linesPerRow: Int = 1,
                maxRowCharacters: Int = Self.maxRowCharacters) {
        self.text = text
        self.language = language
        let ranges = BodyRenderer.chunkRanges(in: text, maxLines: linesPerRow, maxCharacters: maxRowCharacters)
        let runs = SyntaxHighlighter.highlightedChunks(text, language: language,
                                                        maxLines: linesPerRow, maxCharacters: maxRowCharacters)
        var rows: [Row] = []
        rows.reserveCapacity(ranges.count)
        var line = 0
        for (i, range) in ranges.enumerated() {
            // Ranges exclude the newline between lines, so a gap before this
            // range means a new source line; no gap means a continuation.
            let startsLine = i == 0 || ranges[i - 1].upperBound < range.lowerBound
            if startsLine { line += 1 }
            rows.append(Row(id: i, lineNumber: startsLine ? line : nil, runs: runs[i]))
        }
        self.rows = rows
        self.lineCount = line
    }

    /// Case-insensitive matches of `query` in reading order. A match that
    /// would cross from one continuation row into the next is not found.
    public func matches(of query: String) -> [Match] {
        guard !query.isEmpty else { return [] }
        var result: [Match] = []
        for row in rows {
            let text = row.text
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let found = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                         range: searchStart..<text.endIndex) {
                let lower = text.distance(from: text.startIndex, to: found.lowerBound)
                let upper = text.distance(from: text.startIndex, to: found.upperBound)
                result.append(Match(row: row.id, range: lower..<upper))
                searchStart = found.upperBound
            }
        }
        return result
    }

    /// How far down its row a match is, 0 to 1. Scrolling that point of a
    /// many-line row to the same point of the window keeps the match in view.
    public func verticalPosition(of match: Match) -> Double {
        let text = rows[match.row].text
        let total = text.count(where: { $0 == "\n" }) + 1
        let before = text.prefix(match.range.lowerBound).count(where: { $0 == "\n" })
        return (Double(before) + 0.5) / Double(total)
    }

    /// The first `count` rows (an inline preview), and whether more exist.
    public func preview(rows count: Int) -> (rows: [Row], truncated: Bool) {
        (Array(rows.prefix(count)), rows.count > count)
    }
}
