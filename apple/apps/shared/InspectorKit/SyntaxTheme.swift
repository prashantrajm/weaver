import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Colors for syntax highlighting and the JSON tree, modeled on Xcode's default
/// light and dark themes so they read as familiar on both. Shared by both apps.
public enum SyntaxTheme {

    public static func color(for kind: TokenKind) -> Color {
        switch kind {
        case .key: return key
        case .string: return string
        case .number: return number
        case .keyword: return keyword
        case .punctuation: return .secondary
        case .tag: return tag
        case .attribute: return attribute
        case .comment: return comment
        }
    }

    public static let key = adaptive(light: (0x39, 0x00, 0xA0), dark: (0xA1, 0x67, 0xE6))
    public static let string = adaptive(light: (0xC4, 0x1A, 0x16), dark: (0xFC, 0x6A, 0x5D))
    public static let number = adaptive(light: (0x1C, 0x00, 0xCF), dark: (0xD0, 0xBF, 0x69))
    public static let keyword = adaptive(light: (0x9B, 0x23, 0x93), dark: (0xFC, 0x5F, 0xA3))
    public static let tag = adaptive(light: (0x0B, 0x4F, 0x79), dark: (0x5D, 0xD8, 0xFF))
    public static let attribute = adaptive(light: (0x81, 0x5F, 0x03), dark: (0xD0, 0xA8, 0xFF))
    public static let comment = adaptive(light: (0x5D, 0x6C, 0x79), dark: (0x6C, 0x79, 0x86))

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
    public static let matchBackground = Color.yellow.opacity(0.35)
    public static let currentMatchBackground = Color.orange.opacity(0.75)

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

    private static func adaptive(light: (Int, Int, Int), dark: (Int, Int, Int)) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        })
        #elseif canImport(AppKit)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        })
        #endif
    }
}
