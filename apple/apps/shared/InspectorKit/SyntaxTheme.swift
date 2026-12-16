import SwiftUI

/// Colors for syntax highlighting and the JSON tree. Shared by both apps.
public enum SyntaxTheme {

    public static func color(for kind: TokenKind) -> Color {
        switch kind {
        case .key: return key
        case .string: return string
        case .number: return number
        case .keyword: return keyword
        case .punctuation: return .inkMuted
        case .tag: return tag
        case .attribute: return attribute
        case .comment: return comment
        }
    }

    public static let key = Color.adaptive(light: 0x0A5FD0, dark: 0x86B7FF)
    public static let string = Color.adaptive(light: 0x8F5A00, dark: 0xEBC88A)
    public static let number = Color.adaptive(light: 0x0B7A6B, dark: 0x7FD8C3)
    public static let keyword = Color.adaptive(light: 0x7343C9, dark: 0xC0A6FF)
    public static let tag = Color.adaptive(light: 0x0A5FD0, dark: 0x86B7FF)
    public static let attribute = Color.adaptive(light: 0x7343C9, dark: 0xC0A6FF)
    public static let comment = Color.adaptive(light: 0x6A6A72, dark: 0x77777E)

    /// One chunk of highlighted runs as an `AttributedString` for a `Text`.
    /// Safe to build off the main thread.
    public static func attributed(_ runs: [HighlightRun]) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            if let kind = run.kind { piece.foregroundColor = color(for: kind) }
            result += piece
        }
        return result
    }

    /// Background for search matches; the current match is stronger.
    public static let matchBackground = Color.caution.opacity(0.3)
    public static let currentMatchBackground = Color.warning.opacity(0.65)

    /// Highlighted runs with search matches painted behind them. `matches`
    /// are character ranges in the joined run text; `current` is the one the
    /// viewer is focused on.
    public static func attributed(_ runs: [HighlightRun], matches: [Range<Int>],
                                  current: Range<Int>?) -> AttributedString {
        var result = attributed(runs)
        guard !matches.isEmpty else { return result }
        let count = result.characters.count
        for match in matches where match.lowerBound < count {
            let lower = result.characters.index(result.startIndex, offsetBy: match.lowerBound)
            let upper = result.characters.index(result.startIndex, offsetBy: min(match.upperBound, count))
            result[lower..<upper].backgroundColor = match == current ? currentMatchBackground : matchBackground
        }
        return result
    }
}
